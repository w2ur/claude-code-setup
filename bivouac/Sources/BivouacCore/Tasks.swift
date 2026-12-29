// The open tasks of every session: one small JSON file per task, shared with the desk mod.
import Foundation

/// A task just ticked stays in the list this long, so that it can be unticked.
let TICKED_KEPT_MS = HOUR
/// The desk mod keeps this many UTF-16 units of a task's text.
let TASK_CUT = 300

struct TaskFile: Equatable {
    var id: String, text: String, project: String?, isOwner: Bool, status: String
    var addedAt: Double, due: String?, endedAt: Double?
    /// The session that wrote it down.
    var session: String?
}

public func isTaskId(_ id: String) -> Bool { id.wholeMatch(of: /[a-z0-9][a-z0-9-]{0,63}/) != nil }

/// nil when the file is no task: counted as unreadable, never dropped in silence.
func taskOf(_ t: [String: Any]?) -> TaskFile? {
    guard let t else { return nil }
    func clean(_ key: String, _ max: Int) -> String? { string(string(t[key]).map { String(oneLine($0).prefix(max)) }) }
    guard let text = clean("text", TASK_CUT), let id = clean("id", 64), isTaskId(id), let addedAt = number(t["addedAt"]),
          let status = string(t["status"]), ["open", "done", "dropped"].contains(status) else { return nil }
    let due = clean("due", 10).flatMap { $0.wholeMatch(of: /\d{4}-\d{2}-\d{2}/) == nil ? nil : $0 }
    let project = clean("project", 60)
    return TaskFile(id: id, text: text, project: project == "general" ? nil : project, isOwner: string(t["who"]) != "claude",
                    status: status, addedAt: addedAt, due: due, endedAt: number(t["endedAt"]), session: clean("session", 64).flatMap { isSafeName($0) ? $0 : nil })
}

private let MONTHS = ["janv.", "févr.", "mars", "avr.", "mai", "juin", "juil.", "août", "sept.", "oct.", "nov.", "déc."]

/// « 23 déc. », « aujourd'hui », « en retard, 20 déc. », « 3 janv. 2028 » in another year. A due date is a day on the owner's calendar.
func dueLabel(_ due: String, now: Double, calendar: Calendar = .current) -> String {
    let part = due.split(separator: "-").compactMap { Int($0) }
    guard part.count == 3, (1...12).contains(part[1]), DateComponents(year: part[0], month: part[1], day: part[2]).isValidDate(in: calendar) else { return due }
    let d = calendar.dateComponents([.year, .month, .day], from: Date(timeIntervalSince1970: now / 1000))
    let today = [d.year!, d.month!, d.day!]
    if part == today { return "aujourd'hui" }
    let day = "\(part[2]) \(MONTHS[part[1] - 1])" + (part[0] == today[0] ? "" : " \(part[0])")
    return part.lexicographicallyPrecedes(today) ? "en retard, \(day)" : day
}

/// Whole days on the calendar, whatever the hour.
func daysTo(_ due: String, now: Double, calendar: Calendar = .current) -> Int? {
    let part = due.split(separator: "-").compactMap { Int($0) }
    guard part.count == 3 else { return nil }
    // The two dates are compared in universal time: a day whose midnight does not exist still counts for one.
    var plain = Calendar(identifier: .gregorian)
    plain.timeZone = .gmt
    let day = DateComponents(year: part[0], month: part[1], day: part[2])
    var here = Calendar(identifier: .gregorian)
    here.timeZone = calendar.timeZone
    let today = here.dateComponents([.year, .month, .day], from: Date(timeIntervalSince1970: now / 1000))
    guard day.isValidDate(in: plain), let to = plain.date(from: day), let from = plain.date(from: today) else { return nil }
    return plain.dateComponents([.day], from: from, to: to).day
}

/// The owner's before Claude's; in each, dated ones by date, then the oldest. One just ticked keeps its place: a list that moves under the click loses the reader.
func board(_ tasks: [TaskFile], now: Double, folder: (TaskFile) -> String? = { _ in nil },
           links: (_ text: String, _ folder: String?) -> [TextLink] = { _, _ in [] }) -> [TaskView] {
    let shown = tasks.filter { t in t.status == "open" || (t.status == "done" && t.endedAt.map { now - $0 < TICKED_KEPT_MS } ?? false) }
    func key(_ t: TaskFile) -> (Int, String, Double, String) { (t.isOwner ? 0 : 1, t.due ?? "9", t.addedAt, t.id) }
    return shown.sorted { key($0) < key($1) }.map {
        let place = folder($0)
        return TaskView(id: $0.id, text: $0.text, who: $0.isOwner ? "toi" : "claude", due: $0.due.map { dueLabel($0, now: now) }, project: $0.project, isDone: $0.status == "done",
                 dueInDays: $0.due.flatMap { daysTo($0, now: now) }, addedMsAgo: max(0, now - $0.addedAt), folder: place.map { plainOf(($0 as NSString).lastPathComponent) },
                 links: links($0.text, place))
    }
}

/// A new session on a task. The prompt names the task and where its text is: the text itself never enters a command line.
public enum Start: Sendable, Equatable {
    case session(task: String, folder: String)
    case none(String)
}

enum Ticked { case write(Data), already, no(String) }

/// The task's new content. Fields this does not know are kept.
func ticked(_ data: Data, id: String, done: Bool, now: Double) -> Ticked {
    guard var raw = jsonObject(data), let task = taskOf(raw), task.id == id else { return .no("tâche illisible") }
    if task.status == (done ? "done" : "open") { return .already }
    if task.status == "dropped" { return .no("tâche abandonnée") }
    raw["status"] = done ? "done" : "open"
    raw["endedAt"] = done ? NSNumber(value: Int64(now)) : nil
    guard var out = try? JSONSerialization.data(withJSONObject: raw, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]) else { return .no("tâche illisible") }
    out.append(10)
    return .write(out)
}

/// What a tick leaves: `failed` in French when nothing was written, and the list as it now is.
public struct TaskChange: Sendable, Equatable {
    public var failed: String?
    public var tasks: [TaskView]?
    public var unreadableTasks: Int
}
