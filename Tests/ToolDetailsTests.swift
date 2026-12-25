import Testing
@testable import ClaudeCollection

@Suite struct ToolDetailsTests {
    /// The open list must be the current one, not one that was refused.
    @Test func latestChecklistIgnoresFailuresAndOtherActions() {
        func item(_ id: String, _ name: String, _ outcome: ToolCall.Outcome) -> ChatItem {
            var t = ToolCall(id: id, name: name, input: ["todos": [["content": "a", "status": "pending"]]])
            t.outcome = outcome
            return ChatItem(id: id, content: .tool(t))
        }
        let items = [item("a", "TodoWrite", .succeeded), item("b", "TodoWrite", .succeeded), item("c", "TodoWrite", .denied), item("d", "Bash", .succeeded)]
        #expect(items.latestChecklistID == "b")
    }

    @Test func longTextIsCutAtTheEndOfALineAndSaysSo() {
        let short = TextPanel.clipped("a\r\nb\n")
        #expect(short.text == "a\r\nb" && !short.isCut)
        let long = TextPanel.clipped(String(repeating: "123456789\n", count: 3_000))
        #expect(long.isCut && long.text.hasSuffix("\n123456789"))
    }
}
