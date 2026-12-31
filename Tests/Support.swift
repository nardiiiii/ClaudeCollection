import Foundation
@testable import ClaudeCollection

func fixtureLines(_ name: String) throws -> [Data] {
    let url = Bundle.module.resourceURL!.appendingPathComponent("Fixtures/\(name).jsonl")
    return try Data(contentsOf: url).split(separator: UInt8(ascii: "\n")).map { Data($0) }
}

func fixture(_ name: String) throws -> [ClaudeEvent] {
    try fixtureLines(name).flatMap(ClaudeProtocol.decode(line:))
}

extension ClaudeCommand {
    var json: JSONObject { (try? JSONSerialization.jsonObject(with: line)) as? JSONObject ?? [:] }
    var requestSubtype: String? { (json["request"] as? JSONObject)?["subtype"] as? String }
}

@MainActor
final class FakeTransport: ClaudeTransport {
    var sent: [ClaudeCommand] = []
    /// Questions about limits and context: kept apart, because they are not part of the conversation.
    var asked: [(question: ClaudeQuestion, id: String)] = []
    var isClosed = false
    let onEvents: ([ClaudeEvent]) -> Void
    let onExit: (ProcessExit) -> Void
    init(onEvents: @escaping ([ClaudeEvent]) -> Void, onExit: @escaping (ProcessExit) -> Void) {
        self.onEvents = onEvents
        self.onExit = onExit
    }
    func send(_ command: ClaudeCommand) {
        if case .ask(let question, let id) = command { asked.append((question, id)) } else { sent.append(command) }
    }
    func close() { isClosed = true }
    func exit(_ status: Int32 = 0, _ text: String = "") { onExit(ProcessExit(status: status, errorOutput: text)) }

    var messages: [String] {
        sent.compactMap { if case .message(let t, _) = $0 { t } else { nil } }
    }
    var modelChanges: [(model: String, id: String)] {
        sent.compactMap { if case .setModel(let m, let id) = $0 { (m, id) } else { nil } }
    }
    func becomeReady(mode: String = "default") { onEvents([.ready(mode: mode, version: "2.1.358")]) }
}

@MainActor
final class FakeTerminal: TerminalSession {
    var isWorking = false
    var isWaiting = false
    var isTerminated = false
    let onChange: () -> Void
    let onExit: () -> Void
    init(onChange: @escaping () -> Void, onExit: @escaping () -> Void) { self.onChange = onChange; self.onExit = onExit }
    func terminate() { isTerminated = true }
}

/// Records what a chat starts, instead of starting it.
@MainActor
final class FakeWorld {
    var transports: [FakeTransport] = []
    var terminals: [FakeTerminal] = []
    var starts: [(arguments: [String], mode: PermissionMode?, model: String?)] = []
    /// Options that the last chat received.
    var extra: [String] = []
    var transcript: URL?
    var terminalFails = false

    var backend: ChatBackend {
        ChatBackend(
            start: { start, mode, model, onEvents, onExit in
                self.starts.append((start.arguments, mode, model))
                let t = FakeTransport(onEvents: onEvents, onExit: onExit)
                self.transports.append(t)
                return t
            },
            openTerminal: { start, mode, model, onChange, onExit in
                self.starts.append((start.arguments, mode, model))
                let t = FakeTerminal(onChange: onChange, onExit: onExit)
                self.terminals.append(t)
                if self.terminalFails { onExit() }
                return t
            },
            transcript: { self.transcript })
    }

    func chat(id: String = "c1", path: String = "/tmp") -> LiveChat { LiveChat(id: id, projectPath: path, backend: backend) }

    /// A chat with a running process, ready for messages.
    func readyChat(mode: String = "default") -> (LiveChat, FakeTransport) {
        let c = chat()
        c.prepare()
        transports.last!.becomeReady(mode: mode)
        return (c, transports.last!)
    }
}

/// A path as suite name keeps the file out of ~/Library/Preferences.
func temporaryDefaults() -> UserDefaults {
    UserDefaults(suiteName: temporaryFolder().appendingPathComponent("defaults").path)!
}

func temporaryFolder() -> URL {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent("claudeprojects-tests-\(UUID().uuidString)")
    try! FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    return url
}

/// Waits for work done in other tasks, at most 2 seconds.
@MainActor
func eventually(_ condition: () -> Bool) async -> Bool {
    for _ in 0..<200 where !condition() { try? await Task.sleep(for: .milliseconds(10)) }
    return condition()
}

extension ChatItem {
    var summary: String {
        switch content {
        case .user(let t, _): "utente:\(t)"
        case .assistant(let t, let s): s ? "claude…:\(t)" : "claude:\(t)"
        case .thinking(let t): "ragionamento:\(t)"
        case .tool(let t): "azione:\(t.name):\(t.outcome)"
        case .notice(let n): "avviso:\(n.kind)"
        }
    }
}

/// Stands for Claude where only its presence matters.
#if os(Windows)
let existingProgram = #"C:\Windows\System32\cmd.exe"#
#else
let existingProgram = "/bin/echo"
#endif
