import Foundation

/// Reads a saved conversation from its end, a page at a time: files can exceed 200 MB.
final class TranscriptReader: @unchecked Sendable {
    let url: URL
    /// Everything from here on has been returned already.
    private var offset: UInt64
    /// Results met before the older action they belong to.
    private var orphanResults: [String: ToolResult] = [:]
    /// The next message read, going backwards, is the one the user interrupted.
    private var precedesInterruption = false
    /// How the agents in the background ended, by the action that started them.
    private var agentOutcomes: [String: ToolCall.Outcome] = [:]
    private let isAgent: Bool
    private let isRunning: Bool
    private let lock = NSLock()

    /// `isAgent` for the file of an agent, `isRunning` if it is still being written.
    init?(url: URL, isAgent: Bool = false, isRunning: Bool = false) {
        self.isAgent = isAgent
        self.isRunning = isRunning
        guard let size = (try? FileManager.default.attributesOfItem(atPath: url.path))?[.size] as? UInt64 else { return nil }
        self.url = url
        offset = size
    }

    static func url(session id: String, project path: String) -> URL? {
        let url = SessionScanner.claudeProjectsDir.appendingPathComponent(SessionScanner.encode(realPath(path))).appendingPathComponent("\(id).jsonl")
        return FileManager.default.fileExists(atPath: url.path) ? url : nil
    }

    /// Claude Code keeps the conversation of each agent in its own file, next to a small one that names the action that started it.
    static func agentURL(startedBy toolUseID: String, session: URL) -> URL? {
        let folder = session.deletingPathExtension().appendingPathComponent("subagents")
        let suffix = ".meta.json"
        for name in (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? [] where name.hasSuffix(suffix) {
            guard let data = try? Data(contentsOf: folder.appendingPathComponent(name)),
                  let meta = (try? JSONSerialization.jsonObject(with: data)) as? JSONObject,
                  meta["toolUseId"] as? String == toolUseID else { continue }
            let url = folder.appendingPathComponent(name.dropLast(suffix.count) + ".jsonl")
            return FileManager.default.fileExists(atPath: url.path) ? url : nil
        }
        return nil
    }

    /// The next older items, oldest first. `hasMore` is false once the beginning is reached.
    func previousPage(minimum: Int = 80, chunk: Int = 256 * 1024) -> (items: [ChatItem], hasMore: Bool) {
        lock.withLock {
            guard offset > 0, let h = try? FileHandle(forReadingFrom: url) else { return ([], false) }
            defer { try? h.close() }
            var newestFirst: [ChatItem] = []
            var tail: [Data] = [] // pieces of a line whose beginning is still unread, last piece first
            var position = offset
            while position > 0, newestFirst.count < minimum {
                let length = min(UInt64(chunk), position)
                position -= length
                guard (try? h.seek(toOffset: position)) != nil,
                      let data = try? h.read(upToCount: Int(length)), !data.isEmpty else { return (newestFirst.reversed(), false) }
                var lines = data.split(separator: UInt8(ascii: "\n"), omittingEmptySubsequences: false)
                if lines.count == 1 && position > 0 { tail.append(data); continue }
                let last = lines.removeLast()
                read(line: tail.reversed().reduce(into: Data(last)) { $0.append($1) }, into: &newestFirst)
                tail = []
                // The first piece may start in the middle of a line.
                let first = lines.isEmpty ? nil : lines.removeFirst()
                for l in lines.reversed() { read(line: Data(l), into: &newestFirst) }
                if let first {
                    if position == 0 { read(line: Data(first), into: &newestFirst) } else { tail = [Data(first)] }
                }
            }
            offset = position + UInt64(tail.reduce(0) { $0 + $1.count })
            if position == 0 { offset = 0 }
            return (newestFirst.reversed(), offset > 0)
        }
    }

    private static let markers = ["\"user\"", "\"assistant\"", "compact_boundary", "<task-notification>", "queued_command",
                                  "\"informational\"", "\"away_summary\"", "\"local_command\""].map { Data($0.utf8) }

    private func read(line: Data, into newestFirst: inout [ChatItem]) {
        // Most of a file is bookkeeping: skip it before parsing.
        guard Self.markers.contains(where: { line.range(of: $0) != nil }),
              let o = (try? JSONSerialization.jsonObject(with: line)) as? JSONObject,
              let type = o["type"] as? String,
              isAgent || o["isSidechain"] as? Bool != true else { return }
        if type == "queue-operation" {
            // Every notification passes through here, also those Claude receives in the middle of an answer.
            if let text = o["content"] as? String, text.hasPrefix("<task-notification>"), let id = Self.tagValue("tool-use-id", in: text),
               agentOutcomes[id] == nil { agentOutcomes[id] = ClaudeProtocol.agentOutcome(Self.tagValue("status", in: text)) }
            return
        }
        let id = o["uuid"] as? String ?? UUID().uuidString
        if type == "system" {
            // Shown even when marked as meta: it says the conversation was summarized.
            switch o["subtype"] as? String {
            case "compact_boundary": newestFirst.append(ChatItem(id: id, content: .notice(.compacted)))
            case "informational", "away_summary", "local_command":
                let text = o["content"] as? String ?? ""
                if let shown = text.hasPrefix("<") ? Self.commandOutput(text) : text, !shown.isEmpty {
                    newestFirst.append(ChatItem(id: id, content: .notice(ChatNotice(kind: .info, text: shown))))
                }
            default: break
            }
            return
        }
        if type == "attachment" {
            // Written while Claude was working: it was added to the answer in progress, not saved as a message.
            guard let a = o["attachment"] as? JSONObject, a["type"] as? String == "queued_command", a["commandMode"] as? String == "prompt",
                  a["isMeta"] as? Bool != true else { return }
            // Those sent by this app have no origin.
            if let origin = a["origin"] as? JSONObject, origin["kind"] as? String != "human" { return }
            appendUser(a["prompt"], id: id, date: Self.date(o["timestamp"]), into: &newestFirst)
            return
        }
        guard o["isMeta"] as? Bool != true, o["isCompactSummary"] as? Bool != true,
              o["isVisibleInTranscriptOnly"] as? Bool != true else { return }
        if type == "assistant" {
            for (i, block) in ClaudeProtocol.assistantBlocks(o["message"]).enumerated().reversed() {
                switch block {
                case .thinking(let t): newestFirst.append(ChatItem(id: "\(id)-\(i)", content: .thinking(t)))
                case .toolResult(let r): orphanResults[r.toolUseID] = r
                case .text(let t): newestFirst.append(ChatItem(id: "\(id)-\(i)", content: .assistant(text: t, isStreaming: false)))
                case .toolUse(let toolID, let name, let input):
                    var tool = ToolCall(id: toolID, name: name, input: input)
                    // Without a result the session ended while the action was running.
                    if let r = orphanResults.removeValue(forKey: toolID) { tool.finish(r) } else { tool.outcome = isRunning ? .running : .failed }
                    if tool.agent != nil { tool.agent?.outcome = agentOutcomes[toolID] ?? (isRunning ? .running : .interrupted) }
                    if precedesInterruption, tool.outcome == .failed || tool.outcome == .denied { tool.outcome = .interrupted }
                    newestFirst.append(ChatItem(id: toolID, content: .tool(tool)))
                }
            }
            precedesInterruption = false
        } else if type == "user" {
            var results = ClaudeProtocol.toolResults(o["message"], details: o["toolUseResult"])
            if results.count == 1, ClaudeProtocol.isDenial(o["toolDenialKind"]) { results[0].isDenied = true }
            for r in results { orphanResults[r.toolUseID] = r }
            guard results.isEmpty else { return }
            let content = (o["message"] as? JSONObject)?["content"]
            let text = ClaudeProtocol.plainText(content).trimmingCharacters(in: .whitespacesAndNewlines)
            if text.hasPrefix("[Request interrupted") {
                newestFirst.append(ChatItem(id: id, content: .notice(.interrupted)))
                precedesInterruption = true
            } else if let command = Self.typedCommand(text) {
                newestFirst.append(ChatItem(id: id, content: .user(text: command, date: Self.date(o["timestamp"]))))
            } else if let command = Self.tagValue("bash-input", in: text), text.hasPrefix("<bash-input>") {
                newestFirst.append(ChatItem(id: id, content: .user(text: "! \(command)", date: Self.date(o["timestamp"]))))
            } else if let output = Self.commandOutput(text) {
                if !output.isEmpty { newestFirst.append(ChatItem(id: id, content: .notice(ChatNotice(kind: .info, text: output)))) }
            } else if !Self.isInternal(text) {
                appendUser(content, id: id, date: Self.date(o["timestamp"]), into: &newestFirst)
            }
        }
    }

    private func appendUser(_ content: Any?, id: String, date: Date, into newestFirst: inout [ChatItem]) {
        let (images, text) = ClaudeProtocol.splitImages(content)
        let shown = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !shown.isEmpty || !images.isEmpty else { return }
        newestFirst.append(ChatItem(id: id, content: .user(text: shown, date: date), images: images))
    }

    /// What a command answered, without going through Claude. Nil if the text is something else.
    private static func commandOutput(_ text: String) -> String? {
        guard ["<local-command-std", "<bash-std"].contains(where: { text.hasPrefix($0) }) else { return nil }
        return ["local-command-stdout", "local-command-stderr", "bash-stdout", "bash-stderr"]
            .compactMap { tagValue($0, in: text) }.filter { !$0.isEmpty }.joined(separator: "\n")
    }

    /// Slash commands and hook output are stored as user messages wrapped in tags.
    private static func isInternal(_ text: String) -> Bool {
        ["<command-", "<local-command-", "<system-reminder>", "<task-notification>", "<bash-"].contains { text.hasPrefix($0) }
    }

    /// What the user typed to run a command, e.g. "/compact keep tests". The tags may come in any order.
    static func typedCommand(_ text: String) -> String? {
        let body = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard ["<command-name>", "<command-message>", "<command-args>"].contains(where: { body.hasPrefix($0) }),
              let name = tagValue("command-name", in: body), !name.isEmpty else { return nil }
        let command = name.hasPrefix("/") ? name : "/" + name
        guard let args = tagValue("command-args", in: body), !args.isEmpty else { return command }
        return "\(command) \(args)"
    }

    private static func tagValue(_ tag: String, in text: String) -> String? {
        guard let open = text.range(of: "<\(tag)>"),
              let close = text.range(of: "</\(tag)>", range: open.upperBound..<text.endIndex) else { return nil }
        return String(text[open.upperBound..<close.lowerBound]).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func date(_ value: Any?) -> Date {
        (value as? String).flatMap { try? Date($0, strategy: Date.ISO8601FormatStyle(includingFractionalSeconds: true)) } ?? .distantPast
    }
}
