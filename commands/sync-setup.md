---
description: Sync the claude-code-setup repo from live ~/.claude/ config. Copies, anonymizes and redacts private regions, cleans stale files, updates README counts, updates workflow guide, audits for leaks. Refuses to overwrite hand-edited destinations.
argument-hint: [--dry-run | --audit-only | --allow-dirty]
model: sonnet
allowed-tools: Read, Write, Edit, Bash, Glob, Grep
---

Sync the claude-code-setup repo from the live ~/.claude/ configuration.

## The rule that governs every step below

**The arrow only points one way: `~/.claude/` → the repo.** Everything under
`commands/`, `agents/`, `skills/`, `hooks/`, `mods/` and `claude-scripts/` is generated,
so fixing something by editing the repo's copy accomplishes nothing — the next
sync reverts it. `sync.py` refuses
(exit 2) when a destination matches neither the incoming content nor HEAD,
which is what a hand edit looks like; `--allow-dirty` discards them on purpose.
Exit 2 also covers every other could-not-run case (see Step 1).

The same applies to the `SYNC-PRIVATE` markers (the `BEGIN` / `END` pair), which
drop a private section from the published copy: **they belong in the live
file**, never in the repo. Every run reports how many regions it removed and
from where — if that count drops unexpectedly, a marker was lost in an edit to
the live source. Note this file deliberately never spells the pair out
contiguously: it is a sync SOURCE, so a literal marker here would be read as a
real one. `scripts/README.md` in the repo is owner-maintained, never synced, and
carries the full syntax.

Owner-maintained files are the exception and are never synced: `README.md`,
`docs/`, `hooks/README.md`, `claude-scripts/README.md`, root-level files.

`bivouac/`, the menu-bar app, is another exception: its own repository writes it,
never `~/.claude/` and never a hand edit (Step 1b).

## Step 1: Run sync.py

```bash
cd ~/Dev/claude-code-setup && ./scripts/sync.py $0
```

If `$0` is `--dry-run` or `--audit-only`, stop after this step.

If it exits 2, the sync could not run: never read that as clean. Read the
`ERROR` line. A refusal to overwrite hand edits: do not reach for
`--allow-dirty` first; read the named files, whose change usually belongs in
`~/.claude/`, and port it there. Unbalanced private-region markers: fix them in
the live source. A config error (missing or unreadable file, a key left null, a
regex that does not compile, no `audit_patterns`, no file matching `file_map`):
fix the gitignored `anonymization.yaml`. Nothing was written in any of these cases.
One exit 2 is different: `the workflow guide is unknown` means that everything else
was synced and only `docs/workflow-guide.html` was left as it was (see Step 4).
Repair the live guide and re-run before committing.

If it exits 1, the audit gate found a pattern that must not be published, and
nothing gets committed. A hit in the would-be output means nothing was
written; a hit after writing prints `DO NOT COMMIT`. Fix the live source (a
private region, a replacement or a `skip` entry in the gitignored config) and
re-run. `--dry-run` runs the same audit, so it exits 1 on a hit too. Never
reach for `--allow-audit-warnings` without reading every hit with the owner.

## Step 1b: Refresh Bivouac

```bash
git -C ~/Dev/bivouac status --short --branch && ~/Dev/bivouac/share.sh ~/Dev/claude-code-setup
```

It replaces `bivouac/` with the last commit of the checkout, less what its
`.gitattributes` keeps out; it exits 2 when either side has uncommitted work. Run it only
from `main`. When `git diff --stat -- bivouac` shows a change, run `bivouac/test.sh`, and
check that no private repository is named: the audit cannot know that an ordinary word
is one.


`sync.py` prunes orphans: any file under a synced root
(`commands/`, `agents/`, `skills/`, `hooks/`, `mods/`, `claude-scripts/`) whose live
source has disappeared is deleted on a real run (reported on `--dry-run`) and listed under
the `── Orphans ──` section of the output. Common cases: renamed agents (e.g.,
old `architect.md` after rename to `troubleshooter.md`), deleted commands,
removed skills, retired hooks.

Just confirm the reported orphans look intentional. Owner-maintained trees
(`docs/`, `README.md`, root-level files) are never pruned.

## Step 3: Update README.md counts and names

Read `~/Dev/claude-code-setup/README.md` and verify these match reality:

1. **Commands count** in `<summary><strong>Commands (N)</strong>` — count files in `~/.claude/commands/*.md`
2. **Agents count** in `<summary><strong>Agents (N)</strong>` — count files in `~/.claude/agents/*.md`
3. **Skills count** in `<summary><strong>Skills (N)</strong>` — count files matching `~/.claude/skills/*/SKILL.md`, excluding any skill directory that contains an `UPSTREAM.md` (vendored third-party copies: credited in README "Third-party skills I use", never published, never counted; `skills/synced/` nests deeper and is never published either)
4. **Hooks count** in `<summary><strong>Hooks (N)</strong>` — count `~/.claude/hooks/*/hook.sh`, one per hook. This counts every hook shipped on disk, including one registered only per repository (`stop-tests`); `generate_workflow_guide.py` lists only the hooks registered in the global `settings.json`, so the guide can show fewer. Not `hooks/**/*.sh`: that also counts `hooks/lib/`, which holds shared helpers, not hooks
   **Mods count** in `<summary><strong>Mods (N)</strong>` — count `~/.claude/mods/*/.claude-plugin/plugin.json`, one per mod, the same glob `generate_workflow_guide.py` uses (a folder without a manifest is not a mod, and one that `skip` leaves out is not published, so not counted)
4b. **README pitch block** — `facts_fr` / `facts_en` in the `<!-- portfolio … -->` comment at the top of README.md
   restate the same counts in prose ("N commandes, N agents, N hooks…").
   They are not covered by the `<summary>` checks above and have rotted before.
   Verify them against the counts above (mods included).
5. **Commands table** — verify each command in the table exists in `~/.claude/commands/`, and each command file has a row. Add missing rows, remove stale rows.
6. **Agents table** — same check against `~/.claude/agents/`
7. **Skills list** — same check against `~/.claude/skills/*/SKILL.md`, with the same `UPSTREAM.md` exclusion
8. **Hooks list** — same check against `~/.claude/hooks/*/hook.sh` (never `hooks/lib/`; exclude hooks/scripts/ legacy directory if it exists only in the repo)
   **Mods list** — same check against `~/.claude/mods/*/.claude-plugin/plugin.json`, and each listed command matches the mod's `command.run` filters
9. **Architecture diagram** — verify command names, agent names, skill names, hook names and mod names in the ASCII art match the tables

Fix any discrepancies by editing README.md directly. Apply the anonymization rules from `scripts/anonymization.yaml` to any new content (private app names → placeholders, personal URLs → example.com, etc.).

## Step 4: Update workflow-guide.html

The live guide's arrays are generated too, by the same script: before syncing, run
`~/Dev/claude-code-setup/scripts/generate_workflow_guide.py --check`. Exit 1 means run it with `--live`,
then write the prose it lists as owed in `~/Dev/workflow-guide.html`; exit 2, or any
other code (127 when the checkout is missing), means it could not run — stop and report it. Sync once `--check` exits 0.

`sync.py` regenerates `docs/workflow-guide.html` from live config via
`scripts/generate_workflow_guide.py`: the DATA arrays (COMMANDS, AGENTS, SKILLS,
HOOKS, MODS), plus the page's `<head>` and renderer, spliced in from
`~/Dev/claude-code-setup/scripts/workflow-guide/`. It derives the verifiable
fields (agents lists, model and effort pins, skills, memory, hook events/modes,
preloaded) and preserves the hand-written prose for existing entries. An entry
whose source file matches `skip` in `anonymization.yaml` is left out of the
published guide, and so is its name in the `skills` and `agents` lists of other
entries; the live guide keeps both. Prose is not filtered, `args` included. A
guide that cannot be generated (no live guide, no `<head>`, not exactly one
renderer marker, a SYNC-PRIVATE marker inside an array, unusable `settings.json`
or mod manifest) is unknown: the sync writes everything else and exits 2. Report
it, never call the repo current. Frontmatter that cannot be parsed also exits 2,
but before anything is written.

**The guide is bilingual.** Every prose field has an `_en` sibling —
`desc`/`desc_en`, `when`/`when_en`, `args`/`args_en`, `agents`/`agents_en`.
French is canonical; a missing `_en` falls back to the French text at render
time, and the generator writes that fallback for you while still listing the
entry under `Guide TODOs`. So a TODO is a translation still owed, not a broken
guide — but do write it.

A genuinely new entry gets `TODO: write desc` / `TODO: write desc_en`
placeholders in both languages, and its `args_en` is seeded with the French
`argument-hint`; all of it is listed under `Guide TODOs` in the output.

The `SCENARIOS` array is preserved byte-for-byte: it is NOT auto-derived. If a
new command/agent/skill/hook/mod needs a description, write **both** languages,
or if SCENARIOS prose references a retired hook, edit `~/Dev/workflow-guide.html`
by hand, then re-run sync. The `<head>` and the renderer are the exception: their
source is `scripts/workflow-guide/head.html` and `renderer.js` in the repo, and
an edit made to them in `~/Dev/workflow-guide.html` is overwritten by the next
`--live`. Edit them in the repo, then run `--live`.

## Step 5: Final audit

```bash
cd ~/Dev/claude-code-setup && ./scripts/sync.py --audit-only
```

If any audit warnings appear on synced files (not README.md, which is owner-maintained), fix the anonymization before committing.

## Step 6: Present results

Show:
- Files synced (from sync.py output)
- Stale files removed
- README updates made
- Audit status
- `git diff --stat`

Propose a commit message following Conventional Commits. Do not push until the owner says so; then push it yourself with `git -C <repo> push`.
