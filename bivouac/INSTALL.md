# Installing Bivouac

Bivouac is a tent in the Mac's menu bar that lights up when a Claude Code session is waiting for your answer. You build it on your own Mac, from the sources.

## Known limits

Read these first: one of them may settle the question for you.

- **It has only ever run on its author's Mac** (Apple silicon, a recent macOS). These steps have not been followed on another Mac or on a blank account. An Intel Mac is untried.
- **Its interface is in French**, with no other language.
- **Ghostty 1.4 or later is the only terminal it can bring to the front.** With another one, Bivouac shows who is waiting, but a click leads nowhere.
- **Sessions are looked for only in `~/.claude`.** If you moved it with `CLAUDE_CONFIG_DIR`, Bivouac says « Aucune session pour l'instant » even when there are some.
- **It follows Claude Code closely**, and a new version of Claude Code can break it. Answering from Bivouac was tried with 2.1.357. What it does not understand is shown as « inconnu », never as calm.
- **The usage limits and the tasks come from other tools:** the `usage-forecast` and `bivouac` mods of this repository, [installed separately](../docs/install.md). The portrait is a file of the author's, `~/.claude/portrait.md`. Without them, Bivouac leaves these places out.
- **Some paths are refused.** The command must be named `claude`, in a path of plain letters, digits and `. _ - /`. The projects' folder must be inside your home folder, and not hidden.
- **The short form `owner/repo` in a task is a link only for the author's repositories.** Whole addresses are links for everyone.
- **The app is signed on your Mac by its name alone.** Another program there that took the same name could probably use Bivouac's right to control Ghostty.
- **No ready-made app, no automatic update, no Apple signature.** You build it, and you build it again to update it.
- **It is a personal tool**, shared as it is. A bug report is welcome; an answer is not promised.

## 1. What you need

| what | how to check it, in a terminal |
|---|---|
| macOS 15 or later | `sw_vers -productVersion` |
| Ghostty 1.4 or later, in Applications | `/Applications/Ghostty.app/Contents/MacOS/ghostty +version` |
| a recent Claude Code, opened at least once | `claude --version` |
| recent Apple Command Line Tools (tried with Swift 6.4) | `swift --version`; if missing: `xcode-select --install` |
| `uv`, which puts the images together | `uv --version`; if missing: `brew install uv` |

Node is only needed to run the tests.

## 2. Install

```bash
git clone https://github.com/w2ur/claude-code-setup.git
cd claude-code-setup/bivouac
./build.sh --install
```

The app goes to `~/Applications` and opens. Do use `git clone`: an archive downloaded by a browser should carry the mark that makes macOS block an app.

## 3. First launch

1. Click the tent, then the gear: these are the settings, « Réglages ». In the « Claude Code » tab, the line « Commande claude » must show a version number. If not, click « Choisir… » and pick the file that `which claude` gives.
2. In the same tab, « Dossier des projets »: choose the folder that holds your projects. Bivouac looks there for documents to read. By default it is `~/Dev`.
3. Open a Claude Code session in Ghostty. Click the tent in the menu bar, then « Afficher Bivouac »: the window opens, with one tent per session. Click your session's tent. macOS asks whether Bivouac may control Ghostty: accept. If you refused, change it in System Settings, Privacy & Security, Automation.

## 4. Answer from Bivouac (optional)

Without this step, Bivouac shows who is waiting and takes you to the terminal. With it, you can also answer from Bivouac. For that, Claude Code has to call it at each question, which is written in `~/.claude/settings.json`. Bivouac never changes that file. Keep a copy first:

```bash
cp ~/.claude/settings.json ~/.claude/settings.json.before-bivouac
```

If `cp` says the file does not exist, create it with the first example, without the `"model"` line.

**Your file has no `"hooks"` key.** Add it beside the others, with the comma that separates them:

```json
{
  "model": "opus",
  "hooks": {
    "PermissionRequest": [
      { "matcher": "*", "hooks": [{ "type": "command", "command": "$HOME/Applications/Bivouac.app/Contents/MacOS/Bivouac --demande", "timeout": 86400 }] }
    ]
  }
}
```

**Your file already has a `"hooks"` key.** Do not write a second one: one of the two would be lost. Add `"PermissionRequest"` inside the one that is there. Here, `"PreToolUse"` was already in it:

```json
{
  "model": "opus",
  "hooks": {
    "PreToolUse": [
      { "matcher": "Bash", "hooks": [{ "type": "command", "command": "~/bin/check" }] }
    ],
    "PermissionRequest": [
      { "matcher": "*", "hooks": [{ "type": "command", "command": "$HOME/Applications/Bivouac.app/Contents/MacOS/Bivouac --demande", "timeout": 86400 }] }
    ]
  }
}
```

If `"PermissionRequest"` is there too, add only the line `{ "matcher": "*", … }` to its list.

Then check the file: one comma too many, and Claude Code ignores all of it.

```bash
uv run --no-project python -m json.tool ~/.claude/settings.json > /dev/null && echo "The file is good"
```

If there is a mistake, the answer gives its line. Open the settings again, « Claude Code » tab: the last line must say « Branché ». « Inconnu » means that the file still has a mistake, or the same key twice. Open a new session to try it. The terminal keeps its own question: the first answer counts.

## 5. Update

In the cloned folder:

```bash
git pull
cd bivouac && ./build.sh --install
```

## 6. Your data

It stays on your Mac, and nobody receives it. Bivouac never uses the network.

- **It reads** `~/.claude` (the sessions, their transcripts, the plans, the memory notes) and the Markdown files of the folders you choose.
- **It writes** its preferences, including where the tents stand, and your remarks on plans, in `~/Library/Application Support/Bivouac/remarques.json`. It also ticks a task when you do. Permission requests are never kept.
- **Three finer points.** It queries the `claude` command, which talks to Anthropic as usual. A link you click opens in your browser. What you copy goes to the clipboard.

## 7. Uninstall

In this order:

1. In `~/.claude/settings.json`, remove the line that contains `Bivouac --demande`. If nothing is left in its list, remove `"PermissionRequest"` too; and if nothing is left in `"hooks"`, remove `"hooks"`. Each time you remove a last item, remove the comma before it as well. The second example of step 4 becomes:

   ```json
   {
     "model": "opus",
     "hooks": {
       "PreToolUse": [
         { "matcher": "Bash", "hooks": [{ "type": "command", "command": "~/bin/check" }] }
       ]
     }
   }
   ```

   Then check the file, for one comma too many would make Claude Code ignore all of it:

   ```bash
   uv run --no-project python -m json.tool ~/.claude/settings.json > /dev/null && echo "The file is good"
   ```

2. In Bivouac's settings, « Général » tab, switch off « Ouvrir à la connexion ». Then right-click the tent, « Quitter Bivouac ».
3. Take back the right to control Ghostty while the app is still there: afterwards, macOS no longer knows it.

   ```bash
   tccutil reset AppleEvents paris.revah.bivouac
   ```

4. Remove the app, its preferences and what its window left (`trash` moves to the Trash):

   ```bash
   trash ~/Applications/Bivouac.app
   defaults delete paris.revah.bivouac
   trash ~/Library/WebKit/paris.revah.bivouac
   ```

5. Your remarks on plans are in `~/Library/Application Support/Bivouac`. Keep that folder, or remove it:

   ```bash
   trash ~/Library/Application\ Support/Bivouac
   ```

6. Remove the cloned folder and, if you no longer need it, `~/.claude/settings.json.before-bivouac`.
