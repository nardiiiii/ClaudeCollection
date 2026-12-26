import Foundation
import Testing
@testable import ClaudeCollection

@Suite struct SpikeTests {
    @Test func digestMatchesTheStandard() {
        func hex(_ text: String) -> String { SHA256.hash(data: Data(text.utf8)).map { String(format: "%02x", $0) }.joined() }
        #expect(hex("") == "e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855")
        #expect(hex("abc") == "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad")
        #expect(hex(String(repeating: "a", count: 1000)) == "41edece42d63e8d9bf515a9ba6932e1c20cbc9f5a5d134645adb5db1b9737ea3")
    }

    /// The expected forms are those of Microsoft's rules for command lines.
    @Test func windowsProgramsGetTheirArgumentsBack() {
        #expect(WindowsArguments.quote("--model") == "--model")
        #expect(WindowsArguments.quote("") == "\"\"")
        #expect(WindowsArguments.quote(#"C:\a b\"#) == #""C:\a b\\""#)
        #expect(WindowsArguments.quote(#"di "sì""#) == #""di \"sì\"""#)
        #expect(WindowsArguments.quote(#"a\"b"#) == #""a\\\"b""#)
        #expect(WindowsArguments.quote("a&calc;%PATH%") == "a&calc;%PATH%")
    }

    /// Larger than any pipe buffer, both ways.
    @Test func largeInputComesBackUnchanged() async throws {
        #if os(Windows)
        let program = ProcessInfo.processInfo.environment["SystemRoot"]! + "\\System32\\findstr.exe", arguments = ["x"]
        #else
        let program = "/bin/cat", arguments: [String] = []
        #endif
        let sent = Data((0..<2000).map { "\($0)x\(String(repeating: "àb", count: 40))" }.joined(separator: "\r\n").utf8) + Data("\r\n".utf8)
        let received = LineBuffer()
        let status = try await withCheckedThrowingContinuation { (done: CheckedContinuation<Int32, Error>) in
            do {
                let p = try ChildProcess(program: program, arguments: arguments, environment: ProcessInfo.processInfo.environment,
                                         directory: temporaryDirectory(), onOutput: { received.keepTail($0, limit: .max) },
                                         onExit: { done.resume(returning: $0) })
                p.write(sent)
                p.closeInput()
            } catch { done.resume(throwing: error) }
        }
        #expect(status == 0)
        #expect(received.text == String(decoding: sent, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines))
    }

    private func temporaryDirectory() -> String { FileManager.default.temporaryDirectory.path }
}
