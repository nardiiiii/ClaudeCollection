import Foundation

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
