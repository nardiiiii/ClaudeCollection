import Foundation

// MARK: - Values

struct ChatItem: Identifiable {
    enum Content {
        case user(text: String, date: Date)
        case assistant(text: String, isStreaming: Bool)
        case thinking(String)
        case tool(ToolCall)
        case notice(ChatNotice)
    }
    let id: String
    var content: Content
    /// Pictures stored inside a message of the user. Files linked by this app are in its text instead.
    var images: [URL] = []
}

struct ToolCall {
    enum Outcome { case running, succeeded, failed, denied, interrupted }
    let id: String
    let name: String
    let input: JSONObject
    var outcome = Outcome.running
    var result = ""
    var details = ToolDetails()
    /// The proposed change, then the real one. After a failure or a refusal it is what did not happen.
    var diff: FileDiff?
    /// Only for an action that started an agent or a shell command.
    var agent: AgentRun?

    var isAgent: Bool { ["Task", "Agent"].contains(name) }
    var isBackgroundShell: Bool { !isAgent && details.backgroundTaskID != nil }
    /// An agent or a command in the background goes on after the action that launched it has succeeded.
    var shownOutcome: Outcome { outcome == .succeeded ? agent?.outcome ?? outcome : outcome }

    mutating func finish(_ r: ToolResult) {
        result = r.text
        details = r.details
        if outcome != .denied { outcome = r.isDenied ? .denied : r.isError ? .failed : .succeeded }
        if r.isLaunch {
            // It may be over already.
            var run = agent ?? AgentRun()
            run.taskID = run.taskID ?? r.details.backgroundTaskID
            agent = run
        } else { agent?.outcome = outcome }
        if let applied = r.diff, outcome == .succeeded { diff = applied }
        if diff == nil, outcome != .succeeded { diff = FileDiff.unplaced(tool: name, input: input) }
    }
}

struct AgentRun {
    var taskID: String?
    var outcome = ToolCall.Outcome.running
    /// How many actions it has carried out; nil until Claude Code says it.
    var actions: Int?
}

struct ChatNotice: Equatable {
    enum Kind { case interruption, error, limit, compaction, info }
    enum Action { case retry, reopen, login, openSettings }
    var kind: Kind
    var text: String
    var action: Action?

    static let interrupted = ChatNotice(kind: .interruption, text: "Risposta interrotta")
    static let compacted = ChatNotice(kind: .compaction, text: "Conversazione compattata: Claude prosegue da un riassunto")
}

/// What to show while the user waits for Claude.
struct ChatActivity: Equatable {
    enum Phase: Equatable {
        case thinking, writing, compacting, retrying(attempt: Int, of: Int)
        /// The latest action still running, and how many others are.
        case running(ToolSummary, others: Int)
    }
    struct ToolSummary: Equatable { let id: String; let name: String }
    var phase: Phase
    /// When the message was sent.
    var startedAt: Date
}

struct ContextUsage: Equatable {
    var used: Int
    /// What Claude Code really fills before compacting.
    var capacity: Int
    var model: String
    var percentage: Int { min(100, Int((Double(used) / Double(capacity) * 100).rounded())) }
    var isNearlyFull: Bool { percentage >= 80 }
}

struct PendingRequest: Identifiable {
    enum Kind { case permission, question, plan }
    let requestId: String
    let kind: Kind
    let toolName: String
    let input: JSONObject
    let suggestions: [JSONObject]
    /// Nil for actions that don't change a file, and until `isDiffPending` is false.
    var diff: FileDiff?
    var isDiffPending = false
    var id: String { requestId }

    /// What "Approva simili" would grant, always limited to this chat.
    enum Similar {
        /// Allow these rules from now on.
        case rules([JSONObject], description: String)
        /// Claude Code only offers to accept every file change.
        case acceptEdits([JSONObject])
    }

    var similar: Similar? {
        let inSession = suggestions.map { $0.merging(["destination": "session"]) { $1 } }
        // A mode change offered next to a rule is much broader than the rule: leave it out.
        let narrow = inSession.filter { $0["type"] as? String != "setMode" }
        let rules = narrow.filter { $0["type"] as? String == "addRules" && $0["behavior"] as? String == "allow" }
            .flatMap { $0["rules"] as? [JSONObject] ?? [] }
        if !rules.isEmpty {
            let names = rules.map { r in
                let tool = r["toolName"] as? String ?? toolName
                return (r["ruleContent"] as? String).map { "\(tool): \($0)" } ?? tool
            }
            return .rules(narrow, description: names.joined(separator: "\n"))
        }
        let modes = inSession.filter { $0["type"] as? String == "setMode" && $0["mode"] as? String == PermissionMode.acceptEdits.rawValue }
        return modes.isEmpty ? nil : .acceptEdits(modes)
    }
}

enum RequestDecision {
    case allow
    case allowSimilar
    /// Question text → chosen labels.
    case answer([String: String])
    case deny(String)
}

enum PermissionMode: Equatable {
    case ask, acceptEdits, auto, plan
    /// Set by the user's Claude Code configuration; shown but never offered.
    case configured(String)

    static let selectable: [PermissionMode] = [.ask, .acceptEdits, .auto, .plan]

    init(rawValue: String) {
        self = switch rawValue {
        case "default", "manual": .ask
        case "acceptEdits": .acceptEdits
        case "auto": .auto
        case "plan": .plan
        default: .configured(rawValue)
        }
    }

    var rawValue: String {
        switch self {
        case .ask: "default"
        case .acceptEdits: "acceptEdits"
        case .auto: "auto"
        case .plan: "plan"
        case .configured(let raw): raw
        }
    }

    var label: String {
        switch self {
        case .ask: "Chiedi sempre"
        case .acceptEdits: "Accetta le modifiche ai file"
        case .auto: "Automatica"
        case .plan: "Pianificazione"
        case .configured("dontAsk"): "Solo azioni già permesse"
        case .configured("bypassPermissions"): "Nessuna richiesta"
        case .configured(let raw): raw
        }
    }

    var symbol: String {
        switch self {
        case .ask: "hand.raised"
        case .acceptEdits: "square.and.pencil"
        case .auto: "bolt"
        case .plan: "list.bullet.clipboard"
        case .configured("dontAsk"): "hand.raised.slash"
        case .configured("bypassPermissions"): "exclamationmark.triangle"
        case .configured: "gearshape"
        }
    }

    var skipsEveryRequest: Bool { rawValue == "bypassPermissions" }
}

/// A model the user can pick. The list comes from Claude Code.
struct ClaudeModel: Identifiable, Equatable, Codable {
    static let defaultValue = "default"

    /// What Claude Code accepts: a short name such as "opus", or a full one.
    let value: String
    /// The full name behind it, as Claude Code reports the model in use.
    let resolved: String
    let name: String
    /// Older models, which Claude Code keeps apart.
    var isSecondary = false
    var id: String { value }
    var isDefault: Bool { value == Self.defaultValue }

    /// The mark of the longer context is not always reported.
    static func isSame(_ a: String, _ b: String) -> Bool {
        func base(_ s: String) -> String { s.hasSuffix("[1m]") ? String(s.dropLast(4)) : s }
        return base(a) == base(b)
    }
}

enum ChatState {
    case starting, ready, working, waiting, switching, failed, closed
    /// No process is running; the next message starts one. The user sees it as ready.
    case suspended
}

/// A message written while Claude works. Claude reads it as soon as the current action ends, or at the end of the answer.
struct QueuedMessage: Identifiable, Equatable {
    let id = UUID().uuidString.lowercased()
    let text: String
    /// Written after stopping the answer: it goes first, and it is sent even though the answer was stopped.
    var isUrgent = false
    /// Claude Code has it, but has not read it yet.
    var isDelivered = false
    /// The user asked to send it without waiting.
    var isRequested = false
    /// The user took it back: it goes away when Claude Code confirms.
    var isRemoved = false

    /// Not in the hands of Claude Code any more. With a new id, because it ignores one it has already seen.
    var returned: QueuedMessage { QueuedMessage(text: text, isUrgent: isUrgent) }
}

enum ChatSurface { case chat, embeddedTerminal }

@MainActor
protocol TerminalSession: AnyObject {
    var isWorking: Bool { get }
    var isWaiting: Bool { get }
    func terminate()
}

enum TerminalTitle {
    /// Claude Code shows a turning half circle in the title while it works.
    static func showsWork(_ title: String) -> Bool {
        title.first.map { "◐◓◑◒".contains($0) } ?? false
    }
}

/// How a chat reaches the outside world; tests provide their own.
@MainActor
struct ChatBackend {
    var start: (_ start: SessionStart, _ mode: PermissionMode?, _ model: String?,
                _ onEvents: @escaping @MainActor ([ClaudeEvent]) -> Void,
                _ onExit: @escaping @MainActor (ProcessExit) -> Void) throws -> ClaudeTransport
    var openTerminal: (_ start: SessionStart, _ mode: PermissionMode?, _ model: String?,
                       _ onChange: @escaping @MainActor () -> Void,
                       _ onExit: @escaping @MainActor () -> Void) -> TerminalSession
    var transcript: () -> URL?
}

// MARK: - Chat

/// A conversation open in the app. The saved copy belongs to Claude Code; this is only its live state.
@MainActor
final class LiveChat: ObservableObject, Identifiable {
    enum Event { case changed, finished, needsAnswer, failed }

    let id: String
    let projectPath: String
    @Published private(set) var title: String
    @Published private(set) var items: [ChatItem] = []
    @Published private(set) var state: ChatState
    /// Nil until Claude reports it.
    @Published private(set) var mode: PermissionMode?
    /// What the configuration says, or the mode of the app without one, to show until then.
    private let configuredMode: PermissionMode
    var shownMode: PermissionMode { mode ?? configuredMode }
    /// The models on offer: the last known list until Claude sends its own.
    @Published private(set) var models: [ClaudeModel]
    /// `ClaudeModel.value` picked here, to use again when the process restarts. Nil leaves the choice to the configuration.
    @Published private var chosenModel: String?
    /// Full name of the model Claude is really using.
    @Published private var reportedModel: String?
    @Published private(set) var surface = ChatSurface.chat
    @Published private(set) var pending: [PendingRequest] = []
    @Published private(set) var hasOlderItems = false
    @Published private(set) var isLoadingHistory = false
    @Published var draft = ""
    /// What Claude Code expects the user to write next, shown in the empty message box until the next message.
    @Published private(set) var suggestion: String?
    /// Files that will go with the draft.
    @Published private(set) var attachments: [URL] = []
    /// Nil while unknown.
    @Published private(set) var context: ContextUsage?
    /// What "/" offers; nil until Claude sends the list.
    @Published private(set) var commands: [SlashCommand]?
    @Published private var phase = TurnPhase.thinking
    private var turnStartedAt = Date.now
    /// Fingerprint of the account, for the limits.
    private(set) var account: String?
    var onLimits: (LimitSnapshot, String?) -> Void = { _, _ in }
    private(set) var terminal: TerminalSession?
    /// Last time the chat was on screen or did something.
    var lastActive = Date.now
    var onEvent: (LiveChat, Event) -> Void = { _, _ in }

    private let backend: ChatBackend
    private var transport: ClaudeTransport?
    private var generation = 0
    private var onStopped: [() -> Void] = []
    private var isStopping = false
    /// Already in the conversation, but Claude is not ready yet.
    private var queued: [String] = []
    /// Written while Claude works. They stay here after an interruption or an error, until the user goes on.
    @Published private(set) var queue: [QueuedMessage] = []
    /// The message of the conversation that left the queue by itself, last.
    private(set) var dequeuedItemID: String?
    /// Known at the first turn. Without it, messages wait here for the end of the answer.
    private var takesQueue = false
    /// The tasks Claude Code listed last as at work in the background. Each process has its own.
    private var liveTasks: Set<String> = []
    /// A queued message was asked to go at once: the answer in progress may be cut short.
    private var isMakingWay = false
    /// The turn is over, and Claude Code is about to start another with the messages it has.
    private var awaitsNextTurn = false
    private var lastPrompt: String?
    @Published private var wasInterrupted = false
    private var turnFailure: TurnFailure?
    private var reader: TranscriptReader?
    /// The mode to use again when the process restarts: only one that differs from the configured one.
    private var chosenMode: PermissionMode?
    /// `chosenMode` comes from the app, not from the user: Claude may start in another one without a warning.
    private var isModeByDefault: Bool
    /// The mode Claude is really in, to go back to when it refuses the chosen one.
    private var reportedMode: PermissionMode?
    /// Ids of the model changes Claude has not answered yet, oldest first.
    private var modelRequests: [String] = []
    /// The one the current process was started with.
    private var startedModel: String?
    /// Grows at every change of model, to recognize what was asked before it.
    private var modelChanges = 0
    private var streamedText = ""
    private var flushTask: Task<Void, Never>?
    private var questions: [String: CheckedContinuation<JSONObject?, Never>] = [:]
    private let defaults: UserDefaults
    private static let terminalOnlyKey = "terminalOnlyCommands"
    private static let modelsKey = "claudeModels"

    static let untitled = "Nuova chat"
    /// A name given before Claude Code created the file of the chat.
    private var unsavedTitle: String?

    /// `configuredMode` is nil if the user configured none: the chat then starts in the automatic one.
    init(id: String, projectPath: String, title: String? = nil, configuredMode: PermissionMode? = .ask, backend: ChatBackend, defaults: UserDefaults = .standard) {
        self.configuredMode = configuredMode ?? .auto
        chosenMode = configuredMode == nil ? .auto : nil
        isModeByDefault = configuredMode == nil
        self.id = id
        self.projectPath = projectPath
        self.title = title ?? Self.untitled
        self.backend = backend
        self.defaults = defaults
        models = defaults.data(forKey: Self.modelsKey).flatMap { try? JSONDecoder().decode([ClaudeModel].self, from: $0) } ?? []
        state = .suspended
    }

    var transcriptURL: URL? { backend.transcript() }
    var hasTranscript: Bool { transcriptURL != nil }
    private var sessionStart: SessionStart { hasTranscript ? .resume(id) : .new(id) }

    var isBusy: Bool {
        if let terminal { return terminal.isWorking || terminal.isWaiting }
        return isAnswering || !queued.isEmpty || hasRunningTasks
    }
    /// Claude itself is at work, not only its agents and commands in the background.
    var isAnswering: Bool { state == .working || state == .waiting }

    private var hasRunningTasks: Bool {
        items.contains { if case .tool(let t) = $0.content { (t.isAgent || t.isBackgroundShell) && t.shownOutcome == .running } else { false } }
    }

    /// The agents and the commands in the background started since the last message of the user, and the older ones still running.
    var backgroundTasks: [ToolCall] {
        var found: [ToolCall] = [], isRecent = true
        for item in items.reversed() {
            switch item.content {
            case .user: isRecent = false
            case .tool(let t) where t.isAgent || t.isBackgroundShell:
                if t.shownOutcome == .running || isRecent && t.shownOutcome != .denied { found.append(t) }
            default: break
            }
        }
        return found.reversed()
    }
    var isWaiting: Bool { terminal?.isWaiting ?? (state == .waiting) }
    var canSend: Bool { surface == .chat && [.ready, .suspended, .starting, .failed].contains(state) && queued.isEmpty }
    /// Claude is busy with an answer: a message can wait for its end.
    var canQueue: Bool { surface == .chat && (isAnswering || state == .starting && !queued.isEmpty) }
    var canSendDraft: Bool { (canSend || canQueue) && hasDraft }
    var hasDraft: Bool { !attachments.isEmpty || !draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    /// A process is running and can answer questions.
    var canAnswer: Bool { transport != nil && !isStopping && [.ready, .working, .waiting].contains(state) }

    /// Nil when Claude is idle or waits for the user.
    var activity: ChatActivity? {
        guard surface == .chat, state == .working || state == .starting && !queued.isEmpty else { return nil }
        var running: [ToolCall] = []
        for item in items.reversed() {
            if case .user = item.content { break }
            if case .tool(let t) = item.content, t.outcome == .running { running.append(t) }
        }
        let shown: ChatActivity.Phase = if let latest = running.first {
            .running(.init(id: latest.id, name: latest.name), others: running.count - 1)
        } else {
            switch phase {
            case .thinking: .thinking
            case .writing: .writing
            case .compacting: .compacting
            case .retrying(let attempt, let most): .retrying(attempt: attempt, of: most)
            }
        }
        return ChatActivity(phase: shown, startedAt: turnStartedAt)
    }

    /// What the list of open chats shows about it.
    enum Status { case empty, ready, working, waiting, failed }
    var status: Status {
        if isWaiting { return .waiting }
        if isBusy { return .working }
        if state == .failed { return .failed }
        guard surface == .chat else { return .ready }
        guard let last = items.last else { return isLoadingHistory ? .ready : .empty }
        // After a failed turn the process is ready again: only the notice, with its way out, tells.
        if case .notice(let n) = last.content, n.kind == .error || n.kind == .limit, n.action != nil { return .failed }
        return .ready
    }

    /// The action whose input Claude is writing.
    var writingTool: String? { if case .writing(let tool) = phase { tool } else { nil } }

    private let clawd = ClawdDirector()
    var clawdDoing: ClawdDoing { clawd.doing(of: self) }

    /// Interrupting is over once the turn ends.
    var isInterrupting: Bool { wasInterrupted && state == .working }

    /// The id of the last item when it is a notice whose action would work now.
    var actionableNoticeID: String? {
        guard let last = items.last, case .notice(let notice) = last.content, let action = notice.action else { return nil }
        let works = switch action {
        case .retry: canSend && lastPrompt != nil
        case .reopen: state == .failed
        case .login: surface == .chat
        case .openSettings: true
        }
        return works ? last.id : nil
    }

    // MARK: Process

    /// Starts Claude ahead of the first message, so that the answer comes sooner.
    func prepare() {
        if state == .suspended, surface == .chat { start() }
    }

    private func start() {
        set(.starting)
        guard !isStopping else { onStopped.append { [weak self] in self?.start() }; return }
        generation += 1
        let g = generation
        takesQueue = false
        liveTasks = []
        modelRequests = []
        startedModel = chosenModel
        do {
            let t = try backend.start(sessionStart, chosenMode, chosenModel,
                { [weak self] events in if let self, self.generation == g { events.forEach(self.handle) } },
                { [weak self] exit in if let self, self.generation == g { self.exited(exit) } })
            transport = t
            t.send(.initialize)
        } catch {
            fail(error.localizedDescription, action: .reopen)
        }
    }

    /// Runs `then` once no process is attached to the conversation any more.
    private func stop(then: @escaping () -> Void) {
        guard let transport else { then(); return }
        onStopped.append(then)
        guard !isStopping else { return }
        isStopping = true
        dropQuestions()
        transport.close()
    }

    // MARK: Questions

    /// Nil if Claude does not answer in time, refuses or ends. Never affects the conversation.
    func ask(_ question: ClaudeQuestion, timeout: Duration = .seconds(10)) async -> JSONObject? {
        guard canAnswer, let transport else { return nil }
        let id = UUID().uuidString
        return await withCheckedContinuation { continuation in
            questions[id] = continuation
            transport.send(.ask(question, id: id))
            Task { [weak self] in
                try? await Task.sleep(for: timeout)
                self?.resolve(id, with: nil)
            }
        }
    }

    @discardableResult
    private func resolve(_ id: String, with answer: JSONObject?) -> Bool {
        guard let continuation = questions.removeValue(forKey: id) else { return false }
        continuation.resume(returning: answer)
        return true
    }

    private func dropQuestions() {
        questions.keys.forEach { resolve($0, with: nil) }
    }

    /// False if Claude Code did not accept. What is shown changes only when it reports the end.
    func stopTask(_ call: ToolCall) async -> Bool {
        guard let task = call.agent?.taskID, call.shownOutcome == .running else { return false }
        return await ask(.stopTask(task)) != nil
    }

    /// For the commands whose output file is not known. Nil once the process is over.
    func taskOutput(_ call: ToolCall) async -> String? {
        guard let task = call.agent?.taskID else { return nil }
        return await ask(.taskOutput(task))?["output"] as? String
    }

    private func refreshContext() {
        Task { [weak self] in
            guard let self, canAnswer else { return }
            let changes = modelChanges
            let answer = await ask(.context)
            guard let usage = ClaudeProtocol.contextUsage(answer) else { return }
            context = usage
            if changes == modelChanges, modelRequests.isEmpty, !usage.model.isEmpty { modelReported(usage.model) }
        }
    }

    private func exited(_ exit: ProcessExit) {
        dropQuestions()
        flushStreamedText()
        transport = nil
        settleTurn()
        settleAgents()
        wasInterrupted = false
        isMakingWay = false
        awaitsNextTurn = false
        queue.removeAll(where: \.isRemoved)
        queue = queue.map { $0.isDelivered ? $0.returned : $0 }
        if isStopping {
            isStopping = false
            let actions = onStopped
            onStopped = []
            actions.forEach { $0() }
        } else if exit.errorOutput.contains("unknown option") || exit.errorOutput.contains("argument") && state == .starting {
            fail("Claude Code non accetta le opzioni extra: \(exit.errorOutput)", action: .openSettings)
        } else {
            let detail = exit.errorOutput.isEmpty ? "" : "\n\(exit.errorOutput)"
            fail("Claude si è chiuso in modo inatteso.\(detail)", action: .reopen)
        }
    }

    private func fail(_ text: String, action: ChatNotice.Action) {
        queued = []
        append(.notice(ChatNotice(kind: .error, text: text, action: action)))
        set(.failed)
        onEvent(self, .failed)
    }

    /// Frees the process of an idle chat. The next message resumes the conversation.
    func suspend() {
        guard state == .ready, surface == .chat, pending.isEmpty, !hasRunningTasks else { return }
        set(.suspended)
        stop {}
    }

    /// Stops everything, for closing the chat or quitting.
    func shutDown(then: @escaping () -> Void = {}) {
        queued = []
        queue = []
        set(.closed)
        if let terminal {
            onStopped.append(then)
            terminal.terminate()
        } else {
            stop(then: then)
        }
    }

    /// The chat was reopened while its old process was still ending.
    func revive() {
        if state == .closed { set(.suspended) }
    }

    // MARK: User actions

    /// `title` comes from `ChatTitle.clean`.
    func rename(_ title: String) throws {
        if let file = transcriptURL {
            try ChatTitle.save(title, session: id, to: file)
            unsavedTitle = nil
        } else {
            unsavedTitle = title
        }
        self.title = title
        onEvent(self, .changed)
    }

    private func saveTitle() {
        guard let title = unsavedTitle, let file = transcriptURL else { return }
        do {
            try ChatTitle.save(title, session: id, to: file)
            unsavedTitle = nil
        } catch {} // tried again at the end of the next turn
    }

    func send(_ text: String) {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard canSend, !text.isEmpty else { return }
        if title == Self.untitled { title = String(MessageAttachments.title(of: text).replacingOccurrences(of: "\n", with: " ").prefix(80)) }
        append(.user(text: text, date: .now))
        submit(text)
    }

    func sendDraft() {
        guard canSendDraft else { return }
        let text = MessageAttachments.compose(text: draft, files: attachments)
        draft = ""
        attachments = []
        sendOrQueue(text)
    }

    /// Sends the message now or, while Claude works, as soon as Claude can read it.
    func sendOrQueue(_ text: String) {
        guard canQueue else { return send(text) }
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        let message = QueuedMessage(text: text, isUrgent: wasInterrupted)
        let place = message.isUrgent ? queue.firstIndex { !$0.isUrgent } : nil
        queue.insert(message, at: place ?? queue.count)
        deliverQueue()
    }

    /// Claude Code reads them between one action and the next, without waiting for the end of the answer.
    private func deliverQueue() {
        guard takesQueue, isAnswering, !wasInterrupted, !isStopping, let transport else { return }
        for i in queue.indices where !queue[i].isDelivered {
            transport.send(.message(queue[i].text, id: queue[i].id))
            queue[i].isDelivered = true
        }
    }

    /// A message Claude Code already has leaves when it confirms: it may have just been read.
    func removeQueued(_ id: String) {
        guard let i = queue.firstIndex(where: { $0.id == id }) else { return }
        guard queue[i].isDelivered else { queue.remove(at: i); return }
        queue[i].isRemoved = true
        Task { await ask(.withdraw(id)) }
    }

    /// Without waiting: it cuts short what Claude is doing, or starts again a queue left waiting by an interruption or an error.
    func sendQueued(_ id: String) {
        guard let i = queue.firstIndex(where: { $0.id == id }), !queue[i].isRequested else { return }
        if canSend { return send(queue.remove(at: i).text) }
        guard isAnswering, !wasInterrupted else { return }
        queue[i].isRequested = true
        if queue[i].isDelivered {
            guard !awaitsNextTurn else { return }
            isMakingWay = true
            transport?.send(.sendNow(id))
        } else {
            queue[i].isUrgent = true
            queue.insert(queue.remove(at: i), at: 0)
            interrupt()
        }
    }

    private func messageTaken(_ id: String) {
        guard let i = queue.firstIndex(where: { $0.id == id }) else { return }
        let message = queue.remove(at: i)
        awaitsNextTurn = false
        isMakingWay = false
        finishStreaming(with: nil)
        if !message.isRequested { dequeuedItemID = id }
        items.append(ChatItem(id: id, content: .user(text: message.text, date: .now)))
        lastPrompt = message.text
        phase = .thinking
    }

    /// By the user, or by an interruption: then it waits here for the user to go on.
    private func messageWithdrawn(_ id: String) {
        guard let i = queue.firstIndex(where: { $0.id == id }) else { return }
        if queue[i].isRemoved { queue.remove(at: i) } else { queue[i] = queue[i].returned }
        // Nothing is left to start the turn that was expected.
        guard awaitsNextTurn, !queue.contains(where: \.isDelivered) else { return }
        awaitsNextTurn = false
        let interrupted = wasInterrupted
        wasInterrupted = false
        set(.ready)
        if !interrupted { onEvent(self, .finished) }
        if !interrupted || queue.first?.isUrgent == true { sendNextQueued() }
    }

    private func sendNextQueued() {
        guard canSend, !queue.isEmpty else { return }
        send(queue.removeFirst().text)
        dequeuedItemID = items.last?.id
    }

    func attach(_ files: [URL]) {
        for file in files where !attachments.contains(file) { attachments.append(file) }
        if !attachments.isEmpty { prepare() }
    }

    func removeAttachment(_ file: URL) {
        attachments.removeAll { $0 == file }
    }

    private func submit(_ text: String) {
        lastPrompt = text
        suggestion = nil
        turnStartedAt = .now
        phase = .thinking
        queued.append(text)
        switch state {
        case .ready: flushQueue()
        case .suspended, .failed: start()
        default: break
        }
    }

    private func flushQueue() {
        guard state == .ready, let transport, !queued.isEmpty else { return }
        turnFailure = nil
        wasInterrupted = false
        isMakingWay = false
        transport.send(.message(queued.removeFirst()))
        set(.working)
        deliverQueue()
    }

    func interrupt() {
        guard state == .working || state == .waiting, !wasInterrupted else { return }
        wasInterrupted = true
        pending = []
        transport?.send(.stop)
        set(.working)
    }

    func setMode(_ new: PermissionMode) {
        guard surface == .chat, new != mode else { return }
        chosenMode = new
        isModeByDefault = false
        if let transport, !isStopping, state != .starting {
            transport.send(.setMode(new.rawValue)) // `mode` follows when Claude confirms
        } else {
            mode = new
        }
    }

    /// The entry of `models` in use, if known.
    var shownModel: ClaudeModel? {
        if let chosenModel, let m = models.first(where: { $0.value == chosenModel }) { return m }
        guard let current = chosenModel ?? reportedModel else { return nil }
        return models.first { !$0.isDefault && $0.resolved == current }
            ?? models.first { !$0.isDefault && ClaudeModel.isSame($0.resolved, current) }
    }

    /// Nil while unknown.
    var modelName: String? { shownModel.map(name(of:)) ?? chosenModel ?? reportedModel }

    /// The default entry is named after the model it stands for.
    func name(of model: ClaudeModel) -> String {
        guard model.isDefault else { return model.name }
        return models.first { !$0.isDefault && $0.resolved == model.resolved }?.name ?? model.resolved
    }

    /// During an answer it applies from the next step.
    func setModel(_ new: ClaudeModel) {
        guard surface == .chat, state != .switching, state != .closed, new != shownModel else { return }
        chosenModel = new.value
        modelChanges += 1
        // While Claude starts, `ready` takes care of it.
        if transport != nil, !isStopping, state != .starting { sendModel(new.value) }
    }

    private func sendModel(_ model: String) {
        let id = UUID().uuidString
        modelRequests.append(id)
        transport?.send(.setModel(model, id: id))
    }

    /// The model can also change elsewhere, for example with "/model": what Claude says wins.
    private func modelReported(_ model: String) {
        reportedModel = model
        guard let chosenModel else { return }
        let expected = models.first { $0.value == chosenModel }?.resolved ?? chosenModel
        if !ClaudeModel.isSame(expected, model) { self.chosenModel = model }
    }

    /// False if the answer is not about a change of model. `failure` is nil when Claude accepted it.
    private func modelAnswered(_ id: String, model: String? = nil, failure: String? = nil) -> Bool {
        guard let i = modelRequests.firstIndex(of: id) else { return false }
        let isLatest = i == modelRequests.count - 1
        modelRequests.remove(at: i)
        if let model { reportedModel = model }
        guard isLatest else { return true } // a later choice is on its way
        if let failure {
            let refused = modelName ?? ""
            chosenModel = reportedModel
            let kept = modelName.map { " Resta \($0)." } ?? ""
            append(.notice(ChatNotice(kind: .error, text: "Claude non ha attivato il modello \(refused).\(kept) \(failure)")))
        }
        refreshContext() // each model has its own capacity
        return true
    }

    func respond(to request: PendingRequest, _ decision: RequestDecision) {
        guard let i = pending.firstIndex(where: { $0.id == request.id }) else { return }
        // From the request, which showed it until now, to the action.
        if let diff = pending[i].diff, let item = askedItem(request) { updateTool(item.id) { $0.diff = diff } }
        pending.remove(at: i)
        switch decision {
        case .allow:
            transport?.send(.allow(requestId: request.id, input: request.input, permissions: []))
        case .allowSimilar:
            let permissions: [JSONObject] = switch request.similar {
            case .rules(let p, _), .acceptEdits(let p): p
            case nil: []
            }
            transport?.send(.allow(requestId: request.id, input: request.input, permissions: permissions))
        case .answer(let answers):
            transport?.send(.allow(requestId: request.id, input: request.input.merging(["answers": answers]) { $1 }, permissions: []))
        case .deny(let message):
            markDenied(request)
            transport?.send(.deny(requestId: request.id, message: message))
        }
        phase = .thinking
        set(pending.isEmpty ? .working : .waiting)
    }

    func perform(_ action: ChatNotice.Action) {
        switch action {
        case .retry: if canSend, let lastPrompt { submit(lastPrompt) }
        case .reopen: if state == .failed { start() }
        case .login: switchToTerminal()
        case .openSettings: break // handled by the view
        }
    }

    // MARK: Events

    func handle(_ event: ClaudeEvent) {
        guard !isStopping else { return } // the saved conversation has the rest
        if case .textDelta(let text) = event {
            streamedText += text
            // Redrawing at every token would be wasted work.
            flushTask = flushTask ?? Task { [weak self] in
                try? await Task.sleep(for: .milliseconds(50))
                if !Task.isCancelled { self?.flushStreamedText() }
            }
            return
        }
        flushStreamedText()
        switch event {
        case .textDelta: break
        case .ready(let reported, _):
            guard state == .starting else { return }
            reportedMode = reported.map(PermissionMode.init(rawValue:))
            // Some models and accounts do not have the automatic mode.
            if isModeByDefault, let reportedMode, reportedMode != chosenMode { chosenMode = nil }
            if let reportedMode, chosenMode == nil || chosenMode == reportedMode { mode = reportedMode }
            set(.ready)
            if let chosenMode, let reported, chosenMode.rawValue != reported { transport?.send(.setMode(chosenMode.rawValue)) }
            if let chosenModel, chosenModel != startedModel { sendModel(chosenModel) }
            refreshContext()
            flushQueue()
        case .modeChanged(let raw):
            let new = PermissionMode(rawValue: raw)
            reportedMode = new
            guard new != mode else { return }
            if mode != nil || chosenMode != nil { chosenMode = new }
            mode = new
        case .takesQueue:
            takesQueue = true
            deliverQueue()
        case .messageTaken(let id):
            messageTaken(id)
        case .messageWithdrawn(let id):
            messageWithdrawn(id)
        case .suggestion(let text):
            // Too late if another message has left in the meantime.
            if state == .ready { suggestion = text }
        case .assistant(let blocks, let failure):
            if let failure { turnFailure = failure; discardStreamingItem(); return }
            for b in blocks {
                switch b {
                case .text(let text): finishStreaming(with: text)
                case .thinking(let text):
                    finishStreaming(with: nil)
                    append(.thinking(text))
                case .toolResult(let r): updateTool(r.toolUseID) { $0.finish(r) }
                case .toolUse(let toolID, let name, let input):
                    finishStreaming(with: nil)
                    items.append(ChatItem(id: toolID, content: .tool(ToolCall(id: toolID, name: name, input: input))))
                }
            }
        case .toolResults(let results):
            for r in results {
                updateTool(r.toolUseID) {
                    let wasRefused = $0.outcome == .denied
                    $0.finish(r)
                    if wasInterrupted || isMakingWay, !wasRefused, $0.outcome != .succeeded { $0.outcome = .interrupted }
                }
            }
            phase = .thinking
        case .agent(let update):
            updateAgent(update)
        case .liveTasks(let tasks):
            // Only those listed before: one just started may not be in the list yet.
            let gone = liveTasks.subtracting(tasks)
            liveTasks = tasks
            // Their end comes first. If it was missed, how they ended is unknown, but they are over.
            for id in gone { updateAgent(AgentUpdate(taskID: id, toolUseID: nil, change: .ended(.interrupted))) }
        case .request(let request):
            guard !wasInterrupted else { transport?.send(.deny(requestId: request.id, message: "Interrotto dall'utente")); return }
            pending.append(request)
            loadDiff(for: request)
            set(.waiting)
            onEvent(self, .needsAnswer)
        case .requestCancelled(let requestID):
            pending.removeAll { $0.id == requestID }
            if state == .waiting, pending.isEmpty { set(.working) }
        case .unsupportedRequest(let requestID):
            transport?.send(.reject(requestId: requestID))
        case .answered(let id, let answer):
            if !modelAnswered(id, model: answer["model"] as? String) { resolve(id, with: answer) }
        case .commands(let list):
            let terminalOnly = Set(defaults.stringArray(forKey: Self.terminalOnlyKey) ?? [])
            commands = list.map { var c = $0; c.isTerminalOnly = terminalOnly.contains(c.name); return c }
        case .terminalOnlyCommands(let names):
            // Known only from the first turn on: remembered for the next chats.
            defaults.set(names, forKey: Self.terminalOnlyKey)
            commands = commands?.map { var c = $0; c.isTerminalOnly = names.contains(c.name); return c }
        case .models(let list):
            guard !list.isEmpty, list != models else { return }
            models = list
            defaults.set(try? JSONEncoder().encode(list), forKey: Self.modelsKey)
        case .account(let new):
            account = new
        case .limits(let snapshot):
            onLimits(snapshot, account)
        case .phase(let new):
            if phase != new { phase = new }
        case .compacted:
            append(.notice(.compacted))
            refreshContext()
        case .notice(let text):
            finishStreaming(with: nil)
            append(.notice(ChatNotice(kind: .info, text: text)))
        case .controlFailed(let message, let id):
            if let id, modelAnswered(id, failure: message) || resolve(id, with: nil) { return }
            if state == .starting { fail("Claude Code non si è avviato correttamente. \(message)", action: .reopen) }
            else if let refused = chosenMode, let reportedMode, refused != reportedMode {
                // For example, some models do not have the automatic mode.
                chosenMode = reportedMode
                mode = reportedMode
                append(.notice(ChatNotice(kind: .error, text: "Claude non ha attivato la modalità \"\(refused.label)\": resta \"\(reportedMode.label)\". \(message)")))
            }
        case .turnEnded(let isError, let message):
            endTurn(isError: isError, message: message)
        }
    }

    private func endTurn(isError: Bool, message: String?) {
        settleTurn()
        saveTitle()
        let interrupted = wasInterrupted || isMakingWay
        wasInterrupted = false
        isMakingWay = false
        if interrupted {
            append(.notice(.interrupted))
        } else if isError {
            append(.notice(notice(for: message ?? "")))
        }
        turnFailure = nil
        // Claude Code goes on by itself with the messages it has: the chat never stops being at work.
        awaitsNextTurn = isAnswering && queue.contains(where: \.isDelivered)
        if awaitsNextTurn {
            turnStartedAt = .now
            phase = .thinking
            set(.working)
            refreshContext()
            return
        }
        if state != .closed, state != .switching { set(.ready) }
        if !interrupted { onEvent(self, isError ? .failed : .finished) }
        refreshContext()
        flushQueue()
        // Going on by itself after an error or a stop could do what the user no longer wants.
        if !interrupted && !isError || queue.first?.isUrgent == true { sendNextQueued() }
    }

    private func notice(for message: String) -> ChatNotice {
        let text = message.isEmpty ? "Claude non ha completato la risposta." : message
        switch turnFailure {
        case .authentication:
            return ChatNotice(kind: .error, text: "Serve l'accesso a Claude. Completalo nel terminale, poi torna alla chat.", action: .login)
        case .limit:
            return ChatNotice(kind: .limit, text: text, action: .retry)
        default:
            return ChatNotice(kind: .error, text: text, action: .retry)
        }
    }

    /// Nothing can be running or waiting for an answer once a turn is over.
    private func settleTurn() {
        finishStreaming(with: nil)
        pending = []
        // Also before the last message of the user, which may have been read in the middle of the turn.
        for i in items.indices {
            guard case .tool(var t) = items[i].content, t.outcome == .running else { continue }
            t.outcome = wasInterrupted || isMakingWay || isStopping ? .interrupted : .failed
            if t.diff == nil { t.diff = FileDiff.unplaced(tool: t.name, input: t.input) }
            items[i].content = .tool(t)
        }
    }

    /// Agents and commands in the background outlive the turn, but not the process.
    private func settleAgents() {
        for i in items.indices {
            guard case .tool(var t) = items[i].content, t.agent?.outcome == .running else { continue }
            t.agent?.outcome = .interrupted
            items[i].content = .tool(t)
        }
    }

    private func updateAgent(_ update: AgentUpdate) {
        // An agent woken up again keeps its task, but reports another action.
        let index = items.lastIndex {
            guard case .tool(let t) = $0.content,
                  t.isAgent || t.isBackgroundShell || ["Bash", "PowerShell", "Monitor"].contains(t.name) else { return false }
            return t.agent?.taskID == update.taskID || t.id == update.toolUseID
        }
        guard let index, case .tool(var t) = items[index].content else { return }
        switch update.change {
        case .started:
            t.agent = AgentRun(taskID: update.taskID, actions: t.agent?.actions)
        case .progress(let actions):
            t.agent?.actions = actions
        case .ended(let outcome):
            guard t.agent?.outcome == .running else { return }
            t.agent?.outcome = outcome
        }
        items[index].content = .tool(t)
        lastActive = .now
        if case .progress = update.change { return }
        onEvent(self, .changed)
    }

    // MARK: Items

    private func append(_ content: ChatItem.Content) {
        items.append(ChatItem(id: UUID().uuidString, content: content))
    }

    private var streamingIndex: Int? {
        guard let i = items.indices.last, case .assistant(_, true) = items[i].content else { return nil }
        return i
    }

    func flushStreamedText() {
        flushTask?.cancel()
        flushTask = nil
        guard !streamedText.isEmpty else { return }
        if let i = streamingIndex, case .assistant(let old, _) = items[i].content {
            items[i].content = .assistant(text: old + streamedText, isStreaming: true)
        } else {
            append(.assistant(text: streamedText, isStreaming: true))
        }
        streamedText = ""
    }

    /// The complete text replaces what was streamed, so nothing appears twice.
    private func finishStreaming(with text: String?) {
        if let i = streamingIndex, case .assistant(let partial, _) = items[i].content {
            items[i].content = .assistant(text: text ?? partial, isStreaming: false)
        } else if let text {
            append(.assistant(text: text, isStreaming: false))
        }
    }

    private func discardStreamingItem() {
        if let i = streamingIndex { items.remove(at: i) }
    }

    private func updateTool(_ toolID: String, _ change: (inout ToolCall) -> Void) {
        guard let i = items.lastIndex(where: { $0.id == toolID }), case .tool(var t) = items[i].content else { return }
        change(&t)
        items[i].content = .tool(t)
    }

    /// The file is read off the main thread; the request stays usable meanwhile.
    private func loadDiff(for request: PendingRequest) {
        guard FileDiff.isFileChange(request.toolName), let i = pending.firstIndex(where: { $0.id == request.id }) else { return }
        pending[i].isDiffPending = true
        let tool = request.toolName, input = SendableInput(value: request.input)
        Task { [weak self] in
            let diff = await Task.detached(priority: .userInitiated) { FileDiff.proposed(tool: tool, input: input.value) }.value
            guard let self, let i = pending.firstIndex(where: { $0.id == request.id }) else { return }
            pending[i].diff = diff
            pending[i].isDiffPending = false
        }
    }

    /// JSON read once and never changed.
    private struct SendableInput: @unchecked Sendable { let value: JSONObject }

    private func markDenied(_ request: PendingRequest) {
        guard let item = askedItem(request) else { return }
        updateTool(item.id) {
            $0.outcome = .denied
            if $0.diff == nil { $0.diff = FileDiff.unplaced(tool: $0.name, input: $0.input) }
        }
    }

    /// The unfinished call being asked about: the one with the same input, or the most recent of that tool.
    private func askedItem(_ request: PendingRequest) -> ChatItem? {
        let candidates = items.reversed().filter {
            if case .tool(let t) = $0.content { return t.name == request.toolName && t.outcome == .running }
            return false
        }
        return candidates.first {
            if case .tool(let t) = $0.content { return (t.input as NSDictionary).isEqual(to: request.input) }
            return false
        } ?? candidates.first
    }

    private func set(_ new: ChatState) {
        guard state != new else { return }
        state = new
        lastActive = .now
        onEvent(self, .changed)
    }

    // MARK: History

    /// Replaces the conversation with the saved one, starting from its latest messages.
    func loadHistory() {
        items = []
        hasOlderItems = false
        reader = backend.transcript().flatMap { TranscriptReader(url: $0) }
        loadOlderItems()
    }

    func loadOlderItems() {
        guard let reader, !isLoadingHistory else { return }
        isLoadingHistory = true
        Task { [weak self] in
            let page = await Task.detached(priority: .userInitiated) { reader.previousPage() }.value
            guard let self else { return }
            isLoadingHistory = false
            guard self.reader === reader else { loadOlderItems(); return } // the history was reloaded meanwhile
            items = page.items + items
            hasOlderItems = page.hasMore
        }
    }

    // MARK: Embedded terminal

    /// The same conversation goes on in Claude Code's own interface, never in both at once.
    func switchToTerminal() {
        guard surface == .chat, state != .switching, state != .closed else { return }
        queued = []
        suggestion = nil // the conversation goes on there
        set(.switching)
        stop { [weak self] in
            guard let self, state == .switching else { return }
            surface = .embeddedTerminal
            context = nil // it changes there, unseen
            var ended = false
            let t = backend.openTerminal(sessionStart, chosenMode, chosenModel,
                { [weak self] in if let self { objectWillChange.send(); lastActive = .now; onEvent(self, .changed) } },
                { [weak self] in ended = true; self?.terminalEnded() })
            // It may fail to start and report it right away.
            if !ended { terminal = t; set(.ready) }
        }
    }

    func switchToChat() {
        guard let terminal, state != .switching else { return }
        set(.switching)
        terminal.terminate()
    }

    private func terminalEnded() {
        terminal = nil
        surface = .chat
        if state != .closed {
            loadHistory()
            set(.suspended)
        }
        let actions = onStopped
        onStopped = []
        actions.forEach { $0() }
    }
}

extension [ChatItem] {
    /// The action with the current list of things to do: each one replaces those before it.
    var latestChecklistID: String? {
        last {
            guard case .tool(let t) = $0.content, t.outcome == .running || t.outcome == .succeeded else { return false }
            return ChecklistItem.list(tool: t.name, input: t.input) != nil
        }?.id
    }
}
