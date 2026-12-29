import Foundation
import Testing
@testable import ClaudeCollection

@Suite struct ClaudeProtocolTests {
    private func describe(_ e: ClaudeEvent) -> String {
        switch e {
        case .ready(let mode, let version): "ready:\(mode ?? "-"):\(version ?? "-")"
        case .modeChanged(let m): "mode:\(m)"
        case .textDelta(let t): "delta:\(t)"
        case .assistant(let blocks, let failure):
            "assistant:" + blocks.map { if case .toolUse(_, let n, _) = $0 { n } else if case .text(let t) = $0 { t } else { "" } }.joined(separator: ",")
                + (failure.map { ":\($0)" } ?? "")
        case .toolResults(let r): "results:\(r.count):\(r.contains { $0.isError })"
        case .request(let r): "request:\(r.kind):\(r.toolName)"
        case .requestCancelled(let id): "cancelled:\(id)"
        case .unsupportedRequest(let id): "unsupported:\(id)"
        case .controlFailed: "controlFailed"
        case .turnEnded(let isError, _): "end:\(isError)"
        case .commands(let c): "commands:\(c.count)"
        case .terminalOnlyCommands(let n): "terminalOnly:\(n.joined(separator: ","))"
        case .models(let m): "models:\(m.count)"
        case .phase(.writing(let tool)): "phase:writing" + (tool.map { ":\($0)" } ?? "")
        case .phase(let p): "phase:\(p)"
        case .compacted: "compacted"
        case .notice(let t): "notice:\(t)"
        case .limits: "limits"
        case .takesQueue: "takesQueue"
        case .messageTaken(let id): "taken:\(id)"
        case .messageWithdrawn(let id): "withdrawn:\(id)"
        case .suggestion(let t): "suggestion:\(t)"
        case .answered(let id, _): "answered:\(id)"
        case .account: "account"
        case .agent(let u): "agent:\(u.taskID):\(u.toolUseID ?? "-"):\(u.change)"
        case .liveTasks(let ids): "alive:\(ids.sorted().joined(separator: ","))"
        }
    }
    private func described(_ name: String) throws -> [String] { try fixture(name).map(describe) }

    @Test func decodesStart() throws { #expect(try described("avvio").last == "ready:auto:2.1.358") }

    @Test func decodesSimpleTurn() throws {
        #expect(try described("turno-semplice") == ["mode:default", "delta:Cia", "delta:o!", "assistant:Ciao!", "end:false"])
    }

    @Test func decodesCommandWithPermission() throws {
        let events = try described("comando-con-consenso")
        #expect(events.contains("assistant:Bash"))
        #expect(events.contains("request:permission:Bash"))
        #expect(events.contains("results:1:false"))
        #expect(events.last == "end:false")
    }

    @Test func decodesSpecialRequests() throws {
        #expect(try described("domanda") == ["request:question:AskUserQuestion"])
        #expect(try described("piano").prefix(2) == ["request:plan:ExitPlanMode", "mode:default"])
    }

    @Test func decodesFailures() throws {
        #expect(try described("interruzione").last == "end:true")
        #expect(try described("accesso-scaduto") == ["assistant:Not logged in · Please run /login:authentication", "end:true"])
    }

    @Test func ignoresWhatItDoesNotKnow() throws {
        #expect(try described("sconosciuti") == ["unsupported:u1"])
    }

    @Test func decodesTheLifeOfAnAgent() {
        func decode(_ rest: String) -> [String] {
            ClaudeProtocol.decode(line: Data(#"{"type":"system","task_id":"k",\#(rest)}"#.utf8)).map(describe)
        }
        #expect(decode(#""subtype":"task_started","tool_use_id":"t","is_backgrounded":true"#) == ["agent:k:t:started"])
        #expect(decode(#""subtype":"task_progress","tool_use_id":"t","usage":{"tool_uses":3}"#) == ["agent:k:t:progress(actions: 3)"])
        #expect(decode(#""subtype":"task_notification","tool_use_id":"t","status":"failed""#) == ["agent:k:t:ended(ClaudeCollection.ToolCall.Outcome.failed)"])
        #expect(decode(#""subtype":"task_updated","patch":{"status":"killed"}"#) == ["agent:k:-:ended(ClaudeCollection.ToolCall.Outcome.interrupted)"])
        #expect(decode(#""subtype":"task_updated","patch":{"is_backgrounded":true}"#) == [])
    }

    @Test func readsWhichTasksAreAlive() {
        func alive(_ tasks: String) -> Set<String>? {
            let events = ClaudeProtocol.decode(line: Data(#"{"type":"system","subtype":"background_tasks_changed"\#(tasks)}"#.utf8))
            guard case .liveTasks(let ids)? = events.first else { return nil }
            return ids
        }
        #expect(alive(#","tasks":[{"task_id":"a"},{"task_id":"b"}]"#) == ["a", "b"])
        #expect(alive(#","tasks":[]"#) == [])
        #expect(alive("") == nil) // unknown is not the same as none
    }

    @Test func asksForSuggestionsAndReadsThem() {
        #expect((ClaudeCommand.initialize.json["request"] as? JSONObject)?["promptSuggestions"] as? Bool == true)
        let line = #"{"type":"prompt_suggestion","suggestion":"sì, scrivi i test","uuid":"u","session_id":"s"}"#
        #expect(ClaudeProtocol.decode(line: Data(line.utf8)).map(describe) == ["suggestion:sì, scrivi i test"])
    }

    @Test func encodesCommands() {
        #expect(ClaudeCommand.initialize.requestSubtype == "initialize")
        #expect(ClaudeCommand.interrupt.requestSubtype == "interrupt")
        #expect((ClaudeCommand.setMode("plan").json["request"] as? JSONObject)?["mode"] as? String == "plan")
        #expect((ClaudeCommand.message("due\nrighe").json["message"] as? JSONObject)?["content"] as? String == "due\nrighe")
        #expect(ClaudeCommand.message("due\nrighe").line.filter { $0 == UInt8(ascii: "\n") }.count == 1)
        #expect((ClaudeCommand.reject(requestId: "u").json["response"] as? JSONObject)?["subtype"] as? String == "error")
    }

    @Test func encodesAnswers() throws {
        let input: JSONObject = ["file_path": "/a", "n": 3, "yes": true]
        func body(_ c: ClaudeCommand) throws -> JSONObject {
            try #require((c.json["response"] as? JSONObject)?["response"] as? JSONObject)
        }
        let allow = try body(.allow(requestId: "r", input: input, permissions: []))
        #expect(NSDictionary(dictionary: allow["updatedInput"] as! JSONObject) == NSDictionary(dictionary: input))
        #expect(allow["updatedPermissions"] == nil)
        #expect(try body(.deny(requestId: "r", message: "no"))["behavior"] as? String == "deny")
    }

    @Test func similarStaysInTheSessionAndDoesNotChangeMode() throws {
        guard case .request(let r)? = try fixture("comando-con-consenso").first(where: { if case .request = $0 { true } else { false } }),
              case .rules(let permissions, let description)? = r.similar else { Issue.record("no rules"); return }
        #expect(permissions.allSatisfy { $0["destination"] as? String == "session" && $0["type"] as? String != "setMode" })
        #expect(description == "Bash: touch one.txt")
    }

    @Test func similarForFilesIsAcceptEdits() throws {
        guard case .request(let r)? = try fixture("modifica-file").first, case .acceptEdits(let p)? = r.similar else { Issue.record("no mode"); return }
        #expect(p.count == 1)
    }

    @Test func buildsArguments() {
        let extra = ["--model", "opus", "--permission-mode", "plan"]
        let inherited = ClaudeProtocol.streamArguments(.new("x"), mode: nil, model: nil, extra: extra)
        #expect(inherited.contains("--session-id") && inherited.suffix(4) == extra[...])
        let chosen = ClaudeProtocol.interactiveArguments(.resume("x"), mode: .acceptEdits, model: "haiku", extra: extra)
        #expect(chosen == ["--resume", "x", "--permission-mode", "acceptEdits", "--model", "haiku"])
    }

    @Test func splitsLinesAcrossChunks() {
        let b = LineBuffer()
        let text = Data("{\"è\":1}\n\nsecon".utf8)
        var lines: [Data] = []
        for byte in text { lines += b.append(Data([byte])) }
        lines += b.append(Data("da\nterza".utf8))
        #expect(lines.map { String(decoding: $0, as: UTF8.self) } == ["{\"è\":1}", "seconda"])
        #expect(b.text == "terza")
    }

    // MARK: Limits, context, commands and phases

    @Test func recognizesWhatHappensToAQueuedMessage() {
        let found = ["queued", "started", "completed", "cancelled"].flatMap { decode(#"{"type":"command_lifecycle","command_uuid":"m","state":"\#($0)"}"#) }
        #expect(found.map(describe) == ["taken:m", "withdrawn:m"])
    }

    private func decode(_ json: String) -> [ClaudeEvent] { ClaudeProtocol.decode(line: Data(json.utf8)) }

    @Test func readsCommandsWithTheirOrigin() throws {
        let events = try fixture("comandi")
        let commands = try #require(events.compactMap { if case .commands(let c) = $0 { c } else { nil } }.first)
        #expect(commands.first { $0.name == "compact" }?.origin == "")
        let personal = try #require(commands.first { $0.origin == "Personale" })
        #expect(!personal.description.hasSuffix("(user)"))
        #expect(commands.first { $0.name == "prova:saluta" }?.aliases == ["saluta"])
        #expect(try described("comandi").contains("terminalOnly:doctor,color"))
    }

    /// The email must not reach the readings saved on disk.
    @Test func accountIsOnlyAFingerprint() throws {
        let account = try #require(try fixture("comandi").compactMap { if case .account(let a) = $0 { a } else { nil } }.first)
        #expect(!account.contains("prova") && account.count == 32)
    }

    @Test func limitsUseTheSameScaleFromBothSources() throws {
        let streamed = decode(#"{"type":"rate_limit_event","rate_limit_info":{"unifiedWindows":{"five_hour":{"utilization":0.53,"resetsAt":1798160400}}}}"#)
        guard case .limits(let a)? = streamed.first else { Issue.record("no limits"); return }
        let answer = try JSONSerialization.jsonObject(with: Data(#"{"rate_limits_available":true,"rate_limits":{"five_hour":{"utilization":53,"resets_at":"2026-12-25T01:00:00+00:00"},"seven_day":null}}"#.utf8)) as? JSONObject
        guard case .limits(let b) = ClaudeProtocol.limitResult(answer) else { Issue.record("no limits"); return }
        #expect(abs(a.values[.fiveHour]!.used - 53) < 0.001 && b.values[.fiveHour]?.used == 53)
        #expect(a.values[.fiveHour]?.resetsAt == b.values[.fiveHour]?.resetsAt)
        #expect(b.values[.week] == nil)
    }

    /// The service refusing an answer is not the same as an account without limits.
    @Test func missingLimitsAreNotNoSubscription() {
        #expect(ClaudeProtocol.limitResult(["rate_limits_available": true, "rate_limits": NSNull()]) == .unavailable)
        #expect(ClaudeProtocol.limitResult(["rate_limits_available": false]) == .noSubscription)
        #expect(ClaudeProtocol.limitResult(nil) == .unavailable)
    }

    @Test func contextIsMeasuredOnTheWindowReallyUsed() {
        let usage = ClaudeProtocol.contextUsage(["totalTokens": 32_000, "maxTokens": 1_000_000, "autoWindowAhead": 400_000, "percentage": 3])
        #expect(usage?.percentage == 8)
        #expect(ClaudeProtocol.contextUsage(["totalTokens": 100_000, "maxTokens": 200_000])?.percentage == 50)
        #expect(ClaudeProtocol.contextUsage([:]) == nil)
    }

    @Test func readsPhasesOfTheMainConversationOnly() {
        func start(_ type: String, parent: String) -> [String] {
            decode(#"{"type":"stream_event","parent_tool_use_id":\#(parent),"event":{"type":"content_block_start","content_block":{"type":"\#(type)","name":"Edit"}}}"#).map(describe)
        }
        #expect(start("thinking", parent: "null") == ["phase:thinking"])
        #expect(start("text", parent: "null") == ["phase:writing"])
        #expect(start("tool_use", parent: "null") == ["phase:writing:Edit"])
        #expect(start("text", parent: "\"t1\"") == [])
        #expect(decode(#"{"type":"system","subtype":"status","status":"compacting"}"#).map(describe) == ["phase:compacting"])
        #expect(decode(#"{"type":"system","subtype":"status","permissionMode":"plan"}"#).map(describe) == ["mode:plan"])
    }

    private func result(_ content: String, _ details: String) -> ToolResult? {
        let line = #"{"type":"user","message":{"content":[{"type":"tool_result","tool_use_id":"t","content":\#(content)}]},"tool_use_result":\#(details)}"#
        guard case .toolResults(let r)? = decode(line).first else { return nil }
        return r.first
    }

    @Test func picturesInResultsBecomeFiles() throws {
        let data = Data("finta immagine".utf8)
        let block = #"{"type":"image","source":{"type":"base64","media_type":"image/png","data":"\#(data.base64EncodedString())"}}"#
        let r = try #require(result(#"[{"type":"text","text":"ecco"},\#(block),{"type":"image","source":{"type":"url"}}]"#, "{}"))
        #expect(try r.details.images.map { try Data(contentsOf: $0) } == [data])
        #expect(r.text == "ecco\n[immagine]") // the one that cannot be shown is still mentioned
    }

    @Test func commandsInTheBackgroundAreLaunches() throws {
        let shell = try #require(result(#""x""#, #"{"stdout":"","backgroundTaskId":"k","backgroundOutputPath":"/tmp/k.output"}"#))
        #expect(shell.isLaunch && shell.details.backgroundTaskID == "k" && shell.details.backgroundOutput?.path == "/tmp/k.output")
        let monitor = try #require(result(#""x""#, #"{"taskId":"m","timeoutMs":1000,"persistent":false}"#))
        #expect(monitor.isLaunch && monitor.details.backgroundTaskID == "m")
        // Other actions name a task without starting it.
        #expect(try #require(result(#""x""#, #"{"taskId":"1"}"#)).isLaunch == false)
    }

    @Test func readsWhatEachActionAddsToItsResult() throws {
        let search = try #require(result(#""x""#, #"{"results":[{"content":[{"title":"A","url":"https://a.it"},{"title":"B","url":"javascript:1"}]},"testo"]}"#))
        #expect(search.details.sources.map(\.title) == ["A"])
        let long = try #require(result(#""<persisted-output>""#, #"{"stdout":"tutto","stderr":"","persistedOutputPath":"/tmp/o.txt"}"#))
        #expect(long.text == "tutto" && long.details.savedOutput?.path == "/tmp/o.txt")
        let read = try #require(result(#""7\ta""#, #"{"type":"text","file":{"filePath":"/a.swift","content":"a","startLine":7}}"#))
        #expect(read.details.code == NumberedText(path: "/a.swift", text: "a", firstLine: 7))
        let answers = try #require(result(#""x""#, #"{"questions":[{"question":"Q2"},{"question":"Q1"}],"answers":{"Q1":"1","Q2":"2"}}"#))
        #expect(answers.details.answers.map(\.answer) == ["2", "1"])
    }

    @Test func readsTheChangeAttachedToAResult() throws {
        let results: [ToolResult] = try fixture("modifica-con-diff").flatMap { (e: ClaudeEvent) -> [ToolResult] in
            if case .toolResults(let r) = e { r } else { [] }
        }
        let diffs = results.compactMap(\.diff)
        try #require(diffs.count == 3) // edited, created, overwritten; the first result is a reading
        #expect(diffs.map(\.kind) == [.updated, .created, .updated] && diffs.allSatisfy { $0.source == .applied })
        #expect(diffs.map(\.added) == [1, 2, 1] && diffs.map(\.removed) == [1, 0, 2])
        #expect(diffs[0].hunks[0].lines.first { $0.kind == .added }?.newNumber == 2)
    }
}
