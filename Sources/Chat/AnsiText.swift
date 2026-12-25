import SwiftUI

/// Shows terminal output with ANSI escape sequences as styled text. Works on unicode scalars: "\r\n" is one Character.
enum AnsiText {
    /// True when the text holds escape sequences or carriage returns worth interpreting.
    static func hasCodes(_ text: String) -> Bool {
        var previous: Unicode.Scalar = " "
        for scalar in text.unicodeScalars {
            if scalar == "\u{1B}" || (previous == "\r" && scalar != "\n" && scalar != "\r") { return true }
            previous = scalar
        }
        return false
    }

    static func attributed(_ text: String) -> AttributedString {
        var output = Output()
        output.feed(Array(text.unicodeScalars))
        output.flush()
        var result = AttributedString()
        for run in output.runs { result += attributedRun(run) }
        return result
    }

    private struct Style {
        var fg: Color?
        var bg: Color?
        var bold = false
        var dim = false
        var italic = false
        var underline = false
        var strikethrough = false
    }

    private struct Run {
        let text: String
        let style: Style
    }

    private struct Output {
        var runs: [Run] = []
        var pending = ""
        var style = Style()
        /// Index in `runs` where the current line starts.
        var lineStart = 0

        mutating func feed(_ scalars: [Unicode.Scalar]) {
            var i = 0
            while i < scalars.count {
                let scalar = scalars[i]
                switch scalar {
                case "\u{1B}": i = escape(scalars, at: i)
                case "\n":
                    newline()
                    i += 1
                case "\r":
                    // A "\r" before "\n" is part of the newline; one at the end of the text rewrites nothing.
                    // Terminals may repeat it.
                    while i < scalars.count, scalars[i] == "\r" { i += 1 }
                    if i < scalars.count, scalars[i] != "\n" { carriageReturn() }
                default:
                    pending.unicodeScalars.append(scalar)
                    i += 1
                }
            }
        }

        /// Handles the sequence starting at `start` and returns the index after it.
        mutating func escape(_ scalars: [Unicode.Scalar], at start: Int) -> Int {
            guard start + 1 < scalars.count else { return scalars.count }
            switch scalars[start + 1] {
            case "[":
                var end = start + 2
                while end < scalars.count, (0x20...0x3F).contains(scalars[end].value) { end += 1 }
                guard end < scalars.count, (0x40...0x7E).contains(scalars[end].value) else { return end }
                if scalars[end] == "m" {
                    var params = ""
                    params.unicodeScalars.append(contentsOf: scalars[(start + 2)..<end])
                    applySGR(params)
                }
                return end + 1
            case "]":
                // OSC 8 hyperlinks: the visible text sits outside the sequence, so dropping it keeps the text.
                var end = start + 2
                while end < scalars.count {
                    if scalars[end] == "\u{07}" { return end + 1 }
                    if scalars[end] == "\u{1B}" { return min(end + 2, scalars.count) }
                    end += 1
                }
                return scalars.count
            default:
                // Control characters after a lone ESC are kept, so newlines survive.
                return start + (scalars[start + 1].value < 0x20 ? 1 : 2)
            }
        }

        mutating func applySGR(_ params: String) {
            flush()
            AnsiText.applyCodes(params, to: &style)
        }

        mutating func newline() {
            flush()
            runs.append(Run(text: "\n", style: Style()))
            lineStart = runs.count
        }

        mutating func carriageReturn() {
            flush()
            if runs.count > lineStart { runs.removeSubrange(lineStart...) }
        }

        mutating func flush() {
            guard !pending.isEmpty else { return }
            runs.append(Run(text: pending, style: style))
            pending = ""
        }
    }

    private static let base: [Color] = [.primary, .red, .green, .orange, .blue, .purple, .cyan, .primary]
    private static let bright: [Color] = [.secondary, .red, .green, .orange, .blue, .purple, .cyan, .primary]
    private static let cubeLevels = [0, 95, 135, 175, 215, 255]

    private static func applyCodes(_ params: String, to style: inout Style) {
        let codes = params.isEmpty ? [0] : params.split(separator: ";", omittingEmptySubsequences: false).map { Int($0) ?? 0 }
        var k = 0
        while k < codes.count {
            let code = codes[k]
            switch code {
            case 0: style = Style()
            case 1: style.bold = true
            case 2: style.dim = true
            case 3: style.italic = true
            case 4: style.underline = true
            case 9: style.strikethrough = true
            case 22: style.bold = false; style.dim = false
            case 23: style.italic = false
            case 24: style.underline = false
            case 29: style.strikethrough = false
            case 30...37: style.fg = base[code - 30]
            case 39: style.fg = nil
            case 40...47: style.bg = base[code - 40].opacity(0.25)
            case 49: style.bg = nil
            case 90...97: style.fg = bright[code - 90]
            case 100...107: style.bg = bright[code - 100].opacity(0.25)
            case 38, 48:
                let color: Color?
                if k + 2 < codes.count, codes[k + 1] == 5 {
                    color = color256(codes[k + 2])
                    k += 2
                } else if k + 4 < codes.count, codes[k + 1] == 2 {
                    color = rgb(codes[k + 2], codes[k + 3], codes[k + 4])
                    k += 4
                } else {
                    color = nil
                    k = codes.count
                }
                if let color {
                    if code == 38 { style.fg = color } else { style.bg = color }
                }
            default: break
            }
            k += 1
        }
    }

    private static func color256(_ index: Int) -> Color {
        let n = min(max(index, 0), 255)
        switch n {
        case 0..<8: return base[n]
        case 8..<16: return bright[n - 8]
        case 16..<232:
            let m = n - 16
            return rgb(cubeLevels[m / 36], cubeLevels[m / 6 % 6], cubeLevels[m % 6])
        default:
            let grey = 8 + 10 * (n - 232)
            return rgb(grey, grey, grey)
        }
    }

    private static func rgb(_ r: Int, _ g: Int, _ b: Int) -> Color {
        Color(red: Double(min(max(r, 0), 255)) / 255,
              green: Double(min(max(g, 0), 255)) / 255,
              blue: Double(min(max(b, 0), 255)) / 255)
    }

    private static func attributedRun(_ run: Run) -> AttributedString {
        var part = AttributedString(run.text)
        let style = run.style
        if let color = style.fg ?? (style.dim ? Color.secondary : nil) { part.foregroundColor = color }
        if let background = style.bg { part.backgroundColor = background }
        if style.underline { part.underlineStyle = .single }
        if style.strikethrough { part.strikethroughStyle = .single }
        var intent: InlinePresentationIntent = []
        if style.bold { intent.insert(.stronglyEmphasized) }
        if style.italic { intent.insert(.emphasized) }
        if !intent.isEmpty { part.inlinePresentationIntent = intent }
        return part
    }
}
