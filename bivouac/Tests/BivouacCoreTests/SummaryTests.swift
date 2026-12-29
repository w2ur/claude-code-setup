import Foundation
import Testing
@testable import BivouacCore

@Suite struct SummaryTests {
    var utc: Calendar { var c = Calendar(identifier: .gregorian); c.timeZone = TimeZone(identifier: "UTC")!; return c }
    func s(_ id: String, _ state: SessionState, ask: String? = nil) -> SessionView {
        SessionView(id: id, name: id, folder: "atlas", state: state, sinceMs: 4 * MINUTE, reason: state == .waits ? "attend une autorisation" : nil, ask: ask)
    }
    func scene(_ sessions: [SessionView]?, limits: LimitsView? = nil, tasks: [TaskView]? = [], unreadable: Int = 0) -> SceneState {
        SceneState(readAt: NOW, sessions: sessions, unknownWhy: nil, limits: limits, tasks: tasks, unreadableTasks: unreadable, portrait: nil, pitches: [:])
    }
    func sum(_ scene: SceneState?, fresh: Bool = true, full: Bool = true) -> Summary { Summary(scene, isFresh: fresh, isFull: full, why: "panne", now: NOW, calendar: utc) }

    @Test func waitingFirstThenUnknownThenWork() {
        let r = sum(scene([s("a", .waits, ask: "Je garde ?"), s("b", .waits), s("c", .works), s("d", .unknown), s("e", .rests)]))
        #expect(r.waiting.map(\.ask) == ["Je garde ?", "attend une autorisation"])
        #expect(r.waiting[0].note == "4 min")
        #expect(r.others.map(\.note) == ["inconnu", "travaille"])
        #expect(r.rest == "1 autre au repos")
    }

    @Test func whatDoesNotFitIsSaid() {
        let r = sum(scene((0..<5).map { s("w\($0)", .waits) } + (0..<6).map { s("t\($0)", .works) }))
        #expect(r.waiting.count == 3 && r.others.prefix(2).allSatisfy { $0.note == "attend" })
        #expect(r.rest == "3 de plus dans Bivouac")
    }

    @Test func anOldReadingShowsNoSession() {
        let r = sum(scene([s("a", .rests)]), fresh: false)
        #expect(r.unknownWhy == "panne" && r.waiting.isEmpty && r.others.isEmpty && r.rest == nil)
        #expect(sum(nil).unknownWhy == "panne")
        #expect(sum(scene(nil)).unknownWhy == "panne")
    }

    @Test func limitsAndTasksNotReadAreNotCalm() {
        #expect(sum(scene([]), full: false).limits == nil && sum(scene([]), full: false).tasks == nil)
        let r = sum(scene([], tasks: nil))
        #expect(r.limits?.map(\.figure) == ["inconnu", "inconnu"] && r.tasks == "Tâches : inconnu")
        #expect(sum(scene([], unreadable: 2)).nextTask == "2 illisibles")
    }

    @Test func whatNeverWasHereIsNotSpokenOf() {
        var none = scene([], tasks: nil); none.absent = [.limits, .tasks, .portrait]
        for full in [true, false] {
            let r = sum(none, full: full)
            #expect(r.absent == [.limits, .tasks, .portrait] && r.limits == nil && r.tasks == nil && r.nextTask == nil)
            #expect(r.rest == "Aucune session pour l’instant")
        }
        // One alone: the others are still said.
        none.absent = [.limits]
        #expect(sum(none).limits == nil && sum(none).tasks == "Tâches : inconnu")
        none.absent = [.tasks]
        #expect(sum(none).limits?.map(\.figure) == ["inconnu", "inconnu"] && sum(none).tasks == nil)
    }

    @Test func limitsSayWhenTheyReset() {
        let day = NOW - NOW.truncatingRemainder(dividingBy: DAY)
        let l = LimitsView(readMsAgo: 0, isOld: false, five: LimitView(percent: 42.9, resetsInMs: day + DAY + 3 * HOUR + 5 * MINUTE - NOW), week: LimitView(percent: 59, resetsInMs: 3 * DAY))
        let r = sum(scene([], limits: l)).limits!
        #expect(r[0].figure == "42\u{202F}%")
        #expect(r[1].label.hasSuffix("di") || r[1].label.hasSuffix("dimanche"))
        var old = l; old.isOld = true; old.readMsAgo = 45 * MINUTE
        #expect(sum(scene([], limits: old)).limits![0].label == "5 heures, lu il y a 45 min")
        #expect(momentLabel(day + 19 * HOUR, now: day, calendar: utc) == "19 h")
        #expect(momentLabel(day + 19 * HOUR + 5 * MINUTE, now: day, calendar: utc) == "19 h 05")
    }

    @Test func onlyMyOpenTasksCount() {
        let t = [TaskView(id: "a", text: "a", who: "toi", due: "20 déc.", isDone: true), TaskView(id: "b", text: "b", who: "toi", due: "23 déc."), TaskView(id: "c", text: "c", who: "claude", due: "1 janv.")]
        let r = sum(scene([], tasks: t))
        #expect(r.tasks == "1 tâche pour toi" && r.nextTask == "prochaine : 23 déc.")
    }
}
