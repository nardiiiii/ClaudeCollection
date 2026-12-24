import Foundation

/// One accepted reading of an account's limit for one window.
struct LimitReading: Codable, Equatable, Sendable {
    var account: String
    var window: LimitWindow
    var used: Double
    var resetsAt: Date
    var readAt: Date
}

extension LimitWindow {
    var length: TimeInterval {
        switch self {
        case .fiveHour: return 5 * 3600
        case .week: return 7 * 86400
        }
    }
}

/// The hours the user works: weekdays (Calendar numbering, 1 = Sunday) and minutes from local midnight.
struct ActiveHours: Codable, Equatable, Sendable {
    var days: Set<Int>
    var start: Int
    var end: Int

    static let standard = ActiveHours(days: Set(1...7), start: 480, end: 1440)

    func activeTime(from: Date, to: Date, calendar: Calendar) -> TimeInterval {
        return spans(from: from, to: to, calendar: calendar).reduce(0) { $0 + $1.end.timeIntervalSince($1.start) }
    }

    /// The active stretches between two moments, in order.
    func spans(from: Date, to: Date, calendar: Calendar = .current) -> [(start: Date, end: Date)] {
        guard to > from else { return [] }
        var out: [(start: Date, end: Date)] = []
        var day = calendar.startOfDay(for: from)
        while day < to {
            if let span = span(on: day, calendar), min(span.end, to) > max(span.start, from) {
                out.append((max(span.start, from), min(span.end, to)))
            }
            day = nextDay(after: day, calendar)
        }
        return out
    }

    /// The moment when `seconds` more active time have passed after `from`.
    func date(after seconds: TimeInterval, from: Date, calendar: Calendar) -> Date {
        guard seconds > 0 else { return from }
        var left = seconds
        var cursor = from
        var day = calendar.startOfDay(for: from)
        for _ in 0..<4000 {
            if let span = span(on: day, calendar), span.end > cursor {
                let begin = max(span.start, cursor)
                let available = span.end.timeIntervalSince(begin)
                if left <= available { return begin.addingTimeInterval(left) }
                left -= available
                cursor = span.end
            }
            day = nextDay(after: day, calendar)
        }
        return .distantFuture
    }

    private func span(on day: Date, _ calendar: Calendar) -> (start: Date, end: Date)? {
        guard days.contains(calendar.component(.weekday, from: day)) else { return nil }
        return (clock(start, on: day, calendar), clock(end, on: day, calendar))
    }

    /// Wall-clock time on a day, so that 23- and 25-hour days keep their hours.
    private func clock(_ minutes: Int, on day: Date, _ calendar: Calendar) -> Date {
        if minutes >= 1440 { return nextDay(after: day, calendar) }
        return calendar.date(bySettingHour: minutes / 60, minute: minutes % 60, second: 0, of: day, matchingPolicy: .nextTime) ?? day
    }

    private func nextDay(after day: Date, _ calendar: Calendar) -> Date {
        let next = calendar.date(byAdding: .day, value: 1, to: day) ?? day.addingTimeInterval(86400)
        return calendar.startOfDay(for: next)
    }
}

/// Where the limit is heading, computed from one reading and the readings before it in the same window.
struct Forecast: Equatable, Sendable {
    enum State: Sendable { case ok, tight, over, out }

    var evenPace: Double
    var projected: Double
    var runsOutAt: Date?
    var burst: Date?
    var state: State
    /// Points per hour of the recent surge behind `burst`.
    var burstPerHour: Double?
    /// Week only: points used per average active day, and how many a day would last until the reset.
    var perDay: Double?
    var budgetPerDay: Double?
    /// Less than one average active day has passed, so the use so far counts as a whole day's.
    var isFirstDay = false

    static func make(current: LimitReading, readings: [LimitReading], hours: ActiveHours, now: Date, calendar: Calendar = .current) -> Forecast {
        let window = current.window
        let used = current.used
        let start = current.resetsAt.addingTimeInterval(-window.length)
        // Five hours count real time; the week counts active time, at least one average active day.
        // The pace is measured when the use was read: later nobody knows how much more was used.
        let read = min(current.readAt, now)
        let total: TimeInterval
        let elapsed: TimeInterval
        let evenPace: Double
        var perDay: Double?, budgetPerDay: Double?, isFirstDay = false
        switch window {
        case .fiveHour:
            total = window.length
            elapsed = max(read.timeIntervalSince(start), 1800)
            evenPace = 100 * now.timeIntervalSince(start) / total
        case .week:
            total = hours.activeTime(from: start, to: current.resetsAt, calendar: calendar)
            guard total > 0 else {
                return Forecast(evenPace: 0, projected: used, runsOutAt: nil, burst: nil, state: state(used: used, projected: used))
            }
            let averageDay = total / Double(hours.days.count)
            let active = hours.activeTime(from: start, to: read, calendar: calendar)
            elapsed = max(active, averageDay)
            isFirstDay = active < averageDay
            perDay = used / elapsed * averageDay
            let left = hours.activeTime(from: read, to: current.resetsAt, calendar: calendar)
            if left > 0, used < 100 { budgetPerDay = min(100 - used, (100 - used) / left * averageDay) }
            evenPace = 100 * hours.activeTime(from: start, to: now, calendar: calendar) / total
        }

        let projected = used * total / elapsed
        var runsOutAt: Date?
        if projected > 100, used > 0, used < 100 {
            // Time left at the same pace, in the window's own units.
            let left = (100 - used) * elapsed / used
            let at = window == .fiveHour ? read.addingTimeInterval(left) : hours.date(after: left, from: read, calendar: calendar)
            if at < current.resetsAt { runsOutAt = roundedRunOut(at, now: now, reset: current.resetsAt, calendar: calendar) }
        }

        var burst: Date?, burstPerHour: Double?
        if window == .week, used < 100 {
            let recent = readings
                .filter { $0.readAt <= now && now.timeIntervalSince($0.readAt) <= 90 * 60 }
                .sorted { $0.readAt < $1.readAt }
            if let first = recent.first, let last = recent.last,
               last.readAt.timeIntervalSince(first.readAt) >= 20 * 60, last.used - first.used >= 2 {
                let perSecond = (last.used - first.used) / last.readAt.timeIntervalSince(first.readAt)
                let left = (100 - used) / perSecond
                let at = last.readAt.addingTimeInterval(left)
                if left <= 8 * 3600, at < current.resetsAt {
                    burst = roundedRunOut(at, now: now, reset: current.resetsAt, calendar: calendar)
                    burstPerHour = perSecond * 3600
                }
            }
        }

        return Forecast(evenPace: min(100, max(0, evenPace)), projected: projected, runsOutAt: runsOutAt, burst: burst, state: state(used: used, projected: projected),
                        burstPerHour: burstPerHour, perDay: perDay, budgetPerDay: budgetPerDay, isFirstDay: isFirstDay)
    }

    private static func state(used: Double, projected: Double) -> State {
        if used >= 100 { return .out }
        if projected > 100 { return .over }
        return projected >= 85 ? .tight : .ok
    }

    /// To the half hour, but never in the past (an old reading may have run out by now) nor after the reset.
    private static func roundedRunOut(_ date: Date, now: Date, reset: Date, calendar: Calendar) -> Date {
        let nearest = halfHour(date, calendar)
        let rounded = nearest >= now ? nearest : halfHour(now.addingTimeInterval(899), calendar)
        return rounded < reset ? rounded : max(date, now)
    }

    /// Nearest half hour, in local time.
    private static func halfHour(_ date: Date, _ calendar: Calendar) -> Date {
        guard let hour = calendar.dateInterval(of: .hour, for: date)?.start else { return date }
        let offset = date.timeIntervalSince(hour)
        if offset < 900 { return hour }
        return offset < 2700 ? hour.addingTimeInterval(1800) : hour.addingTimeInterval(3600)
    }
}
