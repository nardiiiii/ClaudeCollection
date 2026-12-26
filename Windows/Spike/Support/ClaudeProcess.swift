import CPlatform
import Foundation

/// Same behavior as the app's own `ClaudeProcess`, without Foundation's `Process`.
@MainActor
final class ClaudeProcess: ClaudeTransport {
    private let child: ChildProcess
    /// For the spike's report only: type and subtype of each message, never its content.
    static var onLine: (@Sendable (Data) -> Void)?

    init(installation: ClaudeInstallation, arguments: [String], directory: String,
         onEvents: @escaping @MainActor ([ClaudeEvent]) -> Void,
         onExit: @escaping @MainActor (ProcessExit) -> Void) throws {
        let lines = LineBuffer(), errorText = LineBuffer(), observe = Self.onLine
        child = try ChildProcess(program: installation.binary, arguments: arguments, environment: installation.environment, directory: directory,
            onOutput: { data in
                let complete = lines.append(data)
                if let observe { complete.forEach(observe) }
                let events = complete.flatMap(ClaudeProtocol.decode(line:))
                if !events.isEmpty { DispatchQueue.main.async { MainActor.assumeIsolated { onEvents(events) } } }
            },
            onErrors: { errorText.keepTail($0) },
            onExit: { status in
                let exit = ProcessExit(status: status, errorOutput: errorText.text)
                DispatchQueue.main.async { MainActor.assumeIsolated { onExit(exit) } }
            })
    }

    func send(_ command: ClaudeCommand) { child.write(command.line) }

    func close() {
        send(.interrupt)
        child.closeInput()
        let child = child
        DispatchQueue.global().asyncAfter(deadline: .now() + 4) { child.kill() }
    }
}

/// The embedded terminal belongs to each app's interface.
@MainActor
final class ClaudeTerminal: TerminalSession {
    var isWorking: Bool { false }
    var isWaiting: Bool { false }
    func terminate() {}
    init(installation: ClaudeInstallation, arguments: [String], directory: String,
         onChange: @escaping @MainActor () -> Void, onExit: @escaping @MainActor () -> Void) {}
}

#if os(Windows)
let SIGKILL: Int32 = 9
func kill(_ pid: Int32, _ signal: Int32) { cc_kill_process(Int64(pid)) }
func realpath(_ path: String, _ resolved: UnsafeMutablePointer<CChar>?) -> UnsafeMutablePointer<CChar>? { cc_real_path(path) }
#endif
