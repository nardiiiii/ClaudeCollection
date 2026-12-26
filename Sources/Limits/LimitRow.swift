import Foundation

/// What the views and the engine show about one window.
struct LimitRow: Identifiable {
    let window: LimitWindow
    var id: LimitWindow { window }
    /// Nil until the first reading, or after the window has reset.
    var reading: LimitReading?
    var forecast: Forecast?
    var isOld = false

    /// The week first, then the five hours.
    @MainActor static func all(_ limits: LimitStore, now: Date) -> [LimitRow] {
        [LimitWindow.week, .fiveHour].map { w in
            let status = limits.status(of: w, now: now)
            guard status == .fresh || status == .stale, let r = limits.current(w), let f = limits.forecast(w, now: now) else { return LimitRow(window: w) }
            return LimitRow(window: w, reading: r, forecast: f, isOld: status == .stale)
        }
    }

    @MainActor static func isUnavailable(_ limits: LimitStore, now: Date) -> Bool {
        LimitWindow.allCases.allSatisfy { limits.status(of: $0, now: now) == .unavailable }
    }

    /// The limit that matters most: an exhausted one stops every chat, then comes the one that runs out first or gets closest to the end.
    static func critical(_ rows: [LimitRow]) -> LimitRow? {
        func rank(_ r: LimitRow) -> (Int, Double) {
            guard let f = r.forecast else { return (4, 0) }
            if f.state == .out { return (0, -(r.reading?.resetsAt.timeIntervalSinceReferenceDate ?? 0)) }
            if let date = f.runsOutAt { return (r.isOld ? 3 : 1, date.timeIntervalSinceReferenceDate) }
            return (r.isOld ? 3 : 2, -f.projected)
        }
        return rows.filter { $0.reading != nil }.min { rank($0) < rank($1) }
    }

    @MainActor func words(now: Date) -> String {
        guard let reading, let forecast else { return "in attesa di una lettura" }
        return isOld ? "\(LimitsText.percent(reading.used)) letto \(LimitsText.age(reading.readAt, now: now))"
            : LimitsText.short(forecast, reading, now: now)
    }

    @MainActor func spoken(now: Date) -> String {
        "\(window.label): \(reading.map { "\(Int($0.used.rounded())) per cento, " } ?? "")\(words(now: now))"
    }

    /// The text inside the bar: when the limit runs out, or where this pace leads. Empty once it is out.
    @MainActor func bar(now: Date) -> String {
        guard let forecast, forecast.state != .out else { return "" }
        return forecast.runsOutAt.map { "finisce \(LimitsText.day($0, now: now)) ~\(LimitsText.time($0))" } ?? "arriverà \(LimitsText.to(forecast.projected))"
    }
}
