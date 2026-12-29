# Sync Script

Copies your live `~/.claude/` configuration into this repo, applying anonymization rules to strip personal data before committing.

## Setup

```bash
cp scripts/anonymization.example.yaml scripts/anonymization.yaml
```

That is the whole setup **if you have [uv](https://docs.astral.sh/uv/)**.
`sync.py` carries [PEP 723](https://peps.python.org/pep-0723/) inline metadata
and a `#!/usr/bin/env -S uv run --script` shebang, so running it as
`./scripts/sync.py` builds its own environment on first run and reuses it
afterwards. There is no dependency step to forget and nothing installed into a
system Python.

### Without uv

`scripts/requirements.txt` is still maintained for this case:

```bash
pip install -r scripts/requirements.txt
python3 scripts/sync.py --dry-run    # invoke through python3, bypassing the shebang
```

**If that `pip install` is refused with `externally-managed-environment`**, your
Python is PEP 668-managed — Homebrew's is, and so are most distro packages.
Install into the user site instead, which leaves the managed installation
untouched:

```bash
python3 -m pip install --user --break-system-packages -r scripts/requirements.txt
```

Do not skip the step and hope. `sync.py` imports `yaml` at module scope, so a
missing PyYAML is an immediate `ModuleNotFoundError` and **the sync does not run
at all** — which also disables the sync step inside `/cleanup`, where nobody is
watching the output. That failure mode is the reason the uv path is preferred:
it has no step to skip.

The dependency is therefore declared twice — in `requirements.txt` and in
`sync.py`'s inline block. Keep them in step. There is exactly one, which is what
makes that affordable.

Edit `scripts/anonymization.yaml` with your real data — app names, URLs, domains, people. The file is gitignored and never committed.

## Usage

```bash
# Preview what would happen (no files written)
./scripts/sync.py --dry-run

# Run the sync
./scripts/sync.py

# Audit existing repo files for personal data leaks
./scripts/sync.py --audit-only

# Use a different source directory
./scripts/sync.py --source /path/to/claude-config
```

The workflow guide's reference arrays (COMMANDS, AGENTS, SKILLS, HOOKS, MODS)
are generated in the live guide as well, un-anonymized, by the same script the
sync uses for the published copy:

```bash
# Rewrite the generated parts of ~/Dev/workflow-guide.html in place
./scripts/generate_workflow_guide.py --live

# Read-only: 0 = arrays current, 1 = drift or owed prose, 2 = could not run
./scripts/generate_workflow_guide.py --check
```

Hand-written prose (`desc`, `when`, `args` and their `_en` siblings) is kept
verbatim; `--check` keeps listing an entry whose prose is still a placeholder.
An entry whose source file matches `skip` in `anonymization.yaml` is left out
of the published guide (the live guide keeps it), and so is its name in the
`skills` and `agents` lists of the entries that use it. A `SYNC-PRIVATE` region
of a source is removed before anything is derived from it. Prose already in the
live guide, `args` included, is not filtered: edit it there.

SCENARIOS is never generated. The page's `<head>` and renderer come from
`scripts/workflow-guide/` and are spliced into both guides: edit them there, an
edit made in a generated guide is overwritten. The renderer is hand-written
`React.createElement` calls, so there is no build step and the browser downloads
no compiler.

These read `python scripts/sync.py` until 2026-08-17. That form was already
broken on the machine this repo is synced from — there is no bare `python` on
it, only `python3` — and it bypasses the shebang, which is now what selects the
interpreter.

## Tests

```bash
uv run --with pytest --with PyYAML pytest scripts/ -q
```

`pytest` is deliberately absent from `requirements.txt`: that file is the
runtime dependency list for people running the sync, and adding a test-only
package would make every such person install it.

## The direction of the arrow

**Everything under a synced root is generated.** `commands/`, `agents/`,
`skills/`, `hooks/`, `mods/` and `claude-scripts/` are an image of `~/.claude/`; the live
file is the only input. Editing the repo's copy feels like it works — the file
changes, the tests pass, the diff reads right — and the next sync reverts it,
because nothing ever read it.

The sync refuses to do that silently. Before writing anything it compares each
destination against **both** the content it is about to write and the content
committed at HEAD, and stops with exit 2 if a file matches neither, which is
what a hand edit looks like. Dirtiness alone is not the signal: a real sync
leaves every destination dirty until you review and commit, and re-running must
stay free. `--allow-dirty` overrides it, for the one honest case — deliberately
throwing those edits away.

So: make the change in `~/.claude/`, then re-run. The owner-maintained files
(`README.md`, `docs/`, `hooks/README.md`, `claude-scripts/README.md`,
root-level files) are the exception — they are edited here and never synced.

## Private regions

Some live files are mostly publishable with a section that is not. A region
between `SYNC-PRIVATE:BEGIN` and `SYNC-PRIVATE:END` is dropped from the
published copy, markers included:

```markdown
Public sentence that stays.
<!-- SYNC-PRIVATE:BEGIN -->
A paragraph that never reaches the repo.
<!-- SYNC-PRIVATE:END -->
```

A pair that opens and closes on one line cuts just that span, so a single
clause can be removed from the middle of a sentence without reflowing the
paragraph. The tokens work in any comment syntax — a line only has to contain
one — and an HTML-comment wrapper is consumed along with the marker.

Two properties worth knowing. **The markers live in the live source**, never in
the repo, which is the same rule as above: a marker added to the repo's copy
does nothing at all. And **unbalanced markers are fatal** — an unclosed BEGIN
would truncate a file invisibly, a stray END would publish everything above it,
so the sync validates every source up front and aborts before writing anything.
Every run reports how many regions it removed and from which files, because a
deletion nobody is told about is indistinguishable from a file that was never
marked.

Use `skip` instead when the whole file is private; markers are for a private
section inside a public file.

One consequence: a live file that *documents* this mechanism cannot spell the
marker pair out contiguously, because the sync would read it as a real marker.
The failure is loud and safe — an unbalanced pair aborts the run before
anything is written — but it is why `~/.claude/commands/sync-setup.md` refers to
them obliquely and this file, which is owner-maintained and never synced, can
show them in full.

## How it works

1. Reads `anonymization.yaml` for replacement rules
2. Copies files from `~/.claude/` matching the `file_map` patterns
3. Strips `SYNC-PRIVATE` regions, before any replacement runs — so a private
   paragraph cannot be laundered into something publishable by a rule that
   happens to match it
4. Applies exact string replacements (longest first, to avoid partial matches)
5. Applies regex patterns for catch-all rules (paths, emails)
6. Regenerates the `docs/workflow-guide.html` DATA arrays (commands, agents,
   skills, hooks, mods) from live config via `generate_workflow_guide.py`, preserving
   the hand-written French and English descriptions and flagging genuinely new
   entries
7. Prunes orphaned repo files under synced roots (`commands/`, `agents/`,
   `skills/`, `hooks/`, `mods/`, `claude-scripts/`) whose live source has disappeared
8. Runs an audit: greps all output files (`.md`, `.html`, `.yml`, `.yaml`,
   `.sh`, `.json`, `.ts`, `.tsx`) for patterns that should not survive. Gitignored paths are
   skipped — they can never be pushed — and so are the owner-maintained
   `README.md` and `LICENSE`, whose real name and links are deliberate. Without
   those two exclusions the gate is red on a clean tree, which makes it useless.
   **The audit is a gate, in two passes.** Before anything is written, the
   anonymized content of every mapped file is audited in memory: one hit and
   the run writes nothing and exits 1. After writing, the whole repo is
   audited on disk (that catches the generated guide and hooks snippet, and
   any leftover file): one hit and the run exits 1 with `DO NOT COMMIT`. A
   `--dry-run` audits the same would-be output and exits 1 on a hit too, so a
   preview tells you whether the real run would go through. **Exit 2 means the
   run could not happen**, which is not the same as clean: an unreadable or
   incomplete config (a required key left null, a regex that does not compile), an
   empty or missing `audit_patterns` (no gate to run), a source file that cannot
   be read as UTF-8, command, agent or skill frontmatter the workflow guide
   cannot parse, or no file matching `file_map`. In all of these nothing was
   written. **The workflow guide is the exception**: when it alone cannot be
   generated (no live guide at `~/Dev/workflow-guide.html`, no `<head>`, not
   exactly one renderer marker, a private-region marker inside an array, a
   `settings.json` that is not valid JSON or has no hooks, a mod manifest that is
   not valid JSON or has no name), everything else is synced, the published guide
   is left as it was, and the run still ends on exit 2: the guide is unknown.
   A clone that keeps no live guide therefore always ends that way.
   `--allow-audit-warnings` logs the hits and carries on — only for a hit you
   have read and judged a false positive
9. Prints a summary and `git diff --stat` — you review and commit manually

## Adapting to your setup

The `anonymization.yaml` has these sections:

- **`replacements`**: Exact string replacements. Add your real app names, URLs, domains, and people here. Longer strings are applied first automatically.
- **`patterns`**: Regex patterns for catch-all rules (e.g., home directory paths).
- **`audit_patterns`**: Patterns the audit gate refuses (case-insensitive) — anything matching stops the sync. Pick coined or unambiguous terms: a common word keeps the gate permanently red.
- **`audit_signed`**: Optional. For a folder that is not synced and names its author on purpose (here `bivouac/`), the exact strings the audit sets aside there. End each regex so that it cannot match the start of a longer name.
- **`skip`**: Directories/files in `~/.claude/` to ignore entirely. Also the place to protect an owner-maintained repo file that happens to sit under a synced root (`hooks/README.md`), since a `file_map` glob would otherwise make it a sync destination and overwrite it.
- **`file_map`**: What to copy and where to put it.

### Option B: Public vs Private apps

The example config uses "Option B" — public apps (already on GitHub) keep their real names, while private apps get descriptive placeholders like `my-budget-app`. This makes the repo more readable for public apps while protecting private projects.
