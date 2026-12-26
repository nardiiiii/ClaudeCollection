import Foundation

struct ProcessExit {
    let status: Int32
    let errorOutput: String
}

/// What a chat needs from Claude; tests replace it with a scripted one.
@MainActor
protocol ClaudeTransport: AnyObject {
    func send(_ command: ClaudeCommand)
    /// Ends the conversation process. `onExit` still follows.
    func close()
}

#if ENGINE
/// The same as the one below, where Foundation's `Process` cannot end what Claude leaves running.
@MainActor
final class ClaudeProcess: ClaudeTransport {
    private let child: ChildProcess

    init(installation: ClaudeInstallation, arguments: [String], directory: String,
         onEvents: @escaping @MainActor ([ClaudeEvent]) -> Void,
         onExit: @escaping @MainActor (ProcessExit) -> Void) throws {
        let lines = LineBuffer(), errorText = LineBuffer()
        child = try ChildProcess(program: installation.binary, arguments: arguments, environment: installation.environment, directory: directory,
            onOutput: { data in
                let events = lines.append(data).flatMap(ClaudeProtocol.decode(line:))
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
#else
/// One `claude -p` process. Reading and writing happen off the main thread, callbacks arrive on it in order.
@MainActor
final class ClaudeProcess: ClaudeTransport {
    private let process = Process()
    private let input = Pipe()
    private let writer = DispatchQueue(label: "claude.stdin")

    init(installation: ClaudeInstallation, arguments: [String], directory: String,
         onEvents: @escaping @MainActor ([ClaudeEvent]) -> Void,
         onExit: @escaping @MainActor (ProcessExit) -> Void) throws {
        let output = Pipe(), errors = Pipe()
        process.executableURL = URL(fileURLWithPath: installation.binary)
        process.arguments = arguments
        process.environment = installation.environment
        process.currentDirectoryURL = URL(fileURLWithPath: directory)
        process.standardInput = input
        process.standardOutput = output
        process.standardError = errors
        // A copy of this descriptor in another child would keep Claude's stdin open after `close()`.
        let fd = input.fileHandleForWriting.fileDescriptor
        _ = fcntl(fd, F_SETFD, FD_CLOEXEC)
        _ = fcntl(fd, F_SETNOSIGPIPE, 1) // writing to a dead process must not kill the app

        let drained = DispatchGroup()
        drained.enter()
        let lines = LineBuffer()
        output.fileHandleForReading.readabilityHandler = { h in
            let data = h.availableData
            if data.isEmpty { h.readabilityHandler = nil; drained.leave(); return }
            let events = lines.append(data).flatMap(ClaudeProtocol.decode(line:))
            if !events.isEmpty { DispatchQueue.main.async { MainActor.assumeIsolated { onEvents(events) } } }
        }
        drained.enter()
        let errorText = LineBuffer()
        errors.fileHandleForReading.readabilityHandler = { h in
            let data = h.availableData
            if data.isEmpty { h.readabilityHandler = nil; drained.leave(); return }
            errorText.keepTail(data)
        }
        process.terminationHandler = { p in
            // Something Claude left running may hold the pipes open: don't wait for it forever.
            _ = drained.wait(timeout: .now() + 1)
            let exit = ProcessExit(status: p.terminationStatus, errorOutput: errorText.text)
            DispatchQueue.main.async { MainActor.assumeIsolated { onExit(exit) } }
        }
        try process.run()
    }

    func send(_ command: ClaudeCommand) {
        let handle = input.fileHandleForWriting, line = command.line
        writer.async { try? handle.write(contentsOf: line) }
    }

    /// On its own, closing stdin lets Claude finish the current turn: the interrupt stops it first.
    func close() {
        send(.interrupt)
        let handle = input.fileHandleForWriting, p = process
        writer.async { try? handle.close() }
        DispatchQueue.global().asyncAfter(deadline: .now() + 2) { if p.isRunning { p.terminate() } }
        DispatchQueue.global().asyncAfter(deadline: .now() + 4) { if p.isRunning { kill(p.processIdentifier, SIGKILL) } }
    }
}
#endif

/// Splits a byte stream into lines. Each instance is only used by one pipe's serial handler.
final class LineBuffer: @unchecked Sendable {
    private var pending = Data()
    private var scanned = 0
    private let lock = NSLock()

    func append(_ data: Data) -> [Data] {
        lock.withLock {
            pending.append(data)
            var lines: [Data] = [], start = pending.startIndex
            // Bytes already searched are skipped, or one huge line would be scanned again at every chunk.
            while let nl = pending[max(start, pending.startIndex + scanned)...].firstIndex(of: UInt8(ascii: "\n")) {
                if nl > start { lines.append(Data(pending[start..<nl])) }
                start = nl + 1
                scanned = start - pending.startIndex
            }
            if start > pending.startIndex { pending = Data(pending[start...]) }
            scanned = pending.count
            return lines
        }
    }

    func keepTail(_ data: Data, limit: Int = 4096) {
        lock.withLock { pending = Data((pending + data).suffix(limit)) }
    }

    var text: String {
        lock.withLock { String(decoding: pending, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines) }
    }
}
