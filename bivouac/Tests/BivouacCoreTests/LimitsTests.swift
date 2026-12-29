import Foundation
import Testing
@testable import BivouacCore

private func read(_ windows: [[String: Any]], at: Double = NOW, now: Double = NOW) -> LimitsView? { limitsOf(json(["at": at, "windows": windows]), now: now) }
private func five(_ o: [String: Any] = [:]) -> [String: Any] { ["kind": "five_hour", "percent": 48, "resetsAt": NOW + 1.7 * HOUR, "ratePerHour": 6].merging(o) { $1 } }
private func week(_ o: [String: Any] = [:]) -> [String: Any] { ["kind": "seven_day", "percent": 50, "resetsAt": NOW + 60 * HOUR, "ratePerHour": 99].merging(o) { $1 } }

@Suite struct Limits {
    // The cases of the tool that writes these limits.
    @Test func fiveHoursLandAtTheMeasuredRateAndSevenDaysAtTheAverage() {
        #expect(projection(kind: "five_hour", percent: 48, at: NOW, resetsAt: NOW + 1.7 * HOUR, ratePerHour: 6)?.landing.rounded() == 58)
        #expect(projection(kind: "seven_day", percent: 50, at: NOW, resetsAt: NOW + 60 * HOUR, ratePerHour: 99)?.landing.rounded() == 78)
        #expect(projection(kind: "five_hour", percent: 48, at: NOW, resetsAt: NOW + HOUR, ratePerHour: 0) == Projection(landing: 48, fullAt: nil))
        #expect(projection(kind: "five_hour", percent: 80, at: NOW, resetsAt: NOW + (4 + 1 / 3) * HOUR, ratePerHour: 10)?.fullAt == NOW + 2 * HOUR)
        #expect(projection(kind: "seven_day", percent: 80, at: NOW, resetsAt: NOW + 72 * HOUR, ratePerHour: nil)?.fullAt == NOW + 24 * HOUR)
    }

    @Test func noPaceNoLanding() {
        let v = read([five(["ratePerHour": NSNull()]), week(["resetsAt": NOW + 7 * DAY - 30 * MINUTE])])
        #expect(v?.five?.percent == 48 && v?.five?.landing == nil && v?.five?.fullEarlyMs == nil)
        #expect(v?.week?.percent == 50 && v?.week?.landing == nil)
    }

    @Test func fillingBeforeTheResetSaysHowEarly() {
        let v = read([five(["percent": 80, "ratePerHour": 10, "resetsAt": NOW + 4 * HOUR])])
        #expect(v?.five?.landing == 100 && v?.five?.fullEarlyMs == 2 * HOUR)
        #expect(read([five()])?.five?.fullEarlyMs == nil)
        #expect(read([five(["percent": 100, "ratePerHour": 0])])?.five?.landing == 100)
    }

    @Test func theLandingIsProjectedFromTheReadingNotFromNow() {
        // One hour later, nothing new was read: the same landing, not a lower one.
        let fresh = read([five(), week()]), later = read([five(), week()], now: NOW + HOUR)
        #expect(later?.five?.landing == fresh?.five?.landing && later?.week?.landing == fresh?.week?.landing)
        #expect(later?.five?.resetsInMs == 0.7 * HOUR)
    }

    @Test func aWindowPastItsResetIsUnknownAlone() {
        let v = read([five(), week()], now: NOW + 2 * HOUR)
        #expect(v != nil && v?.five == nil && v?.week?.percent == 50)
        #expect(read([five(["resetsAt": NSNull()])], now: NOW + 6 * HOUR)?.five == nil)
    }

    @Test func aMissingOrMalformedWindowIsUnknownAlone() {
        let v = read([["kind": "five_hour"], week()])
        #expect(v != nil && v?.five == nil && v?.week != nil)
        #expect(read([five()])?.week == nil)
        #expect(read([five(["percent": true])])?.five == nil)
    }

    @Test func pastThirtyMinutesTheFiguresStayAndAreOld() {
        #expect(read([five()], now: NOW + 30 * MINUTE)?.isOld == false)
        let v = read([five()], now: NOW + 31 * MINUTE)
        #expect(v?.isOld == true && v?.readMsAgo == 31 * MINUTE && v?.five?.percent == 48)
    }

    @Test func aFileThatIsNotTheOneExpectedIsUnknown() {
        for bad in ["", "[]", #"{"at":1}"#, #"{"windows":[]}"#, #"{"at":"x","windows":[]}"#] { #expect(limitsOf(Data(bad.utf8), now: NOW) == nil) }
        // Dated from tomorrow: its age means nothing.
        #expect(read([five()], at: NOW + DAY) == nil)
    }
}
