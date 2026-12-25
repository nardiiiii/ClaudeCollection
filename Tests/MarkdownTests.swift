import Testing
@testable import ClaudeCollection

@Suite struct MarkdownTests {
    @Test func splitsBlocks() {
        let blocks = MarkdownBlock.parse("""
        # Titolo

        Testo **forte**.

        - uno
          - dentro
        - due

        1. primo

        ```swift
        let a = 1
        ```

        > nota

        | A | B |
        |---|---|
        | 1 | 2 |
        """)
        #expect(blocks.map(\.kind) == [
            .heading(1), .paragraph, .listItem(marker: "•", depth: 0), .listItem(marker: "•", depth: 1), .listItem(marker: "•", depth: 0),
            .listItem(marker: "1.", depth: 0), .code("swift"), .quote, .table(columns: 2),
        ])
        #expect(blocks.last?.rows.map { $0.map { String($0.characters) } } == [["A", "B"], ["1", "2"]])
        #expect(blocks.map(\.id) == Array(0..<9))
    }
}
