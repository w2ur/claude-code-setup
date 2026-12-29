---
description: Read the pending portrait sheet with its owner, then apply or discard it. Changes the portrait only on his answer.
argument-hint: "[tout] (apply the whole sheet without going through it)"
allowed-tools: Read, Edit, Write, Bash, AskUserQuestion
---

The monthly job leaves `~/.claude/state/portrait/proposition-YYYY-MM-DD.md`, and the Bivouac app shows it. A sheet with the same name under `traitees/` is already treated.

1. No pending sheet: say so and stop. Otherwise show every item in plain French, what changes and why.
2. Argument `tout`: he wants the whole sheet. Otherwise ask with AskUserQuestion: all of it (recommended when every item holds), some of it, or none.
3. Items read `N. [op] text — source`. `~` replaces `ancien:` by `nouveau:`, `-` removes that exact line, `+` adds a line to the section it belongs to. Leave out, and name, an item whose old text is not found exactly once.
4. Before writing, copy `~/.claude/portrait.md` to a scratch file. Apply, then run `~/.claude/scripts/portrait-check.sh`. Any exit but 0: put the copy back and say why.
5. Move the sheet under `traitees/` with a new first line: `appliquées: 1, 2, 4`, or `écartée`.
