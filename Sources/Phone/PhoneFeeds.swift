import Combine
import Foundation

extension PhoneContent {
    /// What to follow for the page of a phone. Nil if it asks for something the app does not list.
    func feeds(_ v: [String: String]) -> [PhoneFeed]? {
        let lists = PhoneOverviewFeed(content: self, known: v["overview"])
        let view = v["view"] ?? "none"
        if view == "none" { return [lists] }
        guard let project = project(v["project"]) else { return nil }
        let count = min(max(v["count"].flatMap(Int.init) ?? 80, 1), 20_000)
        switch view {
        case "project": return [lists, PhoneProjectFeed(content: self, project: project)]
        case "chat", "agent":
            guard let chat = v["chat"], isListed(chat, in: project) else { return nil }
            if view == "agent", v["item"] == nil { return nil }
            return [lists, PhoneChatFeed(content: self, project: project, chat: chat, agent: view == "agent" ? v["item"] : nil, count: count)]
        case "shell":
            guard let chat = v["chat"], let item = v["item"], isListed(chat, in: project) else { return nil }
            return [lists, PhoneShellFeed(content: self, project: project, chat: chat, item: item)]
        case "files": return [lists, PhoneFilesFeed(project: project)]
        case "file":
            guard let path = v["path"], !path.isEmpty, Self.resolve(path, in: project.path) != nil else { return nil }
            return [lists, PhoneFileFeed(project: project, path: path)]
        case "git":
            return [lists, PhoneGitFeed(content: self, project: project, all: v["all"] != "0", rows: min(max(v["rows"].flatMap(Int.init) ?? 200, 1), 10_000))]
        default: return nil
        }
    }
}

// MARK: - Lists

@MainActor
final class PhoneOverviewFeed: PhoneFeed {
    private let content: PhoneContent
    private var sent: String?
    private var sinks: Set<AnyCancellable> = []

    init(content: PhoneContent, known: String?) {
        self.content = content
        sent = known
    }

    override func start() -> Bool {
        content.source.changes.sink { [weak self] in self?.changed() }.store(in: &sinks)
        content.source.manager?.objectWillChange.sink { [weak self] in self?.changed() }.store(in: &sinks)
        content.chatFolders.follow(self) { [weak self] _ in self?.changed() }
        return true // the lists can also be refreshed by hand
    }

    override func stop() {
        sinks = []
        content.chatFolders.leave(self)
    }

    override func send() {
        let overview = content.overview()
        guard let data = try? JSONSerialization.data(withJSONObject: overview, options: .sortedKeys) else { return }
        let version = Digest.hex(data, bytes: 12)
        guard version != sent else { return }
        sent = version
        emit("overview", overview.merging(["version": version]) { $1 })
    }
}

/// The chats of a project.
@MainActor
final class PhoneProjectFeed: PhoneFeed {
    private let content: PhoneContent
    private let project: Project
    private var sent: Data?
    private var isReading = false, isStale = false
    private var sinks: Set<AnyCancellable> = []

    init(content: PhoneContent, project: Project) {
        self.content = content
        self.project = project
    }

    override func start() -> Bool {
        content.source.manager?.objectWillChange.sink { [weak self] in self?.changed() }.store(in: &sinks)
        return content.chatFolders.follow(self) { [weak self, folder = ChatFolders.name(of: project.path)] in
            if $0?.contains(folder) ?? true { self?.changed() }
        }
    }

    override func stop() {
        sinks = []
        content.chatFolders.leave(self)
    }

    override func send() {
        guard !isReading else { isStale = true; return }
        isReading = true
        Task {
            let chats = await content.chats(project)
            isReading = false
            if isStale { isStale = false; changed() }
            guard let data = try? JSONSerialization.data(withJSONObject: chats, options: .sortedKeys), data != sent else { return }
            sent = data
            emit("chats", ["project": PhoneContent.id(project.path), "chats": chats])
        }
    }
}

/// The folder where Claude Code keeps the chats, watched once for all the phones.
@MainActor
final class ChatFolders {
    private let root: String
    private var watch: PhoneWatch?
    /// They get the names of the folders that changed; nil if it may be any.
    private var followers: [ObjectIdentifier: (Set<String>?) -> Void] = [:]
    /// Called before the followers.
    var onChange: (Set<String>?) -> Void = { _ in }

    init(root: String) { self.root = root }

    static func name(of project: String) -> String { SessionScanner.encode(realPath(project)) }

    @discardableResult
    func follow(_ follower: AnyObject, _ action: @escaping (Set<String>?) -> Void) -> Bool {
        followers[ObjectIdentifier(follower)] = action
        if watch == nil {
            watch = PhoneWatch(root, matters: { path, _ in path.hasSuffix(".jsonl") }) { [weak self, root] change in
                let names = change.everything ? nil
                    : Set(change.folders.compactMap { Paths.relative($0, to: root)?.split(separator: "/").first.map(String.init) })
                guard let self, names?.isEmpty != true else { return }
                onChange(names)
                followers.values.forEach { $0(names) }
            }
        }
        return watch != nil
    }

    func leave(_ follower: AnyObject) {
        followers[ObjectIdentifier(follower)] = nil
        if followers.isEmpty { watch?.stop(); watch = nil }
    }
}

// MARK: - Conversations

/// A chat, or the conversation of one of its agents. While the chat is open in the app its news come from there, a word
/// at a time; otherwise from the file Claude Code saves, a message at a time.
@MainActor
final class PhoneChatFeed: PhoneFeed {
    private let content: PhoneContent
    private let project: Project
    private let chat: String
    private let agent: String?
    private let count: Int
    private var bridge: ChatBridge?
    private var liveSink: AnyCancellable?
    private weak var observed: LiveChat?
    private var sentStamp: String?
    private var sinks: Set<AnyCancellable> = []
    /// What was sent of a saved conversation.
    private var saved: (fields: Data, items: [(id: String, data: Data)])?
    private var isReading = false, isStale = false

    init(content: PhoneContent, project: Project, chat: String, agent: String?, count: Int) {
        (self.content, self.project, self.chat, self.agent, self.count) = (content, project, chat, agent, count)
    }

    override func start() -> Bool {
        content.source.manager?.objectWillChange.sink { [weak self] in self?.changed() }.store(in: &sinks)
        return content.chatFolders.follow(self) { [weak self, folder = ChatFolders.name(of: project.path)] names in
            guard let self, names?.contains(folder) ?? true, bridge == nil else { return }
            changed()
        }
    }

    override func stop() {
        sinks = []
        liveSink = nil
        content.chatFolders.leave(self)
    }

    override func send() {
        let open = content.source.manager?.chat(id: chat)
        guard agent == nil, let open, open.surface == .chat else {
            if let open { observe(open) } // back from the terminal, or an agent at work
            else { (liveSink, observed) = (nil, nil) }
            bridge = nil
            return readSaved()
        }
        if let bridge, bridge.chat === open {
            bridge.sendChanges()
        } else {
            (saved, sentStamp) = (nil, nil)
            observe(open)
            let new = ChatBridge(chat: open, window: count) { [weak self] in self?.pass($0, $1) }
            bridge = new
            var snapshot = new.snapshot()
            snapshot["items"] = (snapshot["items"] as? [JSONObject] ?? []).map(PhoneContent.light)
            snapshot["fields"] = (snapshot["fields"] as? JSONObject ?? [:]).merging(["isLive": true]) { $1 }
            emit("chat.snapshot", snapshot)
        }
        if open.items.count < count, open.hasOlderItems { open.loadOlderItems() }
    }

    private func observe(_ open: LiveChat) {
        guard observed !== open else { return }
        observed = open
        liveSink = open.objectWillChange.sink { [weak self] in self?.changed() }
    }

    private func pass(_ name: String, _ data: JSONObject) {
        var data = data
        if let set = data["set"] as? [JSONObject] { data["set"] = set.map(PhoneContent.light) }
        emit(name, data)
    }

    private func readSaved() {
        guard !isReading else { isStale = true; return }
        isReading = true
        let open = content.source.manager?.chat(id: chat)
        let (list, path, chat, agent, count) = (content.source.listChats, project.path, chat, agent, count)
        let transcript = open?.transcriptURL
        let call = agent.flatMap { id in open?.items.last { $0.id == id } }.flatMap { if case .tool(let t) = $0.content { t } else { nil } }
        let isRunning = agent == nil ? open?.isBusy == true : call?.shownOutcome == .running
        let known = sentStamp, state = "\(isRunning)-\(open == nil)-\(open?.title ?? "")-\(call?.agentStatus ?? "")"
        Task {
            enum Reading { case missing, same, read(items: [ChatItem], hasOlder: Bool, title: String?, stamp: String) }
            let reading = await Task.detached { () -> Reading in
                guard var url = transcript ?? list(path).first(where: { $0.id == chat })?.url else { return .missing }
                let title = open == nil && agent == nil ? SessionScanner.readMeta(url) : nil
                if let agent {
                    guard let found = TranscriptReader.agentURL(startedBy: agent, session: url) else { return .missing }
                    url = found
                }
                let stamp = "\(PhoneText.version(of: url) ?? "")-\(state)"
                if stamp == known { return .same }
                guard let page = TranscriptReader(url: url, isAgent: agent != nil, isRunning: isRunning)?.previousPage(minimum: count) else { return .missing }
                return .read(items: page.items, hasOlder: page.hasMore && count < 4000, title: title?.title ?? title?.lastPrompt, stamp: stamp)
            }.value
            // An agent or a terminal at work changes many times a second.
            defer {
                Task {
                    if known != nil { try? await Task.sleep(for: .milliseconds(300)) }
                    isReading = false
                    if isStale { isStale = false; changed() }
                }
            }
            guard bridge == nil else { return } // it was opened in the app meanwhile
            guard case .read(let items, let hasOlder, let title, let stamp) = reading else {
                guard case .missing = reading else { return }
                if let call { return sendUnwritten(call) }
                if open == nil { emit("gone", ["reason": "La conversazione non è disponibile."]) }
                return
            }
            sentStamp = stamp
            send(items: items.map { item in
                // Here Claude is the one who writes to the agent, not the user.
                if agent != nil, case .user(let text, _) = item.content { return ["id": item.id, "kind": "instructions", "text": text] }
                return EngineMessages.item(item, project: project.path)
            }, fields: ["isLive": false, "isBusy": isRunning, "hasOlder": hasOlder, "latestChecklist": items.latestChecklistID ?? NSNull(),
                        "title": call?.agentTitle ?? (agent == nil ? open?.title ?? title : nil) ?? NSNull(), "status": call?.agentStatus ?? NSNull(),
                        "surface": open == nil ? "chat" : "terminal"])
        }
    }

    /// An agent whose file is not there yet, or was deleted: what the chat itself knows.
    private func sendUnwritten(_ call: ToolCall) {
        var items: [JSONObject] = []
        if let prompt = call.input["prompt"] as? String { items.append(["id": "prompt", "kind": "instructions", "text": prompt]) }
        if call.shownOutcome != .running, !call.result.isEmpty { items.append(["id": "result", "kind": "assistant", "text": call.result, "isStreaming": false]) }
        send(items: items, fields: ["isLive": false, "isBusy": call.shownOutcome == .running, "hasOlder": false, "latestChecklist": NSNull(),
                                    "title": call.agentTitle, "status": call.agentStatus, "surface": "chat"])
    }

    private func send(items: [JSONObject], fields: JSONObject) {
        func data(_ o: JSONObject) -> Data { (try? JSONSerialization.data(withJSONObject: o, options: .sortedKeys)) ?? Data() }
        let items = items.map(PhoneContent.light)
        let new = items.map { (id: $0["id"] as? String ?? "", data: data($0)) }, newFields = data(fields)
        defer { saved = (newFields, new) }
        guard let old = saved else { return emit("chat.snapshot", ["fields": fields, "items": items]) }
        let known = Dictionary(old.items.map { ($0.id, $0.data) }) { $1 }, present = Set(new.map(\.id))
        let set = zip(items, new).filter { known[$0.1.id] != $0.1.data }.map(\.0)
        let removed = old.items.map(\.id).filter { !present.contains($0) }
        // What the page has after replacing, removing and adding at the end.
        let natural = old.items.map(\.id).filter(present.contains) + new.map(\.id).filter { known[$0] == nil }
        if !set.isEmpty || !removed.isEmpty || natural != new.map(\.id) {
            emit("chat.items", ["set": set, "removed": removed, "order": natural == new.map(\.id) ? NSNull() : new.map(\.id)])
        }
        if newFields != old.fields { emit("chat.changed", ["fields": fields]) }
    }
}

/// What a command in the background writes.
@MainActor
final class PhoneShellFeed: PhoneFeed {
    private let content: PhoneContent
    private let project: Project
    private let chat: String, item: String
    private var loop: Task<Void, Never>?
    /// Up to where the file has been sent.
    private var end: Int?
    private var sentText: String?
    private var sentStatus: String?

    init(content: PhoneContent, project: Project, chat: String, item: String) {
        (self.content, self.project, self.chat, self.item) = (content, project, chat, item)
    }

    override func start() -> Bool {
        loop = Task { [weak self] in
            // Its file is in a temporary folder that also changes for other reasons: looking at its size costs less than watching.
            while !Task.isCancelled, await self?.look() == true { try? await Task.sleep(for: .seconds(1)) }
        }
        return true
    }

    override func stop() { loop?.cancel() }

    /// False once nothing more can come.
    private func look() async -> Bool {
        guard let call = await content.tool(item, chat: chat, in: project) else {
            emit("gone", ["reason": "Il comando non è più disponibile."])
            return false
        }
        let open = content.source.manager?.chat(id: chat), isRunning = call.shownOutcome == .running
        var news: JSONObject = [:]
        if let file = call.details.backgroundOutput {
            let from = end
            let part = await Task.detached { PhoneText.tail(file, after: from) }.value
            if let part, part.end != end {
                end = part.end
                news = ["text": part.text, "isAppend": part.isAppend, "start": part.start]
            } else if part == nil, sentStatus == nil { news = ["text": "", "isAppend": false, "start": 0, "isMissing": true] }
        } else {
            let text = isRunning ? await open?.taskOutput(call) : call.result
            if let text, text != sentText { sentText = text; news = ["text": text, "isAppend": false, "start": 0] }
        }
        guard !Task.isCancelled else { return false }
        if !news.isEmpty || sentStatus != call.shellStatus {
            sentStatus = call.shellStatus
            emit("shell.output", news.merging(["title": call.shellTitle, "command": call.input["command"] as? String ?? "", "status": call.shellStatus,
                                               "outcome": EngineMessages.name(call.shownOutcome), "canStop": isRunning && open?.canAnswer == true]) { $1 })
        }
        return isRunning
    }
}

// MARK: - Files

/// Says which folders of the project to read again.
@MainActor
final class PhoneFilesFeed: PhoneFeed {
    private let project: Project
    private var watch: PhoneWatch?

    init(project: Project) { self.project = project }

    /// Nothing about a hidden file leaves the Mac, not even that it changed.
    nonisolated static func isShown(_ path: String, _ namesChanged: Bool) -> Bool {
        !path.split(separator: "/").contains { $0.hasPrefix(".") } && FileIndex.matters(path, namesChanged: namesChanged)
    }

    override func start() -> Bool {
        let root = project.path
        watch = PhoneWatch(root, matters: { Self.isShown($0, $1) }) { [weak self] change in
            guard let self else { return }
            let folders = change.folders.compactMap { $0 == root ? "" : Paths.relative($0, to: root) }.filter { PhoneContent.resolve($0, in: root) != nil }
            if change.everything || folders.count > 200 { emit("files.changed", ["all": true, "folders": [String](), "names": true]) }
            else if !folders.isEmpty { emit("files.changed", ["all": false, "folders": folders.sorted(), "names": change.names]) }
        }
        return watch != nil
    }

    override func stop() { watch?.stop() }
}

@MainActor
final class PhoneFileFeed: PhoneFeed {
    private let project: Project
    private let path: String
    private var watch: PhoneWatch?
    private var sent: String?

    init(project: Project, path: String) { (self.project, self.path) = (project, path) }

    private var version: String? { PhoneContent.resolve(path, in: project.path).flatMap(PhoneText.version) }

    override func start() -> Bool {
        sent = version
        let file = URL(fileURLWithPath: Paths.join(project.path, path)), name = file.lastPathComponent
        // Also inside the folders that the list of files ignores.
        watch = PhoneWatch(file.deletingLastPathComponent().path, matters: { changed, _ in changed == name }) { [weak self] _ in self?.changed() }
        return watch != nil
    }

    override func stop() { watch?.stop() }

    override func send() {
        let now = version
        guard now != sent else { return }
        sent = now
        emit("file.changed", now.map { ["version": $0, "isMissing": false] } ?? ["isMissing": true])
    }
}

// MARK: - Git

/// The repository of a project, whoever changes it. It has a store of its own: the Git view of the Mac stays as it is.
@MainActor
final class PhoneGitFeed: PhoneFeed {
    private let content: PhoneContent
    private let project: Project
    private let rows: Int
    private let store: GitStore
    private var bridge: GitBridge!
    private var isSent = false
    private var watches: [String: PhoneWatch] = [:]
    private var sinks: Set<AnyCancellable> = []
    private var loop: Task<Void, Never>?
    private var needsRefresh = false
    private var sentTransfer: PhoneTransfers.State?

    init(content: PhoneContent, project: Project, all: Bool, rows: Int) {
        (self.content, self.project, self.rows) = (content, project, rows)
        // Nothing is remembered: the choices of the phone are in the page.
        store = GitStore(defaults: UserDefaults(suiteName: PhoneContent.gitDefaults) ?? .standard)
        super.init()
        store.showsAllBranches = all
        bridge = GitBridge(store: store) { [weak self] in self?.emit($0, PhoneContent.withoutSecrets($1)) }
    }

    override func start() -> Bool {
        store.objectWillChange.sink { [weak self] in self?.changed() }.store(in: &sinks)
        content.transfers.objectWillChange.sink { [weak self] in self?.changed() }.store(in: &sinks)
        let isWatched = follow(project.path) { FileIndex.matters($0, namesChanged: $1) }
        store.show(project.path)
        loop = Task { [weak self, store] in
            await store.refreshed()
            self?.followRepository()
        }
        return isWatched
    }

    override func stop() {
        loop?.cancel()
        sinks = []
        watches.values.forEach { $0.stop() }
        watches = [:]
        store.hide(project.path)
    }

    private func follow(_ folder: String, _ matters: @escaping @Sendable (String, Bool) -> Bool) -> Bool {
        if watches[folder] != nil { return true }
        watches[folder] = PhoneWatch(folder, matters: matters) { [weak self] _ in self?.refresh() }
        return watches[folder] != nil
    }

    /// The folder of Git tells about commits and branches; the root, about the files outside the project.
    private func followRepository() {
        guard let repository = store.repository, stream != nil else { return }
        if Paths.relative(project.path, to: repository.root) != nil { _ = follow(repository.root) { FileIndex.matters($0, namesChanged: $1) } }
        for folder in Set([repository.gitDirectory, repository.commonDirectory]) { _ = follow(folder) { Self.isState($0, $1) } }
    }

    /// Objects are written by the thousand, and locks come and go: neither says anything new.
    nonisolated static func isState(_ path: String, _ namesChanged: Bool) -> Bool {
        guard !path.hasSuffix(".lock") else { return false }
        let first = path.split(separator: "/").first.map(String.init) ?? ""
        return ["HEAD", "index", "refs", "packed-refs", "MERGE_HEAD", "CHERRY_PICK_HEAD", "REVERT_HEAD", "BISECT_LOG", "rebase-merge", "rebase-apply"].contains(first)
            || path == "logs/HEAD"
    }

    /// One reading at a time, and never stopping the one at work: under continuous changes it would never end.
    private func refresh() {
        needsRefresh = true
        guard loopIsOver else { return }
        loopIsOver = false
        loop = Task { [weak self] in
            while let self, needsRefresh, !Task.isCancelled {
                needsRefresh = false
                store.refresh()
                await store.refreshed()
                followRepository()
                // A file changed again may leave the state as it was, but not its diff.
                if isSent { emit("git.refreshed", [:]) }
                try? await Task.sleep(for: .seconds(1))
            }
            self?.loopIsOver = true
        }
    }
    private var loopIsOver = true

    override func send() {
        if isSent {
            bridge.sendChanges()
        } else {
            let isUnavailable = if case .unavailable = store.phase { true } else { false }
            guard isUnavailable || store.phase == .ready && store.isHistoryLoaded else { return }
            isSent = true
            emit("git.snapshot", PhoneContent.withoutSecrets(bridge.snapshot(rows: rows)))
        }
        let transfer = store.repository.flatMap { content.transfers.all[$0.root] }
        if transfer != sentTransfer {
            sentTransfer = transfer
            emit("git.transfer", transfer?.message ?? ["kind": NSNull()])
        }
    }
}
