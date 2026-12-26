import AppKit
import SwiftUI

extension Highlighter {
    /// Longer texts stay plain: coloring them would cost more than it adds.
    private static let maxUnits = 100_000

    // NSCache is thread-safe; the callers may run on any thread.
    nonisolated(unsafe) private static let attributedCache: NSCache<NSString, AttributedEntry> = makeCache()
    nonisolated(unsafe) private static let linesCache: NSCache<NSString, LinesEntry> = makeCache()
    private static let colors: [CodeTokenKind: Color] = Dictionary(uniqueKeysWithValues: [
        CodeTokenKind.keyword, .string, .comment, .number,
    ].map { ($0, Color(nsColor: dynamicColor($0))) })

    static func attributed(_ code: String, language: CodeLanguage?) -> AttributedString {
        guard let language, code.utf16.count <= maxUnits else { return AttributedString(code) }
        let key = NSString(string: "\(language.rawValue)\n\(code)")
        if let hit = attributedCache.object(forKey: key) { return hit.value }
        let value = render(code, language, split: false)[0]
        attributedCache.setObject(AttributedEntry(value), forKey: key, cost: code.utf8.count * 4)
        return value
    }

    static func lines(_ code: String, language: CodeLanguage?) -> [AttributedString] {
        guard let language, code.utf16.count <= maxUnits else {
            return code.components(separatedBy: "\n").map { AttributedString($0) }
        }
        let key = NSString(string: "\(language.rawValue)\n\(code)")
        if let hit = linesCache.object(forKey: key) { return hit.value }
        let value = render(code, language, split: true)
        linesCache.setObject(LinesEntry(value), forKey: key, cost: code.utf8.count * 4)
        return value
    }

    static func color(_ kind: CodeTokenKind) -> Color { colors[kind] ?? .primary }

    /// The color of a token kind in one appearance; `dark` picks the dark variant.
    static func nsColor(_ kind: CodeTokenKind, dark: Bool) -> NSColor {
        let hex = dark ? darkHex(kind) : lightHex(kind)
        return NSColor(srgbRed: CGFloat((hex >> 16) & 0xFF) / 255,
                       green: CGFloat((hex >> 8) & 0xFF) / 255,
                       blue: CGFloat(hex & 0xFF) / 255, alpha: 1)
    }

    private static func dynamicColor(_ kind: CodeTokenKind) -> NSColor {
        NSColor(name: nil) { appearance in
            nsColor(kind, dark: appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua)
        }
    }

    private static func lightHex(_ kind: CodeTokenKind) -> UInt32 {
        switch kind {
        case .keyword: 0x9B1FA0
        case .string: 0x0B6B2E
        case .comment: 0x565D68
        case .number: 0x1E4FB8
        }
    }

    private static func darkHex(_ kind: CodeTokenKind) -> UInt32 {
        switch kind {
        case .keyword: 0xFF7AB8
        case .string: 0x9ED98A
        case .comment: 0x9AA2AD
        case .number: 0xF2B56B
        }
    }

    private static func render(_ code: String, _ language: CodeLanguage, split: Bool) -> [AttributedString] {
        let c = Array(code.utf16)
        var lines = [AttributedString()]
        for (range, kind) in spans(c.count, tokens(units: c, language: language)) {
            var start = range.lowerBound
            for k in range where split && c[k] == 10 {
                lines[lines.count - 1] += piece(c, start..<k, kind)
                lines.append(AttributedString())
                start = k + 1
            }
            lines[lines.count - 1] += piece(c, start..<range.upperBound, kind)
        }
        return lines
    }

    /// Tokens plus the plain gaps between them, covering the whole text.
    private static func spans(_ count: Int, _ tokens: [CodeToken]) -> [(Range<Int>, CodeTokenKind?)] {
        var out: [(Range<Int>, CodeTokenKind?)] = []
        var position = 0
        for token in tokens {
            if token.range.lowerBound > position { out.append((position..<token.range.lowerBound, nil)) }
            out.append((token.range, token.kind))
            position = token.range.upperBound
        }
        if position < count { out.append((position..<count, nil)) }
        return out
    }

    private static func piece(_ c: [UInt16], _ range: Range<Int>, _ kind: CodeTokenKind?) -> AttributedString {
        guard !range.isEmpty else { return AttributedString() }
        var text = AttributedString(String(decoding: c[range], as: UTF16.self))
        if let kind { text.foregroundColor = color(kind) }
        return text
    }

    private static func makeCache<T: AnyObject>() -> NSCache<NSString, T> {
        let cache = NSCache<NSString, T>()
        cache.totalCostLimit = 8_000_000
        return cache
    }

}

private final class AttributedEntry: NSObject {
    let value: AttributedString
    init(_ value: AttributedString) { self.value = value }
}

private final class LinesEntry: NSObject {
    let value: [AttributedString]
    init(_ value: [AttributedString]) { self.value = value }
}
