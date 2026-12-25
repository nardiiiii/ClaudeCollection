import SwiftUI
import Testing
@testable import ClaudeCollection

@Suite struct AnsiTextTests {
    @Test(arguments: [
        ("a\r\nb", "a\nb"), ("a\r\r\nb", "a\nb"), ("10%\r100%\nfine\r", "100%\nfine"),
        ("\u{1B}[1;31mrosso\u{1B}[0m \u{1B}[2Kx", "rosso x"), ("\u{1B}]8;;https://a.it\u{1B}\\link\u{1B}]8;;\u{07}!", "link!"),
        ("\u{1B}[38;5mx\u{1B}[38;2;999;1m\u{1B}[", "x"),
    ]) func keepsOnlyWhatATerminalShows(source: String, shown: String) {
        #expect(String(AnsiText.attributed(source).characters) == shown)
    }

    @Test func colorsEndWhereTheyShould() {
        let runs = AnsiText.attributed("a\u{1B}[31mb\u{1B}[39mc").runs.map(\.foregroundColor)
        #expect(runs == [nil, .red, nil])
    }
}
