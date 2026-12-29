import Testing
@testable import BivouacCore

@Suite struct AlertsTests {
    func s(_ id: String, _ state: SessionState = .waits, since: Double? = nil) -> SessionView {
        SessionView(id: id, name: id, folder: "atlas", state: state, sinceMs: since.map { NOW - $0 })
    }
    func ids(_ a: inout Alerts, _ all: [SessionView]?, now: Double = NOW) -> [String] { a.news(all, now: now).map(\.id) }

    // Regression: gone for one reading, then back with the same question.
    @Test func aSessionMissingFromOneReadingIsNotRepeated() {
        var a = Alerts()
        _ = ids(&a, [])
        #expect(ids(&a, [s("a", since: 5)]) == ["a"])
        #expect(ids(&a, []) == [])
        #expect(ids(&a, [s("a", since: 5)]) == [])
    }

    // Regression: a blocked job rewritten while it waits has a later date and the same question.
    @Test func aLaterDateAloneIsNewOnlyForAPermission() {
        func one(_ since: Double, _ ask: String?, _ reason: String) -> [SessionView] { [SessionView(id: "a", name: "a", folder: "f", state: .waits, sinceMs: NOW - since, reason: reason, ask: ask)] }
        var a = Alerts()
        _ = ids(&a, [])
        #expect(ids(&a, one(5, "Q1", "attend une réponse")) == ["a"])
        #expect(ids(&a, one(9_000, "Q1", "attend une réponse")) == [])
        #expect(ids(&a, one(20_000, "Q2", "attend une réponse")) == ["a"])
        #expect(ids(&a, one(40_000, nil, "attend une autorisation")) == ["a"])
        #expect(ids(&a, one(60_000, nil, "attend une autorisation")) == ["a"])
    }

    @Test func oneAlertPerQuestion() {
        var a = Alerts()
        #expect(ids(&a, [s("old", since: 1)]) == [])
        #expect(ids(&a, [s("old", since: 1), s("new", since: 5)]) == ["new"])
        #expect(ids(&a, [s("old", since: 1), s("new", since: 900)]) == [])
        // Answered, at work, then a second question.
        #expect(ids(&a, [s("old", .works), s("new", since: 5)]) == [])
        #expect(ids(&a, [s("old", since: 60_000), s("new", since: 5)]) == ["old"])
    }

    @Test func aFailedOrUnknownReadingDoesNotRepeatIt() {
        var a = Alerts()
        _ = ids(&a, [s("a", .works)])
        #expect(ids(&a, [s("a", since: 5)]) == ["a"])
        #expect(ids(&a, nil) == [])
        #expect(ids(&a, [s("a", .unknown)]) == [])
        #expect(ids(&a, [s("a", since: 5)]) == [])
    }

    @Test func withoutADateAWaitThatStoppedIsNew() {
        var a = Alerts()
        _ = ids(&a, [s("a", .works)])
        #expect(ids(&a, [s("a")]) == ["a"])
        #expect(ids(&a, [s("a")]) == [])
        _ = ids(&a, [s("a", .works)])
        #expect(ids(&a, [s("a")]) == ["a"])
    }

    @Test func aFirstReadingThatFailedIsNotAFirstReading() {
        var a = Alerts()
        #expect(ids(&a, nil) == [])
        #expect(ids(&a, [s("a", since: 5)]) == [])
    }
}
