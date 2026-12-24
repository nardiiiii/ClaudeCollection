import SwiftUI

/// A Markdown text split into blocks that SwiftUI can lay out.
struct MarkdownBlock: Identifiable {
    enum Kind: Equatable {
        case paragraph, heading(Int), code(String?), quote, rule
        case listItem(marker: String, depth: Int)
        case table(columns: Int)
    }
    let id: Int
    let kind: Kind
    var text: AttributedString
    /// Rows of cells, header first; only for tables.
    var rows: [[AttributedString]] = []

    static func parse(_ source: String) -> [MarkdownBlock] {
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
            Text(block.text).fixedSize(horizontal: false, vertical: true)
        case .heading(let level):
            Text(block.text)
                .font(level == 1 ? .title2.bold() : level == 2 ? .title3.bold() : .headline)
                .padding(.top, 4)
                .accessibilityAddTraits(.isHeader)
        case .listItem(let marker, let depth):
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(marker).foregroundStyle(.secondary).monospacedDigit().frame(minWidth: 16, alignment: .trailing)
                Text(block.text).fixedSize(horizontal: false, vertical: true)
            }
            .padding(.leading, CGFloat(depth) * 18)
        case .quote:
            Text(block.text)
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
                                Text(block.rows[r][c])
                                    .fontWeight(r == 0 ? .semibold : nil)
                                    .frame(maxWidth: 320, alignment: .leading)
                            }
                        }
                    }
                }
                .padding(.bottom, 6)
            }
        }
    }
}

struct CodeBlock: View {
    let code: String
    var language: String?
    var isStreaming = false
    @State private var copied = false
    @State private var colored: AttributedString?

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text(language ?? "").font(.caption).foregroundStyle(.secondary)
                Spacer()
                Button {
                    Store.copy(code)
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
            ScrollView(.horizontal) {
                Text(colored ?? AttributedString(code))
                    .font(.system(.callout, design: .monospaced))
                    .textSelection(.enabled)
                    .padding(10)
            }
        }
        .background(.quaternary.opacity(0.4), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        .task(id: isStreaming ? nil : code) {
            colored = nil
            guard !isStreaming, let lang = language.flatMap(CodeLanguage.init(label:)) else { return }
            let source = code
            colored = await Task.detached(priority: .utility) {
                Highlighter.attributed(source, language: lang)
            }.value
        }
    }
}
