import Combine
import Foundation

/// Pushes and pulls asked for by the phones, by root of the repository. They go on when the phone is locked.
@MainActor
final class PhoneTransfers: ObservableObject {
    struct State: Equatable {
        let kind: GitCommand.Transfer
        /// Nil while it runs.
        var problem: String?
        var message: JSONObject { ["kind": kind.rawValue, "isRunning": problem == nil, "problem": problem ?? NSNull()] }
    }
    @Published private(set) var all: [String: State] = [:]

    func start(_ kind: GitCommand.Transfer, git: GitCommand, root: String, then: @escaping () -> Void) throws {
        if GitStore.working.contains(root) { throw EngineError(code: "busy", message: "Un invio o una ricezione è già in corso.") }
        all[root] = State(kind: kind)
        GitStore.working.insert(root)
        Task {
            do {
                try await git.transfer(kind)
                all[root] = nil
            } catch { all[root]?.problem = GitCommand.explanation(of: error) }
            GitStore.working.remove(root)
            then()
        }
    }

    func dismiss(_ root: String) { if all[root]?.problem != nil { all[root] = nil } }
}

/// The only way in for what a phone asks to do. Each action happens at most once, and its outcome can be asked for later.
@MainActor
final class PhoneActions {
    typealias Answer = PhoneServer.Answer

    private struct Record: Codable {
        enum State: String, Codable { case running, done, refused, cancelled }
        let id: String, device: String
        var state: State
    }

    private let content: PhoneContent
    let uploads: PhoneUploads
    private let defaults: UserDefaults
    /// Without what was asked nor the answers: only that it happened.
    private var records: [Record]
    /// Answers given since the app was opened.
    private var answers: [String: JSONObject] = [:]
    private var running: Set<String> = []
    private static let key = "phoneActions", kept = 200
    /// A chat written to by another program this recently may still be in use there.
    private static let recent: TimeInterval = 120

    init(content: PhoneContent, defaults: UserDefaults, uploads: PhoneUploads? = nil) {
        self.content = content
        self.uploads = uploads ?? PhoneUploads()
        self.defaults = defaults
        records = defaults.data(forKey: Self.key).flatMap { try? JSONDecoder().decode([Record].self, from: $0) } ?? []
    }

    func forget(_ device: String) {
        uploads.forget(device: device)
        for r in records where r.device == device { answers[r.id] = nil }
        records.removeAll { $0.device == device }
        save()
    }

    /// `canWrite` is asked again right before acting: the permission may go meanwhile.
    func perform(_ body: Data, device: String, canWrite: @escaping () -> Bool) async -> Answer {
        guard canWrite() else { return .error("403 Forbidden") }
        guard let o = (try? JSONSerialization.jsonObject(with: body)) as? JSONObject, let id = o["id"] as? String, let name = o["name"] as? String,
              id.wholeMatch(of: #/[0-9a-f]{32}/#) != nil else { return .error("400 Bad Request") }
        if records.contains(where: { $0.id == id }) { return outcome(id, device: device) }
        set(id, device, .running)
        running.insert(id)
        defer { running.remove(id) }
        do {
            let result = try await act(name, Params(o["params"] as? JSONObject ?? [:]), device) {
                guard canWrite() else { throw EngineError(code: "readOnly", message: "Questo telefono può solo leggere. Il permesso si dà dal Mac.") }
            }
            answers[id] = ["state": "done", "result": result]
            set(id, device, .done)
        } catch {
            let e = error as? EngineError ?? EngineError(code: "failed", message: error.localizedDescription)
            answers[id] = ["state": "refused", "code": e.code, "message": e.message]
            set(id, device, .refused)
        }
        return .json(answers[id] ?? [:])
    }

    /// Asking about an action never seen cancels it, so that a late copy does nothing after the phone was told so.
    func outcome(_ id: String, device: String) -> Answer {
        guard id.wholeMatch(of: #/[0-9a-f]{32}/#) != nil else { return .error("400 Bad Request") }
        guard let record = records.first(where: { $0.id == id }) else {
            set(id, device, .cancelled)
            return .json(["state": "unknown"])
        }
        guard record.device == device else { return .error("404 Not Found") }
        if let answer = answers[id] { return .json(answer) }
        let answer: JSONObject = switch record.state {
        case .running: ["state": running.contains(id) ? "running" : "interrupted"]
        case .done: ["state": "done", "result": JSONObject()]
        case .refused: ["state": "refused", "code": "failed", "message": "Il Mac ha rifiutato l'azione."]
        case .cancelled: ["state": "unknown"]
        }
        return .json(answer)
    }

    private func set(_ id: String, _ device: String, _ state: Record.State) {
        if let i = records.firstIndex(where: { $0.id == id }) { records[i].state = state } else { records.append(Record(id: id, device: device, state: state)) }
        let mine = records.filter { $0.device == device }
        if mine.count > Self.kept, let oldest = mine.first(where: { !running.contains($0.id) }) {
            records.removeAll { $0.id == oldest.id }
            answers[oldest.id] = nil
        }
        save()
    }

    private func save() { defaults.set(try? JSONEncoder().encode(records), forKey: Self.key) }

    // MARK: Acting

    private func act(_ name: String, _ p: Params, _ device: String, check: @escaping () throws -> Void) async throws -> JSONObject {
        guard let project = content.project(p.optional("project")) else { throw EngineError(code: "unknownProject", message: "Il progetto non è più nell'elenco del Mac.") }
        if name.hasPrefix("chat.") { return try await chat(name, p, project, device, check) }
        if name.hasPrefix("file.") { return try file(name, p, project) }
        if name.hasPrefix("project.") { return try await self.project(name, p, project, check) }
        if name.hasPrefix("git.") { return try await git(name, p, project, check) }
        throw Self.unknown(name)
    }

    private static func unknown(_ name: String) -> EngineError { EngineError(code: "unknownMethod", message: "Questa azione non è disponibile dal telefono.") }

    private static let onOpenChats: Set = ["chat.unqueue", "chat.sendQueued", "chat.interrupt", "chat.answer", "chat.setMode", "chat.setModel", "chat.stopTask"]

    private func chat(_ name: String, _ p: Params, _ project: Project, _ device: String, _ check: () throws -> Void) async throws -> JSONObject {
        guard let chats = content.source.manager else { throw Self.unknown(name) }
        let id = p.optional("chat")
        if let id, !content.isListed(id, in: project) { throw EngineError(code: "unknownChat", message: "La chat non esiste più.") }
        switch name {
        case "chat.rename":
            guard let id else { throw EngineError.invalid("chat") }
            return ["title": try ChatRequests.rename(id, project: project.path, to: try p.string("title"), chats: chats)]
        case "chat.open":
            let c = try await open(id, p, project, chats, check)
            c.prepare() // the commands and the models are known only once Claude Code has started
            return ["chat": c.id]
        case "chat.close":
            guard let id else { throw EngineError.invalid("chat") }
            guard let c = chats.chat(id: id) else { return [:] } // closed meanwhile: it is what was asked
            guard !c.isBusy || p.bool("confirmed") == true else {
                throw EngineError(code: "needsConfirmation", message: "Claude sta lavorando, aspetta una tua risposta o ha comandi aperti in background. Chiudendo la chat tutto ciò che è in corso verrà interrotto; la conversazione resta salvata.")
            }
            chats.close(c)
            return [:]
        case "chat.perform":
            let action: ChatNotice.Action = switch try p.string("action") {
            case "retry": .retry
            case "reopen": .reopen
            default: throw EngineError(code: "notAllowed", message: "Questo si può fare solo sul Mac.")
            }
            // Only what the chat itself offers now: the phone may show a notice that is already over.
            guard let id, let c = chats.chat(id: id), c.actionableNoticeID != nil, case .notice(let notice)? = c.items.last?.content, notice.action == action else {
                throw EngineError(code: "changed", message: "La chat è cambiata nel frattempo: controlla la conversazione.")
            }
            c.perform(action)
            return [:]
        case "chat.send":
            guard let id else { throw EngineError.invalid("chat") }
            let text = try p.string("text"), ids = p.values["attachments"] as? [String] ?? [], named = try files(p.values["files"] as? [String] ?? [], in: project)
            guard ids.count + named.count <= PhoneUploads.maxFiles, Set(ids).count == ids.count else { throw EngineError.invalid("attachments") }
            let c = try await open(id, p, project, chats, check)
            let taken = try uploads.take(ids, device: device)
            do { _ = try await ChatRequests.perform(name, Params(["text": text, "files": taken.map(\.url.path) + named]), in: c) } catch {
                uploads.putBack(taken)
                throw error
            }
            uploads.forget(taken)
            return ["chat": c.id]
        case _ where Self.onOpenChats.contains(name):
            guard let id, let c = chats.chat(id: id) else { throw EngineError(code: "unknownChat", message: "La chat non è più aperta sul Mac.") }
            if name == "chat.setMode", !PermissionMode.selectable.contains(PermissionMode(rawValue: try p.string("mode"))) {
                throw EngineError(code: "modeNotAllowed", message: "Questa modalità si può scegliere solo sul Mac.")
            }
            _ = try await ChatRequests.perform(name, p, in: c)
            return [:]
        default: throw Self.unknown(name)
        }
    }

    /// Files of the project that a message names. Claude would read whatever is named here, so nothing else on the Mac may be.
    private func files(_ paths: [String], in project: Project) throws -> [String] {
        try paths.map { path in
            guard !path.hasPrefix("/"), let url = PhoneContent.resolve(path, in: project.path), url.path != realPath(project.path), MessageAttachments.canAttach(url) else {
                throw EngineError(code: "notAllowed", message: "Da qui si possono allegare solo i file visibili dentro il progetto: controlla che ci siano ancora.")
            }
            return url.path
        }
    }

    private func open(_ id: String?, _ p: Params, _ project: Project, _ chats: ChatManager, _ check: () throws -> Void) async throws -> LiveChat {
        if let id, let c = chats.chat(id: id) { return c }
        if let id, p.bool("confirmed") != true, let date = content.files(of: project).first(where: { $0.id == id })?.modified, Date.now.timeIntervalSince(date) < Self.recent {
            throw EngineError(code: "inUse", message: "Questa chat è stata usata da poco fuori dall'app, per esempio nel Terminale. Se è ancora aperta lì, due programmi scriverebbero nella stessa conversazione.")
        }
        do {
            let installation = try await ChatRequests.installation(for: project.path, chats: chats, acceptsOutdated: false)
            try check()
            return chats.openFromAfar(path: project.path, session: id, installation: installation)
        } catch let error as EngineError where ["untrusted", "claudeOutdated"].contains(error.code) {
            throw EngineError(code: error.code, message: error.code == "untrusted"
                ? "Sul Mac non hai ancora confermato di fidarti di questa cartella. Apri lì una chat nel progetto, poi riprova."
                : "La versione di Claude Code sul Mac è vecchia: aggiornala, oppure apri prima una chat sul Mac.")
        }
    }

    private static func newName(_ p: Params) throws -> String {
        let name = try p.string("name").trimmingCharacters(in: .whitespacesAndNewlines)
        try FileOps.check(name: name)
        guard !name.hasPrefix(".") else { throw EngineError(code: "notAllowed", message: "I nomi che iniziano con un punto sono nascosti: si creano solo sul Mac.") }
        return name
    }

    private static func free(_ target: URL, for url: URL) throws {
        // Changing only the letter case finds the element itself.
        guard PhoneText.version(of: target).map({ $0 == PhoneText.version(of: url) }) ?? true else {
            throw EngineError(code: "nameTaken", message: "Esiste già un elemento con questo nome.")
        }
    }

    // MARK: Projects

    /// The folder of a project, with the limits that the Mac has.
    private func project(_ name: String, _ p: Params, _ project: Project, _ check: () throws -> Void) async throws -> JSONObject {
        let source = content.source, url = URL(fileURLWithPath: project.path), roots = source.projects().map(\.root)
        guard FileManager.default.fileExists(atPath: url.path) else { throw EngineError(code: "changed", message: "La cartella non c'è più sul Mac.") }
        /// Before what would take the folder away from where it is.
        func movable(_ question: String) throws {
            guard !ProjectActions.holds(url.path, any: roots) else {
                throw EngineError(code: "notAllowed", message: "Questa cartella è tra quelle scelte nelle impostazioni del Mac, o ne contiene una: si cambia solo da lì.")
            }
            guard !ProjectActions.holds(url.path, any: source.openChats.map(\.projectPath)) else {
                throw EngineError(code: "busy", message: "Ci sono chat aperte in questa cartella: chiudile, poi riprova.")
            }
            guard p.bool("confirmed") == true else { throw EngineError(code: "needsConfirmation", message: question) }
        }
        try check()
        switch name {
        case "project.create":
            guard project.isContainer || project.isRoot else { throw EngineError(code: "notAllowed", message: "Un progetto si crea solo in una cartella che ne contiene altri.") }
            let new = try ProjectActions.create(named: try Self.newName(p), in: url.path)
            // Written as the list does: the same folder may have two paths.
            let path = Paths.join(project.path, new.lastPathComponent)
            source.trust(path) // only now: a folder that was there before is never trusted from a phone
            await source.projectsChanged()
            return ["project": PhoneContent.id(path)]
        case "project.rename":
            let name = try Self.newName(p), target = url.deletingLastPathComponent().appendingPathComponent(name)
            try Self.free(target, for: url)
            try movable(ProjectActions.renameNote)
            source.folderMoved(url.path, try FileOps.rename(url, to: name).path)
            await source.projectsChanged()
            return ["project": PhoneContent.id(target.path)]
        case "project.duplicate":
            guard !project.isRoot else { throw EngineError(code: "notAllowed", message: "Questa cartella è tra quelle scelte nelle impostazioni del Mac: si duplica solo da lì.") }
            // Away from the main thread: a project can hold thousands of files.
            try await Task.detached { try FileOps.copy([url], into: url.deletingLastPathComponent()) }.value
            await source.projectsChanged()
            return [:]
        case "project.trash":
            try movable(ProjectActions.trashNote)
            try source.trash(url)
            await source.projectsChanged()
            return [:]
        case "project.favorite":
            guard let value = p.bool("value") else { throw EngineError.invalid("value") }
            source.setFavorite(project.path, value)
            return [:]
        default: throw Self.unknown(name)
        }
    }

    // MARK: Files

    private func file(_ name: String, _ p: Params, _ project: Project) throws -> JSONObject {
        let root = project.path
        let refusal = EngineError(code: "notAllowed", message: "Da qui si possono cambiare solo i file visibili dentro il progetto.")
        func place(_ key: String) throws -> URL {
            guard let url = PhoneContent.resolve(try p.string(key), in: root) else { throw refusal }
            return url
        }
        /// An element of the project, never the project itself. A link is the link, not what it leads to.
        func element() throws -> URL {
            let path = try p.string("path").split(separator: "/").joined(separator: "/")
            guard !path.isEmpty else { throw refusal }
            guard PhoneContent.resolve(path, in: root) != nil else {
                throw FileManager.default.fileExists(atPath: Paths.join(root, path)) ? refusal : EngineError(code: "changed", message: "L'elemento non c'è più: aggiorna l'elenco.")
            }
            return URL(fileURLWithPath: Paths.join(realPath(root), path))
        }
        /// Before what cannot be done on something else than what the user saw, or while Claude works in it.
        func unchanged(_ url: URL) throws {
            guard PhoneText.version(of: url) == (try p.string("version")) else {
                throw EngineError(code: "changed", message: "L'elemento è cambiato sul Mac: controlla l'elenco e riprova.")
            }
            func holds(_ path: String) -> Bool { let path = realPath(path); return path == url.path || path.hasPrefix(url.path + "/") }
            if content.source.manager?.chats.contains(where: { holds($0.projectPath) }) == true {
                throw EngineError(code: "busy", message: "Ci sono chat aperte in questa cartella: chiudile sul Mac, poi riprova.")
            }
            if content.source.projects().contains(where: { $0.isRoot && holds($0.path) }) {
                throw EngineError(code: "busy", message: "Questa cartella è tra quelle scelte nelle impostazioni del Mac: si cambia solo da lì.")
            }
        }
        func done(_ url: URL) -> JSONObject {
            content.source.filesChanged()
            return ["path": Paths.relative(url.path, to: realPath(root)) ?? ""]
        }
        let fm = FileManager.default
        switch name {
        case "file.create":
            let url = FileOps.uniqueURL(for: try Self.newName(p), in: try place("folder"), suffix: "")
            if p.bool("isFolder") == true { try fm.createDirectory(at: url, withIntermediateDirectories: false) }
            else { try Data().write(to: url, options: .withoutOverwriting) }
            return done(url)
        case "file.rename":
            let url = try element(), name = try Self.newName(p)
            try unchanged(url)
            let target = url.deletingLastPathComponent().appendingPathComponent(name)
            try Self.free(target, for: url)
            return done(try FileOps.rename(url, to: name))
        case "file.duplicate":
            let url = try element(), target = FileOps.uniqueURL(for: url.lastPathComponent, in: url.deletingLastPathComponent())
            try fm.copyItem(at: url, to: target)
            return done(target)
        case "file.move":
            let url = try element(), folder = try place("folder")
            try unchanged(url)
            guard (try? folder.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true else { throw refusal }
            guard folder.path != url.path, !folder.path.hasPrefix(url.path + "/") else {
                throw EngineError(code: "notAllowed", message: "Una cartella non si può spostare dentro sé stessa.")
            }
            guard folder.path != url.deletingLastPathComponent().path else { return done(url) }
            let target = FileOps.uniqueURL(for: url.lastPathComponent, in: folder, suffix: " 2")
            try fm.moveItem(at: url, to: target)
            return done(target)
        case "file.trash":
            let url = try element()
            guard p.bool("confirmed") == true else { throw EngineError(code: "needsConfirmation", message: "Serve una conferma.") }
            try unchanged(url)
            try content.source.trash(url)
            _ = done(url)
            return [:]
        default: throw Self.unknown(name)
        }
    }

    // MARK: Git

    private func git(_ name: String, _ p: Params, _ project: Project, _ check: () throws -> Void) async throws -> JSONObject {
        if name == "git.begin" || name == "git.perform" { return try await gitAction(name, p, project, check) }
        do {
            let (git, repository, _) = try await GitCommand.open(project.path, binary: try await GitCommand.locate())
            let root = repository.root
            if name == "git.dismissTransfer" { content.transfers.dismiss(root); return [:] }
            guard let kind = GitCommand.Transfer(rawValue: String(name.dropFirst("git.".count))) else { throw Self.unknown(name) }
            guard p.bool("confirmed") == true else { throw EngineError(code: "needsConfirmation", message: "Serve una conferma.") }
            let branch = GitParser.status(try await git.run(["status", "--porcelain=v2", "-z", "--branch", "--untracked-files=no"])).head.branch
            guard let branch, branch == (try p.string("branch")) else {
                throw EngineError(code: "changed", message: "Il branch corrente è cambiato: controlla e riprova.")
            }
            try check()
            try content.transfers.start(kind, git: git, root: root) { [source = content.source] in source.gitChanged(root) }
            return [:]
        } catch let error as GitError { throw EngineError(code: "failed", message: error.explanation) }
    }

    /// An action chosen from the menus of the Git view: what it asks first (`git.begin`), then the action itself. The question is
    /// the confirmation: an action that has one does nothing without going through `git.perform`.
    private func gitAction(_ name: String, _ p: Params, _ project: Project, _ check: () throws -> Void) async throws -> JSONObject {
        let action = try GitBridge.action(p)
        guard !PhoneContent.macOnly.contains(action.kind), let store = await content.gitStore(project, ["stashes": "1"]) else {
            throw EngineError(code: "notAllowed", message: "Questo si può fare solo sul Mac.")
        }
        defer { store.hide(project.path) }
        // The steps come from the phone, and become arguments of Git.
        if let commit = action.commit, !store.history.contains(where: { $0.id == commit && !$0.isUncommitted }) {
            throw EngineError(code: "changed", message: "Il commit non è più nel grafo: controlla e riprova.")
        }
        do {
            try check()
            var outcome = GitOutcome.none
            if name == "git.begin" {
                switch try await store.begin(action) {
                case .form(var form):
                    form.fields.removeAll { $0.id == "interactive" } // it needs the terminal
                    return ["form": form.json]
                case .done(let done): outcome = done
                }
            } else {
                guard var values = p.values["values"] as? [String: String] else { throw EngineError.invalid("values") }
                values["interactive"] = nil
                // The place read from the form: without it the branch may have moved unseen.
                let head = p.values["head"] as? String
                guard p.bool("confirmed") == true, head != nil || !GitStore.usesHead(action.kind) else { throw EngineError(code: "needsConfirmation", message: "Serve una conferma.") }
                outcome = try await store.perform(action, values: values, head: head)
            }
            if let root = store.repository?.root { content.source.gitChanged(root) }
            if case .reveal(let path) = outcome { outcome = .message(title: "Archivio creato", text: "È nella cartella Download del Mac: \(URL(fileURLWithPath: path).lastPathComponent)") }
            return ["outcome": outcome.json]
        } catch let error as GitError {
            if let root = store.repository?.root { content.source.gitChanged(root) } // conflicts are left in the files
            throw EngineError(code: "git", message: GitCommand.explanation(of: error))
        }
    }
}
