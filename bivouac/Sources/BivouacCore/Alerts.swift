// Which waiting sessions are news: one alert per question, however often it is read again.
import Foundation

public struct Alerts: Sendable {
    /// Two readings date the same change a little apart.
    static let SAME_MS = 2_000.0
    private struct Told { var since: Double?, waited: Bool, ask: String?, reason: String? }
    private var told: [String: Told]?
    public init() {}

    /// The sessions that have started to wait since the last call. What already waits at the first reading is told by the icon alone.
    /// `now`: the clock of the reading, from which its durations count.
    public mutating func news(_ sessions: [SessionView]?, now: Double) -> [SessionView] {
        // Not read: nobody has answered, nobody has asked.
        guard let sessions else { return [] }
        let isFirst = told == nil
        // A session missing from one reading keeps its date.
        var next = told ?? [:], news: [SessionView] = []
        for s in sessions {
            let old = next[s.id]
            guard s.state == .waits else { next[s.id]?.waited = false; continue }
            let since = s.sinceMs.map { now - $0 }
            next[s.id] = Told(since: since ?? old?.since, waited: true, ask: s.ask, reason: s.reason)
            if !isFirst, !isSame(s, since, old) { news.append(s) }
        }
        told = next
        return news
    }

    private func isSame(_ s: SessionView, _ since: Double?, _ old: Told?) -> Bool {
        guard let old else { return false }
        // An unknown state in between does not make a new question; a later date does.
        if let since, let known = old.since, since <= known + Self.SAME_MS { return true }
        guard old.waited else { return false }
        // A background job's date moves each time its file is written: the words decide. Two permission prompts in a row have the same ones, and only the date.
        return since == nil || (s.ask == old.ask && s.reason == old.reason && s.reason != PERMISSION)
    }
}
