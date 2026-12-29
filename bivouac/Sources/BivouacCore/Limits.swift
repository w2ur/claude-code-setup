// The two usage limits, from the file the session-watch job of the terminals leaves.
import Foundation

let LIMITS_OLD_MS = 30 * MINUTE
// A 7-day window's average pace is only trusted once this much of it has gone by.
private let MIN_ELAPSED = HOUR
let WINDOW = ["five_hour": 5 * HOUR, "seven_day": 7 * DAY]

struct Projection: Equatable { var landing: Double, fullAt: Double? }

/// Where the window stands at its reset, and when it fills if that comes first.
/// `at` is the time of the reading, never now: the share was true then.
/// 5 hours: the measured rate. 7 days: the average since the window began, since
/// a rate taken in active hours would run through nights and days off.
func projection(kind: String, percent: Double, at: Double, resetsAt: Double, ratePerHour: Double?) -> Projection? {
    guard let length = WINDOW[kind] else { return nil }
    if percent >= 100 { return Projection(landing: 100, fullAt: at) }
    var rate = ratePerHour
    if kind == "seven_day" {
        let elapsed = length - (resetsAt - at)
        rate = elapsed < MIN_ELAPSED ? nil : percent / (elapsed / HOUR)
    }
    guard let rate else { return nil }
    if rate <= 0 { return Projection(landing: percent, fullAt: nil) }
    let landing = percent + (resetsAt - at) / HOUR * rate
    return Projection(landing: landing, fullAt: landing >= 100 ? at + (100 - percent) / rate * HOUR : nil)
}

/// nil when the file is not what this reads. A window past its reset, missing or
/// malformed is unknown alone: the other one keeps its figures.
func limitsOf(_ data: Data, now: Double) -> LimitsView? {
    guard let file = jsonObject(data), let at = number(file["at"]), at > 0, at <= now + MINUTE, let windows = file["windows"] as? [Any] else { return nil }
    func view(_ kind: String) -> LimitView? {
        guard let w = windows.lazy.compactMap({ $0 as? [String: Any] }).first(where: { string($0["kind"]) == kind }),
              let percent = number(w["percent"]), percent >= 0 else { return nil }
        guard let resetsAt = number(w["resetsAt"]) else {
            // No reset time: the figure holds at most one window's length.
            return now - at < WINDOW[kind]! ? LimitView(percent: percent) : nil
        }
        guard resetsAt > now else { return nil }
        let p = projection(kind: kind, percent: percent, at: at, resetsAt: resetsAt, ratePerHour: number(w["ratePerHour"]))
        return LimitView(percent: percent, resetsInMs: resetsAt - now, landing: p.map { min(100, max(0, $0.landing)) },
                         fullEarlyMs: p?.fullAt.flatMap { $0 < resetsAt ? resetsAt - $0 : nil })
    }
    let age = max(0, now - at)
    return LimitsView(readMsAgo: age, isOld: age > LIMITS_OLD_MS, five: view("five_hour"), week: view("seven_day"))
}
