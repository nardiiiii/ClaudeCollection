import SwiftUI

/// Clawd on the top edge of what stands at the bottom of a chat, near its right end. The Mac says what he acts out.
struct ClawdPerch: View {
    let chat: String
    let doing: JSONObject

    var body: some View {
        if ClawdScript.library != nil {
            GeometryReader { box in
                Clawd(chat: chat, doing: doing.isEmpty ? Self.idle : doing, boxWidth: box.size.width)
                    .id(chat)
                    .frame(width: box.size.width, height: 0, alignment: .bottomTrailing)
            }
            .frame(height: 0)
        }
    }

    /// Until the Mac says something: a new chat, or a saved one that nobody has opened there.
    private static let idle: JSONObject = ["act": "idle", "task": NSNull(), "computer": 0, "helpers": [Int](), "born": 0, "cut": [JSONObject](), "mail": [JSONObject]()]
}

private struct Clawd: View {
    let chat: String
    let doing: JSONObject
    let boxWidth: CGFloat
    @StateObject private var stage = ClawdStage()
    @AppStorage(ClawdSettings.isShownKey) private var isShown = true
    @AppStorage(ClawdSettings.outfitKey) private var outfit = ""
    @State private var showsWardrobe = false
    @Environment(\.displayScale) private var scale
    @Environment(\.scenePhase) private var phase
    @Environment(\.accessibilityReduceMotion) private var isStill

    private var unit: CGFloat { ClawdDrawing.unit(scale: scale) }
    private var room: Int { ClawdStage.room(in: boxWidth / unit) }

    var body: some View {
        ClawdDrawing(stage: stage, unit: unit)
            .onTapGesture { stage.click(CGPoint(x: $0.x / unit, y: $0.y / unit), isStill: isStill) }
            .contextMenu {
                Button("Guardaroba…", systemImage: "tshirt") { showsWardrobe = true }
                Button("Nascondi Clawd", systemImage: "eye.slash") { isShown = false }
            }
            .sheet(isPresented: $showsWardrobe) {
                NavigationStack {
                    ClawdWardrobeView().toolbar {
                        ToolbarItem(placement: .confirmationAction) { Button("Fine") { showsWardrobe = false } }
                    }
                }
            }
            .accessibilityHidden(true) // the chat already says all this in words, and the wardrobe is in the settings too
            .onChange(of: doing as NSDictionary) { stage.hear(doing) }
            .onChange(of: outfit) { stage.wear(outfit) }
            .onChange(of: room) { stage.resize(room: room, isStill: isStill) }
            .onAppear { stage.start(chat: chat, doing: doing, outfit: outfit, room: room) }
            .task(id: phase == .background) {
                while phase != .background, !Task.isCancelled {
                    stage.next(isWatched: true, isStill: isStill)
                    try? await Task.sleep(for: ClawdStage.frame)
                }
            }
    }
}
