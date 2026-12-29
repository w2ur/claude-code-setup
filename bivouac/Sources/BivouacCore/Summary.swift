// What the bubble under the icon says, in words. Same rule as everywhere: not read, not understood or too old is « inconnu ».
import Foundation

public struct Summary: Sendable, Equatable {
    public struct Line: Sendable, Equatable, Identifiable { public var id: String, name: String, note: String, ask: String?, request: RequestView? }
    public struct Limit: Sendable, Equatable { public var figure: String, label: String }

    /// Why nothing is known. The lists are then empty.
    public var unknownWhy: String?
    public var waiting: [Line] = [], others: [Line] = []
    /// « 3 autres au repos »
    public var rest: String?
    /// Never on this Mac: nothing is said of them.
    public var absent: Set<Place>
    /// nil: absent, or this reading did not look at them and the next one will.
    public var limits: [Limit]?, tasks: String?, nextTask: String?

    static let WAITING_MAX = 3, OTHERS_MAX = 5

    /// `isFresh`: the sessions were read less than a minute ago. `isFull`: limits and tasks were looked at.
    public init(_ scene: SceneState?, isFresh: Bool, isFull: Bool, why: String?, now: Double, answered: Set<String> = [], asked: String? = nil, calendar: Calendar = .current) {
        absent = Set(scene?.absent ?? [])
        if isFresh, let sessions = scene?.sessions {
            func lines(_ state: SessionState, _ note: (SessionView) -> String) -> [Line] {
                sessions.filter { $0.state == state }.map { Line(id: $0.id, name: $0.name, note: note($0), ask: $0.ask, request: $0.request) }
            }
            // The one being answered stays first, whoever comes meanwhile: nothing moves under the pointer.
            let all = lines(.waits) { $0.sinceMs.map(durationLabel) ?? "" }, waits = all.filter { $0.id == asked } + all.filter { $0.id != asked }
            waiting = Array(waits.prefix(Self.WAITING_MAX)).map { l in
                var l = l
                // Said until the next reading shows the session at work.
                if answered.contains(l.id) { (l.note, l.ask, l.request) = ("répondu", nil, nil); return l }
                l.ask = l.request?.tool.map { "\($0) demande l’autorisation" } ?? l.request?.questions.first?.text ?? l.ask ?? sessions.first { $0.id == l.id }?.reason
                return l
            }
            // Those that do not fit are still said to wait.
            let busy = waits.dropFirst(Self.WAITING_MAX).map { Line(id: $0.id, name: $0.name, note: "attend", ask: nil, request: nil) } + lines(.unknown) { _ in "inconnu" } + lines(.works) { _ in "travaille" }
            others = Array(busy.prefix(Self.OTHERS_MAX))
            let more = busy.count - others.count, resting = sessions.count { $0.state == .rests }
            let isAlone = waiting.isEmpty && busy.isEmpty
            rest = [more > 0 ? "\(more) de plus dans Bivouac" : nil,
                    resting > 0 ? (isAlone ? "\(resting) session\(resting > 1 ? "s" : "") au repos" : "\(resting) autre\(resting > 1 ? "s" : "") au repos") : nil]
                .compactMap { $0 }.joined(separator: ", ")
            if rest == "" { rest = sessions.isEmpty ? "Aucune session pour l’instant" : nil }
        } else {
            unknownWhy = why ?? "aucune lecture pour l’instant"
        }
        guard isFull, let scene else { return }
        if !absent.contains(.limits) { limits = [Self.limit("5 heures", scene.limits?.five, scene.limits, now, calendar), Self.limit("semaine", scene.limits?.week, scene.limits, now, calendar)] }
        guard !absent.contains(.tasks) else { return }
        if let all = scene.tasks {
            let mine = all.filter { $0.who == "toi" && !$0.isDone }
            tasks = mine.isEmpty ? "Aucune tâche pour toi" : "\(mine.count) tâche\(mine.count > 1 ? "s" : "") pour toi"
            nextTask = scene.unreadableTasks > 0 ? "\(scene.unreadableTasks) illisible\(scene.unreadableTasks > 1 ? "s" : "")" : mine.lazy.compactMap(\.due).first.map { $0.first?.isNumber == true ? "prochaine : " + $0 : $0 }
        } else { tasks = "Tâches : inconnu" }
    }

    private static func limit(_ name: String, _ limit: LimitView?, _ all: LimitsView?, _ now: Double, _ calendar: Calendar) -> Limit {
        guard let limit, let all else { return Limit(figure: "inconnu", label: name) }
        let end = all.isOld ? ", lu il y a \(durationLabel(all.readMsAgo))" : limit.resetsInMs.map { ", jusqu’à " + momentLabel(now + $0, now: now, calendar: calendar) } ?? ""
        return Limit(figure: "\(Int(limit.percent.rounded(.down)))\u{202F}%", label: name + end)
    }
}

/// « 4 min », « 2 h », « 3 j »
func durationLabel(_ ms: Double) -> String {
    ms < MINUTE ? "à l’instant" : ms < HOUR ? "\(Int(ms / MINUTE)) min" : ms < DAY ? "\(Int(ms / HOUR)) h" : "\(Int(ms / DAY)) j"
}

/// « 19 h », « 19 h 20 » within a day, else the weekday.
func momentLabel(_ at: Double, now: Double, calendar: Calendar) -> String {
    let d = calendar.dateComponents([.weekday, .hour, .minute], from: Date(timeIntervalSince1970: at / 1000))
    if at - now >= DAY { return ["dimanche", "lundi", "mardi", "mercredi", "jeudi", "vendredi", "samedi"][d.weekday! - 1] }
    return "\(d.hour!) h" + (d.minute! == 0 ? "" : String(format: " %02d", d.minute!))
}
