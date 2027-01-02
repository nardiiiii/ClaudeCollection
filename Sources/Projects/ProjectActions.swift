import Foundation

/// What can be done to the folder of a project, without the questions to the user: each interface asks them in its own way.
enum ProjectActions {
    /// What the user has to know before a new name.
    static let renameNote = "Claude Code collega le chat al percorso della cartella: quelle già salvate non compariranno più nell'elenco, finché la cartella non riprende il nome di prima."
    static let trashNote = "La cartella verrà spostata con tutto quello che contiene."

    /// A new folder, which is never one that was already there.
    static func create(named written: String, in folder: String) throws -> URL {
        let name = written.trimmingCharacters(in: .whitespaces)
        try FileOps.check(name: name)
        let url = URL(fileURLWithPath: folder).appendingPathComponent(name)
        guard !FileManager.default.fileExists(atPath: url.path) else {
            throw EngineError(code: "nameTaken", message: "Esiste già una cartella con questo nome.")
        }
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: false)
        // Without a marker the scanner would not recognize the new folder as a project.
        try Data("# \(name)\n".utf8).writeWhole(to: url.appendingPathComponent("CLAUDE.md"))
        return url.standardizedFileURL
    }

    /// True if one of the paths is the folder or is inside it: a base folder, which the user chose in the settings, or a chat,
    /// which would break without the folder Claude works in.
    static func holds(_ folder: String, any paths: [String]) -> Bool {
        paths.contains { Paths.same($0, folder) || Paths.relative($0, to: folder) != nil }
    }

    /// Paths remembered one per line, after a folder has changed name.
    static func moved(_ lines: String, from folder: String, to target: String) -> String {
        lines.split(separator: "\n").map { Paths.moved(String($0), from: folder, to: target) }.joined(separator: "\n")
    }
}
