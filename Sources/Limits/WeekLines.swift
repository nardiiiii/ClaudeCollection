import Foundation

/// The lines and ticks of the limits' charts, as dates and fractions of the window: the views turn them into pixels, the engine sends them.
@MainActor
struct WeekLines {
    typealias Point = (date: Date, value: Double)
    struct Tick {
        /// Fractions of the bar, from 0 to 1.
        let from: Double
        let to: Double
        let label: String
        let isNow: Bool
    }
    struct Day {
        let from: Date
        let to: Date
        let label: String
    }

    let start: Date
    let end: Date
    /// The active hours of the week.
    let spans: [(start: Date, end: Date)]
    /// Some hours of the week are not active, so the chart shows them as breaks.
    let hasBreaks: Bool
    /// The use an even pace would have, from 0 to 100.
    let even: [Point]
    /// Where the current pace leads; empty when the limit is out or the week has no active hours.
    let projection: [Point]
    /// The recorded use, from 0 at the start of the week to the last reading.
    let used: [Point]
    let days: [Day]

    init(reading: LimitReading, forecast: Forecast, history: [LimitReading], hours: ActiveHours, now: Date) {
        let end = reading.resetsAt, start = end.addingTimeInterval(-LimitWindow.week.length)
        let spans = hours.spans(from: start, to: end)
        let total = spans.reduce(0) { $0 + $1.end.timeIntervalSince($1.start) }
        self.start = start
        self.end = end
        self.spans = spans
        hasBreaks = total < LimitWindow.week.length - 3700
        even = Self.line(from: start, value: 0, to: end, rate: total > 0 ? 100 / total : 0, hours: hours)
        projection = forecast.state == .out || total == 0 ? [] : Self.line(from: now, value: reading.used, to: forecast.runsOutAt ?? end, rate: forecast.projected / total, hours: hours)
        used = Self.usedPoints(reading: reading, history: history, start: start, end: end, now: now)
        days = Self.days(from: start, to: end)
    }

    /// The value of a line at a moment, nil outside it.
    static func value(_ points: [Point], at date: Date) -> Double? {
        guard let first = points.first, let last = points.last, date >= first.date, date <= last.date else { return nil }
        for (a, b) in zip(points, points.dropFirst()) where date <= b.date {
            let length = b.date.timeIntervalSince(a.date)
            return length <= 0 ? b.value : a.value + (b.value - a.value) * date.timeIntervalSince(a.date) / length
        }
        return last.value
    }

    /// The ticks of the ruler: days for the week, hours for the five hours. The days are as wide as their active hours, so that they match the tick of the even pace.
    static func ticks(window: LimitWindow, resetsAt: Date, hours: ActiveHours, now: Date, calendar: Calendar = .local) -> [Tick] {
        let end = resetsAt, start = end.addingTimeInterval(-window.length)
        let isWeek = window == .week
        let total = isWeek ? hours.activeTime(from: start, to: end, calendar: calendar) : window.length
        guard total > 0 else { return [] }
        func fraction(_ date: Date) -> Double {
            (isWeek ? hours.activeTime(from: start, to: date, calendar: calendar) : date.timeIntervalSince(start)) / total
        }
        var out: [Tick] = []
        var from = calendar.dateInterval(of: isWeek ? .day : .hour, for: start)?.start ?? start
        while from < end {
            guard let next = calendar.date(byAdding: isWeek ? .day : .hour, value: 1, to: from) else { break }
            out.append(Tick(from: fraction(max(from, start)), to: fraction(min(next, end)), label: isWeek ? LimitsText.dayName(from, calendar: calendar) : LimitsText.time(from, calendar: calendar), isNow: from <= now && now < next))
            from = next
        }
        return out
    }

    /// Points where the slope changes, from `from` to `to`, at `rate` points per active second.
    private static func line(from: Date, value: Double, to: Date, rate: Double, hours: ActiveHours) -> [Point] {
        var points: [Point] = [(from, value)], v = value
        for span in hours.spans(from: from, to: to) {
            points.append((span.start, v))
            v = min(100, v + rate * span.end.timeIntervalSince(span.start))
            points.append((span.end, v))
        }
        points.append((to, v))
        return points
    }

    private static func usedPoints(reading: LimitReading, history: [LimitReading], start: Date, end: Date, now: Date) -> [Point] {
        var points = history.filter { abs($0.resetsAt.timeIntervalSince(end)) < 300 && $0.readAt <= reading.readAt }
            .sorted { $0.readAt < $1.readAt }.map { Point($0.readAt, $0.used) }
        if points.last?.date != reading.readAt { points.append((reading.readAt, reading.used)) }
        return [(start, 0)] + points + [(now, reading.used)]
    }

    /// Each day of the week, cut at its ends.
    private static func days(from start: Date, to end: Date) -> [Day] {
        var out: [Day] = [], day = Calendar.local.startOfDay(for: start)
        while day < end, let next = Calendar.local.date(byAdding: .day, value: 1, to: day) {
            out.append(Day(from: max(day, start), to: min(next, end), label: LimitsText.dayName(day)))
            day = next
        }
        return out
    }
}
