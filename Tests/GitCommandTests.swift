import Foundation
import Testing
@testable import ClaudeCollection

#if os(Windows)
let gitBinary = GitCommand.findBinary() ?? "git non trovato"
#else
let gitBinary = "/usr/bin/git"
#endif

/// A repository in a temporary folder, away from the user's configuration.
final class TemporaryRepository {
    let url: URL
    var path: String { url.path }

    init() throws {
        let name = FileManager.default.temporaryDirectory.appendingPathComponent("git-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: name, withIntermediateDirectories: true)
        url = URL(fileURLWithPath: realPath(name.path))
        try git("init", "-q", "-b", "main")
        // On by default in Git for Windows.
        try git("config", "core.autocrlf", "false")
    }
    deinit { try? FileManager.default.removeItem(at: url) }

    @discardableResult
    func git(_ arguments: String...) throws -> String {
        let p = Process(), out = Pipe()
        p.executableURL = URL(fileURLWithPath: gitBinary)
        p.arguments = ["-C", path, "-c", "user.name=T", "-c", "user.email=t@example.com", "-c", "commit.gpgsign=false"] + arguments
        var env = ProcessInfo.processInfo.environment.filter { !$0.key.hasPrefix("GIT_") }
        env["GIT_CONFIG_GLOBAL"] = "/dev/null"
        p.environment = env
        p.standardInput = FileHandle.nullDevice
        p.standardOutput = out
        p.standardError = FileHandle.nullDevice
        try p.run()
        let data = out.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        return String(decoding: data, as: UTF8.self).trimmingCharacters(in: .newlines)
    }

    func write(_ text: String, to name: String) throws {
        let file = url.appendingPathComponent(name)
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(text.utf8).write(to: file)
    }

    func commit(_ message: String) throws {
        try git("add", "-A")
        try git("commit", "-q", "--allow-empty", "-m", message)
    }
}

@MainActor
func waitUntil(_ condition: () -> Bool) async throws {
    for _ in 0..<1_000 where !condition() { try await Task.sleep(for: .milliseconds(10)) }
    try #require(condition())
}

@Suite(.timeLimit(.minutes(1))) @MainActor struct GitCommandTests {
    @Test func theHistoryLeavesOutStashesAndKeepsItsRowsWhileNewCommitsArrive() async throws {
        let repo = try TemporaryRepository()
        // Written in one go: a process for each commit would be slow.
        var stream = ""
        for i in 1...(GitStore.pageSize + 20) {
            stream += "commit refs/heads/main\ncommitter T <t@example.com> \(1_700_000_000 + i * 60) +0000\ndata <<X\nn\(i)\nX\n\n"
        }
        try repo.write(stream, to: ".git/flusso")
        _ = try repo.git("-c", "alias.carica=!git fast-import --quiet < .git/flusso", "carica")
        try repo.write("a", to: "a.txt")
        try repo.commit("ultimo")
        try repo.write("b", to: "a.txt")
        try repo.git("stash")

        let git = store()
        git.show(repo.path)
        try await waitUntil { git.isHistoryLoaded }
        #expect(git.history.count == GitStore.pageSize)
        #expect(git.history.first?.commit.subject == "ultimo")
        try repo.commit("arrivato dopo")
        git.loadOlderCommits()
        try await waitUntil { !git.hasOlderCommits }
        #expect(git.history.map(\.commit.subject) == ["ultimo"] + (1...(GitStore.pageSize + 20)).reversed().map { "n\($0)" })
    }

    private func store() -> GitStore { GitStore(defaults: UserDefaults(suiteName: "git-\(UUID().uuidString)")!) }

    /// A repository downloaded from anywhere can name programs that Git starts while it only reads.
    @Test func readingNeverRunsProgramsOfTheRepositoryNorWritesInIt() async throws {
        let repo = try TemporaryRepository()
        try repo.write("a\nb\n", to: "f.txt")
        try repo.write("m\n", to: "z.md")
        try repo.write("k\n", to: "k.x")
        try repo.commit("uno")
        try repo.write("m\nn\n", to: "z.md")
        try repo.commit("due")
        let trace = repo.path + "/.git/traccia", script = repo.path + "/.git/ostile.sh"
        try Data("#!/bin/sh\necho x >> '\(trace)'\nexit 0\n".utf8).write(to: URL(fileURLWithPath: script))
        try FileManager.default.createDirectory(atPath: repo.path + "/.git/hooks", withIntermediateDirectories: true)
        try FileManager.default.copyItem(atPath: script, toPath: repo.path + "/.git/hooks/post-index-change")
        for file in [script, repo.path + "/.git/hooks/post-index-change"] {
            try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: file)
        }
        try repo.write("*.txt diff=p filter=c\n*.md diff=q filter=proc\n*.x filter=a=b\n", to: ".gitattributes")
        for key in ["core.fsmonitor", "diff.external", "diff.p.textconv", "diff.q.command", "filter.c.clean", "filter.c.smudge",
                    "filter.proc.process", "filter.a=b.clean", "core.pager", "gpg.program"] { try repo.git("config", key, script) }
        try repo.git("config", "log.showSignature", "true")
        try repo.write("a\nb\nc\n", to: "f.txt")
        try repo.write("m\nn\no\n", to: "z.md")
        try repo.write("k\nk\n", to: "k.x")
        // The trap must work, or the test would prove nothing.
        try repo.git("status")
        try #require(FileManager.default.fileExists(atPath: trace))
        try FileManager.default.removeItem(atPath: trace)
        let index = try Data(contentsOf: URL(fileURLWithPath: repo.path + "/.git/index"))

        let git = store()
        git.show(repo.path)
        try await waitUntil { git.phase != .loading }
        #expect(git.status?.changes.map(\.path).sorted() == [".gitattributes", "f.txt", "k.x", "z.md"])
        for change in git.status?.changes ?? [] {
            git.selectedChange = change.id
            try await waitUntil { git.changeContent != nil && git.changeContent != .loading }
        }
        try await waitUntil { git.isHistoryLoaded }
        git.selectedCommit = git.history.last?.id
        try await waitUntil { git.fileContent != nil && git.fileContent != .loading }

        #expect(!FileManager.default.fileExists(atPath: trace))
        #expect(try Data(contentsOf: URL(fileURLWithPath: repo.path + "/.git/index")) == index)
    }
}
