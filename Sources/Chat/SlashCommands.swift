import SwiftUI

/// Something the user can call by name with "/". The list comes from Claude Code, chat by chat.
struct SlashCommand: Identifiable, Equatable, Sendable {
    /// Without the leading "/".
    let name: String
    var description = ""
    var argumentHint = ""
    var aliases: [String] = []
    /// Where it comes from, already in words for the user. Empty for the built-in ones.
    var origin = ""
    var isTerminalOnly = false
    var id: String { "\(name)|\(origin)" }
}

// MARK: - Search

enum SlashSearch {
    /// The text after "/" while the list should be open: only if `text` starts with "/" and `cursor` (UTF-16 offset) is within the first word. "/tmp/x" (a second "/" in the word) and "guarda /tmp" return nil.
    static func query(in text: String, cursor: Int) -> String? {
        guard text.hasPrefix("/") else { return nil }
        let word = text.prefix { !$0.isWhitespace }
        guard !word.dropFirst().contains("/") else { return nil }
        guard (1...word.utf16.count).contains(cursor) else { return nil }
        return String(word.dropFirst())
    }

    /// Filtered and ordered as in data-model.md; empty query → all, in the given order. Case- and diacritic-insensitive. Must take well under 100 ms for 200 commands.
    static func results(_ commands: [SlashCommand], query: String) -> [SlashCommand] {
        let q = fold(query)
        guard !q.isEmpty else { return commands }
        let ranked: [(rank: Int, index: Int, command: SlashCommand)] = commands.enumerated().compactMap { index, command in
            rank(of: command, query: q).map { (rank: $0, index: index, command: command) }
        }
        return ranked.sorted { ($0.rank, $0.index) < ($1.rank, $1.index) }.map(\.command)
    }

    /// The command whose name or alias is exactly the first word of `text` after "/", or nil.
    static func exactMatch(_ commands: [SlashCommand], in text: String) -> SlashCommand? {
        guard text.hasPrefix("/") else { return nil }
        let word = String(text.dropFirst().prefix { !$0.isWhitespace })
        return commands.first { $0.name == word } ?? commands.first { $0.aliases.contains(word) }
    }

    /// 0 name equal, 1 name starts with the query, 2 a part after ":" or "-" starts with it, 3 name contains it, 4 description contains it.
    private static func rank(of command: SlashCommand, query q: String) -> Int? {
        let names = ([command.name] + command.aliases).map(fold)
        if let best = names.compactMap({ nameRank($0, query: q) }).min() { return best }
        return fold(command.description).contains(q) ? 4 : nil
    }

    private static func nameRank(_ name: String, query q: String) -> Int? {
        if name == q { return 0 }
        if name.hasPrefix(q) { return 1 }
        if name.split(whereSeparator: { $0 == ":" || $0 == "-" }).dropFirst().contains(where: { $0.hasPrefix(q) }) { return 2 }
        return name.contains(q) ? 3 : nil
    }

    private static func fold(_ text: String) -> String {
        text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
    }
}

// MARK: - List

/// Floats above the composer, over the conversation: the opaque background keeps the messages from showing through.
struct SlashCommandList: View {
    let commands: [SlashCommand]?          // results already filtered; nil = still loading
    @Binding var selection: SlashCommand.ID?
    let onChoose: (SlashCommand) -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.self) private var environment

    private static let rowHeight: CGFloat = 30
    private static let maxRows = 8
    private static let padding: CGFloat = 4
    private let shape = RoundedRectangle(cornerRadius: 12, style: .continuous)

    /// Fixed, so the parent knows the total height: one line for the loading and empty states.
    private var height: CGFloat {
        let rows = commands.map { min(Self.maxRows, $0.count) } ?? 0
        return CGFloat(max(rows, 1)) * Self.rowHeight + 2 * Self.padding
    }

    var body: some View {
        Group {
            if let commands, !commands.isEmpty {
                list(commands)
            } else {
                status
            }
        }
        .frame(height: height)
        .frame(maxWidth: .infinity)
        .background(.background, in: shape)
        .background(.background.secondary, in: shape)
        .overlay(shape.strokeBorder(.separator))
    }

    private func list(_ commands: [SlashCommand]) -> some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(commands) { row($0) }
                }
                .padding(Self.padding)
            }
            .onChange(of: selection) { _, id in
                guard let id else { return }
                withAnimation(reduceMotion ? nil : .easeOut(duration: 0.15)) { proxy.scrollTo(id) }
            }
        }
    }

    @ViewBuilder private var status: some View {
        if commands == nil {
            HStack(spacing: 8) {
                ProgressView().controlSize(.small)
                Text("Carico i comandi…").foregroundStyle(.secondary)
            }
        } else {
            Text("Nessun comando corrisponde. Puoi inviare comunque il messaggio.")
                .foregroundStyle(.secondary)
                .lineLimit(1)
        }
    }

    private func row(_ command: SlashCommand) -> some View {
        let selected = command.id == selection
        let ink: Color = selected ? .onAccent(in: environment) : .primary
        let quiet: Color = selected ? ink.opacity(0.85) : .secondary
        return Button {
            onChoose(command)
        } label: {
            HStack(spacing: 6) {
                Text("/\(command.name)").fontWeight(.semibold).foregroundStyle(ink).fixedSize()
                if !command.argumentHint.isEmpty {
                    Text(command.argumentHint).foregroundStyle(quiet).lineLimit(1).frame(maxWidth: 180, alignment: .leading).fixedSize(horizontal: command.argumentHint.count < 24, vertical: false)
                }
                Text(command.description)
                    .foregroundStyle(quiet)
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .layoutPriority(-1)
                Spacer(minLength: 8)
                if command.isTerminalOnly {
                    Label("Solo nel terminale", systemImage: "terminal").font(.caption).foregroundStyle(quiet).fixedSize()
                }
                if !command.origin.isEmpty {
                    Text(command.origin).font(.caption).foregroundStyle(quiet).lineLimit(1).fixedSize()
                }
            }
            .padding(.horizontal, 8)
            .frame(height: Self.rowHeight)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(selected ? Color.accentColor : .clear, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(command.description)
        .onHover { if $0 { selection = command.id } }
        .accessibilityLabel(spokenLabel(command))
        .accessibilityAddTraits(selected ? .isSelected : [])
        .id(command.id)
    }

    private func spokenLabel(_ command: SlashCommand) -> String {
        [ "/\(command.name)", command.description, command.isTerminalOnly ? "solo nel terminale" : "" ]
            .filter { !$0.isEmpty }
            .joined(separator: ", ")
    }
}
