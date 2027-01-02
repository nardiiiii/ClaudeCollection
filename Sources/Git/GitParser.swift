import Foundation

// What the Git view shows. See data-model.md of specs/004-git-view.

struct GitRepository: Equatable, Sendable {
    /// Main folder of the working copy.
    let root: String
    /// Each linked working copy has its own.
    let gitDirectory: String
    /// The history stops before the first commit.
    let isShallow: Bool

    /// Where the branches are: a linked working copy keeps there only what is its own.
    var commonDirectory: String {
        guard let text = try? String(contentsOfFile: gitDirectory + "/commondir", encoding: .utf8) else { return gitDirectory }
        let path = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return path.hasPrefix("/") ? path : URL(fileURLWithPath: gitDirectory).appendingPathComponent(path).standardizedFileURL.path
    }

    var name: String { URL(fileURLWithPath: root).lastPathComponent }

    /// Whether a change inside the folder of Git says something new; `GitPage` repeats this rule on Windows. Objects are
    /// written by the thousand, and locks come and go.
    static func isState(_ path: String) -> Bool {
        guard !path.hasSuffix(".lock") else { return false }
        let first = path.split(separator: "/").first.map(String.init) ?? ""
        return ["HEAD", "index", "refs", "packed-refs", "MERGE_HEAD", "CHERRY_PICK_HEAD", "REVERT_HEAD", "BISECT_LOG", "rebase-merge", "rebase-apply"].contains(first)
            || path == "logs/HEAD"
    }
}

struct GitStatus: Equatable, Sendable {
    enum Head: Equatable, Sendable {
        case branch(String, commit: String)
        case detached(commit: String)
        /// No commits yet.
        case unborn(String)

        var commit: String? {
            switch self {
            case .branch(_, let commit), .detached(let commit): commit
            case .unborn: nil
            }
        }
        var branch: String? {
            switch self {
            case .branch(let name, _), .unborn(let name): name
            case .detached: nil
            }
        }
    }
    struct Upstream: Equatable, Sendable {
        let name: String
        /// Nil when the remote branch no longer exists.
        var ahead: Int?
        var behind: Int?
    }
    enum Operation: Equatable, Sendable { case merge, rebase, cherryPick, revert, bisect }

    var head: Head
    var upstream: Upstream?
    /// Not in the output of `status`: read from the Git folder.
    var operation: Operation?
    var changes: [GitChange]

    /// A file in two groups counts once.
    var fileCount: Int { Set(changes.map(\.path)).count }
}

struct GitChange: Equatable, Sendable, Identifiable {
    enum Group: String, CaseIterable, Sendable { case conflicted, staged, unstaged }
    enum Kind: Sendable { case added, modified, deleted, renamed, conflicted, permissions, submodule, nestedRepository }
    enum Lines: Equatable, Sendable { case unknown, binary, counted(added: Int, removed: Int) }

    /// Nil in the files of a commit.
    var group: Group?
    /// Relative to the root of the repository.
    var path: String
    /// Only for a rename.
    var oldPath: String?
    var kind: Kind
    var lines = Lines.unknown
    /// New file that Git does not know yet: it is read from the disk.
    var isUntracked = false
    /// Outside the folder of the project, when that is only a part of the repository.
    var isOutsideProject = false
    /// Commit that holds the file, when it is not the one it is listed in: the new files of a stash.
    var revision: String?

    var id: String { (group?.rawValue ?? "") + "\0" + path }
}

struct GitReference: Equatable, Sendable, Identifiable {
    enum Kind: Sendable { case branch, remoteBranch, tag, stash }
    var name: String
    var kind: Kind
    /// Commit it points to, also for an annotated tag.
    var target: String
    var isCurrent = false
    /// A tag with a message and an author of its own.
    var isAnnotated = false

    var id: String { "\(kind)/\(name)" }
}

struct GitCommit: Equatable, Sendable, Identifiable {
    let id: String
    let parents: [String]
    let author: String
    let date: Date
    /// May be empty.
    let subject: String
    var references: [GitReference] = []

    var shortID: String { String(id.prefix(7)) }
}

struct GitStash: Equatable, Sendable {
    /// Its only parent is the commit it was made on.
    let commit: GitCommit
    /// Commit that holds the files Git did not know yet.
    let newFiles: String?
}

struct GitCommitDetail: Equatable, Sendable {
    let id: String
    let parents: [String]
    let author: String
    let email: String
    let date: Date
    let message: String
    var files: [GitChange]
    /// The files are those that differ from this commit, not those of the commit itself. `id` is empty for the files on disk.
    var comparedWith: String?

    var isMerge: Bool { parents.count > 1 }
}

enum GitPatch: Equatable, Sendable {
    case diff(FileDiff)
    /// Only the permissions changed.
    case permissions
    /// Git found nothing to show: the change is gone.
    case nothing
}

/// Only this file knows the formats of Git, only `GitCommand` runs it. See contracts/git-commands.md of specs/004-git-view.
/// Bytes of the command output, not copied.
private typealias Bytes = ArraySlice<UInt8>

enum GitParser {
    /// Output of `status --porcelain=v2 -z --branch`.
    static func status(_ data: Data) -> GitStatus {
        let items = records(data)
        var oid: String?
        var headName: String?
        var upstreamName: String?
        var ahead: Int?
        var behind: Int?
        var changes: [GitChange] = []
        var index = 0
        while index < items.count {
            let record = items[index]
            index += 1
            guard let marker = record.first else { continue }
            switch marker {
            case UInt8(ascii: "#"):
                let line = text(record)
                if let value = stripPrefix("# branch.oid ", from: line) {
                    oid = value
                } else if let value = stripPrefix("# branch.head ", from: line) {
                    headName = value
                } else if let value = stripPrefix("# branch.upstream ", from: line) {
                    upstreamName = value
                } else if let value = stripPrefix("# branch.ab ", from: line) {
                    let parts = value.split(separator: " ")
                    if parts.count == 2, parts[0].hasPrefix("+"), parts[1].hasPrefix("-"),
                       let a = Int(parts[0].dropFirst()), let b = Int(parts[1].dropFirst()) {
                        ahead = a
                        behind = b
                    }
                }
            case UInt8(ascii: "1"), UInt8(ascii: "2"):
                let isRename = marker == UInt8(ascii: "2")
                var oldPath: String?
                if isRename {
                    // The old path follows in its own record.
                    if index < items.count { oldPath = text(items[index]) }
                    index += 1
                }
                let fields = split(record, on: 0x20, limit: isRename ? 10 : 9)
                guard fields.count == (isRename ? 10 : 9) else { continue }
                let xy = fields[1]
                let x = letter(xy.first), y = letter(xy.dropFirst().first)
                let path = text(fields[fields.count - 1])
                let isSubmodule = fields[2].first == UInt8(ascii: "S")
                let sameContent = fields[6] == fields[7]
                let modeChanged = fields[3] != fields[4]
                for (side, group, isStaged) in [(x, GitChange.Group.staged, true), (y, .unstaged, false)] where side != "." {
                    var changeKind = kind(of: side)
                    // Only the staged side can tell that the content is the same, since it compares with the commit.
                    if side == "M", isStaged, sameContent, modeChanged { changeKind = .permissions }
                    if isSubmodule { changeKind = .submodule }
                    changes.append(GitChange(group: group, path: path, oldPath: side == "R" ? oldPath : nil, kind: changeKind))
                }
            case UInt8(ascii: "u"):
                let fields = split(record, on: 0x20, limit: 11)
                guard fields.count == 11 else { continue }
                changes.append(GitChange(group: .conflicted, path: text(fields[10]), kind: .conflicted))
            case UInt8(ascii: "?"):
                guard record.count > 2 else { continue }
                var path = text(record.dropFirst(2))
                if path.hasSuffix("/") {
                    // A folder with its own .git: Git shows it with a slash at the end.
                    path.removeLast()
                    changes.append(GitChange(group: .unstaged, path: path, kind: .nestedRepository))
                } else {
                    changes.append(GitChange(group: .unstaged, path: path, kind: .added, isUntracked: true))
                }
            default:
                continue // "!" (ignored) and anything unknown
            }
        }
        let head: GitStatus.Head
        if oid == "(initial)" {
            head = .unborn(headName ?? "")
        } else if let name = headName, name != "(detached)" {
            head = .branch(name, commit: oid ?? "")
        } else {
            head = .detached(commit: oid ?? "")
        }
        let upstream = upstreamName.map { GitStatus.Upstream(name: $0, ahead: ahead, behind: behind) }
        return GitStatus(head: head, upstream: upstream, operation: nil, changes: changes)
    }

    /// Output of `diff --numstat -z`, by current path.
    static func counts(_ data: Data) -> [String: GitChange.Lines] { lineCounts(records(data)) }

    /// Output of `for-each-ref`. `branch` is the active one.
    static func references(_ data: Data, branch: String?) -> [GitReference] {
        let namespaces: [(prefix: String, kind: GitReference.Kind)] = [
            ("refs/heads/", .branch), ("refs/remotes/", .remoteBranch), ("refs/tags/", .tag),
        ]
        var result: [GitReference] = []
        for line in pieces(data, on: 0x0a) {
            let fields = split(line, on: 0x1f)
            guard fields.count >= 2 else { continue }
            // A symbolic ref (such as refs/remotes/origin/HEAD) only repeats another one.
            if fields.count > 3, !fields[3].isEmpty { continue }
            let name = text(fields[0])
            let peeled = fields.count > 2 ? text(fields[2]) : ""
            // An annotated tag points to the commit it peels to.
            let target = peeled.isEmpty ? text(fields[1]) : peeled
            guard let namespace = namespaces.first(where: { name.hasPrefix($0.prefix) }) else { continue }
            let short = String(name.dropFirst(namespace.prefix.count))
            result.append(GitReference(name: short, kind: namespace.kind, target: target,
                                       isCurrent: namespace.kind == .branch && short == branch,
                                       isAnnotated: namespace.kind == .tag && !peeled.isEmpty))
        }
        return result
    }

    /// Output of `log -z`.
    static func commits(_ data: Data, references: [GitReference]) -> [GitCommit] {
        // The current branch first, then branches, remote branches and tags, each in the order given.
        let ordered = references.filter(\.isCurrent)
            + references.filter { $0.kind == .branch && !$0.isCurrent }
            + references.filter { $0.kind == .remoteBranch }
            + references.filter { $0.kind == .tag }
        var byTarget: [String: [GitReference]] = [:]
        for reference in ordered { byTarget[reference.target, default: []].append(reference) }
        var commits: [GitCommit] = []
        for record in records(data) {
            let fields = split(trimLeadingNewlines(record), on: 0x1f, limit: 5)
            guard fields.count == 5, let time = Int(text(fields[3])) else { continue }
            let id = text(fields[0])
            guard !id.isEmpty else { continue }
            commits.append(GitCommit(id: id, parents: parents(text(fields[1])), author: text(fields[2]),
                                     date: Date(timeIntervalSince1970: Double(time)), subject: text(fields[4]),
                                     references: byTarget[id] ?? []))
        }
        return commits
    }

    /// Outputs of the two `show` of a commit: its message, and its files with `--raw --numstat -z`.
    static func detail(_ message: Data, files: Data) -> GitCommitDetail? {
        guard let first = records(message).first else { return nil }
        let fields = split(trimLeadingNewlines(first), on: 0x1f, limit: 6)
        guard fields.count == 6, let time = Int(text(fields[4])) else { return nil }
        let id = text(fields[0])
        guard !id.isEmpty else { return nil }

        return GitCommitDetail(id: id, parents: parents(text(fields[1])), author: text(fields[2]),
                               email: text(fields[3]), date: Date(timeIntervalSince1970: Double(time)),
                               message: trimmedTrailing(text(fields[5])), files: changedFiles(files))
    }

    /// Output of `show` or `diff` with `--raw --numstat -z`.
    static func changedFiles(_ data: Data) -> [GitChange] {
        // Raw entries come first; each one is a header and then one or two paths.
        let items = records(data)
        var raw: [RawEntry] = []
        var index = 0
        while index < items.count {
            let header = trimLeadingNewlines(items[index])
            guard header.first == UInt8(ascii: ":") else { break }
            index += 1
            let parts = split(header, on: 0x20, limit: 5)
            guard parts.count == 5, let status = parts[4].first else { break }
            let side = letter(status)
            let width = (side == "R" || side == "C") ? 2 : 1
            guard index + width <= items.count else { break }
            let paths = items[index..<index + width].map { text($0) }
            index += width
            raw.append(RawEntry(oldMode: text(parts[0].dropFirst()), newMode: text(parts[1]),
                                oldHash: text(parts[2]), newHash: text(parts[3]), letter: side,
                                path: paths.last ?? "", oldPath: width == 2 ? paths[0] : nil))
        }

        let counts = lineCounts(items, from: index)
        var entries: [GitChange] = []
        for entry in raw {
            var changeKind = kind(of: entry.letter)
            if entry.oldMode == "160000" || entry.newMode == "160000" {
                changeKind = .submodule
            } else if entry.letter == "M", entry.oldHash == entry.newHash, entry.oldMode != entry.newMode {
                changeKind = .permissions
            }
            entries.append(GitChange(group: nil, path: entry.path, oldPath: entry.letter == "R" ? entry.oldPath : nil,
                                     kind: changeKind, lines: counts[entry.path] ?? .unknown))
        }
        return entries
    }

    /// Output of `remote -v`: `name TAB address (fetch)`, then the same for `(push)`.
    static func remotes(_ data: Data) -> [GitRemote] {
        var result: [GitRemote] = []
        for line in pieces(data, on: 0x0a) {
            let fields = split(line, on: 0x09, limit: 2).map { text($0) }
            guard fields.count == 2 else { continue }
            if let end = fields[1].range(of: " (fetch)", options: .backwards) {
                let url = String(fields[1][..<end.lowerBound])
                result.append(GitRemote(name: fields[0], url: url, pushURL: url))
            } else if let end = fields[1].range(of: " (push)", options: .backwards), let index = result.firstIndex(where: { $0.name == fields[0] }) {
                result[index].pushURL = String(fields[1][..<end.lowerBound])
            }
        }
        return result
    }

    /// Output of `stash list -z`, the latest first. Each one is a step above the commit it was made on: the other parents
    /// only hold the index and the new files.
    static func stashes(_ data: Data) -> [GitStash] {
        records(data).enumerated().compactMap { index, record in
            let fields = split(trimLeadingNewlines(record), on: 0x1f, limit: 5)
            guard fields.count == 5, let time = Int(text(fields[3])) else { return nil }
            let id = text(fields[0]), parents = parents(text(fields[1]))
            guard let base = parents.first else { return nil }
            let reference = GitReference(name: "stash@{\(index)}", kind: .stash, target: id)
            return GitStash(commit: GitCommit(id: id, parents: [base], author: text(fields[2]), date: Date(timeIntervalSince1970: Double(time)),
                                              subject: text(fields[4]), references: [reference]),
                            newFiles: parents.count > 2 ? parents[2] : nil)
        }
    }

    /// Output of `diff` or `show` for one file.
    static func patch(_ data: Data, path: String, kind: FileDiff.Kind) -> GitPatch {
        let lines = pieces(data, on: 0x0a).map { text($0) }
        var hunks: [(oldStart: Int, newStart: Int, lines: [String])] = []
        var index = lines.firstIndex { $0.hasPrefix("@@ ") } ?? lines.count
        while index < lines.count {
            guard lines[index].hasPrefix("@@ "), let header = hunkHeader(lines[index]) else {
                index += 1
                continue
            }
            index += 1
            // The counts of the header say where the hunk ends.
            var oldLeft = header.oldCount, newLeft = header.newCount
            var body: [String] = []
            while index < lines.count {
                let line = lines[index]
                // Not the first Character, which a combining accent would join.
                guard let marker = line.unicodeScalars.first else { break }
                guard marker == "\\" || (marker == " " && oldLeft > 0 && newLeft > 0)
                    || (marker == "-" && oldLeft > 0) || (marker == "+" && newLeft > 0) else { break }
                switch marker {
                case " ": oldLeft -= 1; newLeft -= 1
                case "-": oldLeft -= 1
                case "+": newLeft -= 1
                default: break
                }
                body.append(line)
                index += 1
            }
            hunks.append((oldStart: header.oldStart, newStart: header.newStart, lines: body))
        }
        if !hunks.isEmpty {
            var diff = FileDiff.applied(path: path, isNew: kind == .created, patch: hunks, content: nil)
            diff.kind = kind
            return .diff(diff)
        }
        if lines.contains(where: { $0.hasPrefix("Binary files ") || $0.hasPrefix("GIT binary patch") }) {
            return .diff(FileDiff(path: path, kind: kind, hunks: [], added: 0, removed: 0, source: .applied, unavailable: .binary))
        }
        let hasModes = lines.contains { $0.hasPrefix("old mode") || $0.hasPrefix("new mode") }
        let isRename = lines.contains { $0.hasPrefix("rename ") || $0.hasPrefix("similarity index") }
        if hasModes && !isRename { return .permissions }
        // A pure rename, or an empty file added or deleted: no hunks, only the header.
        if lines.contains(where: { $0.hasPrefix("diff --git") }) {
            return .diff(FileDiff(path: path, kind: kind, hunks: [], added: 0, removed: 0, source: .applied, unavailable: nil))
        }
        return .nothing
    }

    // MARK: Helpers

    private struct RawEntry {
        let oldMode: String
        let newMode: String
        let oldHash: String
        let newHash: String
        let letter: Character
        let path: String
        let oldPath: String?
    }

    /// Splits on `separator`. With `limit`, the last piece keeps the rest, separators included.
    private static func split(_ bytes: Bytes, on separator: UInt8, limit: Int = Int.max) -> [Bytes] {
        var result: [Bytes] = []
        var start = bytes.startIndex
        var index = start
        while index < bytes.endIndex, result.count < limit - 1 {
            if bytes[index] == separator {
                result.append(bytes[start..<index])
                start = bytes.index(after: index)
            }
            index = bytes.index(after: index)
        }
        result.append(bytes[start..<bytes.endIndex])
        return result
    }

    private static func pieces(_ data: Data, on separator: UInt8) -> [Bytes] {
        split(Array(data)[...], on: separator)
    }

    /// NUL-separated records. A trailing NUL leaves an empty last one.
    private static func records(_ data: Data) -> [Bytes] { pieces(data, on: 0) }

    private static func trimLeadingNewlines(_ bytes: Bytes) -> Bytes {
        var rest = bytes
        while rest.first == 0x0a { rest = rest.dropFirst() }
        return rest
    }

    private static func text(_ bytes: Bytes) -> String { String(decoding: bytes, as: UTF8.self) }

    private static func stripPrefix(_ prefix: String, from line: String) -> String? {
        line.hasPrefix(prefix) ? String(line.dropFirst(prefix.count)) : nil
    }

    /// A status letter, or "." when missing.
    private static func letter(_ byte: UInt8?) -> Character {
        Character(UnicodeScalar(byte ?? UInt8(ascii: ".")))
    }

    private static func kind(of letter: Character) -> GitChange.Kind {
        switch letter {
        case "A", "C": return .added
        case "D": return .deleted
        case "R": return .renamed
        default: return .modified // M, T
        }
    }

    /// `(parents)` separated by spaces, empty for a root commit.
    private static func parents(_ text: String) -> [String] {
        text.split(separator: " ").map(String.init)
    }

    /// Adds up the `added TAB removed TAB path` records from `start`. A rename has an empty path, then the old and new paths.
    private static func lineCounts(_ items: [Bytes], from start: Int = 0) -> [String: GitChange.Lines] {
        var result: [String: GitChange.Lines] = [:]
        var index = start
        while index < items.count {
            let fields = split(trimLeadingNewlines(items[index]), on: 0x09, limit: 3)
            index += 1
            guard fields.count == 3 else { continue }
            var path = text(fields[2])
            if fields[2].isEmpty {
                guard index + 1 < items.count else { break }
                path = text(items[index + 1]) // the new path is the key
                index += 2
            }
            let added = text(fields[0]), removed = text(fields[1])
            if added == "-" && removed == "-" {
                result[path] = .binary
            } else if let a = Int(added), let r = Int(removed) {
                result[path] = .counted(added: a, removed: r)
            }
        }
        return result
    }

    private static func trimmedTrailing(_ text: String) -> String {
        var result = text
        while let last = result.unicodeScalars.last, last.properties.isWhitespace {
            result.unicodeScalars.removeLast()
        }
        return result
    }

    /// `@@ -a[,b] +c[,d] @@`, where a missing count is 1.
    private static func hunkHeader(_ line: String) -> (oldStart: Int, oldCount: Int, newStart: Int, newCount: Int)? {
        let parts = line.split(separator: " ")
        guard parts.count >= 3, parts[0] == "@@", parts[1].hasPrefix("-"), parts[2].hasPrefix("+"),
              let old = span(parts[1].dropFirst()), let new = span(parts[2].dropFirst()) else { return nil }
        return (old.start, old.count, new.start, new.count)
    }

    private static func span(_ text: Substring) -> (start: Int, count: Int)? {
        let pieces = text.split(separator: ",", omittingEmptySubsequences: false)
        guard let first = pieces.first, let start = Int(first) else { return nil }
        if pieces.count == 1 { return (start, 1) }
        guard pieces.count == 2, let count = Int(pieces[1]) else { return nil }
        return (start, count)
    }
}
