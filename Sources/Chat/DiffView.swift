import SwiftUI

/// A file change: a header that opens and closes it, then its lines with numbers and a sign.
struct DiffView: View {
    let diff: FileDiff
    /// Lines shown until the user asks for all of them.
    let limit: Int
    var isApplied = true
    var maxHeight: CGFloat?
    /// Without it the view is only the lines: no header to open or close, and no box around them.
    var showsHeader = true
    @Environment(\.projectPath) private var projectPath
    @State private var isOpen = true
    @State private var showsAll = false
    /// Colored lines, with the change they belong to: the proposed one is replaced by the real one.
    @State private var rendered: (diff: FileDiff, lines: [AttributedString])?
    @State private var width: CGFloat = 0

    nonisolated private static let maxLineLength = 2_000
    private static let maxRowsHeight: CGFloat = 480
    private static let rowHeight: CGFloat = 16

    var body: some View {
        let rows = Self.rows(of: diff)
        let total = rows.count { $0.line != nil }
        VStack(alignment: .leading, spacing: 6) {
            if showsHeader { header }
            if isOpen || !showsHeader { content(rows, total: total) }
        }
        .frame(maxWidth: showsHeader ? nil : .infinity, maxHeight: showsHeader ? nil : .infinity, alignment: .topLeading)
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
        .onChange(of: diff.path) { _, _ in
            // Without a header the lines cannot be closed again: a new file starts with the first ones.
            if !showsHeader { showsAll = false }
        }
        .task(id: diff) {
            let source = diff
            let lines = await Task.detached(priority: .userInitiated) { Self.render(source) }.value
            if !Task.isCancelled { rendered = (source, lines) }
        }
    }

    private var path: String { ToolDescription.displayPath(diff.path, project: projectPath) }

    private var header: some View {
        Button {
            withAnimation(.snappy(duration: 0.2)) { isOpen.toggle() }
        } label: {
            HStack(spacing: 8) {
                Image(systemName: "chevron.right")
                    .font(.caption)
                    .foregroundStyle(.tertiary)
                    .rotationEffect(.degrees(isOpen ? 90 : 0))
                Text(path).lineLimit(1).truncationMode(.middle)
                if diff.unavailable == nil {
                    HStack(spacing: 4) {
                        Text("+\(diff.added)").foregroundStyle(.green)
                        Text("\u{2212}\(diff.removed)").foregroundStyle(.red)
                    }
                    .font(.caption.monospacedDigit())
                }
                if let word = kindWord {
                    Text(word).font(.caption).foregroundStyle(.secondary)
                }
                if !isApplied {
                    Text("Non applicata").font(.caption).foregroundStyle(.red)
                }
                Spacer(minLength: 0)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(headerLabel)
        .accessibilityHint(isOpen ? "Nasconde le differenze" : "Mostra le differenze")
    }

    /// The word that names a change other than an update; nil for an update.
    private var kindWord: String? {
        switch diff.kind {
        case .created: "File nuovo"
        case .deleted: "File eliminato"
        case .renamed: "File rinominato"
        case .updated: nil
        }
    }

    private var headerLabel: String {
        var parts = [(kindWord.map { $0 + " " } ?? "Modifica a ") + path]
        if diff.unavailable == nil {
            parts.append(Self.count(diff.added, "riga aggiunta", "righe aggiunte"))
            parts.append(Self.count(diff.removed, "riga tolta", "righe tolte"))
        }
        if !isApplied { parts.append("non applicata") }
        return parts.joined(separator: ", ")
    }

    @ViewBuilder private func content(_ rows: [Row], total: Int) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            if let reason = diff.unavailable {
                Text(reason == .binary ? "Il file non è di testo: il contenuto non viene mostrato." : "Il file è troppo grande per mostrare le differenze.")
                    .foregroundStyle(.secondary)
                    .padding(10)
            } else if total == 0 {
                Text("Nessuna differenza").foregroundStyle(.secondary).padding(10)
            } else {
                lines(shown(rows, total: total))
            }
            if total > limit, diff.unavailable == nil {
                Button(showsAll ? "Mostra meno" : "Mostra tutte le \(total) righe") { showsAll.toggle() }
                    .buttonStyle(.borderless)
                    .font(.caption)
                    .padding(8)
            }
        }
        .background {
            if showsHeader {
                RoundedRectangle(cornerRadius: 6, style: .continuous).fill(.quaternary.opacity(0.4))
            }
        }
    }

    /// One horizontal scroll for the whole body, so the lines stay aligned while a long one is scrolled.
    private func lines(_ shown: [Row]) -> some View {
        let numberColumn = Self.numberColumn(diff)
        let colored = rendered.flatMap { $0.diff == diff ? $0.lines : nil }
        let limit = maxHeight ?? Self.maxRowsHeight
        let height = CGFloat(shown.count) * Self.rowHeight
        return Group {
            if showsHeader, height <= limit {
                // Without a vertical scroll of its own, which would stop the one of the conversation.
                ScrollView(.horizontal) {
                    VStack(alignment: .leading, spacing: 0) {
                        ForEach(shown) { rowView($0, colored: colored, numberColumn: numberColumn) }
                    }
                    .frame(minWidth: width, alignment: .leading)
                }
            } else {
                ScrollView([.horizontal, .vertical]) {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        ForEach(shown) { rowView($0, colored: colored, numberColumn: numberColumn) }
                    }
                    .frame(minWidth: max(width, longestWidth(shown)), alignment: .leading)
                }
                .defaultScrollAnchor(.topLeading)
                // Without a header the lines may take any height, as the page allows; with one they keep the fixed box.
                .frame(maxWidth: showsHeader ? nil : .infinity, minHeight: showsHeader ? limit : nil,
                       maxHeight: showsHeader ? limit : .infinity, alignment: .topLeading)
            }
        }
        .font(.system(.caption, design: .monospaced))
        .textSelection(.enabled)
        .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
    }

    /// A lazy stack only knows the rows on screen: its width would change while scrolling.
    private func longestWidth(_ shown: [Row]) -> CGFloat {
        CGFloat(shown.reduce(0) { max($0, $1.line?.text.count ?? 0) }) * 6.7 + 100
    }

    @ViewBuilder private func rowView(_ row: Row, colored: [AttributedString]?, numberColumn: CGFloat?) -> some View {
        if let line = row.line {
            HStack(spacing: 0) {
                if let w = numberColumn {
                    Text(line.oldNumber.map(String.init) ?? "")
                        .foregroundStyle(.secondary)
                        .frame(width: w, alignment: .trailing)
                    Text(line.newNumber.map(String.init) ?? "")
                        .foregroundStyle(.secondary)
                        .frame(width: w, alignment: .trailing)
                        .padding(.trailing, 4)
                }
                Text(Self.sign(line.kind)).frame(width: 14)
                Text(colored?[row.id] ?? Self.decorated(AttributedString(line.text), line))
                    .fixedSize(horizontal: true, vertical: false)
            }
            .padding(.trailing, 12)
            .frame(height: Self.rowHeight)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Self.tint(line.kind))
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Self.label(line))
        } else {
            Text("⋯")
                .foregroundStyle(.secondary)
                .padding(.leading, 8)
                .frame(height: Self.rowHeight)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(.quaternary.opacity(0.6))
                .accessibilityHidden(true)
        }
    }

    private func shown(_ rows: [Row], total: Int) -> [Row] {
        guard !showsAll, total > limit else { return rows }
        var out: [Row] = []
        var count = 0
        for row in rows {
            if row.line != nil {
                if count == limit { break }
                count += 1
            }
            out.append(row)
        }
        while out.last?.line == nil, !out.isEmpty { out.removeLast() }
        return out
    }

    private struct Row: Identifiable, Sendable {
        let id: Int
        let hunk: Int
        /// Nil for the separator between two hunks.
        let line: DiffLine?
    }

    nonisolated private static func rows(of diff: FileDiff) -> [Row] {
        var rows: [Row] = []
        for (index, hunk) in diff.hunks.enumerated() {
            if index > 0 { rows.append(Row(id: rows.count, hunk: index, line: nil)) }
            for var line in hunk.lines {
                if line.text.count > maxLineLength { line.text = String(line.text.prefix(maxLineLength)) + "…" }
                rows.append(Row(id: rows.count, hunk: index, line: line))
            }
        }
        return rows
    }

    /// Colors each row: the old side (context and removed) and the new side (context and added) of each hunk are
    /// highlighted together, so a comment that spans lines is colored correctly.
    nonisolated private static func render(_ diff: FileDiff) -> [AttributedString] {
        let rows = rows(of: diff)
        var base = rows.map { AttributedString($0.line?.text ?? "") }
        if let language = CodeLanguage(path: diff.path) {
            let byHunk = Dictionary(grouping: rows, by: \.hunk)
            for group in byHunk.values {
                let lines = group.compactMap { row in row.line.map { (id: row.id, line: $0) } }
                let old = lines.filter { $0.line.kind != .added }
                let new = lines.filter { $0.line.kind != .removed }
                let coloredOld = Highlighter.lines(old.map(\.line.text).joined(separator: "\n"), language: language)
                if coloredOld.count == old.count {
                    for (item, colored) in zip(old, coloredOld) { base[item.id] = colored }
                }
                let coloredNew = Highlighter.lines(new.map(\.line.text).joined(separator: "\n"), language: language)
                if coloredNew.count == new.count {
                    for (item, colored) in zip(new, coloredNew) where item.line.kind == .added { base[item.id] = colored }
                }
            }
        }
        return rows.map { row in row.line.map { decorated(base[row.id], $0) } ?? AttributedString() }
    }

    /// Stronger background behind the changed parts of a line. Offsets are characters.
    nonisolated private static func decorated(_ text: AttributedString, _ line: DiffLine) -> AttributedString {
        guard !line.changed.isEmpty, line.kind != .context else { return text }
        var out = text
        let count = out.characters.count
        let color = line.kind == .added ? Color.green.opacity(0.4) : Color.red.opacity(0.35)
        for range in line.changed where range.lowerBound < count {
            let lower = out.index(out.startIndex, offsetByCharacters: range.lowerBound)
            let upper = out.index(out.startIndex, offsetByCharacters: min(range.upperBound, count))
            out[lower..<upper].backgroundColor = color
        }
        return out
    }

    private static func tint(_ kind: DiffLine.Kind) -> Color {
        switch kind {
        case .added: Color.green.opacity(0.14)
        case .removed: Color.red.opacity(0.12)
        case .context: Color.clear
        }
    }

    private static func sign(_ kind: DiffLine.Kind) -> String {
        switch kind {
        case .added: "+"
        case .removed: "\u{2212}"
        case .context: " "
        }
    }

    /// Width of each line-number column, or nil when no line has a number.
    private static func numberColumn(_ diff: FileDiff) -> CGFloat? {
        let widest = diff.hunks.flatMap { $0.lines }.map { max($0.oldNumber ?? 0, $0.newNumber ?? 0) }.max() ?? 0
        return widest == 0 ? nil : CGFloat(String(widest).count + 1) * 7
    }

    private static func label(_ line: DiffLine) -> String {
        let kind = switch line.kind {
        case .added: "aggiunta, "
        case .removed: "tolta, "
        case .context: ""
        }
        let number = (line.kind == .removed ? line.oldNumber : line.newNumber).map { "riga \($0): " } ?? ""
        return kind + number + line.text
    }

    private static func count(_ n: Int, _ one: String, _ many: String) -> String {
        "\(n) " + (n == 1 ? one : many)
    }
}

/// So that an unchanged diff is not laid out again while another message is streaming.
extension DiffView: Equatable {
    nonisolated static func == (a: DiffView, b: DiffView) -> Bool {
        a.diff == b.diff && a.limit == b.limit && a.isApplied == b.isApplied && a.maxHeight == b.maxHeight
            && a.showsHeader == b.showsHeader
    }
}
