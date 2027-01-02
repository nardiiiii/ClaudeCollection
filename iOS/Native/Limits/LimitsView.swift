import SwiftUI
import UIKit

// The limits of the subscription. The Mac computes the numbers and the words: this file only draws them.

/// The colour of a risk state, light and dark. Grey when the reading is old or the state is unknown.
private func riskColor(_ state: String?, isOld: Bool) -> Color {
    switch isOld ? "old" : (state ?? "") {
    case "ok": return dynamicColor(0x5F8F3E, 0xA8C08F)
    case "tight": return dynamicColor(0xA9780F, 0xE0C07D)
    case "over", "out": return dynamicColor(0xC23B45, 0xE5808A)
    default: return Color(uiColor: .secondaryLabel)
    }
}

private func dynamicColor(_ light: UInt32, _ dark: UInt32) -> Color {
    Color(uiColor: UIColor { traits in
        let hex = traits.userInterfaceStyle == .dark ? dark : light
        return UIColor(red: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255, blue: CGFloat(hex & 0xFF) / 255, alpha: 1)
    })
}

/// The Mac sends percentages; the drawing keeps them between 0 and 100.
private func clamp(_ value: Double) -> Double { min(max(value, 0), 100) }

/// A bar of a window: the used part, the hatched part up to the projection, and the even pace as a tick.
private struct LimitBar: View {
    let window: RemoteLimits.Window
    let height: CGFloat
    var showsProjection = false

    var body: some View {
        Canvas { context, size in
            let color = riskColor(window.state, isOld: window.isOld)
            let radius = min(4, height / 2)
            func part(_ from: Double, _ to: Double) -> CGRect {
                CGRect(x: size.width * from / 100, y: 0, width: size.width * (to - from) / 100, height: size.height)
            }
            context.fill(Path(roundedRect: part(0, 100), cornerRadius: radius), with: .color(Color.primary.opacity(0.08)))
            guard let used = window.used else { return }
            let u = clamp(used)
            context.fill(Path(roundedRect: part(0, u), cornerRadius: radius), with: .color(color))
            if showsProjection {
                let end = window.state == "out" ? 100 : clamp(window.projected ?? used)
                if end > u {
                    var hatched = context
                    hatched.clip(to: Path(part(u, end)))
                    var stripes = Path()
                    var x = -size.height
                    while x < size.width {
                        stripes.move(to: CGPoint(x: x, y: size.height))
                        stripes.addLine(to: CGPoint(x: x + size.height, y: 0))
                        x += 6
                    }
                    hatched.stroke(stripes, with: .color(color.opacity(0.55)), lineWidth: 2)
                }
            }
            if let even = window.even {
                context.fill(Path(CGRect(x: size.width * clamp(even) / 100 - 1, y: 0, width: 2, height: size.height)), with: .color(Color.primary))
            }
        }
        .frame(height: height)
        .accessibilityHidden(true)
    }
}

/// What a row of the list of Macs shows: the window to worry about, with its words.
struct LimitsSummary: View {
    let limits: RemoteLimits
    @Environment(\.dynamicTypeSize) private var textSize

    var body: some View {
        if !limits.isAvailable {
            unavailable
        } else if let w = critical {
            VStack(alignment: .leading, spacing: 4) {
                let isLarge = textSize.isAccessibilitySize
                let line = isLarge ? AnyLayout(VStackLayout(alignment: .leading, spacing: 2)) : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: 6))
                line {
                    Text(w.name)
                    if !isLarge { Spacer(minLength: 8) }
                    Text(w.percent ?? "–").fontWeight(.semibold).monospacedDigit().fixedSize()
                }
                .font(.subheadline)
                LimitBar(window: w, height: 4)
                HStack(spacing: 6) {
                    Text(w.words)
                        .foregroundStyle(w.state == nil || w.state == "ok" ? Color.secondary : riskColor(w.state, isOld: w.isOld))
                    if let burst = w.burst {
                        Text(burst).monospacedDigit().foregroundStyle(.secondary)
                    }
                }
                .font(.caption)
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(w.spoken)
        } else if limits.isUpdating {
            ProgressView().controlSize(.small)
        } else {
            unavailable
        }
    }

    private var critical: RemoteLimits.Window? {
        if let index = limits.critical, limits.windows.indices.contains(index) { return limits.windows[index] }
        return limits.windows.first
    }

    private var unavailable: some View {
        Text("Nessun limite di abbonamento").font(.subheadline).foregroundStyle(.secondary)
    }
}

/// The sheet with every window, the verdicts and the week's chart.
struct LimitsView: View {
    let session: MacSession
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Group {
                if let limits = session.overview?.limits, limits.isAvailable {
                    ScrollView {
                        content(limits)
                            .padding(16)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                } else {
                    ContentUnavailableView("Nessun limite di abbonamento", systemImage: "gauge.with.dots.needle.0percent")
                }
            }
            .navigationTitle("Limiti di Claude")
            .navigationSubtitle(session.name)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Fine") { dismiss() } }
            }
        }
        .presentationDetents([.medium, .large])
    }

    private func content(_ limits: RemoteLimits) -> some View {
        VStack(alignment: .leading, spacing: 24) {
            if !limits.age.isEmpty {
                Text("Letti \(limits.age)").foregroundStyle(.secondary)
            }
            ForEach(limits.windows.filter { $0.used != nil }) { verdict($0) }
            ForEach(limits.windows) { windowBlock($0) }
            if let chart = limits.chart {
                WeekChart(chart: chart)
            }
            Text("I limiti riguardano tutto l'account, anche l'uso fuori da questa app.")
                .font(.footnote).foregroundStyle(.secondary)
        }
    }

    private func verdict(_ w: RemoteLimits.Window) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            if let one = w.one { Text(one).font(.title3.weight(.semibold)) }
            if let two = w.two { Text(two).font(.subheadline).foregroundStyle(.secondary) }
        }
        .padding(.leading, 12)
        .overlay(alignment: .leading) { Rectangle().fill(riskColor(w.state, isOld: w.isOld)).frame(width: 3) }
        .accessibilityElement(children: .combine)
    }

    private func windowBlock(_ w: RemoteLimits.Window) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(w.name).font(.headline)
                Spacer(minLength: 8)
                Text(w.percent ?? "–").font(.title3.weight(.semibold)).monospacedDigit().fixedSize()
            }
            LimitBar(window: w, height: 22, showsProjection: true)
            Text(caption(w)).font(.subheadline).foregroundStyle(.secondary)
        }
        .accessibilityElement(children: .combine)
    }

    private func caption(_ w: RemoteLimits.Window) -> String {
        let parts = [w.pace, w.reset, w.bar].compactMap { $0 }.filter { !$0.isEmpty }
        return parts.isEmpty ? w.words : parts.joined(separator: " · ")
    }
}

/// Maps dates and percentages onto the plot: the scale of the Mac's chart, from 0 to 100.
private struct ChartScale {
    let start: Date
    let span: TimeInterval
    let plot: CGRect

    init(chart: RemoteLimits.Chart, plot: CGRect) {
        start = chart.start
        span = max(chart.end.timeIntervalSince(chart.start), 1) // never divide by zero
        self.plot = plot
    }

    func x(_ date: Date) -> CGFloat {
        plot.minX + plot.width * CGFloat(min(max(date.timeIntervalSince(start) / span, 0), 1))
    }

    func y(_ value: Double) -> CGFloat {
        plot.maxY - plot.height * CGFloat(clamp(value) / 100)
    }

    func path(_ points: [RemoteLimits.Chart.Point]) -> Path {
        Path { route in
            for (index, point) in points.enumerated() {
                let p = CGPoint(x: x(point.date), y: y(point.value))
                if index == 0 { route.move(to: p) } else { route.addLine(to: p) }
            }
        }
    }
}

/// The week: the use so far, the even pace and the projection. Its words are the names the Mac sends.
private struct WeekChart: View {
    let chart: RemoteLimits.Chart
    @ScaledMetric(relativeTo: .caption2) private var height: CGFloat = 180
    @ScaledMetric(relativeTo: .caption2) private var labelWidth: CGFloat = 36
    @ScaledMetric(relativeTo: .caption2) private var labelHeight: CGFloat = 20

    private var risk: Color { riskColor(chart.state, isOld: chart.isOld) }
    private var names: String { [chart.evenName, chart.projectionName, chart.withoutName].compactMap { $0 }.joined(separator: ". ") }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Canvas { context, size in
                let plot = CGRect(x: 4, y: 8, width: max(0, size.width - 4 - labelWidth), height: max(0, size.height - 8 - labelHeight))
                let scale = ChartScale(chart: chart, plot: plot)
                let grid = Color.primary.opacity(0.12), faint = Color.secondary

                // The hours without work are shaded, as on the Mac. Then the days.
                var from = chart.start
                for span in chart.spans + [[chart.end, chart.end]] {
                    if span[0] > from {
                        context.fill(Path(CGRect(x: scale.x(from), y: plot.minY, width: scale.x(span[0]) - scale.x(from), height: plot.height)),
                                     with: .color(Color.primary.opacity(0.05)))
                    }
                    from = span[1]
                }
                for day in chart.days {
                    var separator = Path()
                    separator.move(to: CGPoint(x: scale.x(day.from), y: plot.minY))
                    separator.addLine(to: CGPoint(x: scale.x(day.from), y: plot.maxY))
                    context.stroke(separator, with: .color(grid), lineWidth: 0.5)
                    context.draw(Text(day.label).font(.caption2).foregroundStyle(.secondary),
                                 at: CGPoint(x: (scale.x(day.from) + scale.x(day.to)) / 2, y: plot.maxY + labelHeight / 2))
                }

                // The 0, 50 and 100 per cent lines
                for n in [0.0, 50, 100] {
                    var line = Path()
                    line.move(to: CGPoint(x: plot.minX, y: scale.y(n)))
                    line.addLine(to: CGPoint(x: plot.maxX, y: scale.y(n)))
                    context.stroke(line, with: .color(grid), lineWidth: 1)
                    context.draw(Text("\(Int(n))%").font(.caption2).foregroundStyle(.secondary),
                                 at: CGPoint(x: plot.maxX + 4, y: scale.y(n)), anchor: .leading)
                }

                context.stroke(scale.path(chart.even), with: .color(faint), style: StrokeStyle(lineWidth: 1.5, dash: [3, 3]))
                context.stroke(scale.path(chart.projection), with: .color(risk), style: StrokeStyle(lineWidth: 2, dash: [4, 3]))
                context.stroke(scale.path(chart.usedLine), with: .color(risk), style: StrokeStyle(lineWidth: 2.5))

                var now = Path()
                now.move(to: CGPoint(x: scale.x(chart.now), y: plot.maxY))
                now.addLine(to: CGPoint(x: scale.x(chart.now), y: plot.minY))
                context.stroke(now, with: .color(faint), lineWidth: 1)
            }
            .frame(height: height)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Grafico della settimana")
            .accessibilityValue(names)

            legend.accessibilityHidden(true)
        }
    }

    private var legend: some View {
        VStack(alignment: .leading, spacing: 4) {
            if let name = chart.evenName { key(name, dash: [3, 3], color: .secondary) }
            if let name = chart.projectionName { key(name, dash: [4, 3], color: risk) }
            if let name = chart.withoutName { Text(name) }
        }
        .font(.caption)
        .foregroundStyle(.secondary)
    }

    private func key(_ name: String, dash: [CGFloat], color: Color) -> some View {
        HStack(spacing: 8) {
            Path { path in
                path.move(to: CGPoint(x: 0, y: 1))
                path.addLine(to: CGPoint(x: 20, y: 1))
            }
            .stroke(color, style: StrokeStyle(lineWidth: 2, dash: dash))
            .frame(width: 20, height: 2)
            Text(name)
        }
    }
}
