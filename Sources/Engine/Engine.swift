import Foundation

/// A refusal the interface can show: `message` is written for the user.
struct EngineError: Error {
    let code: String
    let message: String

    static func invalid(_ name: String) -> EngineError { EngineError(code: "invalidRequest", message: "Richiesta non valida: \(name)") }
}

/// Answers the requests of the interface. It only connects them to the logic shared with the Mac app.
@MainActor
final class Engine {
    let send: (JSONObject) -> Void
    let defaults: UserDefaults
    let chats: ChatManager
    private(set) var limits: LimitStore!
    private var git: GitBridge!
    private var bridges: [String: ChatBridge] = [:]
    /// Kept apart from the open chats: a closed one still waits for its terminal to end.
    private let terminals = RemoteTerminals()
    private var isInForeground = true
    private var acceptsOutdated = false
    private var displayedChat: String?
    private var projects: [Project] = []
    private var scan: Task<[Project], Never>?
    /// Files already read. Those that changed since are read again, because their key is different.
    private var chatMeta: [ChatFile: ChatMeta] = [:]
    private var isListScheduled = false
    private var sentLimits: Data?

    init(send: @escaping (JSONObject) -> Void, defaults: UserDefaults = .standard, cache: InstallationCache? = .standard,
         limitsFile: URL? = nil,
         locate: @escaping () async -> ClaudeInstallation? = ClaudeLocator.locate,
         makeBackend: @escaping @MainActor (String, String, ClaudeInstallation, [String]) -> ChatBackend = ChatBackend.live) {
        self.send = send
        self.defaults = defaults
        let emit: (String, JSONObject) -> Void = { send(["event": $0, "params": $1]) }
        chats = ChatManager(defaults: defaults, cache: cache, locate: locate, makeBackend: { [terminals] id, path, installation, extra in
            var backend = makeBackend(id, path, installation, extra)
            backend.openTerminal = { start, mode, model, onChange, onExit in
                let terminal = RemoteTerminal(chat: id, emit: emit, onChange: onChange, onExit: onExit)
                terminals.all[id] = terminal
                emit("chat.terminal", [
                    "chat": id, "program": installation.binary, "directory": path, "environment": installation.environment,
                    "arguments": ClaudeProtocol.interactiveArguments(start, mode: mode, model: model, extra: extra),
                ])
                return terminal
            }
            return backend
        })
        limits = LimitStore(fileURL: limitsFile ?? LimitStore.defaultFileURL, defaults: defaults, read: { [chats] in await chats.readLimits() },
                            isInForeground: { [weak self] in self?.isInForeground ?? false })
        git = GitBridge(store: GitStore(defaults: defaults), emit: emit)
        ChangeHub.onChange = { [weak self] in self?.changed($0) }
        chats.isDisplayed = { [weak self] in self?.isInForeground == true && self?.displayedChat == $0.id }
        chats.onLimits = { [weak self] in self?.limits.receive($0, account: $1) }
        chats.onEvent = { [weak self] in self?.happened($1, in: $0) }
    }

    // MARK: Messages

    func receive(_ line: Data) {
        guard let request = (try? JSONSerialization.jsonObject(with: line)) as? JSONObject,
              let id = request["id"], let method = request["method"] as? String else { return }
        let params = Params(request["params"] as? JSONObject ?? [:])
        Task {
            do {
                send(["id": id, "result": try await answer(method, params)])
            } catch let error as EngineError {
                send(["id": id, "error": ["code": error.code, "message": error.message]])
            } catch {
                send(["id": id, "error": ["code": "failed", "message": error.localizedDescription]])
            }
        }
    }

    func emit(_ event: String, _ params: JSONObject) { send(["event": event, "params": params]) }

    func answer(_ method: String, _ p: Params) async throws -> JSONObject {
        if method.hasPrefix("files.") { return try await FileRequests.answer(method, p) }
        if method.hasPrefix("chat."), method != "chat.open" { return try await answerChat(method, p) }
        if method.hasPrefix("git.") { return try git.answer(method, p) }
        switch method {
        case "hello":
            return ["version": EngineMain.version, "system": Self.system, "home": Paths.native(FileManager.default.homeDirectoryForCurrentUser),
                    "separator": Paths.separator, "generatedFolders": FileIndex.generated.sorted()]
        case "configure":
            configure(p)
            return [:]
        case "claude.status":
            guard let found = await chats.installation() else { return ["installed": false] }
            return ["installed": true, "path": found.binary, "version": found.version ?? NSNull(), "outdated": found.isOutdated,
                    "minimum": ClaudeInstallation.minimumVersion]
        case "projects.scan": return try await scanProjects(p)
        case "projects.rows": return rows(p)
        case "projects.info": return try projectInfo(p.string("path"))
        case "projects.recent": return recentProjects()
        case "projects.create": return try createProject(p)
        case "chats.list": return try await listChats(p.string("path"))
        case "chats.rename": return try renameChat(p)
        case "folder.trust":
            FolderTrust.trust(try p.string("path"), defaults: defaults)
            savePreferences()
            return [:]
        case "chat.open": return try await openChat(p)
        case "terminal.command": return try await terminalCommand(p)
        case "composer.search":
            let commands = try chat(p).commands
            let text = try p.string("text")
            // The command already written in full: Enter sends it instead of completing it.
            let exact = SlashSearch.exactMatch(commands ?? [], in: text).map(EngineMessages.command) ?? NSNull() as Any
            guard let query = SlashSearch.query(in: text, cursor: p.int("cursor") ?? text.utf16.count) else { return ["open": false, "exact": exact] }
            return ["open": true, "exact": exact, "loading": commands == nil, "commands": SlashSearch.results(commands ?? [], query: query).map(EngineMessages.command)]
        case "code.tokens":
            guard let language = p.optional("language").flatMap(CodeLanguage.init(label:)) ?? p.optional("path").flatMap(CodeLanguage.init(path:)) else { return ["tokens": []] }
            let code = try p.string("text")
            guard code.utf16.count <= 100_000 else { return ["tokens": []] }
            let tokens = await Task.detached { Highlighter.tokens(code, language: language) }.value
            return ["tokens": tokens.map { [$0.range.lowerBound, $0.range.count, EngineMessages.name($0.kind)] as [Any] }]
        case "limits.read":
            let tooSoon = limits.updateNow()
            return ["availableAt": tooSoon.map { LimitsText.time($0) } ?? NSNull()]
        case "limits.setHours":
            guard let days = p.values["days"] as? [Int], let start = p.int("start"), let end = p.int("end"),
                  !days.isEmpty, days.allSatisfy((1...7).contains), 0 <= start, start < end, end <= 1440 else { throw EngineError.invalid("hours") }
            limits.hours = ActiveHours(days: Set(days), start: start, end: end)
            savePreferences()
            return [:]
        case "limits.state": return EngineMessages.limits(limits, now: .now)
        default: throw EngineError(code: "unknownMethod", message: "Richiesta sconosciuta: \(method)")
        }
    }

    private static var system: String {
        #if os(Windows)
        "windows"
        #elseif os(Linux)
        "linux"
        #else
        "macos"
        #endif
    }

    private func configure(_ p: Params) {
        if let zone = p.optional("timeZone").flatMap({ TimeZone(identifier: $0) }) { LocalTime.zone = zone }
        if let flags = p.optional("extraFlags") { defaults.set(flags, forKey: "extraFlags") }
        if p.values.keys.contains("displayedChat") { displayedChat = p.optional("displayedChat") }
        if let foreground = p.bool("foreground") {
            let returned = foreground && !isInForeground
            isInForeground = foreground
            if returned { limits.becameActive() }
        }
        if p.bool("limits") == true { limits.start() }
    }

    /// Ends every process, then calls back.
    func shutDown(then: @escaping () -> Void) {
        savePreferences()
        chats.shutDownAll(then: then)
    }

    /// Outside the Mac, preferences stay in memory until this is called: without it they are lost when the engine ends.
    private func savePreferences() { defaults.synchronize() }

    // MARK: Projects

    private func scanProjects(_ p: Params) async throws -> JSONObject {
        let roots = try p.strings("roots")
        scan?.cancel()
        let task = Task.detached { ProjectScanner.scan(roots: roots) }
        scan = task
        let found = await task.value
        guard !task.isCancelled else { throw EngineError(code: "cancelled", message: "Sostituita da una richiesta più recente") }
        let files = Set(found.flatMap(\.chats))
        chatMeta = chatMeta.filter { files.contains($0.key) }
        projects = found
        git.store.refresh()
        let latest = found.max { ($0.lastActivity ?? .distantPast) < ($1.lastActivity ?? .distantPast) }?.path
        let missing = roots.filter { !FileManager.default.fileExists(atPath: $0) }
        return ["count": found.count, "latest": latest ?? NSNull(), "missingRoots": missing]
    }

    /// What the sidebar shows, top to bottom.
    private func rows(_ p: Params) -> JSONObject {
        let search = p.optional("search") ?? "", sort: SortMode = p.optional("sort") == "name" ? .name : .recent
        let favorites = Set((p.values["favorites"] as? [String] ?? []).map(Paths.key))
        let collapsed = Set(p.values["collapsed"] as? [String] ?? [])
        let known = projects.map(withoutEmptyChats)
        let isFavorite = { (q: Project) in favorites.contains(Paths.key(q.path)) }
        let matching = known.filter { $0.matches(search) }
        let severalRoots = Set(known.map(\.root)).count > 1
        func flat(_ list: [Project]) -> [JSONObject] {
            list.sorted { sort.precedes(($0.name, $0.lastActivity ?? .distantPast), ($1.name, $1.lastActivity ?? .distantPast)) }
                .map { row($0, location: [severalRoots && !$0.isRoot ? $0.rootName : "", $0.location].filter { !$0.isEmpty }.joined(separator: "/")) }
        }
        var list: [JSONObject]
        if p.bool("flat") == true {
            list = flat(matching.filter { !isFavorite($0) && $0.showsInFlatLists })
        } else {
            let tree = SidebarNode.tree(known.shown(search: search).filter { !isFavorite($0) }, sort: sort)
            list = SidebarNode.visible(tree, collapsed: search.isEmpty ? collapsed : []).map { node, depth in
                var r = node.project.map { row($0, location: nil) } ?? ["path": node.id.path, "name": node.name, "chats": 0, "isContainer": true, "selectable": false]
                r["depth"] = depth
                if !node.children.isEmpty { r["expanded"] = !search.isEmpty || !collapsed.contains(node.id.path) }
                return r
            }
        }
        return ["favorites": withChats(flat(matching.filter(isFavorite))), "projects": withChats(list), "total": known.count,
                "containers": known.filter(\.isContainer).map { ["path": $0.path, "isRoot": $0.isRoot] as JSONObject }]
    }

    /// Adds the open chats under their folders. A folder that is only a level has its chats among the favorites.
    private func withChats(_ folders: [JSONObject]) -> [JSONObject] {
        SidebarRow.rows(folders, path: { $0["selectable"] as? Bool == true ? $0["path"] as? String : nil }, chats: chats.chats, chatPath: \.projectPath).map {
            switch $0 {
            case .folder(let folder): return folder
            case .chat(let chat, let folder, let isLast):
                var r: JSONObject = ["path": chat.projectPath, "chat": chat.id, "name": chat.title, "status": EngineMessages.name(chat.status),
                                     "isLast": isLast, "selectable": false]
                r["depth"] = folder["depth"]
                return r
            }
        }
    }

    private func row(_ q: Project, location: String?) -> JSONObject {
        ["path": q.path, "name": q.name, "location": location ?? NSNull(), "chats": q.chats.count, "isContainer": q.isContainer,
         "selectable": true, "activity": chats.activity[q.path].map { $0 == .waiting ? "waiting" : "working" } ?? NSNull(),
         "date": q.lastActivity.map(EngineMessages.date) ?? NSNull()]
    }

    /// A project whatever the sidebar shows, with how many projects it holds.
    private func projectInfo(_ path: String) throws -> JSONObject {
        guard let project = projects.first(where: { Paths.same($0.path, path) }).map(withoutEmptyChats) else {
            throw EngineError(code: "unknownProject", message: "Il progetto non è più nell'elenco.")
        }
        var info = row(project, location: project.location)
        info["root"] = project.root
        info["inside"] = projects.count { !$0.isContainer && !Paths.same($0.path, project.path) && Paths.relative($0.path, to: project.path) != nil }
        return info
    }

    /// For the menu outside the window: it opens at once, so chats that have not been read yet have no title.
    private func recentProjects() -> JSONObject {
        let recent = projects.map(withoutEmptyChats).filter(\.showsInFlatLists)
            .sorted { ($0.lastActivity ?? .distantPast) > ($1.lastActivity ?? .distantPast) }.prefix(10)
        return ["projects": recent.map { project in
            ["path": project.path, "name": project.name, "chats": project.chats.prefix(8).map { file in
                let meta = chatMeta[file]
                return ["id": file.id, "title": (meta?.title ?? meta?.lastPrompt).map { String($0.prefix(60)) } ?? NSNull(), "date": EngineMessages.date(file.modified)] as JSONObject
            }] as JSONObject
        }]
    }

    private func withoutEmptyChats(_ project: Project) -> Project {
        var project = project
        project.chats.removeAll { chatMeta[$0]?.isEmpty == true }
        return project
    }

    private func createProject(_ p: Params) throws -> JSONObject {
        let name = try p.string("name").trimmingCharacters(in: .whitespaces)
        try FileRequests.check(name: name)
        let url = URL(fileURLWithPath: try p.string("root")).appendingPathComponent(name)
        guard !FileManager.default.fileExists(atPath: url.path) else {
            throw EngineError(code: "nameTaken", message: "Esiste già una cartella con questo nome.")
        }
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: false)
        // Without a marker the scanner would not recognize the new folder as a project.
        try Data("# \(name)\n".utf8).writeWhole(to: url.appendingPathComponent("CLAUDE.md"))
        return ["path": Paths.native(url.standardizedFileURL)]
    }

    private func listChats(_ path: String) async throws -> JSONObject {
        let known = chatMeta
        let (files, read) = await Task.detached { () -> ([ChatFile], [ChatFile: ChatMeta]) in
            let files = SessionScanner.chats(for: path)
            var read: [ChatFile: ChatMeta] = [:]
            for file in files where known[file] == nil { read[file] = SessionScanner.readMeta(file.url) }
            return (files, read)
        }.value
        chatMeta.merge(read) { $1 }
        if let i = projects.firstIndex(where: { Paths.same($0.path, path) }) { projects[i].chats = files }
        return ["chats": files.compactMap { file -> JSONObject? in
            guard let meta = chatMeta[file], let title = meta.title ?? meta.lastPrompt else { return nil }
            return ["id": file.id, "title": title, "lastPrompt": meta.lastPrompt ?? NSNull(), "date": EngineMessages.date(file.modified)]
        }]
    }

    // MARK: Chats

    /// Open or not: only an open chat may have no file yet.
    private func renameChat(_ p: Params) throws -> JSONObject {
        let id = try p.string("session")
        guard let title = ChatTitle.clean(try p.string("title")) else { throw EngineError.invalid("title") }
        if let open = chats.chat(id: id) {
            try open.rename(title)
        } else if let file = TranscriptReader.url(session: id, project: try p.string("path")) {
            try ChatTitle.save(title, session: id, to: file)
        } else {
            throw EngineError(code: "unknownChat", message: "La chat non esiste più.")
        }
        return ["title": title]
    }

    private func chat(_ p: Params) throws -> LiveChat {
        guard let chat = chats.chat(id: try p.string("chat")) else { throw EngineError(code: "unknownChat", message: "La chat non è più aperta.") }
        return chat
    }

    private func bridge(_ chat: LiveChat) -> ChatBridge {
        if let bridge = bridges[chat.id], bridge.chat === chat { return bridge }
        let bridge = ChatBridge(chat: chat) { [weak self] in self?.emit($0, $1) }
        bridges[chat.id] = bridge
        return bridge
    }

    /// Why a chat cannot start, before asking Claude for anything.
    private func readyInstallation(_ path: String, _ p: Params) async throws -> ClaudeInstallation {
        let installation = await chats.installation()
        switch chats.obstacle(path: path, installation: installation) {
        case nil: break
        case .folderMissing:
            throw EngineError(code: "folderMissing", message: "La cartella del progetto non è disponibile. Potrebbe essere stata spostata, rinominata o eliminata.")
        case .claudeMissing:
            throw EngineError(code: "claudeMissing", message: "Installa Claude Code da claude.com/claude-code e controlla che il comando “claude” funzioni nel terminale, poi riprova.")
        case .invalidOptions(let reason): throw EngineError(code: "invalidOptions", message: reason)
        case .untrusted:
            throw EngineError(code: "untrusted", message: "I file di un progetto possono eseguire codice sul tuo computer quando Claude si avvia. Continua solo se conosci chi li ha creati.")
        }
        guard let installation else { throw EngineError(code: "claudeMissing", message: "Claude Code non è installato.") }
        if p.bool("acceptOutdated") == true { acceptsOutdated = true }
        if installation.isOutdated, !acceptsOutdated {
            throw EngineError(code: "claudeOutdated", message: "È installata la versione \(installation.version ?? ""). Le chat nell'app sono state provate dalla \(ClaudeInstallation.minimumVersion) in poi e potrebbero non funzionare.\n\nPer aggiornare, esegui nel terminale: claude update")
        }
        return installation
    }

    private func openChat(_ p: Params) async throws -> JSONObject {
        let path = try p.string("path"), session = p.optional("session")
        if let session, let open = chats.show(id: session) { return bridge(open).snapshot() }
        let installation = try await readyInstallation(path, p)
        return bridge(chats.open(path: path, session: session, title: p.optional("title"), installation: installation)).snapshot()
    }

    /// For a terminal outside the app: the interface decides how to open it.
    private func terminalCommand(_ p: Params) async throws -> JSONObject {
        guard let installation = await chats.installation() else {
            throw EngineError(code: "claudeMissing", message: "Installa Claude Code da claude.com/claude-code, poi riprova.")
        }
        let request: ChatRequest = p.optional("session").map { .resume(id: $0, title: nil) } ?? (p.bool("pick") == true ? .pick : .new)
        guard let extra = ExtraOptions.split(defaults.string(forKey: "extraFlags") ?? "") else {
            throw EngineError(code: "invalidOptions", message: "Virgolette non chiuse.")
        }
        return ["program": installation.binary, "arguments": request.arguments + extra, "directory": try p.string("path")]
    }

    private func answerChat(_ method: String, _ p: Params) async throws -> JSONObject {
        if method == "chat.terminalEnded" {
            terminals.all.removeValue(forKey: try p.string("chat"))?.ended()
            return [:]
        }
        let c = try chat(p)
        switch method {
        case "chat.snapshot": return bridge(c).snapshot()
        case "chat.show": chats.show(id: c.id)
        case "chat.leave": chats.leaveWorking(c)
        case "chat.close":
            guard !c.isBusy || p.bool("confirmed") == true else {
                throw EngineError(code: "busy", message: "Claude sta lavorando, aspetta una tua risposta o ha comandi aperti in background. Tutto ciò che è in corso verrà interrotto; la conversazione resta salvata.")
            }
            chats.close(c)
        case "chat.prepare": c.prepare()
        case "chat.send":
            guard c.canSend || c.canQueue else { throw EngineError(code: "busy", message: "La chat non può ricevere messaggi in questo momento.") }
            let text = try p.string("text")
            if let command = SlashSearch.exactMatch(c.commands ?? [], in: text), command.isTerminalOnly {
                throw EngineError(code: "terminalOnly", message: "Nel terminale incorporato prosegue questa stessa conversazione: lì potrai scrivere /\(command.name).")
            }
            c.sendOrQueue(MessageAttachments.compose(text: text, files: (p.values["files"] as? [String] ?? []).map { URL(fileURLWithPath: $0) }))
        case "chat.unqueue": c.removeQueued(try p.string("message"))
        case "chat.sendQueued": c.sendQueued(try p.string("message"))
        case "chat.interrupt": c.interrupt()
        case "chat.answer": try answerRequest(c, p)
        case "chat.setMode": c.setMode(PermissionMode(rawValue: try p.string("mode")))
        case "chat.setModel":
            let value = try p.string("model")
            guard let model = c.models.first(where: { $0.value == value }) else { throw EngineError.invalid("model") }
            c.setModel(model)
        case "chat.loadOlder": c.loadOlderItems()
        case "chat.perform":
            let action: ChatNotice.Action = switch try p.string("action") {
            case "retry": .retry
            case "reopen": .reopen
            case "login": .login
            default: throw EngineError.invalid("action")
            }
            c.perform(action)
        case "chat.stopTask":
            let item = try tool(p, in: c)
            guard await c.stopTask(item) else { throw EngineError(code: "failed", message: "Claude Code non ha interrotto il comando.") }
        case "chat.agent": return try await agent(try tool(p, in: c), p, in: c)
        case "chat.shellOutput": return try await shellOutput(try tool(p, in: c), p, in: c)
        case "chat.openTerminal":
            guard !c.isBusy || p.bool("confirmed") == true else { throw EngineError(code: "busy", message: "Passando al terminale il lavoro in corso verrà interrotto; la conversazione resta salvata.") }
            c.switchToTerminal()
        case "chat.closeTerminal": c.switchToChat()
        case "chat.terminalTitle": (c.terminal as? RemoteTerminal)?.titleChanged(try p.string("title"))
        default: throw EngineError(code: "unknownMethod", message: "Richiesta sconosciuta: \(method)")
        }
        return [:]
    }

    /// Only for a request still waiting: an old button must never approve something else.
    private func answerRequest(_ c: LiveChat, _ p: Params) throws {
        let id = try p.string("request")
        guard let request = c.pending.first(where: { $0.id == id }) else {
            throw EngineError(code: "staleRequest", message: "Questa richiesta non è più in attesa.")
        }
        let decision: RequestDecision
        switch try p.string("decision") {
        case "allow": decision = .allow
        case "allowSimilar":
            guard request.similar != nil else { throw EngineError.invalid("decision") }
            decision = .allowSimilar
        case "answer":
            guard let answers = p.values["answers"] as? [String: String] else { throw EngineError.invalid("answers") }
            decision = .answer(answers)
        case "deny":
            let why = switch request.kind {
            case .permission: "L'utente ha rifiutato questa azione."
            case .plan: "L'utente vuole continuare a pianificare. Chiedi che cosa cambiare nel piano."
            case .question: "L'utente preferisce non rispondere."
            }
            decision = .deny(why)
        default: throw EngineError.invalid("decision")
        }
        // The user must have seen the whole change before approving it.
        if request.isDiffPending, case .allow = decision { throw EngineError(code: "busy", message: "Preparo le differenze…") }
        if request.isDiffPending, case .allowSimilar = decision { throw EngineError(code: "busy", message: "Preparo le differenze…") }
        c.respond(to: request, decision)
    }

    private func tool(_ p: Params, in c: LiveChat) throws -> ToolCall {
        let id = try p.string("item")
        guard let item = c.items.last(where: { $0.id == id }), case .tool(let call) = item.content else { throw EngineError.invalid("item") }
        return call
    }

    // MARK: Changes

    private func changed(_ object: AnyObject) {
        if let chat = object as? LiveChat { bridges[chat.id]?.changed() }
        if object === chats { scheduleList() }
        if object === limits { sendLimits() }
        if object === git.store { git.changed() }
    }

    private func happened(_ event: LiveChat.Event, in chat: LiveChat) {
        bridges[chat.id]?.changed(isUrgent: event != .changed)
        scheduleList()
        guard event != .changed else { return }
        if event == .finished || event == .failed { git.store.chatFinished(in: chat.projectPath) }
        emit("chat.attention", [
            "chat": chat.id, "path": chat.projectPath, "title": chat.title, "project": URL(fileURLWithPath: chat.projectPath).lastPathComponent,
            "kind": event == .finished ? "finished" : event == .needsAnswer ? "needsAnswer" : "failed",
        ])
    }

    private func scheduleList() {
        guard !isListScheduled else { return }
        isListScheduled = true
        Task {
            isListScheduled = false
            let open = Set(chats.chats.map(\.id))
            bridges = bridges.filter { open.contains($0.key) }
            emit("chats.changed", [
                "open": chats.chats.map {
                    ["id": $0.id, "path": $0.projectPath, "title": $0.title, "status": EngineMessages.name($0.status), "isBusy": $0.isBusy] as JSONObject
                },
                "visible": chats.visible,
                "activity": chats.activity.mapValues { $0 == .waiting ? "waiting" : "working" },
            ])
        }
    }

    private func sendLimits() {
        Task { emit("limits.changed", EngineMessages.limits(limits, now: .now)) }
    }
}

/// The parameters of a request, checked.
struct Params {
    let values: JSONObject
    init(_ values: JSONObject) { self.values = values }

    func string(_ name: String) throws -> String {
        guard let s = values[name] as? String else { throw EngineError.invalid(name) }
        return s
    }
    func strings(_ name: String) throws -> [String] {
        guard let s = values[name] as? [String] else { throw EngineError.invalid(name) }
        return s
    }
    func optional(_ name: String) -> String? { (values[name] as? String).flatMap { $0.isEmpty && name != "extraFlags" ? nil : $0 } }
    func int(_ name: String) -> Int? { (values[name] as? NSNumber)?.intValue }
    func bool(_ name: String) -> Bool? { values[name] as? Bool }
}

@MainActor
final class RemoteTerminals {
    var all: [String: RemoteTerminal] = [:]
}

/// Claude Code's own interface, shown by the terminal of the Windows app.
@MainActor
final class RemoteTerminal: TerminalSession {
    private(set) var isWorking = false
    let isWaiting = false
    private let chat: String
    private let emit: (String, JSONObject) -> Void
    private let onChange: @MainActor () -> Void
    private let onExit: @MainActor () -> Void
    private var hasEnded = false

    init(chat: String, emit: @escaping (String, JSONObject) -> Void,
         onChange: @escaping @MainActor () -> Void, onExit: @escaping @MainActor () -> Void) {
        self.chat = chat
        self.emit = emit
        self.onChange = onChange
        self.onExit = onExit
    }

    func terminate() { emit("chat.terminalStop", ["chat": chat]) }

    func titleChanged(_ title: String) {
        let new = TerminalTitle.showsWork(title)
        guard new != isWorking else { return }
        isWorking = new
        onChange()
    }

    func ended() {
        guard !hasEnded else { return }
        hasEnded = true
        onExit()
    }
}

extension ChatBackend {
    /// `Engine` replaces the terminal, which belongs to the interface.
    static func live(id: String, path: String, installation: ClaudeInstallation, extra: [String]) -> ChatBackend {
        ChatBackend(
            start: { start, mode, model, onEvents, onExit in
                try ClaudeProcess(installation: installation,
                                  arguments: ClaudeProtocol.streamArguments(start, mode: mode, model: model, extra: extra),
                                  directory: path, onEvents: onEvents, onExit: onExit)
            },
            openTerminal: { _, _, _, _, onExit in
                let terminal = RemoteTerminal(chat: id, emit: { _, _ in }, onChange: {}, onExit: onExit)
                terminal.ended()
                return terminal
            },
            transcript: { TranscriptReader.url(session: id, project: path) })
    }
}
