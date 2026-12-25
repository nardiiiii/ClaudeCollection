import SwiftUI
import Testing
@testable import ClaudeCollection

@Suite struct HighlighterTests {
    private func tokenTexts(_ code: String, _ language: CodeLanguage) -> [String] {
        let units = Array(code.utf16)
        return Highlighter.tokens(code, language: language).map {
            "\($0.kind):" + String(decoding: units[$0.range], as: UTF16.self)
        }
    }

    @Test func keywordInsideStringOrCommentIsNotColored() {
        #expect(tokenTexts(#"let s = "if while" // func"#, .swift) == ["keyword:let", #"string:"if while""#, "comment:// func"])
    }

    @Test func multiLineCommentKeepsItsColorOnEachLine() {
        let split = Highlighter.lines("/* a\nb */ x", language: .c)
        #expect(split.count == 2)
        guard split.count == 2 else { return }
        let colored = split[1].runs.compactMap { run -> String? in
            run.foregroundColor == nil ? nil : String(split[1][run.range].characters)
        }
        #expect(colored == ["b */"])
    }

    @Test(arguments: CodeLanguage.allCases)
    func copiedTextIsTheOriginalForEveryLanguage(language: CodeLanguage) {
        let code = "let s = \"😀 e\u{301} \\\"if\n/* open // # -- <!-- ``` '''\nif\t\r\n`x` 0x1F"
        #expect(String(Highlighter.attributed(code, language: language).characters) == code)
        #expect(Highlighter.lines(code, language: language).map { String($0.characters) }.joined(separator: "\n") == code)
    }

    @Test func unknownLanguageShowsPlainText() {
        let plain = Highlighter.attributed("let x = 1 // note", language: nil)
        #expect(plain.runs.allSatisfy { $0.foregroundColor == nil })
    }
}
