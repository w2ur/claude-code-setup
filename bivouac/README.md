<!-- portfolio
name: "Bivouac"
tagline: "Une tente dans la barre des menus, qui s'éclaire quand une session Claude Code t'attend."
-->
# Bivouac

A tent in the Mac's menu bar that says whether a Claude Code session is waiting for you. A click opens a bubble with what waits, the limits and your tasks; « Afficher Bivouac » opens the camp: one tent per session, and the two usage limits climbing the two sides of a peak.

**Status:** in use every day by its author, on one Mac · interface in French · code under MIT, images reserved, see [LICENSE](LICENSE)

**Before installing**, read the [known limits](INSTALL.md#known-limits).

## The icon

| tent | meaning |
|---|---|
| full | at least one session waits for you |
| dotted, with a question mark | something could not be read: not calm, unknown |
| half open | at least one session works |
| empty | everything is at rest |

The first line that applies wins. The Dock icon carries the number of sessions that wait, or a question mark when that is unknown; a click on it opens the window. When a session starts to wait, an alert comes down from the notch for a few seconds, once per question, without taking the focus, and not when its terminal is already in front of you. A right click on the tent opens the menu.

A question can be answered where it is seen: its options are buttons in the alert, in the bubble and in the window, with a field for other words; sets of questions open in the window. A permission shows the whole command or file and its folder, with « Autoriser » and « Refuser », in the bubble or the window, never in the alert. The terminal keeps its own dialog, and the first answer wins. This needs the hook below; without it, or with Bivouac closed, everything is answered in the terminal.

⌃⌥B, or the keys chosen in « Réglages », opens and closes the window from anywhere; a click on a tent goes to its terminal in Ghostty, or opens a tab for a session that runs in the background. In the window, ⌘1 to ⌘5 lead to the camp, tasks, documents, memory and portrait, and ⌘F searches. What waits is said at the top right: a click opens the request at the foot of its tent, answered by a click or, for one question, by its digit; the other lit tents are the queue.

The limits, the tasks and the portrait come from the owner's own tools. On a Mac that never had them they are left out, of the bubble, of the bar and of the mountain, and each comes back by itself with its data. Seen once and then gone, it is « inconnu ».

## Four places to read

- **Tâches:** everything open, for you or for Claude, late first, by project. Tick one, or open a Claude session in its project's folder, or in one you choose. Addresses, files, folders and repos named in a task are links; a repo leads to its GitHub page.
- **Documents:** what the sessions wrote, the projects' docs, and the setup: the newest, or a search over all of them by title and path. Read only; a button copies a block of code or the whole document, another shows it in the Finder. The latest plans come first: select a passage, or point at a paragraph, and write a remark beside it. A button copies all the new ones as text for the session, another goes to its terminal when the plan comes from one session alone.
- **Mémoire:** the notes sessions keep for the next ones, as a map: a massif for each project, a mark for each note, a dotted path for each link. A click opens the note and shows what it is linked with; a search looks in the titles and the text. Drag, scroll or pinch to move. Read only.
- **Portrait:** the whole text, with the pending propositions shown where they would fall. Answering stays with `/portrait`.

Escape goes back to the camp.

## Réglages

The gear, in the window and in the bubble, ⌘, or the tent's menu. Each change is in force at once.

- **Général:** opening at login, the Dock icon, the shortcut, the landscape (the Bardenas or Namibia, one photograph each, with its own night and day), light or dark, and the size of the texts you read.
- **Alertes:** on or off, how long one stays, and quiet hours. The tent lights up all the same.
- **Claude Code:** the `claude` command, the projects' folder, the folders read as documents, all under your home folder, and whether the hook below is in place.

## Build and install

[INSTALL.md](INSTALL.md) is the whole way, from the known limits to removing it all.

Needs the Command Line Tools and `uv`; Node only for the tests. No Xcode.

```bash
./test.sh              # both suites
./build.sh             # build/Bivouac.app
./build.sh --install   # also copies it to ~/Applications and restarts it there
```

`build/Bivouac.app/Contents/MacOS/Bivouac --demo plein` runs it on invented sessions (`calme`, `travaille`, `attend`, `inconnu`, `plein`, `fige`).

macOS asks once for the right to drive Ghostty.

To answer from Bivouac, Claude Code runs its helper beside each dialog. In `~/.claude/settings.json` (« Copier la configuration » in Réglages gives the same text; Bivouac never writes there):

```json
"hooks": { "PermissionRequest": [{ "matcher": "*", "hooks": [{ "type": "command", "command": "$HOME/Applications/Bivouac.app/Contents/MacOS/Bivouac --demande", "timeout": 86400 }] }] }
```

A `claude -p` job shows no dialog: the helper leaves it alone.

## What it reads, what it writes

It reads the output of `claude agents`, the session notes and transcripts under `~/.claude`, the file of usage limits, the open tasks, the portrait with its pending propositions, the markdown files of `~/.claude` and `~/Dev`, and the memory's notes. It writes a task you tick, your remarks on plans, in `~/Library/Application Support/Bivouac/remarques.json`, and its own preferences; never a plan, nor any other document. It answers a session only on your click, through a socket that this account alone can open; requests stay in memory and are never written down. Its preferences also hold where each tent stands, and which of the limits, the tasks and the portrait were seen once on this Mac. What you copy goes to the clipboard. It never uses the network.

## Documentation

- [INSTALL.md](INSTALL.md): known limits, installing, updating, removing
- [CLAUDE.md](CLAUDE.md): rules for whoever edits this
- [Contract.swift](Sources/BivouacCore/Contract.swift): what the app tells the scene

Each folder of `scene/landscapes` is one landscape, made from one photograph.

Made with care by William — https://william.revah.paris
