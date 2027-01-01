import Foundation
import Testing
@testable import ClaudeCollection

/// The bundle is made for other hosts: here it must live with what JavaScriptCore offers.
@MainActor
@Suite struct ClawdScriptTests {
    @Test func drawsWhatTheChatIsDoing() {
        let stage = ClawdStage()
        stage.start(chat: UUID().uuidString, doing: ClawdDoing().json, outfit: "", room: 1)
        stage.next(isWatched: true, isStill: true)
        let idle = stage.pieces
        #expect(!idle.isEmpty)
        stage.hear(ClawdDoing(act: "code", task: "code", helpers: [0], born: 1).json)
        for _ in 0..<200 { stage.next(isWatched: true, isStill: true) }
        #expect(stage.pieces.count > idle.count)
    }

    @Test func anOutfitComesBackFromItsText() throws {
        let start = try #require(ClawdScript.wardrobe(outfit: "", favorites: "", tab: .crews, who: 0, part: .everyone))
        let pirates = try #require(start.cards.first { $0.id == "pirates" })
        let worn = try #require(ClawdScript.wardrobe(outfit: pirates.outfit, favorites: "non valido", tab: .hat, who: 0, part: .everyone))
        #expect(worn.cards.filter(\.isOn).map(\.id) == ["hat-pirate"] && !worn.isSaved)
        let saved = ClawdScript.wardrobe(outfit: pirates.outfit, favorites: worn.toggled, tab: .favourites, who: 0, part: .everyone)
        #expect(saved?.cards.count == 1 && saved?.isSaved == true)
    }
}
