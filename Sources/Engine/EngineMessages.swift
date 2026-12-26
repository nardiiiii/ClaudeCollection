import Foundation

/// How the state looks in the messages for the interface: specs/003-windows-port/contracts/engine.md.
@MainActor
enum EngineMessages {
    nonisolated private static let maxText = 200_000

    /// Milliseconds since 1970.
    nonisolated static func date(_ date: Date) -> Double { (date.timeIntervalSince1970 * 1000).rounded() }

    static func fields(of chat: LiveChat) -> JSONObject {
        let model = chat.shownModel
        return [
            "path": chat.projectPath,
            "title": chat.title,
            "state": name(chat.state),
            "status": name(chat.status),
            "isBusy": chat.isBusy,
            "canSend": chat.canSend,
            "canInterrupt": (chat.state == .working || chat.state == .waiting) && !chat.isInterrupting && chat.surface == .chat,
            "surface": chat.surface == .chat ? "chat" : "terminal",
            "mode": mode(chat.shownMode),
            "modes": PermissionMode.selectable.map(mode),
            "model": ["name": chat.modelName ?? NSNull(), "value": model?.value ?? NSNull()] as JSONObject,
            "models": chat.models.map { ["value": $0.value, "name": chat.name(of: $0), "isDefault": $0.isDefault, "isSecondary": $0.isSecondary] as JSONObject },
            "context": chat.context.map {
                ["used": $0.used, "capacity": $0.capacity, "percentage": $0.percentage, "isNearlyFull": $0.isNearlyFull] as JSONObject
            } ?? NSNull(),
            "activity": chat.activity.map { ["text": text(of: $0, in: chat), "startedAt": date($0.startedAt)] as JSONObject } ?? NSNull(),
            "pending": chat.pending.map { request($0, project: chat.projectPath) },
            "tasks": chat.backgroundTasks.map {
                ["id": $0.id, "title": $0.isAgent ? agentTitle($0) : $0.shellTitle, "kind": $0.isAgent ? "agent" : "shell", "outcome": name($0.shownOutcome)] as JSONObject
            },
            "hasOlder": chat.hasOlderItems,
            "isLoadingHistory": chat.isLoadingHistory,
            "hasCommands": chat.commands != nil,
            "actionableNotice": chat.actionableNoticeID ?? NSNull(),
            "latestChecklist": chat.items.latestChecklistID ?? NSNull(),
        ]
    }

    nonisolated static func item(_ item: ChatItem, project: String) -> JSONObject {
        var o: JSONObject = ["id": item.id]
        switch item.content {
        case .user(let message, let when):
            let (text, files) = MessageAttachments.split(message)
            o["kind"] = "user"; o["text"] = text; o["date"] = date(when)
            o["files"] = files.map { Paths.native($0) }; o["images"] = item.images.map { Paths.native($0) }
        case .assistant(let text, let streaming):
            o["kind"] = "assistant"; o["text"] = text; o["isStreaming"] = streaming
        case .thinking(let text): o["kind"] = "thinking"; o["text"] = text
        case .notice(let n):
            o["kind"] = "notice"; o["text"] = n.text
            o["notice"] = switch n.kind { case .interruption: "interruption"; case .error: "error"; case .limit: "limit"; case .compaction: "compaction"; case .info: "info" }
            o["action"] = n.action.map { switch $0 { case .retry: "retry"; case .reopen: "reopen"; case .login: "login"; case .openSettings: "openSettings" } } ?? NSNull()
        case .tool(let t): o.merge(tool(t, project: project)) { $1 }
        }
        return o
    }

    nonisolated private static func tool(_ t: ToolCall, project: String) -> JSONObject {
        let d = ToolDescription(name: t.name, input: t.input, project: project), x = t.details
        return [
            "kind": "tool", "tool": t.name, "title": d.title, "summary": d.summary, "symbol": d.symbol, "details": cut(d.details),
            "outcome": name(t.shownOutcome), "result": cut(t.result),
            "background": t.isAgent ? "agent" : t.isBackgroundShell ? "shell" : NSNull() as Any,
            "actions": t.agent?.actions ?? NSNull(),
            "diff": t.diff.map { diff($0, project: project) } ?? NSNull(),
            "checklist": ChecklistItem.list(tool: t.name, input: t.input).map { list in
                list.map { ["text": $0.text, "state": $0.state == .done ? "done" : $0.state == .running ? "running" : "pending"] }
            } ?? NSNull(),
            "widget": ToolDescription.widget(name: t.name, input: t.input) ?? NSNull(),
            "images": x.images.map { Paths.native($0) }, "files": x.files.map { Paths.native($0) }, "caption": x.caption,
            "sources": x.sources.map { ["title": $0.title, "url": $0.url.absoluteString] },
            "answers": x.answers.map { ["question": $0.question, "answer": $0.answer] },
            "code": x.code.map { ["path": $0.path, "text": cut($0.text), "firstLine": $0.firstLine] as JSONObject } ?? NSNull(),
            "savedOutput": x.savedOutput.map { Paths.native($0) } ?? NSNull(),
        ]
    }

    nonisolated static func diff(_ d: FileDiff, project: String) -> JSONObject {
        [
            "path": d.path, "shownPath": ToolDescription.displayPath(d.path, project: project),
            "kind": d.kind == .created ? "created" : d.kind == .updated ? "updated" : d.kind == .deleted ? "deleted" : "renamed",
            "added": d.added, "removed": d.removed, "isApplied": d.source == .applied,
            "unavailable": d.unavailable.map { $0 == .binary ? "binary" : "tooLarge" } ?? NSNull(),
            "hunks": d.hunks.map { hunk in
                hunk.lines.map { line in
                    [line.kind == .added ? "+" : line.kind == .removed ? "-" : " ", line.oldNumber ?? NSNull(), line.newNumber ?? NSNull(), line.text] as [Any]
                }
            },
        ]
    }

    static func request(_ r: PendingRequest, project: String) -> JSONObject {
        let d = ToolDescription(name: r.toolName, input: r.input, project: project)
        var o: JSONObject = [
            "id": r.id, "title": d.title, "symbol": d.symbol, "details": d.details,
            "kind": r.kind == .permission ? "permission" : r.kind == .plan ? "plan" : "question",
            "diff": r.diff.map { diff($0, project: project) } ?? NSNull(), "isDiffPending": r.isDiffPending,
        ]
        switch r.similar {
        case .rules(_, let description): o["similar"] = ["kind": "rules", "description": description]
        case .acceptEdits: o["similar"] = ["kind": "acceptEdits", "description": ""]
        case nil: o["similar"] = NSNull()
        }
        if r.kind == .plan { o["plan"] = r.input["plan"] as? String ?? "" }
        if r.kind == .question {
            o["questions"] = (r.input["questions"] as? [JSONObject] ?? []).compactMap { q -> JSONObject? in
                guard let text = q["question"] as? String else { return nil }
                return ["text": text, "allowsSeveral": q["multiSelect"] as? Bool ?? false,
                        "options": (q["options"] as? [JSONObject] ?? []).compactMap { o -> JSONObject? in
                            (o["label"] as? String).map { ["label": $0, "description": o["description"] as? String ?? "", "preview": o["preview"] as? String ?? ""] }
                        }]
            }
        }
        return o
    }

    static func command(_ c: SlashCommand) -> JSONObject {
        ["name": c.name, "description": c.description, "argumentHint": c.argumentHint, "origin": c.origin, "isTerminalOnly": c.isTerminalOnly]
    }

    static func limits(_ store: LimitStore, now: Date) -> JSONObject {
        ["isUpdating": store.isUpdating, "windows": LimitWindow.allCases.map { window -> JSONObject in
            var o: JSONObject = ["name": window.label]
            switch store.status(of: window, now: now) {
            case .waiting: o["status"] = "waiting"
            case .fresh: o["status"] = "fresh"
            case .stale: o["status"] = "stale"
            case .unavailable: o["status"] = "unavailable"
            }
            guard let reading = store.current(window), let f = store.forecast(window, now: now) else { return o }
            let verdict = LimitsText.verdict(window, f, reading, now: now)
            o["used"] = reading.used; o["pace"] = f.evenPace; o["short"] = LimitsText.short(f, reading, now: now)
            o["risk"] = f.state == .ok ? "ok" : f.state == .tight ? "tight" : "over"
            o["verdict"] = [verdict.one, verdict.two].filter { !$0.isEmpty }.joined(separator: " ")
            o["age"] = LimitsText.age(reading.readAt, now: now)
            return o
        }]
    }

    // MARK: Names

    static func mode(_ m: PermissionMode) -> JSONObject { ["value": m.rawValue, "label": m.label, "skipsEveryRequest": m.skipsEveryRequest] }

    static func name(_ s: ChatState) -> String {
        switch s {
        case .starting: "starting"
        case .ready, .suspended: "ready"
        case .working: "working"
        case .waiting: "waiting"
        case .switching: "switching"
        case .failed: "failed"
        case .closed: "closed"
        }
    }

    static func name(_ s: LiveChat.Status) -> String {
        switch s {
        case .empty: "empty"
        case .ready: "ready"
        case .working: "working"
        case .waiting: "waiting"
        case .failed: "failed"
        }
    }

    nonisolated static func name(_ o: ToolCall.Outcome) -> String {
        switch o {
        case .running: "running"
        case .succeeded: "succeeded"
        case .failed: "failed"
        case .denied: "denied"
        case .interrupted: "interrupted"
        }
    }

    nonisolated static func name(_ k: CodeTokenKind) -> String {
        switch k {
        case .keyword: "keyword"
        case .string: "string"
        case .comment: "comment"
        case .number: "number"
        }
    }

    private static func agentTitle(_ t: ToolCall) -> String {
        (t.input["description"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? "Agente"
    }

    private static func text(of activity: ChatActivity, in chat: LiveChat) -> String {
        if chat.isInterrupting { return "Interruzione…" }
        switch activity.phase {
        case .thinking: return "Sta pensando…"
        case .writing: return "Sta scrivendo…"
        case .compacting: return "Compatta la conversazione…"
        case .retrying(let attempt, let most): return "Il servizio non risponde, riprovo (\(attempt) di \(most))…"
        case .running(let tool, let others):
            guard let item = chat.items.last(where: { $0.id == tool.id }), case .tool(let call) = item.content else { return "Azione in corso…" }
            let title = ToolDescription(name: call.name, input: call.input, project: chat.projectPath).title
            return others == 0 ? "\(title) in corso…" : others == 1 ? "\(title) e un'altra azione in corso…" : "\(title) e altre \(others) azioni in corso…"
        }
    }

    nonisolated private static func cut(_ text: String) -> String {
        text.utf8.count <= maxText ? text : String(text.prefix(maxText)) + "\n…"
    }
}
