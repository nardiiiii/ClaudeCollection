import Foundation
import Testing
@testable import ClaudeCollection

/// The formats come from the real Git, so that a mistake about them cannot hide in a made-up sample.
@Suite struct GitParserTests {
    private func open(_ repo: TemporaryRepository) async throws -> GitCommand {
        try await GitCommand.open(repo.path, binary: gitBinary).git
    }
    private func status(_ repo: TemporaryRepository) async throws -> GitStatus {
        GitParser.status(try await open(repo).run(["status", "--porcelain=v2", "-z", "--branch", "--untracked-files=all"]))
    }
    private func patch(_ repo: TemporaryRepository, _ path: String, kind: FileDiff.Kind = .updated) async throws -> GitPatch {
        GitParser.patch(try await open(repo).run(["diff"] + GitCommand.diffOptions + ["--unified=3", "--", path]), path: path, kind: kind)
    }

    @Test func aFileWithBothKindsOfChangesIsInTwoGroups() async throws {
        let repo = try TemporaryRepository()
        try repo.write("a\n", to: "a.txt")
        try repo.commit("uno")
        try repo.write("a\nb\n", to: "a.txt")
        try repo.git("add", "-A")
        try repo.write("a\nb\nc\n", to: "a.txt")
        let status = try await status(repo)
        #expect(status.changes.map(\.group) == [.staged, .unstaged])
        #expect(status.fileCount == 1)
    }

    @Test func unusualNamesAndRenamesKeepTheirPaths() async throws {
        #if os(Windows)
        let name = "nuovo [nome].txt" // the others are not allowed there
        #else
        let name = "nuovo\nnome\t*.txt"
        #endif
        let repo = try TemporaryRepository()
        try repo.write("contenuto\nabbastanza\nlungo\n", to: "vecchio nome è.txt")
        try repo.commit("uno")
        try repo.git("mv", "vecchio nome è.txt", name)
        try repo.write("x", to: "cartella/altro file.txt")
        let changes = try await status(repo).changes
        #expect(changes.map(\.path) == [name, "cartella/altro file.txt"])
        #expect(changes.map(\.kind) == [.renamed, .added])
        #expect(changes[0].oldPath?.precomposedStringWithCanonicalMapping == "vecchio nome è.txt")
        let counts = GitParser.counts(try await open(repo).run(["diff", "--cached", "--numstat", "-z", "-M"]))
        #expect(counts == [name: .counted(added: 0, removed: 0)])
    }

    @Test func aConflictIsOnlyInItsGroup() async throws {
        let repo = try TemporaryRepository()
        try repo.write("a\n", to: "a.txt")
        try repo.commit("base")
        try repo.git("switch", "-q", "-c", "ramo")
        try repo.write("b\n", to: "a.txt")
        try repo.commit("b")
        try repo.git("switch", "-q", "main")
        try repo.write("c\n", to: "a.txt")
        try repo.commit("c")
        try repo.git("merge", "ramo")
        #expect(try await status(repo).changes == [GitChange(group: .conflicted, path: "a.txt", kind: .conflicted)])
    }

    @Test func aPatchKeepsEveryLineAsItIs() async throws {
        let repo = try TemporaryRepository()
        // Lines that look like the syntax of a patch, an accent alone at the start, and no newline at the end.
        try repo.write("-- uno\n\u{301}due\n@@ tre\nquattro", to: "a.sql")
        try repo.commit("uno")
        try repo.write("++ uno\n\u{301}due\n@@ tre\ncinque\n", to: "a.sql")
        guard case .diff(let diff) = try await patch(repo, "a.sql") else { Issue.record("no diff"); return }
        #expect(diff.hunks.flatMap(\.lines).map(\.text) == ["-- uno", "++ uno", "\u{301}due", "@@ tre", "quattro", "cinque"])
        #expect(diff.hunks.flatMap(\.lines).map(\.kind) == [.removed, .added, .context, .context, .removed, .added])
    }

    @Test func changesWithoutLinesAreToldApart() async throws {
        let repo = try TemporaryRepository()
        try repo.write("a\n", to: "permessi.sh")
        try repo.write("a\0b", to: "binario")
        try repo.write("a\nb\n", to: "eliminato")
        try repo.commit("uno")
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: repo.path + "/permessi.sh")
        try repo.write("a\0c", to: "binario")
        try FileManager.default.removeItem(atPath: repo.path + "/eliminato")
        #if !os(Windows) // which has no such permissions
        #expect(try await patch(repo, "permessi.sh") == .permissions)
        #endif
        #expect(try await patch(repo, "assente") == .nothing)
        if case .diff(let diff) = try await patch(repo, "binario") { #expect(diff.unavailable == .binary) } else { Issue.record("binario") }
        if case .diff(let diff) = try await patch(repo, "eliminato", kind: .deleted) { #expect(diff.kind == .deleted && diff.removed == 2) } else { Issue.record("eliminato") }
    }

    @Test func aMergeShowsItsParentsAndTheChangesItBrought() async throws {
        let repo = try TemporaryRepository()
        try repo.write("a\n", to: "a.txt")
        try repo.commit("base")
        try repo.git("switch", "-q", "-c", "ramo")
        try repo.write("b\nb\n", to: "b.txt")
        try repo.commit("ramo")
        try repo.git("switch", "-q", "main")
        try repo.write("c\n", to: "c.txt")
        try repo.commit("main")
        try repo.git("merge", "-q", "-m", "Unione\n\nCon dettagli", "ramo")
        let git = try await open(repo)
        let detail = GitParser.detail(try await git.run(["show", "-s", "-z", "--format=%H%x1f%P%x1f%an%x1f%ae%x1f%ct%x1f%B", "HEAD"]),
                                      files: try await git.run(["show"] + GitCommand.diffOptions + ["--first-parent", "--format=", "--raw", "--numstat", "-z", "HEAD"]))
        #expect(detail?.message == "Unione\n\nCon dettagli")
        #expect(detail?.parents.count == 2)
        #expect(detail?.files == [GitChange(path: "b.txt", kind: .added, lines: .counted(added: 2, removed: 0))])
    }
}
