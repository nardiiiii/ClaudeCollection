import Testing
@testable import ClaudeCollection

@Suite struct ShortcutsTests {
    @Test func choicesSurviveSaving() {
        var keys = ShortcutKeys(raw: "")
        keys.set(KeyCombo("=", [.command, .option]), for: .search)
        keys.set(nil, for: .git)
        let saved = ShortcutKeys(raw: keys.raw)
        #expect(saved[.search] == KeyCombo("=", [.command, .option]))
        #expect(saved[.git] == nil)
        #expect(saved[.newChat] == AppShortcut.newChat.standard)
    }

    @Test func sameKeysNeverRunTwoActions() {
        // ⌘N chosen for the search, as before an update that gives it to another action.
        let keys = ShortcutKeys(raw: "search=⌘N")
        #expect(keys[.search] == KeyCombo("n"))
        #expect(keys[.newChat] == nil)
        #expect(keys.problem(KeyCombo("n"), for: .newChat) != nil)
    }

    @Test func unusableTextFallsBackToTheStandardKeys() {
        for text in ["boh", "⌘Q", "N", "⇧⌘"] {
            #expect(ShortcutKeys(raw: "search=\(text)")[.search] == AppShortcut.search.standard)
        }
    }
}
