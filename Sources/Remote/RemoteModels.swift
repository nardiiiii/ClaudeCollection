import Foundation

// What a Mac sends, as in specs/003-windows-port/contracts/engine.md and specs/009-phone-live/contracts/live-stream.md.
// A Mac may be newer or older than the app: what is missing or unknown never makes a message unreadable.

extension [String: Any] {
    func text(_ key: String) -> String? { self[key] as? String }
    func flag(_ key: String) -> Bool { self[key] as? Bool ?? false }
    func whole(_ key: String) -> Int? { self[key] as? Int }
    func number(_ key: String) -> Double? { self[key] as? Double }
    func object(_ key: String) -> JSONObject? { self[key] as? JSONObject }
    func list(_ key: String) -> [JSONObject] { self[key] as? [JSONObject] ?? [] }
    func texts(_ key: String) -> [String] { self[key] as? [String] ?? [] }
    /// Milliseconds since 1970.
    func date(_ key: String) -> Date? { number(key).map { Date(timeIntervalSince1970: $0 / 1000) } }
}

enum RemoteActivity: String, Sendable { case working, waiting }

// MARK: - Conversation

struct RemoteItem: Identifiable, Equatable, Sendable {
    enum Content: Equatable, Sendable {
        case user(text: String, files: [String], images: [String], date: Date?)
        case assistant(text: String, isStreaming: Bool)
        case thinking(String)
        /// What Claude asked an agent to do.
        case instructions(String)
        case notice(RemoteNotice)
        case tool(RemoteTool)
        /// From a newer Mac. Shown, never left out.
        case unknown(title: String?)
    }
    let id: String
    var content: Content

    init(_ o: JSONObject) {
        id = o.text("id") ?? ""
        let text = o.text("text") ?? ""
        content = switch o.text("kind") {
        case "user": .user(text: text, files: o.texts("files"), images: o.texts("images"), date: o.date("date"))
        case "assistant": .assistant(text: text, isStreaming: o.flag("isStreaming"))
        case "thinking": .thinking(text)
        case "instructions": .instructions(text)
        case "notice": .notice(RemoteNotice(kind: RemoteNotice.Kind(rawValue: o.text("notice") ?? "") ?? .info, text: text, action: o.text("action")))
        case "tool": .tool(RemoteTool(o))
        default: .unknown(title: o.text("title"))
        }
    }

    mutating func append(_ more: String) {
        if case .assistant(let text, let isStreaming) = content { content = .assistant(text: text + more, isStreaming: isStreaming) }
    }
}

struct RemoteNotice: Equatable, Sendable {
    enum Kind: String, Sendable { case interruption, error, limit, compaction, info }
    let kind: Kind
    let text: String
    /// What the Mac offers to do about it: `retry`, `reopen`, `login` or `openSettings`.
    let action: String?
}

struct RemoteTool: Equatable, Sendable {
    enum Outcome: String, Sendable { case running, succeeded, failed, denied, interrupted }
    enum Background: String, Sendable { case agent, shell }
    /// Longer texts arrive cut, with one character more than this: the whole is asked for apart.
    static let longest = 20_000

    let name: String, title: String, summary: String, symbol: String, details: String
    let outcome: Outcome
    let result: String
    let background: Background?
    /// How many actions an agent has done.
    let actions: Int?
    let diff: RemoteDiff?
    let checklist: [ChecklistItem]?
    /// HTML written by Claude: here only as code.
    let widget: String?
    let images: [String], files: [String]
    let caption: String
    let sources: [WebSource]
    let answers: [QuestionAnswer]
    let code: NumberedText?
    let savedOutput: String?

    init(_ o: JSONObject) {
        name = o.text("tool") ?? ""
        title = o.text("title") ?? name
        summary = o.text("summary") ?? ""
        symbol = o.text("symbol") ?? "wrench.and.screwdriver"
        details = o.text("details") ?? ""
        outcome = Outcome(rawValue: o.text("outcome") ?? "") ?? .succeeded
        result = o.text("result") ?? ""
        background = o.text("background").flatMap(Background.init)
        actions = o.whole("actions")
        diff = o.object("diff").map(RemoteDiff.init)
        checklist = (o["checklist"] as? [JSONObject])?.map {
            ChecklistItem(text: $0.text("text") ?? "", state: $0.text("state") == "done" ? .done : $0.text("state") == "running" ? .running : .pending)
        }
        widget = o.text("widget")
        images = o.texts("images")
        files = o.texts("files")
        caption = o.text("caption") ?? ""
        sources = o.list("sources").compactMap { s in s.text("url").flatMap(URL.init).map { WebSource(title: s.text("title") ?? "", url: $0) } }
        answers = o.list("answers").map { QuestionAnswer(question: $0.text("question") ?? "", answer: $0.text("answer") ?? "") }
        code = o.object("code").map { NumberedText(path: $0.text("path") ?? "", text: $0.text("text") ?? "", firstLine: $0.whole("firstLine") ?? 1) }
        savedOutput = o.text("savedOutput")
    }
}

struct RemoteDiff: Equatable, Sendable {
    enum Kind: String, Sendable { case created, updated, deleted, renamed }
    enum Unavailable: String, Sendable { case binary, tooLarge }
    struct Line: Equatable, Sendable {
        enum Kind: Sendable { case added, removed, same }
        let kind: Kind
        let old: Int?, new: Int?
        let text: String
        /// The parts that changed, in UTF-16 units.
        let changed: [Range<Int>]
    }

    let path: String, shownPath: String
    let kind: Kind
    let added: Int, removed: Int
    let isApplied: Bool
    let unavailable: Unavailable?
    let hunks: [[Line]]

    init(_ o: JSONObject) {
        path = o.text("path") ?? ""
        shownPath = o.text("shownPath") ?? path
        kind = Kind(rawValue: o.text("kind") ?? "") ?? .updated
        added = o.whole("added") ?? 0
        removed = o.whole("removed") ?? 0
        isApplied = o.flag("isApplied")
        unavailable = o.text("unavailable").flatMap(Unavailable.init)
        hunks = (o["hunks"] as? [[[Any]]] ?? []).map { $0.compactMap(Self.line) }
    }

    private static func line(_ parts: [Any]) -> Line? {
        guard parts.count >= 4, let sign = parts[0] as? String, let text = parts[3] as? String else { return nil }
        let length = text.utf16.count
        let changed = (parts.count > 4 ? parts[4] as? [[Int]] : nil) ?? []
        return Line(kind: sign == "+" ? .added : sign == "-" ? .removed : .same, old: parts[1] as? Int, new: parts[2] as? Int, text: text,
                    changed: changed.compactMap { $0.count == 2 && $0[0] >= 0 && $0[1] > 0 && $0[0] + $0[1] <= length ? $0[0]..<$0[0] + $0[1] : nil })
    }
}

/// What Claude asks before going on. Always whole: nothing of it is ever cut.
struct RemoteRequest: Identifiable, Equatable, Sendable {
    enum Kind: String, Sendable { case permission, plan, question }
    struct Similar: Equatable, Sendable { let kind: String, description: String }
    struct Option: Equatable, Sendable { let label: String, description: String, preview: String }
    struct Question: Equatable, Sendable { let text: String, allowsSeveral: Bool, options: [Option] }

    let id: String, title: String, symbol: String, details: String
    /// Nil from a newer Mac: it can only be answered there.
    let kind: Kind?
    let diff: RemoteDiff?
    let isDiffPending: Bool
    let similar: Similar?
    let plan: String
    let questions: [Question]

    init(_ o: JSONObject) {
        id = o.text("id") ?? ""
        title = o.text("title") ?? ""
        symbol = o.text("symbol") ?? "questionmark.circle"
        details = o.text("details") ?? ""
        kind = o.text("kind").flatMap(Kind.init)
        diff = o.object("diff").map(RemoteDiff.init)
        isDiffPending = o.flag("isDiffPending")
        similar = o.object("similar").map { Similar(kind: $0.text("kind") ?? "", description: $0.text("description") ?? "") }
        plan = o.text("plan") ?? ""
        questions = o.list("questions").map { q in
            Question(text: q.text("text") ?? "", allowsSeveral: q.flag("allowsSeveral"),
                     options: q.list("options").map { Option(label: $0.text("label") ?? "", description: $0.text("description") ?? "", preview: $0.text("preview") ?? "") })
        }
    }
}

/// The state around a conversation. A chat not open in the app of the Mac has only the first few.
struct RemoteChatFields: Equatable, Sendable {
    struct Mode: Equatable, Sendable, Identifiable {
        let value: String, label: String, symbol: String
        let skipsEveryRequest: Bool
        var id: String { value }
    }
    struct Model: Equatable, Sendable, Identifiable {
        let value: String, name: String
        let isDefault: Bool, isSecondary: Bool
        var id: String { value }
    }
    struct Queued: Equatable, Sendable, Identifiable { let id: String, text: String, isRequested: Bool }
    struct Context: Equatable, Sendable { let used: Int, capacity: Int, percentage: Double, isNearlyFull: Bool }
    struct Activity: Equatable, Sendable { let text: String, startedAt: Date }
    struct Job: Equatable, Sendable, Identifiable {
        let id: String, title: String, status: String
        let isAgent: Bool
        let outcome: RemoteTool.Outcome
    }

    let isLive: Bool, isBusy: Bool, hasOlder: Bool, isLoadingHistory: Bool
    let title: String?
    /// `empty`, `ready`, `working`, `waiting` or `failed`; for an agent, words to show.
    let status: String?
    let isInTerminal: Bool
    let latestChecklist: String?
    let isInterrupting: Bool, canSend: Bool, canQueue: Bool, canInterrupt: Bool, hasCommands: Bool
    let queue: [Queued]
    let suggestion: String?
    let mode: Mode?
    let modes: [Mode]
    let modelName: String?, modelValue: String?
    let models: [Model]
    let context: Context?
    let activity: Activity?
    let pending: [RemoteRequest]
    let jobs: [Job]
    let actionableNotice: String?

    init(_ o: JSONObject) {
        func mode(_ m: JSONObject) -> Mode {
            Mode(value: m.text("value") ?? "", label: m.text("label") ?? "", symbol: m.text("symbol") ?? "hand.raised", skipsEveryRequest: m.flag("skipsEveryRequest"))
        }
        isLive = o.flag("isLive")
        isBusy = o.flag("isBusy")
        hasOlder = o.flag("hasOlder")
        isLoadingHistory = o.flag("isLoadingHistory")
        title = o.text("title")
        status = o.text("status")
        isInTerminal = o.text("surface") == "terminal"
        latestChecklist = o.text("latestChecklist")
        isInterrupting = o.flag("isInterrupting")
        canSend = o.flag("canSend")
        canQueue = o.flag("canQueue")
        canInterrupt = o.flag("canInterrupt")
        hasCommands = o.flag("hasCommands")
        queue = o.list("queue").map { Queued(id: $0.text("id") ?? "", text: $0.text("text") ?? "", isRequested: $0.flag("isRequested")) }
        suggestion = o.text("suggestion")
        self.mode = o.object("mode").map(mode)
        modes = o.list("modes").map(mode)
        modelName = o.object("model")?.text("name")
        modelValue = o.object("model")?.text("value")
        models = o.list("models").map { Model(value: $0.text("value") ?? "", name: $0.text("name") ?? "", isDefault: $0.flag("isDefault"), isSecondary: $0.flag("isSecondary")) }
        context = o.object("context").map {
            Context(used: $0.whole("used") ?? 0, capacity: $0.whole("capacity") ?? 0, percentage: $0.number("percentage") ?? 0, isNearlyFull: $0.flag("isNearlyFull"))
        }
        activity = o.object("activity").map { Activity(text: $0.text("text") ?? "", startedAt: $0.date("startedAt") ?? .now) }
        pending = o.list("pending").map(RemoteRequest.init)
        jobs = o.list("tasks").map {
            Job(id: $0.text("id") ?? "", title: $0.text("title") ?? "", status: $0.text("status") ?? "", isAgent: $0.text("kind") == "agent",
                outcome: RemoteTool.Outcome(rawValue: $0.text("outcome") ?? "") ?? .running)
        }
        actionableNotice = o.text("actionableNotice")
    }
}

/// A chat in the list of a project.
struct RemoteChatSummary: Identifiable, Equatable, Sendable {
    let id: String, title: String, last: String
    let date: Date
    let activity: RemoteActivity?
    let isOpen: Bool

    init(_ o: JSONObject) {
        id = o.text("id") ?? ""
        title = o.text("title") ?? ""
        last = o.text("last") ?? ""
        date = o.date("date") ?? .distantPast
        activity = o.text("activity").flatMap(RemoteActivity.init)
        isOpen = o.flag("isOpen")
    }
}
