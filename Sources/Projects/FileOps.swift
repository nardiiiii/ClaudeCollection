import Foundation

// MARK: - File model

/// A node in the project tree. Children are loaded lazily the first time a folder is expanded.
final class FileNode: Identifiable, Hashable {
    let url: URL
    let isDirectory: Bool
    let isPackage: Bool
    let modified: Date?
    let size: Int64?
    let showHidden: Bool
    private(set) var cachedChildren: [FileNode]?

    var id: String { url.path }
    var name: String { url.lastPathComponent }

    init(url: URL, showHidden: Bool) {
        self.url = url
        self.showHidden = showHidden
        let facts = Paths.facts(url)
        isPackage = facts?.isPackage ?? false
        isDirectory = (facts?.isDirectory ?? false) && !isPackage
        modified = facts?.modified
        size = facts?.size
    }

    /// nil for files (no disclosure triangle), array for folders.
    var children: [FileNode]? {
        guard isDirectory else { return nil }
        if let cachedChildren { return cachedChildren }
        let loaded = FileNode.list(url, showHidden: showHidden)
        cachedChildren = loaded
        return loaded
    }

    static func list(_ dir: URL, showHidden: Bool) -> [FileNode] {
        let opts: FileManager.DirectoryEnumerationOptions = showHidden ? [] : [.skipsHiddenFiles]
        let urls = Paths.isDrive(dir) ? driveContent(dir, showHidden: showHidden) : (try? FileManager.default.contentsOfDirectory(
            at: dir, includingPropertiesForKeys: [.isDirectoryKey, .contentModificationDateKey, .fileSizeKey], options: opts)) ?? []
        return urls
            .filter { $0.lastPathComponent != ".DS_Store" }
            .map { FileNode(url: $0, showHidden: showHidden) }
            .sorted {
                if $0.isDirectory != $1.isDirectory { return $0.isDirectory }
                return $0.name.localizedStandardCompare($1.name) == .orderedAscending
            }
    }

    private static func driveContent(_ drive: URL, showHidden: Bool) -> [URL] {
        let path = Paths.native(drive)
        return Paths.entries(of: path).filter { showHidden || (!$0.name.hasPrefix(".") && !$0.isHidden) }
            .map { URL(fileURLWithPath: Paths.join(path, $0.name)) }
    }

    /// The whole tree again after a change, with the content of the `open` folders and of those of the first level already read:
    /// the list asks for it at once, and would read it on the main thread.
    static func tree(_ dir: URL, showHidden: Bool, open: Set<String>, isTop: Bool = true) -> [FileNode] {
        let nodes = list(dir, showHidden: showHidden)
        for node in nodes where node.isDirectory && (isTop || open.contains(node.id)) {
            if Task.isCancelled { break }
            node.cachedChildren = tree(node.url, showHidden: showHidden, open: open, isTop: false)
        }
        return nodes
    }

    static func == (a: FileNode, b: FileNode) -> Bool { a.url == b.url && a.modified == b.modified }
    func hash(into h: inout Hasher) { h.combine(url) }
}

/// Copying a folder into itself would go on without end.
struct CopyIntoItselfError: LocalizedError {
    let name: String
    var errorDescription: String? { "Non puoi copiare “\(name)” dentro sé stessa." }
}

enum FileOps {
    static let fm = FileManager.default

    /// "name.txt" -> "name copia.txt", "name copia 2.txt", … until free.
    static func uniqueURL(for name: String, in dir: URL, suffix: String = " copia") -> URL {
        var candidate = dir.appendingPathComponent(name)
        guard fm.fileExists(atPath: candidate.path) else { return candidate }
        let ext = (name as NSString).pathExtension
        let base = (name as NSString).deletingPathExtension
        var i = 1
        repeat {
            let n = base + suffix + (i > 1 ? " \(i)" : "") + (ext.isEmpty ? "" : ".\(ext)")
            candidate = dir.appendingPathComponent(n)
            i += 1
        } while fm.fileExists(atPath: candidate.path)
        return candidate
    }

    static func copy(_ urls: [URL], into dir: URL) throws {
        let target = dir.standardizedFileURL.path
        for u in urls where Paths.same(target, u.standardizedFileURL.path) || Paths.relative(target, to: u.standardizedFileURL.path) != nil {
            throw CopyIntoItselfError(name: u.lastPathComponent)
        }
        for u in urls {
            let dest = u.deletingLastPathComponent().standardizedFileURL == dir.standardizedFileURL
                ? uniqueURL(for: u.lastPathComponent, in: dir)
                : uniqueURL(for: u.lastPathComponent, in: dir, suffix: " 2")
            try fm.copyItem(at: u, to: dest)
        }
    }

    static func move(_ urls: [URL], into dir: URL) throws {
        for u in urls {
            let target = dir.standardizedFileURL
            // can't move a folder into itself / where it already is
            if u.standardizedFileURL == target || target.path.hasPrefix(u.standardizedFileURL.path + "/") { continue }
            if u.deletingLastPathComponent().standardizedFileURL == target { continue }
            try fm.moveItem(at: u, to: uniqueURL(for: u.lastPathComponent, in: dir, suffix: " 2"))
        }
    }

    static func newFolder(in dir: URL) throws -> URL {
        let u = uniqueURL(for: "nuova cartella", in: dir, suffix: "")
        try fm.createDirectory(at: u, withIntermediateDirectories: false)
        return u
    }

    static func newFile(in dir: URL) throws -> URL {
        let u = uniqueURL(for: "senza titolo.txt", in: dir, suffix: "")
        guard fm.createFile(atPath: u.path, contents: Data()) else { throw CocoaError(.fileWriteUnknown) }
        return u
    }

    /// Throws the reason, written for the user.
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

    static func rename(_ url: URL, to newName: String) throws -> URL {
        let dest = url.deletingLastPathComponent().appendingPathComponent(newName)
        try fm.moveItem(at: url, to: dest)
        return dest
    }
}
