import Foundation
#if os(Windows)
import WinSDK
#endif

/// The name the user gives to a chat. It is kept as `/rename` keeps it, a line at the end of Claude Code's own file,
/// so the terminal shows it too; the last one wins.
enum ChatTitle {
    /// On one line and of a reasonable length; nil if nothing is left.
    static func clean(_ text: String) -> String? {
        let line = text.components(separatedBy: .newlines).joined(separator: " ").trimmingCharacters(in: .whitespaces)
        return line.isEmpty ? nil : String(line.prefix(200))
    }

    static func save(_ title: String, session: String, to url: URL) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = .withoutEscapingSlashes
        func quoted(_ s: String) throws -> String { String(decoding: try encoder.encode(s), as: UTF8.self) }
        // Written by hand: Claude Code looks for lines that begin with the type.
        var line = "{\"type\":\"custom-title\",\"customTitle\":\(try quoted(title)),\"sessionId\":\(try quoted(session))}\n"
        let modified = Paths.facts(url)?.modified
        if try !endsWithNewline(url) { line = "\n" + line }
        try append(Data(line.utf8), to: url)
        // A new name is not activity: the chat keeps its place in the list.
        if let modified { try? FileManager.default.setAttributes([.modificationDate: modified], ofItemAtPath: url.path) }
    }

    private static func endsWithNewline(_ url: URL) throws -> Bool {
        let file = try FileHandle(forReadingFrom: url)
        defer { try? file.close() }
        let size = try file.seekToEnd()
        guard size > 0 else { return true }
        try file.seek(toOffset: size - 1)
        return try file.read(upToCount: 1) == Data([UInt8(ascii: "\n")])
    }

    /// Claude may be writing to the same file: the system puts these bytes at its end, whatever it is by then, and never creates it.
    private static func append(_ data: Data, to url: URL) throws {
        #if os(Windows)
        let file = Paths.native(url).withCString(encodedAs: UTF16.self) {
            CreateFileW($0, DWORD(FILE_APPEND_DATA), DWORD(FILE_SHARE_READ | FILE_SHARE_WRITE | FILE_SHARE_DELETE), nil, DWORD(OPEN_EXISTING), 0, nil)
        }
        guard let file, file != INVALID_HANDLE_VALUE else { throw CocoaError(.fileWriteNoPermission) }
        defer { CloseHandle(file) }
        var written: DWORD = 0
        let isWritten = data.withUnsafeBytes { WriteFile(file, $0.baseAddress, DWORD($0.count), &written, nil) }
        guard isWritten, Int(written) == data.count else { throw CocoaError(.fileWriteUnknown) }
        #else
        let file = open(url.path, O_WRONLY | O_APPEND | O_CLOEXEC)
        guard file >= 0 else { throw CocoaError(.fileWriteNoPermission) }
        defer { close(file) }
        guard data.withUnsafeBytes({ write(file, $0.baseAddress, $0.count) }) == data.count else { throw CocoaError(.fileWriteUnknown) }
        #endif
    }
}
