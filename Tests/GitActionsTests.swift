import Foundation
import Testing
@testable import ClaudeCollection

@Suite(.timeLimit(.minutes(1))) @MainActor struct GitActionsTests {
    private func open(_ repo: TemporaryRepository) async throws -> GitStore {
        // The commands of the app do not go through the helper, which passes the author by itself.
        try repo.git("config", "user.name", "T")
        try repo.git("config", "user.email", "t@example.com")
        try repo.git("config", "commit.gpgsign", "false")
        let git = GitStore(defaults: UserDefaults(suiteName: "git-\(UUID().uuidString)")!)
        git.show(repo.path)
        try await waitUntil { git.isHistoryLoaded }
        return git
    }

    /// As the interface does: the defaults of the form, changed by `values`.
    @discardableResult
    private func run(_ action: GitAction, in git: GitStore, _ values: [String: String] = [:]) async throws -> GitOutcome {
        switch try await git.begin(action) {
        case .done(let outcome): return outcome
        case .form(let form):
            let own = Dictionary(uniqueKeysWithValues: form.fields.map { ($0.id, $0.value) })
            return try await git.perform(action, values: own.merging(values) { $1 }, head: form.head)
        }
    }

    private func kinds(_ items: [GitMenuItem]) -> [GitAction.Kind] {
        items.flatMap { item -> [GitAction.Kind] in
            switch item.content {
            case .action(let action): [action.kind]
            case .submenu(let items): kinds(items)
            case .divider: []
            }
        }
    }

    /// Claude may commit while the form is on screen: a reset would throw away work the user has not seen.
    @Test func anActionOnTheCurrentBranchStopsIfItMovedInTheMeantime() async throws {
        let repo = try TemporaryRepository()
        try repo.commit("uno")
        try repo.commit("due")
        let git = try await open(repo)
        let action = GitAction(kind: .reset, commit: try repo.git("rev-parse", "HEAD~1"))
        guard case .form(let form) = try await git.begin(action) else { Issue.record("nessuna domanda"); return }
        try repo.commit("di Claude")
        let latest = try repo.git("rev-parse", "HEAD")
        await #expect(throws: GitError.self) { try await git.perform(action, values: ["mode": "hard"], head: form.head) }
        #expect(try repo.git("rev-parse", "HEAD") == latest)
    }

    /// Stashes are numbered from the latest: with a new one the same number means other work.
    @Test func aStashIsFoundByItsCommitAndNotByItsNumber() async throws {
        let repo = try TemporaryRepository()
        try repo.write("a", to: "a.txt")
        try repo.commit("uno")
        try repo.write("vecchio", to: "a.txt")
        try repo.git("stash")
        let git = try await open(repo)
        let old = try #require(git.history.first { $0.isStash }).id
        try repo.write("nuovo", to: "a.txt")
        try repo.git("stash")
        try await run(GitAction(kind: .dropStash, commit: old), in: git)
        #expect(try repo.git("stash", "list").split(separator: "\n").count == 1)
        #expect(try repo.git("show", "stash@{0}:a.txt") == "nuovo")
    }

    /// The files Git did not know are in a commit apart: without it a stash could look empty.
    @Test func aStashShowsItsNewFilesToo() async throws {
        let repo = try TemporaryRepository()
        try repo.commit("uno")
        try repo.write("contenuto\n", to: "nuovo.txt")
        let git = try await open(repo)
        try await run(GitAction(kind: .stashChanges), in: git)
        try await waitUntil { git.history.first?.isStash == true }
        git.selectedCommit = git.history[0].id
        try await waitUntil { if case .diff = git.fileContent { true } else { false } }
        #expect(git.commit?.files.map(\.path) == ["nuovo.txt"])
    }

    @Test func aMergeWithConflictsCanBeInterrupted() async throws {
        let repo = try TemporaryRepository()
        try repo.write("a", to: "a.txt")
        try repo.commit("uno")
        try repo.git("switch", "-q", "-c", "ramo")
        try repo.write("b", to: "a.txt")
        try repo.commit("ramo")
        try repo.git("switch", "-q", "main")
        try repo.write("c", to: "a.txt")
        try repo.commit("main")
        let git = try await open(repo)
        let error = await #expect(throws: GitError.self) { try await run(GitAction(kind: .merge, reference: "branch/ramo"), in: git) }
        #expect(error?.explanation.contains("conflitti") == true)
        try await waitUntil { git.status?.operation == .merge }
        #expect(kinds(git.operationMenu) == [.continueOperation, .abortOperation])
        try await run(GitAction(kind: .abortOperation), in: git)
        try await waitUntil { git.status?.operation == nil && git.status?.changes.isEmpty == true }
    }

    /// Dropping across a merge would flatten it.
    @Test func onlyACommitOnAStraightLineCanBeDropped() async throws {
        let repo = try TemporaryRepository()
        try repo.write("a", to: "a.txt")
        try repo.commit("base")
        try repo.git("switch", "-q", "-c", "ramo")
        try repo.commit("sul ramo")
        try repo.git("switch", "-q", "main")
        try repo.git("merge", "-q", "--no-ff", "-m", "unione", "ramo")
        for name in ["b", "c"] {
            try repo.write(name, to: name + ".txt")
            try repo.commit(name)
        }
        let git = try await open(repo)
        func canDrop(_ subject: String) -> Bool { git.history.first { $0.commit.subject == subject }.map { kinds(git.menu(ofStep: $0.id)).contains(.drop) } ?? false }
        #expect(canDrop("b") && canDrop("c"))
        #expect(!canDrop("unione") && !canDrop("sul ramo") && !canDrop("base"))
        try await run(GitAction(kind: .drop, commit: try repo.git("rev-parse", "HEAD~1")), in: git)
        #expect(try repo.git("log", "--first-parent", "--format=%s") .split(separator: "\n") == ["c", "unione", "base"])
    }

    /// A tag from a remote can have any name, also one that Git would read as an option.
    @Test func aNameThatLooksLikeAnOptionIsNotOne() async throws {
        let repo = try TemporaryRepository()
        try repo.commit("uno")
        try repo.git("update-ref", "refs/tags/--list", "HEAD")
        let git = try await open(repo)
        await #expect(throws: GitError.self) { try await run(GitAction(kind: .createBranch, commit: git.history[0].id), in: git, ["name": "--force"]) }
        try await run(GitAction(kind: .deleteTag, reference: "tag/--list"), in: git)
        #expect(try repo.git("for-each-ref", "refs/tags").isEmpty)
    }

    @Test func deletingABranchOnTheRemoteAlsoWorksWhenItIsAlreadyGone() async throws {
        let repo = try TemporaryRepository()
        let server = repo.path + "/.git/server"
        try repo.git("init", "-q", "--bare", "-b", "main", server)
        try repo.git("remote", "add", "origin", server)
        try repo.commit("uno")
        try repo.git("branch", "ramo")
        try repo.git("push", "-q", "origin", "main", "ramo")
        try repo.git("--git-dir", server, "branch", "-D", "ramo")
        let git = try await open(repo)
        try await run(GitAction(kind: .deleteRemoteBranch, reference: "remoteBranch/origin/ramo"), in: git)
        #expect(try repo.git("branch", "-r", "--format=%(refname:short)") == "origin/main")
    }

    /// A chosen branch must not bring the others, and the changes cannot hang from a commit that is not shown.
    @Test func theFilterShowsOnlyTheChosenBranches() async throws {
        let repo = try TemporaryRepository()
        try repo.commit("uno")
        try repo.git("branch", "ramo")
        try repo.commit("due")
        try repo.write("a", to: "a.txt")
        let git = try await open(repo)
        git.setFilter(["branch/ramo"])
        try await waitUntil { git.history.map(\.commit.subject) == ["uno"] }
        try repo.git("branch", "-D", "ramo")
        git.refresh()
        try await waitUntil { git.branchFilter.isEmpty && git.history.count == 3 }
    }

    @Test func aComparisonGoesFromTheOlderCommitToTheNewer() async throws {
        let repo = try TemporaryRepository()
        for name in ["a", "b", "c"] {
            try repo.write(name, to: name + ".txt")
            try repo.commit(name)
        }
        let git = try await open(repo)
        let ids = git.history.map(\.id)
        git.selectedCommit = ids[2]
        git.compare(ids[0], with: ids[2])
        try await waitUntil { git.commit?.comparedWith == ids[2] }
        #expect(git.commit?.files.map(\.path) == ["b.txt", "c.txt"])
        #expect(git.commit?.files.allSatisfy { $0.kind == .added } == true)
        git.selectedCommit = ids[1]
        try await waitUntil { git.commit?.id == ids[1] }
        #expect(git.commit?.comparedWith == nil)
    }

    // MARK: Site

    @Test(arguments: [
        ("git@github.com:o/r.git", "https://github.com/o/r"), ("ssh://git@github.com:22/o/r", "https://github.com/o/r"),
        ("https://nome:segreto@gitlab.com/g/s/r.git", "https://gitlab.com/g/s/r"), ("http://gitlab.azienda.it:8080/o/r/", "http://gitlab.azienda.it:8080/o/r"),
        ("/Users/x/r.git", nil), ("C:\\progetti\\r", nil), ("file:///tmp/r", nil), ("lavoro:o/r", nil), ("ext::sh -c x.y", nil),
    ] as [(String, String?)])
    func aRemoteBecomesAPageWithoutPasswords(remote: String, page: String?) { #expect(GitSite(remote: remote)?.base == page) }

    @Test func aPullRequestKeepsTheNamesOfTheBranches() throws {
        let fork = try #require(GitSite(remote: "git@github.com:io/r.git")), original = try #require(GitSite(remote: "https://github.com/loro/r"))
        #expect(fork.pullRequest(from: "fix/#1", to: "main", of: original) == "https://github.com/loro/r/compare/main...io:fix/%231?expand=1")
        #expect(fork.pullRequest(from: "a", to: "main", of: fork) == "https://github.com/io/r/compare/main...a?expand=1")
    }

    @Test func issuesOpenOnlyPagesOfTheWeb() {
        let site = GitSite(remote: "git@github.com:o/r.git")
        #expect(GitSite.issues(in: "Corregge #12 e #12, vedi #3", links: GitLinks(), site: site).map(\.url) == ["https://github.com/o/r/issues/12", "https://github.com/o/r/issues/3"])
        let own = GitLinks(issuePattern: "ABC-(\\d+)", issueURL: "https://issue.it/$1")
        #expect(GitSite.issues(in: "ABC-7: testo", links: own, site: nil).map(\.url) == ["https://issue.it/7"])
        #expect(GitSite.issues(in: "ABC-7", links: GitLinks(issuePattern: "ABC-(\\d+)", issueURL: "file:///$1"), site: nil).isEmpty)
    }
}
