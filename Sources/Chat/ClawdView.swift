import SwiftUI

/// Clawd on the top edge of the message box, near its right end, acting out what Claude is doing. Drawn by busy-clawd.
struct ClawdPerch: View {
    @ObservedObject var chat: LiveChat
    @AppStorage(ClawdSettings.isShownKey) private var isShown = true

    var body: some View {
        if isShown, chat.surface == .chat, ClawdScript.library != nil {
            GeometryReader { box in
                Clawd(chat: chat, boxWidth: box.size.width)
                    .id(chat.id)
                    .frame(width: box.size.width, height: 0, alignment: .bottomTrailing)
            }
        }
    }

    /// One of his pixels: whole on the screen, or the edges blur.
    static func unit(scale: CGFloat) -> CGFloat { max(1, (1.4 * scale).rounded()) / scale }

    /// What he takes away from the row of the agents, which shares the space above the box.
    static func reserved(for chat: LiveChat, boxWidth: CGFloat, scale: CGFloat) -> CGFloat {
        guard ClawdScript.library != nil else { return 0 }
        let unit = unit(scale: scale), helpers = min(chat.clawdDoing.helpers.count, room(boxWidth: boxWidth, unit: unit))
        return (ClawdStage.width + Double(helpers) * ClawdStage.helperWidth) * unit + 12
    }

    /// The minis leave the agents enough space to be read.
    static func room(boxWidth: CGFloat, unit: CGFloat) -> Int { ClawdStage.room(in: (boxWidth - 220) / unit) }
}

private struct Clawd: View {
    @ObservedObject var chat: LiveChat
    let boxWidth: CGFloat
    @StateObject private var stage = ClawdStage()
    @AppStorage(ClawdSettings.isShownKey) private var isShown = true
    @AppStorage(ClawdSettings.outfitKey) private var outfit = ""
    @State private var showsWardrobe = false
    @Environment(\.displayScale) private var scale
    @Environment(\.accessibilityReduceMotion) private var isStill

    private var unit: CGFloat { ClawdPerch.unit(scale: scale) }
    private var room: Int { ClawdPerch.room(boxWidth: boxWidth, unit: unit) }

    var body: some View {
        let doing = chat.clawdDoing
        let unit = unit
        Canvas { context, _ in
            for piece in stage.pieces { context.fill(Path(Self.place(piece.rect, unit: unit, scale: scale)), with: .color(Self.color(piece.color))) }
        }
        .frame(width: (ClawdStage.width + Double(stage.room) * ClawdStage.helperWidth) * unit, height: ClawdStage.height * unit)
        // Only what is painted: the messages under the rest stay within reach.
        .contentShape(Painted(pieces: stage.pieces, unit: unit))
        .onTapGesture { stage.click(CGPoint(x: $0.x / unit, y: $0.y / unit), isStill: isStill) }
        .contextMenu {
            Button("Guardaroba…", systemImage: "tshirt") { showsWardrobe = true }
            Button("Nascondi Clawd", systemImage: "eye.slash") { isShown = false }
        }
        .popover(isPresented: $showsWardrobe, arrowEdge: .top) { ClawdWardrobeView() }
        .accessibilityHidden(true) // the chat already says all this in words
        .onChange(of: doing) { stage.hear(doing.json) }
        .onChange(of: outfit) { stage.wear(outfit) }
        .onChange(of: room) { stage.resize(room: room, isStill: isStill) }
        .task {
            stage.start(chat: chat.id, doing: doing.json, outfit: outfit, room: room)
            while !Task.isCancelled {
                // Nobody sees him while the window is covered.
                guard NSApp.occlusionState.contains(.visible) else { try? await Task.sleep(for: .milliseconds(500)); continue }
                stage.next(isWatched: NSApp.isActive, isStill: isStill)
                try? await Task.sleep(for: ClawdStage.frame)
            }
        }
    }

    private static func place(_ r: CGRect, unit: CGFloat, scale: CGFloat) -> CGRect {
        func snap(_ n: CGFloat) -> CGFloat { (n * unit * scale).rounded() / scale }
        let x = snap(r.minX), y = snap(r.minY)
        return CGRect(x: x, y: y, width: snap(r.maxX) - x, height: snap(r.maxY) - y)
    }

    private static var colors: [String: Color] = [:]
    private static func color(_ hex: String) -> Color {
        if let known = colors[hex] { return known }
        let n = Int(hex.dropFirst(), radix: 16) ?? 0
        let color = Color(red: Double(n >> 16 & 255) / 255, green: Double(n >> 8 & 255) / 255, blue: Double(n & 255) / 255)
        colors[hex] = color
        return color
    }

    private struct Painted: Shape {
        let pieces: [ClawdStage.Piece]
        let unit: CGFloat
        nonisolated func path(in _: CGRect) -> Path {
            Path { p in for piece in pieces { p.addRect(piece.rect.applying(CGAffineTransform(scaleX: unit, y: unit))) } }
        }
    }
}
