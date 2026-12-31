import AppKit

/// Where the phone finds what the app shows.
@MainActor
struct PhoneSource {
    var projects: () -> [Project]
    var favorites: () -> Set<String> = { [] }
    var isFlat: () -> Bool = { false }
    var sort: () -> SortMode = { .recent }
    var limits: LimitStore?
    var openChats: () -> [LiveChat] = { [] }
    var listChats: @Sendable (String) -> [ChatFile] = { SessionScanner.chats(for: $0) }
}

/// Answers the page of the phone. It never changes a file, a chat or a repository, and never takes a full path from outside.
@MainActor
final class PhoneContent {
    typealias Answer = PhoneServer.Answer
    private let source: PhoneSource
    private var titles: [ChatFile: ChatMeta] = [:]
    private let search = FileSearch()
    private static let notFound = Answer.error("404 Not Found")
    nonisolated private static let pictureTypes = ["png": "image/png", "jpg": "image/jpeg", "jpeg": "image/jpeg", "gif": "image/gif", "webp": "image/webp"]

    init(source: PhoneSource) { self.source = source }

    func answer(_ path: String, _ v: [String: String]) async -> Answer {
        if path == "/api/overview" { return .json(overview()) }
        // Only what the app itself lists can be asked for.
        guard let project = source.projects().first(where: { Self.id($0.path) == v["project"] }) else { return Self.notFound }
        switch path {
        case "/api/chats": return .json(await chats(project))
        case "/api/messages": return await messages(project, v)
        case "/api/picture": return await picture(project, v["path"] ?? "")
        case "/api/files": return await files(project, v["path"] ?? "")
        case "/api/file": return await file(project, v["path"] ?? "")
        case "/api/search": return await find(project, v["text"] ?? "")
        case "/api/git": return await git(project, v)
        default: return Self.notFound
        }
    }

    static func id(_ path: String) -> String { Digest.hex(Data(path.utf8), bytes: 12) }

    // MARK: Sidebar

    private func overview() -> JSONObject {
        let all = source.projects(), favorites = source.favorites(), sort = source.sort()
        let open = source.openChats()
        func ordered(_ list: [Project]) -> [Project] {
            list.sorted { sort.precedes(($0.name, $0.lastActivity ?? .distantPast), ($1.name, $1.lastActivity ?? .distantPast)) }
        }
        let others = all.filter { !favorites.contains($0.path) }
        let rows: [JSONObject] = source.isFlat()
            ? ordered(others.filter(\.showsInFlatLists)).map { ["key": Self.id($0.path), "name": $0.name, "depth": 0, "project": Self.id($0.path), "isFlat": true] }
            : SidebarNode.visible(SidebarNode.tree(others, sort: sort), collapsed: []).map { node, depth in
                ["key": Self.id(node.id.path), "name": node.name, "depth": depth, "project": node.project.map { Self.id($0.path) } ?? NSNull()]
            }
        let manyRoots = Set(all.map(\.root)).count > 1
        var projects: JSONObject = [:]
        for p in all {
            let busy = open.filter { $0.isBusy && Paths.same($0.projectPath, p.path) }
            projects[Self.id(p.path)] = [
                "name": p.name, "path": p.path, "isContainer": p.isContainer, "chats": p.chats.count, "isFavorite": favorites.contains(p.path),
                "location": [manyRoots && !p.isRoot ? p.rootName : "", p.location].filter { !$0.isEmpty }.joined(separator: "/"),
                "inside": p.isContainer ? all.count { !$0.isContainer && $0.path.hasPrefix(p.path + "/") } : 0,
                "date": p.lastActivity.map(EngineMessages.date) ?? NSNull(),
                "activity": busy.isEmpty ? NSNull() : busy.contains { $0.isWaiting } ? "waiting" : "working" as Any,
            ] as JSONObject
        }
        return [
            "accent": Self.accent, "projects": projects, "rows": rows,
            "favorites": ordered(all.filter { favorites.contains($0.path) }).map { Self.id($0.path) },
            "limits": source.limits.map { EngineMessages.limits($0, now: .now) } ?? NSNull(),
        ]
    }

    private static var accent: String {
        guard let c = NSColor.controlAccentColor.usingColorSpace(.sRGB) else { return "" }
        return String(format: "#%02x%02x%02x", Int(c.redComponent * 255), Int(c.greenComponent * 255), Int(c.blueComponent * 255))
    }

    // MARK: Chats

    private func chats(_ project: Project) async -> [JSONObject] {
        let known = titles, list = source.listChats, path = project.path
        let read = await Task.detached { list(path).map { ($0, known[$0] ?? SessionScanner.readMeta($0.url)) } }.value
        for (file, meta) in read { titles[file] = meta }
        let busy = Dictionary(source.openChats().filter(\.isBusy).map { ($0.id, $0.isWaiting ? "waiting" : "working") }) { $1 }
        return read.compactMap { file, meta in
            (meta.title ?? meta.lastPrompt).map {
                ["id": file.id, "title": $0, "last": meta.lastPrompt ?? "", "date": EngineMessages.date(file.modified), "activity": busy[file.id] ?? NSNull()]
            }
        }
    }

    private func messages(_ project: Project, _ v: [String: String]) async -> Answer {
        let list = source.listChats, path = project.path, chat = v["chat"], agent = v["agent"], stamp = v["stamp"]
        let count = min(max(v["count"].flatMap(Int.init) ?? 80, 1), 4000)
        let isRunning = source.openChats().contains { $0.id == chat && $0.isBusy }
        return await Task.detached { () -> Answer in
            guard let file = list(path).first(where: { $0.id == chat }) else { return .error("404 Not Found") }
            var url = file.url
            if let agent {
                guard let found = TranscriptReader.agentURL(startedBy: agent, session: url) else { return .error("404 Not Found") }
                url = found
            }
            let facts = Paths.facts(url)
            let now = "\(facts?.modified?.timeIntervalSince1970 ?? 0)-\(facts?.size ?? 0)-\(count)-\(isRunning)"
            if stamp == now { return .json(["isSame": true]) }
            guard let reader = TranscriptReader(url: url, isAgent: agent != nil, isRunning: isRunning) else { return .error("404 Not Found") }
            let (items, hasMore) = reader.previousPage(minimum: count)
            return .json(["stamp": now, "hasOlder": hasMore && count < 4000, "isBusy": isRunning, "latestChecklist": items.latestChecklistID ?? NSNull(),
                          "items": items.map { Self.light(EngineMessages.item($0, project: path)) }] as JSONObject)
        }.value
    }

    /// The page shows no more than this of each text: the rest would only slow down a phone away from home.
    nonisolated private static func light(_ item: JSONObject) -> JSONObject {
        var item = item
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
        ["name": n.name, "path": path, "isDirectory": n.isDirectory, "size": n.size ?? NSNull(), "date": n.modified.map(EngineMessages.date) ?? NSNull()]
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

    private func file(_ project: Project, _ path: String) async -> Answer {
        let root = project.path
        return await Task.detached { () -> Answer in
            guard let url = Self.resolve(path, in: root),
                  let values = try? url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey]), values.isRegularFile == true else { return .error("404 Not Found") }
            if Self.pictureTypes[url.pathExtension.lowercased()] != nil { return .json(["kind": "picture"]) }
            guard (values.fileSize ?? .max) <= 1_000_000 else { return .json(["kind": "none", "text": "Il file è troppo grande per mostrarlo qui: aprilo sul Mac."]) }
            guard let data = try? Data(contentsOf: url) else { return .error("404 Not Found") }
            guard !data.prefix(8_000).contains(0), let text = String(data: data, encoding: .utf8) else {
                return .json(["kind": "none", "text": "Il file non è di testo: aprilo sul Mac."])
            }
            return .json(["kind": "text", "text": text])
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

    /// A store of its own for each request, so that nothing changes in the Git view of the Mac.
    private func git(_ project: Project, _ v: [String: String]) async -> Answer {
        guard let defaults = UserDefaults(suiteName: "local.claudeprojects.phone-git") else { return Self.notFound }
        let store = GitStore(defaults: defaults), bridge = GitBridge(store: store) { _, _ in }
        store.showsAllBranches = v["all"] != "0"
        store.show(project.path)
        defer { store.hide(project.path) }
        func wait(_ isDone: () -> Bool) async {
            let end = ContinuousClock.now + .seconds(20)
            while !isDone(), ContinuousClock.now < end { try? await Task.sleep(for: .milliseconds(15)) }
        }
        await wait { if case .unavailable = store.phase { true } else { store.phase == .ready && store.isHistoryLoaded } }
        if let commit = v["commit"] {
            // It becomes an argument of Git: only the name of a commit already listed may pass.
            guard store.history.contains(where: { $0.id == commit && !$0.isUncommitted }) else { return Self.notFound }
            store.selectedCommit = commit
            await wait { store.commit != nil || store.commitProblem != nil }
            if let file = v["file"] {
                store.selectedFile = file
                await wait { store.fileContent.map { $0 != .loading } ?? true }
            }
            return .json(bridge.snapshot(rows: 0))
        }
        if let change = v["change"] {
            guard store.status?.changes.contains(where: { $0.id == change }) == true else { return Self.notFound }
            store.selectedChange = change
            await wait { store.changeContent.map { $0 != .loading } ?? false }
            return .json(bridge.snapshot(rows: 0))
        }
        for file in store.changesByGroup.flatMap(\.files).filter(\.isUntracked).prefix(100) { await store.countLines(of: file) }
        return .json(bridge.snapshot(rows: min(max(v["rows"].flatMap(Int.init) ?? 200, 1), 10_000)))
    }
}
