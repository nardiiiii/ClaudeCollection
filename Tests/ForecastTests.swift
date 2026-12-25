import Foundation
import Testing
@testable import ClaudeCollection

@Suite struct ForecastTests {
    private let calendar: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "Europe/Rome")!
        return c
    }()

    private func at(_ y: Int, _ m: Int, _ d: Int, _ h: Int, _ min: Int = 0) -> Date {
        calendar.date(from: DateComponents(year: y, month: m, day: d, hour: h, minute: min))!
    }

    private func reading(_ window: LimitWindow, _ used: Double, resets: Date, at readAt: Date) -> LimitReading {
        LimitReading(account: "A", window: window, used: used, resetsAt: resets, readAt: readAt)
    }

    @Test func constantWeeklyUseRunsOutWithinFourHoursOfTheExactTime() throws {
        let hours = ActiveHours.standard
        let reset = at(2027, 1, 7, 10)
        let start = reset.addingTimeInterval(-7 * 86400)
        let now = at(2027, 1, 2, 12)
        let elapsed = hours.activeTime(from: start, to: now, calendar: calendar)
        let used = 100 * elapsed / (60 * 3600) // 100 % after 60 active hours
        let r = reading(.week, used, resets: reset, at: now)
        let forecast = Forecast.make(current: r, readings: [r], hours: hours, now: now, calendar: calendar)
        let exact = hours.date(after: 60 * 3600 - elapsed, from: now, calendar: calendar)
        let runsOut = try #require(forecast.runsOutAt)
        #expect(abs(runsOut.timeIntervalSince(exact)) < 4 * 3600)
        #expect(forecast.state == .over)
    }

    @Test func firstHoursOfTheWeekRaiseNoAlarm() {
        let reset = at(2027, 1, 7, 10)
        let now = at(2026, 12, 31, 11)
        for used in [1.0, 2.0] {
            let r = reading(.week, used, resets: reset, at: now)
            let f = Forecast.make(current: r, readings: [r], hours: .standard, now: now, calendar: calendar)
            #expect(f.state == .ok && f.runsOutAt == nil && f.burst == nil)
        }
    }

    @Test func inactiveDaysDoNotCountAsActiveTime() {
        let workdays = ActiveHours(days: [2, 3, 4, 5, 6], start: 480, end: 1440)
        #expect(workdays.activeTime(from: at(2027, 1, 2, 0), to: at(2027, 1, 4, 0), calendar: calendar) == 0)
    }

    @Test func dayWithAClockChangeCountsItsRealHours() {
        let all = ActiveHours(days: Set(1...7), start: 0, end: 1440)
        #expect(all.activeTime(from: at(2026, 3, 29, 0), to: at(2026, 3, 30, 0), calendar: calendar) == 23 * 3600)
        #expect(all.activeTime(from: at(2026, 10, 25, 0), to: at(2026, 10, 26, 0), calendar: calendar) == 25 * 3600)
    }

    @Test func burstIsReportedOnlyWhenTheRiseIsTwoPointsOrMore() throws {
        let reset = at(2027, 1, 7, 10)
        let now = at(2027, 1, 2, 12)
        let early = reading(.week, 10, resets: reset, at: now.addingTimeInterval(-25 * 60))
        let late = reading(.week, 15, resets: reset, at: now)
        let burst = try #require(Forecast.make(current: late, readings: [early, late], hours: .standard, now: now, calendar: calendar).burst)
        // 5 points in 25 minutes: the remaining 85 points take 85 / (5 / 1500) seconds.
        #expect(abs(burst.timeIntervalSince(now.addingTimeInterval(85 * 300))) <= 1800)
        let flat = reading(.week, 11, resets: reset, at: now)
        #expect(Forecast.make(current: flat, readings: [early, flat], hours: .standard, now: now, calendar: calendar).burst == nil)
    }

    @Test func runOutIsNeverRoundedPastTheReset() throws {
        let now = at(2027, 1, 2, 12)
        let reset = at(2027, 1, 2, 13, 53)
        let r = reading(.fiveHour, 63, resets: reset, at: now)
        let runsOut = try #require(Forecast.make(current: r, readings: [r], hours: .standard, now: now, calendar: calendar).runsOutAt)
        #expect(runsOut < reset)
    }

    @Test func dailyBudgetLastsExactlyUntilTheReset() throws {
        let reset = at(2027, 1, 7, 0)
        let r = reading(.week, 40, resets: reset, at: at(2027, 1, 3, 0))
        let f = Forecast.make(current: r, readings: [r], hours: .standard, now: r.readAt, calendar: calendar)
        // 60 points left for four whole days.
        #expect(abs(try #require(f.budgetPerDay) - 15) < 0.01)
    }

    @Test func oldReadingIsNotDilutedByTimePassedSinceIt() {
        let readAt = at(2027, 1, 2, 12)
        let reset = readAt.addingTimeInterval(3 * 3600)
        let r = reading(.fiveHour, 20, resets: reset, at: readAt)
        let whenRead = Forecast.make(current: r, readings: [r], hours: .standard, now: readAt, calendar: calendar)
        let later = Forecast.make(current: r, readings: [r], hours: .standard, now: readAt.addingTimeInterval(2 * 3600), calendar: calendar)
        #expect(later.projected == whenRead.projected)
    }
}
