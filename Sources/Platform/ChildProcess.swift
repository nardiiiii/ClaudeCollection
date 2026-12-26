#if ENGINE
import CPlatform
import Foundation

/// How Windows programs find their arguments in the single line they receive.
enum WindowsArguments {
    static func commandLine(_ program: String, _ arguments: [String]) -> String {
        // The program follows simpler rules: no escapes, and a path cannot contain quotes.
        (["\"\(program)\""] + arguments.map(quote)).joined(separator: " ")
    }

    static func quote(_ argument: String) -> String {
        if !argument.isEmpty, !argument.unicodeScalars.contains(where: { " \t\n\u{0B}\"".unicodeScalars.contains($0) }) { return argument }
        var result = "\"", backslashes = 0
        for c in argument.unicodeScalars {
            if c == "\\" { backslashes += 1; continue }
            // Backslashes are special only before quotes.
            result += String(repeating: "\\", count: c == "\"" ? backslashes * 2 + 1 : backslashes)
            backslashes = 0
            result.unicodeScalars.append(c)
        }
        return result + String(repeating: "\\", count: backslashes * 2) + "\""
    }
}

/// A program run without a shell, that ends together with everything it started.
final class ChildProcess: @unchecked Sendable {
    struct Failure: Error, CustomStringConvertible {
        let code: Int32
        var description: String { "il sistema ha risposto con l'errore \(code)" }
    }

    private let lock = NSLock()
    private var child: cc_child
    private var isOver = false
    private var isInputClosed = false
    private let writer = DispatchQueue(label: "child.stdin")
    let pid: Int64

    /// `endsWithParent` is false only to see what the child leaves behind on its own.
    /// The callbacks arrive on other threads: output in order, `onExit` once, after all the output that arrives in time.
    init(program: String, arguments: [String], environment: [String: String], directory: String, endsWithParent: Bool = true,
                onOutput: @escaping @Sendable (Data) -> Void, onErrors: @escaping @Sendable (Data) -> Void = { _ in },
                onExit: @escaping @Sendable (Int32) -> Void) throws {
        var child = cc_child()
        #if os(Windows)
        // Windows expects the names in alphabetical order, ignoring case.
        let entries = environment.filter { !$0.key.isEmpty }.sorted { $0.key.uppercased() < $1.key.uppercased() }
        var block: [CChar] = []
        for (name, value) in entries { block += "\(name)=\(value)".utf8CString }
        let code = cc_spawn_windows(&child, program, WindowsArguments.commandLine(program, arguments), block, block.count, directory, endsWithParent ? 1 : 0)
        #else
        var argv = ([program] + arguments).map { strdup($0) } + [nil]
        var envp = environment.map { strdup("\($0.key)=\($0.value)") } + [nil]
        let code = cc_spawn_posix(&child, program, &argv, &envp, directory)
        (argv + envp).forEach { free($0) }
        #endif
        guard code == 0 else { throw Failure(code: code) }
        self.child = child
        pid = child.pid

        let streams = DispatchGroup()
        Self.read(child.output, streams, onOutput)
        Self.read(child.errors, streams, onErrors)
        let waiting = child
        Thread {
            var waiting = waiting
            let status = cc_wait(&waiting)
            self.lock.withLock { self.isOver = true }
            // Something left running may hold the pipes open: don't wait for it forever.
            _ = streams.wait(timeout: .now() + 1)
            onExit(status)
            self.closeInput()
            self.writer.async { self.lock.withLock { if endsWithParent { cc_kill_tree(&self.child) }; cc_release(&self.child) } }
        }.start()
    }

    private static func read(_ handle: Int, _ group: DispatchGroup, _ receive: @escaping @Sendable (Data) -> Void) {
        group.enter()
        Thread {
            var buffer = [UInt8](repeating: 0, count: 65_536)
            while true {
                let n = cc_read(handle, &buffer, buffer.count)
                if n <= 0 { break }
                receive(Data(buffer[0..<Int(n)]))
            }
            cc_close(handle)
            group.leave()
        }.start()
    }

    func write(_ data: Data) {
        writer.async {
            guard !self.isInputClosed else { return }
            _ = data.withUnsafeBytes { cc_write(self.child.input, $0.baseAddress, $0.count) }
        }
    }

    func closeInput() {
        writer.async {
            guard !self.isInputClosed else { return }
            self.isInputClosed = true
            cc_close(self.child.input)
        }
    }

    var isRunning: Bool { lock.withLock { !isOver } }

    /// Ends it at once, with everything it started.
    func kill() { lock.withLock { if !isOver { cc_kill_tree(&child) } } }

    /// Ends only this process, without giving it the chance to clean up.
    func killAbruptly() { if isRunning { cc_kill_process(pid) } }
}

extension ChildProcess {
    /// Runs a program and collects what it prints. Nil if it does not start or does not end in time; blocks.
    static func output(_ program: String, _ arguments: [String], environment: [String: String], timeout: TimeInterval) -> (data: Data, status: Int32)? {
        final class Collected: @unchecked Sendable { var data = Data(); var status: Int32 = -1; let lock = NSLock() }
        let collected = Collected(), done = DispatchSemaphore(value: 0)
        guard let child = try? ChildProcess(program: program, arguments: arguments, environment: environment, directory: NSTemporaryDirectory(),
            onOutput: { data in collected.lock.withLock { collected.data.append(data) } },
            onExit: { status in collected.lock.withLock { collected.status = status }; done.signal() }) else { return nil }
        child.closeInput()
        guard done.wait(timeout: .now() + timeout) == .success else { child.kill(); return nil }
        return collected.lock.withLock { (collected.data, collected.status) }
    }
}
#endif
