import Foundation

/// Reading and changing the files of a project. The Trash belongs to the interface.
enum FileRequests {
    private static let search = FileSearch()

    static func answer(_ method: String, _ p: Params) async throws -> JSONObject {
        if method == "files.search" {
            let text = try p.string("text").trimmingCharacters(in: .whitespaces)
            guard !text.isEmpty else { return files([]) }
            return files(await search.results(text, in: try p.string("path"), showHidden: p.bool("showHidden") ?? false, reread: p.bool("reread") ?? true))
        }
        do {
            return try await Task.detached { try perform(method, p) }.value
        } catch let error as CocoaError where error.code == .fileWriteNoPermission || error.code == .fileReadNoPermission {
            throw EngineError(code: "fileInUse", message: "Il file è aperto in un'altra app o non hai i permessi per modificarlo.")
        }
    }

    private static func perform(_ method: String, _ p: Params) throws -> JSONObject {
        switch method {
        case "files.list":
            return files(FileNode.list(url(try p.string("path")), showHidden: p.bool("showHidden") ?? false))
        case "files.newFolder": return ["path": Paths.native(try FileOps.newFolder(in: url(p.string("folder"))))]
        case "files.newFile": return ["path": Paths.native(try FileOps.newFile(in: url(p.string("folder"))))]
        case "files.rename":
            let name = try p.string("name"), file = url(try p.string("path"))
            try check(name: name)
            let target = file.deletingLastPathComponent().appendingPathComponent(name)
            // Changing only the letter case is not a conflict on Windows.
            guard !FileManager.default.fileExists(atPath: target.path) || Paths.same(target.path, file.path) else {
                throw EngineError(code: "nameTaken", message: "Esiste già un elemento con questo nome.")
            }
            return ["path": Paths.native(try FileOps.rename(file, to: name))]
        case "files.copy": try FileOps.copy(p.strings("paths").map(url), into: url(p.string("folder")))
        case "files.move": try FileOps.move(p.strings("paths").map(url), into: url(p.string("folder")))
        case "files.delete":
            guard p.bool("confirmed") == true else { throw EngineError(code: "trashUnavailable", message: "L'eliminazione è definitiva: serve una conferma.") }
            for path in try p.strings("paths") { try FileManager.default.removeItem(at: url(path)) }
        default: throw EngineError(code: "unknownMethod", message: "Richiesta sconosciuta: \(method)")
        }
        return [:]
    }

    private static func files(_ nodes: [FileNode]) -> JSONObject {
        ["files": nodes.map { n -> JSONObject in
            ["path": Paths.native(n.url), "name": n.name, "isDirectory": n.isDirectory, "size": n.size ?? NSNull(),
             "date": n.modified.map(EngineMessages.date) ?? NSNull()]
        }]
    }

    private static func url(_ path: String) -> URL { URL(fileURLWithPath: path) }

    static func check(name: String) throws {
        func refuse(_ why: String) -> EngineError { EngineError(code: "invalidName", message: why) }
        guard !name.isEmpty, name != ".", name != ".." else { throw refuse("Scrivi un nome.") }
        #if os(Windows)
        guard !name.unicodeScalars.contains(where: { "<>:\"/\\|?*".unicodeScalars.contains($0) || $0.value < 32 }) else {
            throw refuse("Windows non accetta questi caratteri nei nomi: < > : \" / \\ | ? *")
        }
        guard name.last != ".", name.last != " " else { throw refuse("Windows non accetta nomi che finiscono con un punto o uno spazio.") }
        let base = name.split(separator: ".").first.map { $0.uppercased() } ?? ""
        let reserved = ["CON", "PRN", "AUX", "NUL"] + (1...9).flatMap { ["COM\($0)", "LPT\($0)"] }
        guard !reserved.contains(base) else { throw refuse("“\(name)” è un nome riservato a Windows.") }
        #else
        guard !name.contains("/"), !name.contains("\0") else { throw refuse("Il nome non può contenere “/”.") }
        #endif
    }
}
