import Foundation

// The only file that knows the wire format spoken by `claude -p` with stream-json.
// See contracts/claude-stream.md in specs/001-in-app-chat and specs/002-chat-parity. Unknown messages must never break a chat.

typealias JSONObject = [String: Any]

// MARK: - Claude → app

enum AssistantBlock {
    case text(String)
    case thinking(String)
    case toolUse(id: String, name: String, input: JSONObject)
    /// Of an action carried out by the service itself, not by Claude Code.
    case toolResult(ToolResult)
}

struct ToolResult {
    let toolUseID: String
    let text: String
    let isError: Bool
    /// Refused by the user, a rule or the automatic mode: it never ran.
    var isDenied = false
    /// The action only launched an agent or a command, which goes on in the background.
    var isLaunch = false
    /// The change made to a file, when the action was one.
    var diff: FileDiff?
    var details = ToolDetails()
}

/// News about an agent or a shell command started by Claude. Commands that are not in the background may send it too.
struct AgentUpdate {
    enum Change: Equatable { case started, progress(actions: Int), ended(ToolCall.Outcome) }
    let taskID: String
    /// The action that started it, or that woke it up again.
    let toolUseID: String?
    let change: Change
}

enum TurnFailure: Equatable {
    case authentication, limit, other
}

/// What Claude is doing when no action is running.
enum TurnPhase: Equatable {
    case thinking, compacting
    /// The input of an action is written too: `tool` is its name.
    case writing(tool: String?)
    /// The service did not answer: Claude Code is about to try again.
    case retrying(attempt: Int, of: Int)
}

enum ClaudeEvent {
    /// Answer to `initialize`: Claude is ready for messages.
    case ready(mode: String?, version: String?)
    case modeChanged(String)
    case textDelta(String)
    case assistant([AssistantBlock], failure: TurnFailure?)
    case toolResults([ToolResult])
    case agent(AgentUpdate)
    /// All the agents and commands at work in the background, by task.
    case liveTasks(Set<String>)
    case request(PendingRequest)
    /// Claude no longer needs an answer to this request.
    case requestCancelled(String)
    /// A control request this app does not support: it needs an error reply, or Claude waits forever.
    case unsupportedRequest(String)
    case controlFailed(String, id: String? = nil)
    /// Answer to a request made with `ClaudeCommand.ask`.
    case answered(id: String, JSONObject)
    /// What the user can call with "/", in Claude Code's order.
    case commands([SlashCommand])
    /// Names of the commands that only work in Claude Code's own interface.
    case terminalOnlyCommands([String])
    /// The models the account can use, in Claude Code's order.
    case models([ClaudeModel])
    /// Fingerprint of the account in use.
    case account(String)
    case phase(TurnPhase)
    /// The conversation was summarized to free up context.
    case compacted
    /// Something Claude Code tells the user, outside the conversation.
    case notice(String)
    case limits(LimitSnapshot)
    /// This version reports what happens to the messages sent while it works.
    case takesQueue
    /// Claude has read a message sent with this id, during an answer or to start a new one.
    case messageTaken(String)
    /// It will never be read.
    case messageWithdrawn(String)
    /// What the user could write next. It arrives shortly after the end of some turns.
    case suggestion(String)
    case turnEnded(isError: Bool, message: String?)
}

enum ClaudeProtocol {
    static let initializeID = "init"

    static func decode(line: Data) -> [ClaudeEvent] {
        guard let o = (try? JSONSerialization.jsonObject(with: line)) as? JSONObject,
              let type = o["type"] as? String else { return [] }
        // Messages of subagents belong to the tool call that started them, not to the conversation.
        let isSubagent = o["parent_tool_use_id"] is String
        switch type {
        case "system":
            // `init` arrives on every turn, `status` when the mode changes.
            return systemEvents(o)
        case "rate_limit_event":
            return streamedLimits(o).map { [.limits($0)] } ?? []
        case "command_lifecycle":
            guard let id = o["command_uuid"] as? String else { return [] }
            return switch o["state"] as? String {
            case "started": [.messageTaken(id)]
            case "cancelled": [.messageWithdrawn(id)]
            default: []
            }
        case "prompt_suggestion":
            let text = (o["suggestion"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            return text.isEmpty ? [] : [.suggestion(text)]
        case "stream_event":
            guard !isSubagent, let e = o["event"] as? JSONObject else { return [] }
            if e["type"] as? String == "content_block_start" {
                let block = e["content_block"] as? JSONObject
                switch block?["type"] as? String {
                case "thinking", "redacted_thinking": return [.phase(.thinking)]
                case "text": return [.phase(.writing(tool: nil))]
                case "tool_use": return [.phase(.writing(tool: block?["name"] as? String))]
                default: return []
                }
            }
            guard let d = e["delta"] as? JSONObject,
                  d["type"] as? String == "text_delta", let text = d["text"] as? String else { return [] }
            return [.textDelta(text)]
        case "assistant":
            guard !isSubagent else { return [] }
            let failure = (o["error"] as? String).map(failure(code:))
            let blocks = assistantBlocks(o["message"])
            return blocks.isEmpty && failure == nil ? [] : [.assistant(blocks, failure: failure)]
        case "user":
            guard !isSubagent else { return [] }
            let results = toolResults(o["message"], details: o["tool_use_result"], denials: denials(o["tool_result_meta"]))
            return results.isEmpty ? [] : [.toolResults(results)]
        case "control_request":
            guard let id = o["request_id"] as? String else { return [] }
            guard let r = o["request"] as? JSONObject, r["subtype"] as? String == "can_use_tool",
                  let name = r["tool_name"] as? String else { return [.unsupportedRequest(id)] }
            let kind: PendingRequest.Kind = switch name {
            case "AskUserQuestion": .question
            case "ExitPlanMode": .plan
            default: .permission
            }
            return [.request(PendingRequest(
                requestId: id, kind: kind, toolName: name,
                input: r["input"] as? JSONObject ?? [:],
                suggestions: r["permission_suggestions"] as? [JSONObject] ?? []))]
        case "control_cancel_request":
            return (o["request_id"] as? String).map { [.requestCancelled($0)] } ?? []
        case "control_response":
            guard let r = o["response"] as? JSONObject else { return [] }
            let id = r["request_id"] as? String
            if r["subtype"] as? String == "error" { return [.controlFailed(r["error"] as? String ?? "", id: id)] }
            let body = r["response"] as? JSONObject ?? [:]
            guard id == initializeID else { return id.map { [.answered(id: $0, body)] } ?? [] }
            // `ready` comes last: what follows from it can rely on the rest.
            return [account(body).map(ClaudeEvent.account), (body["commands"] as? [JSONObject]).map { .commands(commands($0)) },
                    (body["models"] as? [JSONObject]).map { .models(models($0)) },
                    .ready(mode: body["current_permission_mode"] as? String, version: body["claude_code_version"] as? String)].compactMap { $0 }
        case "result":
            let isError = o["is_error"] as? Bool ?? false
            let errors = (o["errors"] as? [Any])?.compactMap { $0 as? String }.joined(separator: "\n")
            return [.turnEnded(isError: isError || o["subtype"] as? String != "success",
                               message: o["result"] as? String ?? errors)]
        default:
            return []
        }
    }

    private static func systemEvents(_ o: JSONObject) -> [ClaudeEvent] {
        var events: [ClaudeEvent] = []
        if let mode = o["permissionMode"] as? String { events.append(.modeChanged(mode)) }
        switch o["subtype"] as? String {
        case "init":
            if let names = o["terminal_slash_commands"] as? [String] { events.append(.terminalOnlyCommands(names)) }
            if (o["capabilities"] as? [String])?.contains("msg_lifecycle_v1") == true { events.append(.takesQueue) }
        case "commands_changed":
            if let list = o["commands"] as? [JSONObject] { events.append(.commands(commands(list))) }
        case "status":
            // Null ends the compaction. The key is missing when only the mode changed.
            if let status = o["status"] { events.append(.phase(status as? String == "compacting" ? .compacting : .thinking)) }
        case "compact_boundary":
            events.append(.compacted)
        case "api_retry":
            if let attempt = o["attempt"] as? Int, let most = o["max_retries"] as? Int { events.append(.phase(.retrying(attempt: attempt, of: most))) }
        case "informational", "away_summary":
            if let text = o["content"] as? String, !text.isEmpty { events.append(.notice(text)) }
        case "task_started", "task_progress", "task_updated", "task_notification":
            if let update = agentUpdate(o) { events.append(.agent(update)) }
        case "background_tasks_changed":
            if let tasks = o["tasks"] as? [JSONObject] { events.append(.liveTasks(Set(tasks.compactMap { $0["task_id"] as? String }))) }
        default: break
        }
        return events
    }

    private static func agentUpdate(_ o: JSONObject) -> AgentUpdate? {
        guard let id = o["task_id"] as? String else { return nil }
        let change: AgentUpdate.Change? = switch o["subtype"] as? String {
        case "task_started": .started
        case "task_progress": ((o["usage"] as? JSONObject)?["tool_uses"] as? Int).map { .progress(actions: $0) }
        default: agentOutcome(o["status"] ?? (o["patch"] as? JSONObject)?["status"]).map { .ended($0) }
        }
        return change.map { AgentUpdate(taskID: id, toolUseID: o["tool_use_id"] as? String, change: $0) }
    }

    /// Nil while the agent is not over.
    static func agentOutcome(_ status: Any?) -> ToolCall.Outcome? {
        switch status as? String {
        case "completed": .succeeded
        case "failed": .failed
        case "stopped", "killed": .interrupted
        default: nil
        }
    }

    private static func commands(_ list: [JSONObject]) -> [SlashCommand] {
        list.compactMap { c in
            guard let name = c["name"] as? String, !name.isEmpty else { return nil }
            var description = c["description"] as? String ?? ""
            // Claude Code repeats the source at the end of the description.
            if let ending = c["descriptionEnding"] as? String, !ending.isEmpty, description.hasSuffix(ending) {
                description = String(description.dropLast(ending.count))
            }
            let origin = switch c["source"] as? String {
            case "user": "Personale"
            case "project", "local": "Progetto"
            case "synced": "claude.ai"
            case "mcp": "MCP"
            case "plugin": "Plugin"
            case let other?: other
            case nil: c["builtin"] as? Bool == true ? "" : name.contains(":") ? "Plugin" : ""
            }
            return SlashCommand(name: name, description: description, argumentHint: c["argumentHint"] as? String ?? "",
                                aliases: c["aliases"] as? [String] ?? [], origin: origin)
        }
    }

    private static func models(_ list: [JSONObject]) -> [ClaudeModel] {
        list.compactMap { m in
            guard let value = m["value"] as? String, !value.isEmpty else { return nil }
            return ClaudeModel(value: value, resolved: m["resolvedModel"] as? String ?? value,
                               name: m["displayName"] as? String ?? value, isSecondary: m["overflow"] as? Bool ?? false)
        }
    }

    /// The email never leaves this function: only a fingerprint is kept.
    static func account(_ initialization: JSONObject) -> String? {
        guard let a = initialization["account"] as? JSONObject, let email = a["email"] as? String else { return nil }
        let organization = a["organization"] as? String ?? ""
        return Digest.hex(Data("\(email)|\(organization)".utf8), bytes: 16)
    }

    // MARK: Limits and context

    /// During a chat: fractions from 0 to 1 and seconds since 1970.
    private static func streamedLimits(_ o: JSONObject) -> LimitSnapshot? {
        guard let windows = (o["rate_limit_info"] as? JSONObject)?["unifiedWindows"] as? JSONObject else { return nil }
        return limits(windows) { w in
            guard let used = w["utilization"] as? Double, let resets = w["resetsAt"] as? Double else { return nil }
            return LimitValue(used: used * 100, resetsAt: Date(timeIntervalSince1970: resets))
        }
    }

    /// On request: percentages and ISO 8601 dates.
    static func limitResult(_ answer: JSONObject?) -> LimitAnswer.Result {
        guard let answer else { return .unavailable }
        if answer["rate_limits_available"] as? Bool == false { return .noSubscription }
        guard let windows = answer["rate_limits"] as? JSONObject else { return .unavailable }
        let found = limits(windows) { w in
            guard let used = w["utilization"] as? Double, let text = w["resets_at"] as? String,
                  let resets = isoDate(text) else { return nil }
            return LimitValue(used: used, resetsAt: resets)
        }
        return found.map(LimitAnswer.Result.limits) ?? .unavailable
    }

    private static func limits(_ windows: JSONObject, _ value: (JSONObject) -> LimitValue?) -> LimitSnapshot? {
        var values: [LimitWindow: LimitValue] = [:]
        for (key, window) in [("five_hour", LimitWindow.fiveHour), ("seven_day", .week)] {
            values[window] = (windows[key] as? JSONObject).flatMap(value)
        }
        return values.isEmpty ? nil : LimitSnapshot(values: values)
    }

    private static func isoDate(_ text: String) -> Date? {
        (try? Date(text, strategy: Date.ISO8601FormatStyle(includingFractionalSeconds: true)))
            ?? (try? Date(text, strategy: Date.ISO8601FormatStyle()))
    }

    /// `percentage` ignores the smaller window Claude Code really uses, so it is computed again from the capacity.
    static func contextUsage(_ answer: JSONObject?) -> ContextUsage? {
        guard let used = answer?["totalTokens"] as? Int, let maximum = answer?["maxTokens"] as? Int else { return nil }
        let capacity = min(maximum, (answer?["autoWindowAhead"] as? Int).flatMap { $0 > 0 ? $0 : nil } ?? maximum)
        guard used >= 0, capacity > 0 else { return nil }
        return ContextUsage(used: used, capacity: capacity, model: answer?["model"] as? String ?? "")
    }

    private static func failure(code: String) -> TurnFailure {
        switch code {
        case "authentication_failed", "oauth_org_not_allowed": .authentication
        case "rate_limit", "billing_error": .limit
        default: .other
        }
    }

    // Shared with the transcript, which stores the same `message` objects.

    static func assistantBlocks(_ message: Any?) -> [AssistantBlock] {
        guard let content = (message as? JSONObject)?["content"] as? [JSONObject] else { return [] }
        return content.compactMap { b in
            switch b["type"] as? String {
            case "text":
                guard let t = b["text"] as? String, !t.isEmpty else { return nil }
                return .text(t)
            case "thinking":
                // Often empty: the model does not always share it.
                guard let t = b["thinking"] as? String, !t.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
                return .thinking(t)
            case "tool_use", "server_tool_use":
                guard let id = b["id"] as? String, let name = b["name"] as? String else { return nil }
                // How an agent delivers its final answer.
                if name == "SubagentHandback", let report = (b["input"] as? JSONObject)?["message"] as? String { return .text(report) }
                return .toolUse(id: id, name: name, input: b["input"] as? JSONObject ?? [:])
            case let type? where type.hasSuffix("_tool_result"):
                guard let id = b["tool_use_id"] as? String else { return nil }
                let failed = ((b["content"] as? JSONObject)?["type"] as? String)?.hasSuffix("_error") ?? false
                return .toolResult(ToolResult(toolUseID: id, text: plainText(b["content"]), isError: failed))
            default: return nil
            }
        }
    }

    /// `details` is what Claude Code adds next to the message, for a message with a single result.
    static func toolResults(_ message: Any?, details: Any? = nil, denials: Set<String> = []) -> [ToolResult] {
        guard let content = (message as? JSONObject)?["content"] as? [JSONObject] else { return [] }
        return content.compactMap { b in
            guard b["type"] as? String == "tool_result", let id = b["tool_use_id"] as? String else { return nil }
            let extra = content.count == 1 ? details as? JSONObject : nil
            let (found, text) = toolDetails(b["content"], extra)
            return ToolResult(toolUseID: id, text: text, isError: b["is_error"] as? Bool ?? false, isDenied: denials.contains(id),
                              isLaunch: (details as? JSONObject)?["status"] as? String == "async_launched" || found.backgroundTaskID != nil,
                              diff: content.count == 1 ? fileDiff(details) : nil, details: found)
        }
    }

    /// Each action has its own fields, and any of them may be missing.
    private static func toolDetails(_ content: Any?, _ extra: JSONObject?) -> (ToolDetails, text: String) {
        var d = ToolDetails()
        let (images, plain) = splitImages(content)
        d.images = images
        var text = plain
        guard let extra else { return (d, text) }
        if let file = extra["file"] as? JSONObject, let path = file["filePath"] as? String, let code = file["content"] as? String {
            d.code = NumberedText(path: path, text: code, firstLine: file["startLine"] as? Int ?? 1)
        }
        d.files = (extra["attachments"] as? [JSONObject] ?? []).compactMap { ($0["path"] as? String).map { URL(fileURLWithPath: $0) } }
        d.caption = d.files.isEmpty ? "" : extra["caption"] as? String ?? ""
        d.sources = (extra["results"] as? [Any] ?? []).flatMap { ($0 as? JSONObject)?["content"] as? [JSONObject] ?? [] }.compactMap { s in
            guard let link = s["url"] as? String, let url = URL(string: link), ["http", "https"].contains(url.scheme?.lowercased()) else { return nil }
            return WebSource(title: s["title"] as? String ?? link, url: url)
        }
        if let answers = extra["answers"] as? JSONObject {
            // The questions keep the order the dictionary loses.
            d.answers = (extra["questions"] as? [JSONObject] ?? []).compactMap { q in
                guard let question = q["question"] as? String, let answer = answers[question] as? String else { return nil }
                return QuestionAnswer(question: question, answer: answer)
            }
        }
        if let path = extra["persistedOutputPath"] as? String {
            d.savedOutput = URL(fileURLWithPath: path)
            // The message holds instructions for Claude around a short preview.
            let output = [extra["stdout"], extra["stderr"]].compactMap { $0 as? String }.filter { !$0.isEmpty }.joined(separator: "\n")
            if !output.isEmpty { text = output }
        }
        // `Monitor` names it in its own way, and does not say where the output is.
        d.backgroundTaskID = extra["backgroundTaskId"] as? String ?? (extra["timeoutMs"] == nil ? nil : extra["taskId"] as? String)
        d.backgroundOutput = (extra["backgroundOutputPath"] as? String).map { URL(fileURLWithPath: $0) }
        return (d, text)
    }

    /// The pictures in a message, saved as files, and the text around them.
    static func splitImages(_ content: Any?) -> (images: [URL], text: String) {
        guard let blocks = content as? [JSONObject] else { return ([], plainText(content)) }
        var images: [URL] = [], rest: [JSONObject] = []
        for b in blocks {
            // One that cannot be saved is still mentioned in the text.
            if let url = ImageStore.save(b) { images.append(url) } else { rest.append(b) }
        }
        return (images, plainText(rest))
    }

    /// Ids of the actions a running chat reports as refused.
    private static func denials(_ meta: Any?) -> Set<String> {
        Set((meta as? [JSONObject] ?? []).filter { isDenial($0["non_execution_kind"]) }.compactMap { $0["id"] as? String })
    }

    /// Other reasons for not running, such as "interrupted" and "cancelled", are not refusals.
    static func isDenial(_ kind: Any?) -> Bool {
        ["user-rejected", "permission-rule", "automode-blocked", "automode-unavailable"].contains(kind as? String)
    }

    private static func fileDiff(_ details: Any?) -> FileDiff? {
        guard let d = details as? JSONObject, let path = d["filePath"] as? String,
              let patch = d["structuredPatch"] as? [JSONObject] else { return nil }
        let hunks = patch.compactMap { h -> (oldStart: Int, newStart: Int, lines: [String])? in
            guard let old = h["oldStart"] as? Int, let new = h["newStart"] as? Int, let lines = h["lines"] as? [String] else { return nil }
            return (old, new, lines)
        }
        let isNew = d["type"] as? String == "create"
        return FileDiff.applied(path: path, isNew: isNew, patch: hunks, content: isNew ? d["content"] as? String : nil)
    }

    /// Message content is either a string or a list of blocks.
    static func plainText(_ content: Any?) -> String {
        if let s = content as? String { return s }
        guard let blocks = content as? [JSONObject] else { return "" }
        return blocks.compactMap { b in
            switch b["type"] as? String {
            case "text": b["text"] as? String
            case "image": "[immagine]"
            case "tool_reference": b["tool_name"] as? String
            default: nil
            }
        }.joined(separator: "\n")
    }
}

// MARK: - App → Claude

/// Requests that never reach the model, so they use no limits. Undocumented: any of them may fail.
enum ClaudeQuestion: Equatable {
    case limits, context
    /// Ends a command in the background. Its end is reported by `ClaudeEvent.agent`.
    case stopTask(String)
    /// The last part of what a command in the background has written, as `output`.
    case taskOutput(String)
    /// Takes back a message Claude has not read. Its end is reported by `ClaudeEvent.messageWithdrawn`.
    case withdraw(String)
}

enum ClaudeCommand {
    case initialize
    /// With an id it can be sent while Claude works, and `ClaudeEvent.messageTaken` tells when it is read.
    case message(String, id: String? = nil)
    case setMode(String)
    /// Answered by `ClaudeEvent.answered` with the same id and the full name of the model, or by `controlFailed`.
    case setModel(String, id: String)
    case interrupt
    /// Interrupts and forgets the messages not read yet, which would otherwise start a new answer.
    case stop
    /// Makes room for a message already sent. An older version just interrupts, which leads to the same.
    case sendNow(String)
    /// Answered by `ClaudeEvent.answered` with the same id, or by `controlFailed`.
    case ask(ClaudeQuestion, id: String)
    /// `input` is what Claude sent, unchanged except for the answers to its questions.
    case allow(requestId: String, input: JSONObject, permissions: [JSONObject])
    case deny(requestId: String, message: String)
    case reject(requestId: String)

    var line: Data {
        var data = (try? JSONSerialization.data(withJSONObject: object)) ?? Data()
        data.append(UInt8(ascii: "\n"))
        return data
    }

    private var object: JSONObject {
        switch self {
        // Not as a launch option: a version that does not know it would refuse to start.
        case .initialize: Self.control(["subtype": "initialize", "promptSuggestions": true], id: ClaudeProtocol.initializeID)
        case .setMode(let mode): Self.control(["subtype": "set_permission_mode", "mode": mode])
        case .setModel(let model, let id): Self.control(["subtype": "set_model", "model": model], id: id)
        case .interrupt: Self.control(["subtype": "interrupt"])
        case .stop: Self.control(["subtype": "interrupt", "cancel_queued": true])
        case .sendNow(let id): Self.control(["subtype": "interrupt", "send_now": true, "message_uuid": id])
        case .ask(.limits, let id): Self.control(["subtype": "get_usage", "skip_behaviors": true], id: id)
        case .ask(.context, let id): Self.control(["subtype": "get_context_usage", "detail": "summary"], id: id)
        case .ask(.stopTask(let task), let id): Self.control(["subtype": "stop_task", "task_id": task], id: id)
        case .ask(.taskOutput(let task), let id): Self.control(["subtype": "get_task_output", "task_id": task], id: id)
        case .ask(.withdraw(let message), let id): Self.control(["subtype": "cancel_async_message", "message_uuid": message], id: id)
        case .message(let text, let id):
            (["type": "user", "message": ["role": "user", "content": text], "parent_tool_use_id": NSNull()] as JSONObject)
                .merging(id.map { ["uuid": $0] } ?? [:]) { $1 }
        case .allow(let id, let input, let permissions):
            Self.response(id, permissions.isEmpty
                ? ["behavior": "allow", "updatedInput": input]
                : ["behavior": "allow", "updatedInput": input, "updatedPermissions": permissions])
        case .deny(let id, let message):
            Self.response(id, ["behavior": "deny", "message": message])
        case .reject(let id):
            ["type": "control_response",
             "response": ["subtype": "error", "request_id": id, "error": "Unsupported by this app"]]
        }
    }

    private static func control(_ request: JSONObject, id: String = UUID().uuidString) -> JSONObject {
        ["type": "control_request", "request_id": id, "request": request]
    }
    private static func response(_ id: String, _ body: JSONObject) -> JSONObject {
        ["type": "control_response", "response": ["subtype": "success", "request_id": id, "response": body]]
    }
}

// MARK: - Launch arguments

/// `resume` needs a saved conversation, `new` refuses an id that already has one.
enum SessionStart {
    case new(String), resume(String)

    var arguments: [String] {
        switch self {
        case .new(let id): ["--session-id", id]
        case .resume(let id): ["--resume", id]
        }
    }
}

extension ClaudeProtocol {
    /// Reads the limits without a chat: no customizations, nothing saved, no message sent.
    static let limitArguments = ["-p", "--safe-mode", "--no-session-persistence",
                                 "--input-format", "stream-json", "--output-format", "stream-json", "--verbose"]

    static func streamArguments(_ start: SessionStart, mode: PermissionMode?, model: String?, extra: [String]) -> [String] {
        ["-p", "--input-format", "stream-json", "--output-format", "stream-json", "--verbose",
         "--include-partial-messages", "--permission-prompt-tool", "stdio"]
            + interactiveArguments(start, mode: mode, model: model, extra: extra)
    }

    /// The mode and the model picked in the chat win over those in the user's extra options.
    static func interactiveArguments(_ start: SessionStart, mode: PermissionMode?, model: String?, extra: [String]) -> [String] {
        var chosen: [String] = [], extra = extra
        for (option, value) in [("--permission-mode", mode?.rawValue), ("--model", model)] {
            guard let value else { continue }
            chosen += [option, value]
            extra = ExtraOptions.removing(option, from: extra)
        }
        return start.arguments + chosen + extra
    }
}
