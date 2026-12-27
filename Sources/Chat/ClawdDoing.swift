import Foundation

/// What Clawd acts out, in the words of busy-clawd (`Doing` in its types): Resources/web/clawd/clawd.js draws it on both systems.
struct ClawdDoing: Equatable {
    struct Cut: Equatable { let id: Int; let how: String }
    /// A message to the agent with this number, or to another session.
    struct Mail: Equatable { let id: Int; let to: Int? }

    var act = "idle"
    /// The last work Claude did itself, which Clawd thinks over.
    var task: String?
    /// Which of the five computers he has for this answer.
    var computer = 0
    /// A number for each agent at work, oldest first.
    var helpers: [Int] = []
    var born = 0
    /// The agents that did not finish.
    var cut: [Cut] = []
    /// The commands in the background, as one.
    var shell: String?
    var isCompacted: Bool?
    var mail: [Mail] = []

    var json: JSONObject {
        var o: JSONObject = ["act": act, "task": task ?? NSNull(), "computer": computer, "helpers": helpers, "born": born,
                             "cut": cut.map { ["id": $0.id, "how": $0.how] as JSONObject },
                             "mail": mail.map { m in
                                 var o: JSONObject = ["id": m.id, "way": "out"]
                                 if let to = m.to { o["to"] = to }
                                 return o
                             }]
        // The drawing tells a value that is missing from an empty one.
        if let shell { o["shell"] = shell }
        if let isCompacted { o["isCompacted"] = isCompacted }
        return o
    }

    static let computers = 5
    private static let ownWork: Set = ["command", "reply", "code", "read", "web"]
    static func isOwnWork(_ act: String) -> Bool { ownWork.contains(act) }

    /// From `actForTool` in busy-clawd. Nil for housekeeping that shows nothing.
    static func act(forTool tool: String) -> String? {
        func matches(_ pattern: String) -> Bool { tool.range(of: pattern, options: .regularExpression) != nil }
        if matches("(?i)update_plan|mark_?chapter|AskUserQuestion|wrap_?up|^Todo|^Task(Create|Update|List|Get)$|^(EnterPlanMode|ExitPlanMode)$") { return nil }
        if matches("(?i)^Web|Claude_Browser|chrome|browser|web_?(search|fetch)") { return "web" }
        if matches("^(Agent|Task|Workflow)$") { return "team" }
        if matches("SendMessage$|start_session|send_message") { return "reply" }
        if matches("^(Bash|PowerShell|Monitor|KillShell|TaskStop)$|terminal") { return "command" }
        if matches("^(Edit|MultiEdit|Write|NotebookEdit)$|show_widget|publish_|edit_version|(write|edit|create)_file") { return "code" }
        if matches("^(Read|Grep|Glob|LSP|ToolSearch|Skill)$|(?<![a-z])(read|search|list|get|find|query|fetch|view|status)|(Read|Search|List|Get|Find|Query|Fetch|View|Status)") { return "read" }
        if matches("(?<![a-z])(reply|comment)") { return "reply" }
        return "command"
    }
}

/// Follows one chat for Clawd. Asked at every change; asking again without one gives the same answer.
@MainActor
final class ClawdDirector {
    /// After an interruption he waits at his desk this long: a message sent meanwhile finds him at the same computer.
    private static let pause: TimeInterval = 30
    private static let keptMail = 8

    private var doing = ClawdDoing()
    private var wasActive = false
    /// The message being answered.
    private var turn: String?
    /// He thinks on his feet until the work starts.
    private var isAtDesk = false
    /// What is left once an answer is over.
    private var rest = "idle"
    private var cutShortAt: Date?
    private var hadTrouble = false
    private var numbers: [String: Int] = [:]
    private var seenMail: Set<String> = []

    func doing(of chat: LiveChat, now: Date = .now) -> ClawdDoing {
        let current = Turn(chat.items)
        let tasks = chat.backgroundTasks
        let agents = tasks.filter(\.isAgent)
        let isActive = chat.activity != nil || chat.surface == .chat && chat.state == .waiting

        doing.helpers = agents.filter { $0.shownOutcome == .running }.map { number(of: $0.id) }
        doing.cut = agents.compactMap { call in
            switch call.shownOutcome {
            case .failed: .init(id: number(of: call.id), how: "failed")
            case .interrupted: .init(id: number(of: call.id), how: "stopped")
            default: nil
            }
        }
        if !doing.helpers.isEmpty { isAtDesk = true }

        if isActive {
            if !wasActive || current.id != turn { begin(current.id, now: now) }
            deliver(current, agents: agents)
            let act = self.act(of: chat, in: current)
            if act == "compact" { doing.isCompacted = false } else if doing.act == "compact" { doing.isCompacted = current.isCompacted }
            if ClawdDoing.isOwnWork(act) { doing.task = act }
            if ClawdDoing.isOwnWork(act) || act == "team" || act == "stuck" { isAtDesk = true }
            doing.act = act
        } else {
            if wasActive { end(current, now: now) }
            // He keeps an eye on the agents that go on without Claude.
            if !doing.helpers.isEmpty { rest = "idle" }
            doing.act = doing.helpers.isEmpty ? rest : "team"
        }
        wasActive = isActive

        let shells = tasks.filter { !$0.isAgent }
        if shells.contains(where: { $0.shownOutcome == .running }) {
            doing.shell = "running"
        } else if doing.shell == "running" {
            doing.shell = switch shells.last?.shownOutcome { case .succeeded: "completed"; case .failed: "failed"; default: "stopped" }
        }
        return doing
    }

    private func begin(_ id: String?, now: Date) {
        // An agent that reports back, or a new try, goes on with the same message.
        let goesOn = id == turn && turn != nil
        let cutsIn = isAtDesk && cutShortAt.map { now.timeIntervalSince($0) < Self.pause } == true
        if doing.helpers.isEmpty, !goesOn, !cutsIn {
            isAtDesk = false
            doing.computer = (doing.computer + Int.random(in: 1..<ClawdDoing.computers)) % ClawdDoing.computers
        }
        turn = id
        rest = "idle"
        cutShortAt = nil
        hadTrouble = false
    }

    private func end(_ current: Turn, now: Date) {
        switch current.ending {
        case .limit:
            rest = "spent"
            isAtDesk = false
        case .error, .interruption:
            cutShortAt = now
            rest = current.ending == .error && hadTrouble ? "lost" : isAtDesk ? "pause" : "idle"
        case .compaction:
            rest = "idle"
        case .info, nil:
            rest = "done"
        }
        if doing.act == "compact" { doing.isCompacted = current.isCompacted }
    }

    private func act(of chat: LiveChat, in current: Turn) -> String {
        let thinking = isAtDesk ? "think" : "ponder"
        // The question is for the user: he waits where he is.
        guard let activity = chat.activity else { return isAtDesk ? "pause" : "ponder" }
        let running = current.running.compactMap(ClawdDoing.act(forTool:))
        // Waiting for an agent never comes before something Claude does itself.
        if let act = running.last(where: { $0 != "team" }) ?? running.last { return act }
        switch activity.phase {
        case .compacting: return "compact"
        case .writing:
            guard let tool = chat.writingTool else { return "reply" }
            let act = ClawdDoing.act(forTool: tool)
            // Calling an agent starts with writing out what it should do.
            return act == "team" ? "reply" : act ?? thinking
        case .retrying(let attempt, _):
            hadTrouble = true
            // The next try often puts the first one right.
            return attempt > 1 ? "stuck" : thinking
        case .thinking, .running: return thinking
        }
    }

    private func number(of id: String) -> Int {
        if let known = numbers[id] { return known }
        numbers[id] = doing.born
        doing.born += 1
        return doing.born - 1
    }

    private func deliver(_ current: Turn, agents: [ToolCall]) {
        for call in current.messages where seenMail.insert(call.id).inserted {
            let to = call.input["to"] as? String
            let agent = agents.last { to != nil && ($0.agent?.taskID == to || $0.input["name"] as? String == to) }
            doing.mail = Array((doing.mail + [.init(id: (doing.mail.last?.id ?? 0) + 1, to: agent.map { number(of: $0.id) })]).suffix(Self.keptMail))
        }
    }

    /// What follows the last message of the user.
    @MainActor private struct Turn {
        var id: String?
        /// Names of the actions still running, oldest first.
        var running: [String] = []
        /// Messages that went through.
        var messages: [ToolCall] = []
        /// The notice that closes it, if there is one.
        var ending: ChatNotice.Kind?
        var isCompacted = false

        init(_ items: [ChatItem]) {
            if case .notice(let n) = items.last?.content { ending = n.kind }
            for item in items.reversed() {
                switch item.content {
                case .user:
                    id = item.id
                    running.reverse()
                    messages.reverse()
                    return
                case .tool(let t):
                    if t.outcome == .running { running.append(t.name) }
                    if t.name == "SendMessage", t.outcome == .succeeded { messages.append(t) }
                case .notice(let n): if n.kind == .compaction { isCompacted = true }
                default: break
                }
            }
            running.reverse()
            messages.reverse()
        }
    }
}
