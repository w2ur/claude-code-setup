#!/usr/bin/env python3
"""Tests for the workflow-guide generator's field parsing.

The guide is bilingual: every prose field sits next to an `_en` sibling on the
same raw array line. The field matchers must therefore be exact — an
unanchored `desc` matcher happily captures a neighbouring key that merely ends
in `desc`, which would silently swap the two languages.

Run with: pytest scripts/test_generate_workflow_guide.py
"""

from __future__ import annotations

import json
import re
from pathlib import Path

import pytest

import generate_workflow_guide as guide_module
from generate_workflow_guide import (
    GuideError,
    _args_with_drift_check,
    _field_arr,
    js_str,
    _field_str,
    _preserved,
    apply_template,
    build_agents,
    build_commands,
    build_hooks,
    build_mods,
    check_live,
    parse_existing,
    write_live,
)

COMMAND_LINE = (
    '  { name: "/audit", args: "[URL]", args_en: "[URL]", '
    'desc: "Lance les agents.", desc_en: "Runs the agents.", '
    'agents: ["docs-checker"], agents_en: ["docs-checker"], '
    'when: "Avant un release", when_en: "Before a release" },'
)


@pytest.mark.parametrize(
    ("key", "expected"),
    [
        ("desc", "Lance les agents."),
        ("desc_en", "Runs the agents."),
        ("when", "Avant un release"),
        ("when_en", "Before a release"),
        ("args", "[URL]"),
        ("args_en", "[URL]"),
        ("name", "/audit"),
    ],
)
def test_field_str_disambiguates_a_key_from_its_en_sibling(key, expected):
    assert _field_str(COMMAND_LINE, key) == expected


def test_field_str_requires_the_key_to_start_at_a_delimiter():
    """Regression guard: an unanchored matcher captures any key ending in `desc`."""
    line = '  { name: "x", en_desc: "WRONG", desc: "RIGHT" },'
    assert _field_str(line, "desc") == "RIGHT"


def test_field_arr_disambiguates_a_key_from_its_en_sibling():
    line = '  { agents: ["fr-one"], agents_en: ["en-one"] },'
    assert _field_arr(line, "agents") == '["fr-one"]'
    assert _field_arr(line, "agents_en") == '["en-one"]'


def test_field_arr_requires_the_key_to_start_at_a_delimiter():
    line = '  { prev_agents: ["WRONG"], agents: ["RIGHT"] },'
    assert _field_arr(line, "agents") == '["RIGHT"]'


def test_missing_en_sibling_falls_back_to_french_and_is_reported():
    """The guide documents `_en` falling back to French; a non-empty placeholder
    defeated the renderer's null/empty test and shipped 'TODO: write desc_en'
    to English readers."""
    todos: list[str] = []
    line = '  { name: "/x", desc: "Prose FR" },'
    assert _preserved(line, "desc", "command /x", todos) == '"Prose FR"'
    assert todos == []
    assert _preserved(line, "desc_en", "command /x", todos) == '"Prose FR"'
    assert todos == ["command /x (needs desc_en)"]


def test_missing_field_with_no_french_sibling_still_gets_a_placeholder():
    todos: list[str] = []
    line = '  { name: "/x", desc: "Prose FR" },'
    assert _preserved(line, "when_en", "command /x", todos) == '"TODO: write when_en"'
    assert _preserved(line, "when", "command /x", todos) == '"TODO: write when"'
    assert todos == ["command /x (needs when_en)", "command /x (needs when)"]


def _write_command(tmp_path: Path, stem: str, body: str) -> Path:
    (tmp_path / "commands").mkdir(exist_ok=True)
    path = tmp_path / "commands" / f"{stem}.md"
    path.write_text(body, encoding="utf-8")
    return path


def test_build_commands_preserves_both_languages(tmp_path):
    _write_command(
        tmp_path,
        "audit",
        "---\nargument-hint: '[URL]'\nallowed-tools: Agent(docs-checker)\n---\nbody\n",
    )
    html = f"const COMMANDS = [\n{COMMAND_LINE}\n];"
    existing, order = parse_existing(html, "COMMANDS", "name")
    lines, todos = build_commands(tmp_path, existing, order)

    assert todos == []
    assert len(lines) == 1
    assert _field_str(lines[0], "desc") == "Lance les agents."
    assert _field_str(lines[0], "desc_en") == "Runs the agents."
    assert _field_str(lines[0], "when_en") == "Before a release"
    assert _field_arr(lines[0], "agents_en") == '["docs-checker"]'


def test_build_commands_flags_a_new_entry_in_both_languages(tmp_path):
    _write_command(tmp_path, "brand-new", "---\nargument-hint: '[x]'\n---\nbody\n")
    lines, todos = build_commands(tmp_path, {}, [])

    assert _field_str(lines[0], "desc") == "TODO: write desc"
    assert _field_str(lines[0], "desc_en") == "TODO: write desc_en"
    # args_en is seeded from the French argument-hint, so it needs reporting too.
    assert _field_str(lines[0], "args_en") == "[x]"
    assert todos == [
        "command /brand-new (new — needs desc/desc_en + when/when_en + args_en)"
    ]


# ── Model/effort pins and the live guide (--live / --check) ─────

GUIDE_TEMPLATE = """<html><head><title>guide</title></head>
<!-- prose header the generator must never touch -->
<script id="workflow-data">
const COMMANDS = [
{commands}
];

const AGENTS = [
{agents}
];

const SKILLS = [
{skills}
];

const HOOKS = [
{hooks}
];

const MODS = [
{mods}
];

const SCENARIOS = [
  {{ id:"x", tool:"/code-review high" }}
];
</script>
<!-- ======= RENDERER ======= -->
<script>old renderer</script>
</html>
"""


def _live_source(tmp_path: Path) -> Path:
    """A minimal live ~/.claude: one command, agent, skill and hook each."""
    src = tmp_path / "claude"
    (src / "commands").mkdir(parents=True)
    (src / "commands" / "audit.md").write_text(
        "---\nmodel: sonnet\nargument-hint: '[URL]'\nallowed-tools: Agent(docs-checker)\n---\n",
        encoding="utf-8",
    )
    (src / "agents").mkdir()
    (src / "agents" / "troubleshooter.md").write_text(
        "---\nname: troubleshooter\nmodel: inherit\neffort: high\nskills: [conv]\nmemory: project\n---\n",
        encoding="utf-8",
    )
    (src / "skills" / "conv").mkdir(parents=True)
    (src / "skills" / "conv" / "SKILL.md").write_text("---\nname: conv\n---\n", encoding="utf-8")
    (src / "hooks" / "secret-scan").mkdir(parents=True)
    (src / "hooks" / "secret-scan" / "hook.sh").write_text("exit 2\n", encoding="utf-8")
    (src / "settings.json").write_text(
        json.dumps({"hooks": {"PreToolUse": [{"matcher": "Write|Edit", "hooks": [
            {"command": "~/.claude/hooks/secret-scan/hook.sh"}]}]}}),
        encoding="utf-8",
    )
    return src


def _live_guide(tmp_path: Path) -> Path:
    """A guide whose arrays hold hand-written prose and are stale on purpose."""
    guide = tmp_path / "workflow-guide.html"
    guide.write_text(
        GUIDE_TEMPLATE.format(
            commands=COMMAND_LINE,
            agents='  { name: "troubleshooter", model: "inherit", skills: [], memory: true, '
            'desc: "Diagnostique.", desc_en: "Diagnoses." },',
            skills='  { name: "conv", file: "x", preloaded: [], desc: "Charte.", desc_en: "Charter." },',
            hooks='  { name: "secret-scan", event: "old", desc: "Bloque.", desc_en: "Blocks.", mode: "Advisory" },',
            mods="",
        ),
        encoding="utf-8",
    )
    return guide


def test_build_commands_shows_the_model_pin_and_session_when_unpinned(tmp_path):
    _write_command(tmp_path, "pinned", "---\nmodel: haiku\neffort: low\n---\n")
    _write_command(tmp_path, "unpinned", "---\ndescription: x\n---\n")
    lines, _todos = build_commands(tmp_path, {}, [])
    by_name = {_field_str(line, "name"): line for line in lines}

    assert _field_str(by_name["/pinned"], "model") == "haiku"
    assert _field_str(by_name["/pinned"], "effort") == "low"
    assert _field_str(by_name["/unpinned"], "model") == "session"
    assert _field_str(by_name["/unpinned"], "effort") == ""


def test_build_agents_carries_the_effort_pin(tmp_path):
    src = _live_source(tmp_path)
    lines, _todos = build_agents(src, {}, [])
    assert _field_str(lines[0], "model") == "inherit"
    assert _field_str(lines[0], "effort") == "high"


def test_check_reports_drift_before_a_write_and_none_right_after(tmp_path):
    src, guide = _live_source(tmp_path), _live_guide(tmp_path)

    code, report = check_live(src, guide)
    assert code == 1
    assert any(line.startswith("drift in HOOKS: secret-scan") for line in report)

    assert write_live(src, guide) == []
    assert check_live(src, guide) == (0, [])


def test_write_live_touches_only_the_generated_parts_and_keeps_the_prose(tmp_path):
    src, guide = _live_source(tmp_path), _live_guide(tmp_path)
    before = guide.read_text(encoding="utf-8")
    write_live(src, guide)
    after = guide.read_text(encoding="utf-8")

    def outside(html):
        html = re.sub(r"const (COMMANDS|AGENTS|SKILLS|HOOKS|MODS) = \[\n.*?\n\];", "", html, flags=re.S)
        html = re.sub(r"<head>.*?</head>", "", html, flags=re.S)
        return html.split("<!-- ======= RENDERER")[0]

    assert outside(after) == outside(before)
    assert '"Diagnoses."' in after and '"Charter."' in after
    assert 'mode: "Blocking"' in after


def test_check_fails_on_a_hand_edited_array_entry(tmp_path):
    src, guide = _live_source(tmp_path), _live_guide(tmp_path)
    write_live(src, guide)
    html = guide.read_text(encoding="utf-8")
    guide.write_text(html.replace('model: "sonnet"', 'model: "opus"', 1), encoding="utf-8")

    assert check_live(src, guide) == (1, ["drift in COMMANDS: /audit"])


def test_check_reports_placeholder_prose_left_by_a_previous_write(tmp_path):
    """_preserved() keeps a written placeholder verbatim, so without a scan for
    it a new entry's owed prose is reported once and then never again."""
    src, guide = _live_source(tmp_path), _live_guide(tmp_path)
    _write_command(src, "brand-new", "---\n---\n")
    assert write_live(src, guide)  # the first write reports it...
    code, report = check_live(src, guide)  # ...and the check keeps reporting it
    assert code == 1
    assert "owed prose: command /brand-new (placeholder prose still in the guide)" in report


@pytest.mark.parametrize(
    "breakage",
    ["missing guide", "missing array block", "no hooks config", "empty commands dir"],
)
def test_check_is_unknown_never_clean_when_it_cannot_render(tmp_path, breakage):
    src, guide = _live_source(tmp_path), _live_guide(tmp_path)
    write_live(src, guide)
    if breakage == "missing guide":
        guide.unlink()
    elif breakage == "missing array block":
        guide.write_text(guide.read_text(encoding="utf-8").replace("const SKILLS", "const SKILZ"), encoding="utf-8")
    elif breakage == "no hooks config":
        (src / "settings.json").write_text("{}", encoding="utf-8")
    else:
        (src / "commands" / "audit.md").unlink()

    code, report = check_live(src, guide)
    assert code == 2
    assert report[0].startswith("could not run:")


def test_a_hook_registered_under_two_matchers_shows_both(tmp_path):
    """Regression: a42c34d — secret-scan is registered on Write|Edit|NotebookEdit and on
    Bash; the event map kept one pair per hook, so the guide showed only
    whichever registration settings.json listed last ("PreToolUse → Bash")."""
    (tmp_path / "hooks" / "secret-scan").mkdir(parents=True)
    (tmp_path / "hooks" / "secret-scan" / "hook.sh").write_text("exit 2\n", encoding="utf-8")
    cmd = "bash ~/.claude/hooks/secret-scan/hook.sh"
    (tmp_path / "settings.json").write_text(
        json.dumps({"hooks": {"PreToolUse": [
            {"matcher": "Write|Edit|NotebookEdit", "hooks": [{"command": cmd}]},
            {"matcher": "Bash", "hooks": [{"command": cmd}]},
        ]}}),
        encoding="utf-8",
    )
    lines, _todos = build_hooks(tmp_path, {}, [])
    assert _field_str(lines[0], "event") == "PreToolUse → Write|Edit|NotebookEdit · PreToolUse → Bash"


# ── Mods (MODS array) ───────────────────────────────────────────


def _write_mod(src: Path, name: str, register: str, description: str = "") -> Path:
    mod = src / "mods" / name
    (mod / ".claude-plugin").mkdir(parents=True)
    (mod / "hooks").mkdir()
    (mod / ".claude-plugin" / "plugin.json").write_text(
        json.dumps({"name": name, "version": "0.1.0", "description": description}), encoding="utf-8"
    )
    (mod / "hooks" / "register.tsx").write_text(register, encoding="utf-8")
    (mod / "hooks" / "hooks.json").write_text('{"modules": ["./register.tsx"]}', encoding="utf-8")
    return mod


def _plugin_dirs_env(src: Path, value: str) -> None:
    (src / "settings.json").write_text(json.dumps({"env": {"CLAUDE_CODE_PLUGIN_DIRS": value}}), encoding="utf-8")


def test_build_mods_derives_commands_and_loaded(tmp_path):
    loaded = _write_mod(
        tmp_path, "bar", "on('command.run', { command: 'bar' }, async $ => ({ text: 'x' }))\n", "A bar."
    )
    _write_mod(tmp_path, "guard", "on('tool.call', { tool: 'Workflow' }, gate)\n")
    _plugin_dirs_env(tmp_path, str(loaded))

    lines, _todos = build_mods(tmp_path, {}, [])
    by_name = {_field_str(line, "name"): line for line in lines}

    assert '"/bar"' in _field_arr(by_name["bar"], "commands")
    assert _field_arr(by_name["guard"], "commands") == "[]"
    assert "loaded: true" in by_name["bar"]
    assert "loaded: false" in by_name["guard"]


def test_build_mods_matches_loaded_by_the_mods_tail_so_a_config_copy_works(tmp_path):
    # --source may be a copy of ~/.claude while the env still names the real
    # one: an absolute-path comparison marked every mod of a copy not loaded.
    _write_mod(tmp_path, "bar", "")
    _plugin_dirs_env(tmp_path, "~/.claude/mods/bar:/elsewhere/notmods/baz")

    lines, _todos = build_mods(tmp_path, {}, [])
    assert "loaded: true" in lines[0]


def test_build_mods_seeds_desc_en_from_the_manifest_then_preserves_prose(tmp_path):
    _write_mod(tmp_path, "bar", "", "A bar above the prompt.")
    lines, todos = build_mods(tmp_path, {}, [])
    assert _field_str(lines[0], "desc_en") == "A bar above the prompt."
    assert _field_str(lines[0], "desc") == "TODO: write desc"
    assert todos == ["mod bar (new — needs desc)"]

    prev = '  { name: "bar", commands: [], loaded: false, desc: "Une barre.", desc_en: "A bar." },'
    lines, todos = build_mods(tmp_path, {"bar": prev}, ["bar"])
    assert _field_str(lines[0], "desc") == "Une barre."
    assert _field_str(lines[0], "desc_en") == "A bar."
    assert todos == []


def test_no_mods_folder_renders_an_empty_array_without_error(tmp_path):
    src, guide = _live_source(tmp_path), _live_guide(tmp_path)
    assert build_mods(src, {}, []) == ([], [])
    assert write_live(src, guide) == []
    assert check_live(src, guide) == (0, [])


def test_an_unreadable_mod_manifest_is_unknown_never_a_shorter_list(tmp_path):
    src, guide = _live_source(tmp_path), _live_guide(tmp_path)
    mod = _write_mod(src, "broken", "")
    (mod / ".claude-plugin" / "plugin.json").write_text("{not json", encoding="utf-8")

    with pytest.raises(GuideError):
        build_mods(src, {}, [])
    code, report = check_live(src, guide)
    assert code == 2
    assert "broken" in report[0]


def test_build_mods_reads_only_the_modules_hooks_json_loads(tmp_path):
    mod = _write_mod(tmp_path, "bar", "on('command.run', { description: 'd', command: 'bar' }, h)\n")
    # A leftover module hooks.json does not list must not add a command.
    (mod / "hooks" / "old.tsx").write_text("on('command.run', { command: 'gone' }, h)\n", encoding="utf-8")

    lines, _todos = build_mods(tmp_path, {}, [])
    assert _field_arr(lines[0], "commands") == '["/bar"]'


def test_a_mod_with_no_hooks_json_is_unknown(tmp_path):
    mod = _write_mod(tmp_path, "bar", "")
    (mod / "hooks" / "hooks.json").unlink()
    with pytest.raises(GuideError):
        build_mods(tmp_path, {}, [])


def _guide_without_mods_block(tmp_path: Path) -> Path:
    guide = _live_guide(tmp_path)
    html = guide.read_text(encoding="utf-8")
    guide.write_text(re.sub(r"\nconst MODS = \[\n.*?\n\];\n", "\n", html, flags=re.S), encoding="utf-8")
    assert "const MODS" not in guide.read_text(encoding="utf-8")
    return guide


def test_a_guide_older_than_mods_still_renders_when_there_are_none(tmp_path):
    src, guide = _live_source(tmp_path), _guide_without_mods_block(tmp_path)
    assert write_live(src, guide) == []
    assert check_live(src, guide) == (0, [])


def test_a_guide_older_than_mods_is_unknown_when_mods_exist(tmp_path):
    src, guide = _live_source(tmp_path), _guide_without_mods_block(tmp_path)
    _write_mod(src, "bar", "")
    code, report = check_live(src, guide)
    assert code == 2
    assert "MODS" in report[0]


# ── Head and renderer, spliced from scripts/workflow-guide/ ──────


def test_template_replaces_the_compiler_with_the_repo_renderer_and_is_stable(tmp_path):
    # Regression: the published guide shipped JSX plus a 386 KB compiler that
    # every visitor downloaded and ran before anything was drawn.
    old = (
        '<html><head><script src="x/babel.min.js"></script></head>\n<body>\n'
        '<script>const SCENARIOS = [];</script>\n'
        '<!-- ======= RENDERER ======= -->\n<script type="text/babel">old</script>\n</body></html>\n'
    )
    new = apply_template(old)

    assert "babel" not in new
    assert 'rel="icon"' in new
    assert "const SCENARIOS = [];" in new
    assert "ReactDOM.render(h(App)" in new
    assert apply_template(new) == new


@pytest.mark.parametrize("html", ["<html><head></head></html>", "<!-- ======= RENDERER ======= -->"])
def test_template_refuses_a_guide_it_cannot_splice(html):
    with pytest.raises(GuideError):
        apply_template(html)


def test_check_reports_a_hand_edited_renderer(tmp_path):
    src, guide = _live_source(tmp_path), _live_guide(tmp_path)
    write_live(src, guide)
    html = guide.read_text(encoding="utf-8")
    guide.write_text(html.replace("function App()", "function App2()", 1), encoding="utf-8")

    code, report = check_live(src, guide)
    assert code == 1
    assert report == ["drift in head or renderer (the source is scripts/workflow-guide/)"]


def test_the_published_guide_carries_the_current_head_and_renderer():
    published = (Path(__file__).resolve().parent.parent / "docs" / "workflow-guide.html").read_text(encoding="utf-8")
    assert apply_template(published) == published


def test_the_published_guide_drops_every_entry_the_sync_skips(tmp_path, monkeypatch):
    # Regression: the guide never read `skip`, so a private command kept out of
    # commands/ was still named and described in the published guide.
    src, live = _live_source(tmp_path), _live_guide(tmp_path)
    (src / "commands" / "private-demo.md").write_text("---\nmodel: opus\n---\n", encoding="utf-8")
    (src / "agents" / "secretary.md").write_text("---\nname: secretary\nskills: [conv]\n---\n", encoding="utf-8")
    (src / "skills" / "vendored").mkdir()
    (src / "skills" / "vendored" / "SKILL.md").write_text("---\nname: vendored\n---\n", encoding="utf-8")
    (src / "hooks" / "quiet").mkdir()
    (src / "hooks" / "quiet" / "hook.sh").write_text("exit 0\n", encoding="utf-8")
    settings = json.loads((src / "settings.json").read_text(encoding="utf-8"))
    settings["hooks"]["Stop"] = [{"hooks": [{"command": "~/.claude/hooks/quiet/hook.sh"}]}]
    (src / "settings.json").write_text(json.dumps(settings), encoding="utf-8")
    _write_mod(src, "secretmod", "")
    dest = tmp_path / "published.html"
    monkeypatch.setattr(guide_module, "REPO_ROOT", tmp_path)
    monkeypatch.setattr(guide_module, "LIVE_GUIDE", live)
    monkeypatch.setattr(guide_module, "DEST_GUIDE", dest)
    skip = ["commands/private-demo.md", "agents/secretary.md", "skills/vendored/**", "hooks/quiet/**", "mods/secretmod/**"]

    guide_module.generate_guide(src, [], None, dry_run=False, skip=skip)

    published = dest.read_text(encoding="utf-8")
    for private in ("private-demo", "secretary", "vendored", "quiet", "secretmod"):
        assert private not in published
    for public in ('name: "/audit"', 'name: "troubleshooter"', 'name: "conv"', 'name: "secret-scan"'):
        assert public in published


def test_template_refuses_a_guide_with_two_renderer_markers():
    # Regression: everything after the first marker was thrown away, data and all.
    html = (
        "<html><head></head>\n<!-- ======= RENDERER ======= -->\n<script>const SCENARIOS = [];</script>\n"
        "<!-- ======= RENDERER ======= -->\n</html>\n"
    )
    with pytest.raises(GuideError, match="2"):
        apply_template(html)


@pytest.mark.parametrize("marker", ["SYNC-PRIVATE:BEGIN", "SYNC-PRIVATE:END"])
def test_a_private_marker_inside_a_generated_array_is_refused(tmp_path, marker):
    # Regression: rebuilding an array drops a comment line, so the markers
    # vanished and what they enclosed was published.
    src, live = _live_source(tmp_path), _live_guide(tmp_path)
    html = live.read_text(encoding="utf-8")
    live.write_text(html.replace("const COMMANDS = [\n", f"const COMMANDS = [\n  // {marker}\n"), encoding="utf-8")

    code, report = check_live(src, live)

    assert code == 2
    assert "SYNC-PRIVATE" in report[0] and "COMMANDS" in report[0]


def test_js_str_cannot_end_the_script_or_break_the_line():
    # Regression: a description holding </script> closed the data script, and a
    # newline made an unterminated string literal.
    out = js_str('a </script> b\nc\r')
    assert "<" not in out and "\n" not in out and "\r" not in out
    assert json.loads(out) == 'a </script> b\nc\r'


def test_an_argument_hint_stored_with_a_literal_angle_bracket_is_not_drift():
    # The live guide holds hints written before < was escaped.
    todos: list[str] = []
    _args_with_drift_check('  { name: "/x", args: "<path>", args_en: "<path>" },', "<path>", "command /x", todos)
    assert todos == []


def _publish(tmp_path, monkeypatch, src, live, *, patterns=None, skip=()) -> str:
    """The published guide, generated from `src` and `live` into tmp_path."""
    dest = tmp_path / "published.html"
    monkeypatch.setattr(guide_module, "REPO_ROOT", tmp_path)
    monkeypatch.setattr(guide_module, "LIVE_GUIDE", live)
    monkeypatch.setattr(guide_module, "DEST_GUIDE", dest)
    guide_module.generate_guide(src, [], patterns, dry_run=False, skip=skip)
    return dest.read_text(encoding="utf-8")


def test_a_private_name_behind_an_escaped_bracket_is_not_published(tmp_path, monkeypatch):
    # Regression: js_str escaped < before the rules ran, and `\bprivapp\b` does
    # not match in `\u003cprivapp`. Both the derived hint and the prose a
    # previous --live already escaped have to come out clean.
    src, live = _live_source(tmp_path), _live_guide(tmp_path)
    _write_command(src, "pick", '---\nargument-hint: "<privapp | other>"\n---\n')
    write_live(src, live)
    assert "\\u003cprivapp" in live.read_text(encoding="utf-8")
    _write_command(src, "fresh", '---\nargument-hint: "<privapp | new>"\n---\n')

    published = _publish(tmp_path, monkeypatch, src, live, patterns={r"\bprivapp\b": "my-demo-app"})

    assert "privapp" not in published
    assert "\\u003cmy-demo-app | other>" in published
    assert "\\u003cmy-demo-app | new>" in published


def test_what_a_private_region_holds_is_never_derived(tmp_path, monkeypatch):
    # Regression: frontmatter was parsed with its markers still in, so the
    # value of a redacted line went into an array, where no marker follows it.
    src, live = _live_source(tmp_path), _live_guide(tmp_path)
    _write_command(
        src, "block", "---\n# SYNC-PRIVATE:BEGIN\nargument-hint: '[hush-block]'\n# SYNC-PRIVATE:END\nmodel: opus\n---\n"
    )
    _write_command(src, "inline", "---\nargument-hint: '[aSYNC-PRIVATE:BEGIN|hush-inlineSYNC-PRIVATE:END]'\n---\n")
    _write_mod(
        src, "bar", "// SYNC-PRIVATE:BEGIN\non('command.run', { command: 'hush-mod' }, h)\n// SYNC-PRIVATE:END\n"
    )

    published = _publish(tmp_path, monkeypatch, src, live)
    write_live(src, live)

    assert "hush" not in published
    # The live guide too: its prose is what the next publication preserves.
    assert "hush" not in live.read_text(encoding="utf-8")
    assert 'name: "/block", model: "opus"' in published
    assert 'args: "[a]"' in published


def test_a_published_entry_does_not_name_a_skipped_skill_or_agent(tmp_path, monkeypatch):
    # Regression: a skipped source had no entry of its own, but the agent or
    # command that uses it still listed its name.
    src, live = _live_source(tmp_path), _live_guide(tmp_path)
    (src / "agents" / "helper.md").write_text(
        "---\nname: helper\nskills: [conv, hush-dir, hush-name, elsewhere]\n---\n", encoding="utf-8"
    )
    (src / "skills" / "hush-dir").mkdir()
    (src / "skills" / "hush-dir" / "SKILL.md").write_text("---\nname: hush-name\n---\n", encoding="utf-8")
    (src / "agents" / "hush-agent.md").write_text("---\nname: hush-agent\n---\n", encoding="utf-8")
    _write_command(src, "audit", "---\nallowed-tools: Agent(docs-checker, hush-agent), Agent(hush-agent)\n---\n")
    write_live(src, live)
    assert live.read_text(encoding="utf-8").count("hush") > 4  # the owner's own guide lists everything

    published = _publish(tmp_path, monkeypatch, src, live, skip=["skills/hush-dir/**", "agents/hush-agent.md"])

    assert "hush" not in published
    assert 'skills: ["conv", "elsewhere"]' in published
    assert 'agents: ["docs-checker"]' in published
