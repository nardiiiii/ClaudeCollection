import CPlatform
import Foundation

/// Phase 1 of specs/003-windows-port: does the shared logic work outside the Mac?
@MainActor
public enum Spike {
    private static let help = """
    spike processi               avvio e chiusura dei processi, senza Claude
    spike claude                 dialogo con Claude e cronologie; usa l'abbonamento (modello Haiku)
    spike chiusura               chiusura con un comando di Claude in background; usa l'abbonamento
    spike wsl <distribuzione> <programma Linux> [claude]
                                 comunicazione con WSL; con "claude" ripete lì le prove che usano l'abbonamento
    """

    public static func run(_ arguments: [String]) async -> Int32 {
        cc_ignore_hangups()
        switch arguments.first {
        case "processi": return await report("Processi") { await processes($0) }
        case "claude": return await report("Claude") { await Conversation.run($0) }
        case "chiusura": return await report("Chiusura") { await cleanup($0) }
        case "wsl" where arguments.count >= 3:
            return await report("WSL") { await Wsl.run($0, distribution: arguments[1], engine: arguments[2], withClaude: arguments.contains("claude")) }
        // Used by the commands above.
        case "eco": return echo()
        case "tieni" where arguments.count == 2: return await holdFake(marker: arguments[1])
        case "tieni-claude" where arguments.count == 2: return await Conversation.hold(marker: arguments[1])
        case "spike-find" where arguments.count == 2:
            print(Processes.matching(arguments[1]))
            return 0
        default:
            print(help)
            return arguments.isEmpty ? 0 : 2
        }
    }

    private static func report(_ title: String, _ body: (Report) async -> Void) async -> Int32 {
        let report = Report(title)
        await body(report)
        report.note(report.failures == 0 ? "\nEsito: tutto riuscito" : "\nEsito: \(report.failures) verifiche non riuscite")
        report.save()
        return report.failures == 0 ? 0 : 1
    }

    static var program: String {
        #if os(Linux)
        if let path = try? FileManager.default.destinationOfSymbolicLink(atPath: "/proc/self/exe") { return path }
        #endif
        return Bundle.main.executablePath ?? CommandLine.arguments[0]
    }

    /// A number no other process has on its command line.
    static func marker() -> String { String(Int.random(in: 1_000_000...1_999_999)) }

    // MARK: Checks

    private static func processes(_ report: Report) async {
        await bothWays(report, "", hold: "tieni")
    }

    private static func cleanup(_ report: Report) async {
        await bothWays(report, "con Claude, ", hold: "tieni-claude")
    }

    /// At the same time: each has processes of its own. Being killed is only survivable on Windows, thanks to job objects.
    private static func bothWays(_ report: Report, _ what: String, hold: String) async {
        async let closed: Void = leftovers(report, "\(what)alla chiusura di stdin", abruptly: false, hold: hold)
        #if os(Windows)
        async let killed: Void = leftovers(report, "\(what)terminando il programma di colpo", abruptly: true, hold: hold)
        await killed
        #endif
        await closed
    }

    /// Starts a copy of this program that holds other processes, ends it and looks for what is left.
    static func leftovers(_ report: Report, _ what: String, abruptly: Bool, hold: String,
                          launch: (program: String, arguments: [String])? = nil, count: ((String) async -> Int)? = nil) async {
        let marker = marker()
        let launch = launch ?? (program, [])
        let count = count ?? { Processes.matching($0) }
        let output = LineBuffer(), errors = LineBuffer()
        do {
            let child = try ChildProcess(program: launch.program, arguments: launch.arguments + [hold, marker],
                                         environment: ProcessInfo.processInfo.environment, directory: NSTemporaryDirectory(), endsWithParent: false,
                                         onOutput: { output.keepTail($0) }, onErrors: { errors.keepTail($0) }, onExit: { _ in })
            let ready = await until(seconds: 120) { output.text.contains("pronto") || !child.isRunning }
            guard ready, child.isRunning else {
                child.kill()
                return report.check("Preparazione \(what)", false, "\(output.text) \(errors.text)")
            }
            let before = await count(marker)
            guard before > 1 else {
                child.kill()
                return report.check("Preparazione \(what)", false, "trovati solo \(before) processi da chiudere")
            }
            if abruptly { child.killAbruptly() } else { child.closeInput() }
            let start = Date.now
            var left = before
            while left > 0, Date.now.timeIntervalSince(start) < 15 {
                try? await Task.sleep(for: .milliseconds(300))
                left = await count(marker)
            }
            let seconds = Date.now.timeIntervalSince(start)
            report.check("Nessun processo rimasto \(what)", left == 0 && seconds <= 6,
                         "\(before) all'inizio, \(left) dopo \(String(format: "%.1f", seconds)) s")
        } catch { report.check("Preparazione \(what)", false, "\(error)") }
    }

    static func until(seconds: Double, _ condition: () -> Bool) async -> Bool {
        let end = Date.now + seconds
        while !condition() {
            guard Date.now < end else { return false }
            try? await Task.sleep(for: .milliseconds(50))
        }
        return true
    }

    // MARK: The other side

    /// Sends back each line it receives, until the end of the input.
    private nonisolated static func echo() -> Int32 {
        var buffer = [UInt8](repeating: 0, count: 65_536)
        while true {
            let n = cc_read(cc_standard_input(), &buffer, buffer.count)
            if n <= 0 { return 0 }
            guard cc_write(cc_standard_output(), buffer, Int(n)) == 0 else { return 1 }
        }
    }

    /// Two processes to clean up, one of which has left its parent and its group.
    private static func holdFake(marker: String) async -> Int32 {
        cc_adopt_orphans()
        #if os(Windows)
        let program = ProcessInfo.processInfo.environment["ComSpec"] ?? "C:\\Windows\\System32\\cmd.exe"
        let arguments = ["/c", "start /b ping -n \(marker) 127.0.0.1 & ping -n \(marker) 127.0.0.1"]
        #elseif os(Linux)
        let program = "/bin/sh", arguments = ["-c", "(setsid sleep \(marker) &); sleep \(marker)"]
        #else
        let program = "/bin/sh", arguments = ["-c", "(sleep \(marker) &); sleep \(marker)"]
        #endif
        do {
            let child = try ChildProcess(program: program, arguments: arguments, environment: ProcessInfo.processInfo.environment,
                                         directory: NSTemporaryDirectory(), onOutput: { _ in }, onExit: { _ in })
            try? await Task.sleep(for: .seconds(1))
            await holdUntilInputEnds()
            child.kill()
            cc_kill_descendants()
            return 0
        } catch { print("\(error)"); return 1 }
    }

    /// Says it is ready, then waits for whoever started this program to close its stdin or to disappear.
    static func holdUntilInputEnds() async {
        print("pronto")
        fflush(stdout)
        await withCheckedContinuation { (done: CheckedContinuation<Void, Never>) in
            Thread {
                var byte: UInt8 = 0
                while cc_read(cc_standard_input(), &byte, 1) > 0 {}
                done.resume()
            }.start()
        }
    }
}

enum Processes {
    /// How many processes have `marker` on their command line, except those that are looking for it.
    static func matching(_ marker: String) -> Int {
        #if os(Linux)
        let own = String(cc_current_pid())
        return ((try? FileManager.default.contentsOfDirectory(atPath: "/proc")) ?? []).filter { name in
            guard name != own, Int(name) != nil, let data = readAll("/proc/\(name)/cmdline") else { return false }
            let line = String(decoding: data, as: UTF8.self)
            return line.contains(marker) && !line.contains("spike-find")
        }.count
        #elseif os(Windows)
        // The marker travels in the environment, or PowerShell would find itself.
        let script = "@(Get-CimInstance Win32_Process | Where-Object { $_.CommandLine -and $_.CommandLine.Contains($env:SPIKE_MARKER) -and -not $_.CommandLine.Contains('spike-find') }).Count"
        var environment = ProcessInfo.processInfo.environment
        environment["SPIKE_MARKER"] = marker
        let root = environment["SystemRoot"] ?? "C:\\Windows"
        let out = output("\(root)\\System32\\WindowsPowerShell\\v1.0\\powershell.exe", ["-NoProfile", "-NonInteractive", "-Command", script], environment)
        return out.flatMap { Int($0.trimmingCharacters(in: .whitespacesAndNewlines)) } ?? -1
        #else
        let out = output("/bin/ps", ["-axww", "-o", "command="], ProcessInfo.processInfo.environment) ?? ""
        return out.split(separator: "\n").filter { $0.contains(marker) && !$0.contains("spike-find") }.count
        #endif
    }

    /// Files in /proc say they are empty: they must be read to the end.
    private static func readAll(_ path: String) -> Data? {
        guard let h = FileHandle(forReadingAtPath: path) else { return nil }
        defer { try? h.close() }
        return try? h.readToEnd()
    }

    /// Runs a program and waits for it, at most 30 seconds.
    static func output(_ program: String, _ arguments: [String], _ environment: [String: String], input: Data? = nil, timeout: Double = 30) -> String? {
        let received = LineBuffer(), done = DispatchSemaphore(value: 0)
        guard let child = try? ChildProcess(program: program, arguments: arguments, environment: environment, directory: NSTemporaryDirectory(),
                                            onOutput: { received.keepTail($0, limit: .max) }, onExit: { _ in done.signal() }) else { return nil }
        if let input { child.write(input) }
        child.closeInput()
        guard done.wait(timeout: .now() + timeout) == .success else { child.kill(); return nil }
        return received.text
    }
}
