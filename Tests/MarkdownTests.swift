import Foundation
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

    @Test func recognizesPicturesFormulasAndBoxes() {
        let blocks = MarkdownBlock.parse("""
        Prima ![alt](a/b.png) dopo

        $$
        \\frac{a_1}{b_1}
        $$

        - [x] fatto
        - [ ] da fare
        """)
        #expect(blocks.map(\.kind) == [
            .paragraph, .image(URL(string: "a/b.png")!), .paragraph, .formula("\\frac{a_1}{b_1}"),
            .listItem(marker: MarkdownBlock.checked, depth: 0), .listItem(marker: MarkdownBlock.unchecked, depth: 0),
        ])
        #expect(blocks.last.map { String($0.text.characters) } == "da fare")
    }

    @Test(arguments: [
        ("costa $5 e poi $10", []), ("$HOME/bin:$PATH", []), ("`$x_1$` e ``$y^2$``", []), ("```sh\necho $a_b$\n```\n", []),
        ("vale $x_1$ e \\(y^2\\)", ["x_1", "y^2"]), ("$$a$$ poi `$b_1$` poi $c^2$.", ["a", "c^2"]),
    ]) func formulasAreNotMoneyVariablesOrCode(source: String, formulas: [String]) {
        #expect(MathText.extract(source).formulas == formulas)
    }
}
