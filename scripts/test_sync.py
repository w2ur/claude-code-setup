#!/usr/bin/env python3
"""Tests for sync.py's guards around the live settings.json and the audit.

The hooks surface (hooks/settings.hooks.json + the guide's HOOKS array) is
derived entirely from the live settings.json. Every failure mode of that one
file used to be silent: a missing `hooks` key published `{"hooks": {}}` and a
guide rendering "0 hooks" while README.md still claimed four, and a malformed
file raised after 23 files had already been written.

Run with: pytest scripts/test_sync.py
"""

from __future__ import annotations

import json
import stat
import subprocess
import unicodedata
from pathlib import Path

import pytest

import generate_workflow_guide as guide
import sync
from sync import anonymize, audit_files, discover_files, generate_hooks_settings, read_hooks_config, redact
from test_generate_workflow_guide import _live_guide, _live_source

VALID_HOOKS = {
    "PreToolUse": [
        {
            "matcher": "Bash",
            "hooks": [{"type": "command", "command": "~/.claude/hooks/secret-scan/hook.sh"}],
        }
    ]
}


def _write_settings(tmp_path: Path, body: str) -> Path:
    (tmp_path / "settings.json").write_text(body, encoding="utf-8")
    return tmp_path


# ── File discovery ──────────────────────────────────────────────


def test_discover_files_skips_account_synced_skills(tmp_path):
    # skills/synced/ holds account-synced third-party skills (never ours to
    # publish); a real one nests deeper, e.g. skills/synced/some-vendor/skill/SKILL.md.
    # Uses the shipped example config's own `skip` list, not a hand-written
    # one here, so this test fails until anonymization.example.yaml actually
    # excludes the directory.
    config = sync.load_config(Path(__file__).resolve().parent / "anonymization.example.yaml")

    source = tmp_path / "live"
    synced = source / "skills" / "synced" / "x" / "y"
    synced.mkdir(parents=True)
    (synced / "SKILL.md").write_text("# vendor skill\n", encoding="utf-8")
    # Positive control: a sibling skill that is NOT under skills/synced/ must
    # still be discovered. Without this, a `skip` pattern broad enough to
    # exclude all of skills/** would pass the assertion above for the wrong
    # reason — nothing would be discovered either way.
    real = source / "skills" / "real" / "skill"
    real.mkdir(parents=True)
    (real / "SKILL.md").write_text("# our skill\n", encoding="utf-8")

    pairs = discover_files(source, config["file_map"], config["skip"])

    assert pairs == [(real / "SKILL.md", sync.REPO_ROOT / "skills" / "real" / "skill" / "SKILL.md")]


def test_discover_files_publishes_a_mod_and_skips_what_the_engine_generates(tmp_path):
    # glob.glob never enters a hidden directory, so .claude-plugin/plugin.json
    # needs its own mapping — and that same rule is what keeps the engine's
    # .claude-plugin/types/ out. tsconfig.json and node_modules/ are kept out by
    # `skip`. Uses the shipped example config, like the test above.
    config = sync.load_config(Path(__file__).resolve().parent / "anonymization.example.yaml")

    mod = tmp_path / "live" / "mods" / "bar"
    for rel, body in {
        ".claude-plugin/plugin.json": '{"name": "bar"}',
        ".claude-plugin/types/claude-code/index.d.ts": "declare module 'claude-code' {}",
        "tsconfig.json": "{}",
        "hooks/hooks.json": '{"modules": ["./register.tsx"]}',
        "hooks/register.tsx": "export const register = () => {}",
        "types/index.d.ts": "export type X = 1",
        "node_modules/dep/package.json": "{}",
        "node_modules/dep/index.d.ts": "export {}",
    }.items():
        (mod / rel).parent.mkdir(parents=True, exist_ok=True)
        (mod / rel).write_text(body, encoding="utf-8")

    pairs = discover_files(tmp_path / "live", config["file_map"], config["skip"])
    published = sorted(str(src.relative_to(mod)) for src, _dest in pairs)

    assert published == [
        ".claude-plugin/plugin.json",
        "hooks/hooks.json",
        "hooks/register.tsx",
        "types/index.d.ts",
    ]
    assert (mod / ".claude-plugin" / "plugin.json", sync.REPO_ROOT / "mods" / "bar" / ".claude-plugin" / "plugin.json") in pairs


# ── read_hooks_config ───────────────────────────────────────────


def test_read_hooks_config_returns_the_hooks_mapping(tmp_path):
    _write_settings(tmp_path, json.dumps({"hooks": VALID_HOOKS, "permissions": {}}))
    assert read_hooks_config(tmp_path) == VALID_HOOKS


@pytest.mark.parametrize(
    ("label", "body"),
    [
        ("no hooks key", '{"permissions": {}}'),
        ("empty hooks", '{"hooks": {}}'),
        ("null hooks", '{"hooks": null}'),
        ("malformed json", "{ not json"),
        ("not an object", "[1, 2, 3]"),
    ],
)
def test_read_hooks_config_reports_every_unusable_shape_as_none(tmp_path, label, body):
    _write_settings(tmp_path, body)
    assert read_hooks_config(tmp_path) is None, label


def test_read_hooks_config_treats_a_missing_file_as_none(tmp_path):
    assert read_hooks_config(tmp_path) is None


# ── The artifacts stay put when the source is unusable ──────────


def test_generate_hooks_settings_leaves_the_snippet_alone(tmp_path, monkeypatch):
    dest = tmp_path / "settings.hooks.json"
    dest.write_text('{"hooks": {"PreToolUse": []}}\n', encoding="utf-8")
    before = dest.read_text(encoding="utf-8")
    monkeypatch.setattr(sync, "REPO_ROOT", tmp_path)
    monkeypatch.setattr(sync, "HOOKS_SETTINGS_DEST", dest)

    source = _write_settings(tmp_path, '{"permissions": {}}')
    assert generate_hooks_settings(source, [], None, dry_run=False) is False
    assert dest.read_text(encoding="utf-8") == before


def test_generate_hooks_settings_writes_when_the_source_is_usable(tmp_path, monkeypatch):
    dest = tmp_path / "settings.hooks.json"
    monkeypatch.setattr(sync, "REPO_ROOT", tmp_path)
    monkeypatch.setattr(sync, "HOOKS_SETTINGS_DEST", dest)

    source = _write_settings(tmp_path, json.dumps({"hooks": VALID_HOOKS}))
    generate_hooks_settings(source, [], None, dry_run=False)
    assert json.loads(dest.read_text(encoding="utf-8"))["hooks"] == VALID_HOOKS


@pytest.mark.parametrize("body", ['{"hooks": {}}', "{ not json"])
def test_generate_guide_leaves_the_published_guide_alone(tmp_path, monkeypatch, body):
    live = tmp_path / "live-guide.html"
    live.write_text("const HOOKS = [\n  { name: \"secret-scan\" },\n];", encoding="utf-8")
    dest = tmp_path / "published-guide.html"
    dest.write_text("PUBLISHED", encoding="utf-8")
    monkeypatch.setattr(guide, "REPO_ROOT", tmp_path)
    monkeypatch.setattr(guide, "LIVE_GUIDE", live)
    monkeypatch.setattr(guide, "DEST_GUIDE", dest)

    source = _write_settings(tmp_path, body)
    todos, stale = guide.generate_guide(source, [], None, dry_run=False, skip=[])

    assert (todos, stale) == ([], None)
    assert dest.read_text(encoding="utf-8") == "PUBLISHED"


# ── Audit scope ─────────────────────────────────────────────────


def _audit(tmp_path, monkeypatch, visible):
    monkeypatch.setattr(sync, "REPO_ROOT", tmp_path)
    monkeypatch.setattr(sync, "git_visible_files", lambda: visible)
    return audit_files(tmp_path, ["w2ur"])


def test_audit_scans_json_output(tmp_path, monkeypatch):
    (tmp_path / "settings.hooks.json").write_text('{"leak": "w2ur"}', encoding="utf-8")
    warnings = _audit(tmp_path, monkeypatch, {"settings.hooks.json"})
    assert len(warnings) == 1
    assert "settings.hooks.json" in warnings[0]


@pytest.mark.parametrize("name", ["register.tsx", "guard.ts", "payload_gate.py", "capture.mjs", "loader.cjs", "tool.js"])
def test_audit_scans_published_code(tmp_path, monkeypatch, name):
    (tmp_path / "mods" / "bar" / "hooks").mkdir(parents=True)
    (tmp_path / "mods" / "bar" / "hooks" / name).write_text("// w2ur", encoding="utf-8")
    warnings = _audit(tmp_path, monkeypatch, {f"mods/bar/hooks/{name}"})
    assert len(warnings) == 1


def test_audit_scans_the_scripts_folder_except_the_named_fixture(tmp_path, monkeypatch):
    (tmp_path / "scripts").mkdir()
    (tmp_path / "scripts" / "new_tool.py").write_text("# w2ur", encoding="utf-8")
    (tmp_path / "scripts" / "test_sync.py").write_text("# w2ur", encoding="utf-8")
    warnings = _audit(tmp_path, monkeypatch, {"scripts/new_tool.py", "scripts/test_sync.py"})
    assert len(warnings) == 1
    assert "scripts/new_tool.py" in warnings[0]


def test_audit_skips_gitignored_files(tmp_path, monkeypatch):
    (tmp_path / "ignored.md").write_text("w2ur", encoding="utf-8")
    assert _audit(tmp_path, monkeypatch, set()) == []


def test_audit_skips_the_owner_maintained_readme(tmp_path, monkeypatch):
    (tmp_path / "README.md").write_text("w2ur", encoding="utf-8")
    (tmp_path / "LICENSE").write_text("w2ur", encoding="utf-8")
    assert _audit(tmp_path, monkeypatch, {"README.md", "LICENSE"}) == []


def test_audit_still_flags_a_leak_in_a_synced_file(tmp_path, monkeypatch):
    (tmp_path / "commands").mkdir()
    (tmp_path / "commands" / "sync-setup.md").write_text("w2ur", encoding="utf-8")
    warnings = _audit(tmp_path, monkeypatch, {"commands/sync-setup.md"})
    assert len(warnings) == 1


def test_audit_falls_back_to_scanning_everything_outside_a_git_repo(tmp_path, monkeypatch):
    (tmp_path / "orphan.md").write_text("w2ur", encoding="utf-8")
    assert len(_audit(tmp_path, monkeypatch, None)) == 1


# ── Private-region redaction ────────────────────────────────────
#
# The guard these cover is a scope rule, not a formatting nicety: ~/.claude/
# documents personal automation pipelines — a writing one among them — that
# this repo is not about, and several of the files carrying them are otherwise
# publishable. `skip` handles the all-private file; these markers handle the
# private section inside a public one.


def test_redact_is_byte_identical_when_there_are_no_markers():
    content = "line one\nline two\n"
    assert redact(content) == (content, 0)


def test_redact_drops_a_block_region_and_its_markers():
    out, regions = redact("keep\n<!-- SYNC-PRIVATE:BEGIN -->\nsecret\n<!-- SYNC-PRIVATE:END -->\ntail\n")
    assert out == "keep\ntail\n"
    assert regions == 1


def test_redact_collapses_the_blank_line_that_preceded_a_removed_section():
    # A section cut from the middle of a Markdown file must not leave a double
    # blank behind: the published file has to read as a document, not as one
    # with a visible hole in it.
    out, _ = redact("# One\n\ntext\n\n<!-- SYNC-PRIVATE:BEGIN -->\n## Private\n<!-- SYNC-PRIVATE:END -->\n\n# Two\n")
    assert out == "# One\n\ntext\n\n# Two\n"


def test_redact_removes_only_the_marked_span_when_a_pair_closes_on_one_line():
    # The CLAUDE.md case: one clause inside a sentence that must survive.
    out, regions = redact("Ten plugins (SYNC-PRIVATE:BEGINnames, SYNC-PRIVATE:ENDthe roster).\n")
    assert out == "Ten plugins (the roster).\n"
    assert regions == 1


def test_redact_tidies_the_space_a_removed_clause_leaves_behind():
    out, _ = redact("kept SYNC-PRIVATE:BEGIN private SYNC-PRIVATE:END , tail\n")
    assert out == "kept, tail\n"


def test_redact_handles_two_inline_pairs_on_the_same_line():
    out, regions = redact("a SYNC-PRIVATE:BEGINxSYNC-PRIVATE:END b SYNC-PRIVATE:BEGINySYNC-PRIVATE:END c\n")
    assert out == "a b c\n"
    assert regions == 2


def test_redact_drops_an_inline_pair_that_wraps_the_whole_line():
    out, _ = redact("keep\nSYNC-PRIVATE:BEGIN all of it SYNC-PRIVATE:END\ntail\n")
    assert out == "keep\ntail\n"


def test_redact_ignores_an_inline_pair_inside_a_block_region():
    out, regions = redact(
        "keep\n"
        "<!-- SYNC-PRIVATE:BEGIN -->\n"
        "x SYNC-PRIVATE:BEGIN y SYNC-PRIVATE:END z\n"
        "<!-- SYNC-PRIVATE:END -->\n"
        "tail\n"
    )
    assert out == "keep\ntail\n"
    assert regions == 1


def test_redact_rejects_an_unclosed_region():
    # Fails CLOSED. Left to guess, this would truncate the file at the marker
    # and the loss would be invisible in the output.
    with pytest.raises(sync.RedactionError, match="no matching SYNC-PRIVATE:END"):
        redact("keep\n<!-- SYNC-PRIVATE:BEGIN -->\nsecret\n", origin="a.md")


def test_redact_rejects_a_stray_end():
    # The dangerous direction: read leniently, everything above the stray END
    # would be published.
    with pytest.raises(sync.RedactionError, match="no matching SYNC-PRIVATE:BEGIN"):
        redact("secret\n<!-- SYNC-PRIVATE:END -->\n", origin="a.md")


def test_redact_rejects_a_nested_region():
    with pytest.raises(sync.RedactionError, match="nested"):
        redact("<!-- SYNC-PRIVATE:BEGIN -->\n<!-- SYNC-PRIVATE:BEGIN -->\n<!-- SYNC-PRIVATE:END -->\n")


def test_redaction_error_names_the_file_and_line():
    with pytest.raises(sync.RedactionError, match=r"live/CLAUDE\.md:2"):
        redact("keep\n<!-- SYNC-PRIVATE:BEGIN -->\n", origin="live/CLAUDE.md")


def test_anonymize_redacts_before_replacing():
    # Order matters: a private paragraph must not be able to survive by being
    # laundered into something that looks publishable.
    out, count = anonymize(
        "public w2ur\nSYNC-PRIVATE:BEGIN private w2ur SYNC-PRIVATE:END\n",
        [("w2ur", "{user}")],
        None,
    )
    assert out == "public {user}\n"
    assert count == 1  # the redacted occurrence was never counted


def test_sync_writes_nothing_when_a_source_has_unbalanced_markers(tmp_path, monkeypatch):
    # The preflight is the point: a half-applied sync — some destinations
    # rewritten, the malformed one truncated — is worse than no sync at all.
    source = tmp_path / "live"
    (source / "commands").mkdir(parents=True)
    (source / "commands" / "good.md").write_text("fine\n", encoding="utf-8")
    (source / "commands" / "bad.md").write_text("x\n<!-- SYNC-PRIVATE:BEGIN -->\n", encoding="utf-8")

    repo = tmp_path / "repo"
    (repo / "commands").mkdir(parents=True)
    monkeypatch.setattr(sync, "REPO_ROOT", repo)

    config = {"replacements": {}, "file_map": {"commands/*.md": "commands/"}, "audit_patterns": ["zz-unused"]}
    with pytest.raises(sync.RedactionError):
        sync.run_sync(source, config, dry_run=False)
    assert not (repo / "commands" / "good.md").exists()


def test_redact_consumes_the_html_comment_wrapper_around_an_inline_pair():
    # Regression: marking a clause inside a Markdown paragraph means hiding the
    # markers in HTML comments, and matching only the bare tokens left the
    # `<!--` and `-->` fragments behind in the published CLAUDE.md.
    out, _ = redact("Ten plugins (<!-- SYNC-PRIVATE:BEGIN -->names, <!-- SYNC-PRIVATE:END -->the roster).\n")
    assert out == "Ten plugins (the roster).\n"


# ── Hand-edit guard ─────────────────────────────────────────────
#
# The trap: every file under a synced root is generated, so editing the repo's
# copy feels like it works and the next sync silently reverts it. These pin the
# three-way comparison that catches it without breaking the normal workflow,
# where a real sync leaves every destination dirty until the owner commits.


def _repo(tmp_path, monkeypatch):
    """A tiny git repo standing in for the real one, plus a live source."""
    source = tmp_path / "live"
    (source / "commands").mkdir(parents=True)
    repo = tmp_path / "repo"
    (repo / "commands").mkdir(parents=True)
    subprocess.run(["git", "init", "-q"], cwd=repo, check=True)
    subprocess.run(["git", "config", "user.email", "t@example.com"], cwd=repo, check=True)
    subprocess.run(["git", "config", "user.name", "T"], cwd=repo, check=True)
    monkeypatch.setattr(sync, "REPO_ROOT", repo)
    # These destinations are module-level constants derived from REPO_ROOT at
    # import time, so moving REPO_ROOT alone leaves them pointing at the real
    # repo and prune/relative_to blow up on a path outside the fixture tree.
    monkeypatch.setattr(sync, "HOOKS_SETTINGS_DEST", repo / "hooks" / "settings.hooks.json")
    monkeypatch.setattr(sync, "HOOKS_README_DEST", repo / "hooks" / "README.md")
    monkeypatch.setattr(sync, "CLAUDE_SCRIPTS_README_DEST", repo / "claude-scripts" / "README.md")
    monkeypatch.setattr(guide, "REPO_ROOT", repo)
    monkeypatch.setattr(guide, "DEST_GUIDE", repo / "docs" / "workflow-guide.html")
    monkeypatch.setattr(guide, "LIVE_GUIDE", tmp_path / "no-live-guide.html")
    # A missing live guide is an unknown and ends the run on exit 2. These
    # fixtures are about the copy loop; _guided_repo() puts the real one back.
    monkeypatch.setattr(guide, "generate_guide", lambda *_a, **_kw: ([], False))
    return source, repo


def _commit(repo):
    subprocess.run(["git", "add", "-A"], cwd=repo, check=True)
    subprocess.run(["git", "commit", "-q", "-m", "x"], cwd=repo, check=True)


def _sync(source, repo, **kw):
    sync.run_sync(
        source,
        {"replacements": {}, "file_map": {"commands/*.md": "commands/"}, "audit_patterns": ["zz-unused"]},
        **kw,
    )


def test_sync_blocks_when_a_destination_was_hand_edited(tmp_path, monkeypatch):
    source, repo = _repo(tmp_path, monkeypatch)
    (source / "commands" / "a.md").write_text("from live\n", encoding="utf-8")
    _sync(source, repo)
    _commit(repo)

    (repo / "commands" / "a.md").write_text("typed by hand\n", encoding="utf-8")
    with pytest.raises(sync.HandEditError, match="commands/a.md"):
        _sync(source, repo)
    # The edit survives: destroying it silently is the bug being fixed.
    assert (repo / "commands" / "a.md").read_text(encoding="utf-8") == "typed by hand\n"


def test_allow_dirty_overrides_the_guard(tmp_path, monkeypatch):
    source, repo = _repo(tmp_path, monkeypatch)
    (source / "commands" / "a.md").write_text("from live\n", encoding="utf-8")
    _sync(source, repo)
    _commit(repo)

    (repo / "commands" / "a.md").write_text("typed by hand\n", encoding="utf-8")
    _sync(source, repo, allow_dirty=True)
    assert (repo / "commands" / "a.md").read_text(encoding="utf-8") == "from live\n"


def test_guard_does_not_fire_on_an_uncommitted_previous_sync(tmp_path, monkeypatch):
    # The workflow that must keep working: sync, look at the diff, sync again
    # before committing. Every destination is dirty and none of it is an edit.
    source, repo = _repo(tmp_path, monkeypatch)
    (source / "commands" / "a.md").write_text("v1\n", encoding="utf-8")
    _sync(source, repo)
    _commit(repo)

    (source / "commands" / "a.md").write_text("v2\n", encoding="utf-8")
    _sync(source, repo)          # destination now dirty, matches incoming
    _sync(source, repo)          # must not raise
    assert (repo / "commands" / "a.md").read_text(encoding="utf-8") == "v2\n"


def test_guard_does_not_fire_when_only_the_live_source_moved(tmp_path, monkeypatch):
    source, repo = _repo(tmp_path, monkeypatch)
    (source / "commands" / "a.md").write_text("v1\n", encoding="utf-8")
    _sync(source, repo)
    _commit(repo)

    (source / "commands" / "a.md").write_text("v2\n", encoding="utf-8")
    _sync(source, repo)  # destination == HEAD, incoming differs: an ordinary sync
    assert (repo / "commands" / "a.md").read_text(encoding="utf-8") == "v2\n"


def test_guard_is_skipped_on_a_dry_run(tmp_path, monkeypatch):
    source, repo = _repo(tmp_path, monkeypatch)
    (source / "commands" / "a.md").write_text("from live\n", encoding="utf-8")
    _sync(source, repo)
    _commit(repo)
    (repo / "commands" / "a.md").write_text("typed by hand\n", encoding="utf-8")
    _sync(source, repo, dry_run=True)  # a preview writes nothing, so it destroys nothing


# ── Audit gate ──────────────────────────────────────────────────
#
# The audit used to print its hits and let the run finish: a leak was one
# skimmed log line away from a commit. It is now a gate: a hit in the would-be
# output stops a real run before it writes anything, and a dry run audits that
# same would-be output instead of skipping the audit altogether.


def _gated_sync(source, **kw):
    sync.run_sync(
        source,
        {"replacements": {}, "file_map": {"commands/*.md": "commands/"}, "audit_patterns": ["planted-term"]},
        **kw,
    )


def test_a_real_run_with_an_audit_hit_writes_nothing(tmp_path, monkeypatch):
    source, repo = _repo(tmp_path, monkeypatch)
    (source / "commands" / "clean.md").write_text("fine\n", encoding="utf-8")
    (source / "commands" / "leak.md").write_text("a planted-term here\n", encoding="utf-8")
    with pytest.raises(sync.AuditError):
        _gated_sync(source)
    assert not (repo / "commands" / "clean.md").exists()
    assert not (repo / "commands" / "leak.md").exists()


def test_a_dry_run_audits_the_would_be_output_and_names_the_file(tmp_path, monkeypatch, caplog):
    source, repo = _repo(tmp_path, monkeypatch)
    (source / "commands" / "leak.md").write_text("ok\na planted-term here\n", encoding="utf-8")
    with pytest.raises(sync.AuditError):
        _gated_sync(source, dry_run=True)
    assert "commands/leak.md:2" in caplog.text
    assert not (repo / "commands" / "leak.md").exists()


def test_a_clean_run_passes_the_gate_in_both_modes(tmp_path, monkeypatch):
    # Inverted control: without the planted term the same runs go through.
    source, repo = _repo(tmp_path, monkeypatch)
    (source / "commands" / "clean.md").write_text("fine\n", encoding="utf-8")
    _gated_sync(source, dry_run=True)
    _gated_sync(source)
    assert (repo / "commands" / "clean.md").read_text(encoding="utf-8") == "fine\n"


def test_allow_audit_warnings_overrides_the_gate(tmp_path, monkeypatch):
    source, repo = _repo(tmp_path, monkeypatch)
    (source / "commands" / "leak.md").write_text("a planted-term here\n", encoding="utf-8")
    _gated_sync(source, allow_audit_warnings=True)
    assert (repo / "commands" / "leak.md").exists()


def test_a_hit_already_in_the_repo_fails_a_real_run_after_the_sync(tmp_path, monkeypatch):
    # A file the sync does not write (owner-maintained or left over) is caught
    # by the on-disk audit; the run still ends non-zero so nothing is committed.
    source, repo = _repo(tmp_path, monkeypatch)
    (source / "commands" / "clean.md").write_text("fine\n", encoding="utf-8")
    (repo / "docs").mkdir()
    (repo / "docs" / "notes.md").write_text("planted-term\n", encoding="utf-8")
    with pytest.raises(sync.AuditError, match="DO NOT COMMIT"):
        _gated_sync(source)


def test_the_would_be_audit_skips_a_gitignored_destination(tmp_path, monkeypatch):
    source, repo = _repo(tmp_path, monkeypatch)
    (repo / ".gitignore").write_text("commands/ignored.md\n", encoding="utf-8")
    hits = sync.audit_outputs(
        [(repo / "commands" / "ignored.md", "planted-term"), (repo / "commands" / "kept.md", "planted-term")],
        ["planted-term"],
    )
    assert len(hits) == 1
    assert "commands/kept.md" in hits[0]


def test_main_exits_1_on_an_audit_hit(tmp_path, monkeypatch):
    source, repo = _repo(tmp_path, monkeypatch)
    (source / "commands" / "leak.md").write_text("a planted-term here\n", encoding="utf-8")
    config = tmp_path / "config.yaml"
    config.write_text(
        "replacements: {}\nfile_map:\n  'commands/*.md': 'commands/'\naudit_patterns:\n  - 'planted-term'\n",
        encoding="utf-8",
    )
    for extra in (["--dry-run"], []):
        monkeypatch.setattr("sys.argv", ["sync.py", "--source", str(source), "--config", str(config), *extra])
        with pytest.raises(SystemExit) as exc:
            sync.main()
        assert exc.value.code == 1


# ── argument-hint drift ─────────────────────────────────────────
#
# args/args_en are translations of one `argument-hint`, so they cannot be
# derived without overwriting whichever of the two was actually translated.
# They stay preserved; what was missing is any report that the hint moved.


def _entry(args, args_en):
    return f'  {{ name: "/c", args: "{args}", args_en: "{args_en}", desc: "d", desc_en: "d" }},'


def test_arg_hint_drift_is_reported(tmp_path, monkeypatch):
    source = tmp_path / "live"
    (source / "commands").mkdir(parents=True)
    (source / "commands" / "c.md").write_text(
        "---\nargument-hint: [--a | --b | --c]\n---\nbody\n", encoding="utf-8"
    )
    todos: list[str] = []
    prev = _entry("[--a | --b]", "[--a | --b]")
    args, args_en = guide._args_with_drift_check(prev, "[--a | --b | --c]", "command /c", todos)
    # Preserved, not overwritten...
    assert args == '"[--a | --b]"'
    assert args_en == '"[--a | --b]"'
    # ...but the drift is named.
    assert any("--c" in t for t in todos)


def test_no_drift_reported_when_one_side_matches_the_hint():
    # /sync's real shape: an English-written hint, a translated French args.
    todos: list[str] = []
    guide._args_with_drift_check(
        _entry("(aucun argument)", "(no arguments)"), "(no arguments)", "command /c", todos
    )
    assert todos == []


def test_arg_hint_renders_a_yaml_flow_sequence_back_to_brackets():
    # `argument-hint: [--dry-run | --audit-only]` is a flow SEQUENCE — the pipes
    # are not separators — so safe_load returns a one-element list and str() on
    # it leaked the Python repr, brackets and quotes included, into the guide.
    assert guide._arg_hint(["--dry-run | --audit-only"]) == "[--dry-run | --audit-only]"


def test_arg_hint_renders_a_flow_map():
    # `[optional: canonical URL]` — the colon makes YAML read a key/value.
    assert guide._arg_hint([{"optional": "canonical URL"}]) == "[optional: canonical URL]"


def test_arg_hint_of_a_plain_string_is_unchanged():
    assert guide._arg_hint("A | B | a task id") == "A | B | a task id"
    assert guide._arg_hint(None) == ""


# ── Foreign hooks stay out of the published snippet ─────────────


def test_generate_hooks_settings_publishes_only_hooks_from_this_setup(tmp_path, monkeypatch):
    # Regression: the snippet once carried every registration under `hooks`,
    # including a third-party binary this repo does not ship, so a reader who
    # merged the file got a hook failing on every tool call.
    dest = tmp_path / "settings.hooks.json"
    monkeypatch.setattr(sync, "REPO_ROOT", tmp_path)
    monkeypatch.setattr(sync, "HOOKS_SETTINGS_DEST", dest)
    own = {"type": "command", "command": "bash ~/.claude/hooks/secret-scan/hook.sh"}
    foreign = {"type": "command", "command": "/Users/someone/.config/other/hook claude Stop", "timeout": 10}
    hooks = {
        "PreToolUse": [{"matcher": "Bash", "hooks": [own, foreign]}],
        "PostToolUse": [{"matcher": "*", "hooks": [foreign]}],
        "Stop": [{"hooks": [foreign]}],
    }

    source = _write_settings(tmp_path, json.dumps({"hooks": hooks}))
    generate_hooks_settings(source, [], None, dry_run=False)

    assert json.loads(dest.read_text(encoding="utf-8")) == {
        "hooks": {"PreToolUse": [{"matcher": "Bash", "hooks": [own]}]}
    }


# ── "Could not run" is exit 2, never a quiet exit 0 ─────────────
#
# Regression: a missing or null `audit_patterns` skipped the pre-write leak
# gate silently (a real run would publish to the public repo ungated), and a
# run that matched no file exited 0. The portfolio convention is 0 healthy,
# 1 a finding, 2 could not run: an unknown is never "healthy".


@pytest.mark.parametrize("audit_patterns", [None, [], "absent"])
def test_run_sync_without_audit_patterns_could_not_run(tmp_path, monkeypatch, audit_patterns):
    source, repo = _repo(tmp_path, monkeypatch)
    (source / "commands" / "a.md").write_text("fine\n", encoding="utf-8")
    config = {"replacements": {}, "file_map": {"commands/*.md": "commands/"}}
    if audit_patterns != "absent":
        config["audit_patterns"] = audit_patterns
    with pytest.raises(sync.ConfigError):
        sync.run_sync(source, config, dry_run=False)
    assert not (repo / "commands" / "a.md").exists()


def test_run_sync_that_matches_no_file_could_not_run(tmp_path, monkeypatch):
    source, _repo_dir = _repo(tmp_path, monkeypatch)
    config = {"replacements": {}, "file_map": {"nothing/*.md": "x/"}, "audit_patterns": ["zz-unused"]}
    with pytest.raises(sync.ConfigError):
        sync.run_sync(source, config, dry_run=True)


@pytest.mark.parametrize("audit_patterns", [None, []])
def test_run_audit_only_without_audit_patterns_could_not_run(audit_patterns):
    with pytest.raises(sync.ConfigError):
        sync.run_audit_only({"audit_patterns": audit_patterns})


@pytest.mark.parametrize(
    "body",
    ["replacements: {}\n", "replacements: {}\nfile_map: {}\n: : :", "", "- a list\n"],
    ids=["missing-key", "invalid-yaml", "empty", "not-a-mapping"],
)
def test_load_config_that_cannot_be_used_exits_2(tmp_path, body):
    cfg = tmp_path / "c.yaml"
    cfg.write_text(body, encoding="utf-8")
    with pytest.raises(SystemExit) as exc:
        sync.load_config(cfg)
    assert exc.value.code == 2


def test_load_config_missing_file_exits_2(tmp_path):
    with pytest.raises(SystemExit) as exc:
        sync.load_config(tmp_path / "absent.yaml")
    assert exc.value.code == 2


@pytest.mark.parametrize(
    "body",
    [
        "replacements: {}\nfile_map:\n",
        "replacements:\nfile_map: {'a/*.md': 'a/'}\n",
        "replacements: {}\nfile_map: {'a/*.md': 'a/'}\naudit_patterns: ['(unclosed']\n",
        "replacements: {}\nfile_map: {'a/*.md': 'a/'}\naudit_patterns: 'a-string'\n",
        "replacements: {}\nfile_map: {'a/*.md': 'a/'}\npatterns: {'(unclosed': 'x'}\n",
        "replacements: {}\nfile_map: {'a/*.md': 'a/'}\nskip: 'a-string'\n",
    ],
    ids=["null-file-map", "null-replacements", "bad-audit-regex", "audit-not-a-list", "bad-pattern-regex", "skip-not-a-list"],
)
def test_load_config_with_an_unusable_value_exits_2(tmp_path, body):
    # Regression: a key that is present but null, or a regex that does not
    # compile, passed load_config and crashed later with a traceback, which
    # exits 1: the code that means "the audit found a leak".
    cfg = tmp_path / "c.yaml"
    cfg.write_text(body, encoding="utf-8")
    with pytest.raises(SystemExit) as exc:
        sync.load_config(cfg)
    assert exc.value.code == 2


@pytest.mark.parametrize(
    "hooks",
    [{"Stop": "not-a-list"}, {"Stop": ["not-a-dict"]}, {"Stop": [{"hooks": [{"type": "command", "command": None}]}]}],
    ids=["event-not-a-list", "group-not-a-dict", "null-command"],
)
def test_own_hooks_only_skips_malformed_entries_instead_of_raising(hooks):
    # Regression: a malformed entry raised mid-sync, after the copy loop had
    # written files; read_hooks_config's contract is to treat bad input as
    # absent, never to abort a half-applied sync.
    own = {"type": "command", "command": "bash ~/.claude/hooks/x/hook.sh"}
    hooks = {**hooks, "PreToolUse": [{"matcher": "Bash", "hooks": [own]}]}
    assert sync.own_hooks_only(hooks) == {"PreToolUse": [{"matcher": "Bash", "hooks": [own]}]}


def test_own_hooks_only_of_a_non_mapping_is_empty():
    assert sync.own_hooks_only(["not", "a", "mapping"]) == {}


# ── Executable bit ──────────────────────────────────────────────


def _is_executable(path: Path) -> bool:
    return bool(path.stat().st_mode & stat.S_IXUSR)


def test_sync_carries_the_executable_bit(tmp_path, monkeypatch, caplog):
    # Regression: destinations were written with write_text alone, so every
    # published script landed as mode 100644 and a hook registered by bare path
    # failed with "Permission denied" (exit 126, which a Stop hook ignores).
    source, repo = _repo(tmp_path, monkeypatch)
    script, plain = source / "commands" / "run.md", source / "commands" / "note.md"
    script.write_text("run\n", encoding="utf-8")
    plain.write_text("note\n", encoding="utf-8")
    script.chmod(0o755)
    _sync(source, repo)
    published = repo / "commands" / "run.md"
    assert _is_executable(published)
    assert not _is_executable(repo / "commands" / "note.md")

    # Same content, lost bit: a preview must report it as stale.
    published.chmod(0o644)
    caplog.clear()
    with caplog.at_level("INFO"):
        _sync(source, repo, dry_run=True)
    assert "Stale:        1 " in caplog.text
    assert not _is_executable(published)

    # A real run repairs it, and follows the source when the bit is dropped.
    _sync(source, repo)
    assert _is_executable(published)
    script.chmod(0o644)
    _sync(source, repo)
    assert not _is_executable(published)


# ── Nothing the guide reads may abort a half-applied sync ───────


def _guided_repo(tmp_path, monkeypatch):
    """_repo, with a live source and live guide complete enough to render."""
    generate_guide = guide.generate_guide
    _unused, repo = _repo(tmp_path, monkeypatch)
    monkeypatch.setattr(guide, "generate_guide", generate_guide)
    source = _live_source(tmp_path)
    monkeypatch.setattr(guide, "LIVE_GUIDE", _live_guide(tmp_path))
    return source, repo


@pytest.mark.parametrize(
    "broken",
    [
        {"Stop": ["not-a-dict"]},
        {"Stop": [{"hooks": [{"type": "command", "command": None}]}]},
        {"Stop": None},
        {"Stop": [{"hooks": None}]},
        {"Stop": [{"hooks": ["not-a-dict"]}]},
    ],
    ids=["string-group", "null-command", "null-event", "null-hook-list", "string-hook"],
)
def test_run_sync_survives_a_malformed_hook_entry(tmp_path, monkeypatch, broken):
    # Regression: own_hooks_only() skipped these, but generate_guide() runs
    # first and indexed the raw hooks, so the sync still aborted midway.
    source, repo = _guided_repo(tmp_path, monkeypatch)
    settings = json.loads((source / "settings.json").read_text(encoding="utf-8"))
    settings["hooks"].update(broken)
    (source / "settings.json").write_text(json.dumps(settings), encoding="utf-8")

    _sync(source, repo)

    assert "PreToolUse" in (repo / "docs" / "workflow-guide.html").read_text(encoding="utf-8")
    assert (repo / "hooks" / "settings.hooks.json").exists()


@pytest.mark.parametrize(
    ("rel", "body"),
    [
        ("commands/audit.md", b"---\ndescription: Use when: this breaks\n---\n"),
        ("commands/audit.md", b"---\njust a sentence\n---\n"),
        ("agents/troubleshooter.md", b"---\nname: caf\xe9\n---\n"),
        ("agents/troubleshooter.md", b"---\nname: 2026-99-99\n---\n"),
        ("agents/troubleshooter.md", b"---\nskills: 5\n---\n"),
        ("agents/troubleshooter.md", b"---\nskills: [{a: 1}]\n---\n"),
        ("agents/troubleshooter.md", b"---\nmemory: !!bool perhaps\n---\n"),
        (
            "settings.json",
            b'{"env": ["x"], "hooks": {"Stop": [{"hooks": [{"command": "~/.claude/hooks/secret-scan/hook.sh"}]}]}}',
        ),
    ],
    ids=[
        "invalid-yaml",
        "not-a-mapping",
        "not-utf-8",
        "impossible-date",
        "skills-not-a-list",
        "skill-not-a-string",
        "bad-bool-tag",
        "env-not-a-mapping",
    ],
)
def test_run_sync_writes_nothing_when_the_guide_cannot_read_a_source(tmp_path, monkeypatch, rel, body):
    # Regression: the error surfaced only in generate_guide(), after the copy
    # loop, as a traceback with exit 1 (the code for "the audit found a leak").
    source, repo = _guided_repo(tmp_path, monkeypatch)
    (source / "commands" / "clean.md").write_text("fine\n", encoding="utf-8")
    (source / rel).write_bytes(body)

    with pytest.raises(sync.ConfigError):
        _sync(source, repo)

    assert not (repo / "commands" / "clean.md").exists()


@pytest.mark.parametrize(
    "body",
    [b"---\nname: caf\xe9\n---\n", b"---\nname: 2026-99-99\n---\n", b"---\njust a sentence\n---\n"],
    ids=["not-utf-8", "impossible-date", "not-a-mapping"],
)
def test_run_sync_names_the_source_only_the_guide_reads(tmp_path, monkeypatch, body):
    # Regression: agents/ is outside this file_map, so only the guide reads it,
    # and the decode error reached the message without saying which file.
    # Frontmatter that is not a mapping did the same, as an AttributeError.
    source, repo = _guided_repo(tmp_path, monkeypatch)
    (source / "agents" / "troubleshooter.md").write_bytes(body)

    with pytest.raises(sync.ConfigError, match=r"troubleshooter\.md"):
        _sync(source, repo)


# ── The listing the audit trusts ────────────────────────────────


def test_audit_scans_a_file_with_a_non_ascii_name(tmp_path, monkeypatch):
    # Regression: git ls-files quotes such a path by default, the quoted form
    # never matched the real one, and the file was read as gitignored.
    _source, repo = _repo(tmp_path, monkeypatch)
    (repo / "docs").mkdir()
    (repo / "docs" / "déjà.md").write_text("planted-term\n", encoding="utf-8")
    hits = audit_files(repo, ["planted-term"])
    assert len(hits) == 1
    assert "docs/déjà.md" in hits[0]


def test_the_would_be_audit_skips_a_gitignored_non_ascii_destination(tmp_path, monkeypatch):
    _source, repo = _repo(tmp_path, monkeypatch)
    (repo / ".gitignore").write_text("commands/privé.md\n", encoding="utf-8")
    hits = sync.audit_outputs([(repo / "commands" / "privé.md", "planted-term")], ["planted-term"])
    assert hits == []


def test_an_orphan_with_a_non_ascii_name_is_pruned(tmp_path, monkeypatch):
    source, repo = _repo(tmp_path, monkeypatch)
    (source / "commands" / "a.md").write_text("fine\n", encoding="utf-8")
    orphan = repo / "commands" / "été.md"
    orphan.write_text("retired\n", encoding="utf-8")
    _sync(source, repo)
    assert not orphan.exists()


def test_a_decomposed_file_name_is_audited_and_not_pruned(tmp_path, monkeypatch):
    # On macOS git lists an NFD name in its NFC form. Compared byte for byte,
    # a published file would be skipped by the audit and deleted as an orphan.
    source, repo = _repo(tmp_path, monkeypatch)
    name = unicodedata.normalize("NFD", "déjà.md")
    (source / "commands" / name).write_text("fine\n", encoding="utf-8")
    _sync(source, repo)
    published = repo / "commands" / name
    assert published.exists()

    published.write_text("planted-term\n", encoding="utf-8")
    assert len(audit_files(repo, ["planted-term"])) == 1


# ── Null keys and unreadable sources are "could not run" ────────


@pytest.mark.parametrize("key", ["skip", "extra_files", "patterns"])
def test_run_sync_accepts_an_optional_key_left_null(tmp_path, monkeypatch, key):
    # Regression: `config.get(key, default)` returns None for a present but
    # null key, so `skip:` or `extra_files:` alone died with a traceback.
    source, repo = _repo(tmp_path, monkeypatch)
    (source / "commands" / "a.md").write_text("fine\n", encoding="utf-8")
    config = {"replacements": {}, "file_map": {"commands/*.md": "commands/"}, "audit_patterns": ["zz-unused"]}
    config[key] = None
    sync.run_sync(source, config)
    assert (repo / "commands" / "a.md").exists()


@pytest.mark.parametrize("value", ["'a-string'", "['a', 'b']"])
def test_load_config_with_extra_files_that_is_not_a_mapping_exits_2(tmp_path, value):
    cfg = tmp_path / "c.yaml"
    cfg.write_text(f"replacements: {{}}\nfile_map: {{}}\nextra_files: {value}\n", encoding="utf-8")
    with pytest.raises(SystemExit) as exc:
        sync.load_config(cfg)
    assert exc.value.code == 2


@pytest.mark.parametrize("dry_run", [True, False])
def test_a_source_that_is_not_utf8_could_not_run(tmp_path, monkeypatch, dry_run):
    # Regression: an uncaught UnicodeDecodeError exits 1, which /sync-setup
    # reads as "the audit found a leak".
    source, repo = _repo(tmp_path, monkeypatch)
    (source / "commands" / "clean.md").write_text("fine\n", encoding="utf-8")
    (source / "commands" / "latin.md").write_bytes(b"caf\xe9\n")
    with pytest.raises(sync.ConfigError, match="latin.md"):
        _sync(source, repo, dry_run=dry_run)
    assert not (repo / "commands" / "clean.md").exists()


@pytest.mark.parametrize(
    ("line", "expected"),
    [
        ("  - nested <b>x<e> item\n", "  - nested item\n"),
        ("\tkey: value <b>x<e>, more\n", "\tkey: value, more\n"),
        ("    total = 1  <b>x<e>\n", "    total = 1  \n"),
        ("a  b <b>x<e> item\n", "a  b item\n"),
        ("see <b>x<e> <b>y<e>.\n", "see.\n"),
        ("    <b>x<e> return 1\n", "    return 1\n"),
    ],
    ids=["nested-bullet", "tab-indent", "code-line-end", "spaces-elsewhere", "two-pairs", "pair-first"],
)
def test_redact_tidies_only_where_it_removed_something(line, expected):
    # Regression: an inline removal collapsed every run of spaces on the line,
    # indentation included, so a nested bullet became a top-level one.
    source = line.replace("<b>", sync.REDACT_BEGIN).replace("<e>", sync.REDACT_END)
    assert redact(source)[0] == expected


def _unspliceable(tmp_path, monkeypatch):
    """A guided repo whose live guide lost its renderer marker."""
    source, repo = _guided_repo(tmp_path, monkeypatch)
    live = guide.LIVE_GUIDE
    live.write_text(live.read_text(encoding="utf-8").replace("<!-- ======= RENDERER", "<!-- gone"), encoding="utf-8")
    return source, repo


@pytest.mark.parametrize("dry_run", [False, True])
def test_run_sync_reports_an_unspliceable_guide_as_unknown(tmp_path, monkeypatch, dry_run):
    # Regression: the guide was skipped with a warning and the sync ended as a
    # success, and a dry run counted it as current.
    source, repo = _unspliceable(tmp_path, monkeypatch)
    (source / "commands" / "clean.md").write_text("fine\n", encoding="utf-8")

    with pytest.raises(sync.ConfigError, match="workflow guide"):
        _sync(source, repo, dry_run=dry_run)

    assert (repo / "commands" / "clean.md").exists() is not dry_run
    assert not (repo / "docs" / "workflow-guide.html").exists()


def test_generator_exits_2_when_the_guide_cannot_be_spliced(tmp_path, monkeypatch):
    source, _repo_dir = _unspliceable(tmp_path, monkeypatch)
    monkeypatch.setattr(guide, "load_config", lambda _path: {"replacements": {}})
    monkeypatch.setattr("sys.argv", ["generate_workflow_guide.py", "--source", str(source)])

    assert guide.main() == 2


# ── Names behind a string escape ────────────────────────────────

NAME_RULE = {r"\bprivapp\b(?!-)": "my-demo-app"}


@pytest.mark.parametrize("escape", ["\\u003c", "\\n", "\\r", "\\t", "\\x3c", "\\\\n"])
def test_a_name_behind_a_string_escape_is_anonymized_and_audited(escape):
    # Regression: an escape ends in a letter or digit, so a \b rule saw no
    # boundary before the name: it was published and the audit said clean.
    text = f'args: "{escape}privapp | other{escape}"'

    assert sync.audit_text("x.html", text, [r"\bprivapp\b"]) != []
    assert anonymize(text, [], NAME_RULE)[0] == f'args: "{escape}my-demo-app | other{escape}"'


def test_the_audit_reads_an_escaped_letter():
    assert sync.audit_text("x.html", 'who: "Z\\u00e9lie"', ["Zélie"]) != []


def test_anonymize_leaves_escapes_and_private_use_glyphs_as_they_were():
    text = 'a \\u003c \\n \\\\n \\u00e9 \\x41 C:\\new \U0010f000 \U0010f001'
    assert anonymize(text, [], NAME_RULE) == (text, 0)


@pytest.mark.parametrize("dry_run", [False, True])
def test_a_missing_live_guide_is_unknown(tmp_path, monkeypatch, dry_run):
    # Regression: it was read as "nothing to do", and both the sync and the
    # generator ended on exit 0 with the published guide left stale.
    source, repo = _guided_repo(tmp_path, monkeypatch)
    guide.LIVE_GUIDE.unlink()
    (source / "commands" / "clean.md").write_text("fine\n", encoding="utf-8")

    with pytest.raises(sync.ConfigError, match="workflow guide"):
        _sync(source, repo, dry_run=dry_run)
    assert (repo / "commands" / "clean.md").exists() is not dry_run
    assert _generate(source, monkeypatch, "--dry-run") == 2


def _generate(source, monkeypatch, *argv) -> int:
    """Exit code of the generator run on its own."""
    monkeypatch.setattr(guide, "load_config", lambda _path: {"replacements": {}})
    monkeypatch.setattr("sys.argv", ["generate_workflow_guide.py", "--source", str(source), *argv])
    return guide.main()


# "unbalanced marker" is in the live guide, which only the publishing mode redacts.
@pytest.mark.parametrize(
    ("mode", "breakage"),
    [
        *[(mode, b) for mode in ("--dry-run", "--live", "--check") for b in ("bad agent YAML", "wrong-typed value")],
        ("--dry-run", "unbalanced marker"),
    ],
)
def test_a_source_the_generator_cannot_use_exits_2(tmp_path, monkeypatch, mode, breakage):
    # Regression: the default mode let the exception out, and a traceback exits
    # 1, the code of a finding. A wrong-typed value did it in every mode.
    source, _repo_dir = _guided_repo(tmp_path, monkeypatch)
    agent = source / "agents" / "troubleshooter.md"
    if breakage == "bad agent YAML":
        agent.write_text("---\nname: a: b\n---\n", encoding="utf-8")
    elif breakage == "wrong-typed value":
        agent.write_text("---\nskills: 5\n---\n", encoding="utf-8")
    else:
        live = guide.LIVE_GUIDE
        html = live.read_text(encoding="utf-8")
        live.write_text(html.replace("<!-- prose", f"<!-- {sync.REDACT_BEGIN} -->\n<!-- prose"), encoding="utf-8")

    assert _generate(source, monkeypatch, "--guide", str(guide.LIVE_GUIDE), mode) == 2


def test_a_skipped_source_the_guide_cannot_parse_does_not_stop_the_sync(tmp_path, monkeypatch):
    # The preflight rendered the guide without `skip`, so it failed on files
    # that are never published.
    source, repo = _guided_repo(tmp_path, monkeypatch)
    (source / "commands" / "hush.md").write_text("---\na: b: c\n---\n", encoding="utf-8")
    config = {"replacements": {}, "file_map": {"commands/*.md": "commands/"}, "audit_patterns": ["zz-unused"]}

    sync.run_sync(source, {**config, "skip": ["commands/hush.md"]})

    assert "hush" not in (repo / "docs" / "workflow-guide.html").read_text(encoding="utf-8")


def test_a_signed_folder_may_sign_and_say_nothing_else():
    """Its signature passes there and only there; any other name on the same line is still caught."""
    names, signed = ["zelie", "privapp"], {"app/": [r"\bdev\.zelie\.app\b", r"(?<=by )Zelie\b"]}
    for line in ["<string>dev.zelie.app</string>", "Made with care by Zelie"]:
        assert sync.audit_text("app/x.swift", line, names, signed) == [], line
        assert sync.audit_text("skills/x.md", line, names, signed) != [], line
        assert sync.audit_text("app/x.swift", f"{line} privapp", names, signed) != [], line
    assert sync.audit_text("app/x.swift", "/Users/zelie/app", names, signed) != []


def test_the_audit_reads_swift_and_property_lists():
    assert {"*.swift", "*.plist"} <= set(sync.AUDIT_EXTENSIONS)
