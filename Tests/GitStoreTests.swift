import Foundation
import Testing
@testable import ClaudeCollection

@Suite(.timeLimit(.minutes(1))) @MainActor struct GitStoreTests {
    /// The step is not a commit: it must not shift the pages, nor stay once everything is in a commit.
    @Test func uncommittedChangesAreTheFirstStepOfTheGraph() async throws {
        let repo = try TemporaryRepository()
        try repo.write("a", to: "a.txt")
        try repo.commit("uno")
        try repo.write("b", to: "a.txt")
        let git = GitStore(defaults: UserDefaults(suiteName: "git-\(UUID().uuidString)")!)
        git.show(repo.path)
        try await waitUntil { git.isHistoryLoaded }
        #expect(git.history.map(\.isUncommitted) == [true, false])
        #expect(git.history[0].graph.outgoing.map(\.to) == git.history[1].graph.incoming.map(\.from))
        #expect(git.selectedCommit == GitStore.uncommitted)
        try repo.commit("due")
        git.refresh()
        try await waitUntil { git.history.first?.commit.subject == "due" }
        #expect(git.history.map(\.commit.subject) == ["due", "uno"])
        #expect(git.selectedCommit == nil)
    }

    @Test func leavingTheOldProjectDoesNotStopTheUpdatesOfTheNewOne() async throws {
        let first = try TemporaryRepository(), second = try TemporaryRepository()
        let git = GitStore(defaults: UserDefaults(suiteName: "git-\(UUID().uuidString)")!)
        git.show(first.path)
        git.show(second.path)
        git.hide(first.path)
        try await waitUntil { git.phase == .ready }
        try second.write("a", to: "a.txt")
        git.chatFinished(in: second.path)
        try await waitUntil { git.status?.fileCount == 1 }
    }

    /// Changes come in bursts: the last one must not be lost while the one before is being read.
    @Test func aChangeDuringAReadingIsReadToo() async throws {
        let repo = try TemporaryRepository()
        let git = GitStore(defaults: UserDefaults(suiteName: "git-\(UUID().uuidString)")!)
        git.show(repo.path)
        try await waitUntil { git.phase == .ready }
        try repo.write("a", to: "a.txt")
        git.filesChanged()
        try await waitUntil { git.status?.fileCount == 1 }
        try repo.write("b", to: "b.txt")
        git.filesChanged()
        try await waitUntil { git.status?.fileCount == 2 }
    }

    @Test func aSlowAnswerAboutThePreviousProjectIsDiscarded() async throws {
        let first = try TemporaryRepository(), second = try TemporaryRepository()
        var waiting: CheckedContinuation<Void, Never>?
        var calls = 0
        let git = GitStore(defaults: UserDefaults(suiteName: "git-\(UUID().uuidString)")!, locate: {
            calls += 1
            if calls == 1 { await withCheckedContinuation { waiting = $0 } }
            return gitBinary
        })
        git.show(first.path)
        try await waitUntil { waiting != nil }
        git.show(second.path)
        try await waitUntil { git.phase == .ready }
        waiting?.resume()
        try await Task.sleep(for: .milliseconds(300))
        #expect(Paths.same(git.repository?.root ?? "", second.path))
        #expect(git.phase == .ready)
    }
}
