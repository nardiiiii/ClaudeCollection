import Foundation

/// Finds the formulas in a Markdown text before it is parsed: Markdown would eat their backslashes and underscores.
enum MathText {
    enum Piece { case text(AttributedString), formula(String) }

    // Private characters around the position of the formula in the list.
    private static let inline: Character = "\u{E000}", display: Character = "\u{E001}", end: Character = "\u{E002}"

    /// Code first, so what looks like a formula inside it is left alone. A single "$" is also money and shell variables:
    /// it counts only when it hugs its content and the closing one is not followed by a letter or a digit.
    private static let pattern = try! NSRegularExpression(pattern: #"""
    ^[ \t>]*(`{3,}|~{3,})[\s\S]*?(?:^[ \t>]*\1[`~]*[ \t]*$|\z)
    |(?<!`)(`+)(?!`)[\s\S]+?(?<!`)\2(?!`)
    |\$\$([\s\S]+?)\$\$
    |\\\[([\s\S]+?)\\\]
    |\\\(([^\n]+?)\\\)
    |(?<![\\$\w])\$(?![\s$])([^\n$`]+?)(?<![\s\\])\$(?![\w$])
    """#.replacingOccurrences(of: "\n", with: ""), options: [.anchorsMatchLines])

    static func extract(_ source: String) -> (text: String, formulas: [String]) {
        guard source.contains("$") || source.contains("\\(") || source.contains("\\[") else { return (source, []) }
        let whole = source as NSString
        var result = "", formulas: [String] = [], position = 0
        for m in pattern.matches(in: source, range: NSRange(location: 0, length: whole.length)) {
            guard let group = (3...6).first(where: { m.range(at: $0).location != NSNotFound }) else { continue }
            let formula = whole.substring(with: m.range(at: group)).trimmingCharacters(in: .whitespacesAndNewlines)
            guard !formula.isEmpty, group != 6 || isLikelyMath(formula) else { continue }
            result += whole.substring(with: NSRange(location: position, length: m.range.location - position))
            result += "\(group < 5 ? display : inline)\(formulas.count)\(end)"
            formulas.append(formula)
            position = m.range.location + m.range.length
        }
        return (result + whole.substring(from: position), formulas)
    }

    private static func isLikelyMath(_ text: String) -> Bool {
        text.contains { "\\^_={}+<>".contains($0) } || text.count <= 2 && text.allSatisfy(\.isLetter)
    }

    /// The formula of a paragraph that holds nothing else.
    static func onlyDisplay(_ text: AttributedString, formulas: [String]) -> String? {
        let s = String(text.characters).trimmingCharacters(in: .whitespacesAndNewlines)
        guard s.first == display, s.last == end, let i = Int(s.dropFirst().dropLast()), formulas.indices.contains(i) else { return nil }
        return formulas[i]
    }

    static func pieces(of text: AttributedString, formulas: [String]) -> [Piece] {
        var pieces: [Piece] = [], start = text.startIndex
        let characters = text.characters
        while let open = characters[start...].firstIndex(where: { $0 == inline || $0 == display }),
              let close = characters[open...].firstIndex(of: end) {
            if open > start { pieces.append(.text(AttributedString(text[start..<open]))) }
            if let i = Int(String(characters[characters.index(after: open)..<close])), formulas.indices.contains(i) { pieces.append(.formula(formulas[i])) }
            start = characters.index(after: close)
        }
        if start < text.endIndex { pieces.append(.text(AttributedString(text[start...]))) }
        return pieces
    }

    static func hasFormulas(_ text: AttributedString) -> Bool { text.characters.contains { $0 == inline || $0 == display } }
}
