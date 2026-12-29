#!/bin/bash
# The helper and the socket, as two processes, without a window nor Claude. Exit 0 all good, 1 a failure, 2 could not run.
set -uo pipefail
cd "$(dirname "$0")/.."
tmp="$(cd "$(mktemp -d)" && pwd -P)"
trap 'kill $(jobs -p) 2>/dev/null; rm -rf "$tmp"' EXIT
mkdir "$tmp/src"
cp Sources/BivouacCore/*.swift "$tmp/src/"
sed '/^import BivouacCore$/d' Sources/Bivouac/Inbox.swift > "$tmp/src/Inbox.swift"
cat > "$tmp/src/main.swift" <<'S'
import AppKit
if CommandLine.arguments.dropFirst().first == "--demande" { exit(Mailbox.ask()) }
signal(SIGPIPE, SIG_IGN)
let box = Inbox()
print("open", box.open())
box.onChange = { print("has", box.requests.map { $0.sessionId + ":" + ($0.view.tool ?? "questions") }.joined(separator: " ")); fflush(stdout) }
fflush(stdout)
// One order a line: what the owner or a reading would do.
Thread.detachNewThread {
    while let line = readLine() {
        DispatchQueue.main.sync { MainActor.assumeIsolated {
            let id = box.requests.last?.view.id ?? "-"
            switch line {
            case "allow": Task { print(await box.answer(id, .allow)); fflush(stdout) }
            case "pick": Task { print(await box.answer(id, .replies([AskReply(picks: ["Bleu"])]))); fflush(stdout) }
            case "wrong": Task { print(await box.answer(id, .replies([AskReply(picks: ["Vert"])]))); fflush(stdout) }
            case "works": box.settle(box.requests.map { SessionView(id: $0.sessionId, name: "a", folder: "f", state: .works, sinceMs: 0) }, readAt: epochNow() + 10); print("left", box.requests.count)
            case "settle": box.settle(nil, readAt: nil); print("left", box.requests.count)
            case "mode": print(String((try! FileManager.default.attributesOfItem(atPath: Mailbox.path)[.posixPermissions] as! NSNumber).intValue, radix: 8))
            case "second": print("second", Inbox().open())
            default: box.close(); exit(0)
            }
            fflush(stdout)
        } }
    }
    exit(0)
}
RunLoop.main.run()
S
swiftc -module-name BivouacCore -swift-version 6 "$tmp"/src/*.swift -o "$tmp/essai" 2>"$tmp/err" || { cat "$tmp/err" >&2; exit 2; }
export CLAUDE_CODE_ENTRYPOINT=cli BIVOUAC_DEMANDES="$tmp/prise/s"
failures=0
check() { if [ "$2" = "$3" ]; then echo "ok    $1"; else echo "FAIL  $1: « $2 », not « $3 »"; failures=$((failures + 1)); fi; }
ask() { printf '{"hook_event_name":"PermissionRequest","session_id":"%s","cwd":"/w","tool_name":"%s","tool_input":%s}' "$1" "$2" "$3" | "$tmp/essai" --demande > "$tmp/$4"; echo $? > "$tmp/$4.code"; }
said() { sleep 0.4; tail -1 "$tmp/out"; }
question='{"questions":[{"question":"Quelle couleur ?","options":[{"label":"Rouge"},{"label":"Bleu"}]}]}'

ask s Bash '{"command":"ls"}' none; check "no app: the helper says nothing, and ends well" "$(cat "$tmp/none")$(cat "$tmp/none.code")" 0
mkfifo "$tmp/in"; "$tmp/essai" < "$tmp/in" > "$tmp/out" 2>&1 & exec 3> "$tmp/in"
check "it opens" "$(said)" "open true"
echo mode >&3; check "for this user alone" "$(said)" 600
echo second >&3; check "a second Bivouac leaves it alone" "$(said)" "second false"

ask s Bash '{"command":"ls"}' a & check "a permission arrives" "$(said)" "has s:Bash"
echo allow >&3; check "and is answered" "$(said)" sent; check "the helper prints it" "$(jq -r .hookSpecificOutput.decision.behavior "$tmp/a")$(cat "$tmp/a.code")" allow0
ask s AskUserQuestion "$question" b & check "a question arrives" "$(said)" "has s:questions"
echo wrong >&3; check "an answer that does not fit is not sent" "$(said)" unfit
echo pick >&3; said > /dev/null; check "one that fits is" "$(jq -r '.hookSpecificOutput.decision.updatedInput.answers["Quelle couleur ?"]' "$tmp/b")" Bleu
ask s Bash '{"command":"un"}' c & said > /dev/null; ask s Bash '{"command":"deux"}' d & said > /dev/null
check "a new request ends the one before, without an answer" "$(cat "$tmp/c")$(cat "$tmp/c.code")" 0
echo works >&3; check "answered in the terminal: let go" "$(said)" "left 0"; check "without an answer" "$(cat "$tmp/d")$(cat "$tmp/d.code")" 0
echo '{"hook_event_name":"PermissionRequest","session_id":"s","tool_name":"Bash","tool_input":{"command":"x"}}' > "$tmp/p"
"$tmp/essai" --demande < "$tmp/p" > "$tmp/e" & helper=$!; said > /dev/null; echo settle >&3; check "a helper that waits is kept" "$(said)" "left 1"
kill -KILL $helper; sleep 0.2; echo allow >&3; check "one that went is too late, never sent" "$(said)" tooLate
ask s Bash '{"command":"trois"}' h & said > /dev/null; ask s ExitPlanMode '{"plan":"x"}' i; check "nor is the one before it kept" "$(said)$(cat "$tmp/h")$(cat "$tmp/h.code")" "has 0"
# A long question, a helper that hangs, then wakes up: half an answer is no answer.
printf '{"hook_event_name":"PermissionRequest","session_id":"s","tool_name":"AskUserQuestion","tool_input":{"questions":[{"question":"Quelle couleur ?","options":[{"label":"Bleu","description":"%s"}]}]}}' "$(head -c 300000 /dev/zero | tr '\0' a)" > "$tmp/p"
"$tmp/essai" --demande < "$tmp/p" > "$tmp/k" & helper=$!; said > /dev/null; kill -STOP $helper; echo pick >&3; echo settle >&3
check "a helper that hangs does not hold the app" "$(said)" "left 0"; sleep 10; check "and is too late" "$(said)" tooLate; kill -CONT $helper; wait $helper; check "nothing of a cut answer is printed" "$(wc -c < "$tmp/k" | tr -d ' ')$?" 00
ask s ExitPlanMode '{"plan":"x"}' f; check "what is not answered here goes back at once" "$(cat "$tmp/f")$(cat "$tmp/f.code")" 0
# Regression, 2026-12-23: a scheduled job stayed 23 s on each refusal, waiting for a dialog it does not have.
CLAUDE_CODE_ENTRYPOINT=sdk-cli ask j Bash '{"command":"ls"}' j & sleep 1; check "a job without a terminal is not held" "$(cat "$tmp/j")$(cat "$tmp/j.code" 2>/dev/null)" 0
(sleep 3 | nc -U "$BIVOUAC_DEMANDES" > /dev/null) & ask t Bash '{"command":"ls"}' g & check "one that says nothing holds nobody" "$(said)" "has t:Bash"
echo end >&3; sleep 0.4; check "the app quits: the terminal goes on" "$(cat "$tmp/g")$(cat "$tmp/g.code")" 0
check "and nothing is left" "$(ls "$tmp/prise")" ""
[ "$failures" = 0 ]
