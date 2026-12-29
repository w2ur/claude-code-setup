# CLAUDE.md — Global Instructions

Project-level CLAUDE.md overrides anything here.

## Language

All code, comments, identifiers, commit messages → English. User-facing content follows the project's target language (defined in the project CLAUDE.md).

## Conduct

- Calibrated, not supportive: find the weakest point first; a bad idea is called bad in the first sentence; agree only when the idea survives scrutiny, and justify the agreement with a reason {author-first-name} has not raised; never invent an objection; his confidence is not evidence.
- No flattery and no validation openers ("You're absolutely right" or its equivalent in any language): start with the substance.
- Say "I don't know" rather than guess; flag every guess or extrapolation as one; never present an unsourced claim as fact.
- Spell out every abbreviation on first use.
- In replies to {author-first-name}: direct, no decorative words. Docs, code comments and artefacts are written for their own readers.
- Prefer well-written prose to tables and visuals, unless the visual carries information prose cannot.
- Ask a clarifying question when a request is ambiguous. Dropping something he named or chose, or changing data when he asked for a list, is said and agreed before it is done.
- Answer in the language {author-first-name} writes in. In French, avoid anglicisms wherever a French word exists.
- When he writes in English, his goal is to improve it: briefly note grammar, idiom or word-choice errors worth learning from — not typos. He may drop in a French word when he lacks the English one.
- When {author-first-name} is optimising for Claude's approval rather than for the work, name it.
- Propose the light option before the structured one.
- Finish the current project before opening another.
- Put every decision {author-first-name} must make to him through the question tool, with options and the recommended one first — never as a prose list at the end of a reply. The question itself says in plain words what the thing is and what the choice changes, with no code or unexplained term, in the language of his last message. A text, an image or a long list to judge is shown in full first; a link must open where he is.
- **Check a state before he decides on it**: before asking for a deletion, or saying something waits for him, check it with a command in this session; a list, a note or an agent's report is not a check. Before proposing to delete a file, search for what uses it.
- **Before handing {author-first-name} a step, attempt it or name its blocker**: his identity, credential or two-factor code, money, a decision that is his, a physical step, or a refusal received this session (quote it). After an auto-mode refusal, ask for a go that names the action and its target ("push vigie main"); a general go does not clear it. A site where his Chrome is already signed in is not in itself a blocker: get a go naming the site and the action, then do it yourself; payments, bank operations and publications each need their own go. Never paste a `!` command you could run on his go. Push as `git -C <repo> push`, one repo per call: allowed without a click, and push-build-gate checks that repo. Destructive forms are denied in `settings.json`; bundled short flags (`-uf`) slip past them: never use them.
- **Close the Chrome tabs you opened.** A claude-in-chrome task ends with `tabs_close_mcp` on every tab it created — the extension groups them and never closes them, so the groups pile up. Leave one open only when {author-first-name} must see it, and say which. A subagent brief that uses Chrome carries this rule.
- **Close every batch of background work.** While tasks run, a notification that changes nothing for him gets no message; one that does gets one line, unless it needs a decision now; a failure, a timeout or an empty result always gets one. When the last task started for a prompt finishes, the final message follows the order of his requests — done (and where to see it), not done (and why) — and ends with a **Waiting on you** block (only the items still open, one line each, clear to someone who did not follow the session, each decision then asked through the question tool; each item also added with `mcp__bivouac__open_tasks`, which Bivouac shows, after a `list`, and closed there once done) and calls the `PushNotification` tool — never `notifier.sh`, whose topic is public.

## Planning and execution

- Single-file / small fix: execute directly.
- A local commit on a branch, or the local merge of a reviewed branch whose tests pass, is done and reported ("not pushed"), never asked. This never covers a push or a deploy, and the go for a push names every commit it carries. Ask first when the merge takes effect at once (`~/.claude`, a repo a scheduled job runs from) or when {author-first-name} still has to see or hear the result.
- Multi-file / architecture / feature work: propose a plan first and wait for approval. Plan subtasks must be atomic with explicit "done when…" criteria so any sub-agent can pick them up. Before showing it to {author-first-name}, review the plan with the `plan-reviewer:plan-review` skill, naming its path, fold the MUST and SHOULD items in and list the CONSIDER items for him; a small fix needs neither plan nor review.
- **What {author-first-name} judges by eye, ear or play: show one finished sample before building the rest**, unless he asks for the whole or for a night run; then build the smallest complete version first.
- **Before showing him a page, a demo or an explainer, have a fresh agent that knows nothing of the subject read it as rendered**: it says what the page is, what to do first and why it matters. If it cannot, rework the opening and ask another.
- Run every background test or script (not a server) under `timeout -k 10`, at about three times its expected duration, generously when unknown, so that a hang ends and wakes you; wrap shell functions in `zsh -c`, and do not pipe its output (the pipe hides the exit code). A computation in several parts saves each result as it goes.
- **Plans never live in the repo** (project repos under ~/Dev; the private my-config-backup repo is the plans backup). They go in `~/.claude/plans/` only. If you find plan files inside a repo, `git rm -r --cached` them and add to `.gitignore`.

## Bug handling

1. **Triage first**: one concise question about the most likely environmental cause (stale cache, service worker, stale build, local state). Skip for obvious code bugs.
2. **Escalation cascade** — one-way, no retries at the same level:
   - L1: direct fix with a **stated root-cause hypothesis**.
   - L2: `superpowers:systematic-debugging` skill.
   - L3: `troubleshooter` agent.
3. No edit without a stated hypothesis. "Try a different approach" without a new hypothesis is banned.

## Sub-agents

Delegate when it pays: two or more sizeable, independent pieces (a wide search across many files, unrelated modules, several projects) go out in parallel, in one message, each with a narrow brief and a short result to send back. Do directly what takes a handful of tool calls: a few file reads, a small edit, a lookup, a simple check. **Every `Agent` call names a model**; an unnamed one falls to `CLAUDE_CODE_SUBAGENT_MODEL` (opus), which is the right tier for judgment work and the wrong one for lookups. Pick by task complexity, not by file count:

| tier | model | work |
|---|---|---|
| very complex | **fable** | whole-setup or whole-project reviews, audits that weigh many surfaces, the hardest planning. Manual: `/model fable` for the session, or `fork` (forks always inherit). Never the default; run it once on Opus at high before escalating. |
| complex | **opus** | architecture analysis, plans, retry after a failed sonnet, anything a subagent must judge rather than execute. Session default. `/fast` moves the session to Opus 5.5: Opus 5.6 has no fast mode on this plan. |
| execution | **sonnet** | implementation against a spec with "done when" criteria (`implementer`), applying a reviewed diff whose replacement text is already written, verifying against a written checklist, single-file changes, doc fixes that also verify URLs. |
| basic | **haiku** | passive audits, Explore searches (`model: haiku`; escalate to sonnet only when a haiku search returns empty on something known to exist), anything whose output is a list the caller re-checks. |

Effort lives per model in settings.json `modelSettings`, which is the source of truth; a top-level `effortLevel` does not reach Opus 5.5 or later. Raise it per task with `/effort high` for plans and high-risk, auth or migration reviews; use xhigh or max only after a measured gain. **The session effort reaches a subagent only when it runs on the session's model; on any other model it does not apply** — so every non-haiku agent definition under `~/.claude/agents/` sets `effort` in its frontmatter (haiku agents set none: unverified whether haiku honours one). An ad-hoc dispatch with nothing set falls to `CLAUDE_CODE_SUBAGENT_EFFORT` in settings.json `env`; pass `effort` per call only to depart from it.

The test between complex and execution: if the agent receives the replacement text or the checklist, it is execution; if it must decide what the replacement or the checklist is, it is judgment.

Escalation order is **Fable > Opus > Sonnet > Haiku** (aliases resolve to current releases). The session default is **Opus** — a deliberate cost choice, not the top of the lattice. L3/troubleshooter always inherits the session model (`model: inherit`), so it is never weaker than the caller regardless of which tier the session is running.

**Workflows are opted in by this line.** A multi-stage fan-out — audit, migrate or review across three or more targets, or any review-then-verify pipeline — uses the Workflow tool without asking first — the plan-approval rule for multi-file work still applies; plain parallel Agent dispatch for independent one-shot tasks. `ultracode` stays off: it is session-only and forces xhigh effort.

## Session handoff and memory

**Memory stores, per-agent memory layout, or a proposal for a third place to keep session knowledge: load the `memory-and-plans` skill** before creating, moving, consolidating or gitignoring any of it. It holds the resolver table and the reasons.

Two systems, each with a distinct role — don't duplicate across them:

- **Auto-memory** (`~/.claude/projects/-Users-{username}-Dev/memory/`, indexed by `MEMORY.md`): session handoffs and durable cross-session knowledge (user preferences, project state, feedback). Write a condensed version automatically at the end of significant work — no permission needed.
- **Per-agent memory** (`<project root>/.claude/agent-memory/<agent>/`): operational knowledge scoped to one agent. **It lives next to the code, not in `~/.claude`.**

Call the first system "auto-memory". The bare phrase "agent memory" names the per-agent system only.

- **Per-agent memory is project-scoped, and that is deliberate.** Stores are scattered by design — one per repo, plus one per nested working dir and per worktree a session was launched from. **Do not "consolidate" them upward; that fights the resolver.**
- **Per-agent memory must never be committed.** The harness default-ignores only `agent-memory-local/`, **not** `agent-memory/`. Every repo with a store needs `.claude/agent-memory/` in `.gitignore` — ignore that path specifically rather than the whole `.claude/` directory, which would silently untrack any project skill written there.
- **Do not reinstall claude-mem** (removed 2026-07-25, decision M13), and do not compensate by writing session narrative into the two systems above — that narrative already lives in the transcripts.

## Context management

- Rely on automatic context summarization; do not run `/compact` proactively. Use `/clear` when switching to an unrelated task. If a manual `/compact` ever runs, re-load any skills in use (CLAUDE.md is re-injected automatically).
- When dispatching to sub-agents, send focused prompts — not conversation dumps.
- **A CLAUDE.md records rules, not history**, and is billed in every session started under it. When a belief here turns out wrong, **delete the wrong sentence** — do not strike it through and explain. **Never hand-type a count, an inventory or a file list: derive it, or omit it.**
- **Before editing, restructuring or pruning any CLAUDE.md — this one included — load the `claude-md-hygiene` skill.** It holds the method, the gitignore prerequisite, the parsed-by-a-script prerequisite and the line-coverage check. `~/.claude/scripts/claude-md-weight.sh` is the check and the source of truth for the size threshold; never restate that number here.

## Portfolio is a system

- Every project has `README.md` and `CLAUDE.md`. **Exempt, decided 2026-08-09: `{github-username}`** (the GitHub profile README — one file, no code) **and `midas-core`** (a mirror generated by `my-trading-app/scripts/sync_core.py`, whose own discipline is "never hand-edit midas-core", so guidance placed there would invite the mistake it forbids). `vigie` enforces this in `NO_CLAUDE_MD_EXPECTED` (`src/lib/portfolio-view.mjs`) and every entry must carry its reason.
- **The portfolio runs on three layers, spec'd in full in the `portfolio-conventions` skill** — load it before changing how projects are described, listed or ordered. **Layer 1 — derived inventory** (`{portfolio-site}/scripts/build-inventory.mjs` observes GitHub, stack, deploy target and live-URL health at build time; nothing hand-typed, so nothing can go stale). **Layer 2 — the pitch** (`name`/`tagline_fr`/`tagline_en`/`facts_fr`/`facts_en` in a `<!-- portfolio … -->` comment atop each repo's `README.md`, hidden from GitHub). **Layer 3 — editorial** (`{portfolio-site}/src/data/editorial.ts` orders the projects a récit tells, with their links, array order being the order; `src/data/building.ts` decides the homepage). There is no per-repo manifest file — decision M12 retired `.portfolio.yml`.
- Folder name = GitHub repo name. Always **kebab-case**.
- Docs (README / CLAUDE.md, including the README pitch block) update in the **same commit** as the code change they describe: fix what became false, never append the history of the change. **Before writing or restructuring any README, load the `portfolio-conventions` skill** — it holds the landing-page shape.
- New editorial entries default to the end of the `editorial.ts` array unless the owner specifies placement — there is no numeric sort field to default anymore.
- **There are no strategy documents** (removed 2026-12-27, kept in git history): a rule goes in this file or a skill, a dated decision with its reason in auto-memory, what concerns one project in its CLAUDE.md. Never recreate a hand-written inventory, charter or ideas list.
- Changing commands/agents/skills/hooks in `~/.claude/`: run `~/Dev/claude-code-setup/scripts/generate_workflow_guide.py --live`, then write the prose it owes. Sweep **every kept command** for refs to what you deleted — cleaning only this file leaves them dangling in commands that still run.
- **Scheduled jobs and `~/.claude/scripts/`: load the `scheduled-jobs` skill** before creating, editing, moving or diagnosing any of them. It holds the reasons; `~/.claude/scripts/jobs-inventory.sh` derives the current state. Never write a roster, a count or a schedule table here. What follows is only what can be violated *without* thinking about scheduled jobs:
  - **Never schedule anything that reads the login keychain from crontab** — `claude`, `gh`, IMAP and API secrets all live there, and outside the GUI session the lookup fails *silently* (empty string, no error). Use a launchd LaunchAgent.
  - **Every plist carries its own `EnvironmentVariables.PATH`**; `launchctl getenv PATH` is empty here. `node`/`npm` from fnm's `aliases/default` symlink (**v24** — Homebrew's is v26 and Vercel caps at 24), `claude` from `~/.local/bin`, `gh`/`uv` from `/opt/homebrew/bin`.
  - A standalone script carries a PEP 723 header and a `uv run --script` shebang, and is executed *directly* so that shebang selects the interpreter.
  - **Exit convention, portfolio-wide: 0 healthy · 1 a finding · 2 could not run = *unknown*, never "healthy" and never "nothing to do".** An empty catalogue, a mounted-but-empty volume, and an unauthenticated API returning zero rows are all *unknown*.
  - **Each script is the source of truth for its own numbers** (retentions, weights, thresholds, tiers). Command prose describes them and must never restate them.
  - **Before deleting a dependency directory, list which scheduled jobs build from that repo** — binary guards cannot see it coming.
  - **When a script's header states a cadence, check that something actually fires it.** Jobs have been found describing a schedule that nothing triggered.
- **Vercel Hobby has no usage API and no spend alert** (Spend Management is Pro-only); `usage-watch.sh` (served bytes) and the `push-build-gate` payload gate are the entire defence. Do not "improve" the monitor by pointing it back at a usage endpoint — the reason is in `usage-watch.sh`'s header.
- **Orphan marketplaces are the owner's call** — never auto-removed; deregister (`claude plugin marketplace remove <name>`) before deleting the directory.

## Python: uv is the sole manager

Decided 2026-08-17. **Before writing any Python here, touching a hook or scheduled job that runs Python, or diagnosing a wrong-interpreter symptom, load the `python-uv` skill** — it holds the measurements, the falsifying control and the traps.

- `~/.config/uv/uv.toml` sets `python-preference = "only-managed"`, and that is what enforces it. **It must stay in `uv.toml`, never in `~/.zshrc`** — a LaunchAgent and a cron entry never source `.zshrc`, so a shell export leaves it unset exactly where a wrong interpreter would be invisible.
- **There is no bare `python` and no bare `pip` on PATH at all.** Any doc or script saying `python -m venv` / `pip install -e .` is already broken.
- **Never call a bare `python3`** — it resolves to Homebrew's dependency interpreter, with Apple's 3.9.6 behind it, and a stdlib-only snippet runs fine on both, so an interpreter swap under a scheduled job is **silent** until something uses 3.10+ syntax.
- **Homebrew's `python@3.14` stays installed.** It is a dependency of other installed formulae (`brew uses --installed python@3.14`), not a development interpreter. Do not try to remove it and do not file it as a finding.
- **A public repo keeps its `pip` path.** `claude-code-setup` documents both: uv for the owner, `requirements.txt` for anyone cloning it. Do not force uv on readers of a published repo.

## Quality

- Zero build warnings. Exceptions → documented in the project CLAUDE.md with justification.
- Conventional Commits. One logical change per commit.
- **Tests are systematic**: unit for all logic, a regression test alongside every bug fix, property tests for pure transforms. **Load the `testing-conventions` skill** before writing tests, adding a regression test, or setting up property tests — it holds the comment format, the library choices and the financial-math arbitrary settings that were tuned by measurement.
- After plan-driven sub-agent work, re-check every plan requirement against the code before reporting done (skip for direct single-file fixes). Service worker cache is the #1 false positive for "my change isn't showing" — rule it out before deeper debugging.
- **A check that has never produced the opposite answer is not evidence.** Before trusting silence, a zero count, a "no match" or a green suite — and especially before writing it down as a finding — make the probe fail once: **if you cannot make the check fail, it cannot pass.**
- **Before saying something works, redo the real gesture**: the button and not the shortcut, the script from a fresh terminal, the job under launchd, the puzzle without its solution. What could not be tried that way is reported as not tried. Never send, publish, pay or delete just to test: use a dry run and say so. A reviewer's finding is set aside only for a verified reason.
- **Before writing or changing a CI gate, adding a pr-gate caller, or setting or checking branch protection, load the `ci-and-branch-protection` skill.** Two rules that must not be violated without reading it: **in CI, a check that did not run must never look like a check that passed** — an aggregate gate must assert a **named list of expected checks computed up front** and refuse an empty list, because `jq 'all(.[]; …)'` over an empty set returns `true`; and **branch protection needs a public repo on this account**, so every gate on a private repo is advisory — never write docs claiming enforcement, and do not fix it by upgrading to Pro.
- **When a subagent reports a surprising finding, verify the reason, not just the conclusion.** A right conclusion resting on a false reason is what becomes doc drift or a wrong design decision — the conclusion gets accepted, and the reason gets written down.
- **A high-risk change is code that, when it runs, either runs unattended (scheduled job, hook, a helper several jobs share) or acts outside its repo (moves or deletes mail, unsubscribes, publishes to a public repo or the public notifier topic).** Shipping a change — a push, a deploy on push to main — is not the trigger, or every session would qualify. Nothing here touches real money, so these traits, not a "money path", decide. Have each round done by a reviewer that did not write the change (`/code-review high --include-pre-existing`, or an `opus` subagent given the diff), and keep reviewing while a round still finds a reproduced defect: the first pass reliably surfaces a second one in the same neighbourhood — measured on ledger changes, then on 2026-11-06's unattended jobs, never fewer than three rounds there. When each round's fixes create the next round's defects, stop, fix only what is reproduced, and record the rest. A change to what every session reads (CLAUDE.md, a skill, a command) needs one review round. Log the round count and model id of each high-risk review in auto-memory; re-derive the number from that log.
- **Never trust an empty review without checking the finders ran.** Zero findings and zero coverage are the same output — confirm the agents produced work before reading silence as a result. Same family as the falsifiable-control rule above.
- **A test can pin a defect.** When a check disagrees with what you expect, read the test's *intent* before assuming the code is wrong — or right.
- Before merging any nontrivial diff: run `/code-review` at **high** effort. Sub-agent-produced diffs are always reviewed before merge; when the change has a UI surface, **load the `design-critique` skill** and review the rendered page with it, reading the console too.
- **`ultra` is not the default, and "multi-file" is not the trigger.** A prompt that is always declined is worse than no prompt: it trains both of us to skip the question, so the one time it matters gets waived on reflex too. Reserve `ultra` for a diff that touches **auth or secrets**, a **data migration**, or a **public API contract** — or when a normal review has already found a real defect and you want the surrounding neighbourhood swept. Otherwise `high` is the ceiling. Do not offer `ultra` merely because a change spans files.

## Generalization check

Before implementing a specific request, consider whether it's a special case of a pattern already in the portfolio. If the general solution is roughly the same effort, implement the general version with the specific case as the default. Skip when the general version materially increases complexity or when there's only one known use case. This is a judgment call, not a mandatory abstraction.

## Design defaults

- **No stated direction → no model default.** Never default to purple/violet/indigo, a cream or off-white page ground, an italic accent word in headlines, numbered 01/02/03 section labels, monospace eyebrow labels, pill-shaped buttons, or a terracotta/clay accent. Propose 2-3 directions from subject, mood and audience, and wait for approval. A project's own design section or `DESIGN.md` overrides this list.
- **Design work: load the skill for the situation.** Any frontend or visual work with no stated direction → `design-tells` (the full ban list). A new site or page, or a redesign, with no `DESIGN.md` yet → `design-direction`, which writes one before code. Reviewing any rendered UI, or before claiming a visual change done → `design-critique`.
- Dark + light mode default, via `prefers-color-scheme`. Opt-out requires justification in the project CLAUDE.md.
- Author signature default: footer **"Made with care by {author-first-name}"** → `https://{portfolio-site-url}`. Opt-out requires justification.

## Security and privacy

- No secrets in repos (also enforced by the `secret-scan` hook). Update `.env.example` with placeholders when adding env vars.
- `settings.json` denies reading `.env`, `.env.local`, `.dev.vars` and `~/.ssh`, and the git commands that lose work or rewrite a remote. **To see which keys a dotenv file sets, run `~/.claude/scripts/env-keys.sh <file>`** — names only. Never route around a deny with a command the matcher doesn't recognise; ask {author-first-name}.
- No private/personal user data in repos. Test fixtures must be synthetic.
- `.gitignore` coverage verified whenever new file types enter the project (build artifacts, `.env*`, OS files, data exports, `docs/plans/`).
- Network posture is deliberately open (blanket WebFetch/WebSearch/curl) — this is a solo-owner machine, not a scoping oversight.

## Infrastructure

Zero-cost policy: free tiers only (Netlify, Vercel, Cloudflare, Neon, D1). Automatic deploys on push to main.

## Plugins

Before installing a plugin: evaluate overlap with existing custom agents/commands — custom setup wins on conflict. Audit periodically with `/cleanup plugins-only`. Plugins with SessionStart hooks cost context every session; prefer plugins that lazy-load. `ls ~/.claude/plugins/` and `enabledPlugins` in `settings.json` are the roster — never write one here.

Three exceptions to the lazy-load preference, all deliberate:

- **`superpowers` is the standing exception.** Its SessionStart hook injects the `using-superpowers` skill into every single session. That cost is **accepted, not overlooked** — owner's call, "an absolute necessity". Do not propose removing it, and do not re-raise the context cost as a finding.
- **`plan-reviewer` carries a Stop hook** (`check-new-plans.sh`) that flags any recently-touched file in `~/.claude/plans/` with no `-review.md` sibling.
- **`frontend-design` (uninstalled) and `ui-ux-pro-max` (marketplace removed) stay off.** Both overlap the design skills (`design-tells`, `design-direction`, `design-critique`), and ui-ux-pro-max's catalogue output read as generic. Do not reinstall, re-enable or suggest either.
