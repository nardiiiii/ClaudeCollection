import AppKit
import Combine

/// Where the phone finds what the app shows.
@MainActor
struct PhoneSource {
    var projects: () -> [Project]
    var favorites: () -> Set<String> = { [] }
    var isFlat: () -> Bool = { false }
    var sort: () -> SortMode = { .recent }
    var limits: LimitStore?
    var manager: ChatManager?
    var listChats: @Sendable (String) -> [ChatFile] = { SessionScanner.chats(for: $0) }
    /// Where Claude Code keeps the chats of all the projects.
    var chatFolder = SessionScanner.claudeProjectsDir.path
    /// Projects, favorites or limits are about to change.
    var changes: AnyPublisher<Void, Never> = Empty().eraseToAnyPublisher()
    /// What the Mac shows must follow what a phone did.
    var filesChanged: () -> Void = {}
    var gitChanged: (_ root: String) -> Void = { _ in }
    var setFavorite: (_ path: String, _ isFavorite: Bool) -> Void = { _, _ in }
    /// What the Mac remembers by path follows a folder with a new name.
    var folderMoved: (_ path: String, _ target: String) -> Void = { _, _ in }
    /// A project was created, moved or deleted: returns once the lists know it.
    var projectsChanged: () async -> Void = {}
    /// Only for a folder that the app has just created.
    var trust: (String) -> Void = { FolderTrust.trust($0) }
    /// Where the Mac keeps reviews, sites and issues of the repositories.
    var gitRecords: UserDefaults = .standard
    var trash: (URL) throws -> Void = { try FileOps.trash([$0]) }

    @MainActor var openChats: [LiveChat] { manager?.chats ?? [] }
}

/// What the page of the phone reads. It never changes a file, a chat or a repository (see `PhoneActions`), and never takes a full path from outside.
@MainActor
final class PhoneContent {
    typealias Answer = PhoneServer.Answer
    let source: PhoneSource
    let chatFolders: ChatFolders
    let transfers = PhoneTransfers()
    let attention = PhoneAttention()
    static let gitDefaults = "local.claudeprojects.phone-git"
    /// Chats changed since the Mac listed them, by project. Only for the phones: the Mac refreshes when it becomes active.
    private var newer: [String: [ChatFile]] = [:]
    private var titles: [ChatFile: ChatMeta] = [:]
    private let search = FileSearch()
    private static let notFound = Answer.error("404 Not Found")
    nonisolated private static let pictureTypes = ["png": "image/png", "jpg": "image/jpeg", "jpeg": "image/jpeg", "gif": "image/gif", "webp": "image/webp"]

    init(source: PhoneSource) {
        self.source = source
        chatFolders = ChatFolders(root: source.chatFolder)
        chatFolders.onChange = { [weak self] names in
            guard let self else { return }
            for p in source.projects() where names?.contains(ChatFolders.name(of: p.path)) ?? true { newer[p.path] = source.listChats(p.path) }
        }
    }

    func project(_ id: String?) -> Project? { source.projects().first { Self.id($0.path) == id } }

    func files(of project: Project) -> [ChatFile] { source.listChats(project.path) }

    func isListed(_ chat: String, in project: Project) -> Bool {
        source.openChats.contains { $0.id == chat && Paths.same($0.projectPath, project.path) } || files(of: project).contains { $0.id == chat }
    }

    /// As the Mac lists them, with the chats written since.
    private var projects: [Project] {
        source.projects().map { p in
            guard let files = newer[p.path], let date = files.first?.modified, date > p.lastActivity ?? .distantPast else { return p }
            var p = p
            p.chats = files.filter { titles[$0]?.isEmpty != true }
            return p
        }
    }

    func answer(_ path: String, _ v: [String: String]) async -> Answer {
        if path == "/api/overview" { return .json(overview()) }
        // The iPhone app draws the symbols by itself, but only the Mac has the icons of its files.
        if path == "/api/filetype" {
            return PhoneIcons.file(v["name"] ?? "").map { Answer(type: "image/png", body: $0) } ?? Self.notFound
        }
        // Only what the app itself lists can be asked for.
        guard let project = project(v["project"]) else { return Self.notFound }
        switch path {
        case "/api/chats": return .json(await chats(project))
        case "/api/commands": return commands(project, v["chat"] ?? "")
        case "/api/text": return await text(project, v)
        case "/api/shell": return await shell(project, v)
        case "/api/picture": return await picture(project, v["path"] ?? "")
        case "/api/files": return await files(project, v["path"] ?? "")
        case "/api/file": return await file(project, v)
        case "/api/download": return await download(project, v["path"] ?? "")
        case "/api/search": return await find(project, v["text"] ?? "")
        case "/api/git": return await git(project, v)
        case "/api/git/menu": return await gitMenu(project, v)
        case "/api/git/find": return await gitFind(project, v)
        default: return Self.notFound
        }
    }

    static func id(_ path: String) -> String { Digest.hex(Data(path.utf8), bytes: 12) }

    // MARK: Sidebar

    func overview() -> JSONObject {
        let all = projects, favorites = source.favorites(), sort = source.sort()
        let open = source.openChats
        func ordered(_ list: [Project]) -> [Project] {
            list.sorted { sort.precedes(($0.name, $0.lastActivity ?? .distantPast), ($1.name, $1.lastActivity ?? .distantPast)) }
        }
        let others = all.filter { !favorites.contains($0.path) }
        let rows: [JSONObject] = source.isFlat()
            ? ordered(others.filter(\.showsInFlatLists)).map { ["key": Self.id($0.path), "name": $0.name, "depth": 0, "project": Self.id($0.path), "isFlat": true] }
            : SidebarNode.visible(SidebarNode.tree(others, sort: sort), collapsed: []).map { node, depth in
                ["key": Self.id(node.id.path), "name": node.name, "depth": depth, "project": node.project.map { Self.id($0.path) } ?? NSNull()]
            }
        let roots = Array(Set(all.map(\.root))), manyRoots = roots.count > 1
        var projects: JSONObject = [:]
        for p in all {
            let busy = open.filter { $0.isBusy && Paths.same($0.projectPath, p.path) }
            projects[Self.id(p.path)] = [
                "name": p.name, "path": p.path, "isContainer": p.isContainer, "chats": p.chats.count, "isFavorite": favorites.contains(p.path),
                "location": [manyRoots && !p.isRoot ? p.rootName : "", p.location].filter { !$0.isEmpty }.joined(separator: "/"),
                "inside": p.isContainer ? all.count { !$0.isContainer && $0.path.hasPrefix(p.path + "/") } : 0,
                "isRoot": p.isRoot, "isFixed": ProjectActions.holds(p.path, any: roots),
                "date": p.lastActivity.map(EngineMessages.date) ?? NSNull(),
                "activity": busy.isEmpty ? NSNull() : busy.contains { $0.isWaiting } ? "waiting" : "working" as Any,
            ] as JSONObject
        }
        return [
            "accent": Self.accent, "projects": projects, "rows": rows,
            "favorites": ordered(all.filter { favorites.contains($0.path) }).map { Self.id($0.path) },
            "openChats": open.compactMap { chat -> JSONObject? in
                guard let p = all.first(where: { Paths.same($0.path, chat.projectPath) }) else { return nil }
                return ["id": chat.id, "project": Self.id(p.path), "title": chat.title, "activity": chat.isBusy ? chat.isWaiting ? "waiting" : "working" : NSNull() as Any,
                        "attention": attention.message(of: chat) ?? NSNull()]
            },
            "limits": source.limits.map { EngineMessages.limits($0, now: .now) } ?? NSNull(),
        ]
    }

    private static var accent: String {
        guard let c = NSColor.controlAccentColor.usingColorSpace(.sRGB) else { return "" }
        return String(format: "#%02x%02x%02x", Int(c.redComponent * 255), Int(c.greenComponent * 255), Int(c.blueComponent * 255))
    }

    // MARK: Chats

    /// All of them: the app filters them by itself, at every letter.
    private func commands(_ project: Project, _ chat: String) -> Answer {
        guard let c = source.manager?.chat(id: chat), Paths.same(c.projectPath, project.path) else { return Self.notFound }
        let all = (c.commands ?? []).map { EngineMessages.command($0).merging(["aliases": $0.aliases]) { $1 } }
        return .json(["loading": c.commands == nil, "commands": all])
    }

    func chats(_ project: Project) async -> [JSONObject] {
        let known = titles, list = source.listChats, path = project.path
        let read = await Task.detached { list(path).map { ($0, known[$0] ?? SessionScanner.readMeta($0.url)) } }.value
        for (file, meta) in read { titles[file] = meta }
        let open = source.openChats.filter { Paths.same($0.projectPath, project.path) }
        let busy = Dictionary(open.filter(\.isBusy).map { ($0.id, $0.isWaiting ? "waiting" : "working") }) { $1 }
        let saved: [JSONObject] = read.compactMap { file, meta in
            let live = open.first { $0.id == file.id }
            return (live?.title ?? meta.title ?? meta.lastPrompt).map {
                ["id": file.id, "title": $0, "last": meta.lastPrompt ?? "", "date": EngineMessages.date(file.modified), "activity": busy[file.id] ?? NSNull(), "isOpen": live != nil]
            }
        }
        // A new chat has no file until its first message.
        let written = Set(saved.compactMap { $0["id"] as? String })
        return open.filter { !written.contains($0.id) }.map {
            ["id": $0.id, "title": $0.title, "last": "", "date": EngineMessages.date($0.lastActive), "activity": busy[$0.id] ?? NSNull(), "isOpen": true]
        } + saved
    }

    /// An action of a chat, open in the app or saved.
    func tool(_ item: String, chat: String, in project: Project) async -> ToolCall? {
        func call(_ items: [ChatItem]) -> ToolCall? {
            guard let found = items.last(where: { $0.id == item }), case .tool(let t) = found.content else { return nil }
            return t
        }
        if let open = source.openChats.first(where: { $0.id == chat }), let t = call(open.items) { return t }
        guard let url = files(of: project).first(where: { $0.id == chat })?.url else { return nil }
        let items = await Task.detached { TranscriptReader(url: url)?.previousPage(minimum: 20_000).items ?? [] }.value
        return call(items)
    }

    /// The whole of what a conversation shows shortened.
    private func text(_ project: Project, _ v: [String: String]) async -> Answer {
        guard let chat = v["chat"], let item = v["item"], isListed(chat, in: project) else { return Self.notFound }
        var found: ToolCall?
        if let agent = v["agent"] {
            guard let url = source.manager?.chat(id: chat)?.transcriptURL ?? files(of: project).first(where: { $0.id == chat })?.url else { return Self.notFound }
            found = await Task.detached {
                guard let file = TranscriptReader.agentURL(startedBy: agent, session: url),
                      case .tool(let t)? = TranscriptReader(url: file, isAgent: true)?.previousPage(minimum: 20_000).items.last(where: { $0.id == item })?.content else { return nil }
                return t
            }.value
        } else { found = await tool(item, chat: chat, in: project) }
        guard let t = found else { return Self.notFound }
        let text = switch v["key"] {
        case "result": t.result
        case "details": ToolDescription(name: t.name, input: t.input, project: project.path).details
        case "code": t.details.code?.text
        default: nil as String?
        }
        return text.map { .json(["text": $0]) } ?? Self.notFound
    }

    /// What a command wrote before what the page already has.
    private func shell(_ project: Project, _ v: [String: String]) async -> Answer {
        guard let chat = v["chat"], let item = v["item"], let end = v["before"].flatMap(Int.init), isListed(chat, in: project),
              let file = await tool(item, chat: chat, in: project)?.details.backgroundOutput else { return Self.notFound }
        guard let part = await Task.detached(operation: { PhoneText.part(of: file, endingAt: end) }).value else { return Self.notFound }
        return .json(["text": part.text, "start": part.start])
    }

    /// The page shows no more than this of each text: the rest would only slow down a phone away from home.
    nonisolated static func light(_ item: JSONObject) -> JSONObject {
        var item = item
        if var code = item["code"] as? JSONObject, let text = code["text"] as? String, text.count > 20_001 {
            code["text"] = String(text.prefix(20_001))
            item["code"] = code
        }
        for key in ["result", "details"] {
            if let text = item[key] as? String, text.count > 20_001 { item[key] = String(text.prefix(20_001)) }
        }
        return item
    }

    /// Colours of a piece of code, as in `code.tokens` of the engine.
    func tokens(_ body: Data) async -> Answer {
        guard let o = (try? JSONSerialization.jsonObject(with: body)) as? JSONObject, let code = o["text"] as? String, code.utf16.count <= 100_000,
              let language = (o["language"] as? String).flatMap(CodeLanguage.init(label:)) ?? (o["path"] as? String).flatMap(CodeLanguage.init(path:)) else {
            return .json([Any]())
        }
        return await Task.detached {
            .json(Highlighter.tokens(code, language: language).map { [$0.range.lowerBound, $0.range.count, EngineMessages.name($0.kind)] as [Any] })
        }.value
    }

    // MARK: Files

    /// The real place of a file named from the folder of the project. Nil for hidden files, which often hold secrets, and for links that lead outside.
    nonisolated static func resolve(_ relative: String, in project: String) -> URL? {
        let parts = relative.split(separator: "/").map(String.init)
        guard !relative.contains("\0"), !parts.contains(where: { $0.hasPrefix(".") }) else { return nil }
        let base = realPath(project)
        var url = URL(fileURLWithPath: base)
        for part in parts {
            url.appendPathComponent(part)
            guard (try? url.resourceValues(forKeys: [.isHiddenKey]))?.isHidden == false else { return nil }
        }
        let real = realPath(url.path)
        guard real == base || real.hasPrefix(base + "/"),
              !real.dropFirst(base.count).split(separator: "/").contains(where: { $0.hasPrefix(".") }) else { return nil }
        return URL(fileURLWithPath: real)
    }

    nonisolated private static func node(_ n: FileNode, path: String) -> JSONObject {
        ["name": n.name, "path": path, "isDirectory": n.isDirectory, "size": n.size ?? NSNull(), "date": n.modified.map(EngineMessages.date) ?? NSNull(),
         "version": PhoneText.version(of: n.url) ?? NSNull()]
    }

    private func files(_ project: Project, _ folder: String) async -> Answer {
        let root = project.path
        return await Task.detached { () -> Answer in
            guard let url = Self.resolve(folder, in: root) else { return .error("404 Not Found") }
            return .json(FileNode.list(url, showHidden: false).filter { !$0.name.hasPrefix(".") }.map {
                Self.node($0, path: folder.isEmpty ? $0.name : folder + "/" + $0.name)
            })
        }.value
    }

    private func find(_ project: Project, _ text: String) async -> Answer {
        let text = text.trimmingCharacters(in: .whitespaces), root = realPath(project.path)
        guard !text.isEmpty else { return .json([Any]()) }
        let found = await search.results(text, in: root, showHidden: false, reread: true)
        return .json(found.prefix(200).compactMap { n in n.url.path.hasPrefix(root + "/") ? Self.node(n, path: String(n.url.path.dropFirst(root.count + 1))) : nil })
    }

    /// A long text comes in parts, from `offset`. `version` says which file the page has begun to read: another one starts again.
    private func file(_ project: Project, _ v: [String: String]) async -> Answer {
        let root = project.path, path = v["path"] ?? "", known = v["version"], from = v["offset"] ?? "0"
        return await Task.detached { () -> Answer in
            guard let url = Self.resolve(path, in: root),
                  let values = try? url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey]), values.isRegularFile == true,
                  let version = PhoneText.version(of: url) else { return .error("404 Not Found") }
            if let known, known != version { return .error("409 Conflict") }
            func none(_ why: String) -> Answer { .json(["kind": "none", "text": why, "version": version]) }
            if Self.pictureTypes[url.pathExtension.lowercased()] != nil { return .json(["kind": "picture", "version": version]) }
            guard (values.fileSize ?? .max) <= PhoneText.maximum else { return none("Il file supera i 20 MB, troppi per mostrarlo qui.") }
            guard let data = try? Data(contentsOf: url) else { return .error("404 Not Found") }
            // Its formatting depends on the whole text.
            let isWhole = ["md", "markdown"].contains(url.pathExtension.lowercased()) && data.count <= 1_000_000
            guard !data.prefix(8_000).contains(0),
                  let part = PhoneText.part(of: data, from: from == "end" ? nil : Int(from) ?? 0, length: isWhole ? .max / 2 : PhoneText.partLength) else {
                return none("Il file non è di testo.")
            }
            return .json(["kind": "text", "text": part.text, "firstLine": part.firstLine, "continuesLine": part.continuesLine, "start": part.start,
                          "next": part.next ?? NSNull(), "size": data.count, "version": version] as JSONObject)
        }.value
    }

    /// The whole file, whatever it holds: the phone previews, shares or saves it.
    private func download(_ project: Project, _ path: String) async -> Answer {
        let root = project.path
        return await Task.detached { () -> Answer in
            guard let url = Self.resolve(path, in: root) else { return .error("404 Not Found") }
            // What is opened is what is measured: the name may lead elsewhere a moment later. A pipe must not block.
            let descriptor = open(url.path, O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC)
            guard descriptor >= 0 else { return .error("404 Not Found") }
            let handle = FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
            var info = stat()
            guard fstat(descriptor, &info) == 0, info.st_mode & S_IFMT == S_IFREG else { return .error("404 Not Found") }
            return Answer(type: "application/octet-stream", file: (handle, Int(info.st_size)))
        }.value
    }

    /// Pictures of a conversation, which are copies kept by the app, or of the project.
    private func picture(_ project: Project, _ path: String) async -> Answer {
        let root = project.path
        let kept = [ImageStore.folder, URL.applicationSupportDirectory.appendingPathComponent(Paths.dataFolderName).appendingPathComponent("Allegati")]
            .map { realPath($0.path) + "/" }
        return await Task.detached { () -> Answer in
            var url: URL?
            if path.hasPrefix("/"), !path.contains("\0") {
                let real = realPath(path)
                if kept.contains(where: { real.hasPrefix($0) }) { url = URL(fileURLWithPath: real) }
                else if let base = [root, realPath(root)].first(where: { path.hasPrefix($0 + "/") }) { url = Self.resolve(String(path.dropFirst(base.count + 1)), in: root) }
            } else { url = Self.resolve(path, in: root) }
            guard let url, let type = Self.pictureTypes[url.pathExtension.lowercased()],
                  let values = try? url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey]), values.isRegularFile == true,
                  (values.fileSize ?? .max) <= 25_000_000, let data = try? Data(contentsOf: url) else { return .error("404 Not Found") }
            return Answer(type: type, body: data)
        }.value
    }

    // MARK: Git

    /// The choices of a phone about the graph.
    static func choose(_ v: [String: String], in store: GitStore) {
        store.showsAllBranches = v["all"] != "0"
        store.showsRemoteBranches = v["remotes"] != "0"
    }
    static func filter(_ v: [String: String]) -> Set<String> { Set((v["only"] ?? "").split(separator: "\n").map(String.init)) }

    /// A store of its own for each request, so that nothing changes in the Git view of the Mac. Once its history is read.
    func gitStore(_ project: Project, _ v: [String: String]) async -> GitStore? {
        guard let defaults = UserDefaults(suiteName: Self.gitDefaults) else { return nil }
        // The apps before the actions would take a stash for a branch.
        let store = GitStore(defaults: defaults, showsStashes: v["stashes"] == "1", records: source.gitRecords, marksSeenFiles: false)
        Self.choose(v, in: store)
        store.show(project.path)
        await Self.wait { if case .unavailable = store.phase { true } else { store.phase == .ready && store.isHistoryLoaded } }
        return store
    }

    private static func wait(_ isDone: () -> Bool) async {
        // About 20 seconds, counted in turns and not on the clock: after a Mac that was stuck, or asleep, what was read meanwhile
        // has yet to be taken, and giving up at once would say that the history is empty.
        for _ in 0..<1_200 where !isDone() { try? await Task.sleep(for: .milliseconds(15)) }
    }

    /// Chosen by a phone, it becomes an argument of Git: only the name of a step already listed may pass.
    private static func step(_ id: String?, in store: GitStore) -> String? {
        id.flatMap { id in store.history.contains { $0.id == id && !$0.isUncommitted } ? id : nil }
    }

    /// Opens a commit, or its comparison with another one (`with`) or with the `files` on disk.
    private func openCommit(_ v: [String: String], in store: GitStore) async -> Bool {
        guard let id = Self.step(v["commit"], in: store) else { return false }
        store.selectedCommit = id
        if let other = v["with"] {
            guard let other = other == "files" ? "" : Self.step(other, in: store) else { return false }
            store.compare(id, with: other.isEmpty ? nil : other)
        }
        await Self.wait { store.commit != nil || store.commitProblem != nil }
        return true
    }

    private func git(_ project: Project, _ v: [String: String]) async -> Answer {
        guard let store = await gitStore(project, v) else { return Self.notFound }
        let bridge = GitBridge(store: store) { _, _ in }
        defer { store.hide(project.path) }
        if v["commit"] != nil {
            guard await openCommit(v, in: store) else { return Self.notFound }
            if let file = v["file"] {
                store.selectedFile = file
                if let path = store.commit?.files.first(where: { $0.id == file })?.path {
                    if v["mode"] == "whole" { store.showWholeFile(path) } else if v["mode"] == "current" { store.compareWithCurrent(path) }
                }
                await Self.wait { store.fileContent.map { $0 != .loading } ?? true }
            }
            return .json(bridge.snapshot(rows: 0))
        }
        if let change = v["change"] {
            guard let found = store.status?.changes.first(where: { $0.id == change }), !Self.isSecret(found.path, isUntracked: found.isUntracked) else { return Self.notFound }
            store.selectedChange = change
            await Self.wait { store.changeContent.map { $0 != .loading } ?? false }
            return .json(Self.withoutSecrets(bridge.snapshot(rows: 0)))
        }
        for file in store.changesByGroup.flatMap(\.files).filter(\.isUntracked).prefix(100) { await store.countLines(of: file) }
        return .json(Self.withoutSecrets(bridge.snapshot(rows: min(max(v["rows"].flatMap(Int.init) ?? 200, 1), 10_000))))
    }

    private static let maxFound = 200

    private func gitFind(_ project: Project, _ v: [String: String]) async -> Answer {
        guard let store = await gitStore(project, v) else { return Self.notFound }
        defer { store.hide(project.path) }
        let places = store.places(of: v["text"] ?? "")
        return .json(["rows": places.prefix(Self.maxFound).map { GitBridge.row(store.history[$0]) }, "count": places.count])
    }

    /// The menu of a `step`, of a `file` (of a commit with `commit`), of the `operation` under way or of the repository.
    private func gitMenu(_ project: Project, _ v: [String: String]) async -> Answer {
        guard let store = await gitStore(project, v) else { return Self.notFound }
        defer { store.hide(project.path) }
        let items: [GitMenuItem]
        if let id = v["step"] {
            var context = store.context(id)
            (context.selected, context.picksForComparison) = (Self.step(v["picked"], in: store), true)
            items = store.menu(ofStep: id, context)
        } else if let file = v["file"] {
            if v["commit"] != nil { guard await openCommit(v, in: store) else { return Self.notFound } } else {
                store.selectedCommit = GitStore.uncommitted
                guard let found = store.status?.changes.first(where: { $0.id == file }), !Self.isSecret(found.path, isUntracked: found.isUntracked) else { return Self.notFound }
            }
            items = store.menu(ofFile: file)
        } else { items = v["operation"] == "1" ? store.operationMenu : store.repositoryMenu }
        return .json(["items": Self.allowed(items, root: store.repository?.root).map(\.json)])
    }

    /// Only on the Mac: deleting files without the Trash, and the configuration of the Mac itself.
    static let macOnly: Set<GitAction.Kind> = [.cleanFiles, .globalUser]

    /// Without what a phone may not do and without full paths.
    private static func allowed(_ items: [GitMenuItem], root: String?) -> [GitMenuItem] {
        var kept: [GitMenuItem] = []
        for item in items {
            switch item.content {
            case .divider: if kept.last.map({ $0.content != .divider }) ?? false { kept.append(item) }
            case .submenu(let inner): kept.append(GitMenuItem(title: item.title, symbol: item.symbol, isDestructive: item.isDestructive, content: .submenu(allowed(inner, root: root))))
            case .action(let action):
                if macOnly.contains(action.kind) || action.kind == .copy && root.map({ action.value?.hasPrefix($0 + "/") == true }) ?? false { continue }
                kept.append(item)
            }
        }
        if kept.last?.content == .divider { kept.removeLast() }
        return kept
    }

    /// Hidden files that nobody has given to Git, for example those with passwords. The others are part of the repository.
    private static func isSecret(_ path: String, isUntracked: Bool) -> Bool { isUntracked && path.split(separator: "/").contains { $0.hasPrefix(".") } }

    /// For `git.snapshot` and `git.changed`.
    static func withoutSecrets(_ message: JSONObject) -> JSONObject {
        guard var fields = message["fields"] as? JSONObject, let changes = fields["changes"] as? [JSONObject] else { return message }
        let shown = changes.filter { !isSecret($0["path"] as? String ?? "", isUntracked: $0["group"] as? String == GitChange.Group.unstaged.rawValue && $0["kind"] as? String == "added") }
        fields["changes"] = shown
        fields["fileCount"] = (fields["fileCount"] as? Int ?? 0) - (changes.count - shown.count)
        return message.merging(["fields": fields]) { $1 }
    }
}
