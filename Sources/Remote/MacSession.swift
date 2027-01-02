import Foundation
import Observation

enum NotFoundReason: Equatable { case offline, denied, noMac(isTooLarge: Bool) }

/// What the phone shows of a Mac, besides its lists.
enum RemoteView: Codable, Equatable, Hashable {
    case project(String)
    /// A chat still to be opened. The Mac only knows its project.
    case newChat(project: String)
    case chat(project: String, id: String)
    case agent(project: String, chat: String, item: String)
    case shell(project: String, chat: String, item: String)
    case files(project: String)
    case file(project: String, path: String)
    case git(project: String, scope: GitScope)
    // Opened from the history, which goes on being followed: closing them finds it where it was.
    case changes(project: String, scope: GitScope)
    case commit(project: String, scope: GitScope, id: String, with: GitComparison? = nil)
    /// What a file changed in a commit, or outside of any.
    case difference(project: String, scope: GitScope, commit: String?, file: String, path: String, with: GitComparison? = nil, mode: GitFileMode = .change)

    /// What the Mac is asked to send while this is on screen.
    var followed: RemoteView {
        switch self {
        case .changes(let p, let scope), .commit(let p, let scope, _, _), .difference(let p, let scope, _, _, _, _, _): .git(project: p, scope: scope)
        default: self
        }
    }

    /// One of the sides of a project, not something opened from there.
    var isSide: Bool {
        switch self {
        case .project, .files, .git: true
        default: false
        }
    }

    /// The side of the project it is opened from.
    var side: RemoteView {
        switch self {
        case .project, .files, .git: self
        case .file(let p, _): .files(project: p)
        case .changes, .commit, .difference: followed
        default: .project(project)
        }
    }

    var project: String {
        switch self {
        case .project(let p), .newChat(let p), .chat(let p, _), .agent(let p, _, _), .shell(let p, _, _), .files(let p), .file(let p, _), .git(let p, _),
             .changes(let p, _), .commit(let p, _, _, _), .difference(let p, _, _, _, _, _, _): p
        }
    }

    /// `count` is how many items of a conversation, or rows of the history.
    func values(count: Int?) -> [(String, String)] {
        let all: [(String, String?)] = switch self {
        case .project, .newChat: [("view", "project")]
        case .chat(_, let id): [("view", "chat"), ("chat", id), ("count", count.map(String.init))]
        case .agent(_, let chat, let item): [("view", "agent"), ("chat", chat), ("item", item), ("count", count.map(String.init))]
        case .shell(_, let chat, let item): [("view", "shell"), ("chat", chat), ("item", item)]
        case .files: [("view", "files")]
        case .file(_, let path): [("view", "file"), ("path", path)]
        case .git(_, let scope), .changes(_, let scope), .commit(_, let scope, _, _), .difference(_, let scope, _, _, _, _, _): [("view", "git"), ("rows", count.map(String.init))] + scope.values.map { ($0, $1) }
        }
        return [("project", project)] + all.compactMap { name, value in value.map { (name, $0) } }
    }
}

/// One linked Mac: how the link is, its lists and the view open on it. Nothing here knows about the other Macs.
@MainActor
@Observable
final class MacSession: Identifiable {
    enum State: Equatable {
        /// The first moments: most times the Mac answers at once, and a search would only flash.
        case opening
        case searching
        case linked
        /// It was linked a moment ago: what is on screen stays.
        case reconnecting
        case notFound(NotFoundReason)
        /// Said by the Mac itself, after it proved who it is.
        case revoked
        case incompatible(isAppOld: Bool)
    }

    private(set) var state = State.opening
    private(set) var mac: KnownMac
    private(set) var overview: RemoteOverview?
    private(set) var canWrite = false
    /// Changes when the app of the Mac is opened again: the outcomes it knew are gone.
    private(set) var boot: String?
    private(set) var features: Set<String> = []
    private(set) var version = ""
    /// When the Mac was last heard, to say how old is what is on screen.
    private(set) var lastData: Date?

    // The open view. Only the one that fits `view` is there.
    private(set) var view: RemoteView?
    private(set) var chat: RemoteChat?
    private(set) var shell: RemoteShell?
    private(set) var git: RemoteGit?
    private(set) var file: RemoteFile?
    private(set) var chats: [RemoteChatSummary]?
    /// Why the open view is no more, in the words of the Mac.
    private(set) var goneReason: String?

    /// What was asked and has no outcome yet.
    private(set) var acting: [RemoteAction] = []

    /// How much of a long view is wanted.
    private var count: Int?
    /// The last conversations seen, newest first: coming back shows them at once, and the next snapshot brings them up to date.
    @ObservationIgnored private var recent: [(view: RemoteView, chat: RemoteChat, count: Int)] = []
    /// The last history seen, for the same reason.
    @ObservationIgnored private var recentGit: (view: RemoteView, git: RemoteGit, count: Int)?
    @ObservationIgnored private var folders: [String: RemoteFolders] = [:]
    private var following: Task<Void, Never>?
    /// The stream is there or on its way: the address of the Mac is known.
    private var isFollowing = false
    private var patience: Task<Void, Never>?
    private var isActive = false
    private var attempts = 0

    /// Called when the Mac must be looked for; `found` or `notFound` answers.
    @ObservationIgnored var onLost: (MacSession) -> Void = { _ in }
    /// What is remembered of the Mac has changed.
    @ObservationIgnored var onRemember: (KnownMac) -> Void = { _ in }
    /// New lists have come, or there are none any more.
    @ObservationIgnored var onOverview: (MacSession) -> Void = { _ in }

    nonisolated let id: String

    private static let chatCount = 30, gitCount = 200

    init(_ mac: KnownMac) {
        self.mac = mac
        id = mac.id
    }

    var name: String { mac.shownName }
    var host: MacHost { MacHost(address: mac.address, port: mac.port, identity: mac.identity) }
    var isLinked: Bool { state == .linked }
    /// Only once the Mac has said so: a moment before nothing is known.
    var isReadOnly: Bool { boot != nil && !canWrite }

    // MARK: Life

    /// The app is in front: the Mac may have moved meanwhile.
    func activate() {
        guard !isActive else { return }
        isActive = true
        look()
    }

    /// Nothing goes on in the background.
    func deactivate() {
        isActive = false
        stop()
    }

    func retry() {
        guard isActive else { return }
        look()
    }

    private func stop() {
        following?.cancel()
        following = nil
        isFollowing = false
        patience?.cancel()
        patience = nil
    }

    /// Asks for a search. Most times the Mac is where it was: nothing is said unless that takes longer than a moment.
    private func look() {
        stop()
        switch state {
        case .linked: state = .reconnecting
        case .reconnecting: break
        default: state = .opening
        }
        patience = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(1500))
            guard !Task.isCancelled, let self, state == .opening || state == .reconnecting else { return }
            state = .searching
        }
        onLost(self)
    }

    func found(at address: IPv4) {
        guard isActive else { return }
        stop()
        following = Task { [weak self] in await self?.run(at: address) }
    }

    func notFound(_ reason: NotFoundReason) {
        guard isActive, state != .linked else { return }
        stop()
        state = .notFound(reason)
    }

    // MARK: Link

    /// What `/api/mac` and `/api/pair` say.
    struct About: Decodable {
        struct Network: Decodable { let address: String, prefix: Int }
        let `protocol`: Int, minimum: Int
        var version: String?, networks: [Network]?, key: String?, name: String?, features: [String]?
        var known: [LocalNetwork] { (networks ?? []).compactMap { n in IPv4(n.address).map { LocalNetwork(address: $0, prefix: n.prefix) } } }
        /// Without these the Mac is older than this app can use.
        var isEnough: Bool { Set(features ?? []).isSuperset(of: ["openChats", "attention"]) }
    }

    private func run(at address: IPv4) async {
        if let failure = await greet(at: address) {
            guard !Task.isCancelled else { return }
            // Found a moment ago, but it does not answer: nothing more can be said.
            state = .notFound(failure == .denied ? .denied : .noMac(isTooLarge: false))
            return
        }
        guard !Task.isCancelled, state == .linked else { return }
        attempts = 0
        await follow()
    }

    /// Shows the key to the Mac there and learns what it can do. The failure of the link, if any; what the Mac answered is in `state`.
    private func greet(at address: IPv4) async -> LinkFailure? {
        do {
            let host = MacHost(address: address, port: mac.port, identity: mac.identity), key = mac.key
            let (status, body) = try await MacConnection.ask(host, MacRequest(target: "/api/mac", key: key), within: 5)
            guard !Task.isCancelled, mac.key == key else { return nil }
            switch status {
            case 200:
                guard let about = try? JSONDecoder().decode(About.self, from: body) else { return .broken }
                version = about.version ?? ""
                features = Set(about.features ?? [])
                guard about.protocol >= LinkProtocol.minimum, about.isEnough else { end(.incompatible(isAppOld: false)); return nil }
                remember(address, about)
                patience?.cancel()
                state = .linked
            case 401: end(.revoked)
            case 426: end(.incompatible(isAppOld: true))
            default: return .broken
            }
            return nil
        } catch { return error as? LinkFailure ?? .broken }
    }

    /// Nothing more comes until the user does something about it.
    private func end(_ state: State) {
        patience?.cancel()
        self.state = state
        overview = nil
        (recent, recentGit, folders) = ([], nil, [:])
        clearView()
        onOverview(self)
    }

    private func remember(_ address: IPv4, _ about: About) {
        var new = mac
        new.address = address
        if let name = about.name, !name.isEmpty { new.name = name }
        if let network = about.known.first(where: { $0.contains(address) }) {
            new.networks = LocalNetwork.remembering(LocalNetwork(address: address, prefix: network.prefix), in: new.networks)
        } else if let network = about.known.first { new.networks = LocalNetwork.remembering(network, in: new.networks) }
        update(new)
    }

    /// For the key renewed by a new code, a name or a place in the list.
    func update(_ mac: KnownMac) {
        guard mac != self.mac, mac.identity == self.mac.identity else { return }
        let isRenewed = mac.key != self.mac.key
        self.mac = mac
        onRemember(mac)
        if isRenewed, isActive {
            state = .opening
            look()
        }
    }

    /// An address written by hand, checked like all others. Nil if the Mac is there.
    func connect(to address: IPv4) async -> LinkFailure? {
        let failure = await MacConnection.probe(MacHost(address: address, port: mac.port, identity: mac.identity), within: 5)
        if failure == nil { found(at: address) }
        return failure
    }

    // MARK: News

    /// Opens a view in place of the one before. Nil leaves only the lists, as for the Macs that are not in front.
    func show(_ view: RemoteView?) {
        let view = view?.followed
        guard view != self.view else { return }
        if let old = self.view, let chat, chat.isLoaded, let count, goneReason == nil {
            recent = [(old, chat, count)] + recent.prefix(7)
        }
        if let old = self.view, let git, git.isLoaded, let count, goneReason == nil { recentGit = (old, git, count) }
        self.view = view
        clearView()
        switch view {
        case .project, .newChat: break
        case .chat, .agent:
            let seen = recent.firstIndex { $0.view == view }.map { recent.remove(at: $0) }
            (chat, count) = (seen?.chat ?? RemoteChat(), seen?.count ?? Self.chatCount)
        case .shell: shell = RemoteShell()
        case .git:
            let seen = recentGit.flatMap { $0.view == view ? $0 : nil }
            (git, count) = (seen?.git ?? RemoteGit(), seen?.count ?? Self.gitCount)
        case .file(let project, let path): file = RemoteFile(session: self, project: project, path: path)
        case .files, .changes, .commit, .difference, nil: break
        }
        reopen()
    }

    private func clearView() { (chat, shell, git, file, chats, goneReason, count) = (nil, nil, nil, nil, nil, nil, nil) }

    /// Messages before the first one, or older commits. What is on screen stays until they arrive.
    func showOlder() {
        guard let count else { return }
        let most = chat != nil ? 20_000 : 10_000
        guard count < most else { return }
        self.count = min(count * (chat != nil ? 4 : 3), most)
        reopen()
    }
    /// How many items, or rows, were asked for: fewer on screen means that there are no others.
    var wantedCount: Int? { count }
    var canShowOlder: Bool { count.map { $0 < (chat != nil ? 20_000 : 10_000) } ?? false }

    /// The files of a project, with the folders left open. They follow the disk while `.files` is the open view.
    func files(of project: String) -> RemoteFolders {
        if let known = folders[project] { return known }
        let new = RemoteFolders(session: self, project: project)
        folders[project] = new
        return new
    }

    /// The view could not be found any more, and the user tries again.
    func reload() {
        goneReason = nil
        reopen()
    }

    private func reopen() {
        // While the Mac is being looked for it opens by itself once it is back. A stream on its way would bring the view before.
        guard isActive, state == .linked || state == .reconnecting && isFollowing else { return }
        following?.cancel()
        following = Task { [weak self] in await self?.follow() }
    }

    private func target() -> String {
        var values = goneReason == nil ? view?.values(count: count) ?? [("view", "none")] : [("view", "none")]
        if let known = overview?.version { values.append(("overview", known)) }
        return Self.target("/api/live", values)
    }

    static func target(_ path: String, _ values: [(String, String)]) -> String {
        var url = URLComponents()
        url.path = path
        url.queryItems = values.map { URLQueryItem(name: $0.0, value: $0.1) }
        return url.string?.replacingOccurrences(of: "+", with: "%2B") ?? path
    }

    /// One stream at a time, opened again when it falls.
    private func follow() async {
        isFollowing = true
        while !Task.isCancelled, state == .linked || state == .reconnecting {
            var farewell: String?
            do {
                for try await event in LiveFeed.events(from: host, key: mac.key, target: target()) {
                    guard !Task.isCancelled else { return }
                    lastData = .now
                    attempts = 0
                    if state == .reconnecting { patience?.cancel(); state = .linked }
                    if event.name == "bye" { farewell = event.data.text("reason") } else { apply(event) }
                }
            } catch {
                guard !Task.isCancelled else { return }
                if case LiveFeed.Failure.status(let status) = error {
                    if status == 404, view != nil, goneReason == nil { goneReason = "Non è più disponibile sul Mac."; continue }
                    if status == 401 { farewell = "revoked" }
                }
            }
            guard !Task.isCancelled else { return }
            attempts += 1
            if farewell == "revoked" {
                // Only the Mac, asked directly, is believed.
                _ = await greet(at: mac.address)
                guard !Task.isCancelled, state == .linked else { return }
            }
            // Two quick tries where it was, then it is looked for.
            guard attempts <= 2 else { return look() }
            state = .reconnecting
            try? await Task.sleep(for: .milliseconds(farewell == "replaced" ? 3000 : 400 * attempts))
        }
    }

    private func apply(_ event: LiveEvent) {
        let o = event.data
        switch event.name {
        case "hello":
            canWrite = o.flag("canWrite")
            boot = o.text("boot")
            // From here on the news tell of every change: what was read before may be old.
            if case .files(let project) = view { files(of: project).changed(isAll: true) }
            file?.reread()
        case "access": canWrite = o.flag("canWrite")
        case "overview":
            overview = RemoteOverview(o)
            onOverview(self)
        case "gone": goneReason = o.text("reason") ?? "Non è più disponibile sul Mac."
        case "chats": chats = o.list("chats").map(RemoteChatSummary.init)
        case "files.changed":
            guard let view else { break }
            files(of: view.project).changed(o.texts("folders"), isAll: o.flag("all"), hasNames: o.flag("names"))
        case "file.changed": file?.changed(version: o.flag("isMissing") ? nil : o.text("version"))
        default:
            chat?.apply(event)
            shell?.apply(event)
            git?.apply(event)
        }
    }

    // MARK: Actions

    /// Only for `act`, in RemoteActions.swift.
    func began(_ action: RemoteAction) { acting.append(action) }
    func ended(_ id: String) { acting.removeAll { $0.id == id } }

    // MARK: Questions

    enum QuestionFailure: Error { case notLinked, status(Int) }

    static func isGone(_ error: Error) -> Bool { if case QuestionFailure.status(404) = error { true } else { false } }

    /// Why a question had no answer, for the user.
    static func words(for error: Error) -> String {
        switch error {
        case QuestionFailure.notLinked: "Il Mac non è collegato."
        case QuestionFailure.status(404): "Non è più disponibile sul Mac."
        case QuestionFailure.status: "Il Mac non ha potuto rispondere. Riprova."
        default: "Il Mac non risponde. Riprova."
        }
    }

    /// What is not in the news: a long text, a picture, a folder. Always to this Mac, with its own key.
    func ask(_ path: String, _ values: [(String, String)], silence: TimeInterval = 10, atMost maximum: Int = 32 << 20) async throws -> Data {
        guard state == .linked || state == .reconnecting else { throw QuestionFailure.notLinked }
        let (status, body) = try await MacConnection.ask(host, MacRequest(target: Self.target(path, values), key: mac.key), within: 5, silence: silence, atMost: maximum)
        guard status == 200 else { throw QuestionFailure.status(status) }
        return body
    }

    /// A whole file of a project, into a new file that the caller deletes. Nothing is left if it fails.
    func download(_ path: String, project: String, to file: URL, progress: @escaping @MainActor (Double) -> Void) async throws {
        guard state == .linked || state == .reconnecting else { throw QuestionFailure.notLinked }
        let request = MacRequest(target: Self.target("/api/download", [("project", project), ("path", path)]), key: mac.key)
        do {
            let status = try await MacConnection.download(host, request, to: file, within: 5, silence: 60) { part in Task { @MainActor in progress(part) } }
            guard status == 200 else { throw QuestionFailure.status(status) }
        } catch {
            try? FileManager.default.removeItem(at: file)
            throw error
        }
    }

    /// The whole of a text that arrived cut. `key` is `result`, `details` or `code`.
    func wholeText(_ key: String, of item: String) async -> String? {
        var values: [(String, String)]
        switch view {
        case .chat(let project, let id): values = [("project", project), ("chat", id)]
        case .agent(let project, let chat, let agent): values = [("project", project), ("chat", chat), ("agent", agent)]
        default: return nil
        }
        values += [("item", item), ("key", key)]
        guard let data = try? await ask("/api/text", values) else { return nil }
        return ((try? JSONSerialization.jsonObject(with: data)) as? JSONObject)?.text("text")
    }

    // Git may take its time on a large repository: longer than the Mac itself waits for it.
    private func gitFields(_ values: [(String, String)]) async throws -> RemoteGitFields {
        let data = try await ask("/api/git", values, silence: 60)
        guard let fields = ((try? JSONSerialization.jsonObject(with: data)) as? JSONObject)?.object("fields") else { throw LinkFailure.broken }
        return RemoteGitFields(fields)
    }

    /// A commit never changes, its comparison with the files on the Mac does. Either it or why it cannot be read.
    func commit(_ id: String, with other: GitComparison? = nil, project: String) async throws -> (commit: RemoteCommit?, problem: String?) {
        let fields = try await gitFields([("project", project), ("stashes", "1"), ("commit", id)] + Self.values(other))
        return (fields.commit, fields.commitProblem)
    }

    /// What a file changed in a commit or, without one, outside of any. `file` is `RemoteGitFile.id`.
    func difference(_ file: String, commit: String?, with other: GitComparison? = nil, mode: GitFileMode = .change, project: String) async throws -> RemoteGitContent? {
        if let commit {
            return try await gitFields([("project", project), ("stashes", "1"), ("commit", commit), ("file", file), ("mode", mode.rawValue)] + Self.values(other)).fileContent
        }
        return try await gitFields([("project", project), ("change", file)]).changeContent
    }

    private static func values(_ other: GitComparison?) -> [(String, String)] { other.map { [("with", $0.value)] } ?? [] }

    // MARK: Git actions

    enum GitMenuTarget: Equatable { case step(String), file(String, commit: String?, with: GitComparison?), repository, operation }

    /// The Mac is too old, or this phone may only read.
    var canActOnGit: Bool { canWrite && features.contains("gitActions") }

    /// What can be done there, as the Mac says. `picked` is the commit chosen for a comparison.
    func gitMenu(_ target: GitMenuTarget, picked: String? = nil, project: String) async throws -> [GitMenuItem] {
        var values = [("project", project), ("stashes", "1")]
        switch target {
        case .step(let id): values += [("step", id)] + (picked.map { [("picked", $0)] } ?? [])
        case .file(let id, let commit, let other): values += [("file", id)] + (commit.map { [("commit", $0)] } ?? []) + Self.values(other)
        case .operation: values.append(("operation", "1"))
        case .repository: break
        }
        let data = try await ask("/api/git/menu", values, silence: 25)
        return ((try? JSONSerialization.jsonObject(with: data)) as? JSONObject)?.list("items").compactMap(GitMenuItem.init) ?? []
    }

    /// The steps that hold a text, the first ones, and how many they are.
    func findInGit(_ text: String, scope: GitScope, project: String) async throws -> (rows: [RemoteCommitRow], count: Int) {
        let data = try await ask("/api/git/find", [("project", project), ("text", text)] + scope.values, silence: 25)
        let o = (try? JSONSerialization.jsonObject(with: data)) as? JSONObject ?? [:]
        return (o.list("rows").map(RemoteCommitRow.init), o.whole("count") ?? 0)
    }

    enum GitActionResult { case form(GitForm), done(GitOutcome), failed(String) }

    /// What the Mac asks before the action; what needs no question is done at once.
    func beginGit(_ action: GitAction, project: String) async -> GitActionResult {
        result(await act("git.begin", ["project": project, "action": action.json], patience: Self.gitPatience))
    }
    func performGit(_ action: GitAction, form: GitForm, values: [String: String], project: String) async -> GitActionResult {
        result(await act("git.perform", ["project": project, "action": action.json, "values": values, "head": form.head ?? NSNull(), "confirmed": true], patience: Self.gitPatience))
    }
    /// A push may take as long as Git is given on the Mac.
    private static let gitPatience = ActionPatience(running: 630)

    private func result(_ outcome: ActionOutcome) -> GitActionResult {
        guard case .done(let o) = outcome else { return .failed(outcome.problem ?? "") }
        return o.object("form").map { .form(GitForm($0)) } ?? .done(GitOutcome(o.object("outcome") ?? [:]))
    }

    func picture(_ path: String, project: String) async -> Data? { try? await ask("/api/picture", [("project", project), ("path", path)]) }
}
