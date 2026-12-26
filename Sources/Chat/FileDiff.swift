import Foundation

/// One change to one file, as shown in a permission request and in an action. See data-model.md of specs/002-chat-parity.
struct FileDiff: Equatable, Sendable {
    enum Kind: Sendable { case created, updated, deleted, renamed }
    enum Source: Sendable { case proposed, applied }
    enum Unavailable: Sendable { case binary, tooLarge }

    var path: String
    var kind: Kind
    var hunks: [DiffHunk]
    var added: Int
    var removed: Int
    var source: Source
    var unavailable: Unavailable?
}

struct DiffHunk: Equatable, Sendable {
    /// Nil when the position in the file is unknown.
    var oldStart: Int?
    var newStart: Int?
    var lines: [DiffLine]
}

struct DiffLine: Equatable, Sendable {
    enum Kind: Sendable { case context, added, removed }
    var kind: Kind
    var text: String
    var oldNumber: Int?
    var newNumber: Int?
    /// Parts that changed inside the line, as character offsets in `text`.
    var changed: [Range<Int>] = []
}

extension FileDiff {
    private static let maxFileBytes = 20 * 1024 * 1024
    private static let maxCompareBytes = 1_000_000
    private static let maxCompareLines = 5_000
    private static let maxWordLine = 1_000
    private static let contextLines = 3

    /// Tools whose input describes a change to a file.
    static func isFileChange(_ tool: String) -> Bool { tool == "Edit" || tool == "Write" }

    /// What the tool would do to the file now on disk. Reads the file: call it off the main thread.
    static func proposed(tool: String, input: JSONObject) -> FileDiff? {
        guard let path = input["file_path"] as? String else { return nil }
        let exists = FileManager.default.fileExists(atPath: path)
        if exists, let size = (try? FileManager.default.attributesOfItem(atPath: path))?[.size] as? Int, size > maxFileBytes {
            return unavailable(path, kind: .updated, reason: .tooLarge)
        }
        var current: String?
        if exists {
            guard let data = FileManager.default.contents(atPath: path) else { return unplaced(tool: tool, input: input) }
            guard !data.contains(0), let text = String(data: data, encoding: .utf8) else {
                return unavailable(path, kind: .updated, reason: .binary)
            }
            current = text
        }
        switch tool {
        case "Edit":
            guard let old = input["old_string"] as? String, let new = input["new_string"] as? String else { return nil }
            guard let current else {
                guard old.isEmpty else { return unplaced(tool: tool, input: input) }
                return compare(old: "", new: new, path: path, kind: .created, source: .proposed)
            }
            let all = (input["replace_all"] as? Bool) ?? false
            guard !old.isEmpty, let updated = replace(old, with: new, in: current, all: all) else {
                return unplaced(tool: tool, input: input)
            }
            return compare(old: current, new: updated, path: path, kind: .updated, source: .proposed)
        case "Write":
            guard let content = input["content"] as? String else { return nil }
            guard let current else { return compare(old: "", new: content, path: path, kind: .created, source: .proposed) }
            return compare(old: current, new: content, path: path, kind: .updated, source: .proposed)
        default:
            return nil
        }
    }

    /// Built from the input alone, without line numbers: for changes that did not happen.
    static func unplaced(tool: String, input: JSONObject) -> FileDiff? {
        guard let path = input["file_path"] as? String else { return nil }
        let diff: FileDiff
        switch tool {
        case "Edit":
            guard let old = input["old_string"] as? String, let new = input["new_string"] as? String else { return nil }
            diff = compare(old: old, new: new, path: path, kind: .updated, source: .proposed)
        case "Write":
            guard let content = input["content"] as? String else { return nil }
            diff = compare(old: "", new: content, path: path, kind: .updated, source: .proposed)
        default:
            return nil
        }
        var result = diff
        result.hunks = diff.hunks.map { hunk in
            DiffHunk(oldStart: nil, newStart: nil, lines: hunk.lines.map { line in
                var line = line
                line.oldNumber = nil
                line.newNumber = nil
                return line
            })
        }
        return result
    }

    /// A file that exists only on disk, shown as created: every line is added. Reads `path`, shows `shownPath`.
    /// A symbolic link is shown by its target text, which is never read: following it could leave the project.
    static func untracked(path: String, shownAs shownPath: String) -> FileDiff? {
        let manager = FileManager.default
        // attributesOfItem does not follow links, so a link is seen as a link.
        guard let attributes = try? manager.attributesOfItem(atPath: path) else { return nil }
        let type = attributes[.type] as? FileAttributeType
        if type == .typeSymbolicLink {
            guard let target = try? manager.destinationOfSymbolicLink(atPath: path) else { return nil }
            return compare(old: "", new: target, path: shownPath, kind: .created, source: .applied)
        }
        guard type == .typeRegular else { return nil }
        if let size = attributes[.size] as? Int, size > maxFileBytes {
            return unavailable(shownPath, kind: .created, reason: .tooLarge)
        }
        guard let data = manager.contents(atPath: path) else { return nil }
        guard !data.contains(0), let text = String(data: data, encoding: .utf8) else {
            return unavailable(shownPath, kind: .created, reason: .binary)
        }
        return compare(old: "", new: text, path: shownPath, kind: .created, source: .applied)
    }

    /// Built from the patch Claude Code attaches to a finished change. Patch lines start with a space, `+`, `-` or `\`.
    static func applied(path: String, isNew: Bool, patch: [(oldStart: Int, newStart: Int, lines: [String])], content: String?) -> FileDiff {
        let kind: Kind = isNew ? .created : .updated
        let patchLines = patch.reduce(0) { $0 + $1.lines.count }
        let patchBytes = patch.reduce(0) { $0 + $1.lines.reduce(0) { $0 + $1.utf8.count } }
        let fine = patchLines <= maxCompareLines && patchBytes <= maxCompareBytes
        var hunks: [DiffHunk] = []
        for hunk in patch {
            var old = hunk.oldStart, new = hunk.newStart
            var rows: [DiffLine] = []
            for raw in hunk.lines {
                // Scalars, because an accent at the start of a line would join the sign into one Character.
                let text = displayText(String(raw.unicodeScalars.dropFirst()))
                switch raw.unicodeScalars.first ?? " " {
                case "+":
                    rows.append(DiffLine(kind: .added, text: text, oldNumber: nil, newNumber: new))
                    new += 1
                case "-":
                    rows.append(DiffLine(kind: .removed, text: text, oldNumber: old, newNumber: nil))
                    old += 1
                case " ":
                    rows.append(DiffLine(kind: .context, text: text, oldNumber: old, newNumber: new))
                    old += 1
                    new += 1
                default:
                    continue
                }
            }
            if !rows.isEmpty {
                if fine { pairWords(&rows) }
                hunks.append(DiffHunk(oldStart: hunk.oldStart, newStart: hunk.newStart, lines: rows))
            }
        }
        if isNew, patch.isEmpty, let content {
            let rows = lines(content).enumerated().map { DiffLine(kind: .added, text: $0.element, oldNumber: nil, newNumber: $0.offset + 1) }
            hunks = rows.isEmpty ? [] : [DiffHunk(oldStart: 0, newStart: 1, lines: rows)]
        }
        let all = hunks.flatMap(\.lines)
        return FileDiff(path: path, kind: kind, hunks: hunks, added: all.count { $0.kind == .added }, removed: all.count { $0.kind == .removed }, source: .applied)
    }

    /// Compares two texts line by line, grouping the changes into hunks with their context.
    static func compare(old: String, new: String, path: String, kind: Kind, source: Source) -> FileDiff {
        let a = lines(old), b = lines(new)
        let coarse = old.utf8.count > maxCompareBytes || new.utf8.count > maxCompareBytes
            || a.count > maxCompareLines || b.count > maxCompareLines
        var prefix = 0
        while prefix < a.count, prefix < b.count, a[prefix] == b[prefix] { prefix += 1 }
        var suffix = 0
        while suffix < a.count - prefix, suffix < b.count - prefix, a[a.count - 1 - suffix] == b[b.count - 1 - suffix] { suffix += 1 }
        let oldMid = Array(a[prefix..<(a.count - suffix)]), newMid = Array(b[prefix..<(b.count - suffix)])
        let (removedFlags, addedFlags) = coarse
            ? anchoredFlags(newMid, from: oldMid)
            : changedFlags(newMid, from: oldMid)

        var rows: [DiffLine] = (0..<prefix).map { i in
            DiffLine(kind: .context, text: displayText(a[i]), oldNumber: i + 1, newNumber: i + 1)
        }
        var i = 0, j = 0
        while i < oldMid.count || j < newMid.count {
            if i < oldMid.count, removedFlags[i] {
                rows.append(DiffLine(kind: .removed, text: displayText(oldMid[i]), oldNumber: prefix + i + 1, newNumber: nil))
                i += 1
            } else if j < newMid.count, addedFlags[j] {
                rows.append(DiffLine(kind: .added, text: displayText(newMid[j]), oldNumber: nil, newNumber: prefix + j + 1))
                j += 1
            } else if i < oldMid.count, j < newMid.count {
                rows.append(DiffLine(kind: .context, text: displayText(oldMid[i]), oldNumber: prefix + i + 1, newNumber: prefix + j + 1))
                i += 1
                j += 1
            } else {
                break
            }
        }
        rows += (0..<suffix).map { k in
            let ai = a.count - suffix + k, bi = b.count - suffix + k
            return DiffLine(kind: .context, text: displayText(a[ai]), oldNumber: ai + 1, newNumber: bi + 1)
        }
        if !coarse { pairWords(&rows) }

        let added = rows.count { $0.kind == .added }, removed = rows.count { $0.kind == .removed }
        return FileDiff(path: path, kind: kind, hunks: groupHunks(rows), added: added, removed: removed, source: source)
    }

    /// Replaces the first occurrence, or every one; nil when `old` is not in `text`.
    private static func replace(_ old: String, with new: String, in text: String, all: Bool) -> String? {
        var old = old, new = new
        // Claude Code matches and writes with the line endings of the file, but always reports "\n".
        if text.range(of: "\r\n", options: .literal) != nil, !(old + new).unicodeScalars.contains("\r") {
            old = old.replacingOccurrences(of: "\n", with: "\r\n")
            new = new.replacingOccurrences(of: "\n", with: "\r\n")
        }
        guard let range = text.range(of: old, options: .literal) else { return nil }
        if all { return text.replacingOccurrences(of: old, with: new, options: .literal) }
        var copy = text
        copy.replaceSubrange(range, with: new)
        return copy
    }

    private static func unavailable(_ path: String, kind: Kind, reason: Unavailable) -> FileDiff {
        FileDiff(path: path, kind: kind, hunks: [], added: 0, removed: 0, source: .proposed, unavailable: reason)
    }

    /// Lines without the line terminator. A final newline ends the last line and does not start a new one.
    private static func lines(_ text: String) -> [String] {
        guard !text.isEmpty else { return [] }
        var parts = text.unicodeScalars.split(separator: "\n", omittingEmptySubsequences: false).map { String(String.UnicodeScalarView($0)) }
        if text.unicodeScalars.last == "\n" { parts.removeLast() }
        return parts
    }

    private static func displayText(_ line: String) -> String {
        line.last == "\r" ? String(line.dropLast()) : line
    }

    /// Which lines of `old` are removed and which of `new` are added, after the common prefix and suffix are gone.
    private static func changedFlags(_ new: [String], from old: [String]) -> (removed: [Bool], added: [Bool]) {
        var removed = [Bool](repeating: false, count: old.count), added = [Bool](repeating: false, count: new.count)
        for change in new.difference(from: old) {
            switch change {
            case .remove(let offset, _, _): removed[offset] = true
            case .insert(let offset, _, _): added[offset] = true
            }
        }
        return (removed, added)
    }

    /// The same for large texts, in n log n: lines found once in both texts, in the same order, hold the rest in place.
    private static func anchoredFlags(_ new: [String], from old: [String]) -> (removed: [Bool], added: [Bool]) {
        func unique(_ lines: [String]) -> [String: Int] {
            var at: [String: Int] = [:]
            for (i, line) in lines.enumerated() { at[line] = at[line] == nil ? i : -1 }
            return at
        }
        let inOld = unique(old), inNew = unique(new)
        let pairs = old.indices.compactMap { i -> (old: Int, new: Int)? in
            guard inOld[old[i]] == i, let j = inNew[old[i]], j >= 0 else { return nil }
            return (i, j)
        }
        // Longest run of pairs that also grows in `new`: `tails[k]` ends the best run of length k + 1.
        var tails: [Int] = [], previous = [Int](repeating: -1, count: pairs.count)
        for p in pairs.indices {
            var low = 0, high = tails.count
            while low < high {
                let middle = (low + high) / 2
                if pairs[tails[middle]].new < pairs[p].new { low = middle + 1 } else { high = middle }
            }
            if low > 0 { previous[p] = tails[low - 1] }
            if low == tails.count { tails.append(p) } else { tails[low] = p }
        }
        var anchors: [(old: Int, new: Int)] = []
        var p = tails.last ?? -1
        while p >= 0 { anchors.append(pairs[p]); p = previous[p] }
        anchors.reverse()

        var removed = [Bool](repeating: true, count: old.count), added = [Bool](repeating: true, count: new.count)
        var doneOld = 0, doneNew = 0
        for (k, anchor) in anchors.enumerated() where anchor.old >= doneOld {
            // Equal lines around the anchor belong to it, up to the anchors beside it.
            var i = anchor.old, j = anchor.new
            while i > doneOld, j > doneNew, old[i - 1] == new[j - 1] { i -= 1; j -= 1 }
            let end = k + 1 < anchors.count ? anchors[k + 1] : (old: old.count, new: new.count)
            while i < end.old, j < end.new, old[i] == new[j] { removed[i] = false; added[j] = false; i += 1; j += 1 }
            (doneOld, doneNew) = (i, j)
        }
        return (removed, added)
    }

    /// Marks the changed words of each removed line and the added line paired with it, in each changed block.
    private static func pairWords(_ rows: inout [DiffLine]) {
        var i = 0
        while i < rows.count {
            guard rows[i].kind == .removed else { i += 1; continue }
            var j = i
            while j < rows.count, rows[j].kind == .removed { j += 1 }
            var k = j
            while k < rows.count, rows[k].kind == .added { k += 1 }
            for m in 0..<min(j - i, k - j) {
                let (old, new) = changedRanges(rows[i + m].text, rows[j + m].text)
                rows[i + m].changed = old
                rows[j + m].changed = new
            }
            i = k
        }
    }

    /// Character ranges of the words that differ between two lines; empty when they share too little.
    private static func changedRanges(_ a: String, _ b: String) -> (old: [Range<Int>], new: [Range<Int>]) {
        let x = Array(a), y = Array(b)
        guard x.count <= maxWordLine, y.count <= maxWordLine, !x.isEmpty || !y.isEmpty else { return ([], []) }
        let tx = tokens(x), ty = tokens(y)
        var oldFlags = [Bool](repeating: false, count: tx.count), newFlags = [Bool](repeating: false, count: ty.count)
        for change in ty.map({ String(y[$0]) }).difference(from: tx.map({ String(x[$0]) })) {
            switch change {
            case .remove(let offset, _, _): oldFlags[offset] = true
            case .insert(let offset, _, _): newFlags[offset] = true
            }
        }
        let common = tx.indices.reduce(0) { oldFlags[$1] ? $0 : $0 + tx[$1].count }
        guard common * 10 >= 3 * max(x.count, y.count) else { return ([], []) }
        return (merged(tx, oldFlags), merged(ty, newFlags))
    }

    /// Words (letters and digits), runs of whitespace, and single symbols, as character ranges.
    private static func tokens(_ chars: [Character]) -> [Range<Int>] {
        var out: [Range<Int>] = []
        var i = 0
        while i < chars.count {
            var j = i + 1
            if chars[i].isLetter || chars[i].isNumber {
                while j < chars.count, chars[j].isLetter || chars[j].isNumber { j += 1 }
            } else if chars[i].isWhitespace {
                while j < chars.count, chars[j].isWhitespace { j += 1 }
            }
            out.append(i..<j)
            i = j
        }
        return out
    }

    private static func merged(_ tokens: [Range<Int>], _ flags: [Bool]) -> [Range<Int>] {
        var out: [Range<Int>] = []
        for (token, flagged) in zip(tokens, flags) where flagged {
            if let last = out.last, last.upperBound == token.lowerBound {
                out[out.count - 1] = last.lowerBound..<token.upperBound
            } else {
                out.append(token)
            }
        }
        return out
    }

    /// Cuts the rows into hunks: 3 context lines around each change, overlapping or touching ones joined.
    private static func groupHunks(_ rows: [DiffLine]) -> [DiffHunk] {
        var ranges: [Range<Int>] = []
        for (index, row) in rows.enumerated() where row.kind != .context {
            let range = max(0, index - contextLines)..<min(rows.count, index + contextLines + 1)
            if let last = ranges.last, range.lowerBound <= last.upperBound {
                ranges[ranges.count - 1] = last.lowerBound..<max(last.upperBound, range.upperBound)
            } else {
                ranges.append(range)
            }
        }
        var hunks: [DiffHunk] = []
        var position = 0, lastOld = 0, lastNew = 0
        for range in ranges {
            while position < range.lowerBound {
                lastOld = rows[position].oldNumber ?? lastOld
                lastNew = rows[position].newNumber ?? lastNew
                position += 1
            }
            let lines = Array(rows[range])
            hunks.append(DiffHunk(oldStart: lines.compactMap(\.oldNumber).first ?? lastOld,
                                  newStart: lines.compactMap(\.newNumber).first ?? lastNew,
                                  lines: lines))
        }
        return hunks
    }
}
