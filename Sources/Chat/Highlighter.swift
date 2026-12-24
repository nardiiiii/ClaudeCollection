import AppKit
import SwiftUI

enum CodeLanguage: String, CaseIterable, Sendable {
    case swift, python, javascript, typescript, html, css, json, yaml, markdown, shell, sql, go, rust, java, kotlin, c, cpp, csharp, php, ruby

    private static let names: [String: CodeLanguage] = [
        "swift": .swift,
        "python": .python, "py": .python, "python3": .python,
        "javascript": .javascript, "js": .javascript, "jsx": .javascript, "mjs": .javascript, "cjs": .javascript, "node": .javascript,
        "typescript": .typescript, "ts": .typescript, "tsx": .typescript,
        "html": .html, "htm": .html,
        "css": .css,
        "json": .json,
        "yaml": .yaml, "yml": .yaml,
        "markdown": .markdown, "md": .markdown,
        "shell": .shell, "sh": .shell, "bash": .shell, "zsh": .shell,
        "sql": .sql,
        "go": .go, "golang": .go,
        "rust": .rust, "rs": .rust,
        "java": .java,
        "kotlin": .kotlin, "kt": .kotlin, "kts": .kotlin,
        "c": .c, "h": .c,
        "cpp": .cpp, "c++": .cpp, "cc": .cpp, "cxx": .cpp, "hpp": .cpp, "hh": .cpp, "hxx": .cpp,
        "csharp": .csharp, "c#": .csharp, "cs": .csharp,
        "php": .php,
        "ruby": .ruby, "rb": .ruby,
    ]

    /// From a Markdown fence label such as "ts", "bash", "c++", "py". Nil if unknown.
    init?(label: String) {
        let key = label.lowercased().split(whereSeparator: \.isWhitespace).first.map(String.init) ?? ""
        guard let language = Self.names[key] else { return nil }
        self = language
    }

    /// From a file name or path extension. Nil if unknown.
    init?(path: String) {
        let name = (path as NSString).lastPathComponent.lowercased()
        if [".zshrc", ".zprofile", ".zshenv", ".bashrc", ".bash_profile", ".profile"].contains(name) {
            self = .shell
            return
        }
        guard name.contains("."), let ext = name.split(separator: ".").last,
              let language = Self.names[String(ext)] else { return nil }
        self = language
    }
}

enum CodeTokenKind: Sendable { case keyword, string, comment, number }

struct CodeToken: Equatable, Sendable {
    var range: Range<Int>
    var kind: CodeTokenKind
}

enum Highlighter {
    /// Longer texts stay plain: coloring them would cost more than it adds.
    private static let maxUnits = 100_000

    // NSCache is thread-safe; the callers may run on any thread.
    nonisolated(unsafe) private static let attributedCache: NSCache<NSString, AttributedEntry> = makeCache()
    nonisolated(unsafe) private static let linesCache: NSCache<NSString, LinesEntry> = makeCache()
    private static let colors: [CodeTokenKind: Color] = Dictionary(uniqueKeysWithValues: [
        CodeTokenKind.keyword, .string, .comment, .number,
    ].map { ($0, Color(nsColor: dynamicColor($0))) })

    static func tokens(_ code: String, language: CodeLanguage) -> [CodeToken] {
        tokens(units: Array(code.utf16), language: language)
    }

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

    static func tokens(units c: [UInt16], language: CodeLanguage) -> [CodeToken] {
        var scanner = Scanner(c, syntaxes[language] ?? Syntax())
        switch language {
        case .html: return scanner.html()
        case .css: return scanner.css()
        case .markdown: return scanner.markdown()
        case .json: return scanner.json()
        default: return scanner.run()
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

    private static let syntaxes: [CodeLanguage: Syntax] = [
        .swift: Syntax(keywords: words("associatedtype class deinit enum extension fileprivate func import init inout internal let open operator private precedencegroup protocol public rethrows static struct subscript typealias var break case catch continue default defer do else fallthrough for guard if in repeat return throw where while as false is nil self Self super throws true try Any async await actor some any"),
                       lineComments: [utf("//")], block: (utf("/*"), utf("*/"), true),
                       quotes: [quote("\"\"\"", multi: true), quote("\"")]),
        .python: Syntax(keywords: words("and as assert async await break class continue def del elif else except finally for from global if import in is lambda nonlocal not or pass raise return try while with yield False None True self"),
                        hash: .always,
                        quotes: [quote("\"\"\"", multi: true), quote("'''", multi: true), quote("\""), quote("'")]),
        .javascript: Syntax(keywords: words(javascriptWords), lineComments: [utf("//")], block: (utf("/*"), utf("*/"), false),
                            quotes: [quote("\""), quote("'"), quote("`", multi: true)]),
        .typescript: Syntax(keywords: words(javascriptWords + " abstract as declare enum implements interface keyof namespace private protected public readonly type unknown never any string number boolean symbol bigint object infer satisfies"),
                            lineComments: [utf("//")], block: (utf("/*"), utf("*/"), false),
                            quotes: [quote("\""), quote("'"), quote("`", multi: true)]),
        .json: Syntax(keywords: words("true false null")),
        .yaml: Syntax(keywords: words("true false null"), caseInsensitive: true, hash: .afterSpace,
                      quotes: [quote("\""), quote("'", .doubled)], yaml: true),
        .shell: Syntax(keywords: words("if then else elif fi for while until do done case esac function in select return local export source alias unset readonly exit break continue true false"),
                       hash: .afterSpace, quotes: [quote("\""), quote("'", .none)]),
        .sql: Syntax(keywords: words("select from where insert into values update set delete create table alter drop index join left right inner outer full cross on as and or not null is in like between order by group having limit offset union all distinct primary key foreign references default case when then else end exists true false begin commit rollback with returning count sum avg min max"),
                     caseInsensitive: true, lineComments: [utf("--")], block: (utf("/*"), utf("*/"), false),
                     quotes: [quote("'", .doubled), quote("\"", .doubled)]),
        .go: Syntax(keywords: words("break case chan const continue default defer else fallthrough for func go goto if import interface map package range return select struct switch type var nil true false iota"),
                    lineComments: [utf("//")], block: (utf("/*"), utf("*/"), false),
                    quotes: [quote("\""), quote("'"), quote("`", .none, multi: true)]),
        .rust: Syntax(keywords: words("as async await break const continue crate dyn else enum extern false fn for if impl in let loop match mod move mut pub ref return self Self static struct super trait true type unsafe use where while"),
                      lineComments: [utf("//")], block: (utf("/*"), utf("*/"), true), quotes: [quote("\"")]),
        .java: Syntax(keywords: words("abstract assert boolean break byte case catch char class const continue default do double else enum extends final finally float for goto if implements import instanceof int interface long native new package private protected public return short static strictfp super switch synchronized this throw throws transient try void volatile while true false null var record yield"),
                      lineComments: [utf("//")], block: (utf("/*"), utf("*/"), false),
                      quotes: [quote("\"\"\"", multi: true), quote("\""), quote("'")]),
        .kotlin: Syntax(keywords: words("as break class continue do else false for fun if in interface is null object package return super this throw true try typealias val var when while by catch constructor data companion override private protected public internal abstract open sealed suspend get set init import"),
                        lineComments: [utf("//")], block: (utf("/*"), utf("*/"), true),
                        quotes: [quote("\"\"\"", multi: true), quote("\""), quote("'")]),
        .c: cStyle("auto break case char const continue default do double else enum extern float for goto if inline int long register restrict return short signed sizeof static struct switch typedef union unsigned void volatile while bool true false NULL"),
        .cpp: cStyle("auto break case char const continue default do double else enum extern float for goto if inline int long register restrict return short signed sizeof static struct switch typedef union unsigned void volatile while bool true false NULL alignas alignof and asm catch class constexpr const_cast decltype delete dynamic_cast explicit export friend mutable namespace new noexcept not nullptr operator or private protected public reinterpret_cast static_assert static_cast template this throw try typeid typename using virtual xor override final concept requires"),
        .csharp: cStyle("abstract as base bool break byte case catch char checked class const continue decimal default delegate do double else enum event explicit extern false finally fixed float for foreach goto if implicit in int interface internal is lock long namespace new null object operator out override params private protected public readonly ref return sbyte sealed short sizeof stackalloc static string struct switch this throw true try typeof uint ulong unchecked unsafe ushort using virtual void volatile while async await var record yield"),
        .php: Syntax(keywords: words("abstract and array as break callable case catch class clone const continue declare default do echo else elseif empty enddeclare endfor endforeach endif endswitch endwhile extends final finally fn for foreach function global goto if implements include include_once instanceof insteadof interface isset list match namespace new or print private protected public require require_once return static switch throw trait try unset use var while xor yield true false null self parent"),
                     lineComments: [utf("//")], hash: .always, block: (utf("/*"), utf("*/"), false),
                     quotes: [quote("\""), quote("'")]),
        .ruby: Syntax(keywords: words("alias and begin break case class def do else elsif end ensure false for if in module next nil not or redo rescue retry return self super then true undef unless until when while yield attr_accessor attr_reader require include private"),
                      hash: .always, quotes: [quote("\""), quote("'")]),
    ]

    private static let javascriptWords = "async await break case catch class const continue debugger default delete do else export extends finally for from function if import in instanceof let new of return super switch this throw try typeof var void while with yield true false null undefined"

    private static func cStyle(_ keywords: String) -> Syntax {
        Syntax(keywords: words(keywords), lineComments: [utf("//")], block: (utf("/*"), utf("*/"), false),
               quotes: [quote("\""), quote("'")], directives: true)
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

private enum HashComment: Sendable { case none, always, afterSpace }
private enum Escape: Sendable { case none, backslash, doubled }

private struct Quote: Sendable {
    let open: [UInt16]
    var escape: Escape
    var multiline: Bool

    init(_ open: [UInt16], _ escape: Escape = .backslash, multiline: Bool = false) {
        self.open = open
        self.escape = escape
        self.multiline = multiline
    }
}

private struct Syntax: Sendable {
    var keywords: Set<String> = []
    var caseInsensitive = false
    var lineComments: [[UInt16]] = []
    var hash = HashComment.none
    var block: (open: [UInt16], close: [UInt16], nested: Bool)?
    var quotes: [Quote] = []
    /// A `#` at the start of a line is a preprocessor directive whose word is a keyword.
    var directives = false
    /// YAML: a word followed by a colon is a key, and quotes open a string only at the start of a value.
    var yaml = false
}

private func utf(_ text: String) -> [UInt16] { Array(text.utf16) }

private func words(_ text: String) -> Set<String> { Set(text.split(separator: " ").map(String.init)) }

private func quote(_ text: String, _ escape: Escape = .backslash, multi: Bool = false) -> Quote {
    Quote(utf(text), escape, multiline: multi)
}

/// One pass over UTF-16 units. Each position starts at most one token, so the cost is linear.
private struct Scanner {
    let c: [UInt16]
    let s: Syntax
    var out: [CodeToken] = []

    init(_ c: [UInt16], _ s: Syntax) {
        self.c = c
        self.s = s
    }

    mutating func emit(_ kind: CodeTokenKind, _ from: Int, _ to: Int) {
        if to > from { out.append(CodeToken(range: from..<to, kind: kind)) }
    }

    func at(_ p: [UInt16], _ j: Int) -> Bool {
        j >= 0 && j + p.count <= c.count && p.indices.allSatisfy { c[j + $0] == p[$0] }
    }

    func isSpace(_ u: UInt16) -> Bool { u == 32 || u == 9 || u == 10 || u == 13 }
    func isDigit(_ u: UInt16) -> Bool { u >= 48 && u <= 57 }
    func isWord(_ u: UInt16) -> Bool {
        u == 95 || isDigit(u) || (u >= 65 && u <= 90) || (u >= 97 && u <= 122) || u >= 128
    }
    func isWordStart(_ u: UInt16) -> Bool { isWord(u) && !isDigit(u) }

    func wordEnd(_ j: Int) -> Int {
        var k = j
        while k < c.count && isWord(c[k]) { k += 1 }
        return k
    }

    func lineEnd(_ j: Int) -> Int {
        var k = j
        while k < c.count && c[k] != 10 { k += 1 }
        return k
    }

    func findClose(_ j: Int, _ close: [UInt16]) -> Int {
        var k = j
        while k < c.count {
            if at(close, k) { return k + close.count }
            k += 1
        }
        return c.count
    }

    func startsLine(_ j: Int) -> Bool {
        var k = j - 1
        while k >= 0 && (c[k] == 32 || c[k] == 9) { k -= 1 }
        return k < 0 || c[k] == 10
    }

    /// Decimal, hex (`0x`), fraction, exponent, underscores and suffixes such as `f`, `L` or `px`.
    func numberEnd(_ j: Int) -> Int {
        let hex = j + 1 < c.count && c[j] == 48 && (c[j + 1] == 120 || c[j + 1] == 88)
        var k = hex ? j + 2 : j
        while k < c.count {
            let u = c[k]
            if isWord(u) {
                k += 1
            } else if !hex && u == 46 && k + 1 < c.count && isDigit(c[k + 1]) {
                k += 1
            } else if !hex && (u == 43 || u == 45) && (c[k - 1] == 101 || c[k - 1] == 69) && k + 1 < c.count && isDigit(c[k + 1]) {
                k += 1
            } else {
                break
            }
        }
        return k
    }

    /// Ends before the newline of a single-line string, at the end of the text if never closed.
    func stringEnd(_ j: Int, _ q: Quote) -> Int {
        var k = j + q.open.count
        while k < c.count {
            if !q.multiline && c[k] == 10 { return k }
            if q.escape == .backslash && c[k] == 92 {
                let skipsNewline = !q.multiline && k + 1 < c.count && c[k + 1] == 10
                k += skipsNewline ? 1 : 2
                continue
            }
            if at(q.open, k) {
                if q.escape == .doubled && at(q.open, k + q.open.count) {
                    k += 2 * q.open.count
                    continue
                }
                return k + q.open.count
            }
            k += 1
        }
        return c.count
    }

    func commentEnd(_ i: Int) -> Int? {
        for line in s.lineComments where at(line, i) { return lineEnd(i) }
        if let block = s.block, at(block.open, i) {
            var k = i + block.open.count
            var depth = 1
            while k < c.count {
                if block.nested && at(block.open, k) {
                    depth += 1
                    k += block.open.count
                } else if at(block.close, k) {
                    depth -= 1
                    k += block.close.count
                    if depth == 0 { return k }
                } else {
                    k += 1
                }
            }
            return c.count
        }
        if c[i] == 35 {
            switch s.hash {
            case .none: break
            case .always: return lineEnd(i)
            case .afterSpace: if i == 0 || isSpace(c[i - 1]) { return lineEnd(i) }
            }
        }
        return nil
    }

    func valueStart(_ i: Int) -> Bool {
        var k = i - 1
        while k >= 0 && (c[k] == 32 || c[k] == 9) { k -= 1 }
        return k < 0 || [10, 58, 45, 91, 123, 44].contains(c[k])   // line start, ':', '-', '[', '{', ','
    }

    func isKeyword(_ i: Int, _ e: Int) -> Bool {
        if s.yaml && e < c.count && c[e] == 58 && (e + 1 == c.count || isSpace(c[e + 1])) { return true }
        let previous = i > 0 ? c[i - 1] : 32
        if previous == 46 || previous == 36 { return false }   // member access or PHP/shell variable
        let word = String(decoding: c[i..<e], as: UTF16.self)
        return s.keywords.contains(s.caseInsensitive ? word.lowercased() : word)
    }

    mutating func run() -> [CodeToken] {
        var i = 0
        while i < c.count {
            let u = c[i]
            if let end = commentEnd(i) {
                emit(.comment, i, end)
                i = end
                continue
            }
            if let q = s.quotes.first(where: { at($0.open, i) }), !s.yaml || valueStart(i) {
                let end = stringEnd(i, q)
                emit(.string, i, end)
                i = end
                continue
            }
            if s.directives && u == 35 && startsLine(i) {
                var k = i + 1
                while k < c.count && (c[k] == 32 || c[k] == 9) { k += 1 }
                let end = wordEnd(k)
                emit(.keyword, k, end)
                i = max(end, i + 1)
                continue
            }
            if isDigit(u) {
                let end = numberEnd(i)
                emit(.number, i, end)
                i = end
                continue
            }
            if isWordStart(u) {
                let end = wordEnd(i)
                if isKeyword(i, end) { emit(.keyword, i, end) }
                i = end
                continue
            }
            i += 1
        }
        return out
    }

    mutating func html() -> [CodeToken] {
        var i = 0
        var inTag = false
        while i < c.count {
            if c[i] == 60 && at(utf("<!--"), i) {
                let end = findClose(i + 4, utf("-->"))
                emit(.comment, i, end)
                i = end
                continue
            }
            if !inTag {
                if c[i] == 60 {
                    var k = i + 1
                    if k < c.count && c[k] == 47 { k += 1 }
                    if k < c.count && isWordStart(c[k]) {
                        let end = wordEnd(k)
                        emit(.keyword, k, end)
                        i = end
                        inTag = true
                        continue
                    }
                }
                i += 1
            } else if c[i] == 62 {
                inTag = false
                i += 1
            } else if c[i] == 34 || c[i] == 39 {
                let end = stringEnd(i, Quote([c[i]], .none, multiline: true))
                emit(.string, i, end)
                i = end
            } else {
                i += 1
            }
        }
        return out
    }

    mutating func css() -> [CodeToken] {
        var i = 0
        var depth = 0
        while i < c.count {
            let u = c[i]
            if at(utf("/*"), i) {
                let end = findClose(i + 2, utf("*/"))
                emit(.comment, i, end)
                i = end
                continue
            }
            if u == 34 || u == 39 {
                let end = stringEnd(i, Quote([u]))
                emit(.string, i, end)
                i = end
                continue
            }
            if u == 123 { depth += 1 } else if u == 125 { depth = max(depth - 1, 0) }
            if u == 64, i + 1 < c.count, isWordStart(c[i + 1]) {
                let end = wordEnd(i + 1)
                emit(.keyword, i, end)
                i = end
                continue
            }
            if depth > 0 && isWordStart(u) {
                let end = wordEnd(i)
                var k = end
                while k < c.count && (c[k] == 32 || c[k] == 9) { k += 1 }
                if k < c.count && c[k] == 58 { emit(.keyword, i, end) }
                i = end
                continue
            }
            if isDigit(u) || (u == 46 && i + 1 < c.count && isDigit(c[i + 1])) {
                var k = i
                while k < c.count && (isWord(c[k]) || c[k] == 37 || (c[k] == 46 && k + 1 < c.count && isDigit(c[k + 1]))) {
                    k += 1
                }
                emit(.number, i, k)
                i = k
                continue
            }
            i += 1
        }
        return out
    }

    mutating func markdown() -> [CodeToken] {
        var fence = false
        var lineStart = 0
        while lineStart <= c.count {
            let end = lineEnd(lineStart)
            var k = lineStart
            while k < end && (c[k] == 32 || c[k] == 9) { k += 1 }
            if at(utf("```"), k) || at(utf("~~~"), k) {
                emit(.keyword, lineStart, end)
                fence.toggle()
            } else if !fence && isHeading(k, end) {
                emit(.keyword, lineStart, end)
            } else if !fence {
                inlineCode(lineStart, end)
            }
            lineStart = end + 1
        }
        return out
    }

    func isHeading(_ k: Int, _ end: Int) -> Bool {
        var h = k
        while h < end && c[h] == 35 { h += 1 }
        return h > k && h - k <= 6 && (h == end || c[h] == 32)
    }

    /// Backtick code on one line; an opener with no closer ends the line's search.
    mutating func inlineCode(_ from: Int, _ end: Int) {
        var j = from
        while j < end {
            guard c[j] == 96 else {
                j += 1
                continue
            }
            var run = 0
            while j + run < end && c[j + run] == 96 { run += 1 }
            var q = j + run
            var close: Int?
            while q < end && close == nil {
                if c[q] == 96 {
                    var r = 0
                    while q + r < end && c[q + r] == 96 { r += 1 }
                    if r == run { close = q + r }
                    q += r
                } else {
                    q += 1
                }
            }
            guard let closeEnd = close else { return }
            emit(.string, j, closeEnd)
            j = closeEnd
        }
    }

    mutating func json() -> [CodeToken] {
        var i = 0
        while i < c.count {
            let u = c[i]
            if u == 34 {
                let end = stringEnd(i, Quote([34]))
                var k = end
                while k < c.count && isSpace(c[k]) { k += 1 }
                emit(k < c.count && c[k] == 58 ? .keyword : .string, i, end)
                i = end
            } else if isWordStart(u) {
                let end = wordEnd(i)
                if isKeyword(i, end) { emit(.keyword, i, end) }
                i = end
            } else if isDigit(u) || (u == 45 && i + 1 < c.count && isDigit(c[i + 1])) {
                let end = numberEnd(u == 45 ? i + 1 : i)
                emit(.number, i, end)
                i = end
            } else {
                i += 1
            }
        }
        return out
    }
}
