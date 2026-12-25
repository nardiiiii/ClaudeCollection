import Foundation
import Testing
@testable import ClaudeCollection

@Suite struct TranscriptReaderTests {
    private func write(_ lines: [String]) throws -> URL {
        let url = temporaryFolder().appendingPathComponent("s.jsonl")
        try Data((lines.joined(separator: "\n") + "\n").utf8).write(to: url)
        return url
    }
    private func user(_ t: String) -> String { #"{"type":"user","uuid":"\#(UUID())","message":{"role":"user","content":"\#(t)"}}"# }
    private func assistant(_ t: String) -> String {
        #"{"type":"assistant","uuid":"\#(UUID())","message":{"role":"assistant","content":[{"type":"text","text":"\#(t)"}]}}"#
    }

    /// Every page, oldest first.
    private func all(_ url: URL, minimum: Int, chunk: Int) -> [String] {
        let r = TranscriptReader(url: url)!
        var items: [ChatItem] = [], more = true
        while more { let p = r.previousPage(minimum: minimum, chunk: chunk); items = p.items + items; more = p.hasMore }
        return items.map(\.summary)
    }

    @Test(arguments: [7, 64, 1000, 1 << 20]) func readsWholeFileWhateverTheChunk(chunk: Int) throws {
        let texts = (0..<40).map { "perché \($0) 🌊 " + String(repeating: "è", count: $0 * 5) }
        let url = try write(texts.map(user))
        #expect(all(url, minimum: 6, chunk: chunk) == texts.map { "utente:\($0.trimmingCharacters(in: .whitespaces))" })
    }

    @Test func skipsServiceAndBrokenLines() throws {
        let url = try write([
            #"{"type":"mode","mode":"user"}"#, user("uno"), "rotta \"user\" {", #"{"type":"user","isMeta":true,"message":{"content":"meta"}}"#,
            user("<command-name>/clear</command-name>"), #"{"type":"assistant","isSidechain":true,"message":{"content":[{"type":"text","text":"agente"}]}}"#,
            assistant("due"), user("[Request interrupted by user]"),
        ])
        #expect(all(url, minimum: 80, chunk: 100) == ["utente:uno", "utente:/clear", "claude:due", "avviso:interruption"])
    }

    /// Claude Code does not save as messages those written while Claude works.
    @Test func showsMessagesWrittenDuringAnAnswer() throws {
        func queued(_ rest: String) -> String { #"{"type":"attachment","uuid":"\#(UUID())","attachment":{"type":"queued_command","commandMode":"prompt",\#(rest)}}"# }
        let url = try write([
            user("uno"),
            #"{"type":"assistant","uuid":"a","message":{"content":[{"type":"thinking","thinking":""},{"type":"thinking","thinking":"penso"},{"type":"text","text":"due"}]}}"#,
            queued(#""prompt":"aggiungi","origin":{"kind":"human"}"#),
            queued(#""prompt":"di un agente","isMeta":true,"origin":{"kind":"peer"}"#),
            #"{"type":"system","subtype":"local_command","content":"<local-command-stdout>Fatto</local-command-stdout>"}"#,
            #"{"type":"system","subtype":"local_command","content":"<local-command-stdout></local-command-stdout>"}"#,
        ])
        #expect(all(url, minimum: 80, chunk: 100) == ["utente:uno", "ragionamento:penso", "claude:due", "utente:aggiungi", "avviso:info"])
    }

    @Test func joinsActionsAndResultsAcrossPages() throws {
        let url = try write([
            #"{"type":"assistant","uuid":"a","message":{"content":[{"type":"tool_use","id":"t1","name":"Read","input":{}}]}}"#,
            #"{"type":"user","uuid":"b","message":{"content":[{"type":"tool_result","tool_use_id":"t1","content":"ok"}]}}"#,
            assistant("letto"),
        ])
        #expect(all(url, minimum: 1, chunk: 60) == ["azione:Read:succeeded", "claude:letto"])
    }

    @Test(arguments: [("permission-rule", "denied"), ("cancelled", "failed")])
    func refusedActionsAreNotShownAsFailed(kind: String, outcome: String) throws {
        let url = try write([
            #"{"type":"assistant","uuid":"a","message":{"content":[{"type":"tool_use","id":"t1","name":"Write","input":{}}]}}"#,
            #"{"type":"user","uuid":"b","toolDenialKind":"\#(kind)","message":{"content":[{"type":"tool_result","tool_use_id":"t1","is_error":true,"content":"No"}]}}"#,
            assistant("ok"),
        ])
        #expect(all(url, minimum: 80, chunk: 1000) == ["azione:Write:\(outcome)", "claude:ok"])
    }

    @Test(arguments: [("completed", ToolCall.Outcome.succeeded), ("killed", .interrupted), (nil, .interrupted)] as [(String?, ToolCall.Outcome)],
          [("Agent", #"{"status":"async_launched"}"#), ("Bash", #"{"backgroundTaskId":"k"}"#)])
    func backgroundTasksShowHowTheyEnded(end: (status: String?, outcome: ToolCall.Outcome), action: (name: String, result: String)) throws {
        let url = try write([
            #"{"type":"assistant","uuid":"a","message":{"content":[{"type":"tool_use","id":"t1","name":"\#(action.name)","input":{}}]}}"#,
            #"{"type":"user","uuid":"b","toolUseResult":\#(action.result),"message":{"content":[{"type":"tool_result","tool_use_id":"t1","content":"ok"}]}}"#,
        ] + (end.status.map { [#"{"type":"queue-operation","operation":"enqueue","content":"<task-notification>\n<tool-use-id>t1</tool-use-id>\n<status>\#($0)</status>"}"#] } ?? []))
        let items = try #require(TranscriptReader(url: url)).previousPage().items
        guard case .tool(let call)? = items.first?.content else { Issue.record("no action"); return }
        #expect(call.shownOutcome == end.outcome)
    }

    @Test func findsAndReadsTheConversationOfAnAgent() throws {
        let session = temporaryFolder().appendingPathComponent("s.jsonl")
        let folder = session.deletingPathExtension().appendingPathComponent("subagents")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        for (name, id) in [("agent-1", "t1"), ("agent-2", "t2")] {
            try Data(#"{"toolUseId":"\#(id)"}"#.utf8).write(to: folder.appendingPathComponent("\(name).meta.json"))
            try Data(#"{"type":"assistant","uuid":"x","isSidechain":true,"message":{"content":[{"type":"tool_use","id":"h","name":"SubagentHandback","input":{"message":"rapporto di \#(name)"}}]}}"#.utf8)
                .write(to: folder.appendingPathComponent("\(name).jsonl"))
        }
        let url = try #require(TranscriptReader.agentURL(startedBy: "t2", session: session))
        #expect(TranscriptReader(url: url, isAgent: true)?.previousPage().items.map(\.summary) == ["claude:rapporto di agent-2"])
        #expect(TranscriptReader.agentURL(startedBy: "t3", session: session) == nil)
    }

    @Test func ignoresWhatIsAddedLater() throws {
        let url = try write([user("uno")])
        let r = TranscriptReader(url: url)!
        let h = try FileHandle(forWritingTo: url)
        try h.seekToEnd(); try h.write(contentsOf: Data((user("dopo") + "\n").utf8)); try h.close()
        #expect(r.previousPage().items.map(\.summary) == ["utente:uno"])
    }

    @Test func opensHugeFilesQuickly() throws {
        let url = temporaryFolder().appendingPathComponent("grande.jsonl")
        defer { try? FileManager.default.removeItem(at: url) }
        FileManager.default.createFile(atPath: url.path, contents: nil)
        let h = try FileHandle(forWritingTo: url)
        let block = Data((#"{"type":"attachment","x":""# + String(repeating: "a", count: 1 << 20) + "\"}\n").utf8)
        for _ in 0..<200 { try h.write(contentsOf: block) }
        for i in 0..<500 { try h.write(contentsOf: Data((user("m\(i)") + "\n").utf8)) }
        try h.close()
        let start = ContinuousClock.now
        let page = TranscriptReader(url: url)!.previousPage()
        #expect(page.items.last?.summary == "utente:m499" && page.hasMore && page.items.count >= 80)
        #expect(ContinuousClock.now - start < .milliseconds(500))
    }

    /// The saved conversation of the fixture, oldest first.
    private func fixtureItems() throws -> [ChatItem] {
        let url = Bundle.module.resourceURL!.appendingPathComponent("Fixtures/cronologia-comandi.jsonl")
        let r = try #require(TranscriptReader(url: url))
        var items: [ChatItem] = [], more = true
        while more { let p = r.previousPage(minimum: 1000, chunk: 1 << 20); items = p.items + items; more = p.hasMore }
        return items
    }

    @Test func typedCommandsComeBackAsTheUsersText() throws {
        let texts = try fixtureItems().map(\.summary)
        #expect(texts.contains("utente:/compact keep tests") && texts.contains("utente:/riassumi docs/note.md"))
    }

    @Test func localOutputAndExpandedSkillStayHidden() throws {
        let texts = try fixtureItems().map(\.summary)
        #expect(!texts.contains { $0.contains("local-command") || $0.contains("Base directory") })
        #expect(texts.filter { $0.hasPrefix("utente:") }.count == 3)
    }

    @Test func compactionIsShownButItsSummaryIsNot() throws {
        let texts = try fixtureItems().map(\.summary)
        #expect(texts.contains("avviso:compaction"))
        #expect(!texts.contains { $0.contains("This session is being continued") })
    }

    @Test func savedChangeKeepsItsDiff() throws {
        let calls: [ToolCall] = try fixtureItems().compactMap { if case .tool(let call) = $0.content { call } else { nil } }
        let call = try #require(calls.first)
        let diff = try #require(call.diff)
        #expect(call.name == "Edit" && diff.source == .applied)
        #expect(diff.added == 1 && diff.removed == 1)
        #expect(diff.hunks.flatMap(\.lines).first { $0.kind == .added }?.text == "  return `Ciao, ${nome}!`;")
    }
}
