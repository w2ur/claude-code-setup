// The subagents of a session, from the files kept beside its transcript:
// `<session>/subagents/**/agent-<id>.jsonl`, and a `.meta.json` naming its task
// and model and, once it is over, `finished`. An agent of a workflow never gets
// that mark: its run's `journal.jsonl` holds its result.
import Foundation

let AGENT_SHOWN_MS = 60 * MINUTE
/// An unfinished agent silent this long was cut off, if its session is at rest.
private let LOST_MS = 30 * MINUTE

struct AgentFile: Equatable, Sendable { var id: String, path: String, sessionId: String, startedAt: Double, seenAt: Double }

/// A session moved to the background keeps a copy of its agents' files: one entry each, the latest.
func uniqueAgents(_ files: [AgentFile]) -> [AgentFile] {
    var out: [String: AgentFile] = [:]
    for one in files {
        guard let held = out[one.id] else { out[one.id] = one; continue }
        var kept = held.seenAt < one.seenAt ? one : held
        kept.startedAt = min(one.startedAt, held.startedAt)
        out[one.id] = kept
    }
    return Array(out.values)
}

/// nil when it was cut off. While its session is not at rest, a silent agent may be in
/// one long tool call: it stays, rather than a crew that says "none". Without a readable note the agent is still there: it is shown without its name.
func agentOf(_ file: AgentFile, meta: Data?, ended: Set<String>, isResting: Bool, now: Double) -> AgentView? {
    let m = meta.flatMap(jsonObject) ?? [:]
    let isDone = isTrue(m["finished"]) || ended.contains(file.id)
    if !isDone, isResting, now - file.seenAt > LOST_MS { return nil }
    func text(_ key: String) -> String? { string(string(m[key]).map(oneLine)) }
    let model = text("model") ?? ""
    let family = ["fable", "opus", "sonnet", "haiku"].first { model.lowercased().contains($0) }
    return AgentView(id: file.id, name: text("description") ?? text("agentType") ?? "agent", model: family ?? model,
                     sinceMs: max(0, now - (isDone ? file.seenAt : file.startedAt)), isDone: isDone)
}

/// The agents whose end a journal records, from the head of each `result` line:
/// the rest of the line is the whole answer, which may quote anything.
func endedOf(_ journal: Data) -> Set<String> {
    var out = Set<String>()
    for line in journal.split(separator: 10) {
        let head = String(decoding: line.prefix(400), as: UTF8.self)
        guard let found = head.firstMatch(of: /^\{"type":"result","key":"[^"]*","agentId":"([^"]+)"/) else { continue }
        out.insert(String(found.1))
    }
    return out
}
