import Foundation
import Observation

/// A step of the history, with the piece of the graph beside it.
struct RemoteCommitRow: Identifiable, Equatable, Sendable {
    struct Reference: Equatable, Sendable { let name: String, kind: String, isCurrent: Bool }
    struct Link: Equatable, Sendable { let from: Int, to: Int, color: Int }

    let id: String, subject: String, author: String
    let date: Date
    let references: [Reference]
    let lane: Int, color: Int, width: Int
    let incoming: [Link], outgoing: [Link]

    init(_ o: JSONObject) {
        func links(_ key: String) -> [Link] {
            let n = o[key] as? [Int] ?? []
            return stride(from: 0, to: n.count - 2, by: 3).map { Link(from: n[$0], to: n[$0 + 1], color: n[$0 + 2]) }
        }
        id = o.text("id") ?? ""
        subject = o.text("subject") ?? ""
        author = o.text("author") ?? ""
        date = o.date("date") ?? .distantPast
        references = o.list("refs").map { Reference(name: $0.text("name") ?? "", kind: $0.text("kind") ?? "", isCurrent: $0.flag("isCurrent")) }
        lane = o.whole("lane") ?? 0
        color = o.whole("color") ?? 0
        width = o.whole("width") ?? 1
        incoming = links("incoming")
        outgoing = links("outgoing")
    }
}

struct RemoteGitFile: Identifiable, Equatable, Sendable {
    let id: String, path: String, name: String, folder: String
    let group: String?, oldPath: String?
    let kind: String
    let added: Int?, removed: Int?
    let isBinary: Bool, isOutside: Bool

    init(_ o: JSONObject) {
        id = o.text("id") ?? ""
        path = o.text("path") ?? ""
        name = o.text("name") ?? path
        folder = o.text("folder") ?? ""
        group = o.text("group")
        oldPath = o.text("oldPath")
        kind = o.text("kind") ?? "modified"
        added = o.whole("added")
        removed = o.whole("removed")
        isBinary = o.flag("isBinary")
        isOutside = o.flag("isOutside")
    }
}

enum RemoteGitContent: Equatable, Sendable {
    case loading, diff(RemoteDiff), conflict(RemoteDiff), message(String)

    init?(_ o: JSONObject?) {
        guard let o else { return nil }
        let diff = o.object("diff").map(RemoteDiff.init)
        switch (o.text("kind"), diff) {
        case ("loading", _): self = .loading
        case ("diff", let diff?): self = .diff(diff)
        case ("conflict", let diff?): self = .conflict(diff)
        default: self = .message(o.text("text") ?? "")
        }
    }
}

struct RemoteCommit: Equatable, Sendable {
    let id: String, author: String, email: String, message: String
    let parents: [String]
    let date: Date
    let files: [RemoteGitFile]

    init(_ o: JSONObject) {
        id = o.text("id") ?? ""
        author = o.text("author") ?? ""
        email = o.text("email") ?? ""
        message = o.text("message") ?? ""
        parents = o.texts("parents")
        date = o.date("date") ?? .distantPast
        files = o.list("files").map(RemoteGitFile.init)
    }
}

struct RemoteGitFields: Equatable, Sendable {
    struct Head: Equatable, Sendable { let kind: String, name: String?, commit: String? }
    struct Upstream: Equatable, Sendable { let name: String, ahead: Int?, behind: Int? }

    /// `loading`, `ready` or `unavailable`.
    let phase: String
    let error: String?
    let isNoRepository: Bool
    let problem: String?, remoteProblem: String?
    let repository: String?
    let isInside: Bool, isShallow: Bool
    let head: Head?
    let upstream: Upstream?
    let operation: String?
    let changes: [RemoteGitFile]
    let fileCount: Int
    let commit: RemoteCommit?
    let commitProblem: String?
    let changeContent: RemoteGitContent?, fileContent: RemoteGitContent?
    let isHistoryLoaded: Bool, hasOlder: Bool
    let historyProblem: String?

    init(_ o: JSONObject) {
        phase = o.text("phase") ?? "loading"
        error = o.object("error")?.text("text")
        isNoRepository = o.object("error")?.flag("isNoRepository") ?? false
        problem = o.text("problem")
        remoteProblem = o.text("remoteProblem")
        repository = o.object("repository")?.text("name")
        isInside = o.flag("isInside")
        isShallow = o.object("repository")?.flag("isShallow") ?? false
        head = o.object("head").map { Head(kind: $0.text("kind") ?? "", name: $0.text("name"), commit: $0.text("commit")) }
        upstream = o.object("upstream").map { Upstream(name: $0.text("name") ?? "", ahead: $0.whole("ahead"), behind: $0.whole("behind")) }
        operation = o.text("operation")
        changes = o.list("changes").map(RemoteGitFile.init)
        fileCount = o.whole("fileCount") ?? changes.count
        commit = o.object("commit").map(RemoteCommit.init)
        commitProblem = o.text("commitProblem")
        changeContent = RemoteGitContent(o.object("changeContent"))
        fileContent = RemoteGitContent(o.object("fileContent"))
        let history = o.object("history") ?? [:]
        isHistoryLoaded = history.flag("isLoaded")
        hasOlder = history.flag("hasOlder")
        historyProblem = history.text("problem")
    }
}

/// The repository of a project, as the Mac reads it.
@MainActor
@Observable
final class RemoteGit {
    struct Transfer: Equatable { let isPush: Bool, isRunning: Bool, problem: String? }

    private(set) var fields = RemoteGitFields([:])
    private(set) var rows: [RemoteCommitRow] = []
    private(set) var transfer: Transfer?
    private(set) var isLoaded = false
    /// Goes up when an open diff may be old.
    private(set) var readings = 0
    @ObservationIgnored private var received: JSONObject = [:]

    func apply(_ event: LiveEvent) {
        let o = event.data
        switch event.name {
        case "git.snapshot":
            received = o.object("fields") ?? [:]
            rows = o.list("rows").map(RemoteCommitRow.init)
            fields = RemoteGitFields(received)
            isLoaded = true
            readings += 1
        case "git.changed":
            received.merge(o.object("fields") ?? [:]) { $1 }
            fields = RemoteGitFields(received)
            readings += 1
        case "git.history":
            let from = min(max(o.whole("from") ?? 0, 0), rows.count)
            rows = rows[..<from] + o.list("rows").map(RemoteCommitRow.init)
        case "git.refreshed": readings += 1
        case "git.transfer":
            transfer = o.text("kind").map { Transfer(isPush: $0 == "push", isRunning: o.flag("isRunning"), problem: o.text("problem")) }
        default: break
        }
    }
}
