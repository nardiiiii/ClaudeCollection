import SwiftUI

/// A Markdown text split into blocks that SwiftUI can lay out.
struct MarkdownBlock: Identifiable {
    enum Kind: Equatable {
        case paragraph, heading(Int), code(String?), quote, rule
        case listItem(marker: String, depth: Int)
        case table(columns: Int)
        case formula(String)
        case image(URL)
    }
    /// Markers of the items to tick, which Markdown leaves as "[ ]" in the text.
    static let unchecked = "☐", checked = "☑"
    let id: Int
    var kind: Kind
    var text: AttributedString
    /// Rows of cells, header first; only for tables.
    var rows: [[AttributedString]] = []
    /// Those whose place is marked in the text, see `MathText`.
    var formulas: [String] = []

    static func parse(_ source: String) -> [MarkdownBlock] {
        let (source, formulas) = MathText.extract(source)
        return split(source).map { block in
            var block = block
            if !formulas.isEmpty {
                block.formulas = formulas
                if block.kind == .paragraph, let formula = MathText.onlyDisplay(block.text, formulas: formulas) { block.kind = .formula(formula) }
            }
            switch block.kind {
            case .code(let language) where language?.lowercased() == "math":
                block.kind = .formula(String(block.text.characters).trimmingCharacters(in: .whitespacesAndNewlines))
            case .listItem(let marker, let depth) where !marker.isEmpty:
                for (prefix, box) in [("[ ] ", unchecked), ("[x] ", checked), ("[X] ", checked)] where String(block.text.characters.prefix(4)) == prefix {
                    block.kind = .listItem(marker: box, depth: depth)
                    block.text = AttributedString(block.text[block.text.index(block.text.startIndex, offsetByCharacters: 4)...])
                }
            default: break
            }
            return block
        }
    }

    private static func split(_ source: String) -> [MarkdownBlock] {
        guard let parsed = try? AttributedString(markdown: source, options: .init(
            interpretedSyntax: .full, failurePolicy: .returnPartiallyParsedIfPossible)) else {
            return [MarkdownBlock(id: 0, kind: .paragraph, text: AttributedString(source))]
        }
        var blocks: [MarkdownBlock] = []
        var lastBlock: Int?, lastItem: Int?, lastRow: Int?
        for run in parsed.runs {
            let components = run.presentationIntent?.components ?? []
            var piece = AttributedString(parsed[run.range])
            piece.presentationIntent = nil

            if let table = components.first(where: { if case .table = $0.kind { true } else { false } }),
               case .table(let columns) = table.kind {
                let row = components.first { if case .tableRow = $0.kind { true } else { $0.kind == .tableHeaderRow } }?.identity
                let cell = components.first { if case .tableCell = $0.kind { true } else { false } }
                if lastBlock != table.identity {
                    blocks.append(MarkdownBlock(id: blocks.count, kind: .table(columns: columns.count), text: ""))
                    lastBlock = table.identity; lastRow = nil
                }
                let b = blocks.count - 1
                if row != lastRow {
                    blocks[b].rows.append(Array(repeating: "", count: columns.count))
                    lastRow = row
                }
                if let cell, case .tableCell(let column) = cell.kind, column < columns.count {
                    blocks[b].rows[blocks[b].rows.count - 1][column] += piece
                }
                continue
            }

            if let image = run.imageURL {
                blocks.append(MarkdownBlock(id: blocks.count, kind: .image(image), text: piece))
                lastBlock = nil // the text after it is another block
                continue
            }

            let innermost = components.first?.identity ?? -1
            if innermost == lastBlock, !blocks.isEmpty { blocks[blocks.count - 1].text += piece; continue }
            lastBlock = innermost

            var kind = Kind.paragraph
            let item = components.first { if case .listItem = $0.kind { true } else { false } }
            for c in components.reversed() {
                switch c.kind {
                case .header(let level): kind = .heading(level)
                case .codeBlock(let language): kind = .code(language)
                case .thematicBreak: kind = .rule
                case .blockQuote: if kind == .paragraph { kind = .quote }
                default: break
                }
            }
            if kind == .paragraph, let item, case .listItem(let ordinal) = item.kind {
                let lists = components.filter { $0.kind == .orderedList || $0.kind == .unorderedList }
                // Further paragraphs of the same item keep the indentation without repeating the marker.
                let marker = item.identity == lastItem ? "" : lists.first?.kind == .orderedList ? "\(ordinal)." : "•"
                kind = .listItem(marker: marker, depth: max(lists.count - 1, 0))
                lastItem = item.identity
            }
            blocks.append(MarkdownBlock(id: blocks.count, kind: kind, text: piece))
        }
        return blocks
    }
}

/// Equatable, so finished messages are not parsed again while another one is streaming.
struct MarkdownText: View, Equatable {
    let source: String
    /// A block still being written is not colored: it would change with every token.
    var isStreaming = false

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            ForEach(MarkdownBlock.parse(source)) { block in view(for: block) }
        }
        .textSelection(.enabled)
    }

    @ViewBuilder private func view(for block: MarkdownBlock) -> some View {
        switch block.kind {
        case .paragraph:
            text(block).fixedSize(horizontal: false, vertical: true)
        case .formula(let formula):
            DrawingView(source: .math(formula, display: true), label: "Formula: \(formula)") {
                Text(formula).font(.system(.callout, design: .monospaced))
            }
        case .image(let url):
            LinkedImage(url: url, alt: String(block.text.characters))
        case .heading(let level):
            text(block)
                .font(level == 1 ? .title2.bold() : level == 2 ? .title3.bold() : .headline)
                .padding(.top, 4)
                .accessibilityAddTraits(.isHeader)
        case .listItem(let marker, let depth):
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Group {
                    switch marker {
                    case MarkdownBlock.unchecked: Image(systemName: "square").accessibilityLabel("Da fare")
                    case MarkdownBlock.checked: Image(systemName: "checkmark.square.fill").accessibilityLabel("Fatto")
                    default: Text(marker).monospacedDigit()
                    }
                }
                .foregroundStyle(.secondary)
                .frame(minWidth: 16, alignment: .trailing)
                text(block).fixedSize(horizontal: false, vertical: true)
            }
            .padding(.leading, CGFloat(depth) * 18)
        case .quote:
            text(block)
                .foregroundStyle(.secondary)
                .padding(.leading, 12)
                .overlay(alignment: .leading) { Rectangle().fill(.separator).frame(width: 3) }
        case .rule:
            Divider()
        case .code(let language):
            CodeBlock(code: String(block.text.characters).trimmingCharacters(in: .newlines), language: language, isStreaming: isStreaming)
        case .table(let columns):
            ScrollView(.horizontal) {
                Grid(alignment: .topLeading, horizontalSpacing: 18, verticalSpacing: 7) {
                    ForEach(block.rows.indices, id: \.self) { r in
                        if r == 1 { Divider() }
                        GridRow {
                            ForEach(0..<columns, id: \.self) { c in
                                TableCellLayout {
                                    text(block.rows[r][c], block.formulas).fontWeight(r == 0 ? .semibold : nil)
                                }
                            }
                        }
                    }
                }
                .padding(.bottom, 6)
            }
        }
    }
}

extension MarkdownText {
    private func text(_ block: MarkdownBlock) -> some View { text(block.text, block.formulas) }

    @ViewBuilder private func text(_ text: AttributedString, _ formulas: [String]) -> some View {
        if !formulas.isEmpty, MathText.hasFormulas(text) { FormulaText(text: text, formulas: formulas) } else { Text(text) }
    }
}

/// A table cell: as wide as its text up to a limit, then as tall as the wrapped text needs.
/// It ignores the space offered: with a plain `frame(maxWidth:)` the grid may offer too little height, and the text is cut with "…".
private struct TableCellLayout: Layout {
    private static let maxWidth: CGFloat = 320

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        guard let content = subviews.first else { return .zero }
        return content.sizeThatFits(offer(content))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        guard let content = subviews.first else { return }
        content.place(at: bounds.origin, proposal: offer(content))
    }

    private func offer(_ content: LayoutSubview) -> ProposedViewSize {
        ProposedViewSize(width: min(content.sizeThatFits(.unspecified).width, Self.maxWidth), height: nil)
    }
}

struct CodeBlock: View {
    let code: String
    var language: String?
    var isStreaming = false
    @State private var copied = false
    @State private var colored: AttributedString?
    @State private var showsSource = false
    @State private var isInvalid = false
    @Environment(\.colorScheme) private var colorScheme
    @ScaledMetric(relativeTo: .callout) private var lineHeight = Look.calloutLine

    /// What the code draws, when it is a picture and is complete.
    private var drawing: WebRenderer.Source? {
        guard !isStreaming else { return nil }
        return switch language?.lowercased() {
        case "mermaid": .mermaid(code, dark: colorScheme == .dark)
        case "svg": .svg(code)
        default: nil
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text(isInvalid ? "\(language ?? "") · Il disegno contiene errori" : language ?? "").font(.caption).foregroundStyle(.secondary)
                Spacer()
                if drawing != nil, !isInvalid {
                    Button { showsSource.toggle() } label: {
                        Label(showsSource ? "Mostra disegno" : "Mostra codice", systemImage: showsSource ? "photo" : "chevron.left.forwardslash.chevron.right")
                    }
                        .buttonStyle(.borderless)
                        .font(.caption)
                }
                #if os(macOS) // on the iPhone a page written by Claude is shown only as code
                if !isStreaming, ["html", "htm"].contains(language?.lowercased()) {
                    HTMLPreviewButton(html: code).buttonStyle(.borderless).font(.caption)
                }
                #endif
                Button {
                    Look.copy(code)
                    copied = true
                    Task { try? await Task.sleep(for: .seconds(1.5)); copied = false }
                } label: {
                    Label(copied ? "Copiato" : "Copia", systemImage: copied ? "checkmark" : "doc.on.doc")
                }
                .buttonStyle(.borderless)
                .font(.caption)
            }
            .padding(.horizontal, 10)
            .padding(.top, 6)
            if let drawing, !showsSource, !isInvalid {
                DrawingView(source: drawing, label: "Disegno", onFailure: { isInvalid = true }) { source }.padding(10)
            } else {
                source
            }
        }
        .background(.quaternary.opacity(0.4), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        .task(id: isStreaming ? nil : code) {
            colored = nil
            isInvalid = false
            guard !isStreaming, let lang = language.flatMap(CodeLanguage.init(label:)) else { return }
            let source = code
            colored = await Task.detached(priority: .utility) {
                Highlighter.attributed(source, language: lang)
            }.value
        }
    }

    private var source: some View {
        ScrollView(.horizontal) {
            Text(colored ?? AttributedString(code))
                .font(.system(.callout, design: .monospaced))
                .lineHeight(.exact(points: lineHeight)) // see `TextPanel`
                .textSelection(.enabled)
                .padding(10)
        }
    }
}
