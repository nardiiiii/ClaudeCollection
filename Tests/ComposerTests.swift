import Foundation
import Testing
@testable import ClaudeCollection

@Suite struct ComposerTests {
    private let commands: [SlashCommand] = [
        SlashCommand(name: "help", description: "Mostra l'aiuto", origin: "integrato"),
        SlashCommand(name: "plugin:skill", description: "Skill di prova", origin: "plugin"),
        SlashCommand(name: "compact", description: "Riassume la conversazione; plan di lavoro", origin: "integrato"),
        SlashCommand(name: "speckit-plan", description: "Create plan", argumentHint: "[argomenti]", origin: "progetto"),
        SlashCommand(name: "plan", description: "Entra in modalità piano", origin: "integrato"),
        SlashCommand(name: "review", description: "Revisiona le modifiche", aliases: ["rev"], origin: "integrato", isTerminalOnly: true),
    ]

    @Test func draftIsRestoredAfterBrowsingBackDown() {
        var h = PromptHistory()
        let prompts = ["uno", "due"]
        #expect(h.older(in: prompts, draft: "bozza") == "due")
        #expect(h.older(in: prompts, draft: "ignored") == "uno")
        #expect(h.newer(in: prompts) == "due")
        #expect(h.newer(in: prompts) == "bozza")
        #expect(!h.isBrowsing)
    }

    @Test func consecutiveRepeatsAreShownOnce() {
        var h = PromptHistory()
        let prompts = ["uno", "due", "due", "tre"]
        var shown: [String] = []
        while let p = h.older(in: prompts, draft: "") { shown.append(p) }
        #expect(shown == ["tre", "due", "uno"])
    }

    @Test func olderPageLoadedWhileBrowsingDoesNotMoveThePosition() {
        var h = PromptHistory()
        #expect(h.older(in: ["c", "b"], draft: "") == "b")
        #expect(h.older(in: ["c", "b"], draft: "") == "c")
        // The page before is loaded in front; browsing goes on from where it was.
        let all = ["a", "c", "b"]
        #expect(h.older(in: all, draft: "") == "a")
        #expect(h.newer(in: all) == "c")
    }

    @Test(arguments: ["guarda qui", "/review con calma", ""])
    func attachmentsComeBackFromTheMessage(text: String) {
        let files = ["/tmp/Schermata è 1.png", "/tmp/note.md"].map { URL(fileURLWithPath: $0) }
        let message = MessageAttachments.compose(text: text, files: files)
        #expect(MessageAttachments.split(message).text == text)
        #expect(MessageAttachments.split(message).files.map(\.path) == files.map(\.path))
        #expect(!text.hasPrefix("/") || message.hasPrefix("/review con calma @"))
    }

    @Test(arguments: ["apri @\"/tmp/a.md\" e dimmi", "ha detto \"/tmp/a.md\"", "mail@\"/tmp/a.md\""])
    func whatTheUserWroteIsNotTakenForAnAttachment(message: String) {
        #expect(MessageAttachments.split(message).text == message)
        #expect(MessageAttachments.split(message).files.isEmpty)
    }

    @Test func resultsRankExactNameThenPrefixThenSegmentThenDescription() {
        #expect(SlashSearch.results(commands, query: "plan").map(\.name) == ["plan", "speckit-plan", "compact"])
    }

    @Test func aliasFindsTheCommand() {
        #expect(SlashSearch.results(commands, query: "rev").map(\.name) == ["review"])
    }

    @Test func listOpensOnlyForACommandNameInTheFirstWord() {
        #expect(SlashSearch.query(in: "/pl", cursor: 3) == "pl")
        #expect(SlashSearch.query(in: "/tmp/x", cursor: 3) == nil)
        #expect(SlashSearch.query(in: "guarda /tmp", cursor: 11) == nil)
    }

    @Test func exactMatchNeedsTheWholeNameOrAliasAsFirstWord() {
        #expect(SlashSearch.exactMatch(commands, in: "/pla") == nil)
        #expect(SlashSearch.exactMatch(commands, in: "/plan")?.name == "plan")
        #expect(SlashSearch.exactMatch(commands, in: "/rev extra")?.name == "review")
    }
}
