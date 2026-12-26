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
        let v = try? url.resourceValues(forKeys: [.isDirectoryKey, .isPackageKey, .contentModificationDateKey, .fileSizeKey])
        isPackage = v?.isPackage ?? false
        isDirectory = (v?.isDirectory ?? false) && !isPackage
        modified = v?.contentModificationDate
        size = v?.fileSize.map(Int64.init)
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
        let urls = (try? FileManager.default.contentsOfDirectory(
            at: dir, includingPropertiesForKeys: [.isDirectoryKey, .contentModificationDateKey, .fileSizeKey], options: opts)) ?? []
        return urls
            .filter { $0.lastPathComponent != ".DS_Store" }
            .map { FileNode(url: $0, showHidden: showHidden) }
            .sorted {
                if $0.isDirectory != $1.isDirectory { return $0.isDirectory }
                return $0.name.localizedStandardCompare($1.name) == .orderedAscending
            }
    }

    /// Every file of a project with this text in its name, except in folders of generated or downloaded files. Stops at 500.
    static func search(_ text: String, in root: URL, showHidden: Bool) -> [FileNode] {
        let skip: Set<String> = ["node_modules", ".git", "build", "DerivedData", ".build", "Pods", ".venv", "__pycache__"]
        var found: [FileNode] = []
        let opts: FileManager.DirectoryEnumerationOptions = showHidden ? [.skipsPackageDescendants] : [.skipsHiddenFiles, .skipsPackageDescendants]
        guard let en = FileManager.default.enumerator(at: root, includingPropertiesForKeys: [.isDirectoryKey], options: opts) else { return [] }
        while found.count < 500, let u = en.nextObject() as? URL {
            if skip.contains(u.lastPathComponent) { en.skipDescendants(); continue }
            if u.lastPathComponent.localizedCaseInsensitiveContains(text) { found.append(FileNode(url: u, showHidden: showHidden)) }
        }
        return found
    }

    static func == (a: FileNode, b: FileNode) -> Bool { a.url == b.url && a.modified == b.modified }
    func hash(into h: inout Hasher) { h.combine(url) }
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

    static func rename(_ url: URL, to newName: String) throws -> URL {
        let dest = url.deletingLastPathComponent().appendingPathComponent(newName)
        try fm.moveItem(at: url, to: dest)
        return dest
    }
}
