import SwiftUI

/// The steps of a to-do list written by Claude.
struct ChecklistView: View {
    let items: [ChecklistItem]

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            ForEach(items.indices, id: \.self) { i in
                row(items[i])
            }
        }
    }

    private func row(_ item: ChecklistItem) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Group {
                switch item.state {
                case .pending: Image(systemName: "circle").foregroundStyle(.tertiary)
                case .running: Image(systemName: "circle.dotted.circle").foregroundStyle(.tint)
                case .done: Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
                }
            }
            Text(item.text)
                .font(.callout)
                .foregroundStyle(item.state == .done ? Color.secondary : Color.primary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(stateLabel(item.state)): \(item.text)")
    }

    private func stateLabel(_ state: ChecklistItem.State) -> String {
        switch state {
        case .pending: "Da fare"
        case .running: "In corso"
        case .done: "Fatto"
        }
    }
}

/// Web pages Claude read or found. Long lists start shortened.
struct SourcesView: View {
    let sources: [WebSource]
    @State private var showsAll = false
    private static let shownCount = 5

    var body: some View {
        let visible = showsAll ? sources : Array(sources.prefix(Self.shownCount))
        VStack(alignment: .leading, spacing: 6) {
            ForEach(visible.indices, id: \.self) { i in
                let source = visible[i]
                Link(destination: source.url) {
                    VStack(alignment: .leading, spacing: 1) {
                        Text(source.title)
                            .lineLimit(1)
                            .truncationMode(.tail)
                        Text(Self.host(source.url))
                            .font(.caption)
                            .foregroundStyle(Color.secondary) // the style alone would be a shade of the link
                    }
                }
                .help(source.url.absoluteString)
            }
            if sources.count > Self.shownCount {
                Button(showsAll ? "Mostra meno" : "Mostra tutte le \(sources.count) fonti") {
                    showsAll.toggle()
                }
                .buttonStyle(.borderless)
                .font(.caption)
            }
        }
    }

    private static func host(_ url: URL) -> String {
        let host = url.host() ?? ""
        return host.hasPrefix("www.") ? String(host.dropFirst(4)) : host
    }
}

/// Answers the user gave to questions asked by Claude.
struct AnswersView: View {
    let answers: [QuestionAnswer]

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            ForEach(answers.indices, id: \.self) { i in
                VStack(alignment: .leading, spacing: 2) {
                    Text(answers[i].question)
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                    Text(answers[i].answer)
                        .font(.callout.weight(.medium))
                        .textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }
}

/// Text of any length inside the conversation: its beginning, then all of it on request.
/// It scrolls on its own only when it is long and open, or it would stop the scrolling of the conversation.
struct TextPanel: View {
    let text: AttributedString
    /// Shown beside the text, for the lines of a file.
    var firstLine: Int?
    /// Sentences go to the next line; code and tables keep theirs and scroll sideways.
    var wraps = false
    /// The text goes on, but there is too much of it to lay out.
    var isCut = false
    /// Scrolls within this height from the start, without hiding that there is more.
    var maxHeight: CGFloat?
    @State private var showsAll = false
    /// Follows the size of the text chosen by the user, where there is one.
    @ScaledMetric(relativeTo: .caption) private var lineHeight = Look.captionLine

    private static let shownLines = 12
    private static let openHeight: CGFloat = 480

    var body: some View {
        let lines = text.characters.reduce(1) { $1.isNewline ? $0 + 1 : $0 }
        // A paragraph is one line only on paper.
        let isLong = lines > Self.shownLines || wraps && text.characters.count > Self.shownLines * 110
        let isShort = maxHeight == nil && isLong && !showsAll
        VStack(alignment: .leading, spacing: 0) {
            panel(isShort ? beginning : text, height: CGFloat(isShort ? 0 : lines) * lineHeight + 16, isLong: isLong && !isShort)
            if isCut, !isShort {
                Text("Il testo continua, ma è troppo lungo per mostrarlo tutto.")
                    .font(.caption).foregroundStyle(.secondary).padding([.horizontal, .bottom], 8)
            }
            if maxHeight == nil, isLong {
                Button(showsAll ? "Mostra meno" : wraps ? "Mostra tutto" : "Mostra tutte le \(lines) righe") { showsAll.toggle() }
                    .buttonStyle(.borderless)
                    .font(.caption)
                    .padding([.horizontal, .bottom], 8)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.quaternary.opacity(0.4), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
    }

    @ViewBuilder private func panel(_ shown: AttributedString, height: CGFloat, isLong: Bool) -> some View {
        let limit = maxHeight ?? Self.openHeight
        if wraps {
            if isLong || maxHeight != nil {
                ScrollView { content(shown) }.frame(maxHeight: limit).fixedSize(horizontal: false, vertical: true)
            } else {
                content(shown).lineLimit(Self.shownLines)
            }
        } else if height > limit {
            ScrollView([.vertical, .horizontal]) { content(shown) }.defaultScrollAnchor(.topLeading)
                // Half a line at the edge says that there is more.
                .frame(height: (((limit - 8) / lineHeight - 0.5).rounded(.down) + 0.5) * lineHeight + 8)
        } else {
            ScrollView(.horizontal) { content(shown) }.fixedSize(horizontal: false, vertical: true)
        }
    }

    @ViewBuilder private func content(_ shown: AttributedString) -> some View {
        if wraps {
            Text(shown).textSelection(.enabled).fixedSize(horizontal: false, vertical: true).padding(8).frame(maxWidth: .infinity, alignment: .leading)
        } else {
            HStack(alignment: .top, spacing: 12) {
                if let firstLine {
                    let count = shown.characters.reduce(1) { $1.isNewline ? $0 + 1 : $0 }
                    Text((0..<count).map { String(firstLine + $0) }.joined(separator: "\n"))
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.trailing)
                        .fixedSize()
                }
                Text(shown).textSelection(.enabled).fixedSize()
            }
            .font(.system(.caption, design: .monospaced))
            // Left to itself, selectable text is drawn lower than plain text: its last line is cut and the numbers are not aligned.
            .lineHeight(.exact(points: lineHeight))
            .padding(8)
        }
    }

    private var beginning: AttributedString {
        guard !wraps else { return text }
        var left = Self.shownLines
        guard let end = text.characters.firstIndex(where: { c in
            if c.isNewline { left -= 1 }
            return left == 0
        }) else { return text }
        return AttributedString(text[..<end])
    }

    /// What can be laid out without blocking the window, ending with a whole line. The last empty line is left out.
    static func clipped(_ text: String) -> (text: String, isCut: Bool) {
        let limit = 20_000
        guard let end = text.index(text.startIndex, offsetBy: limit, limitedBy: text.endIndex), end != text.endIndex else {
            return (text.last?.isNewline == true ? String(text.dropLast()) : text, false)
        }
        let head = text[..<end]
        return (String(head.lastIndex(where: \.isNewline).map { head[..<$0] } ?? head), true)
    }
}

/// A file's text with its line numbers.
struct NumberedCodeView: View {
    let code: NumberedText
    @State private var colored: AttributedString?

    var body: some View {
        let (shown, isCut) = TextPanel.clipped(code.text)
        TextPanel(text: colored ?? AttributedString(shown), firstLine: code.firstLine, isCut: isCut)
            .task(id: code) {
                colored = nil
                guard let language = CodeLanguage(path: code.path) else { return }
                colored = await Task.detached(priority: .userInitiated) { Highlighter.attributed(shown, language: language) }.value
            }
    }
}

/// Output, code or plain text of an action. Asking for consent sets `maxHeight`, so that nothing is left out of sight.
struct DetailText: View {
    let text: String
    var maxHeight: CGFloat?
    var language: CodeLanguage?
    var wraps = false
    @State private var colored: AttributedString?

    var body: some View {
        let (clip, isCut) = TextPanel.clipped(text)
        TextPanel(text: colored ?? AttributedString(clip), wraps: wraps, isCut: isCut, maxHeight: maxHeight)
            .task(id: text) {
                colored = nil
                let hasCodes = language == nil && AnsiText.hasCodes(clip)
                guard language != nil || hasCodes else { return }
                colored = await Task.detached(priority: .userInitiated) {
                    hasCodes ? AnsiText.attributed(clip) : Highlighter.attributed(clip, language: language)
                }.value
            }
    }
}
