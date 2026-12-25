import Foundation
import Testing
@testable import ClaudeCollection

@Suite struct ChatLinksTests {
    private func withProject(_ body: (URL) throws -> Void) throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).standardizedFileURL
        try FileManager.default.createDirectory(at: folder.appendingPathComponent("Sources"), withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        try body(folder)
    }

    @Test func fileLinksAreFoundInTheProject() throws {
        try withProject { folder in
            let file = folder.appendingPathComponent("Sources/La mia app.swift"), top = folder.appendingPathComponent("App.swift")
            try Data().write(to: file)
            try Data().write(to: top)
            let name = "Sources/La%20mia%20app.swift"
            for link in [name, "\(name)#L42", "\(name):42", "\(name):42:7", folder.path + "/\(name)#L1-L3", file.absoluteString] {
                #expect(ChatLinks.target(of: try #require(URL(string: link)), project: folder.path) == .file(file), "\(link)")
            }
            #expect(ChatLinks.target(of: try #require(URL(string: "App.swift:42")), project: folder.path) == .file(top))
            #expect(ChatLinks.target(of: try #require(URL(string: "Altro.swift#L2")), project: folder.path) == .missing("Altro.swift"))
            for link in ["https://example.com/a:1", "http://localhost:3000", "mailto:a@example.com"] {
                #expect(ChatLinks.target(of: try #require(URL(string: link)), project: folder.path) == .web, "\(link)")
            }
        }
    }

    @Test func linksNeverRunPrograms() throws {
        try withProject { folder in
            let text = folder.appendingPathComponent("note.md"), script = folder.appendingPathComponent("avvia.command")
            try Data("a".utf8).write(to: text)
            try Data("a".utf8).write(to: script)
            try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: script.path)
            #expect(ChatLinks.isSafeToOpen(text))
            #expect(!ChatLinks.isSafeToOpen(script))
            #expect(!ChatLinks.isSafeToOpen(folder))
        }
    }
}
