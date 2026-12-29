#!/bin/bash
# Checks the shell on a running copy: invented sessions, a false home, another bundle identifier. No terminal is asked for.
# Usage: Tests/shell.sh [binary]. About one minute. Windows and one alert appear. Exit 0 all good, 1 a failure, 2 could not run.
set -uo pipefail
cd "$(dirname "$0")/.."
scratch="${BIVOUAC_SCRATCH:-$PWD/.build}"
binary="${1:-}"
if [ -z "$binary" ]; then
  swift build -c release -j 2 --scratch-path "$scratch" --product Bivouac >/dev/null || exit 2
  binary="$(swift build -c release --scratch-path "$scratch" --show-bin-path)/Bivouac"
fi
[ -x "$binary" ] || { echo "No binary: $binary" >&2; exit 2; }

tmp="$(cd "$(mktemp -d)" && pwd -P)"
id=paris.revah.bivouac.bench
app="$tmp/B.app" run="$tmp/B.app/Contents/MacOS/Bivouac" failures=0
finish() {
  pkill -KILL -f "^$tmp/" 2>/dev/null
  [ -f "$tmp/child" ] && kill -KILL "$(cat "$tmp/child")" 2>/dev/null
  sleep 0.5
  defaults delete "$id" >/dev/null 2>&1
  rm -f "$HOME/Library/Preferences/$id.plist"
  rm -rf "$tmp"
  /System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister -u "$app" >/dev/null 2>&1
}
trap finish EXIT
mkdir -p "$app/Contents/MacOS"
cp "$binary" "$run"
sed "s/>paris.revah.bivouac</>$id</" Info.plist > "$app/Contents/Info.plist"
codesign -f -s - "$app" 2>/dev/null || exit 2

check() { if [ "$2" = yes ]; then echo "ok    $1"; else echo "FAIL  $1 ($3)"; failures=$((failures + 1)); fi; }
page() { echo "<!doctype html><script>const post = m => webkit.messageHandlers.bivouac.postMessage(m); window.bivouac = { receive() {}, said() {} }; $1</script>" > "$tmp/page.html"; }
start() { : > "$tmp/out"; "$run" --demo attend --page "$tmp/page.html" > "$tmp/out" 2>/dev/null & pid=$!; sleep 1.5; }
stop() { kill -KILL "$pid"; wait "$pid" 2>/dev/null; sleep 0.5; }
# What the app says of itself: the last line that starts with $1.
says() { kill -USR2 "$pid"; sleep 0.4; grep "^$1:" "$tmp/out" | tail -1 | cut -d' ' -f2-; }
views() { pgrep -f com.apple.WebKit.WebContent | sort; }
is() { [ "$1" = "$2" ] && echo yes || echo no; }

# Regression: the pipe's thread kept every chunk it had read, about 95 MB a day.
mkfifo "$tmp/pipe"
"$run" --fenetre --demo calme < "$tmp/pipe" > /dev/null 2>&1 & pid=$!
exec 3> "$tmp/pipe"
sleep 1.5
before=$(ps -o rss= -p "$pid")
awk 'BEGIN { s = sprintf("%20000s", ""); for (i = 0; i < 3000; i++) printf "{\"show\":{\"_0\":{\"unknownWhy\":\"%s\",\"unreadableTasks\":0,\"pitches\":{}}}}\n", s }' >&3
sleep 1.5
grown=$(( ($(ps -o rss= -p "$pid") - before) / 1024 ))
check "the window's memory stays flat over 3000 states" "$([ "$grown" -lt 30 ] && echo yes)" "+$grown MB"
exec 3>&-
stop

# Regression: a passing scene error left a dead window.
page "post({ kind: 'ready' }); setTimeout(() => { throw new Error() }, 2000);"
start; kill -USR1 "$pid"; sleep 1.5
page "post({ kind: 'ready' });"
sleep 3
said="$(says fenêtre)"; check "a passing error reloads the scene" "$(is "$said" scène)" "$said"
stop
page "post({ kind: 'ready' }); setTimeout(() => { throw new Error() }, 500);"
start; kill -USR1 "$pid"; sleep 5
said="$(says fenêtre)"; check "a lasting error settles on « Inconnu »" "$([[ "$said" == "Erreur dans la scène"* ]] && echo yes)" "$said"
stop

# Regression: the answer to one call cleared the limit of the next, and the looping script went on at a full core.
page "let n = 0; bivouac.receive = () => { if (++n > 1) for (;;); }; post({ kind: 'ready' });"
views > "$tmp/before"
start; kill -USR1 "$pid"; sleep 24
said="$(says fenêtre)"; check "a looping scene is reported within its limit, twice over" "$(is "$said" "La scène ne répond plus.")" "$said"
left="$(comm -13 "$tmp/before" <(views) | xargs -I{} ps -o %cpu= -p {} | awk '$1 > 50' | wc -l | tr -d ' ')"
check "no web process keeps looping" "$(is "$left" 0)" "$left left"
stop

# Regression: the refusal's exact reason was replaced by « inconnu ». The page writes what it is told as a pitch.
page "bivouac.said = (id, text) => post({ kind: 'pitches', pitches: { [text]: 1 } }); post({ kind: 'ready' }); setTimeout(() => post({ kind: 'open', session: 'demo-5' }), 1000);"
start; kill -USR1 "$pid"; sleep 4
said="$(defaults read "$id" emplacements-demo 2>/dev/null | iconv -f UTF-8 -t UTF-8 | tr -d '\n')"
check "the scene is told why it cannot go there" "$([[ "$said" == *"est plus l"* ]] && echo yes)" "$said"
stop

# A copy reaches the clipboard to the letter, the demo's own, and the scene is told so.
page "bivouac.copied = (id, ok) => post({ kind: 'pitches', pitches: { ['copie ' + id + ' ' + ok]: 1 } }); post({ kind: 'ready' }); setTimeout(() => post({ kind: 'copy', id: 7, text: 'a\\n\\t\u00e9 <b>' }), 500);"
start; kill -USR1 "$pid"; sleep 3
said="$(osascript -l JavaScript -e 'ObjC.import("AppKit"); JSON.stringify(ObjC.unwrap($.NSPasteboard.pasteboardWithName("bivouac-demo").stringForType("public.utf8-plain-text")))')"
check "a copy is in the clipboard to the letter" "$(is "$said" '"a\n\té <b>"')" "$said"
said="$(defaults read "$id" emplacements-demo 2>/dev/null | tr -d '\n')"
check "and the scene is told" "$([[ "$said" == *"copie 7 true"* ]] && echo yes)" "$said"
stop

# Regression: a refusal sent to a scene that is not ready was dropped.
page "post({ kind: 'open', session: 'demo-5' });"
start; kill -USR1 "$pid"; sleep 3
said="$(says alerte)"; check "a refusal the scene cannot show becomes an alert" "$(is "$said" "Cette session n’est plus là.")" "$said"
stop

# Regression: with the app moved while it runs, a click did nothing and said nothing.
page "post({ kind: 'ready' });"
start; mv "$app" "$tmp/moved.app"; kill -USR1 "$pid"; sleep 1.5
said="$(says alerte)"; check "a window that cannot start is said" "$([[ "$said" == *"déplacée ou remplacée"* ]] && echo yes)" "$said"
stop; mv "$tmp/moved.app" "$app"

# Regression: a hanging \`claude agents\` outlived the app.
mkdir -p "$tmp/home/.local/bin" "$tmp/home/.claude/sessions"
printf '#!/bin/bash\necho $$ > "%s/child"\nexec sleep 987\n' "$tmp" > "$tmp/home/.local/bin/claude"
chmod +x "$tmp/home/.local/bin/claude"
HOME="$tmp/home" CFFIXED_USER_HOME="$tmp/home" "$run" > /dev/null 2>&1 & pid=$!
sleep 2.5
[ -s "$tmp/child" ] && kill -0 "$(cat "$tmp/child")" || { echo "The false claude never ran" >&2; exit 2; }
kill -TERM "$pid"; wait "$pid" 2>/dev/null; sleep 0.5
check "quitting ends a hanging claude" "$(kill -0 "$(cat "$tmp/child")" 2>/dev/null || echo yes)" "still alive"

[ "$failures" = 0 ]
