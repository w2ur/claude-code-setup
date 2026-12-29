import Foundation
import Testing
@testable import BivouacCore

@Suite struct RequestsTests {
    func payload(_ tool: String, _ input: [String: Any], _ more: [String: Any] = [:]) -> Data {
        json(["hook_event_name": "PermissionRequest", "session_id": SID, "cwd": "/h/Dev/atlas", "tool_name": tool, "tool_input": input].merging(more) { $1 })
    }
    func q(_ text: String, _ labels: [String], multi: Bool = false) -> [String: Any] { ["question": text, "header": "H", "multiSelect": multi, "options": labels.map { ["label": $0, "description": "d"] }] }
    func ask(_ all: [[String: Any]]) -> Request? { requestOf(payload("AskUserQuestion", ["questions": all]), id: "r", now: NOW) }
    func decision(_ data: Data?) -> [String: Any]? { data.flatMap(jsonObject).flatMap { ($0["hookSpecificOutput"] as? [String: Any])?["decision"] as? [String: Any] } }
    func answers(_ r: Request, _ replies: [AskReply]) -> [String: String]? { (decision(output(r, .replies(replies)))?["updatedInput"] as? [String: Any])?["answers"] as? [String: String] }

    @Test func aQuestionIsAnsweredByItsText() throws {
        let r = try #require(ask([q("Quelle couleur ?", ["Rouge", "Bleu"]), q("Quels lieux ?", ["Mer", "Lande", "Dune"], multi: true)]))
        #expect(r.view.isSimple == false && r.sessionId == SID)
        #expect(answers(r, [AskReply(own: " Mauve \n"), AskReply(picks: ["Dune", "Mer"], own: "Forêt")]) == ["Quelle couleur ?": "Mauve", "Quels lieux ?": "Mer, Dune, Forêt"])
        let back = try #require(decision(output(r, .replies([AskReply(picks: ["Bleu"]), AskReply(picks: ["Mer"])])))?["updatedInput"] as? [String: Any])
        #expect((back["questions"] as? [Any])?.count == 2)
    }

    @Test func anAnswerThatDoesNotFitIsNeverSent() throws {
        let r = try #require(ask([q("A ?", ["Oui", "Non"])]))
        for bad in [[], [AskReply()], [AskReply(own: "  ")], [AskReply(picks: ["Peut-être"])], [AskReply(picks: ["Oui", "Non"])], [AskReply(picks: ["Oui"], own: "x")], [AskReply(picks: ["Oui"]), AskReply(picks: ["Oui"])]] { #expect(output(r, .replies(bad)) == nil) }
        #expect(output(r, .allow) == nil && output(r, .refuse) == nil)
        let bash = try #require(requestOf(payload("Bash", ["command": "ls"]), id: "r", now: NOW))
        #expect(output(bash, .replies([AskReply(picks: ["Oui"])])) == nil && output(bash, .replies([])) == nil)
    }

    @Test func aPermissionIsAllowedAsItCameOrRefused() throws {
        let r = try #require(requestOf(payload("Bash", ["command": "ls"]), id: "r", now: NOW))
        #expect(decision(output(r, .allow))?.keys.sorted() == ["behavior"] && decision(output(r, .allow))?["behavior"] as? String == "allow")
        #expect(decision(output(r, .refuse))?["behavior"] as? String == "deny" && decision(output(r, .refuse))?["interrupt"] as? Bool == true)
    }

    @Test func nothingOfWhatRunsIsHidden() throws {
        let r = try #require(requestOf(payload("Bash", ["description": "liste", "command": "ls\n\t-a \u{202E}fdp\u{200B}\u{00A0}\u{1B}[8m", "inconnu": ["a": 1], "dangerouslyDisableSandbox": true]), id: "r", now: NOW))
        #expect(r.view.fields.map(\.name) == ["commande", "dangerouslyDisableSandbox", "inconnu", "description"])
        #expect(r.view.fields[0].value == "ls\n\t-a ⟨U+202E⟩fdp⟨U+200B⟩⟨U+A0⟩⟨U+1B⟩[8m")
        #expect(r.view.fields[1].value == "true" && r.view.fields[2].value.contains("\"a\" : 1") && r.view.folder == "/h/Dev/atlas")
        #expect(shown("a\u{2800}b") == "a⟨U+2800⟩b")
        #expect(shown("é « œ » 日本 👩") == "é « œ » 日本 👩")
    }

    /// Regression of the review: a field named like one of our words hid the real one, and two spellings of a name were one.
    @Test func twoFieldsAreNeverTakenForOne() throws {
        let r = try #require(requestOf(payload("mcp__x__y", ["command": "ls", "commande": "autre", "dossier": "/etc"]), id: "r", now: NOW))
        #expect(r.view.fields.map(\.name) == ["commande", "\"commande\"", "\"dossier\""] && r.view.fields.map(\.value) == ["ls", "autre", "/etc"])
        func raw(_ input: String) -> Request? { requestOf(Data(#"{"hook_event_name":"PermissionRequest","session_id":"s","tool_name":"t","tool_input":\#(input)}"#.utf8), id: "r", now: NOW) }
        #expect(raw(#"{"\u00e9":"UN","a":[{"b":1}]}"#) != nil)
        #expect(raw(#"{"\u00e9":"UN","e\u0301":"DEUX"}"#) == nil && raw(#"{"a":[{"\u00e9":"UN","e\u0301":"DEUX"}]}"#) == nil)
    }

    /// Regression of the review: a list made before the click, dated after it, took « répondu » away.
    @Test func answeredStaysSaidUntilTheSessionMoves() {
        func still(_ state: SessionState, since: Double, read: Double) -> Bool { isStillAnswered(at: NOW, session: SessionView(id: SID, name: "a", folder: "f", state: state, sinceMs: since), readAt: NOW + read) }
        #expect(still(.waits, since: 5_000, read: 300) && !still(.waits, since: 100, read: 900) && !still(.works, since: 100, read: 300) && !still(.waits, since: 15_000, read: 11_000))
        #expect(!isStillAnswered(at: NOW, session: nil, readAt: NOW + 1))
    }

    @Test func whatCannotBeShownWholeStaysInTheTerminal() {
        #expect(requestOf(payload("Bash", ["command": String(repeating: "a", count: SHOWN_MAX + 1)]), id: "r", now: NOW) == nil)
        #expect(requestOf(payload("ExitPlanMode", ["plan": "x"]), id: "r", now: NOW) == nil)
        #expect(requestOf(payload("Bash", ["command": "ls"], ["hook_event_name": "PreToolUse"]), id: "r", now: NOW) == nil)
        #expect(requestOf(Data(#"{"hook_event_name":"PermissionRequest","session_id":"s","tool_name":"Bash","tool_input":{"command":"a\ud83d"}}"#.utf8), id: "r", now: NOW)?.view.fields.first?.value.contains("a") != true)
        #expect(ask([]) == nil && ask([q("A ?", ["x"]), q("A ?", ["y"])]) == nil && ask([q("A ?", ["x", "x"])]) == nil && ask([["question": "A ?"]]) == nil)
        for junk in ["", "[]", "null", "{}", "{"] { #expect(requestOf(Data(junk.utf8), id: "r", now: NOW) == nil) }
    }

    /// Regression: the hook is not told that the terminal answered, and writing to it succeeds.
    @Test func nothingIsSentToASessionThatNoLongerWaits() throws {
        let r = try #require(requestOf(payload("Bash", ["command": "ls"]), id: "r", now: NOW))
        func can(_ state: SessionState, _ changed: Double) -> Sent { canSend(r, session: SessionView(id: SID, name: "a", folder: "f", state: state, sinceMs: 5_000 - changed), readAt: NOW + 5_000) }
        #expect(can(.waits, -200) == .sent && can(.waits, 4_000) == .tooLate && can(.works, 4_000) == .tooLate && can(.works, -200) == .tooLate && can(.unknown, 0) == .unsure)
        #expect(canSend(r, session: nil, readAt: NOW) == .unsure)
    }

    @Test func aSessionIsReadAgainFromItsOwnNote() async {
        let files = FakeFiles(), note = "/h/.claude/sessions/7.json"
        func put(_ status: String, _ id: String = SID) { files.put(note, json(["sessionId": id, "status": status, "statusUpdatedAt": NOW - 3_000])) }
        put("waiting")
        let list: [[String: Any]] = [["sessionId": SID, "name": "a", "cwd": "/w/atlas", "kind": "interactive", "pid": 7, "status": "waiting", "waitingFor": "permission prompt"]]
        let reader = SessionsReader(home: "/h", files: files, processes: FakeProcesses(list), clock: { NOW })
        #expect(await reader.asNow(SID) == nil)
        _ = await reader.light()
        #expect(await reader.asNow(SID)?.session.state == .waits)
        #expect(await reader.asNow(SID)?.session.sinceMs == 3_000)
        put("busy")
        #expect(await reader.asNow(SID)?.session.state == .works)
        put("nouveau")
        #expect(await reader.asNow(SID)?.session.state == .unknown)
        put("waiting", OTHER)
        #expect(await reader.asNow(SID) == nil)
        files.remove(note)
        #expect(await reader.asNow(SID) == nil)
    }

    /// Regression of the second review: a session that starts to wait slid « Autoriser » under the pointer.
    @Test func theOneBeingAnsweredStaysFirst() {
        func ids(_ asked: String?) -> [String] {
            let all = ["d", "c", "b", "a"].map { SessionView(id: $0, name: $0, folder: "f", state: .waits, sinceMs: 1) }
            return Summary(SceneState(readAt: NOW, sessions: all, unknownWhy: nil, limits: nil, tasks: nil, unreadableTasks: 0, portrait: nil, pitches: [:]), isFresh: true, isFull: false, why: nil, now: NOW, asked: asked).waiting.map(\.id)
        }
        #expect(ids(nil) == ["d", "c", "b"] && ids("a") == ["a", "d", "c"] && ids("parti") == ["d", "c", "b"])
    }

    @Test func whatIsTooLongForTheBubbleGoesToTheWindow() throws {
        func fits(_ command: String) throws -> Bool { try #require(requestOf(payload("Bash", ["command": command]), id: "r", now: NOW)).view.fitsBubble }
        #expect(try fits("ls") && !fits(String(repeating: "a", count: 501)) && !fits(String(repeating: "a\n", count: 13)))
        #expect(ask([q("A ?", ["x"])])?.view.fitsAlert == true && ask([q("A ?", ["x"], multi: true)])?.view.fitsBubble == false && ask([q("A ?", ["x"]), q("B ?", ["x"])])?.view.fitsBubble == false)
        #expect(try !#require(requestOf(payload("Bash", ["command": "ls"]), id: "r", now: NOW)).view.fitsAlert)
        #expect(try !fits("rm א/ב"))
        let look = ask([["question": "A ?", "options": [["label": "x", "preview": "+--+"]]]])
        #expect(look?.view.questions[0].options[0].preview == "+--+" && look?.view.fitsBubble == false && look?.view.fitsAlert == false)
    }

    /// Dates as measured on real sessions: the wait is dated up to 1.4 s before the hook runs.
    @Test func aRequestAnsweredInTheTerminalIsOver() throws {
        let r = try #require(requestOf(payload("Bash", ["command": "ls"]), id: "r", now: NOW))
        func over(_ state: SessionState?, changed: Double?, read: Double) -> Bool {
            isOver(r, session: state.map { SessionView(id: SID, name: "a", folder: "f", state: $0, sinceMs: changed.map { read - $0 }) }, readAt: NOW + read)
        }
        #expect(!over(.waits, changed: -1_400, read: 2_000) && !over(.waits, changed: 50, read: 900_000))
        // Regression of the third review: it was dropped with what was typed.
        #expect(!over(.unknown, changed: nil, read: 60_000) && !over(.unknown, changed: 400, read: 60_000))
        #expect(over(.works, changed: 400, read: 500))
        // A second command asked for right after the first.
        #expect(over(.waits, changed: 6_000, read: 6_500))
        // Read before the hook ran, or before the note was written: not proof.
        #expect(!over(.works, changed: -5_000, read: -10) && !over(.works, changed: -5_000, read: 1_000) && !over(nil, changed: nil, read: 1_000))
        #expect(over(.works, changed: nil, read: 16_000) && over(nil, changed: nil, read: 16_000) && !over(.waits, changed: nil, read: 16_000))
    }
}
