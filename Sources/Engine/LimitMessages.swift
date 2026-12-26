import Foundation

// The limits for the Windows interface: the calculations and the wording are the Mac's, the interface only draws them.
@MainActor
extension EngineMessages {
    static func limits(_ store: LimitStore, now: Date) -> JSONObject {
        let rows = LimitRow.all(store, now: now)
        let critical = LimitRow.critical(rows).flatMap { row in rows.firstIndex { $0.window == row.window } }
        let latest = rows.compactMap { $0.reading?.readAt }.max()
        var chart: Any = NSNull()
        if let week = rows.first(where: { $0.window == .week }), let reading = week.reading, let forecast = week.forecast {
            chart = chartMessage(reading, forecast, isOld: week.isOld, store: store, now: now)
        }
        return [
            "isUpdating": store.isUpdating,
            "isAvailable": !LimitRow.isUnavailable(store, now: now),
            "critical": critical.map { $0 as Any } ?? NSNull(),
            "age": latest.map { LimitsText.age($0, now: now) } ?? "",
            "hours": ["days": store.hours.days.sorted(), "start": store.hours.start, "end": store.hours.end] as JSONObject,
            "windows": rows.map { windowMessage($0, status: store.status(of: $0.window, now: now), store: store, now: now) },
            "chart": chart,
        ]
    }

    private static func windowMessage(_ row: LimitRow, status: LimitStore.Status, store: LimitStore, now: Date) -> JSONObject {
        var o: JSONObject = ["name": row.window.label, "status": statusName(status), "words": row.words(now: now), "spoken": row.spoken(now: now)]
        guard let reading = row.reading, let f = row.forecast else { return o }
        let verdict = LimitsText.verdict(row.window, f, reading, now: now)
        o["used"] = number(reading.used)
        o["even"] = number(f.evenPace)
        o["projected"] = number(f.projected)
        o["percent"] = LimitsText.percent(reading.used)
        o["state"] = riskName(f.state)
        o["isOld"] = row.isOld
        o["burst"] = f.burstPerHour.map { "\(Int($0.rounded()))%/h" } ?? NSNull()
        o["one"] = verdict.one
        o["two"] = verdict.two
        o["pace"] = LimitsText.pace(f, reading)
        o["reset"] = "\(f.state == .out ? "fino a" : "si azzera") \(LimitsText.moment(reading.resetsAt, now: now))"
        o["age"] = LimitsText.age(reading.readAt, now: now)
        o["bar"] = row.bar(now: now)
        o["isDry"] = f.runsOutAt != nil
        o["ticks"] = WeekLines.ticks(window: row.window, resetsAt: reading.resetsAt, hours: store.hours, now: now).map {
            ["from": $0.from, "to": $0.to, "label": $0.label, "isNow": $0.isNow] as JSONObject
        }
        return o
    }

    private static func chartMessage(_ reading: LimitReading, _ f: Forecast, isOld: Bool, store: LimitStore, now: Date) -> JSONObject {
        let lines = WeekLines(reading: reading, forecast: f, history: store.history(.week), hours: store.hours, now: now)
        return [
            "start": date(lines.start), "end": date(lines.end), "now": date(now),
            "runsOut": f.runsOutAt.map { date($0) as Any } ?? NSNull(),
            "used": number(reading.used), "state": riskName(f.state), "isOld": isOld,
            "hasBreaks": lines.hasBreaks, "isAhead": f.projected > 100,
            "spans": lines.spans.map { [date($0.start), date($0.end)] as [Any] },
            "even": points(lines.even), "usedLine": points(lines.used), "projection": points(lines.projection),
            "burst": f.burst.map { points([(now, reading.used), ($0, 100)]) } ?? NSNull(),
            "days": lines.days.map { ["from": date($0.from), "to": date($0.to), "label": $0.label] as JSONObject },
            "names": [
                "even": "ritmo uniforme",
                "projection": f.runsOutAt == nil && !lines.projection.isEmpty ? "arriverà \(LimitsText.to(f.projected))" as Any : NSNull(),
                "without": f.runsOutAt.map { "senza per \(LimitsText.span(lines.end.timeIntervalSince($0)))" } ?? NSNull(),
            ] as JSONObject,
        ]
    }

    /// JSON has no NaN or infinity: one such number would lose the whole message.
    private static func number(_ value: Double) -> Any { value.isFinite ? value : NSNull() }

    private static func points(_ points: [WeekLines.Point]) -> [[Any]] {
        points.map { [date($0.date), number($0.value)] }
    }

    private static func statusName(_ status: LimitStore.Status) -> String {
        switch status {
        case .waiting: "waiting"
        case .fresh: "fresh"
        case .stale: "stale"
        case .unavailable: "unavailable"
        }
    }

    private static func riskName(_ state: Forecast.State) -> String {
        switch state {
        case .ok: "ok"
        case .tight: "tight"
        case .over: "over"
        case .out: "out"
        }
    }
}
