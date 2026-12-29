// The central rule: never calm by default. Only words that were observed mean
// something; anything else, or no word at all, is unknown.
import Foundation

let MINUTE = 60_000.0, HOUR = 60 * MINUTE, DAY = 24 * HOUR
/// A reading older than this says nothing about now.
public let STALE_MS = 60_000.0
/// A finished background session leaves the list this long after its end.
let FINISHED_KEPT_MS = 12 * HOUR

private let STATUS: [String: SessionState] = ["waiting": .waits, "busy": .works, "idle": .rests]
// "stopped" and "failed" stay in the list like "done": over, nobody is waited for.
private let STATE: [String: SessionState] = ["blocked": .waits, "working": .works, "done": .rests, "stopped": .rests, "failed": .rests]

/// `status` is the process's word, `state` the background job's. A wait is
/// certain whoever says it; otherwise every word present must be understood.
func stateOf(status: String?, state: String?) -> SessionState {
    let said = [status.map { STATUS[$0] ?? .unknown }, state.map { STATE[$0] ?? .unknown }].compactMap { $0 }
    for one in [SessionState.waits, .unknown, .works, .rests] where said.contains(one) { return one }
    return .unknown
}

/// What the icon says. Calm needs a fresh reading in which every session was understood.
public func overall(_ sessions: [SessionView]?, readAt: Double?, now: Double) -> Overall {
    guard let sessions, let readAt, abs(now - readAt) <= STALE_MS else { return .unknown }
    let states = Set(sessions.map(\.state))
    return states.contains(.waits) ? .waits : states.contains(.unknown) ? .unknown : states.contains(.works) ? .works : .calm
}

let PERMISSION = "attend une autorisation"

/// One session as `claude agents --json --all` gives it.
struct Row: Equatable, Sendable {
    var sessionId: String, name: String, cwd: String
    var isBackground: Bool
    var jobId: String?, pid: Int32?
    var status: String?, jobState: String?, waitingFor: String?
    var startedAt: Double?

    /// Something awaited while no word says "waits" is a form nobody knows: never at rest.
    var state: SessionState {
        let said = stateOf(status: status, state: jobState)
        return waitingFor == nil || said == .waits ? said : .unknown
    }
    var folder: String { plainOf(cwd.split(separator: "/").last.map(String.init) ?? "?") }

    /// A permission prompt is a wait without a question.
    var mayAsk: Bool { state == .waits && (waitingFor == "input needed" || (waitingFor == nil && isBackground && jobState == "blocked")) }
    var reason: String? {
        guard state == .waits else { return nil }
        return waitingFor == "permission prompt" ? PERMISSION : mayAsk ? "attend une réponse" : "attend"
    }
}

/// nil when the answer is not the list this reads: an unknown shape must not look like "no session".
func parseSessions(_ data: Data) -> [Row]? {
    guard let list = jsonValue(data) as? [Any] else { return nil }
    var rows: [Row] = []
    for one in list {
        guard let s = one as? [String: Any], let id = string(s["sessionId"]) else { return nil }
        // Present but not a text: a word nobody knows, not an absent one.
        func word(_ key: String) -> String? { s[key].flatMap { $0 is NSNull ? nil : ($0 as? String) ?? "?" } }
        rows.append(Row(
            sessionId: id, name: oneLine(string(s["name"]) ?? String(id.prefix(8))), cwd: string(s["cwd"]) ?? "",
            isBackground: string(s["kind"]) == "background", jobId: string(s["id"]),
            pid: number(s["pid"]).flatMap { Int32(exactly: $0) }.flatMap { $0 > 0 ? $0 : nil },
            status: word("status"), jobState: word("state"), waitingFor: word("waitingFor"), startedAt: number(s["startedAt"])))
    }
    return rows
}

/// When the session entered the state shown: from the process's own note, else the
/// background job's. A note about another session or another state dates nothing.
func changedAt(_ row: Row, process: [String: Any]?, job: [String: Any]?, now: Double) -> Double? {
    func past(_ at: Double?) -> Double? { at.flatMap { $0 > 0 && $0 <= now + MINUTE ? $0 : nil } }
    if let process, string(process["sessionId"]) == row.sessionId, let status = row.status, string(process["status"]) == status,
       let at = past(number(process["statusUpdatedAt"])) { return at }
    if row.isBackground, let job, let state = row.jobState, string(job["state"]) == state { return past(instant(job["updatedAt"])) }
    return nil
}

/// A background session that is over and has no process. No known end: it stays.
func isLongOver(_ row: Row, changedAt: Double?, now: Double) -> Bool {
    guard row.isBackground, row.pid == nil, row.state == .rests, let changedAt else { return false }
    return now - changedAt > FINISHED_KEPT_MS
}

private let ORDER: [SessionState: Int] = [.waits: 0, .unknown: 1, .works: 2, .rests: 3]

/// Waits, unknown, works, rests; in each, the most recent change first. One entry per session id.
func ordered(_ all: [(row: Row, changedAt: Double?)]) -> [(row: Row, changedAt: Double?)] {
    var seen = Set<String>()
    func recent(_ x: (row: Row, changedAt: Double?)) -> Double { x.changedAt ?? x.row.startedAt ?? 0 }
    return all.sorted {
        let (a, b) = (ORDER[$0.row.state]!, ORDER[$1.row.state]!)
        if a != b { return a < b }
        if recent($0) != recent($1) { return recent($0) > recent($1) }
        return $0.row.sessionId < $1.row.sessionId
    }.filter { seen.insert($0.row.sessionId).inserted }
}
