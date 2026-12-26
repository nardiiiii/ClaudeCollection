import CPlatform
import Foundation

/// The program behind the Windows app: one JSON object per line on stdin and stdout, see
/// specs/003-windows-port/contracts/engine.md. It ends, with every process it started, when stdin closes.
public enum EngineMain {
    static let version = "1"

    @MainActor private static var engine: Engine?
    private static let output = DispatchQueue(label: "engine.output")

    public static func run() -> Never {
        cc_ignore_hangups()
        cc_adopt_orphans()
        ImageStore.empty() // here and not in `Engine`: the tests create several
        MainActor.assumeIsolated { engine = Engine(send: write) }
        Thread(block: read).start()
        // The run loop returns at once when it has nothing to wait for.
        let hold = Timer(timeInterval: 3600, repeats: true) { _ in }
        RunLoop.main.add(hold, forMode: .default)
        while true { RunLoop.main.run(mode: .default, before: .distantFuture) }
    }

    private static func write(_ message: JSONObject) {
        guard var line = try? JSONSerialization.data(withJSONObject: message) else {
            FileHandle.standardError.write(Data("messaggio non scrivibile: \(message["event"] ?? message["id"] ?? "")\n".utf8))
            return
        }
        line.append(UInt8(ascii: "\n"))
        output.async { [line] in _ = line.withUnsafeBytes { cc_write(cc_standard_output(), $0.baseAddress, $0.count) } }
    }

    private static func read() {
        let lines = LineBuffer()
        var buffer = [UInt8](repeating: 0, count: 65_536)
        while true {
            let n = cc_read(cc_standard_input(), &buffer, buffer.count)
            if n <= 0 { break }
            for line in lines.append(Data(buffer[0..<Int(n)])) {
                DispatchQueue.main.async { MainActor.assumeIsolated { engine?.receive(line) } }
            }
        }
        DispatchQueue.main.async { MainActor.assumeIsolated { engine?.shutDown(then: finish) } }
        // Even if a chat does not end, or the main thread is stuck.
        Thread.sleep(forTimeInterval: 5)
        finish()
    }

    private static func finish() {
        output.sync {}
        cc_kill_descendants()
        exit(0)
    }
}
