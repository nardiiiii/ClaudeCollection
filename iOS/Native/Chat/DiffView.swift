import SwiftUI

/// A file change: a header that opens and closes it, then its lines with a number and a sign.
/// Lines wrap on a narrow screen instead of scrolling sideways. It also works outside a conversation.
struct DiffView: View, Equatable {
    let diff: RemoteDiff
    var isApplied = true
    /// Lines shown until the user asks for all of them.
    var limit = 20
    @State private var isOpen = true
    @State private var showsAll = false
    /// Colored lines, by row. Nil until they are ready, and while another diff is shown.
    @State private var colored: [AttributedString]?

    nonisolated private static let maxLineLength = 2_000
    /// Beyond this many lines, rows are built on demand inside a box of their own.
    private static let lazyFrom = 1_000
    private static let maxBoxHeight: CGFloat = 480

    var body: some View {
        let rows = Self.rows(of: diff)
        let total = rows.count { $0.line != nil }
        VStack(alignment: .leading, spacing: 6) {
            header
            if isOpen { content(rows, total: total) }
        }
        .task(id: diff) {
            let source = diff
            colored = nil
            let lines = await Task.detached(priority: .userInitiated) { Self.render(source) }.value
            if !Task.isCancelled { colored = lines }
        }
    }

    /// Compared without the colored lines, which are made from the diff.
    nonisolated static func == (a: DiffView, b: DiffView) -> Bool {
        a.diff == b.diff && a.isApplied == b.isApplied && a.limit == b.limit
    }

    // MARK: Header

    private var header: some View {
        Button {
            withAnimation(.calm(.snappy(duration: 0.2))) { isOpen.toggle() }
        } label: {
            HStack(alignment: .top, spacing: 8) {
                Image(systemName: "chevron.right")
                    .font(.caption)
                    .foregroundStyle(.tertiary)
                    .rotationEffect(.degrees(isOpen ? 90 : 0))
                    .padding(.top, 4)
                Text(diff.shownPath).lineLimit(2).truncationMode(.head)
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
            .frame(minHeight: 44, alignment: .leading)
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
        var parts = [(kindWord.map { $0 + " " } ?? "Modifica a ") + diff.shownPath]
        if diff.unavailable == nil {
            parts.append(Self.count(diff.added, "riga aggiunta", "righe aggiunte"))
            parts.append(Self.count(diff.removed, "riga tolta", "righe tolte"))
        }
        if !isApplied { parts.append("non applicata") }
        return parts.joined(separator: ", ")
    }

    // MARK: Body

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
                    .frame(minHeight: 44, alignment: .leading)
                    .padding(.horizontal, 8)
            }
        }
        .font(.system(.caption, design: .monospaced))
        .background(.quaternary.opacity(0.4), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
    }

    @ViewBuilder private func lines(_ shown: [Row]) -> some View {
        if shown.count > Self.lazyFrom {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    ForEach(shown) { rowView($0) }
                }
            }
            .frame(maxHeight: Self.maxBoxHeight)
        } else {
            VStack(alignment: .leading, spacing: 0) {
                ForEach(shown) { rowView($0) }
            }
        }
    }

    @ViewBuilder private func rowView(_ row: Row) -> some View {
        if let line = row.line {
            HStack(alignment: .firstTextBaseline, spacing: 0) {
                // One number: the new line, or the old one for a removed line.
                Text((line.kind == .removed ? line.old : line.new).map(String.init) ?? "")
                    .foregroundStyle(.secondary)
                    .fixedSize()
                    .frame(minWidth: 28, alignment: .trailing)
                    .padding(.trailing, 4)
                Text(Self.sign(line.kind)).frame(width: 14)
                Text(text(of: row, line))
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(.trailing, 8)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Self.tint(line.kind))
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Self.label(line))
        } else {
            Text("⋯")
                .foregroundStyle(.secondary)
                .padding(.leading, 8)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(.quaternary.opacity(0.6))
                .accessibilityHidden(true)
        }
    }

    private func text(of row: Row, _ line: RemoteDiff.Line) -> AttributedString {
        if let colored, row.id < colored.count { return colored[row.id] }
        return Self.decorated(AttributedString(line.text), line)
    }

    /// The rows to show: the first `limit` lines, unless all are asked for.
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

    // MARK: Rows and colours

    private struct Row: Identifiable, Sendable {
        /// Its index among all the rows, which is also its place in the colored lines.
        let id: Int
        let hunk: Int
        /// Nil for the separator between two hunks.
        let line: RemoteDiff.Line?
    }

    nonisolated private static func rows(of diff: RemoteDiff) -> [Row] {
        var rows: [Row] = []
        for (index, hunk) in diff.hunks.enumerated() {
            if index > 0 { rows.append(Row(id: rows.count, hunk: index, line: nil)) }
            for line in hunk {
                rows.append(Row(id: rows.count, hunk: index, line: cut(line)))
            }
        }
        return rows
    }

    /// A very long line is cut, with an ellipsis. The changed parts past the cut are then ignored.
    nonisolated private static func cut(_ line: RemoteDiff.Line) -> RemoteDiff.Line {
        guard line.text.count > maxLineLength else { return line }
        return RemoteDiff.Line(kind: line.kind, old: line.old, new: line.new,
                               text: String(line.text.prefix(maxLineLength)) + "…", changed: line.changed)
    }

    /// Colors every row of the diff, off the main thread. Added and unchanged lines of a hunk are coloured
    /// together, and removed ones apart, so that a line that spans two of them is still read as code.
    nonisolated private static func render(_ diff: RemoteDiff) -> [AttributedString] {
        let rows = rows(of: diff)
        var out = rows.map { AttributedString($0.line?.text ?? "") }
        if let language = CodeLanguage(path: diff.path) {
            for group in Dictionary(grouping: rows.filter { $0.line != nil }, by: \.hunk).values {
                paint(group.filter { $0.line?.kind != .removed }, language, into: &out)
                paint(group.filter { $0.line?.kind == .removed }, language, into: &out)
            }
        }
        return rows.map { row in row.line.map { decorated(out[row.id], $0) } ?? AttributedString() }
    }

    /// Plain text is kept when the colouring does not give back one line for each.
    nonisolated private static func paint(_ part: [Row], _ language: CodeLanguage, into out: inout [AttributedString]) {
        let colored = Highlighter.lines(part.map { $0.line?.text ?? "" }.joined(separator: "\n"), language: language)
        guard colored.count == part.count else { return }
        for (row, text) in zip(part, colored) { out[row.id] = text }
    }

    /// Stronger background behind the changed parts of a line. Their offsets are in UTF-16 units.
    nonisolated private static func decorated(_ text: AttributedString, _ line: RemoteDiff.Line) -> AttributedString {
        guard line.kind != .same, !line.changed.isEmpty else { return text }
        let view = text.utf16
        // A range past the end of a cut line is dropped, not clamped.
        let ranges = line.changed.compactMap { range -> Range<AttributedString.Index>? in
            guard let lower = view.index(view.startIndex, offsetBy: range.lowerBound, limitedBy: view.endIndex),
                  let upper = view.index(view.startIndex, offsetBy: range.upperBound, limitedBy: view.endIndex) else { return nil }
            return lower..<upper
        }
        var out = text
        let color = line.kind == .added ? Color.green.opacity(0.4) : Color.red.opacity(0.35)
        for range in ranges { out[range].backgroundColor = color }
        return out
    }

    private static func tint(_ kind: RemoteDiff.Line.Kind) -> Color {
        switch kind {
        case .added: Color.green.opacity(0.14)
        case .removed: Color.red.opacity(0.12)
        case .same: Color.clear
        }
    }

    private static func sign(_ kind: RemoteDiff.Line.Kind) -> String {
        switch kind {
        case .added: "+"
        case .removed: "\u{2212}"
        case .same: " "
        }
    }

    /// What VoiceOver reads before a line: only a change is named.
    private static func label(_ line: RemoteDiff.Line) -> String {
        switch line.kind {
        case .added: "aggiunta, " + line.text
        case .removed: "tolta, " + line.text
        case .same: line.text
        }
    }

    private static func count(_ n: Int, _ one: String, _ many: String) -> String {
        "\(n) " + (n == 1 ? one : many)
    }
}
