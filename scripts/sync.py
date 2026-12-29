#!/usr/bin/env -S uv run --script
# /// script
# requires-python = ">=3.10"
# dependencies = ["PyYAML>=6.0"]
# ///
#
# Run this as `./scripts/sync.py`, which needs no setup step at all: uv reads
# the block above and builds the environment on first run.
#
# The dependency is stated in TWO places on purpose — here and in
# scripts/requirements.txt — because this repo is published for people who may
# not use uv, and requirements.txt is their path (see scripts/README.md). Keep
# the two in step; there is exactly one dependency, which is what makes the
# duplication affordable rather than a lockfile problem.
"""Sync script for claude-code-setup.

Copies files from a live ~/.claude/ directory into this repo,
applying anonymization replacements to strip personal data.
"""

from __future__ import annotations

import argparse
import fnmatch
import glob
import json
import logging
import re
import stat
import subprocess
import sys
import unicodedata
from pathlib import Path

import yaml

logging.basicConfig(
    level=logging.INFO,
    format="%(levelname)s  %(message)s",
)
log = logging.getLogger("sync")

REPO_ROOT = Path(__file__).resolve().parent.parent
DEFAULT_SOURCE = Path.home() / ".claude"
DEFAULT_CONFIG = Path(__file__).resolve().parent / "anonymization.yaml"


# ── Config loading ──────────────────────────────────────────────


def load_config(config_path: Path) -> dict:
    """Load and validate the anonymization config.

    Every way the config cannot be used exits 2 (could not run), never 1: exit 1
    means "the audit gate found a pattern", and the two must not be confusable.
    """
    if not config_path.exists():
        log.error("Config not found: %s", config_path)
        log.error("Copy anonymization.example.yaml to anonymization.yaml and fill in your data.")
        sys.exit(2)

    with open(config_path, encoding="utf-8") as f:
        try:
            config = yaml.safe_load(f)
        except yaml.YAMLError as exc:
            log.error("Invalid YAML in %s: %s", config_path, exc)
            sys.exit(2)

    if not isinstance(config, dict):
        log.error("Config %s is not a YAML mapping", config_path)
        sys.exit(2)

    for key in ("replacements", "file_map"):
        if key not in config:
            log.error("Missing required key '%s' in config", key)
            sys.exit(2)

    # A key that is present but null (a mis-indented block) or a regex that
    # does not compile would otherwise crash later with a traceback, and an
    # uncaught exception exits 1: the code that means "the audit found a leak".
    shapes = {"replacements": dict, "file_map": dict, "patterns": dict, "skip": list, "audit_patterns": list,
              "extra_files": dict, "audit_signed": dict}
    for key, kind in shapes.items():
        value = config.get(key)
        required = key in ("replacements", "file_map")
        if (value is None and required) or (value is not None and not isinstance(value, kind)):
            log.error("Config key '%s' must be a %s, got %s", key, kind.__name__, type(value).__name__)
            sys.exit(2)
    signed = config.get("audit_signed") or {}
    if not all(isinstance(folder, str) and folder.endswith("/") and isinstance(some, list) for folder, some in signed.items()):
        log.error("Config key 'audit_signed' must map folders, each ending with '/', to lists of regexes")
        sys.exit(2)
    for pattern in [*(config.get("audit_patterns") or []), *(config.get("patterns") or {}), *sum(signed.values(), [])]:
        try:
            re.compile(pattern)
        except (re.error, TypeError) as exc:
            log.error("Config regex %r does not compile: %s", pattern, exc)
            sys.exit(2)

    return config


def read_source(path: Path) -> str:
    """Text of a live source file; one that cannot be read is exit 2, not 1."""
    try:
        return path.read_text(encoding="utf-8")
    except (OSError, UnicodeDecodeError) as exc:
        raise ConfigError(f"cannot read {path}: {exc}") from exc


# ── File discovery ──────────────────────────────────────────────


def should_skip(rel_path: str, skip_patterns: list[str]) -> bool:
    """Check if a relative path matches any skip pattern."""
    for pattern in skip_patterns:
        if fnmatch.fnmatch(rel_path, pattern):
            return True
        # Also check if any parent directory matches
        parts = Path(rel_path).parts
        for i in range(len(parts)):
            partial = str(Path(*parts[: i + 1]))
            if fnmatch.fnmatch(partial, pattern.rstrip("/**")):
                return True
    return False


def discover_files(source: Path, file_map: dict, skip_patterns: list[str]) -> list[tuple[Path, Path]]:
    """Discover source files and compute their destination paths.

    Returns a list of (source_path, dest_path) tuples.
    """
    pairs: list[tuple[Path, Path]] = []

    for src_pattern, dest_pattern in file_map.items():
        matched = sorted(glob.glob(str(source / src_pattern), recursive=True))
        for match_str in matched:
            match_path = Path(match_str)
            if not match_path.is_file():
                continue

            rel = match_path.relative_to(source)
            if should_skip(str(rel), skip_patterns):
                continue

            # Determine destination
            if dest_pattern.endswith("/"):
                # Directory target: preserve relative structure under the
                # pattern's base directory. E.g. skills/**/*.md matched
                # skills/code-quality/SKILL.md → dest skills/code-quality/SKILL.md
                pattern_base = src_pattern.split("*")[0].rstrip("/")
                if pattern_base:
                    try:
                        inner_rel = match_path.relative_to(source / pattern_base)
                    except ValueError:
                        inner_rel = Path(match_path.name)
                else:
                    inner_rel = Path(match_path.name)
                dest = REPO_ROOT / dest_pattern / inner_rel
            else:
                # Exact file target
                dest = REPO_ROOT / dest_pattern

            pairs.append((match_path, dest))

    return pairs


# ── Executable bit ──────────────────────────────────────────────


def exec_bit_differs(src: Path, dest: Path) -> bool:
    """Whether dest lacks (or wrongly has) the bit git records for src."""
    return bool(src.stat().st_mode & stat.S_IXUSR) != bool(dest.stat().st_mode & stat.S_IXUSR)


def copy_exec_bit(src: Path, dest: Path) -> None:
    """Make dest executable if and only if src is.

    The published docs run scripts by bare path, so a copy without the bit
    fails with "Permission denied". write_text never carries it over.
    """
    if not exec_bit_differs(src, dest):
        return
    mode = dest.stat().st_mode
    src_mode = src.stat().st_mode
    if src_mode & stat.S_IXUSR:
        dest.chmod(mode | (src_mode & 0o111))
    else:
        dest.chmod(mode & ~0o111)


# ── Private-region redaction ────────────────────────────────────

# A region between these two markers is DROPPED from the published copy,
# markers included. It exists because the leak this repo has to prevent is no
# longer only a name: whole paragraphs of ~/.claude/ describe the owner's
# writing pipeline and other personal ones, and those are out of
# scope for a repo about writing code. `skip` handles a file that is entirely
# private; this handles the far commoner case of a file that is mostly public
# with a private section inside it -- scheduled-jobs/SKILL.md is 60% launchd
# rules anyone can use and 40% a roster of jobs that are not about code.
#
# Why markers in the live source and not a rule list here: a regex list would
# have to be re-tuned every time the owner rewords a paragraph, and it fails
# OPEN when it drifts. A marker moves with the text it wraps.
#
# The token is deliberately comment-syntax-agnostic -- a line merely has to
# CONTAIN it -- so the same pair works in Markdown, shell, Python, HTML and
# inside a JS array literal.
REDACT_BEGIN = "SYNC-PRIVATE:BEGIN"
REDACT_END = "SYNC-PRIVATE:END"

# A pair that opens AND closes on one line redacts just that span, leaving the
# rest of the line intact. Without it the only way to drop a clause from the
# middle of a paragraph is to reflow the paragraph around it, which makes the
# live file worse to read every time something is marked -- and a mechanism
# that degrades the source is one the owner stops using. Non-greedy so two
# pairs on one line stay two pairs.
#
# Each marker may be wrapped in an HTML comment, and the wrapper is consumed
# with it. Marking a clause inside a Markdown paragraph means writing
# `<!-- BEGIN -->clause<!-- END -->` — the only form that stays invisible when
# the live file is read as Markdown — and matching the bare tokens alone would
# publish the leftover `<!--` and `-->`. That exact residue appeared in
# CLAUDE.md on the first run of this feature.
_MARKER = r"(?:<!--\s*)?{}(?:\s*-->)?"
_INLINE_PAIR = re.compile(
    _MARKER.format(re.escape(REDACT_BEGIN)) + ".*?" + _MARKER.format(re.escape(REDACT_END))
)


class RedactionError(RuntimeError):
    """A file's private-region markers are unbalanced.

    Fatal on purpose. An unclosed BEGIN would silently truncate a file to its
    first private section, and a stray END would publish everything above it:
    both failure modes are invisible in the output, and one of them leaks. The
    guard fails CLOSED on its own malfunction -- the sync aborts rather than
    guessing which reading was intended.
    """


def _cut_inline_pairs(line: str) -> tuple[str, int]:
    """Remove the same-line pairs, tidying only the seam each removal leaves.

    A marked clause usually sits mid-sentence, so removing it leaves a doubled
    space or a space before punctuation. Indentation and spacing elsewhere on
    the line are the source's own and stay as they are.
    """
    kept, *rest = _INLINE_PAIR.split(line)
    for after in rest:
        if kept.endswith((" ", "\t")):
            after = after.lstrip(" ")
        if kept.strip() and after.startswith((",", ".", ";", ":", ")")):
            kept = kept.rstrip(" ")
        kept += after
    return kept, len(rest)


def redact(content: str, origin: str = "<content>") -> tuple[str, int]:
    """Strip every SYNC-PRIVATE region from content.

    Returns (redacted_content, regions_removed). A file with no markers is
    returned byte-identical, so this is a no-op for the vast majority of
    synced files.
    """
    if REDACT_BEGIN not in content and REDACT_END not in content:
        return content, 0

    kept: list[str] = []
    depth = 0
    regions = 0
    open_line = 0

    for lineno, raw_line in enumerate(content.splitlines(keepends=True), 1):
        # Inline pairs go first, so a line carrying a complete pair never
        # reaches the block logic below and cannot open a phantom region.
        line, inline_hits = _cut_inline_pairs(raw_line)
        if inline_hits and not depth:
            regions += inline_hits
            if not line.strip():
                # The markers wrapped the entire line: treat it as a one-line
                # block region rather than leaving a blank behind.
                continue
            kept.append(line)
            continue

        if REDACT_BEGIN in line:
            if depth:
                raise RedactionError(
                    f"{origin}:{lineno}: nested {REDACT_BEGIN} "
                    f"(region opened at line {open_line} is still open)"
                )
            depth = 1
            open_line = lineno
            # Collapse the blank line that preceded the region: without this a
            # section removed from the middle of a Markdown file leaves a
            # double blank behind, and the published file stops being a clean
            # document with a hole in it.
            if kept and not kept[-1].strip():
                kept.pop()
            continue
        if REDACT_END in line:
            if not depth:
                raise RedactionError(f"{origin}:{lineno}: {REDACT_END} with no matching {REDACT_BEGIN}")
            depth = 0
            regions += 1
            continue
        if not depth:
            kept.append(line)

    if depth:
        raise RedactionError(f"{origin}:{open_line}: {REDACT_BEGIN} with no matching {REDACT_END}")

    return "".join(kept), regions


# ── Anonymization ───────────────────────────────────────────────


def build_replacements(raw: dict) -> list[tuple[str, str]]:
    """Sort replacements longest-first to prevent partial matches."""
    return sorted(raw.items(), key=lambda kv: len(kv[0]), reverse=True)


# A string escape as source code spells it: `\n`, `\u003c`, `\x3c`, behind any
# number of backslashes. Its last character is a letter or a digit, so in
# `\u003cjane` there is no word boundary before `jane` and a `\b` rule, or the
# audit, reads past the name.
_ESCAPE = re.compile(r"\\+(?:u([0-9a-fA-F]{4})|x([0-9a-fA-F]{2})|[nrt])")


def _escaped_char(m: re.Match) -> str:
    """The character an escape stands for; every whitespace escape is a space."""
    code = m.group(1) or m.group(2)
    return chr(int(code, 16)) if code else " "


def _mask_escapes(content: str) -> tuple[str, dict[str, str]]:
    """Swap each escape of a non-word character for one unused private-use one.

    Rules then see a boundary where the reader of the string will see one.
    Returns the masked text and the {stand-in: escape} map that undoes it.
    """
    unused = (c for c in map(chr, range(0x10F000, 0x10FFFE)) if c not in content)
    stand_ins: dict[str, str] = {}

    def swap(m: re.Match) -> str:
        if re.match(r"\w", _escaped_char(m)):
            return m.group(0)
        if m.group(0) not in stand_ins:
            stand_ins[m.group(0)] = next(unused)
        return stand_ins[m.group(0)]

    masked = _ESCAPE.sub(swap, content)
    return masked, {char: escape for escape, char in stand_ins.items()}


def anonymize(
    content: str,
    replacements: list[tuple[str, str]],
    patterns: dict | None,
    origin: str = "<content>",
) -> tuple[str, int]:
    """Apply all anonymization rules to content.

    Redaction runs FIRST, before any replacement or regex: a private region is
    content that must not exist in the published file at all, so there is no
    point anonymizing text that is about to be deleted -- and running it first
    means a private paragraph can never be "saved" by a replacement rule that
    happens to launder it into something that looks publishable.

    Rules run on text whose string escapes are masked (see _ESCAPE), and the
    escapes are put back afterwards.

    Returns (anonymized_content, replacement_count). Redacted regions are NOT
    counted as replacements: the two are different operations and the caller
    reports the replacement count per file.
    """
    content, _regions = redact(content, origin)
    content, escapes = _mask_escapes(content)
    count = 0

    # Exact replacements (longest first)
    for old, new in replacements:
        occurrences = content.count(old)
        if occurrences:
            content = content.replace(old, new)
            count += occurrences

    # Regex patterns
    if patterns:
        for pattern, replacement in patterns.items():
            matches = re.findall(pattern, content)
            if matches:
                content = re.sub(pattern, replacement, content)
                count += len(matches)

    for char, escape in escapes.items():
        content = content.replace(char, escape)
    return content, count


# ── Hooks registration snippet ──────────────────────────────────

HOOKS_SETTINGS_DEST = REPO_ROOT / "hooks" / "settings.hooks.json"

# hooks/README.md is owner-maintained (documents registration + verification,
# like docs/philosophy.md), not sourced from live ~/.claude/hooks/. It still
# lives under the hooks/ synced root, so it needs the same orphan-pruning
# exemption as HOOKS_SETTINGS_DEST or a real sync would delete it. Pruning is
# only half the protection: the config's 'hooks/*.md' mapping also makes it a
# possible sync DESTINATION, which is why 'hooks/README.md' is in `skip`.
HOOKS_README_DEST = REPO_ROOT / "hooks" / "README.md"

# claude-scripts/README.md is owner-maintained for the same reason: it lives
# under the claude-scripts/ synced root (file_map's 'scripts/*.sh' and
# 'scripts/*.py' target) but isn't itself sourced from a live script, so it
# needs the same orphan-pruning exemption. It needs no `skip` counterpart:
# those are the only mappings targeting claude-scripts/ and neither can match
# a .md file.
CLAUDE_SCRIPTS_README_DEST = REPO_ROOT / "claude-scripts" / "README.md"


def read_hooks_config(source: Path) -> dict | None:
    """Return the `hooks` mapping of the live settings.json, or None if unusable.

    None means the file is missing, unparseable, or carries no hooks at all.
    Every caller must then leave its artifact alone: writing `{"hooks": {}}`
    and rendering a "0 hooks" guide is silent, looks deliberate, and
    contradicts a README that still claims four. A malformed file is treated
    as missing rather than raising, so a typo in a private config cannot
    abort a sync halfway through with 23 files already written.
    """
    settings_path = source / "settings.json"
    if not settings_path.exists():
        log.warning("Live settings.json not found: %s", settings_path)
        return None

    try:
        data = json.loads(settings_path.read_text(encoding="utf-8"))
    except (json.JSONDecodeError, OSError, UnicodeDecodeError) as exc:
        log.warning("Live settings.json is unreadable (%s) — treating it as missing", exc)
        return None

    hooks = data.get("hooks") if isinstance(data, dict) else None
    if not hooks:
        log.warning("Live settings.json registers no hooks — leaving the hooks surface as-is")
        return None
    return hooks


OWN_HOOKS_MARKER = "~/.claude/hooks/"


def own_hooks_only(hooks: dict) -> dict:
    """Keep only the registrations whose command runs a script from ~/.claude/hooks/.

    Live settings.json may register other tools' hooks (a binary this repo
    does not ship). Publishing them hands readers who merge the snippet a hook
    that fails on every call, and names a private tool. Matchers and events
    left with no command are dropped. It runs after the copy loop has written
    files, so a malformed entry is skipped, never raised on.
    """
    kept: dict = {}
    if not isinstance(hooks, dict):
        return kept
    for event, matchers in hooks.items():
        if not isinstance(matchers, list):
            continue
        groups = []
        for group in matchers:
            if not isinstance(group, dict) or not isinstance(group.get("hooks"), list):
                continue
            commands = [
                h
                for h in group["hooks"]
                if isinstance(h, dict) and isinstance(h.get("command"), str) and OWN_HOOKS_MARKER in h["command"]
            ]
            if commands:
                groups.append({**group, "hooks": commands})
        if groups:
            kept[event] = groups
    return kept


def generate_hooks_settings(
    source: Path, replacements: list[tuple[str, str]], patterns: dict | None, dry_run: bool
) -> bool:
    """Derive hooks/settings.hooks.json from live settings.json's `hooks` key.

    settings.json itself is skipped entirely (permissions/plugins/personal
    config must stay private), but a hand-copied registration snippet would
    drift the moment a hook is added or removed. Extract only the `hooks`
    key, run it through the same anonymize() path as every other synced
    file, and write it out. Returns whether the destination is stale
    (dry-run only).
    """
    rel = HOOKS_SETTINGS_DEST.relative_to(REPO_ROOT)
    hooks = read_hooks_config(source)
    if hooks is None:
        log.warning("Skipping %s (existing file left untouched)", rel)
        return False

    hooks = own_hooks_only(hooks)
    if not hooks:
        log.warning("No registration under %s in %s (existing file left untouched)", OWN_HOOKS_MARKER, rel)
        return False

    content = json.dumps({"hooks": hooks}, indent=2) + "\n"
    anonymized, _count = anonymize(content, replacements, patterns, origin=str(source / "settings.json"))

    is_stale = False
    if dry_run:
        current = HOOKS_SETTINGS_DEST.read_text(encoding="utf-8") if HOOKS_SETTINGS_DEST.exists() else None
        if current is None:
            status = "would create"
            is_stale = True
        elif anonymized != current:
            status = "would update"
            is_stale = True
        else:
            status = "up to date"
        log.info("  settings.json[hooks] → %s (%s)", rel, status)
    else:
        HOOKS_SETTINGS_DEST.parent.mkdir(parents=True, exist_ok=True)
        HOOKS_SETTINGS_DEST.write_text(anonymized, encoding="utf-8")
        log.info("  generated %s", rel)

    return is_stale


# ── Audit ───────────────────────────────────────────────────────

# Owner-maintained files whose real name, links and handles are deliberate:
# they are written by hand, never synced, and are the one place the repo is
# supposed to say who published it. commands/sync-setup.md Step 5 already
# carves README.md out in prose; encode it here so the gate can go green.
# A gate that has never once passed cannot signal anything.
AUDIT_ALLOWLIST = frozenset({"README.md", "LICENSE"})

# This repo's own tooling is published too, so it is audited like everything
# else. Only the files that must name a pattern to test it are exempt, one by
# one: a blanket skip of scripts/ let a leak in any new script pass unread.
AUDIT_FIXTURE_ALLOWLIST = frozenset({"scripts/test_sync.py"})


def _nfc(path: str) -> str:
    """One spelling per file: on macOS git may list an NFD name as NFC."""
    return unicodedata.normalize("NFC", path)


def _git_listing(*pathspec: str) -> list[str] | None:
    """Tracked plus untracked-not-ignored paths, NFC, or None if git can't say.

    -z is load-bearing: without it git escapes and quotes a non-ASCII path,
    which then matches nothing on disk.
    """
    try:
        result = subprocess.run(
            ["git", "ls-files", "-z", "--cached", "--others", "--exclude-standard", "--", *pathspec],
            cwd=REPO_ROOT,
            capture_output=True,
            encoding="utf-8",
            errors="surrogateescape",
        )
    except OSError:
        return None
    if result.returncode != 0:
        return None
    return [_nfc(p) for p in result.stdout.split("\0") if p]


def git_visible_files() -> set[str] | None:
    """Repo-relative paths git does NOT ignore (tracked + untracked-not-ignored).

    Returns None when the question can't be answered (not a git repo, no git
    binary), in which case callers audit everything rather than skip silently.
    """
    listing = _git_listing()
    return None if listing is None else set(listing)


# JSON belongs here: hooks/settings.hooks.json is a synced output too, and
# scripts/README.md advertises the audit as covering all output files. So do
# .py (hooks and claude-scripts publish Python) and .ts/.tsx (every mod is
# TypeScript): an extension missing here is a file the audit passes unread.
# .mjs/.cjs/.js too: claude-scripts/design publishes .mjs files.
AUDIT_EXTENSIONS = (
    "*.md", "*.html", "*.yml", "*.yaml", "*.sh", "*.json", "*.py", "*.ts", "*.tsx",
    "*.mjs", "*.cjs", "*.js",
    # bivouac/ is an app: Swift sources, its property list, its licence.
    "*.swift", "*.plist", "LICENSE",
)


class ConfigError(RuntimeError):
    """The sync could not run: no leak gate configured, or nothing to sync.

    Exit 2 in the portfolio convention (unknown), never a quiet exit 0.
    """


class AuditError(RuntimeError):
    """The audit found a pattern that must not reach the public repo."""


def audit_text(rel: str, content: str, audit_patterns: list[str], signed: dict | None = None) -> list[str]:
    """One warning per (line, pattern) hit in `content`, named by `rel`.

    Each line is read as written and with its string escapes decoded. `signed`
    (the config's `audit_signed`) maps a folder that is not synced, and names its
    author on purpose, to the exact strings set aside there. The rest of the line
    is still read: exempting the folder would let any other name pass unread.
    """
    signatures = [s for folder, some in (signed or {}).items() if rel.startswith(folder) for s in some]
    warnings: list[str] = []
    for i, line in enumerate(content.splitlines(), 1):
        for signature in signatures:
            line = re.sub(signature, "", line)
        views = {line, _ESCAPE.sub(_escaped_char, line)}
        for pattern in audit_patterns:
            if any(re.search(pattern, view, re.IGNORECASE) for view in views):
                warnings.append(f"  {rel}:{i}  matches '{pattern}': {line.strip()[:120]}")
    return warnings


def _audit_exempt(rel: str) -> bool:
    return rel in AUDIT_FIXTURE_ALLOWLIST or rel in AUDIT_ALLOWLIST


def audit_files(target_dir: Path, audit_patterns: list[str], signed: dict | None = None) -> list[str]:
    """Check all synced files for patterns that should not survive anonymization.

    Returns a list of warning strings.
    """
    warnings: list[str] = []

    all_files: list[Path] = []
    for ext in AUDIT_EXTENSIONS:
        all_files.extend(target_dir.rglob(ext))

    visible = git_visible_files()

    for audit_file in sorted(set(all_files)):
        rel = audit_file.relative_to(REPO_ROOT)
        if _audit_exempt(str(rel)):
            continue
        # Gitignored files (e.g. .claude/agent-memory/) can never be pushed,
        # so a match there is not a leak — only noise that reddens the gate.
        if visible is not None and _nfc(str(rel)) not in visible:
            continue

        try:
            content = audit_file.read_text(encoding="utf-8")
        except (OSError, UnicodeDecodeError):
            continue

        warnings.extend(audit_text(str(rel), content, audit_patterns, signed))

    return warnings


def git_ignored(rels: list[str]) -> set[str] | None:
    """The subset of repo-relative paths git would ignore, existing or not.

    `git check-ignore` answers for a path that does not exist yet, which is what
    the would-be output of a sync is. A tracked file is never reported. None
    when git cannot answer, in which case callers audit everything.
    """
    if not rels:
        return set()
    try:
        result = subprocess.run(
            ["git", "check-ignore", "-z", "--stdin"],
            cwd=REPO_ROOT,
            input="".join(f"{rel}\0" for rel in rels),
            capture_output=True,
            encoding="utf-8",
            errors="surrogateescape",
        )
    except OSError:
        return None
    # 0: some ignored, 1: none ignored, anything else: could not answer.
    if result.returncode not in (0, 1):
        return None
    return {p for p in result.stdout.split("\0") if p}


def audit_outputs(outputs: list[tuple[Path, str]], audit_patterns: list[str]) -> list[str]:
    """Audit the anonymized content a sync WOULD write, before anything is written.

    Same patterns, same extensions, same exemptions as `audit_files`, so a dry
    run reports exactly the hits a real run would then find on disk — and a
    real run can refuse before it has touched a single destination.
    """
    candidates: list[tuple[str, str]] = []
    for dest, content in outputs:
        rel = str(dest.relative_to(REPO_ROOT))
        if _audit_exempt(rel):
            continue
        if not any(fnmatch.fnmatch(dest.name, ext) for ext in AUDIT_EXTENSIONS):
            continue
        candidates.append((rel, content))

    ignored = git_ignored([rel for rel, _ in candidates]) or set()
    warnings: list[str] = []
    for rel, content in sorted(candidates):
        if rel in ignored:
            continue
        warnings.extend(audit_text(rel, content, audit_patterns))
    return warnings


def report_audit(warnings: list[str], what: str) -> None:
    log.warning("AUDIT HITS in %s (%d):", what, len(warnings))
    for w in warnings:
        log.warning(w)


# ── Hand-edit guard ─────────────────────────────────────────────


class HandEditError(RuntimeError):
    """A synced destination carries edits the sync is about to destroy."""


def check_no_hand_edits(
    pairs: list[tuple[Path, Path]],
    replacements: list[tuple[str, str]],
    patterns: dict | None,
) -> None:
    """Refuse to overwrite a destination that was edited by hand.

    Every file under a synced root is GENERATED. Editing the repo's copy of one
    feels like it works — the file changes, the tests pass, the diff looks
    right — and the next sync silently reverts it, because the live file in
    ~/.claude/ is the only input. Nothing warned; the loss left no trace. This
    is the single most likely way for a fix to be quietly lost, and it is the
    same trap for a private-region marker: markers belong in the live source,
    so adding one to the repo copy accomplishes nothing at all.

    The test has to survive the normal workflow, where a real sync leaves every
    destination dirty until the owner reviews and commits. So dirtiness alone
    is not the signal. A destination is flagged only when its content matches
    NEITHER what this sync would write NOR what is committed at HEAD:

      == incoming        a previous sync produced it. Fine, re-runs are cheap.
      == HEAD            untouched; the live source moved. Fine, that is a sync.
      neither            someone typed into it. That is what gets destroyed.

    Raises HandEditError listing every offender. `--allow-dirty` overrides,
    for the one legitimate case: deliberately discarding such edits.
    """
    committed = _head_blobs({dest for _src, dest in pairs})
    if committed is None:
        return  # not a git repo, or git unavailable: nothing to compare against

    offenders: list[str] = []
    for src, dest in pairs:
        if not dest.exists():
            continue
        try:
            current = dest.read_text(encoding="utf-8")
        except (OSError, UnicodeDecodeError):
            continue
        incoming, _ = anonymize(
            src.read_text(encoding="utf-8"), replacements, patterns, origin=str(src)
        )
        if current == incoming:
            continue
        rel = str(dest.relative_to(REPO_ROOT))
        if committed.get(rel) == current:
            continue
        offenders.append(rel)

    if offenders:
        raise HandEditError(
            "these destinations differ from both the incoming content and HEAD, "
            "so they carry hand edits a sync would destroy:\n  "
            + "\n  ".join(sorted(offenders))
        )


def _head_blobs(dests: set[Path]) -> dict[str, str] | None:
    """Map repo-relative path -> committed content at HEAD, for `dests`."""
    out: dict[str, str] = {}
    for dest in dests:
        try:
            rel = str(dest.relative_to(REPO_ROOT))
        except ValueError:
            continue
        try:
            blob = subprocess.run(
                ["git", "show", f"HEAD:{rel}"],
                cwd=REPO_ROOT,
                capture_output=True,
                text=True,
                check=False,
            )
        except (OSError, subprocess.SubprocessError):
            return None
        if blob.returncode == 0:
            out[rel] = blob.stdout
    return out


# ── Orphan pruning ──────────────────────────────────────────────


def synced_roots(file_map: dict) -> list[str]:
    """Top-level repo directories that are fully owned by the sync.

    These are the directory destinations in file_map (e.g. 'commands/',
    'agents/'). Root-level file destinations (e.g. 'CLAUDE.md') are NOT
    roots — the sync never prunes outside a directory root it owns.
    """
    roots: set[str] = set()
    for dest in file_map.values():
        if dest.endswith("/"):
            roots.add(dest.split("/")[0])
    return sorted(roots)


def prune_orphans(produced_dests: set[Path], file_map: dict, dry_run: bool) -> int:
    """Delete repo files under a synced root whose live source disappeared.

    For each synced root (commands/, agents/, skills/, hooks/, rules/), any
    non-gitignored file that was NOT produced by this run is an orphan
    (e.g. a renamed/deleted agent or a retired hook script). Orphans are
    deleted on a real run, reported on a dry run.

    Owner-maintained trees (docs/, README.md, root-level files) are never
    touched because they are not directory roots in file_map. Gitignored
    files are excluded via `git ls-files --exclude-standard`.
    """
    roots = synced_roots(file_map)
    produced_rel = {_nfc(str(p.relative_to(REPO_ROOT))) for p in produced_dests}
    removed = 0
    orphans: list[str] = []

    for root in roots:
        root_dir = REPO_ROOT / root
        if not root_dir.exists():
            continue
        # Candidate set = tracked + untracked-but-not-ignored files under root.
        for rel in _git_listing(root) or []:
            # Skip phantoms: files already unlinked this session but still in the
            # git index because the deletion has not been committed yet.
            if rel not in produced_rel and (REPO_ROOT / rel).exists():
                orphans.append(rel)

    if not orphans:
        return 0

    log.info("")
    log.info("── Orphans ─────────────────────────────")
    for rel in sorted(orphans):
        abs_path = REPO_ROOT / rel
        if dry_run:
            log.info("  ORPHAN (would delete): %s", rel)
        else:
            abs_path.unlink(missing_ok=True)
            log.info("  DELETED orphan: %s", rel)
        removed += 1

    # Remove now-empty directories left behind by real deletions.
    if not dry_run:
        for root in roots:
            root_dir = REPO_ROOT / root
            if not root_dir.exists():
                continue
            for sub in sorted(root_dir.rglob("*"), reverse=True):
                if sub.is_dir() and not any(sub.iterdir()):
                    sub.rmdir()

    return removed


# ── Main operations ─────────────────────────────────────────────


def run_sync(
    source: Path,
    config: dict,
    dry_run: bool = False,
    allow_dirty: bool = False,
    allow_audit_warnings: bool = False,
) -> None:
    """Copy files from source to repo, applying anonymization.

    The audit is a gate. The anonymized content of every mapped file is audited
    in memory BEFORE anything is written: a real run with a hit writes nothing
    and raises AuditError, and a dry run reports the same hits and raises too.
    A real run then audits the whole repo again on disk (the generated guide and
    hooks snippet are written by their own functions); a hit there raises after
    the summary, so the caller exits non-zero and nothing gets committed.
    `allow_audit_warnings` logs the hits and carries on, for a deliberate,
    reviewed override only.
    """
    replacements = build_replacements(config["replacements"])
    patterns = config.get("patterns")
    skip_patterns = config.get("skip") or []
    file_map = config["file_map"]
    audit_patterns = config.get("audit_patterns")
    if not audit_patterns:
        # The pre-write leak gate would be skipped and a real run would publish
        # to a public repo ungated.
        raise ConfigError("no audit_patterns in the config: refusing to sync without the leak gate")

    pairs = discover_files(source, file_map, skip_patterns)

    # Extra files from outside the source directory
    extra_files = config.get("extra_files") or {}
    for src_path_str, dest_path_str in extra_files.items():
        src_path = Path(src_path_str).expanduser()
        if src_path.exists():
            pairs.append((src_path, REPO_ROOT / dest_path_str))
        else:
            log.warning("Extra file not found: %s", src_path)

    if not pairs:
        raise ConfigError(f"no files matched the file_map patterns in {source}")

    # Preflight: validate every source's private-region markers BEFORE writing
    # anything. Letting the copy loop raise instead would abort halfway through
    # — some destinations rewritten, the malformed source either truncated or
    # published whole — and a half-applied sync is the one outcome worse than
    # no sync at all. redact() is a cheap no-op on the files with no markers,
    # which is nearly all of them.
    for src, _dest in pairs:
        redact(read_source(src), origin=str(src))

    # The two derived outputs are not in `pairs` and are written after the copy
    # loop, so they need the same preflight or they reintroduce the half-sync
    # this guard exists to prevent. Both are optional inputs — generate_guide()
    # and generate_hooks_settings() already tolerate a missing source — so a
    # non-existent file is not an error here either.
    from generate_workflow_guide import LIVE_GUIDE, GuideError, render_arrays

    for extra in (LIVE_GUIDE, source / "settings.json"):
        if extra.exists():
            redact(read_source(extra), origin=str(extra))

    # Same reason for a source the guide cannot parse: render it once, in
    # memory, while nothing has been written.
    if LIVE_GUIDE.exists():
        try:
            render_arrays(source, LIVE_GUIDE.read_text(encoding="utf-8"), skip_patterns)
        except GuideError:
            pass  # generate_guide() leaves it as it is; reported as unknown at the end
        except Exception as exc:
            # Deliberately every type: a wrong-typed value (`skills: 5`) raises
            # whatever the builder happens to hit, and all of it means "could
            # not run", never the exit 1 of an audit hit.
            raise ConfigError(f"cannot render the workflow guide: {type(exc).__name__}: {exc}") from exc

    if not dry_run and not allow_dirty:
        check_no_hand_edits(pairs, replacements, patterns)

    # Anonymize everything up front, so the would-be output can be audited
    # before a single destination is touched.
    outputs: list[tuple[Path, Path, str, int, int]] = []
    for src, dest in pairs:
        content = src.read_text(encoding="utf-8")
        _, regions = redact(content, origin=str(src))
        anonymized, count = anonymize(content, replacements, patterns, origin=str(src))
        outputs.append((src, dest, anonymized, count, regions))

    pending_warnings: list[str] = []
    if audit_patterns:
        pending_warnings = audit_outputs([(dest, text) for _, dest, text, _, _ in outputs], audit_patterns)
        if pending_warnings:
            report_audit(pending_warnings, "the would-be output")
            if not dry_run and not allow_audit_warnings:
                raise AuditError(f"{len(pending_warnings)} audit hit(s) in the would-be output; nothing was written")
        else:
            log.info("Audit of the would-be output: clean")

    total_replacements = 0
    total_regions = 0
    redacted_files: dict[str, int] = {}

    # The guide is written by generate_guide(), not by the copy loop, so its
    # regions have to be counted here or the summary would under-report — and a
    # redaction summary that silently omits a file is worse than none, since it
    # reads as "that file has no markers".
    if LIVE_GUIDE.exists():
        _, _guide_regions = redact(LIVE_GUIDE.read_text(encoding="utf-8"), origin=str(LIVE_GUIDE))
        if _guide_regions:
            redacted_files["docs/workflow-guide.html"] = _guide_regions
            total_regions += _guide_regions
    copied = 0
    stale = 0

    for src, dest, anonymized, count, regions in outputs:
        try:
            rel_src = src.relative_to(source)
        except ValueError:
            # Extra file outside source directory
            rel_src = src
        rel_dest = dest.relative_to(REPO_ROOT)

        if regions:
            redacted_files[str(rel_dest)] = regions
            total_regions += regions
        total_replacements += count

        if dry_run:
            # Compare against what is actually on disk. A replacement count says
            # nothing about whether the destination is current — reporting it as
            # the status made every mapped file look fine even when stale, so
            # /cleanup's Step 4 could never detect drift. Mirrors the comparison
            # generate_guide() has always done for the workflow guide.
            current = dest.read_text(encoding="utf-8") if dest.exists() else None
            if current is None:
                status = "would create"
                stale += 1
            elif anonymized != current or exec_bit_differs(src, dest):
                status = "would update"
                stale += 1
            else:
                status = "up to date"
            log.info("  %s → %s (%s, %d replacements)", rel_src, rel_dest, status, count)
        else:
            dest.parent.mkdir(parents=True, exist_ok=True)
            dest.write_text(anonymized, encoding="utf-8")
            copy_exec_bit(src, dest)
            copied += 1
            log.info("  %s → %s (%d replacements)", rel_src, rel_dest, count)

    # Generate the workflow guide DATA section from live config.
    # Local import to avoid a circular import at module load time.
    from generate_workflow_guide import generate_guide

    guide_todos, guide_stale = generate_guide(
        source, replacements, patterns, dry_run, skip=skip_patterns
    )
    if guide_stale:
        stale += 1

    # Derive the hooks registration snippet from live settings.json.
    hooks_settings_stale = generate_hooks_settings(source, replacements, patterns, dry_run)
    if hooks_settings_stale:
        stale += 1

    # Prune orphaned repo files under synced roots (renamed/deleted sources).
    # hooks/settings.hooks.json is generated (not file_map-derived) but lives
    # under the hooks/ root, so it must be added explicitly or it reads as an
    # orphan and gets deleted on the very next real run.
    produced_dests = {dest for _, dest in pairs}
    produced_dests.add(HOOKS_SETTINGS_DEST)
    produced_dests.add(HOOKS_README_DEST)
    produced_dests.add(CLAUDE_SCRIPTS_README_DEST)
    orphan_count = prune_orphans(produced_dests, file_map, dry_run)

    # Audit
    warnings: list[str] = []
    if not dry_run and audit_patterns:
        log.info("")
        log.info("Running post-sync audit...")
        warnings = audit_files(REPO_ROOT, audit_patterns, config.get("audit_signed"))
        if warnings:
            report_audit(warnings, "the repo")
        else:
            log.info("Audit clean")

    # Summary
    log.info("")
    log.info("── Summary ─────────────────────────────")
    if dry_run:
        log.info("  DRY RUN — no files written")
    log.info("  Files:        %d", len(pairs) if dry_run else copied)
    log.info("  Replacements: %d", total_replacements)
    # Reported unconditionally, including the 0. Redaction deletes content,
    # and a deletion nobody is told about is indistinguishable from a file
    # that was never marked -- which is exactly how a marker lost to an edit
    # in the live source would go unnoticed.
    log.info("  Redacted:     %d private region(s) in %d file(s)",
             total_regions, len(redacted_files))
    for rel, n in sorted(redacted_files.items()):
        log.info("    - %s (%d)", rel, n)
    log.info("  Orphans:      %d %s", orphan_count, "(would delete)" if dry_run else "(deleted)")
    if dry_run:
        # Single staleness signal, covering mapped files and the generated guide.
        # 0 means the repo is a faithful anonymized image of the live config.
        log.info("  Stale:        %d (would write)", stale)
    if guide_todos:
        log.info("  Guide TODOs:  %d (entries need hand-written prose)", len(guide_todos))
        for t in guide_todos:
            log.info("    - %s", t)
    if audit_patterns:
        log.info("  Audit hits:   %d %s", len(pending_warnings) if dry_run else len(warnings),
                 "(would-be output)" if dry_run else "(repo)")

    if not dry_run:
        log.info("")
        log.info("── Git diff ────────────────────────────")
        result = subprocess.run(
            ["git", "diff", "--stat"],
            cwd=REPO_ROOT,
            capture_output=True,
            text=True,
        )
        if result.stdout.strip():
            print(result.stdout)
        else:
            log.info("  (no changes)")

        log.info("")
        if warnings and not allow_audit_warnings:
            raise AuditError(f"{len(warnings)} audit hit(s) in the repo after the sync: DO NOT COMMIT")
        log.info("Review changes, then commit manually.")

    if dry_run and pending_warnings:
        raise AuditError(f"{len(pending_warnings)} audit hit(s) in the would-be output")

    if guide_stale is None:
        rest = "nothing was written" if dry_run else "everything else was synced"
        raise ConfigError(f"the workflow guide is unknown: it could not be generated (see above); {rest}")


def run_audit_only(config: dict) -> None:
    """Run audit on existing repo files without syncing."""
    audit_patterns = config.get("audit_patterns")
    if not audit_patterns:
        raise ConfigError("no audit_patterns defined in the config: nothing to audit against")

    log.info("Running audit on existing files...")
    warnings = audit_files(REPO_ROOT, audit_patterns, config.get("audit_signed"))
    if warnings:
        log.warning("AUDIT WARNINGS (%d):", len(warnings))
        for w in warnings:
            log.warning(w)
        sys.exit(1)
    else:
        log.info("Audit clean")


# ── CLI ─────────────────────────────────────────────────────────


def main() -> None:
    parser = argparse.ArgumentParser(
        description="Sync and anonymize Claude Code config files.",
    )
    parser.add_argument(
        "--dry-run",
        action="store_true",
        help="Show what would be done without writing files.",
    )
    parser.add_argument(
        "--audit-only",
        action="store_true",
        help="Run audit on existing repo files without syncing.",
    )
    parser.add_argument(
        "--allow-dirty",
        action="store_true",
        help=(
            "Overwrite synced destinations even when they carry hand edits. "
            "Only for deliberately discarding those edits."
        ),
    )
    parser.add_argument(
        "--allow-audit-warnings",
        action="store_true",
        help=(
            "Log audit hits and sync anyway. Off by default: a hit means a "
            "pattern that must not be published, so the sync refuses. Only "
            "for a hit you have read and judged a false positive."
        ),
    )
    parser.add_argument(
        "--source",
        type=Path,
        default=DEFAULT_SOURCE,
        help=f"Source directory (default: {DEFAULT_SOURCE})",
    )
    parser.add_argument(
        "--config",
        type=Path,
        default=DEFAULT_CONFIG,
        help=f"Config file path (default: {DEFAULT_CONFIG})",
    )

    args = parser.parse_args()
    config = load_config(args.config)

    try:
        if args.audit_only:
            run_audit_only(config)
        else:
            run_sync(
                args.source,
                config,
                dry_run=args.dry_run,
                allow_dirty=args.allow_dirty,
                allow_audit_warnings=args.allow_audit_warnings,
            )
    except AuditError as exc:
        # Exit 1 in the portfolio convention: a finding. The hits are
        # already printed above; the repo must not be committed.
        log.error("Audit gate: %s", exc)
        log.error(
            "Fix the live source (a SYNC-PRIVATE region, a replacement or "
            "a skip entry), then re-run. Override only after reading every "
            "hit: --allow-audit-warnings"
        )
        sys.exit(1)
    except HandEditError as exc:
        # Exit 2: could not run. The edits are still on disk, which is the
        # whole point — the previous behaviour destroyed them and said
        # nothing.
        log.error("Refusing to sync: %s", exc)
        log.error(
            "Those files are GENERATED. Make the change in the live "
            "~/.claude/ source instead, then re-run. To discard them and "
            "sync anyway: --allow-dirty"
        )
        sys.exit(2)
    except RedactionError as exc:
        # Exit 2 in the portfolio convention: the sync could NOT run, which
        # is not the same as "nothing to do". Half a sync is the dangerous
        # outcome here — some files rewritten, the malformed one either
        # truncated or published whole — so this aborts rather than
        # skipping the offending file and carrying on.
        log.error("Unbalanced private-region markers: %s", exc)
        log.error("Fix the markers in the live source; nothing was published.")
        sys.exit(2)
    except ConfigError as exc:
        # Exit 2: could not run. Not "healthy" and not "a finding".
        log.error("Cannot sync: %s", exc)
        sys.exit(2)

if __name__ == "__main__":
    main()
