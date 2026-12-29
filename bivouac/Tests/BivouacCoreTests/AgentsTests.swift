import Foundation
import Testing
@testable import BivouacCore

private func file(_ id: String = "a", seen: Double = NOW, started: Double = NOW - 90_000, session: String = SID) -> AgentFile {
    AgentFile(id: id, path: "/p/\(session)/agent-\(id).jsonl", sessionId: session, startedAt: started, seenAt: seen)
}

@Suite struct Agents {
    @Test func aMovedCopyCountsOnceUnderTheLatest() {
        let all = uniqueAgents([file("a1", seen: 200, started: 100), file("b2", seen: 300, started: 150), file("a1", seen: 250, started: 90, session: OTHER)]).sorted { $0.id < $1.id }
        #expect(all.map(\.id) == ["a1", "b2"])
        #expect(all[0].sessionId == OTHER && all[0].startedAt == 90)
    }

    @Test func doneByItsNoteLostAfterALongSilence() {
        let old = file(seen: NOW - 40 * MINUTE)
        #expect(agentOf(old, meta: json(["description": "Check", "model": "claude-opus-5-6", "finished": true]), ended: [], isResting: true, now: NOW) == AgentView(id: "a", name: "Check", model: "opus", sinceMs: 40 * MINUTE, isDone: true))
        #expect(agentOf(old, meta: json(["description": "Check"]), ended: [], isResting: true, now: NOW) == nil)
        #expect(agentOf(file(), meta: json(["description": "Check", "model": "sonnet"]), ended: [], isResting: true, now: NOW) == AgentView(id: "a", name: "Check", model: "sonnet", sinceMs: 90_000, isDone: false))
        #expect(agentOf(file(), meta: json(["finished": "true"]), ended: [], isResting: true, now: NOW)?.isDone == false)
    }

    // Regression: an agent in a tool call of more than 30 minutes left the crew of a working session, which then said "none".
    @Test func aSilentAgentStaysWhileItsSessionIsNotAtRest() {
        #expect(agentOf(file(seen: NOW - 40 * MINUTE), meta: nil, ended: [], isResting: false, now: NOW)?.isDone == false)
    }

    @Test func withoutAReadableNoteItIsStillThere() {
        for meta in [nil, Data(#"{"descr"#.utf8)] { #expect(agentOf(file(), meta: meta, ended: [], isResting: true, now: NOW)?.name == "agent") }
    }

    @Test func aWorkflowAgentIsDoneOnceItsJournalHoldsItsResult() {
        let ended = endedOf(Data("""
        {"type":"started","key":"v2:9","agentId":"b"}
        {"type":"result","key":"v2:9","agentId":"a","result":"it quoted {\\"type\\":\\"result\\",\\"key\\":\\"\\",\\"agentId\\":\\"c\\""}
        """.utf8))
        #expect(ended == ["a"])
        #expect(agentOf(file(seen: NOW - 40 * MINUTE), meta: json(["inWorkflowRun": true]), ended: ended, isResting: true, now: NOW)?.isDone == true)
        #expect(agentOf(file("b"), meta: json(["inWorkflowRun": true]), ended: ended, isResting: true, now: NOW)?.isDone == false)
    }
}
