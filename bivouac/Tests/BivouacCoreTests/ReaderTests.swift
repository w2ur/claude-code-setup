import Foundation
import Testing
@testable import BivouacCore

private let P = "/h/.claude/projects/-x-Dev"

@Suite struct Reader {
    let files = FakeFiles()
    init() { files.folders.formUnion(["/h/.claude/projects", "/h/.claude/state/portrait"]) }

    @Test func everyFailureOfClaudeIsUnknownWithItsReason() async {
        for (answer, why) in [(.timedOut, "n'a pas répondu"), (.tooMuch, "trop longue"), (.notStarted, "ne démarre pas"), (.ended(code: 3, output: json([])), "code 3"), (.ended(code: 0, output: Data("{}".utf8)), "inattendue")] as [(RunResult, String)] {
            let r = await reader(files, FakeProcesses(answer)).light()
            #expect(r.sessions == nil && r.readAt == nil && r.unknownWhy?.contains(why) == true)
            #expect(r.overall(now: NOW) == .unknown)
            #expect(await reader(files, FakeProcesses(answer)).full().sessions == nil)
        }
        files.executables = []
        #expect(await reader(files, FakeProcesses([])).light().unknownWhy == "claude introuvable")
    }

    @Test func aFailureAfterASuccessForgetsTheSessionsAndKeepsTheirDate() async {
        let p = FakeProcesses([row(["status": "idle"])]), r = reader(files, p)
        #expect(await r.light().overall(now: NOW) == .calm)
        p.answer = .timedOut
        let failed = await r.light()
        #expect(failed.sessions == nil && failed.readAt == NOW && failed.overall(now: NOW) == .unknown)
    }

    @Test func claudeIsLookedForWhereItCanBe() async {
        files.executables = ["/usr/local/bin/claude"]
        #expect(await reader(files, FakeProcesses([])).light().sessions == [])
    }

    @Test func theLightReadOpensOnlyTheTranscriptOfAWait() async {
        files.put("/h/.claude/sessions/5.json", json(["sessionId": SID, "status": "waiting", "statusUpdatedAt": NOW - 4_000]))
        files.put("\(P)/\(SID).jsonl", asked("q", "Which one?"))
        let r = await reader(files, FakeProcesses([row(["status": "waiting", "waitingFor": "input needed", "pid": 5])])).light()
        #expect(r.sessions == [SessionView(id: SID, name: "n", folder: "Dev", state: .waits, sinceMs: 4_000, reason: "attend une réponse", ask: "Which one?")])
        files.put("/h/.claude/sessions/5.json", json(["sessionId": SID, "status": "busy", "statusUpdatedAt": NOW - 4_000]))
        let before = files.reads.count
        #expect(await reader(files, FakeProcesses([row(["status": "busy", "pid": 5])])).light().sessions?[0].ask == nil)
        #expect(files.reads.dropFirst(before).allSatisfy { !$0.path.contains("/projects/") })
    }

    @Test func anUndatedSessionHasNoDurationNeverItsAge() async {
        #expect(await reader(files, FakeProcesses([row(["status": "busy", "pid": 5, "startedAt": NOW - DAY])])).light().sessions?[0].sinceMs == .some(nil))
    }

    @Test func twoReadsAtOnceStartOneClaude() async {
        let p = FakeProcesses([]), r = reader(files, p)
        async let a = r.light(), b = r.light(), c = r.full()
        _ = await (a, b, c)
        #expect(p.runs == 1)
        _ = await r.light()
        #expect(p.runs == 2)
    }

    @Test func theQuestionIsShownOnlyWhenOneIsAsked() async {
        files.put("\(P)/\(SID).jsonl", said("Prose?") + asked("q", "Which one?"))
        func full(_ o: [String: Any]) async -> SessionView { await reader(files, FakeProcesses([row(o)])).full().sessions![0] }
        #expect(await full(["status": "waiting", "waitingFor": "input needed"]).ask == "Which one?")
        #expect(await full(["status": "waiting", "waitingFor": "permission prompt"]).ask == nil)
        #expect(await full(["status": "waiting"]).ask == nil)
        #expect(await full(["status": "busy"]).ask == nil)
        files.put("\(P)/\(SID).jsonl", said("Prose?"))
        #expect(await full(["status": "waiting", "waitingFor": "input needed"]).ask == nil)
        #expect(await full(["kind": "background", "state": "blocked"]).ask == "Prose?")
        #expect(await full(["status": "idle"]).endsWithQuestion == true)
        #expect(await full(["status": "idle"]).ask == nil)
        files.put("\(P)/\(SID).jsonl", said("It is blocked."))
        #expect(await full(["status": "idle"]).endsWithQuestion == false)
        #expect(await full(["kind": "background", "state": "blocked"]).ask == nil)
    }

    // Regression: a last message that could not be read looked like one that asked nothing.
    @Test func aLastMessageNotReadIsNotAMessageWithoutQuestion() async {
        let r = reader(files, FakeProcesses([row(["status": "idle"])]))
        files.put("\(P)/\(SID).jsonl", said("Prose?"))
        #expect(await r.light().sessions?[0].endsWithQuestion == .some(nil))
        #expect(await r.full().sessions?[0].endsWithQuestion == true)
        files.broken = ["\(P)/\(SID).jsonl"]
        #expect(await r.full().sessions?[0].endsWithQuestion == .some(nil))
        files.broken = []
        files.remove("\(P)/\(SID).jsonl")
        #expect(await r.full().sessions?[0].endsWithQuestion == .some(nil))
    }

    // Regression: the first path found was kept for ever, and with it the old question.
    @Test func ofTwoTranscriptsTheOneWrittenLastSpeaks() async {
        let r = reader(files, FakeProcesses([row(["status": "waiting", "waitingFor": "input needed"])]))
        files.put("\(P)/\(SID).jsonl", asked("q", "Old?"), modified: NOW - 9)
        #expect(await r.full().sessions?[0].ask == "Old?")
        files.put("/h/.claude/projects/-b/\(SID).jsonl", asked("q", "New?"), modified: NOW - 1)
        #expect(await r.full().sessions?[0].ask == "New?")
        files.broken = ["\(P)/\(SID).jsonl"]
        #expect(await r.full().sessions?[0].ask == nil)
    }

    @Test func aTranscriptElsewhereOrOfBeforeTheMoveIsFound() async {
        let bg: [String: Any] = ["kind": "background", "id": "abcdef01", "state": "blocked", "waitingFor": "input needed"]
        files.put("/h/.claude/projects/-other/\(SID).jsonl", asked("q", "Elsewhere?"))
        #expect(await reader(files, FakeProcesses([row(bg)])).full().sessions?[0].ask == "Elsewhere?")
        files.remove("/h/.claude/projects/-other/\(SID).jsonl")
        files.put("/h/.claude/jobs/abcdef01/state.json", json(["movedFromSessionId": OTHER]))
        files.put("\(P)/\(OTHER).jsonl", asked("q", "Before?"))
        #expect(await reader(files, FakeProcesses([row(bg)])).full().sessions?[0].ask == "Before?")
        files.put("\(P)/\(SID).jsonl", asked("q", "After?"))
        #expect(await reader(files, FakeProcesses([row(bg)])).full().sessions?[0].ask == "After?")
    }

    @Test func aSessionThatIsGoneTakesItsQuestionWithIt() async {
        files.put("\(P)/\(SID).jsonl", asked("q", "Which one?"))
        let p = FakeProcesses([row(["status": "waiting", "waitingFor": "input needed"])]), r = reader(files, p)
        #expect(await r.full().sessions?.count == 1)
        p.answer = .ended(code: 0, output: json([]))
        #expect(await r.full().sessions == [])
        #expect(await r.target(for: SID) == .none("cette session n'est plus là"))
    }

    private func noted(_ pid: Int, _ o: [String: Any] = [:]) {
        files.put("/h/.claude/sessions/\(pid).json", json(["pid": pid, "sessionId": SID, "kind": "interactive", "name": "n", "cwd": "/x/Dev", "startedAt": NOW - HOUR, "status": "waiting"].merging(o) { $1 }))
    }

    // Regression: claude drops a note it cannot read and ends with code 0; its empty list made the icon calm.
    @Test func aRunningSessionClaudeDoesNotListIsUnknown() async {
        let p = FakeProcesses([]), r = reader(files, p)
        p.started = [5: NOW - HOUR - 1_000, 6: NOW - HOUR]
        noted(5)
        let s = await r.light()
        #expect(s.sessions == [SessionView(id: SID, name: "n", folder: "Dev", state: .unknown)] && s.overall(now: NOW) == .unknown && p.runs == 2)
        // Its note says nothing: neither whose it is, nor how old.
        files.put("/h/.claude/sessions/5.json", "")
        #expect(await r.light().sessions?.map(\.state) == [.unknown])
        // The others keep their state, and a wait still comes first.
        p.answer = .ended(code: 0, output: json([row(["sessionId": OTHER, "status": "waiting", "pid": 6])]))
        #expect(await r.light().overall(now: NOW) == .waits)
        files.broken = ["/h/.claude/sessions"]
        #expect(await r.light().unknownWhy == "dossier des sessions illisible")
        (files.broken, files.folders) = ([], [])
        files.remove("/h/.claude/sessions/5.json")
        #expect(await r.light().overall(now: NOW) == .unknown)
    }

    @Test func aNoteOfNoRunningSessionIsNoDoubt() async {
        let p = FakeProcesses([])
        noted(5)
        noted(6)
        noted(7, ["kind": "daemon-worker"])
        files.put("/h/.claude/sessions/5.abc.key", "x")
        // 5 is dead, the number of 6 was given to a younger process, 7 is a helper of claude.
        p.started = [6: NOW - MINUTE, 7: NOW - 2 * HOUR]
        #expect(await reader(files, p).light().sessions == [] && p.runs == 1)
    }

    // Regression, 2026-12-28: a terminal whose conversation had gone to the background stayed "unknown" for two days.
    @Test func aTerminalThatHandedItsConversationToAJobIsNoSession() async {
        let p = FakeProcesses([])
        p.started = [5: NOW - HOUR, 6: NOW - HOUR]
        noted(5, ["kind": "interactive", "parkedJobId": "eb211738"])
        #expect(await reader(files, p).light().sessions == [])
        // null is no job: that one is still in doubt.
        noted(6, ["kind": "interactive", "parkedJobId": NSNull()])
        #expect(await reader(files, p).light().sessions?.map(\.state) == [.unknown])
    }

    @Test func aSessionThatStartsOrEndsBetweenTheTwoLooksIsNoDoubt() async {
        let starts = FakeProcesses([])
        starts.started = [5: NOW - HOUR]
        starts.next = [.ended(code: 0, output: json([row(["status": "idle", "pid": 5])]))]
        noted(5)
        #expect(await reader(files, starts).light().sessions?.map(\.state) == [.rests] && starts.runs == 2)
        // 5 ends, and 6 starts just after the second answer.
        let ends = FakeProcesses([])
        ends.started = [5: NOW - HOUR]
        ends.onSecond = { [self] in ends.started = [6: NOW - HOUR]; noted(6) }
        #expect(await reader(files, ends).light().sessions == [] && ends.runs == 2)
    }

    @Test func aJobThatIsNoJSONIsUnknownOneClaudeHidesIsNot() async {
        files.put("/h/.claude/jobs/aaaaaaaa/state.json", #"{"state":"blo"#)
        files.put("/h/.claude/jobs/bbbbbbbb/state.json", json(["state": "blocked"]))
        files.put("/h/.claude/jobs/cccccccc/tmp/x", "")
        files.put("/h/.claude/jobs/notes.txt", "x")
        #expect(await reader(files, FakeProcesses([])).light().sessions == [SessionView(id: "aaaaaaaa", name: "aaaaaaaa", folder: "?", state: .unknown)])
        #expect(await reader(files, FakeProcesses([row(["kind": "background", "id": "aaaaaaaa", "state": "working"])])).light().sessions?.map(\.state) == [.works])
    }

    @Test func manySessionsAndSeveralWaits() async {
        let list = (0..<14).map { i in row(["sessionId": "0000000\(i % 10)-0000-0000-0000-0000000000\(10 + i)", "status": i % 5 == 0 ? "waiting" : i % 3 == 0 ? "busy" : "idle", "startedAt": i]) }
        let s = await reader(files, FakeProcesses(list)).full()
        #expect(s.sessions?.count == 14 && s.sessions?.prefix(3).allSatisfy { $0.state == .waits } == true && s.sessions?[3].state == .works)
        #expect(overall(s.sessions, readAt: s.readAt, now: NOW) == .waits)
    }

    @Test func finishedSessionsLeaveAfterTwelveHours() async {
        func job(_ id: String, _ hours: Double) -> [String: Any] {
            let at = Date(timeIntervalSince1970: (NOW - hours * HOUR) / 1000).ISO8601Format(.init(includingFractionalSeconds: true))
            files.put("/h/.claude/jobs/\(id)/state.json", json(["state": "done", "updatedAt": at]))
            return row(["sessionId": id, "kind": "background", "id": id, "state": "done"])
        }
        let r = await reader(files, FakeProcesses([job("aaaaaaaa", 13), job("bbbbbbbb", 2)])).light()
        #expect(r.sessions?.map(\.id) == ["bbbbbbbb"] && r.sessions?[0].sinceMs == 2 * HOUR)
    }

    @Test func theCrewIsListedUnderItsSessionAWorkflowsToo() async {
        let dir = "\(P)/\(SID)/subagents"
        func agent(_ path: String, _ note: [String: Any], seen: Double) {
            files.put("\(dir)/\(path).jsonl", "{}", modified: NOW - seen, created: NOW - seen - 5_000)
            files.put("\(dir)/\(path).meta.json", json(note), modified: NOW - seen)
        }
        agent("agent-one", ["description": "Read", "model": "haiku"], seen: 1_000)
        agent("workflows/wf_1/agent-two", ["description": "Weigh", "model": "opus", "inWorkflowRun": true], seen: 2_000)
        agent("agent-old", ["description": "Old", "finished": true], seen: 61 * MINUTE)
        files.put("\(dir)/workflows/wf_1/journal.jsonl", #"{"type":"result","key":"k","agentId":"two","result":"x"}"#)
        let r = reader(files, FakeProcesses([row(["status": "busy"]), row(["sessionId": OTHER, "status": "idle"])]))
        for _ in 0..<2 {
            let s = await r.full().sessions
            #expect(s?[0].crew == [AgentView(id: "one", name: "Read", model: "haiku", sinceMs: 6_000, isDone: false), AgentView(id: "two", name: "Weigh", model: "opus", sinceMs: 2_000, isDone: true)])
            #expect(s?[1].crew == [])
        }
        // Woken up: its note and its file changed.
        files.put("\(dir)/agent-one.jsonl", "{}", modified: NOW - 900)
        files.put("\(dir)/agent-one.meta.json", json(["description": "Read", "finished": true]))
        #expect(await r.full().sessions?[0].crew?.filter(\.isDone).count == 2)
        files.put("\(dir)/agent-one.jsonl", "{}{}", modified: NOW)
        files.put("\(dir)/agent-one.meta.json", json(["description": "Read again"]))
        #expect(await r.full().sessions?[0].crew?.first?.name == "Read again")
    }

    // Regression: see `aSilentAgentStaysWhileItsSessionIsNotAtRest`; a session moved to the background counts for its old id.
    @Test func aSilentAgentLeavesOnlyASessionAtRest() async {
        files.put("/h/.claude/jobs/abcdef01/state.json", json(["movedFromSessionId": OTHER]))
        files.put("\(P)/\(OTHER)/subagents/agent-one.jsonl", "{}", modified: NOW - 40 * MINUTE)
        for (state, count) in [("working", 1), ("done", 0)] {
            #expect(await reader(files, FakeProcesses([row(["kind": "background", "id": "abcdef01", "state": state])])).full().sessions?[0].crew?.count == count)
        }
    }

    @Test func aCrewThatCannotBeReadIsUnknownNotEmpty() async {
        let dir = "\(P)/\(SID)/subagents"
        files.put("\(dir)/agent-one.jsonl", "{}")
        files.broken = [dir]
        let r = reader(files, FakeProcesses([row(["status": "busy"]), row(["sessionId": OTHER, "status": "idle"])]))
        #expect(await r.full().sessions?.map(\.crew) == [nil, []])
        files.broken = ["\(dir)/agent-one.jsonl"]
        #expect(await r.full().sessions?[0].crew == .some(nil))
        files.broken = ["/h/.claude/projects"]
        #expect(await r.full().sessions?.map(\.crew) == [nil, nil])
        files.broken = []
        for i in 0...SessionsReader.ENTRIES_MAX { files.put("\(dir)/x\(i)", "") }
        #expect(await r.full().sessions?[0].crew == .some(nil))
    }

    @Test func tasksAbsentAreNotNoneUnreadableAreSaid() async {
        let r = reader(files, FakeProcesses([]))
        #expect(await r.full().tasks == nil)
        files.folders.insert("/h/.claude/state/tasks")
        #expect(await r.full().tasks == [])
        files.put("/h/.claude/state/tasks/half.json", "{\"id\":")
        files.put("/h/.claude/state/tasks/a.json", json(["id": "b", "text": "x", "status": "open", "addedAt": 1]))
        let s = await r.full()
        #expect(s.tasks == [] && s.unreadableTasks == 2)
        files.broken = ["/h/.claude/state/tasks"]
        #expect(await r.full().tasks == nil)
    }

    @Test func limitsAbsentAreUnknown() async {
        let r = reader(files, FakeProcesses([]))
        #expect(await r.full().limits == nil)
        files.put("/h/.claude/state/session-watch/limits.json", json(["at": NOW, "windows": [["kind": "five_hour", "percent": 20, "resetsAt": NOW + HOUR]]]))
        #expect(await r.full().limits?.five?.percent == 20)
    }

    @Test func onlyThePendingSheetsAreShown() async {
        let dir = "/h/.claude/state/portrait", r = reader(files, FakeProcesses([]))
        func sheets() async -> [PortraitSheet]? { await r.full().portrait?.sheets }
        #expect(await sheets() == [])
        files.put("\(dir)/proposition-2026-01-02.md", "1. [+] Second\u{1B}\n\n2. [-] Third\nfree words\n")
        files.put("\(dir)/proposition-2026-01-01.md", "1. [~] ancien: walks | nouveau: runs — a note — 3 jan")
        files.put("\(dir)/notes.md", "no")
        files.put("\(dir)/proposition-2025-12-01.md", "treated")
        files.put("\(dir)/traitees/proposition-2025-12-01.md", "appliquées: 1")
        #expect(await sheets() == [
            PortraitSheet(date: "2026-01-01", changes: [PortraitChange(kind: .changes, before: "walks", after: "runs — a note", source: "3 jan")], notes: []),
            PortraitSheet(date: "2026-01-02", changes: [PortraitChange(kind: .adds, after: "Second"), PortraitChange(kind: .removes, before: "Third")], notes: ["free words"])])
        files.put("\(dir)/traitees/proposition-2025-12-01.md", "en cours: 1")
        files.broken = ["\(dir)/proposition-2026-01-01.md"]
        #expect(await sheets()?.prefix(2).map(\.notes) == [["Application interrompue."], ["Fiche illisible."]])
        // Regressions: a treated copy that cannot be read counted as treated; spaces were changed in the words to look for.
        files.broken = ["\(dir)/traitees/proposition-2025-12-01.md"]
        #expect(await sheets()?.first?.notes == ["Fiche illisible."])
        files.put("\(dir)/proposition-2026-01-03.md", "1. [-] Draws\u{A0}:  maps — note")
        #expect(await sheets()?.last?.changes.first?.before == "Draws\u{A0}:  maps")
        files.broken = ["\(dir)/traitees"]
        #expect(await sheets() == nil)
        #expect(await r.full().portrait?.text == nil)
        files.put("/h/.claude/portrait.md", "# Camille")
        #expect(await r.full().portrait?.text == "# Camille")
        files.broken = [dir]
        #expect(await r.full().portrait?.sheets == nil)
        #expect(await r.full().portrait?.text == "# Camille")
    }

    @Test func aClickGoesToTheTerminalOrAttaches() async {
        let bg = "22222222-2222-3333-4444-555555555555", odd = "33333333-2222-3333-4444-555555555555", bare = "44444444-2222-3333-4444-555555555555"
        let p = FakeProcesses([row(["status": "busy", "pid": 5]), row(["sessionId": bg, "kind": "background", "id": "22222222", "state": "working", "pid": 6]),
                               row(["sessionId": odd, "kind": "background", "id": "a name", "state": "working"]), row(["sessionId": bare, "status": "idle", "pid": 7])])
        p.ttys = [5: "/dev/ttys004", 6: "/dev/ttys009"]
        let r = reader(files, p)
        #expect(await r.target(for: SID) == .none("sessions non lues"))
        _ = await r.light()
        #expect(await r.target(for: SID) == .terminal(tty: "/dev/ttys004"))
        #expect(await r.target(for: bg) == .attach(id: "22222222"))
        #expect(await r.target(for: odd) == .none("identifiant de session inattendu"))
        #expect(await r.target(for: bare) == .none("aucun terminal pour cette session"))
        // The number now belongs to another session.
        files.put("/h/.claude/sessions/5.json", json(["sessionId": OTHER]))
        #expect(await r.target(for: SID) == .none("cette session n'est plus là"))
    }
}
