import Foundation

/// The detail of what works in the background. The interface asks again every second, so an unchanged file is not read twice.
@MainActor
enum BackgroundRequests {
    static func agent(_ call: ToolCall, _ p: Params, in c: LiveChat) async throws -> JSONObject {
        let minimum = p.int("minimum") ?? 80, known = p.int("size"), isRunning = call.shownOutcome == .running
        var answer: JSONObject = ["title": call.agentTitle, "type": call.agentType, "status": call.agentStatus, "outcome": EngineMessages.name(call.shownOutcome)]
        enum Reading { case missing, unchanged, read(items: [ChatItem], hasMore: Bool, size: Int) }
        let session = c.transcriptURL
        let reading = await Task.detached { () -> Reading in
            guard let file = session.flatMap({ TranscriptReader.agentURL(startedBy: call.id, session: $0) }),
                  let size = (try? FileManager.default.attributesOfItem(atPath: file.path))?[.size] as? Int else { return .missing }
            if size == known { return .unchanged }
            guard let page = TranscriptReader(url: file, isAgent: true, isRunning: isRunning)?.previousPage(minimum: minimum) else { return .missing }
            return .read(items: page.items, hasMore: page.hasMore, size: size)
        }.value
        switch reading {
        case .unchanged: answer["unchanged"] = true
        case .read(let items, let hasMore, let size):
            answer["size"] = size
            answer["hasMore"] = hasMore
            answer["latestChecklist"] = items.latestChecklistID ?? NSNull()
            answer["items"] = items.map { item -> JSONObject in
                // Here Claude is the one who writes to the agent, not the user.
                if case .user(let text, _) = item.content { return ["id": item.id, "kind": "instructions", "text": text] }
                return EngineMessages.item(item, project: c.projectPath)
            }
        case .missing:
            // Not written yet, or deleted by Claude Code: what the chat itself knows.
            var items: [JSONObject] = []
            if let prompt = call.input["prompt"] as? String { items.append(["id": "prompt", "kind": "instructions", "text": prompt]) }
            if !isRunning, !call.result.isEmpty { items.append(["id": "result", "kind": "assistant", "text": call.result, "isStreaming": false]) }
            answer["hasMore"] = false
            answer["items"] = items
        }
        return answer
    }

    static func shellOutput(_ call: ToolCall, _ p: Params, in c: LiveChat) async throws -> JSONObject {
        let known = p.int("size"), isRunning = call.shownOutcome == .running
        var answer: JSONObject = [
            "title": call.shellTitle, "status": call.shellStatus, "outcome": EngineMessages.name(call.shownOutcome),
            "command": call.input["command"] as? String ?? "", "canStop": isRunning && c.canAnswer,
        ]
        if let file = call.details.backgroundOutput {
            switch await Task.detached(operation: { ShellFile.read(file, knownSize: known) }).value {
            case .unchanged: answer["unchanged"] = true
            case .missing: answer["missing"] = true
            case .read(let text, let isCut, let size): answer["text"] = text; answer["isCut"] = isCut; answer["size"] = size
            }
        } else if isRunning, let text = await c.taskOutput(call) {
            answer["text"] = text
            answer["isCut"] = false
        } else { answer["missing"] = true }
        return answer
    }
}
