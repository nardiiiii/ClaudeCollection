import Foundation

enum ProjectActivity { case working, waiting }

/// Why a chat cannot start yet.
enum LaunchObstacle: Equatable {
    case folderMissing, claudeMissing, invalidOptions(String), untrusted
}

/// A change that needs the user's confirmation while the chat is busy.
struct ChatConfirmation {
    enum Change { case close, changeSurface }
    let change: Change
    let chatID: String
}

/// Owns the conversations open in the app: at most one per id, whatever is on screen.
@MainActor
final class ChatManager: ObservableObject {
    @Published private(set) var chats: [LiveChat] = []
    @Published var confirming: ChatConfirmation?
    /// Chat shown in each project, by project path.
    @Published private(set) var visible: [String: String] = [:]
    /// Summary for the sidebar; a chat waiting for the user wins over one that is working.
    @Published private(set) var activity: [String: ProjectActivity] = [:]
    @Published var isListOpen = false

    var isDisplayed: (LiveChat) -> Bool = { _ in false }
    var onEvent: (LiveChat, LiveChat.Event) -> Void = { _, _ in }
    var onLimits: (LimitSnapshot, String?) -> Void = { _, _ in }

    private let defaults: UserDefaults
    private let makeBackend: @MainActor (_ id: String, _ path: String, ClaudeInstallation, _ extra: [String]) -> ChatBackend
    private let locate: () async -> ClaudeInstallation?
    private var location: Task<ClaudeInstallation?, Never>?
    private let cache: InstallationCache?
    /// The last answer of the shell, used while a new one is on its way.
    private var remembered: ClaudeInstallation?
    /// Closed chats whose process is still ending.
    private var closing: [String: LiveChat] = [:]
    private var idleTimer: Timer?

    init(defaults: UserDefaults = .standard, cache: InstallationCache? = nil,
         locate: @escaping () async -> ClaudeInstallation? = ClaudeLocator.locate,
         makeBackend: @escaping @MainActor (String, String, ClaudeInstallation, [String]) -> ChatBackend = ChatBackend.live) {
        self.defaults = defaults
        self.locate = locate
        self.cache = cache
        remembered = cache?.load()
        self.makeBackend = makeBackend
    }

    // MARK: Opening

    /// Asking the login shell takes a second or more, so it is done once per launch and ahead of time.
    /// Until it answers, the previous launch's answer is used.
    func installation() async -> ClaudeInstallation? {
        let task = location ?? Task { await refreshInstallation() }
        location = task
        // An old version may have been updated since: better to wait than to warn for nothing.
        if let remembered, !remembered.isOutdated { return remembered }
        return await task.value
    }

    private func refreshInstallation() async -> ClaudeInstallation? {
        var found = await locate()
        if let f = found, f.isFromShell { cache?.save(f) }
        else if found != nil, let remembered { found = remembered } // more complete than the app's own environment
        remembered = found
        if found == nil { location = nil } // Claude may be installed later
        return found
    }

    func obstacle(path: String, installation: ClaudeInstallation?) -> LaunchObstacle? {
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: path, isDirectory: &isDirectory), isDirectory.boolValue else { return .folderMissing }
        guard installation != nil else { return .claudeMissing }
        guard let options = ExtraOptions.split(extraFlags) else { return .invalidOptions("Virgolette non chiuse.") }
        let conflicts = ExtraOptions.conflicts(in: options)
        guard conflicts.isEmpty else {
            return .invalidOptions("Non si possono usare nelle chat dentro l'app: \(conflicts.joined(separator: ", ")).")
        }
        return FolderTrust.isTrusted(path, defaults: defaults) ? nil : .untrusted
    }

    private var extraFlags: String { defaults.string(forKey: "extraFlags") ?? "" }

    func chat(id: String) -> LiveChat? { chats.first { $0.id == id } }

    func visibleChat(in path: String) -> LiveChat? { visible[path].flatMap(chat(id:)) }

    /// Shows a chat that is already open.
    @discardableResult
    func show(id: String) -> LiveChat? {
        guard let c = reopened(id: id) else { return nil }
        c.lastActive = .now
        visible[c.projectPath] = id
        return c
    }

    /// A chat already open, also one whose process is still ending.
    private func reopened(id: String) -> LiveChat? {
        if let c = closing.removeValue(forKey: id) {
            c.revive()
            chats.append(c)
        }
        return chat(id: id)
    }

    /// From the phone: the project on the Mac keeps showing what it shows, and the chat never starts with full access,
    /// whatever the extra options and the settings of Claude Code say. One already open stays as the user of the Mac left it.
    func openFromAfar(path: String, session: String?, installation: ClaudeInstallation) -> LiveChat {
        if let session, let c = reopened(id: session) { return c }
        let extra = ExtraOptions.split(extraFlags) ?? []
        let asked = ConfiguredMode.read(project: path, extra: extra) ?? .auto
        return start(path: path, session: session, title: nil, installation: installation, extra: ExtraOptions.withoutFullAccess(extra),
                     mode: asked.skipsEveryRequest ? .auto : asked, isShown: false)
    }

    /// Call only after `obstacle` returned nil. `session` is nil for a new chat.
    @discardableResult
    func open(path: String, session: String?, title: String? = nil, installation: ClaudeInstallation) -> LiveChat {
        if let session, let c = show(id: session) { return c }
        return start(path: path, session: session, title: title, installation: installation, extra: ExtraOptions.split(extraFlags) ?? [], mode: nil, isShown: true)
    }

    /// `mode` nil leaves the choice to the configuration.
    private func start(path: String, session: String?, title: String?, installation: ClaudeInstallation, extra: [String], mode: PermissionMode?, isShown: Bool) -> LiveChat {
        let id = session ?? UUID().uuidString.lowercased()
        let c = LiveChat(id: id, projectPath: path, title: title, configuredMode: ConfiguredMode.read(project: path, extra: extra),
                         backend: makeBackend(id, path, installation, extra), defaults: defaults)
        c.onLimits = { [weak self] in self?.onLimits($0, $1) }
        c.onEvent = { [weak self] chat, event in
            self?.updateActivity()
            self?.onEvent(chat, event)
        }
        if let mode { c.setMode(mode) } // before it starts, so that it is said to Claude and not only expected
        chats.append(c)
        if isShown { visible[path] = id }
        if session == nil { c.prepare() } else { c.loadHistory() }
        startIdleTimer()
        return c
    }

    func requestClose(_ c: LiveChat) {
        if c.isBusy { confirming = ChatConfirmation(change: .close, chatID: c.id) } else { close(c) }
    }

    func requestSurfaceSwitch(_ c: LiveChat) {
        if c.isBusy { confirming = ChatConfirmation(change: .changeSurface, chatID: c.id) } else { switchSurface(c) }
    }

    func switchSurface(_ c: LiveChat) {
        if c.surface == .chat { c.switchToTerminal() } else { c.switchToChat() }
    }

    /// Leaves the screen but keeps working: the chat stays among the open ones. With nothing left to do, it closes.
    func leaveWorking(_ c: LiveChat) {
        guard c.isBusy else { return close(c) }
        c.lastActive = .now
        if visible[c.projectPath] == c.id { visible[c.projectPath] = nil }
    }

    func close(_ c: LiveChat) {
        chats.removeAll { $0 === c }
        if visible[c.projectPath] == c.id { visible[c.projectPath] = nil }
        closing[c.id] = c
        c.shutDown { [weak self, weak c] in
            if let self, let c, closing[c.id] === c { closing[c.id] = nil }
        }
        updateActivity()
    }

    // MARK: Background

    var busyChats: [LiveChat] { chats.filter(\.isBusy) }

    private func updateActivity() {
        var new: [String: ProjectActivity] = [:]
        for c in chats where c.isBusy {
            if c.isWaiting { new[c.projectPath] = .waiting } else if new[c.projectPath] == nil { new[c.projectPath] = .working }
        }
        if new != activity { activity = new }
    }

    /// 30 minutes; shorter in debug builds with `defaults write local.claudeprojects.dev idleMinutes 1`.
    private var idleInterval: TimeInterval {
        #if DEBUG
        let minutes = defaults.double(forKey: "idleMinutes")
        if minutes > 0 { return minutes * 60 }
        #endif
        return 30 * 60
    }

    private func startIdleTimer() {
        guard idleTimer == nil else { return }
        idleTimer = Timer.scheduledTimer(withTimeInterval: 30, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.suspendIdleChats() }
        }
    }

    func suspendIdleChats(now: Date = .now) {
        for c in chats {
            if isDisplayed(c) { c.lastActive = now }
            else if now.timeIntervalSince(c.lastActive) >= idleInterval { c.suspend() }
        }
    }

    /// Asks a running chat, or a short process of its own. Sends no message, so it uses no limits.
    func readLimits() async -> LimitAnswer {
        if let c = chats.first(where: \.canAnswer) {
            return LimitAnswer(result: ClaudeProtocol.limitResult(await c.ask(.limits)), account: c.account)
        }
        guard let installation = await installation() else { return LimitAnswer(result: .unavailable) }
        return await LimitProbe.run(installation)
    }

    /// Ends every process, then calls back. Each one is forced to end within a few seconds.
    func shutDownAll(then: @escaping () -> Void) {
        let group = DispatchGroup()
        for c in chats {
            group.enter()
            c.shutDown { group.leave() }
        }
        group.notify(queue: .main) { then() }
    }
}

/// One short Claude process that only answers about the limits.
@MainActor
private final class LimitProbe {
    private var process: ClaudeProcess?
    private var continuation: CheckedContinuation<LimitAnswer, Never>?
    private var account: String?

    static func run(_ installation: ClaudeInstallation) async -> LimitAnswer {
        let probe = LimitProbe()
        return await withCheckedContinuation { probe.start(installation, $0) }
    }

    private func start(_ installation: ClaudeInstallation, _ continuation: CheckedContinuation<LimitAnswer, Never>) {
        self.continuation = continuation
        do {
            // An empty folder of the app: never a project, whose files could run code.
            let folder = URL.applicationSupportDirectory
                .appendingPathComponent(Paths.dataFolderName).appendingPathComponent("limits")
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let p = try ClaudeProcess(installation: installation, arguments: ClaudeProtocol.limitArguments, directory: folder.path,
                                      onEvents: { $0.forEach(self.handle) }, onExit: { _ in self.finish(.unavailable) })
            process = p
            p.send(.initialize)
            p.send(.ask(.limits, id: "limits"))
        } catch { finish(.unavailable) }
        Task { try? await Task.sleep(for: .seconds(20)); finish(.unavailable) }
    }

    private func handle(_ event: ClaudeEvent) {
        switch event {
        case .account(let a): account = a
        case .answered("limits", let body): finish(ClaudeProtocol.limitResult(body))
        case .controlFailed: finish(.unavailable)
        default: break
        }
    }

    private func finish(_ result: LimitAnswer.Result) {
        guard let continuation else { return }
        self.continuation = nil
        process?.close()
        process = nil
        continuation.resume(returning: LimitAnswer(result: result, account: account))
    }
}
