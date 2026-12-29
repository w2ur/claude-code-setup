import Foundation
import Testing
@testable import BivouacCore

private func view(_ s: SessionState) -> SessionView { SessionView(id: "\(s)", name: "n", folder: "f", state: s) }
private func rows(_ list: [[String: Any]]) -> [Row] { parseSessions(json(list))! }

@Suite struct CentralRule {
    @Test func aWaitWinsWhateverElseIsSaid() {
        #expect(stateOf(status: "waiting", state: nil) == .waits)
        #expect(stateOf(status: "idle", state: "blocked") == .waits)
        #expect(stateOf(status: "new-word", state: "blocked") == .waits)
        #expect(stateOf(status: "busy", state: nil) == .works)
        #expect(stateOf(status: "idle", state: "working") == .works)
        #expect(stateOf(status: "idle", state: "done") == .rests)
        #expect(stateOf(status: nil, state: "done") == .rests)
        // Both stayed « inconnu » for as long as claude listed them.
        #expect(stateOf(status: nil, state: "stopped") == .rests)
        #expect(stateOf(status: "idle", state: "failed") == .rests)
    }

    @Test func aWordNobodyKnowsOrNoWordIsUnknown() {
        #expect(stateOf(status: "napping", state: nil) == .unknown)
        #expect(stateOf(status: nil, state: "gone") == .unknown)
        #expect(stateOf(status: "idle", state: "paused") == .unknown)
        #expect(stateOf(status: "busy", state: "paused") == .unknown)
        #expect(stateOf(status: nil, state: nil) == .unknown)
        #expect(rows([row(["status": 3])])[0].state == .unknown)
        #expect(rows([row(["status": "idle", "state": ["x"]])])[0].state == .unknown)
    }

    // Regression: `idle` beside `waitingFor: "permission prompt"` was shown at rest, and the icon calm.
    @Test func aWaitReasonWithoutAWaitIsUnknown() {
        for waited in ["permission prompt", 3] as [Any] { #expect(rows([row(["status": "idle", "waitingFor": waited])])[0].state == .unknown) }
        #expect(rows([row(["status": "idle", "waitingFor": NSNull()])])[0].state == .rests)
        #expect(rows([row(["status": "waiting", "waitingFor": "anything"])])[0].state == .waits)
    }

    @Test func theIconPutsWaitsThenUnknownThenWorksThenCalm() {
        func icon(_ s: SessionState...) -> Overall { overall(s.map(view), readAt: NOW, now: NOW) }
        #expect(icon(.rests, .works, .unknown, .waits) == .waits)
        #expect(icon(.rests, .works, .unknown) == .unknown)
        #expect(icon(.rests, .works) == .works)
        #expect(icon(.rests) == .calm)
        #expect(icon() == .calm)
    }

    @Test func noReadingOrAnOldOneIsUnknown() {
        #expect(overall(nil, readAt: NOW, now: NOW) == .unknown)
        #expect(overall([], readAt: nil, now: NOW) == .unknown)
        #expect(overall([view(.rests)], readAt: NOW, now: NOW + 60_000) == .calm)
        #expect(overall([view(.rests)], readAt: NOW, now: NOW + 60_001) == .unknown)
        #expect(overall([view(.waits)], readAt: NOW, now: NOW + 60_001) == .unknown)
        // The clock was set back: the age is not known.
        #expect(overall([view(.rests)], readAt: NOW, now: NOW - 600_000) == .unknown)
    }
}

@Suite struct TheList {
    @Test func anAnswerOfAnotherShapeIsUnknownNeverAnEmptyList() {
        for bad in ["oops", "{}", "", #"[{"name":"no id"}]"#, "[3]", #"[{"sessionId":7}]"#] { #expect(parseSessions(Data(bad.utf8)) == nil) }
        #expect(parseSessions(Data("[]".utf8))?.isEmpty == true)
    }

    // Regression: one name cut inside an emoji made JSONSerialization refuse the list, and every session unknown.
    @Test func halfAnEmojiSpoilsOnlyItself() {
        func name(_ escaped: String) -> String? { parseSessions(Data(#"[{"sessionId":"a","name":"\#(escaped)"}]"#.utf8))?.first?.name }
        #expect(name(#"cut \ud83d"#) == "cut \u{FFFD}" && name(#"\uDE00 b"#) == "\u{FFFD} b" && name(#"\ud83d\ud83d\ude00"#) == "\u{FFFD}😀")
        // An escaped backslash before plain letters is no half.
        #expect(name(#"\\ud83d \ud83d"#) == #"\ud83d "# + "\u{FFFD}")
        #expect(parseSessions(Data(#"[{"sessionId":"a","name":"\ud83"#.utf8)) == nil)
        #expect(agentOf(AgentFile(id: "a", path: "/p", sessionId: SID, startedAt: NOW, seenAt: NOW), meta: Data(#"{"description":"Read \ud83d"}"#.utf8), ended: [], isResting: false, now: NOW)?.name == "Read \u{FFFD}")
    }

    @Test func noControlCharacterPasses() {
        let r = rows([row(["name": "a\u{1B}b\u{85}c\u{9B}d\u{202E}e\nf", "cwd": "/x/y\u{7}z"])])[0]
        #expect(r.name == "a b c d e f" && r.folder == "y z")
    }

    @Test func reasonsNameWhatIsAwaited() {
        let r = rows([row(["status": "waiting", "waitingFor": "permission prompt"]), row(["status": "waiting", "waitingFor": "input needed"]), row(["status": "waiting", "waitingFor": "something new"]),
                      row(["status": "waiting"]), row(["status": "busy", "waitingFor": "input needed"]), row(["kind": "background", "state": "blocked"]), row(["kind": "background", "state": "blocked", "waitingFor": "permission prompt"])])
        #expect(r.map(\.reason) == ["attend une autorisation", "attend une réponse", "attend", "attend", nil, "attend une réponse", "attend une autorisation"])
        #expect(r.map(\.mayAsk) == [false, true, false, false, false, true, false])
    }

    @Test func sinceComesOnlyFromANoteAboutThisSessionInThisState() {
        let r = rows([row(["status": "busy", "pid": 5])])[0]
        func at(_ o: [String: Any]) -> Double? { changedAt(r, process: ["sessionId": SID, "status": "busy", "statusUpdatedAt": NOW - 5].merging(o) { $1 }, job: nil, now: NOW) }
        #expect(at([:]) == NOW - 5)
        #expect(at(["sessionId": OTHER]) == nil)
        #expect(at(["status": "idle"]) == nil)
        #expect(at(["statusUpdatedAt": "soon"]) == nil)
        #expect(at(["statusUpdatedAt": NOW + 3_600_000]) == nil)
        #expect(changedAt(r, process: nil, job: nil, now: NOW) == nil)
    }

    @Test func aBackgroundSessionWithoutProcessIsDatedByItsJob() {
        let r = rows([row(["kind": "background", "id": "abcdef01", "state": "done"])])[0]
        #expect(changedAt(r, process: nil, job: ["state": "done", "updatedAt": "2026-12-21T22:48:35.438Z"], now: NOW) == 1_797_893_315_438)
        #expect(changedAt(r, process: nil, job: ["state": "working", "updatedAt": "2026-12-21T22:48:35.438Z"], now: NOW) == nil)
        #expect(changedAt(r, process: nil, job: ["state": "done"], now: NOW) == nil)
    }

    @Test func aBackgroundSessionLongOverLeavesTheList() {
        func gone(_ o: [String: Any], hours: Double?) -> Bool { isLongOver(rows([row(["kind": "background", "state": "done"].merging(o) { $1 })])[0], changedAt: hours.map { NOW - $0 * HOUR }, now: NOW) }
        #expect(gone([:], hours: 12.1))
        #expect(!gone([:], hours: 11.9))
        #expect(!gone([:], hours: nil))
        #expect(!gone(["pid": 4], hours: 40))
        #expect(!gone(["state": "blocked"], hours: 40))
        #expect(!gone(["state": "gone"], hours: 40))
        #expect(!gone(["kind": "interactive"], hours: 40))
    }

    @Test func waitsThenUnknownThenWorksThenRestsAndTheMostRecentFirst() {
        func one(_ id: String, _ o: [String: Any], _ at: Double?) -> (row: Row, changedAt: Double?) { (rows([row(["sessionId": id].merging(o) { $1 })])[0], at) }
        let all = [one("rest", ["status": "idle"], 9), one("work", ["status": "busy"], 9), one("odd", ["status": "?!"], nil), one("old", ["status": "waiting"], 2), one("new", ["status": "waiting"], 8),
                   one("undated", ["status": "waiting", "startedAt": 5], nil)]
        #expect(ordered(all).map(\.row.sessionId) == ["new", "undated", "old", "odd", "work", "rest"])
        #expect(ordered(all.reversed()).map(\.row.sessionId) == ["new", "undated", "old", "odd", "work", "rest"])
    }

    @Test func oneEntryPerSessionTheMostUrgent() {
        let twice = rows([row(["status": "idle"]), row(["status": "waiting"])]).map { (row: $0, changedAt: Double?.none) }
        #expect(ordered(twice).map(\.row.state) == [.waits])
    }

    @Test func onlyAWholeIdCanBeAttached() {
        #expect(isAttachId("abcdef01") && isAttachId(SID))
        for bad in ["", "abc", "abcdef012", "ABCDEF01", "abcdef01\n", "my session", "abcdef01-", "--help00", SID + "0", "abcdef01; ls"] { #expect(!isAttachId(bad)) }
    }
}
