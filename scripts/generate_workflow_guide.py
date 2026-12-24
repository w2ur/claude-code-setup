#!/usr/bin/env -S uv run --script
# /// script
# requires-python = ">=3.10"
# dependencies = ["PyYAML>=6.0"]
# ///
#
# Same block as sync.py, and it has to be here as well rather than inherited:
# this file has its own `__main__` entry point, so it can be run directly, and
# a script run by uv gets the environment ITS OWN metadata declares. It also
# imports `sync`, which is why the dependency set is identical — the two are
# kept in step by hand. See the note in sync.py about requirements.txt.
"""Generate the DATA arrays of the workflow guide from live config.

The workflow guide carries JS array literals — COMMANDS, AGENTS, SKILLS,
HOOKS, MODS (the ARRAYS tuple below is the list) — that used to be
hand-maintained and drifted from the real ~/.claude/ configuration. This
module rebuilds those arrays from the live frontmatter / settings.json / mod
manifests. The page's <head> and renderer are spliced in from
scripts/workflow-guide/. The SCENARIOS array and everything else in the guide
stay byte-for-byte untouched.

Three modes:
  --live   rewrite the arrays of the live guide (~/Dev/workflow-guide.html)
           in place, un-anonymized. This is how the live guide is maintained.
  --check  compare the live guide's arrays with what live config renders.
           Exit 0 = current, 1 = drift or owed prose, 2 = could not run.
           Writes nothing; /cleanup calls it.
  (none)   the public path, called by sync.py: render from the live guide,
           anonymize with sync.py's anonymize(), write docs/workflow-guide.html.

Field policy per array:
  * Verifiable, drift-prone fields are DERIVED from live config:
      - commands: model and effort pins (an unpinned command shows
                  "session"), agents list (from allowed-tools Agent(...))
      - agents:   model, effort, skills, memory
      - skills:   file path, preloaded (which agents declare the skill)
      - hooks:    event — every matcher it is registered under
                  (settings.json), mode (exit 2 => Blocking)
      - mods:     commands (command.run filters in hooks/*.ts*), loaded
                  (listed in CLAUDE_CODE_PLUGIN_DIRS); hooked events are
                  not derived, the prose carries them
  * Hand-written prose that cannot be derived is PRESERVED verbatim from the
    current guide for entries that already exist. The guide is bilingual, so
    every prose field has an `_en` sibling (desc/desc_en, when/when_en,
    args/args_en, agents/agents_en) and both are preserved the same way.
  * A genuinely new entry with no prior hand-written prose gets a
    "TODO: write desc" / "TODO: write desc_en" placeholder, reported back to
    the caller — and reported again by every later run while it is still
    there.

Private names are never written into this file: they reach the published
guide only through the live guide's prose, and are anonymized on the way.
"""

from __future__ import annotations

import json
import logging
import os
import re
import sys
from pathlib import Path

import yaml

# Reuse constants and the anonymizer from sync.py. sync.py is imported lazily
# from run_sync() to avoid a circular import at module load time; when this
# module is imported standalone the import below runs fine.
sys.path.insert(0, str(Path(__file__).resolve().parent))
from sync import (  # noqa: E402
    DEFAULT_SOURCE,
    REDACT_BEGIN,
    REDACT_END,
    REPO_ROOT,
    RedactionError,
    anonymize,
    build_replacements,
    load_config,
    read_hooks_config,
    redact,
    should_skip,
)

log = logging.getLogger("sync.workflow")

LIVE_GUIDE = Path.home() / "Dev" / "workflow-guide.html"
DEST_GUIDE = REPO_ROOT / "docs" / "workflow-guide.html"

# The parts of the page that are code rather than data live in this repo, as
# plain JavaScript: a guide needs no compiler, in the browser or here.
TEMPLATE_DIR = Path(__file__).resolve().parent / "workflow-guide"
HEAD_RE = re.compile(r"<head>.*?</head>", re.DOTALL)
RENDERER_MARKER = "<!-- ======= RENDERER"
RENDERER_TITLE = RENDERER_MARKER + " — source: scripts/workflow-guide/renderer.js, do NOT edit here. ======= -->"

ARROW = "→"  # → used in hook event labels

# The model field of a command with no `model:` pin in its frontmatter.
SESSION_MODEL = "session"


# ── Frontmatter / JS helpers ────────────────────────────────────


def read_redacted(path: Path, errors: str = "strict") -> str:
    """A live source without its SYNC-PRIVATE regions.

    Redacting before anything is derived is the only point where it works: a
    value copied into an array has left its markers behind. The live guide
    gets the same text, since the published copy preserves what it holds.
    """
    return redact(path.read_text(encoding="utf-8", errors=errors), origin=str(path))[0]


def read_frontmatter(path: Path) -> dict:
    """Return the YAML frontmatter of a markdown file as a dict."""
    try:
        text = read_redacted(path)
        m = re.match(r"^---\n(.*?)\n---", text, re.DOTALL)
        if not m:
            return {}
        data = yaml.safe_load(m.group(1)) or {}
    except (OSError, RedactionError):
        raise  # already names the file
    except Exception as exc:
        # safe_load raises more than YAMLError: ValueError on an impossible
        # date, KeyError or AttributeError on a bad tag.
        raise yaml.YAMLError(f"{path}: {exc}") from exc
    if not isinstance(data, dict):
        raise yaml.YAMLError(f"{path}: frontmatter is not a mapping")
    return data


def _published(source: Path, path: Path, skip) -> bool:
    """False for a source file that `skip` keeps out of the public repo."""
    return not should_skip(str(path.relative_to(source)), list(skip))


def _hidden_names(source: Path, pattern: str, skip) -> set[str]:
    """Names a published entry must not mention: those of the skipped sources.

    Both spellings of each: the one on disk and the frontmatter's. A name that
    a published source carries too is not hidden.
    """
    names: dict[bool, set[str]] = {True: set(), False: set()}
    if skip:
        for path in sorted(source.glob(pattern)):
            on_disk = path.parent.name if path.name == "SKILL.md" else path.stem
            names[_published(source, path, skip)] |= {on_disk, str(read_frontmatter(path).get("name") or on_disk)}
    return names[False] - names[True]


def js_str(value: str) -> str:
    """Encode a Python string as a JS double-quoted literal, safe inside <script>."""
    escaped = value.replace("\\", "\\\\").replace('"', '\\"')
    escaped = escaped.replace("<", "\\u003c").replace("\n", "\\n").replace("\r", "\\r")
    return '"' + escaped + '"'


def js_arr(items: list[str]) -> str:
    return "[" + ", ".join(js_str(i) for i in items) + "]"


# ── Parsing the existing guide arrays ───────────────────────────


# A field key must start at a delimiter and end at its colon, so that `desc`
# never matches `desc_en` (or a hypothetical `en_desc`) and vice versa.
_KEY_BOUNDARY = r"(?:^|[\s{,])"


def _field_str(line: str, key: str) -> str | None:
    """Return the RAW (still-escaped) contents of a `key: "..."` field."""
    m = re.search(_KEY_BOUNDARY + re.escape(key) + r':\s*"((?:[^"\\]|\\.)*)"', line)
    return m.group(1) if m else None


def _field_arr(line: str, key: str) -> str | None:
    """Return the raw `key: [ ... ]` array text (single-line arrays only)."""
    m = re.search(_KEY_BOUNDARY + re.escape(key) + r":\s*(\[[^\]]*\])", line)
    return m.group(1) if m else None


def _arr_elements(arr_text: str) -> list[str]:
    """Decode the string elements of a raw JS array literal."""
    return re.findall(r'"((?:[^"\\]|\\.)*)"', arr_text or "")


def extract_block(html: str, name: str) -> re.Match | None:
    """Match `const NAME = [\\n ... \\n];` (body captured as group 1)."""
    return re.search(r"const " + name + r" = \[\n(.*?)\n\];", html, re.DOTALL)


def parse_existing(html: str, name: str, key_field: str) -> tuple[dict, list[str]]:
    """Parse an existing array into {entry_name: raw_line} and the name order."""
    block = extract_block(html, name)
    by_name: dict[str, str] = {}
    order: list[str] = []
    if not block:
        return by_name, order
    for line in block.group(1).splitlines():
        if "{" not in line:
            continue
        entry_name = _field_str(line, key_field)
        if entry_name is None:
            continue
        by_name[entry_name] = line
        order.append(entry_name)
    return by_name, order


def order_entries(existing_order: list[str], live_names: list[str]) -> list[str]:
    """Existing entries in their current order, then new entries sorted."""
    kept = [n for n in existing_order if n in live_names]
    new = sorted(n for n in live_names if n not in existing_order)
    return kept + new


def _strip_annotation(name: str) -> str:
    """Drop a trailing ' (…)' annotation, e.g. 'troubleshooter (si L3)'."""
    return re.sub(r"\s*\(.*\)\s*$", "", name).strip()


def _preserved(prev: str | None, key: str, entry: str, todos: list[str]) -> str:
    """Return the JS literal for a hand-written prose field of an existing entry.

    The raw (still-escaped) value is kept verbatim. When the field is absent —
    typically an `_en` sibling that has never been written — report a TODO to
    the caller so the owner knows to write it, and fall back to the French
    value rather than a placeholder: the guide's renderer already falls back to
    French for a null/empty `_en`, and writing a non-empty "TODO: write
    desc_en" defeated that test, showing the literal placeholder to English
    readers instead of the perfectly good French prose.
    """
    raw = _field_str(prev, key) if prev else None
    if raw is not None:
        return '"' + raw + '"'

    todos.append(f"{entry} (needs {key})")
    if key.endswith("_en"):
        fallback = _field_str(prev, key[: -len("_en")]) if prev else None
        if fallback is not None:
            return '"' + fallback + '"'
    return js_str(f"TODO: write {key}")


def _preserved_arr(prev: str | None, key: str, derived: list[str]) -> str:
    """Return the JS literal for a derived name array.

    Keep the existing annotated list (e.g. 'troubleshooter (auto-fix)') when its
    stripped name-set still matches the derived one; otherwise re-derive.
    """
    prev_arr = _field_arr(prev, key) if prev else None
    if prev_arr is not None and {
        _strip_annotation(e) for e in _arr_elements(prev_arr)
    } == set(derived):
        return prev_arr
    return js_arr(derived)


# ── Building each array from live config ────────────────────────


def _arg_hint(raw) -> str:
    """Render an `argument-hint:` frontmatter value back to its written form.

    `argument-hint: [--dry-run | --audit-only]` is a YAML flow SEQUENCE, so
    safe_load hands back a one-element list and `str()` on it yields the Python
    repr — brackets, quotes and all — straight into the guide. The pipes are not
    YAML separators, which is why it is one element rather than three.
    """
    if raw is None:
        return ""
    if isinstance(raw, dict):
        # `[optional: canonical URL]` is a flow sequence holding a flow MAP,
        # because the colon makes YAML read `optional: ...` as a key/value.
        return ", ".join(f"{k}: {v}" for k, v in raw.items())
    if isinstance(raw, list):
        return "[" + ", ".join(_arg_hint(x) for x in raw) + "]"
    return str(raw)


def _args_with_drift_check(prev: str, arg_hint: str, entry: str, todos: list[str]) -> tuple[str, str]:
    """Preserve args/args_en, but report when the live hint has moved past them.

    Deriving these from `argument-hint` was tried and is wrong: the hint is ONE
    string in whatever language it was written, while the guide carries a French
    and an English rendering of it. Deriving overwrites whichever of the two was
    actually translated -- measured on /sync, whose French args is a translation
    of an English-written hint.

    Preserving alone was the original behaviour and left the other half of the
    hole: nothing reported that /sync-setup had gained a flag, so the guide
    advertised the old set for ever. So preserve, and raise a TODO when the live
    hint matches NEITHER stored value, which is the only cheap signal that a
    translation is now out of date.
    """
    args_val = _preserved(prev, "args", entry, todos)
    args_en_val = _preserved(prev, "args_en", entry, todos)
    if arg_hint:
        # _field_str returns the raw contents WITHOUT the surrounding quotes,
        # so compare in that shape. Comparing against js_str()'s quoted literal
        # never matched and flagged every command with an argument-hint.
        # Prose stored by hand, or before js_str escaped <, holds it literally.
        stored = {(_field_str(prev, key) or "").replace("<", "\\u003c") for key in ("args", "args_en")}
        if js_str(arg_hint)[1:-1] not in stored:
            todos.append(f"{entry} (argument-hint is now {arg_hint!r} — args/args_en still show the old set)")
    return args_val, args_en_val


def build_commands(
    source: Path, existing: dict, existing_order: list[str], skip=()
) -> tuple[list[str], list[str]]:
    lines: list[str] = []
    todos: list[str] = []
    hidden = _hidden_names(source, "agents/*.md", skip)
    live: dict[str, dict] = {}
    for f in sorted((source / "commands").glob("*.md")):
        if not _published(source, f, skip):
            continue
        fm = read_frontmatter(f)
        name = "/" + f.stem
        allowed = str(fm.get("allowed-tools", "") or "")
        named = [a.strip() for group in re.findall(r"Agent\(([^)]+)\)", allowed) for a in group.split(",")]
        agents = [a for a in named if a not in hidden]
        live[name] = {
            "arg_hint": _arg_hint(fm.get("argument-hint")),
            "agents": agents,
            # An unpinned command runs on whatever the session runs, so say so
            # rather than leave the field blank — blank reads as "unknown".
            "model": str(fm.get("model") or SESSION_MODEL),
            "effort": str(fm.get("effort") or ""),
        }

    order = order_entries(existing_order, list(live.keys()))
    for name in order:
        info = live[name]
        prev = existing.get(name)
        entry = f"command {name}"
        # args / desc / when (+ _en siblings): preserve prose, or placeholder.
        if prev:
            # args/args_en stay preserved (they are translations), but the
            # live hint is compared against them and drift is reported. Found
            # when --allow-dirty was added to /sync-setup and the guide went on
            # advertising the old two flags with nothing saying so.
            args_val, args_en_val = _args_with_drift_check(prev, info["arg_hint"], entry, todos)
            desc_val = _preserved(prev, "desc", entry, todos)
            desc_en_val = _preserved(prev, "desc_en", entry, todos)
            when_val = _preserved(prev, "when", entry, todos)
            when_en_val = _preserved(prev, "when_en", entry, todos)
        else:
            # args_en is seeded with the French `argument-hint` — the only
            # value available — so it must be reported too, or a new command
            # ships an untranslated hint to English readers with nothing
            # flagging it.
            args_val = js_str(info["arg_hint"])
            args_en_val = js_str(info["arg_hint"])
            desc_val = js_str("TODO: write desc")
            desc_en_val = js_str("TODO: write desc_en")
            when_val = js_str("TODO: write when")
            when_en_val = js_str("TODO: write when_en")
            todos.append(f"{entry} (new — needs desc/desc_en + when/when_en + args_en)")
        # agents: derive; keep existing annotated lists if the name-set matches.
        agents_val = _preserved_arr(prev, "agents", info["agents"])
        agents_en_val = _preserved_arr(prev, "agents_en", info["agents"])
        line = (
            f"  {{ name: {js_str(name)}, model: {js_str(info['model'])}, effort: {js_str(info['effort'])}, "
            f"args: {args_val}, args_en: {args_en_val}, "
            f"desc: {desc_val}, desc_en: {desc_en_val}, "
            f"agents: {agents_val}, agents_en: {agents_en_val}, "
            f"when: {when_val}, when_en: {when_en_val} }},"
        )
        lines.append(line)
    return lines, todos


def build_agents(
    source: Path, existing: dict, existing_order: list[str], skip=()
) -> tuple[list[str], list[str]]:
    lines: list[str] = []
    todos: list[str] = []
    hidden = _hidden_names(source, "skills/**/SKILL.md", skip)
    live: dict[str, dict] = {}
    for f in sorted((source / "agents").glob("*.md")):
        if not _published(source, f, skip):
            continue
        fm = read_frontmatter(f)
        name = str(fm.get("name") or f.stem)
        live[name] = {
            "model": str(fm.get("model", "") or ""),
            "effort": str(fm.get("effort") or ""),
            "skills": [s for s in fm.get("skills") or [] if str(s) not in hidden],
            "memory": bool(fm.get("memory")),
        }

    order = order_entries(existing_order, list(live.keys()))
    for name in order:
        info = live[name]
        prev = existing.get(name)
        entry = f"agent {name}"
        # model: keep an existing annotated value when its base matches live.
        if prev:
            prev_model = _field_str(prev, "model") or ""
            if _strip_annotation(prev_model) == info["model"]:
                model_val = js_str(prev_model)
            else:
                model_val = js_str(info["model"])
            desc_val = _preserved(prev, "desc", entry, todos)
            desc_en_val = _preserved(prev, "desc_en", entry, todos)
        else:
            model_val = js_str(info["model"])
            desc_val = js_str("TODO: write desc")
            desc_en_val = js_str("TODO: write desc_en")
            todos.append(f"{entry} (new — needs desc/desc_en)")
        skills_val = js_arr(info["skills"])
        memory_val = "true" if info["memory"] else "false"
        line = (
            f"  {{ name: {js_str(name)}, model: {model_val}, effort: {js_str(info['effort'])}, skills: {skills_val}, "
            f"memory: {memory_val}, desc: {desc_val}, desc_en: {desc_en_val} }},"
        )
        lines.append(line)
    return lines, todos


def build_skills(
    source: Path, existing: dict, existing_order: list[str], skip=()
) -> tuple[list[str], list[str]]:
    lines: list[str] = []
    todos: list[str] = []

    # Which agents declare each skill (for the `preloaded` field).
    preload_map: dict[str, list[str]] = {}
    for f in sorted((source / "agents").glob("*.md")):
        if not _published(source, f, skip):
            continue
        fm = read_frontmatter(f)
        agent_name = str(fm.get("name") or f.stem)
        for sk in fm.get("skills") or []:
            preload_map.setdefault(str(sk), []).append(agent_name)

    live: dict[str, dict] = {}
    for skill_md in sorted((source / "skills").glob("*/SKILL.md")):
        if not _published(source, skill_md, skip):
            continue
        fm = read_frontmatter(skill_md)
        dir_name = skill_md.parent.name
        name = str(fm.get("name") or dir_name)
        live[name] = {
            "file": f"~/.claude/skills/{dir_name}/SKILL.md",
            "preloaded": sorted(preload_map.get(name, [])),
        }

    order = order_entries(existing_order, list(live.keys()))
    for name in order:
        info = live[name]
        prev = existing.get(name)
        # preloaded: keep existing order when the name-set is unchanged.
        prev_arr = _field_arr(prev, "preloaded") if prev else None
        if prev_arr is not None and set(_arr_elements(prev_arr)) == set(info["preloaded"]):
            preloaded_val = prev_arr
        else:
            preloaded_val = js_arr(info["preloaded"])
        entry = f"skill {name}"
        if prev:
            desc_val = _preserved(prev, "desc", entry, todos)
            desc_en_val = _preserved(prev, "desc_en", entry, todos)
        else:
            desc_val = js_str("TODO: write desc")
            desc_en_val = js_str("TODO: write desc_en")
            todos.append(f"{entry} (new — needs desc/desc_en)")
        line = (
            f"  {{ name: {js_str(name)}, file: {js_str(info['file'])}, "
            f"preloaded: {preloaded_val}, desc: {desc_val}, desc_en: {desc_en_val} }},"
        )
        lines.append(line)
    return lines, todos


def _hook_event_map(source: Path) -> dict[str, list[tuple[str, str]]]:
    """Map hook name -> every (event_type, matcher) it is registered under.

    A list, not one pair: a hook may be registered under several matchers
    (secret-scan runs on Write|Edit|NotebookEdit AND on Bash), and keeping one
    pair published whichever registration settings.json happened to list last.

    Empty when the live hooks config is unusable; generate_guide() refuses to
    write in that case, so build_hooks() never publishes a "0 hooks" guide.
    """
    mapping: dict[str, list[tuple[str, str]]] = {}
    hooks = read_hooks_config(source)
    if not isinstance(hooks, dict):
        return mapping
    # A malformed entry is skipped, as in sync.own_hooks_only(): raising here
    # would abort a sync with files already written.
    for event_type, groups in hooks.items():
        if not isinstance(groups, list):
            continue
        for group in groups:
            if not isinstance(group, dict) or not isinstance(group.get("hooks"), list):
                continue
            matcher = group.get("matcher", "")
            for hook in group["hooks"]:
                cmd = hook.get("command") if isinstance(hook, dict) else None
                if not isinstance(cmd, str):
                    continue
                m = re.search(r"hooks/([^/]+)/hook\.sh", cmd)
                if m:
                    mapping.setdefault(m.group(1), []).append((event_type, matcher))
    return mapping


def build_hooks(
    source: Path, existing: dict, existing_order: list[str], skip=()
) -> tuple[list[str], list[str]]:
    lines: list[str] = []
    todos: list[str] = []
    event_map = _hook_event_map(source)

    live: dict[str, dict] = {}
    for hook_sh in sorted((source / "hooks").glob("*/hook.sh")):
        name = hook_sh.parent.name
        if not _published(source, hook_sh, skip):
            continue
        if name not in event_map:
            continue  # present on disk but not registered in settings.json
        script = read_redacted(hook_sh, errors="ignore")
        labels: list[str] = []
        for event_type, matcher in event_map[name]:
            # Refine a Bash matcher with the git sub-command the hook targets.
            if matcher == "Bash":
                if "git push" in script:
                    matcher = "Bash(git push)"
                elif "git commit" in script:
                    matcher = "Bash(git commit)"
            labels.append(f"{event_type} {ARROW} {matcher}")
        event = " · ".join(labels)
        mode = "Blocking" if "exit 2" in script else "Advisory"
        live[name] = {"event": event, "mode": mode}

    order = order_entries(existing_order, list(live.keys()))
    for name in order:
        info = live[name]
        prev = existing.get(name)
        entry = f"hook {name}"
        if prev:
            desc_val = _preserved(prev, "desc", entry, todos)
            desc_en_val = _preserved(prev, "desc_en", entry, todos)
        else:
            desc_val = js_str("TODO: write desc")
            desc_en_val = js_str("TODO: write desc_en")
            todos.append(f"{entry} (new — needs desc/desc_en)")
        line = (
            f"  {{ name: {js_str(name)}, event: {js_str(info['event'])}, "
            f"desc: {desc_val}, desc_en: {desc_en_val}, mode: {js_str(info['mode'])} }},"
        )
        lines.append(line)
    return lines, todos


# A command a mod answers: its `on('command.run', { command: 'x' })` filter,
# `command` anywhere in that filter object. Hooked events are deliberately not
# derived: a regex keeps `tool.call` and loses the `{ tool: 'Workflow' }`
# filter that is the whole point of a guard mod, so the prose carries them.
_MOD_COMMAND = re.compile(r"""on\(\s*['"]command\.run['"]\s*,\s*\{[^}]*?\bcommand:\s*['"]([\w:-]+)['"]""")


def _loaded_mods(source: Path) -> set[str]:
    """Folder names of the mods `CLAUDE_CODE_PLUGIN_DIRS` loads from a mods/ dir.

    Matched by the `mods/<folder>` tail, never by the absolute path: the env
    names the machine's own ~/.claude, while `--source` may be a copy of it,
    and an absolute comparison marks every mod of a copy as not loaded.
    """
    try:
        data = json.loads((source / "settings.json").read_text(encoding="utf-8"))
    except (OSError, ValueError):
        return set()
    env = (data.get("env") or {}) if isinstance(data, dict) else {}
    raw = str(env.get("CLAUDE_CODE_PLUGIN_DIRS") or "")
    loaded: set[str] = set()
    for entry in raw.split(os.pathsep):
        parts = Path(entry.strip().rstrip("/")).parts
        if len(parts) >= 2 and parts[-2] == "mods":
            loaded.add(parts[-1])
    return loaded


def _mod_modules(mod_dir: Path) -> list[Path]:
    """The hooks modules a mod loads: hooks/hooks.json `modules`, as the engine reads them."""
    hooks_json = mod_dir / "hooks" / "hooks.json"
    try:
        data = json.loads(hooks_json.read_text(encoding="utf-8"))
    except (OSError, ValueError) as exc:
        raise GuideError(f"unreadable mod hooks file {hooks_json}: {exc}") from exc
    modules = data.get("modules") if isinstance(data, dict) else None
    if not isinstance(modules, list) or not all(isinstance(m, str) for m in modules):
        raise GuideError(f"mod hooks file {hooks_json} has no `modules` list")
    return [hooks_json.parent / m for m in modules]


def build_mods(
    source: Path, existing: dict, existing_order: list[str], skip=()
) -> tuple[list[str], list[str]]:
    """One entry per `mods/*/.claude-plugin/plugin.json`.

    Derived: name (manifest), commands (command.run filters), loaded (listed in
    CLAUDE_CODE_PLUGIN_DIRS). A new entry seeds desc_en from the manifest's
    description; after that both prose fields are preserved like every other
    array. A manifest that cannot be read raises GuideError: an unknown, never
    a silently shorter list.
    """
    lines: list[str] = []
    todos: list[str] = []
    loaded_mods = _loaded_mods(source)

    live: dict[str, dict] = {}
    for manifest in sorted((source / "mods").glob("*/.claude-plugin/plugin.json")):
        mod_dir = manifest.parent.parent
        if not _published(source, manifest, skip):
            continue
        try:
            data = json.loads(read_redacted(manifest))
        except (OSError, ValueError) as exc:
            raise GuideError(f"unreadable mod manifest {manifest}: {exc}") from exc
        name = data.get("name") if isinstance(data, dict) else None
        if not isinstance(name, str) or not name:
            raise GuideError(f"mod manifest {manifest} has no name")
        commands: list[str] = []
        for module in _mod_modules(mod_dir):
            try:
                text = read_redacted(module, errors="ignore")
            except OSError as exc:
                raise GuideError(f"unreadable mod module {module}: {exc}") from exc
            for cmd in _MOD_COMMAND.findall(text):
                if f"/{cmd}" not in commands:
                    commands.append(f"/{cmd}")
        live[name] = {
            "commands": commands,
            "loaded": mod_dir.name in loaded_mods,
            "description": str(data.get("description") or ""),
        }

    for name in order_entries(existing_order, list(live.keys())):
        info = live[name]
        prev = existing.get(name)
        entry = f"mod {name}"
        if prev:
            desc_val = _preserved(prev, "desc", entry, todos)
            desc_en_val = _preserved(prev, "desc_en", entry, todos)
        else:
            desc_val = js_str("TODO: write desc")
            desc_en_val = js_str(info["description"] or "TODO: write desc_en")
            todos.append(f"{entry} (new — needs desc{'' if info['description'] else '/desc_en'})")
        lines.append(
            f"  {{ name: {js_str(name)}, commands: {js_arr(info['commands'])}, "
            f"loaded: {'true' if info['loaded'] else 'false'}, "
            f"desc: {desc_val}, desc_en: {desc_en_val} }},"
        )
    return lines, todos


# ── Top-level generation ────────────────────────────────────────


class GuideError(Exception):
    """The arrays cannot be rendered — an unknown, never a clean result."""


ARRAYS = (
    ("COMMANDS", build_commands),
    ("AGENTS", build_agents),
    ("SKILLS", build_skills),
    ("HOOKS", build_hooks),
    ("MODS", build_mods),
)

# Arrays that may render empty: a machine with no mods is a normal state, and
# a guide written before MODS existed may lack the block while there is
# nothing to put in it. Any other array empty or blockless means unusable
# config or a broken guide.
MAY_BE_EMPTY = {"MODS"}

# A literal left behind by a previous write. _preserved() keeps an existing
# value verbatim, so after one write a "TODO: write desc" placeholder reads as
# prose and is never reported again — unless something looks for it.
PLACEHOLDER = "TODO: write "


def _replace_block(html: str, name: str, body_lines: list[str]) -> str:
    body = "\n".join(body_lines)
    replacement = f"const {name} = [\n{body}\n];"
    return re.sub(
        r"const " + name + r" = \[\n.*?\n\];",
        lambda _m: replacement,
        html,
        count=1,
        flags=re.DOTALL,
    )


def apply_template(html: str) -> str:
    """Return `html` with the repo's <head> and renderer spliced in.

    Everything from the renderer marker to the end of the file is replaced. A
    guide without a head, or without exactly one marker, raises GuideError: leaving it as it is
    would look like an up-to-date page while running someone else's renderer.
    """
    if not HEAD_RE.search(html):
        raise GuideError("the guide has no <head>")
    # Exactly once: with two, everything after the first would be thrown away.
    markers = html.count(RENDERER_MARKER)
    if markers != 1:
        raise GuideError(f"the guide has {markers} `{RENDERER_MARKER}` markers, not exactly one")
    head = (TEMPLATE_DIR / "head.html").read_text(encoding="utf-8").rstrip("\n")
    renderer = (TEMPLATE_DIR / "renderer.js").read_text(encoding="utf-8")
    html = HEAD_RE.sub(lambda _m: head, html, count=1)
    data = html[: html.index(RENDERER_MARKER)]
    return f"{data}{RENDERER_TITLE}\n<script>\n{renderer}</script>\n</body>\n</html>\n"


def render_arrays(source: Path, html: str, skip=()) -> tuple[str, list[str]]:
    """Return `html` with every DATA array rebuilt from live config, and the
    repo's head and renderer spliced in (see apply_template).

    `skip` is the public path's: entries whose source matches it are dropped.
    The live guide is the owner's own, and lists everything.

    Raises GuideError when the result would be vacuous: a guide missing one of
    the `const NAME = [` blocks (the substitution would silently match
    nothing), an unusable settings.json, or a live directory yielding no
    entries at all. Each of those renders a guide that looks generated and
    documents nothing. A MAY_BE_EMPTY array may render empty, and its block may
    be absent while it has no entries; absent with entries is still an error.
    """
    if read_hooks_config(source) is None:
        raise GuideError(f"no usable hooks config in {source / 'settings.json'}")

    todos: list[str] = []
    for arr_name, builder in ARRAYS:
        has_block = extract_block(html, arr_name) is not None
        if not has_block and arr_name not in MAY_BE_EMPTY:
            raise GuideError(f"the guide has no `const {arr_name} = [` block")
        block = extract_block(html, arr_name)
        if block and (REDACT_BEGIN in block.group(1) or REDACT_END in block.group(1)):
            # The rebuild drops a marker's comment line, and with it the redaction.
            raise GuideError(
                f"a SYNC-PRIVATE marker inside the generated {arr_name} array would be lost: "
                "keep the source out with `skip` instead"
            )
        by_name, order = parse_existing(html, arr_name, "name")
        body_lines, arr_todos = builder(source, by_name, order, skip)
        if not body_lines and arr_name not in MAY_BE_EMPTY:
            raise GuideError(f"live config under {source} yields no {arr_name} entries")
        if not has_block:
            if body_lines:
                raise GuideError(f"the guide has no `const {arr_name} = [` block for {len(body_lines)} entries")
            continue
        todos.extend(arr_todos)
        html = _replace_block(html, arr_name, body_lines)

    for arr_name, _builder in ARRAYS:
        block = extract_block(html, arr_name)
        if block is None:
            continue
        for line in block.group(1).splitlines():
            if PLACEHOLDER in line:
                entry = f"{arr_name.lower()[:-1]} {_field_str(line, 'name') or '?'}"
                if not any(t.startswith(entry + " ") for t in todos):
                    todos.append(f"{entry} (placeholder prose still in the guide)")
    return apply_template(html), todos


def generate_guide(
    source: Path, replacements, patterns, dry_run: bool, *, skip
) -> tuple[list[str], bool | None]:
    """Rewrite docs/workflow-guide.html DATA arrays from live config.

    Returns (TODO notes for genuinely new entries, whether the destination is
    stale). The staleness flag is only meaningful under --dry-run; callers fold
    it into a single reported count so there is one staleness signal, not two.
    None means the guide could not be generated: unknown, never up to date.
    """
    if not LIVE_GUIDE.exists():
        log.warning("Skipping %s (live guide not found: %s)", DEST_GUIDE.relative_to(REPO_ROOT), LIVE_GUIDE)
        return [], None

    # A guide rebuilt from a missing/empty/malformed settings.json would render
    # "0 hooks" and drop every HOOKS entry without warning, while README.md
    # still claims four. Leave the published guide alone instead.
    try:
        html, all_todos = render_arrays(source, LIVE_GUIDE.read_text(encoding="utf-8"), skip)
    except GuideError as exc:
        log.warning("Skipping %s (%s; existing guide left untouched)", DEST_GUIDE.relative_to(REPO_ROOT), exc)
        return [], None

    anonymized, _count = anonymize(html, replacements, patterns, origin=str(LIVE_GUIDE))

    rel = DEST_GUIDE.relative_to(REPO_ROOT)
    is_stale = False
    if dry_run:
        exists = DEST_GUIDE.exists()
        current = DEST_GUIDE.read_text(encoding="utf-8") if exists else ""
        if not exists:
            status = "would create"
        elif anonymized != current:
            status = "would update"
        else:
            status = "up to date"
        is_stale = status != "up to date"
        log.info("  workflow-guide.html %s %s (%s)", ARROW, rel, status)
    else:
        DEST_GUIDE.parent.mkdir(parents=True, exist_ok=True)
        DEST_GUIDE.write_text(anonymized, encoding="utf-8")
        log.info("  generated %s", rel)

    return all_todos, is_stale


# ── The live guide: written in place, un-anonymized ─────────────


def write_live(source: Path, guide: Path) -> list[str]:
    """Rewrite the generated parts of the live guide in place. Returns the TODOs.

    No anonymization: this is the owner's own file, and the published copy is
    anonymized later by generate_guide(). Everything outside the arrays, the
    head and the renderer (the prose header, SCENARIOS) is left byte-for-byte.
    """
    if not guide.exists():
        raise GuideError(f"live guide not found: {guide}")
    html, todos = render_arrays(source, guide.read_text(encoding="utf-8"))
    guide.write_text(html, encoding="utf-8")
    return todos


def check_live(source: Path, guide: Path) -> tuple[int, list[str]]:
    """Compare the live guide with what live config and the template render.

    Returns (exit code, report lines). 0 = the arrays are current and carry no
    owed prose; 1 = drift or owed prose (a finding); 2 = could not run. Never
    writes. A malformed guide or config is 2, never 0: a check that cannot
    render has not seen a clean guide.
    """
    try:
        if not guide.exists():
            raise GuideError(f"live guide not found: {guide}")
        current = guide.read_text(encoding="utf-8")
        rendered, todos = render_arrays(source, current)
    except Exception as exc:  # see main(): any type, all of it unknown
        return 2, [f"could not run: {type(exc).__name__}: {exc}"]

    report: list[str] = []
    for arr_name, _builder in ARRAYS:
        now_block, want_block = extract_block(current, arr_name), extract_block(rendered, arr_name)
        if now_block is None or want_block is None:
            continue  # a MAY_BE_EMPTY block absent with nothing to render
        now = now_block.group(1).splitlines()
        want = want_block.group(1).splitlines()
        if now == want:
            continue
        now_by = {_field_str(line, "name"): line for line in now}
        want_by = {_field_str(line, "name"): line for line in want}
        changed = sorted(
            (str(n) for n in now_by.keys() | want_by.keys() if now_by.get(n) != want_by.get(n)),
        )
        report.append(f"drift in {arr_name}: {', '.join(changed) or 'entry order'}")
    if apply_template(current) != current:
        report.append("drift in head or renderer (the source is scripts/workflow-guide/)")
    report.extend(f"owed prose: {t}" for t in todos)
    return (1 if report else 0), report


def main() -> int:
    import argparse

    logging.basicConfig(level=logging.INFO, format="%(levelname)s  %(message)s")
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    mode = parser.add_mutually_exclusive_group()
    mode.add_argument(
        "--live", action="store_true",
        help=f"rewrite the arrays of {LIVE_GUIDE} in place, un-anonymized",
    )
    mode.add_argument(
        "--check", action="store_true",
        help="exit 0 if the live guide's arrays are current, 1 on drift or owed prose, 2 if it could not run",
    )
    parser.add_argument("--dry-run", action="store_true", help="public mode only: report, write nothing")
    parser.add_argument("--source", type=Path, default=DEFAULT_SOURCE)
    parser.add_argument("--guide", type=Path, default=LIVE_GUIDE, help="the live guide (--live / --check)")
    args = parser.parse_args()

    if args.check:
        code, report = check_live(args.source, args.guide)
        for line in report:
            print(line, file=sys.stderr if code == 2 else sys.stdout)
        if code == 0:
            print(f"no drift: {args.guide}")
        return code

    # Every type, as in sync.run_sync(): a wrong-typed value (`skills: 5`)
    # raises whatever the builder happens to hit, and an uncaught exception
    # exits 1, the code that means "a finding".
    try:
        if args.live:
            todos = write_live(args.source, args.guide)
            log.info("rewrote the generated parts of %s", args.guide)
        else:
            config = load_config(Path(__file__).resolve().parent / "anonymization.yaml")
            replacements = build_replacements(config["replacements"])
            patterns = config.get("patterns")
            todos, stale = generate_guide(
                args.source, replacements, patterns, args.dry_run, skip=config.get("skip") or []
            )
            if stale is None:
                return 2
    except Exception as exc:
        log.error("could not run: %s: %s", type(exc).__name__, exc)
        return 2
    if todos:
        log.info("Entries needing hand-written prose:")
        for t in todos:
            log.info("  - %s", t)
    return 0


if __name__ == "__main__":
    sys.exit(main())
