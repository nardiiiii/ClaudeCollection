import SwiftUI

/// The eight lane colours of the Git view of the Mac.
enum GraphColors {
    private static let palette: [Int] = [0x0a84ff, 0xff9f0a, 0x30b350, 0xbf5af2, 0xff375f, 0x40a9b8, 0xac8e68, 0x5e5ce6]

    static func color(_ i: Int) -> Color {
        let hex = palette[((i % 8) + 8) % 8]
        return Color(red: Double((hex >> 16) & 0xff) / 255, green: Double((hex >> 8) & 0xff) / 255, blue: Double(hex & 0xff) / 255)
    }
}

/// The piece of the graph beside a commit. It fills the height of its row, so that the links meet the next row.
struct GraphColumn: View, Equatable {
    let row: RemoteCommitRow
    let isCurrent: Bool
    /// The uncommitted changes: a hollow dot.
    let isHollow: Bool

    private static let most = 8, step: CGFloat = 12

    var body: some View {
        let most = Self.most, step = Self.step
        let lanes = min(row.width, most)
        Canvas { context, size in
            let mid = size.height / 2
            func x(_ lane: Int) -> CGFloat { CGFloat(min(lane, most - 1)) * step + step / 2 + 3 }
            // Incoming links come from the top, outgoing ones go to the bottom.
            for (links, top, bottom) in [(row.incoming, CGFloat(0), mid), (row.outgoing, mid, size.height)] {
                for link in links {
                    var path = Path()
                    let a = x(link.from), b = x(link.to)
                    path.move(to: CGPoint(x: a, y: top))
                    path.addCurve(to: CGPoint(x: b, y: bottom), control1: CGPoint(x: a, y: (top + bottom) / 2), control2: CGPoint(x: b, y: (top + bottom) / 2))
                    let opacity = max(link.from, link.to) >= most ? 0.3 : 1.0
                    context.stroke(path, with: .color(GraphColors.color(link.color).opacity(opacity)), lineWidth: 2)
                }
            }
            let radius: CGFloat = isCurrent ? 5.5 : 4
            let center = CGPoint(x: x(row.lane), y: mid)
            let dot = Path(ellipseIn: CGRect(x: center.x - radius, y: center.y - radius, width: radius * 2, height: radius * 2))
            if isHollow {
                context.fill(dot, with: .color(Color(uiColor: .systemBackground)))
                context.stroke(dot, with: .color(GraphColors.color(row.color)), lineWidth: 2)
            } else {
                context.fill(dot, with: .color(GraphColors.color(row.color)))
                if isCurrent { context.stroke(dot, with: .color(.primary), lineWidth: 2) }
            }
        }
        .frame(width: CGFloat(lanes) * step + 6)
        .frame(maxHeight: .infinity)
        .accessibilityHidden(true)
    }
}
