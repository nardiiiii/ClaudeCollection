import Foundation
import Testing
@testable import ClaudeCollection

@Suite struct GitGraphTests {
    private func commit(_ id: String, _ parents: String...) -> GitCommit {
        GitCommit(id: id, parents: parents, author: "", date: .distantPast, subject: "")
    }

    /// Three branches joined at once, one of which has a merge of its own, and a separate root.
    private var commits: [GitCommit] {
        [commit("m", "a", "b", "c"), commit("a", "r"), commit("c", "d", "b"), commit("x"), commit("b", "r"), commit("d", "r"), commit("r")]
    }

    /// Follows every line down to the commit it ends in.
    private func links(_ commits: [GitCommit], _ rows: [GraphRow]) -> [String: Set<String>] {
        var found: [String: Set<String>] = [:]
        for i in rows.indices {
            for line in rows[i].outgoing where line.from == rows[i].lane {
                var column = line.to
                for j in rows.indices.dropFirst(i + 1) {
                    guard let next = rows[j].incoming.first(where: { $0.from == column }) else { break }
                    if next.to == rows[j].lane { found[commits[i].id, default: []].insert(commits[j].id); break }
                    column = next.to
                }
            }
        }
        return found
    }

    @Test func everyCommitReachesAllItsParents() {
        var state = GraphState()
        let rows = state.rows(for: commits)
        #expect(links(commits, rows) == ["m": ["a", "b", "c"], "a": ["r"], "c": ["d", "b"], "b": ["r"], "d": ["r"]])
    }

    @Test func linesContinueFromOneRowToTheNext() {
        var state = GraphState()
        let rows = state.rows(for: commits)
        for (above, below) in zip(rows, rows.dropFirst()) {
            #expect(Set(above.outgoing.map(\.to)) == Set(below.incoming.map(\.from)))
        }
    }

    @Test func aNewPageContinuesTheGraph() {
        var whole = GraphState(), paged = GraphState()
        #expect(whole.rows(for: commits) == paged.rows(for: Array(commits.prefix(3))) + paged.rows(for: Array(commits.dropFirst(3))))
    }
}
