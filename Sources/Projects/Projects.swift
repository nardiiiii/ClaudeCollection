import Foundation

// MARK: - Model

/// A chat known only from its file, not read yet. Date and size are part of its identity,
/// so a chat that has changed no longer matches what was read before.
struct ChatFile: Identifiable, Hashable {
    let url: URL
    let modified: Date
    let sizeBytes: Int64
    var id: String { url.deletingPathExtension().lastPathComponent }
}

/// What reading a chat file yields. Files with neither value are not chats.
struct ChatMeta {
    let title: String?
    let lastPrompt: String?
    var isEmpty: Bool { title == nil && lastPrompt == nil }
}

struct ChatSession: Identifiable, Hashable {
    let id: String
    let title: String
    let lastPrompt: String?
    let modified: Date
}

struct Project: Identifiable, Hashable {
    var id: String { path }
    let name: String
    let path: String
    /// Base folder it was found in.
    let root: String
    /// Folder that contains the project, relative to the root; empty at the first level and for the root itself.
    let location: String
    /// Has projects inside: a chat opened here can work on all of them.
    let isContainer: Bool
    /// Newest first. May include files that turn out not to be chats, until they are read.
    var chats: [ChatFile]
    var lastActivity: Date? { chats.first?.modified }
    var isRoot: Bool { path == root }
    var rootName: String { URL(fileURLWithPath: root).lastPathComponent }
    /// Lists without levels leave out containers that were never used.
    var showsInFlatLists: Bool { !isContainer || !chats.isEmpty }
}

/// Where chats open. The raw values are saved in the preferences.
enum TerminalApp: String, CaseIterable, Identifiable {
    case app = "App"
    case terminal = "Terminal"
    case iterm = "iTerm"
    var id: String { rawValue }
    var label: String {
        switch self {
        case .app: "In questa app"
        case .terminal: "Terminale"
        case .iterm: "iTerm"
        }
    }
}

enum ChatRequest {
    case new, resume(id: String, title: String?)
    /// Claude Code's own chooser, only in an external terminal.
    case pick

    /// Always by id: `--continue` skips the chats that were started inside this app.
    var arguments: [String] {
        switch self {
        case .new: []
        case .resume(let id, _): ["--resume", id]
        case .pick: ["--resume"]
        }
    }
}

// MARK: - Session scanning

enum SessionScanner {
    static let claudeProjectsDir = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent(".claude/projects")

    /// Claude Code encodes the project path by replacing every non‑alphanumeric char with "-".
    static func encode(_ path: String) -> String {
        String(path.map { $0.isASCII && ($0.isLetter || $0.isNumber) ? $0 : "-" })
    }

    /// Only lists the files, without opening them.
    static func chats(for projectPath: String) -> [ChatFile] {
        let dir = claudeProjectsDir.appendingPathComponent(encode(realPath(projectPath)))
        let keys: [URLResourceKey] = [.contentModificationDateKey, .fileSizeKey]
        guard let files = try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: keys) else { return [] }
        return files.filter { $0.pathExtension == "jsonl" }.map { url in
            let vals = try? url.resourceValues(forKeys: Set(keys))
            return ChatFile(url: url, modified: vals?.contentModificationDate ?? .distantPast, sizeBytes: Int64(vals?.fileSize ?? 0))
        }
        .sorted { $0.modified > $1.modified }
    }

    /// Reads only the head and tail of the (possibly huge) jsonl file.
    static func readMeta(_ url: URL) -> ChatMeta {
        guard let h = try? FileHandle(forReadingFrom: url) else { return ChatMeta(title: nil, lastPrompt: nil) }
        defer { try? h.close() }
        let size = (try? h.seekToEnd()) ?? 0
        let tailLen: UInt64 = 512 * 1024
        try? h.seek(toOffset: size > tailLen ? size - tailLen : 0)
        let tail = h.readDataToEndOfFile()
        var title: String? = nil
        var customTitle: String? = nil
        var last: String? = nil
        for line in tail.split(separator: UInt8(ascii: "\n")).reversed() {
            guard let obj = try? JSONSerialization.jsonObject(with: Data(line)) as? [String: Any],
                  let type = obj["type"] as? String else { continue }
            if type == "custom-title", customTitle == nil { customTitle = obj["customTitle"] as? String }
            if type == "ai-title", title == nil { title = obj["aiTitle"] as? String }
            if type == "summary", title == nil { title = obj["summary"] as? String }
            if type == "last-prompt", last == nil { last = obj["lastPrompt"] as? String }
            if customTitle != nil && title != nil && last != nil { break }
        }
        if customTitle == nil && title == nil {
            // fall back to the first real user message in the head of the file
            try? h.seek(toOffset: 0)
            let head = h.readData(ofLength: 256 * 1024)
            for line in head.split(separator: UInt8(ascii: "\n")) {
                guard let obj = try? JSONSerialization.jsonObject(with: Data(line)) as? [String: Any],
                      obj["type"] as? String == "user",
                      let msg = obj["message"] as? [String: Any] else { continue }
                if let s = msg["content"] as? String, !s.hasPrefix("<") { title = s; break }
                if let arr = msg["content"] as? [[String: Any]],
                   let t = arr.first(where: { $0["type"] as? String == "text" })?["text"] as? String,
                   !t.hasPrefix("<") { title = t; break }
            }
        }
        func clean(_ s: String?) -> String? {
            guard let s else { return nil }
            let c = MessageAttachments.title(of: s).replacingOccurrences(of: "\n", with: " ").trimmingCharacters(in: .whitespaces)
            return c.isEmpty ? nil : String(c.prefix(200))
        }
        return ChatMeta(title: clean(customTitle ?? title), lastPrompt: clean(last))
    }
}

// MARK: - Project scanning

enum ProjectScanner {
    /// A folder is a project if it contains any of these (compared case-insensitively).
    private static let markers: Set<String> = [
        "claude.md", "agents.md", "readme.md",
        ".git", ".claude",
        "package.json", "cargo.toml", "pyproject.toml", "requirements.txt", "go.mod", "package.swift",
        "pom.xml", "build.gradle", "build.gradle.kts", "composer.json", "gemfile",
    ]
    private static let markerExtensions: Set<String> = ["xcodeproj", "sln"]
    private static let homeLibrary = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Library").standardizedFileURL.path

    /// Descends from each root and stops at each marked folder. The folders above a project are listed as containers.
    static func scan(roots: [String]) -> [Project] {
        var found: [Project] = []
        for root in roots { visit(URL(fileURLWithPath: root), root: root, location: "", roots: Set(roots.map(Paths.key)), into: &found) }
        return found
    }

    private static func visit(_ dir: URL, root: String, location: String, roots: Set<String>, into found: inout [Project]) {
        guard !Task.isCancelled else { return }
        let path = Paths.native(dir.standardizedFileURL)
        let isRoot = Paths.same(path, root)
        // A root nested in another one is listed only once, as a root.
        guard isRoot || !roots.contains(Paths.key(path)) else { return }
        let content = entries(of: dir)
        let name = dir.lastPathComponent
        let marked = isProject(content)
        let before = found.count
        // The user chose the root as a container, so its own markers don't stop the search.
        if isRoot || !marked {
            let inner = isRoot ? "" : location.isEmpty ? name : "\(location)/\(name)"
            for sub in subfolders(in: content) { visit(sub, root: root, location: inner, roots: roots, into: &found) }
        }
        let isContainer = found.count > before
        let chats = SessionScanner.chats(for: path)
        if marked || isContainer || !chats.isEmpty {
            found.append(Project(name: name, path: isRoot ? root : path, root: root, location: location, isContainer: isContainer, chats: chats))
        }
    }

    private static func isProject(_ entries: [URL]) -> Bool {
        entries.contains {
            markers.contains($0.lastPathComponent.lowercased()) || markerExtensions.contains($0.pathExtension.lowercased())
        }
    }

    /// Hidden files included, since some markers are hidden. Unreadable folders count as empty.
    private static func entries(of dir: URL) -> [URL] {
        (try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: [.isDirectoryKey, .isPackageKey, .isHiddenKey])) ?? []
    }

    #if canImport(Darwin)
    private static func isSkipped(_ url: URL) -> Bool { false }
    #else
    /// Names starting with a dot are hidden everywhere, and junctions look like folders on Windows.
    private static func isSkipped(_ url: URL) -> Bool { url.lastPathComponent.hasPrefix(".") || Paths.isLink(url) }
    #endif

    /// Symbolic links are not reported as directories, so they are never followed.
    private static func subfolders(in entries: [URL]) -> [URL] {
        entries.filter { url in
            guard url.lastPathComponent != "node_modules",
                  let v = try? url.resourceValues(forKeys: [.isDirectoryKey, .isPackageKey, .isHiddenKey]) else { return false }
            return v.isDirectory == true && v.isPackage != true && v.isHidden != true
                && url.standardizedFileURL.path != homeLibrary && !isSkipped(url)
        }
    }
}

enum SortMode: String, CaseIterable, Identifiable {
    case recent = "Attività recente", name = "Nome"
    var id: String { rawValue }

    typealias Key = (name: String, activity: Date)
    func precedes(_ a: Key, _ b: Key) -> Bool {
        if self == .recent && a.activity != b.activity { return a.activity > b.activity }
        return a.name.localizedStandardCompare(b.name) == .orderedAscending
    }
}

// MARK: - Sidebar tree

/// A row of the sidebar tree. `project` is nil for a container shown only to hold its content,
/// because its own row is among the favorites.
struct SidebarNode: Identifiable {
    /// Not a plain String: List would take it for a selection value.
    struct ID: Hashable { let path: String }
    let id: ID
    let name: String
    let project: Project?
    let children: [SidebarNode]
    let lastActivity: Date

    /// The first level holds the roots.
    static func tree(_ projects: [Project], sort: SortMode) -> [SidebarNode] {
        final class Folder {
            var project: Project?
            var subfolders: [String: Folder] = [:]
            func subfolder(_ name: String) -> Folder {
                if let f = subfolders[name] { return f }
                let f = Folder()
                subfolders[name] = f
                return f
            }
        }
        let top = Folder()
        for p in projects {
            var folder = top.subfolder(p.root)
            if !p.isRoot {
                for part in p.location.split(separator: "/").map(String.init) + [p.name] { folder = folder.subfolder(part) }
            }
            folder.project = p
        }
        func nodes(_ folder: Folder, _ parent: String?) -> [SidebarNode] {
            folder.subfolders.map { name, sub in
                let path = parent.map { Paths.join($0, name) } ?? name // roots are keyed by path
                let children = nodes(sub, path)
                let activity = ([sub.project?.lastActivity].compactMap { $0 } + children.map(\.lastActivity)).max()
                return SidebarNode(id: ID(path: path), name: URL(fileURLWithPath: path).lastPathComponent, project: sub.project,
                                   children: children, lastActivity: activity ?? .distantPast)
            }
            .sorted { sort.precedes(($0.name, $0.lastActivity), ($1.name, $1.lastActivity)) }
        }
        return nodes(top, nil)
    }

    /// The rows to show, top to bottom. A flat list because nested DisclosureGroups made List misplace rows.
    static func visible(_ nodes: [SidebarNode], collapsed: Set<String>, depth: Int = 0) -> [(node: SidebarNode, depth: Int)] {
        nodes.flatMap { node in
            [(node, depth)] + (collapsed.contains(node.id.path) ? [] : visible(node.children, collapsed: collapsed, depth: depth + 1))
        }
    }
}

extension Project {
    func matches(_ search: String) -> Bool {
        search.isEmpty || name.localizedCaseInsensitiveContains(search) || location.localizedCaseInsensitiveContains(search)
    }
}

extension [Project] {
    /// The matching projects plus the containers above them.
    func shown(search: String) -> [Project] {
        guard !search.isEmpty else { return self }
        let matching = filter { $0.matches(search) }
        return filter { c in c.matches(search) || (c.isContainer && matching.contains { Paths.relative($0.path, to: c.path) != nil }) }
    }
}
