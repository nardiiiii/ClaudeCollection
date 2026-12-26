import SwiftUI
import AppKit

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
        for root in roots { visit(URL(fileURLWithPath: root), root: root, location: "", roots: Set(roots), into: &found) }
        return found
    }

    private static func visit(_ dir: URL, root: String, location: String, roots: Set<String>, into found: inout [Project]) {
        guard !Task.isCancelled else { return }
        let path = dir.standardizedFileURL.path
        let isRoot = path == root
        // A root nested in another one is listed only once, as a root.
        guard isRoot || !roots.contains(path) else { return }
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
            found.append(Project(name: name, path: path, root: root, location: location, isContainer: isContainer, chats: chats))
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

    /// Symbolic links are not reported as directories, so they are never followed.
    private static func subfolders(in entries: [URL]) -> [URL] {
        entries.filter { url in
            guard url.lastPathComponent != "node_modules",
                  let v = try? url.resourceValues(forKeys: [.isDirectoryKey, .isPackageKey, .isHiddenKey]) else { return false }
            return v.isDirectory == true && v.isPackage != true && v.isHidden != true
                && url.standardizedFileURL.path != homeLibrary
        }
    }
}

// MARK: - Launcher

enum Launcher {
    static let knownBinaries = ["~/.local/bin/claude", "/opt/homebrew/bin/claude", "/usr/local/bin/claude", "~/.claude/local/claude"]
        .map { NSString(string: $0).expandingTildeInPath }
    static var claudeBinary: String {
        knownBinaries.first { FileManager.default.isExecutableFile(atPath: $0) } ?? "claude"
    }

    static func shellQuote(_ s: String) -> String { "'" + s.replacingOccurrences(of: "'", with: "'\\''") + "'" }
    static func asQuote(_ s: String) -> String {
        "\"" + s.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"") + "\""
    }

    static func open(projectPath: String, args: [String], terminal: TerminalApp, extraFlags: String) {
        var parts = [shellQuote(claudeBinary)] + args.map(shellQuote)
        let flags = extraFlags.trimmingCharacters(in: .whitespaces)
        if !flags.isEmpty { parts.append(flags) }
        let cmd = "cd \(shellQuote(projectPath)) && clear && \(parts.joined(separator: " "))"
        let script: String
        switch terminal {
        case .app:
            return // not a terminal: see Store.openInApp
        case .terminal:
            script = """
            tell application "Terminal"
                activate
                do script \(asQuote(cmd))
            end tell
            """
        case .iterm:
            script = """
            tell application "iTerm"
                activate
                set w to (create window with default profile)
                tell current session of w to write text \(asQuote(cmd))
            end tell
            """
        }
        var err: NSDictionary?
        NSAppleScript(source: script)?.executeAndReturnError(&err)
        if let err {
            let alert = NSAlert()
            alert.messageText = "Impossibile aprire \(terminal.label)"
            alert.informativeText = "\(err[NSAppleScript.errorMessage] ?? err)\n\nControlla Impostazioni di Sistema → Privacy e sicurezza → Automazione."
            alert.runModal()
        }
    }
}

// MARK: - Store

@MainActor
final class Store: ObservableObject {
    /// Base folders, one per line. The key is singular because it used to hold a single path.
    @AppStorage("rootPath") var rootsRaw: String = ""
    /// Paths of the collapsed sidebar folders, one per line.
    @AppStorage("collapsedFolders") var collapsedRaw: String = ""
    @AppStorage("flatSidebar") var flatSidebar: Bool = false
    /// Empty until the user chooses.
    @AppStorage("terminal") var terminalRaw: String = ""
    @AppStorage("extraFlags") var extraFlags: String = ""
    @AppStorage("favorites") var favoritesRaw: String = ""
    @AppStorage("detailTab") var detailTab: DetailTab = .chats

    @Published var projects: [Project] = []
    @Published var loading = false
    @Published var selectedPath: String? {
        didSet { if selectedPath != oldValue { loadChats() } }
    }
    /// Chats of the projects opened so far, by project path.
    @Published private(set) var sessions: [String: [ChatSession]] = [:]
    @Published var showNewProject = false
    @Published var wantsSettings = false

    let chats = ChatManager(cache: .standard)
    let limits: LimitStore
    let git = GitStore()
    let notifier = Notifier()
    /// Set by a view, the only place where SwiftUI provides it.
    var openMainWindow: () -> Void = {}
    /// Project whose chat is about to appear: the first time, finding Claude takes a second.
    @Published private(set) var openingPath: String?
    private var acceptedOldVersion = false

    init() {
        limits = LimitStore(fileURL: LimitStore.defaultFileURL, read: { [chats] in await chats.readLimits() },
                            isInForeground: { NSApplication.shared.isActive })
        AppDelegate.store = self
        chats.isDisplayed = { [weak self] in self?.isDisplayed($0) ?? false }
        chats.onEvent = { [weak self] in self?.chatChanged($0, $1) }
        notifier.onOpen = { [weak self] in self?.showChat(id: $0) }
        Task { _ = await chats.installation() } // ready before the first chat
        chats.onLimits = { [weak self] in self?.limits.receive($0, account: $1) }
        limits.start()
    }

    var terminal: TerminalApp? { TerminalApp(rawValue: terminalRaw) }
    var favorites: Set<String> { Set(favoritesRaw.split(separator: "\n").map(String.init)) }
    var selected: Project? { projects.first { $0.path == selectedPath } }

    var roots: [String] { rootsRaw.split(separator: "\n").map { URL(fileURLWithPath: String($0)).standardizedFileURL.path } }
    var collapsed: Set<String> { Set(collapsedRaw.split(separator: "\n").map(String.init)) }

    func toggleCollapsed(_ path: String) {
        collapsedRaw = collapsed.symmetricDifference([path]).sorted().joined(separator: "\n")
    }
    func expandAll() { collapsedRaw = "" }
    /// A single root stays open, otherwise the sidebar would be left with one row.
    func collapseAll() {
        let keepRoot = roots.count == 1
        collapsedRaw = projects.filter { $0.isContainer && !(keepRoot && $0.isRoot) }.map(\.path).sorted().joined(separator: "\n")
    }

    func isFavorite(_ p: Project) -> Bool { favorites.contains(p.path) }

    func toggleFavorite(_ p: Project) {
        var f = favorites
        if f.contains(p.path) { f.remove(p.path) } else { f.insert(p.path) }
        favoritesRaw = f.sorted().joined(separator: "\n")
        objectWillChange.send()
    }

    private var reloadTask: Task<Void, Never>?

    func reload() {
        git.refresh()
        reloadTask?.cancel()
        let roots = roots
        guard !roots.isEmpty else { projects = []; loading = false; return }
        loading = true
        reloadTask = Task.detached {
            let list = ProjectScanner.scan(roots: roots)
            await MainActor.run {
                guard !Task.isCancelled else { return } // replaced by a newer reload
                let files = Set(list.flatMap(\.chats))
                self.chatMeta = self.chatMeta.filter { files.contains($0.key) }
                let known = self.withoutEmptyChats(list)
                if known != self.projects { self.projects = known }
                if self.selected == nil {
                    self.selectedPath = list.max { ($0.lastActivity ?? .distantPast) < ($1.lastActivity ?? .distantPast) }?.path
                }
                self.loading = false
                self.loadChats()
            }
        }
    }

    /// Files already read. Those that changed since are read again, because their key is different.
    private var chatMeta: [ChatFile: ChatMeta] = [:]
    private var chatsTask: Task<Void, Never>?

    /// Reads the chats of the selected project only: reading those of every project takes seconds.
    private func loadChats() {
        chatsTask?.cancel()
        guard let project = selected else { return }
        let unread = project.chats.filter { chatMeta[$0] == nil }
        chatsTask = Task.detached {
            var read: [ChatFile: ChatMeta] = [:]
            for file in unread {
                guard !Task.isCancelled else { return }
                read[file] = SessionScanner.readMeta(file.url)
            }
            let result = read
            await MainActor.run {
                guard !Task.isCancelled else { return } // another project was selected, or a reload finished
                self.chatMeta.merge(result) { $1 }
                let list: [ChatSession] = project.chats.compactMap { file in
                    guard let meta = self.chatMeta[file], let title = meta.title ?? meta.lastPrompt else { return nil }
                    return ChatSession(id: file.id, title: title, lastPrompt: meta.lastPrompt, modified: file.modified)
                }
                if self.sessions[project.path] != list { self.sessions[project.path] = list }
                let known = self.withoutEmptyChats(self.projects)
                if known != self.projects { self.projects = known }
            }
        }
    }

    private func withoutEmptyChats(_ list: [Project]) -> [Project] {
        list.map { project in
            var project = project
            project.chats.removeAll { chatMeta[$0]?.isEmpty == true }
            return project
        }
    }

    func addRoots() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = true
        panel.prompt = "Scegli"
        panel.message = "Seleziona una o più cartelle che contengono i tuoi progetti Claude"
        guard panel.runModal() == .OK else { return }
        var list = roots
        for path in panel.urls.map(\.standardizedFileURL.path) where !list.contains(path) { list.append(path) }
        rootsRaw = list.joined(separator: "\n")
        reload()
    }

    /// Only stops listing it: nothing on disk changes.
    func removeRoot(_ path: String) {
        rootsRaw = roots.filter { $0 != path }.joined(separator: "\n")
        reload()
    }

    func createProject(named name: String, in root: String) -> String? {
        let trimmed = name.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty, !root.isEmpty else { return nil }
        let url = URL(fileURLWithPath: root).appendingPathComponent(trimmed)
        do {
            try FileManager.default.createDirectory(at: url, withIntermediateDirectories: false)
            // Without a marker the scanner would not recognize the new folder as a project.
            try "# \(trimmed)\n".write(to: url.appendingPathComponent("CLAUDE.md"), atomically: true, encoding: .utf8)
            reload()
            return url.standardizedFileURL.path
        } catch {
            NSAlert(error: error).runModal()
            return nil
        }
    }

    func newChat(_ p: Project) { launch(p.path, .new) }
    func continueLast(_ p: Project) {
        // Some files are not chats, and that is known only after reading them.
        let last = p.chats.first { !(chatMeta[$0] ?? SessionScanner.readMeta($0.url)).isEmpty }
        if let last { resume(p, last.id) }
    }
    func resume(_ p: Project, _ chatID: String) {
        launch(p.path, .resume(id: chatID, title: sessions[p.path]?.first { $0.id == chatID }?.title))
    }
    func pickResume(_ p: Project) { launch(p.path, .pick) }

    /// Every chat starts here, whatever button it comes from.
    func launch(_ path: String, _ request: ChatRequest) {
        guard let destination = terminal ?? LaunchDialogs.askDestination() else { return }
        if terminal == nil { terminalRaw = destination.rawValue }
        if destination == .app {
            openInApp(path, request)
        } else {
            Launcher.open(projectPath: path, args: request.arguments, terminal: destination, extraFlags: extraFlags)
        }
    }

    private func openInApp(_ path: String, _ request: ChatRequest) {
        var session: String?, title: String?
        switch request {
        case .new: break
        case .resume(let id, let name): (session, title) = (id, name)
        case .pick: return // the chat list does this job
        }
        if let session, chats.chat(id: session) != nil { showChat(id: session); return }
        guard openingPath == nil else { return }
        openingPath = path
        Task {
            defer { openingPath = nil }
            let installation = await chats.installation()
            switch chats.obstacle(path: path, installation: installation) {
            case nil: break
            case .untrusted:
                guard LaunchDialogs.confirmTrust(path) else { return }
                FolderTrust.trust(path)
            case let obstacle?:
                if LaunchDialogs.explain(obstacle, path: path) { showSettings() }
                return
            }
            guard let installation else { return }
            if installation.isOutdated, !acceptedOldVersion {
                guard LaunchDialogs.confirmOutdated(installation.version ?? "") else { return }
                acceptedOldVersion = true
            }
            let chat = chats.open(path: path, session: session, title: title, installation: installation)
            showChat(id: chat.id)
            notifier.requestPermission()
        }
    }

    /// Brings a chat on screen, even if the window was closed.
    func showChat(id: String) {
        guard let chat = chats.show(id: id) else { return }
        openMainWindow()
        NSApp.activate()
        selectedPath = chat.projectPath
        detailTab = .chats
        notifier.clear(chatID: id)
    }

    private func showSettings() {
        openMainWindow()
        wantsSettings = true
    }

    private func isDisplayed(_ chat: LiveChat) -> Bool {
        detailTab == .chats && selectedPath == chat.projectPath && chats.visible[chat.projectPath] == chat.id
            && NSApp.windows.contains { $0.isVisible && $0.identifier?.rawValue.hasPrefix("main") == true }
    }

    private func chatChanged(_ chat: LiveChat, _ event: LiveChat.Event) {
        if event == .finished || event == .failed {
            refreshSessions(of: chat.projectPath)
            git.chatFinished(in: chat.projectPath)
        }
        if Notifier.shouldNotify(event, isInFront: NSApp.isActive && isDisplayed(chat)) {
            notifier.notify(event, chatID: chat.id, title: chat.title, project: URL(fileURLWithPath: chat.projectPath).lastPathComponent)
        }
    }

    /// Only this project: a full reload walks through every folder.
    private func refreshSessions(of path: String) {
        Task {
            let files = await Task.detached { SessionScanner.chats(for: path) }.value
            guard let i = projects.firstIndex(where: { $0.path == path }) else { return }
            projects[i].chats = files.filter { chatMeta[$0]?.isEmpty != true }
            if selectedPath == path { loadChats() }
        }
    }

    static func copy(_ s: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(s, forType: .string)
    }
    static func reveal(_ path: String) {
        NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: path)])
    }
    static let vscodeURL = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.microsoft.VSCode")
    static func openInVSCode(_ path: String) {
        guard let app = vscodeURL else { return }
        NSWorkspace.shared.open([URL(fileURLWithPath: path)], withApplicationAt: app, configuration: NSWorkspace.OpenConfiguration())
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
                let path = parent.map { ($0 as NSString).appendingPathComponent(name) } ?? name // roots are keyed by path
                let children = nodes(sub, path)
                let activity = ([sub.project?.lastActivity].compactMap { $0 } + children.map(\.lastActivity)).max()
                return SidebarNode(id: ID(path: path), name: (path as NSString).lastPathComponent, project: sub.project,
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

/// Expand arrow, or an equal empty space so that rows of the same level stay aligned.
struct SidebarArrow: View {
    let name: String
    /// nil when there is nothing to expand.
    let expanded: Bool?
    let toggle: () -> Void

    var body: some View {
        if let expanded {
            Button(action: toggle) {
                Image(systemName: "chevron.right")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(Color(nsColor: .secondaryLabelColor)) // .secondary can turn white on the light sidebar
                    .rotationEffect(.degrees(expanded ? 90 : 0))
                    .frame(width: 14, height: 20)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(expanded ? "Comprimi \(name)" : "Espandi \(name)")
        } else {
            Color.clear.frame(width: 14, height: 1).accessibilityHidden(true)
        }
    }
}

// MARK: - Root view

extension NSImage {
    /// Official Claude logo, from Simple Icons (https://simpleicons.org/?q=claude).
    static let claudeLogo: NSImage = {
        let svg = #"<svg role="img" viewBox="0 0 24 24" xmlns="http://www.w3.org/2000/svg"><title>Claude</title><path d="m4.7144 15.9555 4.7174-2.6471.079-.2307-.079-.1275h-.2307l-.7893-.0486-2.6956-.0729-2.3375-.0971-2.2646-.1214-.5707-.1215-.5343-.7042.0546-.3522.4797-.3218.686.0608 1.5179.1032 2.2767.1578 1.6514.0972 2.4468.255h.3886l.0546-.1579-.1336-.0971-.1032-.0972L6.973 9.8356l-2.55-1.6879-1.3356-.9714-.7225-.4918-.3643-.4614-.1578-1.0078.6557-.7225.8803.0607.2246.0607.8925.686 1.9064 1.4754 2.4893 1.8336.3643.3035.1457-.1032.0182-.0728-.164-.2733-1.3539-2.4467-1.445-2.4893-.6435-1.032-.17-.6194c-.0607-.255-.1032-.4674-.1032-.7285L6.287.1335 6.6997 0l.9957.1336.419.3642.6192 1.4147 1.0018 2.2282 1.5543 3.0296.4553.8985.2429.8318.091.255h.1579v-.1457l.1275-1.706.2368-2.0947.2307-2.6957.0789-.7589.3764-.9107.7468-.4918.5828.2793.4797.686-.0668.4433-.2853 1.8517-.5586 2.9021-.3643 1.9429h.2125l.2429-.2429.9835-1.3053 1.6514-2.0643.7286-.8196.85-.9046.5464-.4311h1.0321l.759 1.1293-.34 1.1657-1.0625 1.3478-.8804 1.1414-1.2628 1.7-.7893 1.36.0729.1093.1882-.0183 2.8535-.607 1.5421-.2794 1.8396-.3157.8318.3886.091.3946-.3278.8075-1.967.4857-2.3072.4614-3.4364.8136-.0425.0304.0486.0607 1.5482.1457.6618.0364h1.621l3.0175.2247.7892.522.4736.6376-.079.4857-1.2142.6193-1.6393-.3886-3.825-.9107-1.3113-.3279h-.1822v.1093l1.0929 1.0686 2.0035 1.8092 2.5075 2.3314.1275.5768-.3218.4554-.34-.0486-2.2039-1.6575-.85-.7468-1.9246-1.621h-.1275v.17l.4432.6496 2.3436 3.5214.1214 1.0807-.17.3521-.6071.2125-.6679-.1214-1.3721-1.9246L14.38 17.959l-1.1414-1.9428-.1397.079-.674 7.2552-.3156.3703-.7286.2793-.6071-.4614-.3218-.7468.3218-1.4753.3886-1.9246.3157-1.53.2853-1.9004.17-.6314-.0121-.0425-.1397.0182-1.4328 1.9672-2.1796 2.9446-1.7243 1.8456-.4128.164-.7164-.3704.0667-.6618.4008-.5889 2.386-3.0357 1.4389-1.882.929-1.0868-.0062-.1579h-.0546l-6.3385 4.1164-1.1293.1457-.4857-.4554.0608-.7467.2307-.2429 1.9064-1.3114Z"/></svg>"#
        let image = NSImage(data: Data(svg.utf8)) ?? NSImage()
        image.size = NSSize(width: 15, height: 15)
        image.isTemplate = true
        return image
    }()
}

enum DetailTab: String, CaseIterable, Identifiable {
    case chats, files, git
    var id: String { rawValue }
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

struct ContentView: View {
    @EnvironmentObject var store: Store
    @Environment(\.openWindow) private var openWindow
    @Environment(\.openSettings) private var openSettings
    @State private var search = ""
    @State private var columnVisibility = NavigationSplitViewVisibility.all
    @AppStorage("sortMode") private var sort: SortMode = .recent

    private func sorted(_ list: [Project]) -> [Project] {
        list.sorted {
            sort.precedes(($0.name, $0.lastActivity ?? .distantPast), ($1.name, $1.lastActivity ?? .distantPast))
        }
    }

    private func toggleCollapsed(_ node: SidebarNode) {
        guard search.isEmpty else { return } // while searching every level stays open
        withAnimation(.snappy) { store.toggleCollapsed(node.id.path) }
    }

    private func matches(_ p: Project) -> Bool {
        search.isEmpty || p.name.localizedCaseInsensitiveContains(search) || p.location.localizedCaseInsensitiveContains(search)
    }

    /// Rows of the tree: the matching projects plus the containers above them.
    private func treeRows(_ matching: [Project]) -> [(node: SidebarNode, depth: Int)] {
        let shown = search.isEmpty ? matching : store.projects.filter { c in
            matches(c) || (c.isContainer && matching.contains { $0.path.hasPrefix(c.path + "/") })
        }
        let tree = SidebarNode.tree(shown.filter { !store.isFavorite($0) }, sort: sort)
        return SidebarNode.visible(tree, collapsed: search.isEmpty ? store.collapsed : [])
    }

    var body: some View {
        Group {
            if store.roots.isEmpty {
                WelcomeView()
            } else {
                NavigationSplitView(columnVisibility: $columnVisibility) {
                    sidebar
                } detail: {
                    if let p = store.selected {
                        ProjectDetail(project: p).id(p.path)
                    } else {
                        ContentUnavailableView {
                            Label("Nessun progetto selezionato", systemImage: "sidebar.left")
                        } description: {
                            Text("Scegli un progetto dalla barra laterale per vedere le sue chat.")
                        }
                    }
                }
                .sheet(isPresented: $store.showNewProject) { NewProjectSheet() }
                .toolbar {
                    if columnVisibility == .detailOnly {
                        ToolbarItem(placement: .navigation) { LimitsCompactButton(limits: store.limits) }
                    }
                }
            }
        }
        .onAppear {
            store.openMainWindow = { openWindow(id: "main") }
            store.reload()
        }
        .onChange(of: store.wantsSettings) {
            if store.wantsSettings { store.wantsSettings = false; openSettings() }
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            store.reload()
            store.limits.becameActive()
        }
    }

    private var sidebar: some View {
        let filtered = store.projects.filter(matches)
        let favs = sorted(filtered.filter { store.isFavorite($0) })
        // Above the list, not over it: the panel has no background, and the rows would scroll behind its text.
        return VStack(spacing: 0) {
            LimitsPanel(limits: store.limits)
                .padding(.horizontal, 10)
            SearchField(placeholder: "Cerca", text: $search)
                .padding(.horizontal, 10)
                .padding(.vertical, 8)
            List(selection: $store.selectedPath) {
                if !favs.isEmpty {
                    Section("Preferiti") { ForEach(favs) { flatRow($0) } }
                }
                Section(favs.isEmpty ? "Progetti" : "Altri progetti") {
                    if store.flatSidebar {
                        ForEach(sorted(filtered.filter { !store.isFavorite($0) && $0.showsInFlatLists })) { flatRow($0) }
                    } else {
                        ForEach(treeRows(filtered), id: \.node.id) { treeRow($0.node, depth: $0.depth) }
                    }
                }
            }
            .listStyle(.sidebar)
            // On the list itself, so that its rows scroll under the panel and blur.
            .safeAreaInset(edge: .bottom, spacing: 0) { OpenChatsPanel() }
            .clipped()
        }
        .overlay {
            if filtered.isEmpty && !search.isEmpty {
                ContentUnavailableView.search(text: search)
            } else if store.projects.isEmpty && !store.loading {
                ContentUnavailableView {
                    Label("Nessun progetto trovato", systemImage: "folder.badge.questionmark")
                } description: {
                    Text("Un progetto è una cartella con un CLAUDE.md, AGENTS.md o README.md, un repository Git, un manifest come package.json o una chat di Claude.")
                }
            }
        }
        .navigationSplitViewColumnWidth(min: 220, ideal: 260, max: 360)
        .toolbar {
            ToolbarItem(placement: .automatic) {
                Menu {
                    Picker("Ordina per", selection: $sort) {
                        ForEach(SortMode.allCases) { Text($0.rawValue).tag($0) }
                    }
                    .pickerStyle(.inline)
                    if !store.flatSidebar {
                        Divider()
                        Button("Espandi tutto", systemImage: "chevron.down") { withAnimation(.snappy) { store.expandAll() } }
                        Button("Comprimi tutto", systemImage: "chevron.right") { withAnimation(.snappy) { store.collapseAll() } }
                    }
                } label: {
                    Label("Opzioni elenco", systemImage: "line.3.horizontal.decrease")
                }
                .help("Ordina, espandi o comprimi l'elenco")
            }
            ToolbarItem(placement: .automatic) {
                Button { store.showNewProject = true } label: {
                    Label("Nuovo progetto", systemImage: "folder.badge.plus")
                }
                .help("Nuovo progetto (⇧⌘N)")
            }
        }
    }

    private func flatRow(_ p: Project) -> some View {
        ProjectRow(project: p, location: [store.roots.count > 1 && !p.isRoot ? p.rootName : "", p.location].filter { !$0.isEmpty }.joined(separator: "/"))
            .badge(p.chats.count)
            .tag(p.path)
            .contextMenu { projectMenu(p) }
    }

    private func treeRow(_ node: SidebarNode, depth: Int) -> some View {
        let open = !search.isEmpty || !store.collapsed.contains(node.id.path)
        return HStack(spacing: 4) {
            SidebarArrow(name: node.name, expanded: node.children.isEmpty ? nil : open) { toggleCollapsed(node) }
            if let p = node.project {
                ProjectRow(project: p, location: nil)
            } else {
                // Its selectable row is among the favorites: a click selects that one.
                Label(node.name, systemImage: "square.grid.2x2")
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
                    .onTapGesture { store.selectedPath = node.id.path }
            }
        }
        .padding(.leading, CGFloat(depth) * 14)
        .badge(node.project?.chats.count ?? 0)
        .tag(node.project?.path ?? "")
        .selectionDisabled(node.project == nil)
        .contextMenu { if let p = node.project { projectMenu(p) } }
    }

    @ViewBuilder private func projectMenu(_ p: Project) -> some View {
        Button("Nuova chat", systemImage: "plus.bubble") { store.newChat(p) }
        Button("Continua ultima chat", systemImage: "arrow.uturn.forward") { store.continueLast(p) }
            .disabled(p.chats.isEmpty)
        Divider()
        Button(store.isFavorite(p) ? "Rimuovi dai preferiti" : "Aggiungi ai preferiti",
               systemImage: store.isFavorite(p) ? "star.slash" : "star") { store.toggleFavorite(p) }
        Button("Mostra nel Finder", systemImage: "folder") { Store.reveal(p.path) }
        if Store.vscodeURL != nil {
            Button("Apri in VS Code", systemImage: "chevron.left.forwardslash.chevron.right") { Store.openInVSCode(p.path) }
        }
        Button("Copia percorso", systemImage: "doc.on.doc") { Store.copy(p.path) }
    }
}

struct ProjectRow: View {
    @EnvironmentObject var chats: ChatManager
    let project: Project
    /// Shown in flat lists; nil in the tree, where the indentation already shows it.
    let location: String?

    private var caption: String? {
        // In the tree an unused container is just a level: a caption would only add noise.
        if location == nil && project.isContainer && project.chats.isEmpty { return nil }
        let activity = project.lastActivity.map { $0.formatted(.relative(presentation: .named)) } ?? "Nessuna chat"
        return [location ?? "", activity].filter { !$0.isEmpty }.joined(separator: " · ")
    }

    private var icon: String {
        (project.isContainer ? "square.grid.2x2" : "folder") + (project.chats.isEmpty ? "" : ".fill")
    }

    var body: some View {
        Label {
            HStack(spacing: 6) {
                VStack(alignment: .leading, spacing: 1) {
                    Text(project.name).lineLimit(1)
                    if let caption {
                        Text(caption)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }
                Spacer(minLength: 0)
                if let activity = chats.activity[project.path] { ActivityIndicator(activity: activity) }
            }
        } icon: {
            Image(systemName: icon)
        }
        .padding(.vertical, 2)
    }
}

// MARK: - Detail

struct ProjectDetail: View {
    @EnvironmentObject var store: Store
    @EnvironmentObject var chats: ChatManager
    let project: Project
    @State private var showPath = false
    @State private var copiedPath = false

    private var allSessions: [ChatSession] { store.sessions[project.path] ?? [] }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if store.detailTab == .chats, let chat = chats.visibleChat(in: project.path) {
                ChatView(chat: chat, project: project)
            } else {
                VStack(alignment: .leading, spacing: 16) {
                    header
                    actions
                }
                .padding(.horizontal, 32)
                .padding(.top, 20)
                .padding(.bottom, 16)

                Divider()

                switch store.detailTab {
                case .chats:
                    ScrollView {
                        ChatListPanel(project: project)
                            .padding(.horizontal, 32)
                            .padding(.vertical, 22)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                case .files:
                    FileBrowser(rootPath: project.path)
                case .git:
                    GitView(git: store.git, project: project)
                }
            }
        }
        // Above the content, not in its place: an open chat keeps its state.
        .overlay {
            if store.openingPath == project.path {
                ProgressView("Apertura della chat…")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(.background)
            }
        }
        .navigationTitle(project.name)
        .toolbar(removing: .title)
        .toolbar {
            // With the title removed, nothing else pushes the group to the trailing edge.
            ToolbarSpacer(.flexible, placement: .primaryAction)
            ToolbarItemGroup(placement: .primaryAction) {
                Picker("Vista", selection: $store.detailTab) {
                    Label { Text("Chat") } icon: { Image(nsImage: .claudeLogo) }.tag(DetailTab.chats)
                    Label("File", systemImage: "doc").tag(DetailTab.files)
                    Label("Git", systemImage: "arrow.triangle.branch").tag(DetailTab.git)
                }
                .pickerStyle(.segmented)
                .labelStyle(.iconOnly)
                .help("Passa tra chat (⌘1), file (⌘2) e Git (⌘3)")

                Button { store.reload() } label: {
                    Label("Aggiorna", systemImage: "arrow.clockwise")
                }
                .help("Aggiorna (⌘R)")
            }
        }
    }

    // Header: icon, name, meta, folder actions, favorite, path info
    private var header: some View {
        HStack(alignment: .center, spacing: 14) {
            Image(systemName: project.isContainer ? "square.grid.2x2.fill" : "folder.fill")
                .font(.system(size: 21, weight: .medium))
                .foregroundStyle(.tint)
                .frame(width: 44, height: 44)
                .background(.tint.opacity(0.12), in: RoundedRectangle(cornerRadius: 11, style: .continuous))

            VStack(alignment: .leading, spacing: 2) {
                Text(project.name)
                    .font(.largeTitle.bold())
                    .lineLimit(1)
                    .minimumScaleFactor(0.65)
                    .help(project.name)
                Text(meta)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }

            Spacer(minLength: 12)

            // Two groups: what acts on the folder, and what concerns the project in the app.
            HStack(spacing: 12) {
                HStack(spacing: 2) {
                    headerButton("Mostra nel Finder", shortcut: "⇧⌘R", icon: "folder") { Store.reveal(project.path) }
                    if Store.vscodeURL != nil {
                        headerButton("Apri in VS Code", icon: "chevron.left.forwardslash.chevron.right", size: 11) {
                            Store.openInVSCode(project.path)
                        }
                    }
                    headerButton(copiedPath ? "Percorso copiato" : "Copia percorso", shortcut: "⌥⌘C",
                                 icon: copiedPath ? "checkmark" : "doc.on.doc") {
                        Store.copy(project.path)
                        withAnimation(.snappy) { copiedPath = true }
                        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { withAnimation { copiedPath = false } }
                    }
                }
                HStack(spacing: 2) {
                    headerButton(store.isFavorite(project) ? "Rimuovi dai preferiti" : "Aggiungi ai preferiti", shortcut: "⌘D",
                                 icon: store.isFavorite(project) ? "star.fill" : "star", size: 14,
                                 color: store.isFavorite(project) ? .yellow : .secondary) {
                        withAnimation(.snappy) { store.toggleFavorite(project) }
                    }
                    headerButton("Mostra percorso", icon: "info.circle", size: 15) { showPath.toggle() }
                        .popover(isPresented: $showPath, arrowEdge: .bottom) {
                            PathPopover(path: project.path)
                        }
                }
            }
            .padding(.trailing, -6) // the last icon, not its area, sits on the margin
        }
    }

    // SF Symbols differ in size at the same font size: `size` evens them out, at about 18 points wide or tall.
    private func headerButton(_ title: String, shortcut: String? = nil, icon: String, size: CGFloat = 13,
                              color: Color = .secondary, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: size))
                .foregroundStyle(color)
                .contentTransition(.symbolEffect(.replace))
        }
        .buttonStyle(HeaderIconButtonStyle())
        .help(shortcut.map { "\(title) (\($0))" } ?? title)
        .accessibilityLabel(title)
    }

    private var meta: String {
        let n = project.chats.count
        var chats = n == 0 ? "Nessuna chat" : (n == 1 ? "1 chat" : "\(n) chat")
        if project.isContainer {
            let inside = store.projects.filter { !$0.isContainer && $0.path.hasPrefix(project.path + "/") }.count
            chats = (inside == 1 ? "1 progetto" : "\(inside) progetti") + " · " + chats
        }
        guard let d = project.lastActivity else { return chats }
        return "\(chats) · ultima attività \(d.formatted(.relative(presentation: .named)))"
    }

    // Primary actions. Large and in Liquid Glass by choice of the user, although they are content.
    private var actions: some View {
        HStack(spacing: 10) {
            Button { store.newChat(project) } label: {
                Label("Nuova chat", systemImage: "plus.bubble")
                    .padding(.horizontal, 6)
            }
            .buttonStyle(.glassProminent)
            .help("Nuova chat (⌘N)")

            Button { store.continueLast(project) } label: {
                Label("Continua ultima", systemImage: "arrow.uturn.forward")
                    .padding(.horizontal, 6)
            }
            .disabled(project.chats.isEmpty)
            .help(project.chats.isEmpty ? "Nessuna chat da continuare" : allSessions.first.map { "Riprende: \($0.title)" } ?? "Riprende l'ultima chat")

            if store.terminal != .app {
                Button { store.pickResume(project) } label: {
                    Image(systemName: "list.bullet")
                        .frame(height: 16) // as tall as the text of the other two
                }
                .help("Scegli dal selettore di Claude")
                .accessibilityLabel("Scegli dal selettore di Claude")
            }
        }
        .buttonStyle(.glass)
        .controlSize(.extraLarge)
    }

}

/// An icon without a border, which shows its area under the pointer and when pressed.
private struct HeaderIconButtonStyle: ButtonStyle {
    @State private var hover = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .frame(width: 28, height: 28)
            .background(.primary.opacity(configuration.isPressed ? 0.14 : hover ? 0.07 : 0),
                        in: RoundedRectangle(cornerRadius: 7, style: .continuous))
            .contentShape(Rectangle())
            .onHover { hover = $0 }
    }
}

struct PathPopover: View {
    let path: String

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Percorso")
                .font(.headline)
            Text(path)
                .font(.system(.callout, design: .monospaced))
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
                .padding(10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        }
        .padding(16)
        .frame(width: 380)
    }
}

// MARK: - Sheets & onboarding

struct NewProjectSheet: View {
    @EnvironmentObject var store: Store
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var openChat = true
    @State private var root = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 12) {
                Image(systemName: "folder.badge.plus")
                    .font(.system(size: 22))
                    .foregroundStyle(.tint)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Nuovo progetto").font(.headline)
                    Text("Verrà creata una cartella con un CLAUDE.md in \(URL(fileURLWithPath: root).lastPathComponent).")
                        .font(.callout).foregroundStyle(.secondary)
                }
            }
            TextField("Nome del progetto", text: $name)
                .textFieldStyle(.roundedBorder)
                .onSubmit(create)
            if store.roots.count > 1 {
                Picker("Cartella base", selection: $root) {
                    ForEach(store.roots, id: \.self) { Text(($0 as NSString).abbreviatingWithTildeInPath).tag($0) }
                }
            }
            Toggle("Avvia subito una chat con Claude", isOn: $openChat)
            HStack {
                Spacer()
                Button("Annulla", role: .cancel) { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button("Crea", action: create)
                    .buttonStyle(.borderedProminent)
                    .keyboardShortcut(.defaultAction)
                    .disabled(name.trimmingCharacters(in: .whitespaces).isEmpty)
            }
        }
        .padding(20)
        .frame(width: 400)
        .onAppear { root = store.selected?.root ?? store.roots.first ?? "" }
    }

    private func create() {
        guard let path = store.createProject(named: name, in: root) else { return }
        if openChat {
            store.launch(path, .new)
        }
        store.selectedPath = path
        dismiss()
    }
}

struct WelcomeView: View {
    @EnvironmentObject var store: Store
    var body: some View {
        ContentUnavailableView {
            Label("Benvenuto in ClaudeCollection", systemImage: "folder.badge.plus")
        } description: {
            Text("Scegli una o più cartelle che contengono i tuoi progetti.\nVerranno cercati anche nelle sottocartelle.")
        } actions: {
            Button("Scegli cartelle…") { store.addRoots() }
                .buttonStyle(.glassProminent)
                .controlSize(.large)
        }
    }
}

struct SettingsView: View {
    @EnvironmentObject var store: Store
    @EnvironmentObject var updater: Updater
    @AppStorage(ChatListStyle.key) private var listStyle: ChatListStyle = .popover
    @AppStorage(Notifier.enabledKey) private var notifies = true
    @State private var notificationsDenied = false
    @State private var binary: String?
    var body: some View {
        Form {
            Section("Progetti") {
                ForEach(store.roots, id: \.self) { root in
                    LabeledContent {
                        Button("Rimuovi") { store.removeRoot(root) }
                            .help("Smette di mostrarla: i file non vengono toccati")
                            .accessibilityLabel("Rimuovi \(root)")
                    } label: {
                        Label((root as NSString).abbreviatingWithTildeInPath, systemImage: "folder")
                            .lineLimit(1).truncationMode(.middle)
                            .help(root)
                    }
                }
                Button("Aggiungi cartella…") { store.addRoots() }
            }
            Section("Barra laterale") {
                Toggle("Mostra i progetti in un elenco unico", isOn: $store.flatSidebar)
                Text("Senza livelli. Le cartelle che contengono progetti compaiono solo se hanno già delle chat o sono tra i preferiti.")
                    .font(.callout).foregroundStyle(.secondary)
            }
            Section("Limiti") {
                ActiveHoursSettings(limits: store.limits)
            }
            Section("Claude") {
                Picker("Apri in", selection: $store.terminalRaw) {
                    if store.terminal == nil { Text("Chiedi alla prima chat").tag(store.terminalRaw) }
                    ForEach(TerminalApp.allCases) { Text($0.label).tag($0.rawValue) }
                }
                TextField("Opzioni extra", text: $store.extraFlags, prompt: Text("es. --model opus"))
                LabeledContent("Eseguibile") {
                    Text(((binary ?? Launcher.claudeBinary) as NSString).abbreviatingWithTildeInPath)
                        .font(.callout.monospaced())
                        .foregroundStyle(.secondary)
                        .textSelection(.enabled)
                }
            }
            Section("Chat nell'app") {
                Picker("L'elenco delle chat si apre in", selection: $listStyle) {
                    ForEach(ChatListStyle.allCases) { Text($0.label).tag($0) }
                }
                Toggle("Avvisami quando Claude finisce o aspetta una risposta", isOn: $notifies)
                    .onChange(of: notifies) { if notifies { store.notifier.requestPermission() } }
                if notifies && notificationsDenied {
                    Text("macOS blocca le notifiche di questa app. Riattivale in Impostazioni di Sistema → Notifiche.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
            }
            Section("Aggiornamenti") {
                LabeledContent("Versione \(Updater.installedVersion)") {
                    Button("Cerca aggiornamenti…") { updater.checkNow() }
                        .disabled(updater.isChecking || updater.state == .installing)
                }
            }
        }
        .task {
            binary = await store.chats.installation()?.binary
            notificationsDenied = await store.notifier.isDenied()
        }
        .formStyle(.grouped)
        .frame(width: 460)
        .fixedSize(horizontal: false, vertical: true)
    }
}

// MARK: - App

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    static weak var store: Store?

    func applicationDidFinishLaunching(_ notification: Notification) {
        ImageStore.empty()
        Self.store?.notifier.activate()
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard let chats = Self.store?.chats, !chats.chats.isEmpty else { return .terminateNow }
        let busy = chats.busyChats.count
        if busy > 0, !LaunchDialogs.confirmQuit(busy: busy) { return .terminateCancel }
        chats.shutDownAll { sender.reply(toApplicationShouldTerminate: true) }
        return .terminateLater
    }
}

@main
struct ClaudeCollectionApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @StateObject private var store = Store()
    @StateObject private var updater = Updater()

    var body: some Scene {
        Window("ClaudeCollection", id: "main") {
            ContentView()
                .overlay(alignment: .topTrailing) { UpdateNotice().padding(16) }
                .environmentObject(store)
                .environmentObject(updater)
                .environmentObject(store.chats)
                .frame(minWidth: 760, minHeight: 480)
        }
        .defaultSize(width: 1040, height: 680)
        .commands {
            SidebarCommands()
            CommandGroup(after: .appInfo) {
                Button("Cerca aggiornamenti…") { updater.checkNow() }
                    .disabled(updater.isChecking || updater.state == .installing)
            }
            CommandGroup(replacing: .newItem) {
                Button("Nuova chat") { store.selected.map(store.newChat) }
                    .keyboardShortcut("n")
                    .disabled(store.selected == nil)
                ContinueLastCommand(store: store, chats: store.chats)
                Divider()
                Button("Nuovo progetto…") { store.showNewProject = true }
                    .keyboardShortcut("n", modifiers: [.command, .shift])
                    .disabled(store.roots.isEmpty)
            }
            CommandGroup(after: .sidebar) {
                Picker("Vista", selection: $store.detailTab) {
                    Text("Chat").tag(DetailTab.chats).keyboardShortcut("1")
                    Text("File").tag(DetailTab.files).keyboardShortcut("2")
                    Text("Git").tag(DetailTab.git).keyboardShortcut("3")
                }
                .pickerStyle(.inline)
                Divider()
                Button("Espandi tutte le cartelle") { store.expandAll() }
                    .disabled(store.flatSidebar)
                Button("Comprimi tutte le cartelle") { store.collapseAll() }
                    .disabled(store.flatSidebar)
                Divider()
                Button("Aggiorna") { store.reload() }
                    .keyboardShortcut("r")
                Divider()
            }
            CommandMenu("Chat") {
                ChatMenu(store: store, chats: store.chats)
            }
            CommandMenu("Progetto") {
                Button("Mostra nel Finder") { store.selected.map { Store.reveal($0.path) } }
                    .keyboardShortcut("r", modifiers: [.command, .shift])
                    .disabled(store.selected == nil)
                if Store.vscodeURL != nil {
                    Button("Apri in VS Code") { store.selected.map { Store.openInVSCode($0.path) } }
                        .disabled(store.selected == nil)
                }
                Button("Copia percorso") { store.selected.map { Store.copy($0.path) } }
                    .keyboardShortcut("c", modifiers: [.command, .option])
                    .disabled(store.selected == nil)
                Divider()
                Button(store.selected.map { store.isFavorite($0) ? "Rimuovi dai preferiti" : "Aggiungi ai preferiti" } ?? "Aggiungi ai preferiti") {
                    store.selected.map(store.toggleFavorite)
                }
                .keyboardShortcut("d")
                .disabled(store.selected == nil)
            }
        }

        Settings { SettingsView().environmentObject(store).environmentObject(updater) }

        MenuBarExtra("ClaudeCollection", systemImage: "terminal") {
            MenuBarContent().environmentObject(store)
        }
    }
}

struct MenuBarContent: View {
    @EnvironmentObject var store: Store
    @Environment(\.openWindow) private var openWindow

    /// Chats of projects not opened yet have not been read, so only their date is known.
    private func title(of chat: ChatFile, in p: Project) -> String {
        store.sessions[p.path]?.first { $0.id == chat.id }.map { String($0.title.prefix(60)) }
            ?? "Chat del \(chat.modified.formatted(date: .abbreviated, time: .shortened))"
    }

    /// The window may have been closed; only a view can reopen it.
    private func openingWindow(_ action: () -> Void) {
        store.openMainWindow = { openWindow(id: "main") }
        action()
    }

    var body: some View {
        let recent = store.projects
            .filter(\.showsInFlatLists)
            .sorted { ($0.lastActivity ?? .distantPast) > ($1.lastActivity ?? .distantPast) }
            .prefix(10)
        Section("Progetti recenti") {
            ForEach(Array(recent)) { p in
                Menu(p.name) {
                    Button("Nuova chat", systemImage: "plus.bubble") { openingWindow { store.newChat(p) } }
                    Button("Continua ultima chat") { openingWindow { store.continueLast(p) } }.disabled(p.chats.isEmpty)
                    if !p.chats.isEmpty {
                        Divider()
                        ForEach(p.chats.prefix(8)) { chat in
                            Button(title(of: chat, in: p)) { openingWindow { store.resume(p, chat.id) } }
                        }
                    }
                }
            }
        }
        Divider()
        Button("Apri ClaudeCollection") {
            openWindow(id: "main")
            NSApp.activate()
        }
        Button("Aggiorna") { store.reload() }
        Divider()
        Button("Esci") { NSApp.terminate(nil) }.keyboardShortcut("q")
    }
}
