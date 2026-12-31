import Foundation

/// The names of all the files of a project, read once and then filtered at each letter.
struct FileIndex {
    /// Folders of generated or downloaded files: not searched, and what happens inside them does not refresh the File view.
    static let generated: Set<String> = ["node_modules", ".git", "build", "DerivedData", ".build", "Pods", ".venv", "__pycache__"]
    /// Beyond this, for example with a whole disk, memory is not worth it: the disk is searched instead.
    static let limit = 200_000
    static let maximumResults = 500

    private var folders: [String] = []
    private var files: [(folder: Int, name: String, key: String)] = []
    private(set) var isComplete = true

    /// Whether the File view cares about a change; `path` is relative to the project. A generated folder counts when it appears or goes, not for its content.
    static func matters(_ path: String, namesChanged: Bool) -> Bool {
        let parts = path.split(separator: Character(Paths.separator)).map(String.init)
        guard let last = parts.last, !parts.dropLast().contains(where: generated.contains) else { return false }
        return namesChanged || !generated.contains(last)
    }

    /// nil if cancelled.
    static func read(_ root: String, showHidden: Bool, limit: Int = limit) -> FileIndex? {
        var index = FileIndex()
        walk(root, showHidden: showHidden) { folder, name in
            guard index.files.count < limit else { index.isComplete = false; return false }
            if index.folders.last != folder { index.folders.append(folder) }
            index.files.append((index.folders.count - 1, name, key(name)))
            return true
        }
        return Task.isCancelled ? nil : index
    }

    /// Paths, the nearest to the root first.
    func matches(_ text: String) -> [String] {
        let wanted = Array(Self.key(text).utf8)
        var found: [String] = []
        for file in files where Self.contains(file.key, wanted) {
            found.append(Paths.join(folders[file.folder], file.name))
            if found.count == Self.maximumResults { break }
        }
        return found
    }

    /// The same results, straight from the disk.
    static func matchesOnDisk(_ text: String, in root: String, showHidden: Bool) -> [String] {
        let wanted = Array(key(text).utf8)
        var found: [String] = []
        walk(root, showHidden: showHidden) { folder, name in
            if contains(key(name), wanted) { found.append(Paths.join(folder, name)) }
            return found.count < maximumResults
        }
        return found
    }

    /// One level after the other, until `visit` returns false. Links are not followed: they could loop.
    private static func walk(_ root: String, showHidden: Bool, visit: (_ folder: String, _ name: String) -> Bool) {
        var level = [root]
        while !level.isEmpty {
            var next: [String] = []
            for folder in level {
                if Task.isCancelled { return }
                for entry in Paths.entries(of: folder) where !generated.contains(entry.name) && entry.name != ".DS_Store" {
                    if !showHidden, entry.isHidden || entry.name.hasPrefix(".") { continue }
                    guard visit(folder, entry.name) else { return }
                    if entry.isDirectory, !entry.isPackage, !entry.isLink { next.append(Paths.join(folder, entry.name)) }
                }
            }
            level = next
        }
    }

    /// Without case, and with accents written one way only: the Mac may keep "è" as two characters.
    private static func key(_ name: String) -> String {
        (name.utf8.allSatisfy { $0 < 128 } ? name : name.precomposedStringWithCanonicalMapping).lowercased()
    }

    /// On bytes, because comparing characters takes too long on every letter typed.
    private static func contains(_ key: String, _ wanted: [UInt8]) -> Bool {
        guard let first = wanted.first else { return true }
        var key = key
        return key.withUTF8 { bytes in
            guard bytes.count >= wanted.count else { return false }
            for start in 0...(bytes.count - wanted.count) where bytes[start] == first {
                if (1..<wanted.count).allSatisfy({ bytes[start + $0] == wanted[$0] }) { return true }
            }
            return false
        }
    }
}

/// Keeps the index of the last project searched.
actor FileSearch {
    private struct Reading {
        let id: Int, root: String, showHidden: Bool
        let index: Task<FileIndex?, Never>
    }

    private let limit: Int
    private var reading: Reading?
    private var lastID = 0

    init(limit: Int = FileIndex.limit) { self.limit = limit }

    /// `reread` says that names may have changed since the last search. Empty if another project was searched meanwhile.
    func results(_ text: String, in root: String, showHidden: Bool, reread: Bool) async -> [FileNode] {
        if reread || reading?.root != root || reading?.showHidden != showHidden {
            reading?.index.cancel()
            lastID += 1
            let limit = limit
            reading = Reading(id: lastID, root: root, showHidden: showHidden,
                              index: Task.detached(priority: .userInitiated) { FileIndex.read(root, showHidden: showHidden, limit: limit) })
        }
        // A newer reading of the same project may take the place of the one awaited.
        while let current = reading, current.root == root, current.showHidden == showHidden {
            if let index = await current.index.value { return await Self.nodes(text, index, root, showHidden) }
            if reading?.id == current.id { break }
        }
        return []
    }

    /// Outside the actor, so that a slow search does not hold up the next one.
    @concurrent private static func nodes(_ text: String, _ index: FileIndex, _ root: String, _ showHidden: Bool) async -> [FileNode] {
        let paths = index.isComplete ? index.matches(text) : FileIndex.matchesOnDisk(text, in: root, showHidden: showHidden)
        return paths.map { FileNode(url: URL(fileURLWithPath: $0), showHidden: showHidden) }
    }
}
