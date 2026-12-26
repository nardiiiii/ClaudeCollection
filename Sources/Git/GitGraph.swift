import Foundation

/// The part of the graph beside one commit.
struct GraphRow: Equatable, Sendable {
    /// A line across half a row. `color` is an index that the view turns into a color.
    struct Line: Equatable, Sendable {
        let from: Int
        let to: Int
        let color: Int
    }
    /// Column of the commit.
    let lane: Int
    let color: Int
    /// Upper half, from the edge above to the middle.
    let incoming: [Line]
    /// Lower half, from the middle to the edge below.
    let outgoing: [Line]

    var width: Int { 1 + max(lane, incoming.map { max($0.from, $0.to) }.max() ?? 0, outgoing.map { max($0.from, $0.to) }.max() ?? 0) }
}

/// Places the commits in columns, one row at a time. A row depends only on those above, so a new page never changes
/// the rows already shown.
struct GraphState: Equatable, Sendable {
    private struct Lane: Equatable { let commit: String; let color: Int }
    /// Open lines, each waiting for a commit. A closed one leaves its column free, so that the others stay in place.
    private var lanes: [Lane?] = []
    private var nextColor = 0

    /// `commits` must have every commit before its parents.
    mutating func rows(for commits: [GitCommit]) -> [GraphRow] { commits.map { row(for: $0) } }

    private mutating func row(for commit: GitCommit) -> GraphRow {
        let above = lanes
        let lane = above.firstIndex { $0?.commit == commit.id } ?? freeColumn()
        let color = above.indices.contains(lane) ? above[lane]?.color ?? newColor() : newColor()

        // Every line that waited for this commit ends in it.
        let incoming = above.enumerated().compactMap { i, open in
            open.map { GraphRow.Line(from: i, to: $0.commit == commit.id ? lane : i, color: $0.color) }
        }
        for i in lanes.indices where lanes[i]?.commit == commit.id { lanes[i] = nil }
        var outgoing = lanes.enumerated().compactMap { i, open in open.map { GraphRow.Line(from: i, to: i, color: $0.color) } }

        for (n, parent) in commit.parents.enumerated() {
            if let existing = lanes.firstIndex(where: { $0?.commit == parent }) {
                outgoing.append(.init(from: lane, to: existing, color: n == 0 ? color : lanes[existing]!.color))
            } else {
                let column = n == 0 ? lane : freeColumn()
                let line = Lane(commit: parent, color: n == 0 ? color : newColor())
                lanes[column] = line
                outgoing.append(.init(from: lane, to: column, color: line.color))
            }
        }
        while let last = lanes.last, last == nil { lanes.removeLast() }
        return GraphRow(lane: lane, color: color, incoming: incoming, outgoing: outgoing)
    }

    private mutating func freeColumn() -> Int {
        if let free = lanes.firstIndex(where: { $0 == nil }) { return free }
        lanes.append(nil)
        return lanes.count - 1
    }

    private mutating func newColor() -> Int {
        defer { nextColor += 1 }
        return nextColor
    }
}
