import Foundation
import JavaScriptCore
import SwiftUI

/// What the user chose about Clawd. Outfits and favourites are text that only clawd.js reads.
enum ClawdSettings {
    static let isShownKey = "showsClawd"
    static let outfitKey = "clawdOutfit"
    static let favoritesKey = "clawdFavorites"
}

/// Runs clawd.js, the drawing of busy-clawd. It reaches nothing outside itself: no network, no files, no timers.
@MainActor
enum ClawdScript {
    /// Nil if the scripts did not copy it into the app: there is no Clawd then.
    static let library: JSValue? = {
        guard let file = WebRenderer.resource("clawd/clawd.js"), let source = try? String(contentsOf: file, encoding: .utf8), let context = JSContext() else { return nil }
        context.evaluateScript(source)
        guard let library = context.objectForKeyedSubscript("Clawd"), library.isObject else { return nil }
        return library
    }()

    static func wardrobe(outfit: String, favorites: String, tab: ClawdWardrobe.Tab, who: Int, part: ClawdWardrobe.Part) -> ClawdWardrobe? {
        let view: [String: Any] = ["outfit": outfit, "favourites": favorites, "tab": tab.rawValue, "who": who, "part": part.rawValue]
        guard let answer = library?.invokeMethod("wardrobe", withArguments: [view]),
              let text = answer.context.objectForKeyedSubscript("JSON")?.invokeMethod("stringify", withArguments: [answer])?.toString() else { return nil }
        return try? JSONDecoder().decode(ClawdWardrobe.self, from: Data(text.utf8))
    }
}

/// Everything the wardrobe shows, with what each choice leads to.
struct ClawdWardrobe: Decodable {
    enum Tab: String, CaseIterable { case crews, sets, hat, clothes, accessory, favourites }
    enum Part: String, CaseIterable { case everyone, him, minis }

    /// An SVG and the size it is meant for.
    struct Picture: Decodable, Hashable { let source: String; let width: Double; let height: Double }
    struct Person: Decodable { let title: String; let wears: String; let picture: Picture }
    struct Card: Decodable, Identifiable { let id: String; let name: String; let isOn: Bool; let picture: Picture; let outfit: String }

    /// Clawd, then his five minis.
    let people: [Person]
    let cards: [Card]
    /// The cards dress more than one of them, so `Part` counts and not who is selected.
    let isForAll: Bool
    let isAnyoneDressed: Bool
    /// The one who is selected.
    let isDressed: Bool
    let isSaved: Bool
    /// The outfit without anything on who is selected, and on anyone.
    let undressed: String
    let nobody: String
    /// The favourites with this outfit added, or taken out if it is there.
    let toggled: String
}

/// One Clawd being drawn.
@MainActor
final class ClawdStage: ObservableObject {
    struct Piece: Equatable { let rect: CGRect; let color: String }

    static let width = 96.0, helperWidth = 38.0, height = 48.0
    static let frame = Duration.milliseconds(33)
    /// The chats he has already turned up in.
    private static var visited: Set<String> = []

    @Published private(set) var pieces: [Piece] = []
    private(set) var room = 0
    private var stage: JSValue?

    static func room(in width: Double) -> Int { max(0, min(5, Int((width - Self.width) / helperWidth))) }

    func start(chat: String, doing: JSONObject, outfit: String, room: Int) {
        self.room = room
        stage = ClawdScript.library?.invokeMethod("stage", withArguments: [doing, outfit, room, Self.visited.insert(chat).inserted])
    }

    func hear(_ doing: JSONObject) { stage?.invokeMethod("hear", withArguments: [doing]) }
    func wear(_ outfit: String) { stage?.invokeMethod("wear", withArguments: [outfit]) }
    func click(_ point: CGPoint, isStill: Bool) { stage?.invokeMethod("click", withArguments: [point.x, point.y, isStill]) }

    func resize(room: Int, isStill: Bool) {
        guard room != self.room, let stage else { return }
        self.room = room
        show(stage.invokeMethod("resize", withArguments: [room, isStill]))
    }

    func next(isWatched: Bool, isStill: Bool) {
        show(stage?.invokeMethod("frame", withArguments: [ProcessInfo.processInfo.systemUptime * 1000, isWatched, isStill]))
    }

    private func show(_ parts: JSValue?) {
        guard let parts, parts.isArray, let values = parts.toArray() else { return } // null when nothing has changed
        pieces = stride(from: 0, to: values.count - 4, by: 5).compactMap { i in
            guard let x = values[i] as? Double, let y = values[i + 1] as? Double, let w = values[i + 2] as? Double, let h = values[i + 3] as? Double,
                  let color = values[i + 4] as? String else { return nil }
            return Piece(rect: CGRect(x: x, y: y, width: w, height: h), color: color)
        }
    }
}

/// What a stage shows, in the two apps of Apple.
struct ClawdDrawing: View {
    @ObservedObject var stage: ClawdStage
    let unit: CGFloat
    @Environment(\.displayScale) private var scale

    /// One of his pixels: whole on the screen, or the edges blur.
    static func unit(scale: CGFloat) -> CGFloat { max(1, (1.4 * scale).rounded()) / scale }

    var body: some View {
        Canvas { context, _ in
            for piece in stage.pieces { context.fill(Path(Self.place(piece.rect, unit: unit, scale: scale)), with: .color(Self.color(piece.color))) }
        }
        .frame(width: (ClawdStage.width + Double(stage.room) * ClawdStage.helperWidth) * unit, height: ClawdStage.height * unit)
        // Only what is painted: the messages under the rest stay within reach.
        .contentShape(Painted(pieces: stage.pieces, unit: unit))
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

extension ClawdWardrobe.Tab {
    var title: String {
        switch self {
        case .crews: "Squadre"
        case .sets: "Completi"
        case .hat: "Cappelli"
        case .clothes: "Vestiti"
        case .accessory: "Accessori"
        case .favourites: "Preferiti"
        }
    }
}

extension ClawdWardrobe.Part {
    var title: String {
        switch self {
        case .everyone: "Tutti"
        case .him: "Solo Clawd"
        case .minis: "Solo i mini"
        }
    }
}
