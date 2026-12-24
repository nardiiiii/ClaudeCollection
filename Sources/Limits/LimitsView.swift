import SwiftUI

// The layout, the wording and the risk colours follow the Agent Usage widget of herdr power tools.

fileprivate extension LimitWindow {
    var label: String { self == .fiveHour ? "5 ore" : "Settimana" }
}

/// Every sentence the limits show.
@MainActor
enum LimitsText {
    private static let italian = Locale(identifier: "it_IT")
    private static func format(_ pattern: String) -> DateFormatter {
        let f = DateFormatter()
        f.locale = italian
        f.dateFormat = pattern
        return f
    }
    private static let clock = format("HH:mm")
    private static let weekday = format("EEE")

    static func time(_ date: Date) -> String { clock.string(from: date) }
    static func clockText(_ minutes: Int) -> String { String(format: "%02d:%02d", minutes / 60, minutes % 60) }
    static func dayName(_ date: Date) -> String { weekday.string(from: date) }

    /// "oggi", "domani" or "ven".
    static func day(_ date: Date, now: Date, calendar: Calendar = .current) -> String {
        if calendar.isDate(date, inSameDayAs: now) { return "oggi" }
        if let next = calendar.date(byAdding: .day, value: 1, to: now), calendar.isDate(date, inSameDayAs: next) { return "domani" }
        return dayName(date)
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

// MARK: - Rows

/// What the views show about one window.
private struct LimitRow: Identifiable {
    let window: LimitWindow
    var id: LimitWindow { window }
    /// Nil until the first reading, or after the window has reset.
    var reading: LimitReading?
    var forecast: Forecast?
    var isOld = false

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

    var tint: Color {
        guard let forecast, !isOld else { return .secondary }
        return .risk(forecast.state)
    }

    @MainActor func words(now: Date) -> String {
        guard let reading, let forecast else { return "in attesa di una lettura" }
        return isOld ? "\(LimitsText.percent(reading.used)) letto \(LimitsText.age(reading.readAt, now: now))"
            : LimitsText.short(forecast, reading, now: now)
    }

    @MainActor func spoken(now: Date) -> String {
        "\(window.label): \(reading.map { "\(Int($0.used.rounded())) per cento, " } ?? "")\(words(now: now))"
    }
}

private extension Color {
    static func risk(_ state: Forecast.State) -> Color {
        switch state {
        case .ok: riskOK
        case .tight: riskTight
        case .over, .out: riskOver
        }
    }
    static let riskOK = dynamic(light: 0x5F8F3E, dark: 0xA8C08F)
    static let riskTight = dynamic(light: 0xA9780F, dark: 0xE0C07D)
    static let riskOver = dynamic(light: 0xC23B45, dark: 0xE5808A)

    static func dynamic(light: Int, dark: Int) -> Color {
        Color(nsColor: NSColor(name: nil) { appearance in
            let hex = appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? dark : light
            return NSColor(srgbRed: CGFloat(hex >> 16) / 255, green: CGFloat(hex >> 8 & 255) / 255, blue: CGFloat(hex & 255) / 255, alpha: 1)
        })
    }
}

private struct ClaudeIcon: View {
    let size: CGFloat
    var body: some View {
        Image(nsImage: .claudeLogo).resizable().scaledToFit().frame(width: size, height: size)
            .foregroundStyle(Color.dynamic(light: 0xC8613F, dark: 0xDE7A57))
            .accessibilityHidden(true)
    }
}

/// The use so far, with a tick where an even pace would be.
private struct LimitTrack: View {
    let row: LimitRow
    var height: CGFloat = 4
    var tick: CGFloat = 9

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Capsule().fill(.quaternary).frame(height: height)
                Capsule().fill(row.tint).frame(width: geo.size.width * min(100, max(0, row.reading?.used ?? 0)) / 100, height: height)
                if tick > 0, let even = row.forecast?.evenPace {
                    Rectangle().fill(row.isOld ? .secondary : .primary).frame(width: 2, height: tick)
                        .offset(x: geo.size.width * even / 100 - 1)
                }
            }
            .frame(height: geo.size.height)
        }
        .frame(height: max(height, tick))
        .accessibilityHidden(true)
    }
}

private struct WorkingCount: View {
    let count: Int
    let words: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        if count > 0 {
            HStack(spacing: 5) {
                Circle().fill(Color.riskTight).frame(width: 6, height: 6)
                    .phaseAnimator(reduceMotion ? [1.0] : [1.0, 0.25]) { $0.opacity($1) } animation: { _ in .easeInOut(duration: 0.8) }
                Text(words ? (count == 1 ? "1 chat al lavoro" : "\(count) chat al lavoro") : "\(count)").foregroundStyle(.secondary)
            }
            .help(count == 1 ? "Una chat al lavoro" : "\(count) chat al lavoro")
        }
    }
}

private struct RefreshButton: View {
    @ObservedObject var limits: LimitStore
    /// When the button was pressed too early: from when it works again.
    @State private var tooSoon: Date?

    var body: some View {
        Button {
            tooSoon = limits.updateNow()
        } label: {
            if limits.isUpdating {
                ProgressView().controlSize(.mini).frame(width: 18, height: 18)
            } else {
                Image(systemName: "arrow.clockwise").font(.system(size: 11, weight: .medium))
                    .frame(width: 18, height: 18).contentShape(Rectangle())
            }
        }
        .buttonStyle(.plain)
        .foregroundStyle(.secondary)
        .disabled(limits.isUpdating)
        .help("Aggiorna i limiti")
        .accessibilityLabel("Aggiorna i limiti")
        .popover(isPresented: Binding { tooSoon != nil } set: { if !$0 { tooSoon = nil } }) {
            if let tooSoon { Text("Potrai aggiornare di nuovo alle \(LimitsText.time(tooSoon)).").font(.callout).padding(10) }
        }
    }
}

// MARK: - Widget

/// The widget at the top of the sidebar: the week or the five hours, whichever matters most now. A click opens the detail.
@MainActor
struct LimitsPanel: View {
    @ObservedObject var limits: LimitStore
    @EnvironmentObject private var chats: ChatManager
    @State private var showsDetail = false
    @State private var isHovered = false

    var body: some View {
        TimelineView(.everyMinute) { context in
            let now = context.date
            let rows = LimitRow.all(limits, now: now)
            VStack(alignment: .leading, spacing: 5) {
                if LimitRow.isUnavailable(limits, now: now) {
                    Text("Nessun limite di abbonamento").foregroundStyle(.secondary)
                } else {
                    let row = LimitRow.critical(rows)
                    reading(row, now: now)
                    footer(row, now: now)
                }
            }
            .font(.system(size: 12))
            .padding(.horizontal, 8)
            .padding(.vertical, 6)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(isHovered ? AnyShapeStyle(.quaternary.opacity(0.6)) : AnyShapeStyle(.clear), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            .contentShape(Rectangle())
            .onHover { isHovered = $0 }
            .onTapGesture { showsDetail = true }
            .help(rows.map { $0.spoken(now: now) }.joined(separator: "\n"))
            .accessibilityElement(children: .contain)
            .accessibilityAction(named: "Mostra il dettaglio dei limiti") { showsDetail = true }
            .popover(isPresented: $showsDetail, arrowEdge: .trailing) { LimitsDetail(limits: limits, working: working) }
        }
    }

    private var working: Int { chats.chats.count { $0.isBusy && !$0.isWaiting } }

    private func reading(_ row: LimitRow?, now: Date) -> some View {
        let isDim = row?.isOld ?? true
        return VStack(spacing: 4) {
            HStack(spacing: 5) {
                ClaudeIcon(size: 12)
                Text(row?.window.label ?? "Limiti").foregroundStyle(isDim ? .tertiary : .secondary)
                Spacer()
                Text(row?.reading.map { LimitsText.percent($0.used) } ?? "–")
                    .font(.system(size: 13, weight: .semibold, design: .monospaced))
                    .foregroundStyle(isDim ? .secondary : .primary)
            }
            LimitTrack(row: row ?? LimitRow(window: .week))
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(row?.spoken(now: now) ?? "Limiti in attesa di una lettura")
    }

    private func footer(_ row: LimitRow?, now: Date) -> some View {
        let isCalm = row?.forecast.map { $0.state == .ok } ?? true
        return HStack(spacing: 6) {
            Text(row?.words(now: now) ?? "in attesa di una lettura")
                .foregroundStyle(isCalm ? .secondary : row?.tint ?? .secondary)
                .lineLimit(1)
            if let row, let perHour = row.forecast?.burstPerHour, !row.isOld {
                Text("\(Int(perHour.rounded()))%/h").font(.system(size: 11, design: .monospaced)).foregroundStyle(.secondary).fixedSize()
            }
            Spacer(minLength: 4)
            WorkingCount(count: working, words: false)
            RefreshButton(limits: limits)
        }
        .frame(height: 18)
    }
}

/// The toolbar form, shown when the sidebar is hidden.
@MainActor
struct LimitsCompactButton: View {
    @ObservedObject var limits: LimitStore
    @EnvironmentObject private var chats: ChatManager
    @State private var showsDetail = false

    var body: some View {
        TimelineView(.everyMinute) { context in
            let now = context.date
            if !LimitRow.isUnavailable(limits, now: now) {
                let rows = LimitRow.all(limits, now: now)
                let row = LimitRow.critical(rows)
                Button { showsDetail = true } label: {
                    HStack(spacing: 4) {
                        ClaudeIcon(size: 12)
                        Text(row?.reading.map { LimitsText.percent($0.used) } ?? "–")
                            .font(.system(size: 12, weight: .semibold, design: .monospaced))
                            .foregroundStyle(row?.tint ?? .secondary)
                    }
                    .padding(.horizontal, 4)
                }
                .help(rows.map { $0.spoken(now: now) }.joined(separator: "\n"))
                .accessibilityLabel("Limiti. " + rows.map { $0.spoken(now: now) }.joined(separator: ". "))
                .popover(isPresented: $showsDetail, arrowEdge: .bottom) {
                    LimitsDetail(limits: limits, working: chats.chats.count { $0.isBusy && !$0.isWaiting })
                }
            }
        }
    }
}

// MARK: - Detail

@MainActor
struct LimitsDetail: View {
    @ObservedObject var limits: LimitStore
    let working: Int

    var body: some View {
        TimelineView(.everyMinute) { context in
            let now = context.date
            let rows = LimitRow.all(limits, now: now)
            let read = rows.filter { $0.reading != nil }
            VStack(alignment: .leading, spacing: 18) {
                header(read, now: now)
                if LimitRow.isUnavailable(limits, now: now) {
                    Text("Nessun limite di abbonamento").foregroundStyle(.secondary)
                } else {
                    if !read.isEmpty {
                        HStack(alignment: .top, spacing: 20) { ForEach(read) { verdict($0, now: now) } }
                    }
                    VStack(alignment: .leading, spacing: 12) {
                        ForEach(rows) { LimitRuler(row: $0, hours: limits.hours, now: now) }
                    }
                    if let week = rows.first(where: { $0.window == .week }), let r = week.reading, let f = week.forecast {
                        WeekChart(reading: r, forecast: f, tint: week.tint, history: limits.history(.week), hours: limits.hours, now: now)
                    }
                }
                Text("I limiti riguardano tutto l'account, anche l'uso fuori da questa app.")
                    .font(.system(size: 11)).foregroundStyle(.tertiary)
            }
            .font(.system(size: 12))
            .padding(20)
            .frame(width: 640, alignment: .leading)
        }
    }

    private func header(_ rows: [LimitRow], now: Date) -> some View {
        HStack(spacing: 10) {
            Text("Limiti di Claude").font(.system(size: 14, weight: .semibold))
            WorkingCount(count: working, words: true)
            Spacer()
            SettingsLink { Label("Impostazioni", systemImage: "gearshape") }
                .buttonStyle(.plain).foregroundStyle(.secondary)
            if let last = rows.compactMap({ $0.reading?.readAt }).max() {
                Text("letti \(LimitsText.age(last, now: now))").foregroundStyle(.secondary)
            }
            RefreshButton(limits: limits)
        }
    }

    @ViewBuilder
    private func verdict(_ row: LimitRow, now: Date) -> some View {
        if let r = row.reading, let f = row.forecast {
            let words = LimitsText.verdict(row.window, f, r, now: now)
            HStack(alignment: .top, spacing: 10) {
                RoundedRectangle(cornerRadius: 1).fill(row.tint).frame(width: 2.5)
                VStack(alignment: .leading, spacing: 3) {
                    Text(words.one).font(.system(size: 17, weight: .semibold))
                    Text(words.two).foregroundStyle(.secondary)
                }
                .fixedSize(horizontal: false, vertical: true)
                .foregroundStyle(row.isOld ? .secondary : .primary)
            }
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityElement(children: .combine)
        }
    }
}

/// One limit on a ruler: the use so far, hatched what this pace will use, and the days or hours below.
private struct LimitRuler: View {
    let row: LimitRow
    let hours: ActiveHours
    let now: Date

    private static let barHeight: CGFloat = 20

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                HStack(spacing: 6) {
                    ClaudeIcon(size: 14)
                    Text(row.window.label).font(.system(size: 13, weight: .semibold))
                }
                Spacer()
                if let r = row.reading, let f = row.forecast {
                    if row.isOld { Text("letto \(LimitsText.age(r.readAt, now: now))").foregroundStyle(.tertiary) }
                    Text(LimitsText.pace(f, r)).foregroundStyle(.secondary)
                    Text(LimitsText.percent(r.used)).font(.system(size: 17, weight: .semibold, design: .monospaced))
                    Text("\(f.state == .out ? "fino a" : "si azzera") \(LimitsText.moment(r.resetsAt, now: now))").foregroundStyle(.secondary)
                } else {
                    Text("in attesa di una lettura").foregroundStyle(.secondary)
                }
            }
            bar
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(row.spoken(now: now))
    }

    private var bar: some View {
        Canvas { context, size in
            let h = Self.barHeight, top: CGFloat = 3
            let track = CGRect(x: 0, y: top, width: size.width, height: h)
            let shape = Path(roundedRect: track, cornerRadius: 4)
            context.fill(shape, with: .style(.quaternary))
            guard let r = row.reading, let f = row.forecast else { return }
            func x(_ value: Double) -> CGFloat { size.width * min(100, max(0, value)) / 100 }
            let isOut = f.state == .out
            let end = x(isOut ? 100 : f.projected), used = x(r.used)

            context.drawLayer { layer in
                layer.clip(to: shape)
                layer.fill(Path(CGRect(x: 0, y: top, width: used, height: h)), with: .color(row.tint))
                // What this pace will use.
                if !isOut, end - used >= 2 {
                    layer.clip(to: Path(CGRect(x: used + 2, y: top, width: end - used - 2, height: h)))
                    var lines = Path()
                    for i in stride(from: used - h, to: end + h, by: 6) {
                        lines.move(to: CGPoint(x: i, y: top + h))
                        lines.addLine(to: CGPoint(x: i + h, y: top))
                    }
                    let ink: Color = f.state == .ok ? .secondary : row.tint
                    layer.stroke(lines, with: .color(ink.opacity(0.6)), lineWidth: 1.5)
                }
            }
            if !isOut {
                let dry = f.runsOutAt.map { "finisce \(LimitsText.day($0, now: now)) ~\(LimitsText.time($0))" }
                let label = context.resolve(Text(dry ?? "arriverà \(LimitsText.to(f.projected))")
                    .font(.system(size: 11)).foregroundStyle(dry == nil ? AnyShapeStyle(.secondary) : AnyShapeStyle(row.tint)))
                let w = label.measure(in: size).width
                if dry != nil, end - used >= w + 24 {
                    // On a plate, or the hatching would run through the words.
                    let plate = CGRect(x: end - w - 18, y: top + 2, width: w + 12, height: h - 4)
                    context.fill(Path(roundedRect: plate, cornerRadius: 3), with: .style(.background))
                    context.draw(label, at: CGPoint(x: plate.midX, y: plate.midY))
                } else if dry == nil, size.width - end >= w + 12 {
                    context.draw(label, at: CGPoint(x: end + 6, y: top + h / 2), anchor: .leading)
                }
            }
            // Where an even pace would be now.
            context.fill(Path(CGRect(x: x(f.evenPace) - 1, y: 0, width: 2, height: h + 6)), with: .style(.primary))
            ticks(context, size, r, y: h + 9)
        }
        .frame(height: Self.barHeight + 24)
    }

    /// The days are as wide as their active hours, so that they match the tick of the even pace.
    private func ticks(_ context: GraphicsContext, _ size: CGSize, _ r: LimitReading, y: CGFloat) {
        let calendar = Calendar.current
        let end = r.resetsAt, start = end.addingTimeInterval(-row.window.length)
        let isWeek = row.window == .week
        let total = isWeek ? hours.activeTime(from: start, to: end, calendar: calendar) : row.window.length
        guard total > 0 else { return }
        func x(_ date: Date) -> CGFloat {
            let part = isWeek ? hours.activeTime(from: start, to: date, calendar: calendar) : date.timeIntervalSince(start)
            return size.width * part / total
        }
        var from = calendar.dateInterval(of: isWeek ? .day : .hour, for: start)?.start ?? start
        while from < end {
            guard let next = calendar.date(byAdding: isWeek ? .day : .hour, value: 1, to: from) else { return }
            let a = x(max(from, start)), b = x(min(next, end))
            if from > start { context.fill(Path(CGRect(x: a, y: y, width: 1, height: 4)), with: .style(.tertiary)) }
            if b - a >= (isWeek ? 26 : 40) {
                let isNow = from <= now && now < next
                context.draw(Text(isWeek ? LimitsText.dayName(from) : LimitsText.time(from)).font(.system(size: 10.5, weight: isNow ? .semibold : .regular))
                    .foregroundStyle(isNow ? .primary : .tertiary), at: CGPoint(x: a + 4, y: y + 1), anchor: .topLeading)
            }
            from = next
        }
    }
}

// MARK: - Chart

/// The week so far, the even pace and where the current pace leads. Both stay flat outside the active hours.
private struct WeekChart: View {
    let reading: LimitReading
    let forecast: Forecast
    let tint: Color
    let history: [LimitReading]
    let hours: ActiveHours
    let now: Date
    @State private var pointer: CGFloat?
    @State private var width: CGFloat = 600

    private typealias Point = (date: Date, value: Double)
    private static let axis: CGFloat = 38
    private static let foot: CGFloat = 18

    private var end: Date { reading.resetsAt }
    private var start: Date { end.addingTimeInterval(-LimitWindow.week.length) }

    var body: some View {
        let spans = hours.spans(from: start, to: end)
        let total = spans.reduce(0) { $0 + $1.end.timeIntervalSince($1.start) }
        let even = line(from: start, value: 0, to: end, rate: total > 0 ? 100 / total : 0)
        let projection = forecast.state == .out || total == 0 ? [] : line(from: now, value: reading.used, to: forecast.runsOutAt ?? end, rate: forecast.projected / total)
        let used = usedPoints
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                ClaudeIcon(size: 13)
                Text("Settimana").fontWeight(.semibold)
                Spacer()
                Text(caption(even: even, used: used, projection: projection, hasBreaks: hasBreaks(spans)))
                    .font(.system(size: 11)).foregroundStyle(.tertiary).lineLimit(1)
            }
            Canvas { context, size in draw(context, size, spans: spans, even: even, projection: projection, used: used) }
                .frame(height: 190)
                .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
                .onContinuousHover { phase in
                    if case .active(let p) = phase, p.x >= Self.axis { pointer = p.x } else { pointer = nil }
                }
                .accessibilityElement()
                .accessibilityLabel("Settimana: usato \(LimitsText.percent(reading.used)), ritmo uniforme \(LimitsText.percent(forecast.evenPace)), \(LimitsText.short(forecast, reading, now: now))")
        }
    }

    /// Points where the slope changes.
    private func line(from: Date, value: Double, to: Date, rate: Double) -> [Point] {
        var points: [Point] = [(from, value)], v = value
        for span in hours.spans(from: from, to: to) {
            points.append((span.start, v))
            v = min(100, v + rate * span.end.timeIntervalSince(span.start))
            points.append((span.end, v))
        }
        points.append((to, v))
        return points
    }

    /// The recorded use, from 0 at the start of the window to the last reading.
    private var usedPoints: [Point] {
        var points = history.filter { abs($0.resetsAt.timeIntervalSince(end)) < 300 && $0.readAt <= reading.readAt }
            .sorted { $0.readAt < $1.readAt }.map { Point($0.readAt, $0.used) }
        if points.last?.date != reading.readAt { points.append((reading.readAt, reading.used)) }
        return [(start, 0)] + points + [(now, reading.used)]
    }

    private func hasBreaks(_ spans: [(start: Date, end: Date)]) -> Bool {
        spans.reduce(0) { $0 + $1.end.timeIntervalSince($1.start) } < LimitWindow.week.length - 3700
    }

    private func value(_ points: [Point], at date: Date) -> Double? {
        guard let first = points.first, let last = points.last, date >= first.date, date <= last.date else { return nil }
        for (a, b) in zip(points, points.dropFirst()) where date <= b.date {
            let length = b.date.timeIntervalSince(a.date)
            return length <= 0 ? b.value : a.value + (b.value - a.value) * date.timeIntervalSince(a.date) / length
        }
        return last.value
    }

    private func date(at x: CGFloat, width: CGFloat) -> Date {
        start.addingTimeInterval(LimitWindow.week.length * min(1, max(0, (x - Self.axis) / max(1, width - Self.axis))))
    }

    private func caption(even: [Point], used: [Point], projection: [Point], hasBreaks: Bool) -> String {
        guard let pointer else { return hasBreaks ? "ombreggiate: ore non attive" : "" }
        let date = date(at: pointer, width: width)
        let pace = LimitsText.percent(value(even, at: date) ?? 0)
        let past = date <= now
        let here = value(past ? used : projection, at: date).map(LimitsText.percent) ?? "–"
        return "\(LimitsText.moment(date, now: now)): \(here) \(past ? "usato" : "previsto"), ritmo \(pace)"
    }

    private func draw(_ context: GraphicsContext, _ size: CGSize, spans: [(start: Date, end: Date)], even: [Point], projection: [Point], used: [Point]) {
        let x0 = Self.axis, x1 = size.width - 1, y0: CGFloat = 8, y1 = size.height - Self.foot
        func x(_ d: Date) -> CGFloat { x0 + (x1 - x0) * d.timeIntervalSince(start) / LimitWindow.week.length }
        func y(_ v: Double) -> CGFloat { y1 - (y1 - y0) * min(100, max(0, v)) / 100 }
        func path(_ points: [Point]) -> Path { Path { p in p.addLines(points.map { CGPoint(x: x($0.date), y: y($0.value)) }) } }
        func label(_ text: String, _ style: some ShapeStyle) -> GraphicsContext.ResolvedText {
            context.resolve(Text(text).font(.system(size: 11)).foregroundStyle(style))
        }

        // Breaks.
        var from = start
        for span in spans + [(end, end)] {
            if span.start > from { context.fill(Path(CGRect(x: x(from), y: y0, width: x(span.start) - x(from), height: y1 - y0)), with: .color(.primary.opacity(0.05))) }
            from = span.end
        }
        // Grid and axes.
        for v in [25.0, 50, 75] { context.fill(Path(CGRect(x: x0, y: y(v), width: x1 - x0, height: 0.5)), with: .color(.primary.opacity(0.1))) }
        context.stroke(Path { $0.move(to: CGPoint(x: x0, y: y(100))); $0.addLine(to: CGPoint(x: x1, y: y(100))) }, with: .color(.primary.opacity(0.25)), style: StrokeStyle(lineWidth: 1, dash: [2, 3]))
        context.fill(Path(CGRect(x: x0, y: y1, width: x1 - x0, height: 1)), with: .color(.primary.opacity(0.2)))
        for v in [50.0, 100] {
            context.draw(Text(LimitsText.percent(v)).font(.system(size: 10.5, design: .monospaced)).foregroundStyle(.tertiary), at: CGPoint(x: x0 - 6, y: y(v)), anchor: .trailing)
        }
        var day = Calendar.current.startOfDay(for: start)
        while day < end, let next = Calendar.current.date(byAdding: .day, value: 1, to: day) {
            let a = x(max(day, start))
            if day > start { context.fill(Path(CGRect(x: a, y: y1, width: 1, height: 5)), with: .color(.primary.opacity(0.2))) }
            if x(min(next, end)) - a >= 28 {
                context.draw(Text(LimitsText.dayName(day)).font(.system(size: 10.5)).foregroundStyle(.tertiary), at: CGPoint(x: a + 4, y: y1 + 4), anchor: .topLeading)
            }
            day = next
        }
        // The stretch without any left.
        if let runsOut = forecast.runsOutAt {
            context.drawLayer { layer in
                layer.clip(to: Path(CGRect(x: x(runsOut), y: y0, width: x1 - x(runsOut), height: y1 - y0)))
                var lines = Path()
                for i in stride(from: x(runsOut) - (y1 - y0), to: x1, by: 7) {
                    lines.move(to: CGPoint(x: i, y: y1))
                    lines.addLine(to: CGPoint(x: i + y1 - y0, y: y0))
                }
                layer.stroke(lines, with: .color(tint.opacity(0.25)), lineWidth: 1)
            }
        }
        // The use so far, the even pace, the projection and a recent surge.
        var area = path(used)
        area.addLine(to: CGPoint(x: x(now), y: y1))
        area.addLine(to: CGPoint(x: x(start), y: y1))
        context.fill(area, with: .color(.dynamic(light: 0xC8613F, dark: 0xDE7A57).opacity(0.45)))
        context.stroke(path(even), with: .style(.secondary), lineWidth: 1)
        if !projection.isEmpty { context.stroke(path(projection), with: .color(tint), style: StrokeStyle(lineWidth: 1.5, dash: [4, 3])) }
        if let burst = forecast.burst {
            context.stroke(path([(now, reading.used), (burst, 100)]), with: .color(tint.opacity(0.6)), style: StrokeStyle(lineWidth: 1.5, dash: [2, 3]))
        }
        context.stroke(path(used), with: .style(.primary), lineWidth: 1.5)
        // Now.
        context.fill(Path(CGRect(x: x(now), y: y0, width: 1, height: y1 - y0)), with: .color(.primary.opacity(0.25)))
        context.fill(Path(ellipseIn: CGRect(x: x(now) - 3.5, y: y(reading.used) - 3.5, width: 7, height: 7)), with: .style(.primary))

        // The names of the lines: the upper one above its line, the lower one below, so that they cross neither.
        func name(_ text: String, _ style: some ShapeStyle, of points: [Point], isUpper: Bool) {
            let words = label(text, style)
            let s = words.measure(in: size)
            func height(_ at: CGFloat) -> CGFloat { y(value(points, at: date(at: at, width: size.width)) ?? points.last?.value ?? 100) }
            var right = x1 - 4
            if isUpper { while right - s.width > x0, height(right) - s.height - 4 < y0 + 2 { right -= 8 } }
            let top = isUpper ? height(right) - s.height - 4 : min(y1 - s.height - 2, height(right - s.width) + 4)
            let rect = CGRect(x: right - s.width, y: top, width: s.width, height: s.height)
            if let runsOut = forecast.runsOutAt, rect.maxX > x(runsOut) { plate(rect) }
            context.draw(words, in: rect)
        }
        func plate(_ rect: CGRect) { context.fill(Path(roundedRect: rect.insetBy(dx: -4, dy: -1), cornerRadius: 3), with: .style(.background)) }
        let isAhead = forecast.projected > 100
        name("ritmo uniforme", .secondary, of: even, isUpper: !isAhead)
        if let runsOut = forecast.runsOutAt {
            context.fill(Path(ellipseIn: CGRect(x: x(runsOut) - 4, y: y(100) - 4, width: 8, height: 8)), with: .color(tint))
            let words = label("senza per \(LimitsText.span(end.timeIntervalSince(runsOut)))", tint)
            let s = words.measure(in: size)
            let rect = CGRect(x: min(x(runsOut) + 7, x1 - s.width - 4), y: y1 - s.height - 5, width: s.width, height: s.height)
            plate(rect)
            context.draw(words, in: rect)
        } else if !projection.isEmpty {
            name("arriverà \(LimitsText.to(forecast.projected))", tint, of: projection, isUpper: isAhead)
        }

        if let pointer { context.fill(Path(CGRect(x: pointer, y: y0, width: 1, height: y1 - y0)), with: .style(.secondary)) }
    }
}

// MARK: - Settings

/// Rows of the "Limiti" section: the hours that count for the weekly forecast.
@MainActor
struct ActiveHoursSettings: View {
    @ObservedObject var limits: LimitStore
    private static let days: [(number: Int, short: String, name: String)] = [
        (2, "lun", "lunedì"), (3, "mar", "martedì"), (4, "mer", "mercoledì"), (5, "gio", "giovedì"),
        (6, "ven", "venerdì"), (7, "sab", "sabato"), (1, "dom", "domenica"),
    ]
    private static let starts = Array(stride(from: 0, to: 1440, by: 30))
    private static let ends = Array(stride(from: 30, through: 1440, by: 30))

    var body: some View {
        HStack(spacing: 4) {
            ForEach(Self.days, id: \.number) { day in
                Toggle(day.short, isOn: dayBinding(day.number))
                    .toggleStyle(.button)
                    .disabled(limits.hours.days == [day.number])
                    .accessibilityLabel(day.name)
            }
        }
        Picker("Dalle", selection: startBinding) {
            ForEach(Self.starts, id: \.self) { Text(LimitsText.clockText($0)).tag($0) }
        }
        Picker("Alle", selection: endBinding) {
            ForEach(Self.ends.filter { $0 > limits.hours.start }, id: \.self) { Text(LimitsText.clockText($0)).tag($0) }
        }
        Text("La previsione settimanale conta solo queste ore.")
            .font(.callout)
            .foregroundStyle(.secondary)
    }

    private func dayBinding(_ number: Int) -> Binding<Bool> {
        Binding(
            get: { limits.hours.days.contains(number) },
            set: { on in
                if on { limits.hours.days.insert(number) } else { limits.hours.days.remove(number) }
            }
        )
    }

    private var startBinding: Binding<Int> {
        Binding(
            get: { limits.hours.start },
            set: { start in
                limits.hours.start = start
                if limits.hours.end <= start { limits.hours.end = min(start + 30, 1440) }
            }
        )
    }

    private var endBinding: Binding<Int> {
        Binding(get: { limits.hours.end }, set: { limits.hours.end = $0 })
    }
}
