import Foundation

/// Files linked to a message. They travel inside its text, as the `@"/path"` references Claude Code understands,
/// so a saved chat gives them back without anything stored by this app.
enum MessageAttachments {
    static func compose(text: String, files: [URL]) -> String {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        // A line break right after a command could end up in its name.
        let separator = text.hasPrefix("/") ? " " : "\n"
        return ([text] + files.map { "@\"\(Paths.native($0))\"" }).filter { !$0.isEmpty }.joined(separator: separator)
    }

    /// Only the references at the end are attachments: the others are part of what the user wrote.
    static func split(_ message: String) -> (text: String, files: [URL]) {
        var rest = Substring(message)
        var files: [URL] = []
        while true {
            while rest.last?.isWhitespace == true { rest.removeLast() }
            guard rest.last == "\"" else { break }
            let body = rest.dropLast()
            guard let open = body.lastIndex(of: "\"") else { break }
            let path = body[body.index(after: open)...]
            let before = body[..<open]
            guard Paths.isAbsolute(path), !path.contains(where: \.isNewline), before.last == "@" else { break }
            let remaining = before.dropLast()
            guard remaining.last?.isWhitespace ?? true else { break }
            files.insert(URL(fileURLWithPath: String(path)), at: 0)
            rest = remaining
        }
        return files.isEmpty ? (message, []) : (String(rest), files)
    }

    /// What names a message in lists and titles: its text or, without any, its first file.
    static func title(of message: String) -> String {
        let (text, files) = split(message)
        return text.isEmpty ? files.first?.lastPathComponent ?? "" : text
    }

    /// The references have no way to escape these characters.
    static func canAttach(_ url: URL) -> Bool {
        url.isFileURL && !url.path.contains { $0 == "\"" || $0.isNewline }
    }
}
