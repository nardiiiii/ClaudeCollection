import Foundation

extension LimitWindow {
    var label: String { self == .fiveHour ? "5 ore" : "Settimana" }
}

/// Every sentence the limits show.
@MainActor
enum LimitsText {
    private static let italian = Locale(identifier: "it_IT")
    /// In the order of `Calendar`, which starts from Sunday.
    private static let weekdays = ["dom", "lun", "mar", "mer", "gio", "ven", "sab"]

    // Not with `DateFormatter`: on Windows it has a time zone of its own, see `LocalTime`.
    static func time(_ date: Date, calendar: Calendar = .local) -> String {
        let parts = calendar.dateComponents([.hour, .minute], from: date)
        return clockText((parts.hour ?? 0) * 60 + (parts.minute ?? 0))
    }
    static func clockText(_ minutes: Int) -> String { String(format: "%02d:%02d", minutes / 60, minutes % 60) }
    static func dayName(_ date: Date, calendar: Calendar = .local) -> String { weekdays[calendar.component(.weekday, from: date) - 1] }

    /// "oggi", "domani" or "ven".
    static func day(_ date: Date, now: Date, calendar: Calendar = .local) -> String {
        if calendar.isDate(date, inSameDayAs: now) { return "oggi" }
        if let next = calendar.date(byAdding: .day, value: 1, to: now), calendar.isDate(date, inSameDayAs: next) { return "domani" }
        return dayName(date, calendar: calendar)
    }

    static func moment(_ date: Date, now: Date) -> String { "\(day(date, now: now)) \(time(date))" }

    /// "3 g 19 h", "5 h", "2 h 20 min".
    static func span(_ seconds: TimeInterval) -> String {
        if seconds < 3 * 3600 {
            let minutes = max(0, Int((seconds / 60).rounded())), h = minutes / 60, m = minutes % 60
            return h == 0 ? "\(m) min" : m == 0 ? "\(h) h" : "\(h) h \(m) min"
        }
        let hours = Int((seconds / 3600).rounded()), d = hours / 24, h = hours % 24
        return d == 0 ? "\(h) h" : h == 0 ? "\(d) g" : "\(d) g \(h) h"
    }

    static func age(_ date: Date, now: Date) -> String {
        // The clock of the views ticks once a minute, so a new reading may look like it is in the future.
        now.timeIntervalSince(date) < 60 ? "adesso" : "\(span(now.timeIntervalSince(date))) fa"
    }

    static func percent(_ value: Double) -> String { "\(Int(value.rounded()))%" }

    /// One decimal under 10, none above.
    private static func rate(_ value: Double) -> String {
        value >= 9.95 ? "\(Int(value.rounded()))" : value.formatted(.number.precision(.fractionLength(0...1)).locale(italian))
    }

    /// Italian articles depend on how the number is read: "al 94%", "all'86%", "allo 0%".
    private static func article(_ number: String, _ plain: String, _ elided: String, _ zero: String) -> String {
        let whole = number.prefix { $0.isNumber }
        if whole == "0" { return "\(zero) \(number)%" }
        return whole == "1" || whole == "11" || whole.hasPrefix("8") ? "\(elided)\(number)%" : "\(plain) \(number)%"
    }
    static func to(_ value: Double) -> String { article("\(Int(value.rounded()))", "al", "all'", "allo") }
    private static func the(_ value: Double) -> String { article(rate(value), "il", "l'", "lo") }
    private static func with(_ value: Double) -> String { "con \(the(value))" }

    /// The few words of the widget.
    static func short(_ f: Forecast, _ r: LimitReading, now: Date) -> String {
        if f.state == .out { return "finito fino a \(moment(r.resetsAt, now: now))" }
        if let runsOut = f.runsOutAt { return "finisce \(day(runsOut, now: now)) ~\(time(runsOut))" }
        return f.state == .ok ? "arriverà \(to(f.projected))" : "di misura: arriverà \(to(f.projected))"
    }

    static func pace(_ f: Forecast, _ r: LimitReading) -> String {
        if f.state == .out { return "esaurito" }
        let d = Int((r.used - f.evenPace).rounded())
        if abs(d) <= 1 { return "in linea col ritmo" }
        return "\(abs(d)) \(d > 0 ? "sopra" : "sotto") il ritmo"
    }

    /// The two lines at the top of the detail.
    static func verdict(_ window: LimitWindow, _ f: Forecast, _ r: LimitReading, now: Date) -> (one: String, two: String) {
        let week = window == .week
        let name = week ? "La settimana" : "Le 5 ore"
        let resets = "Si azzera \(moment(r.resetsAt, now: now)), tra \(span(r.resetsAt.timeIntervalSince(now)))."
        if f.state == .out { return ("\(name) \(week ? "è esaurita" : "sono esaurite").", resets) }
        var detail: String
        if let burst = f.burst, let perHour = f.burstPerHour {
            detail = "Di recente \(rate(perHour))%/h: così finisce \(day(burst, now: now)) ~\(time(burst))."
        } else if let perDay = f.perDay {
            detail = f.isFirstDay ? "\(rate(r.used))% finora, contato come un giorno intero." : "Usi \(the(perDay)) al giorno."
            if let budget = f.budgetPerDay {
                detail += f.state == .ok ? " Puoi arrivare \(article(rate(budget), "al", "all'", "allo"))." : " Basterebbe \(with(budget))."
            }
        } else {
            detail = resets
        }
        if let runsOut = f.runsOutAt {
            return ("\(name) \(week ? "finisce" : "finiscono") \(day(runsOut, now: now)) ~\(time(runsOut)).",
                    "\(span(r.resetsAt.timeIntervalSince(runsOut))) prima dell'azzeramento. \(week ? detail : "")".trimmingCharacters(in: .whitespaces))
        }
        return ("\(name) \(week ? "arriverà" : "arriveranno") \(to(f.projected)).", detail)
    }
}
