import Foundation

/// Shows `GitStore` to the interface: "Vista Git" in specs/003-windows-port/contracts/engine.md.
@MainActor
final class GitBridge {
    let store: GitStore
    private let emit: (String, JSONObject) -> Void
    private var isScheduled = false
    private var counting: Task<Void, Never>?
    private var countedRevision = 0

    // What the interface already has.
    private var sentPath: String?
    private var sentRows: [GitStore.HistoryRow] = []
    /// How many rows of the history the interface wants.
    private var limit = Int.max
    private var sentSmall: [String: Data] = [:]
    private var sentStatus: GitStatus?
    private var sentLines: [String: GitChange.Lines] = [:]
    private var sentCommit: GitCommitDetail?
    private var sentReviews: [String: Set<String>] = [:]
    private var sentChange: GitStore.Content?
    private var sentFile: GitStore.Content?

    init(store: GitStore, emit: @escaping (String, JSONObject) -> Void) {
        self.store = store
        self.emit = emit
    }

    func answer(_ method: String, _ p: Params) async throws -> JSONObject {
        switch method {
        case "git.show":
            store.show(try p.string("path"))
            return snapshot()
        case "git.hide":
            store.hide(try p.string("path"))
            counting?.cancel()
        case "git.refresh": store.refresh()
        case "git.filesChanged": store.filesChanged()
        case "git.follow":
            guard let value = p.bool("value") else { throw EngineError.invalid("value") }
            store.isFollowing = value
        case "git.select":
            if p.values.keys.contains("commit") { store.selectedCommit = p.optional("commit") }
            if p.values.keys.contains("change") { store.selectedChange = p.optional("change") }
            if p.values.keys.contains("file") { store.selectedFile = p.optional("file") }
        case "git.setAllBranches":
            guard let value = p.bool("value") else { throw EngineError.invalid("value") }
            store.showsAllBranches = value
        case "git.setRemoteBranches":
            guard let value = p.bool("value") else { throw EngineError.invalid("value") }
            store.showsRemoteBranches = value
        case "git.setFilter": store.setFilter(Set(try p.strings("ids")))
        case "git.find":
            let found = store.find(try p.string("text"), backwards: p.bool("backwards") ?? false, staying: p.bool("staying") ?? false)
            return ["place": found.place, "count": found.count]
        case "git.endComparison": store.endComparison()
        case "git.menu":
            let items = if let id = p.optional("step") { store.menu(ofStep: id) } else if let id = p.optional("file") { store.menu(ofFile: id) }
                else if p.bool("operation") == true { store.operationMenu } else { store.repositoryMenu }
            return ["items": items.map(\.json)]
        case "git.begin":
            switch try await told({ try await self.store.begin(try Self.action(p)) }) {
            case .form(let form): return ["form": form.json]
            case .done(let outcome): return ["outcome": outcome.json]
            }
        case "git.perform":
            guard let values = p.values["values"] as? [String: String] else { throw EngineError.invalid("values") }
            return ["outcome": try await told { try await self.store.perform(try Self.action(p), values: values, head: p.values["head"] as? String) }.json]
        case "git.older": store.loadOlderCommits()
        case "git.push": store.start(.push)
        case "git.pull": store.start(.pull)
        case "git.dismissTransfer": store.dismissTransferProblem()
        default: throw EngineError(code: "unknownMethod", message: "Richiesta sconosciuta: \(method)")
        }
        return [:]
    }

    func told<T>(_ work: () async throws -> T) async throws -> T {
        do { return try await work() } catch let error as GitError { throw EngineError(code: "git", message: GitCommand.explanation(of: error)) }
    }

    // MARK: Actions

    static func action(_ p: Params) throws -> GitAction {
        guard let action = (p.values["action"] as? JSONObject).flatMap(GitAction.init) else { throw EngineError.invalid("action") }
        return action
    }

    /// Changes come in bursts: they leave together.
    func changed() {
        guard !isScheduled, sentPath != nil else { return }
        isScheduled = true
        Task {
            try? await Task.sleep(for: .milliseconds(20))
            isScheduled = false
            sendChanges()
        }
    }

    func snapshot(rows limit: Int = .max) -> JSONObject {
        sentPath = store.projectPath
        self.limit = limit
        sentRows = Array(store.history.prefix(limit))
        return ["path": sentPath ?? "", "fields": fields(all: true), "rows": sentRows.map(Self.row)]
    }

    func sendChanges() {
        // After a change of project the interface gets a snapshot, not differences from the previous one.
        guard let path = store.projectPath, path == sentPath else { return }
        let rows = limit < store.history.count ? Array(store.history.prefix(limit)) : store.history
        let same = zip(rows, sentRows).prefix { Self.looksSame($0, $1) }.count
        if same < max(rows.count, sentRows.count) {
            emit("git.history", ["path": path, "from": same, "rows": rows[same...].map(Self.row)])
        }
        sentRows = rows
        let fields = fields(all: false)
        if !fields.isEmpty { emit("git.changed", ["path": path, "fields": fields]) }
        countNewFiles()
    }

    /// The step of the changes not in a commit has the time of the last refresh, which is not shown.
    private static func looksSame(_ a: GitStore.HistoryRow, _ b: GitStore.HistoryRow) -> Bool {
        a.isUncommitted ? b.isUncommitted && a.graph == b.graph : a == b
    }

    /// The Mac app counts the rows on screen; here they are not known, so only the first ones are counted.
    private func countNewFiles() {
        guard store.revision != countedRevision else { return }
        countedRevision = store.revision
        counting?.cancel()
        let files = store.changesByGroup.flatMap(\.files).filter(\.isUntracked).prefix(200)
        guard !files.isEmpty else { return }
        counting = Task { [store] in
            for file in files where !Task.isCancelled { await store.countLines(of: file) }
        }
    }

    // MARK: Fields

    private func fields(all: Bool) -> JSONObject {
        var result: JSONObject = [:]
        for (key, value) in small() {
            let data = (try? JSONSerialization.data(withJSONObject: [value], options: .sortedKeys)) ?? Data()
            if all || sentSmall[key] != data { result[key] = value }
            sentSmall[key] = data
        }
        // The large ones are compared before they are turned into messages.
        if all || store.status != sentStatus || store.newFileLines != sentLines {
            (sentStatus, sentLines) = (store.status, store.newFileLines)
            result["changes"] = store.changesByGroup.flatMap(\.files).map(file)
            result["fileCount"] = store.status?.fileCount ?? 0
        }
        if all || store.commit != sentCommit || store.reviews != sentReviews {
            (sentCommit, sentReviews) = (store.commit, store.reviews)
            result["commit"] = store.commit.map { c -> JSONObject in
                ["id": c.id, "parents": c.parents, "author": c.author, "email": c.email, "date": EngineMessages.date(c.date),
                 "message": c.message, "isMerge": c.isMerge, "comparedWith": c.comparedWith ?? NSNull(), "files": c.files.map(file)]
            } ?? NSNull()
        }
        if all || store.changeContent != sentChange {
            sentChange = store.changeContent
            result["changeContent"] = content(sentChange)
        }
        if all || store.fileContent != sentFile {
            sentFile = store.fileContent
            result["fileContent"] = content(sentFile)
        }
        return result
    }

    private func small() -> JSONObject {
        var phase = "loading", error: Any = NSNull()
        switch store.phase {
        case .loading: break
        case .ready: phase = "ready"
        case .unavailable(let why):
            phase = "unavailable"
            error = ["text": why.explanation, "isNoRepository": why == .noRepository] as JSONObject
        }
        var fields: JSONObject = [
            "phase": phase, "error": error, "problem": store.problem?.explanation ?? NSNull(),
            "remoteProblem": store.remoteProblem ?? NSNull(),
            "repository": store.repository.map { ["name": $0.name, "root": Paths.native($0.root), "isShallow": $0.isShallow] as JSONObject } ?? NSNull(),
            "isInside": store.isProjectInsideRepository,
            "head": store.status.map { Self.head($0.head) } ?? NSNull(),
            "upstream": store.status?.upstream.map { ["name": $0.name, "ahead": $0.ahead ?? NSNull(), "behind": $0.behind ?? NSNull()] as JSONObject } ?? NSNull(),
            "operation": store.status?.operation?.label ?? NSNull(),
            "transfer": store.transfer.map { ["kind": $0.kind.rawValue, "problem": $0.problem ?? NSNull()] as JSONObject } ?? NSNull(),
            "action": store.action ?? NSNull(),
            "allBranches": store.showsAllBranches, "remoteBranches": store.showsRemoteBranches, "branchFilter": store.branchFilter.sorted(),
            "branches": store.references.filter { $0.kind == .branch || $0.kind == .remoteBranch }.map { ["id": $0.id, "name": $0.name, "isRemote": $0.kind == .remoteBranch] as JSONObject },
            "reveal": store.revealRequests,
            "selectedChange": store.selectedChange ?? NSNull(), "selectedCommit": store.selectedCommit ?? NSNull(), "selectedFile": store.selectedFile ?? NSNull(),
            "commitProblem": store.commitProblem?.explanation ?? NSNull(),
            "history": ["isLoaded": store.isHistoryLoaded, "hasOlder": store.hasOlderCommits, "problem": store.historyProblem?.explanation ?? NSNull(),
                        "version": store.historyVersion] as JSONObject,
        ]
        #if ENGINE
        // For the interface, which watches them.
        fields["gitFolders"] = store.repository.map { Set([$0.gitDirectory, $0.commonDirectory]).sorted().map(Paths.native) } ?? []
        #endif
        return fields
    }

    private static func head(_ head: GitStatus.Head) -> JSONObject {
        switch head {
        case .branch(let name, let commit): ["kind": "branch", "name": name, "commit": commit]
        case .detached(let commit): ["kind": "detached", "name": NSNull(), "commit": commit]
        case .unborn(let name): ["kind": "unborn", "name": name, "commit": NSNull()]
        }
    }

    private static func name(_ kind: GitChange.Kind) -> String {
        switch kind {
        case .added: "added"
        case .modified: "modified"
        case .deleted: "deleted"
        case .renamed: "renamed"
        case .conflicted: "conflicted"
        case .permissions: "permissions"
        case .submodule: "submodule"
        case .nestedRepository: "nestedRepository"
        }
    }

    private func file(_ change: GitChange) -> JSONObject {
        let parts = change.path.split(separator: "/")
        var o: JSONObject = [
            "id": change.id, "group": change.group?.rawValue ?? NSNull(), "path": change.path, "name": parts.last.map(String.init) ?? change.path,
            "folder": parts.dropLast().joined(separator: "/"), "oldPath": change.oldPath ?? NSNull(), "kind": Self.name(change.kind),
            "added": NSNull(), "removed": NSNull(), "isBinary": false, "isOutside": change.isOutsideProject, "needsReview": change.group == nil && store.needsReview(change), "fullPath": NSNull(),
        ]
        switch store.lines(of: change) {
        case .unknown: break
        case .binary: o["isBinary"] = true
        case .counted(let added, let removed): (o["added"], o["removed"]) = (added, removed)
        }
        if change.kind != .deleted, let path = store.absolutePath(change.path), FileManager.default.fileExists(atPath: path) { o["fullPath"] = Paths.native(path) }
        return o
    }

    private func content(_ content: GitStore.Content?) -> Any {
        var o: JSONObject = ["diff": NSNull(), "text": NSNull()]
        let project = store.repository?.root ?? ""
        switch content {
        case nil: return NSNull()
        case .loading: o["kind"] = "loading"
        case .diff(let diff): (o["kind"], o["diff"]) = ("diff", EngineMessages.diff(diff, project: project))
        case .conflict(let diff): (o["kind"], o["diff"]) = ("conflict", EngineMessages.diff(diff, project: project))
        case .message(let text): (o["kind"], o["text"]) = ("message", text)
        }
        return o
    }

    static func row(_ row: GitStore.HistoryRow) -> JSONObject {
        let c = row.commit, g = row.graph
        return [
            "id": c.id, "subject": c.subject, "author": c.author, "date": EngineMessages.date(c.date),
            "refs": c.references.map { r -> JSONObject in
                ["name": r.name, "kind": "\(r.kind)", "isCurrent": r.isCurrent]
            },
            "lane": g.lane, "color": g.color, "width": g.width,
            "incoming": g.incoming.flatMap { [$0.from, $0.to, $0.color] }, "outgoing": g.outgoing.flatMap { [$0.from, $0.to, $0.color] },
        ]
    }
}
