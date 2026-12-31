import Foundation

/// Reads text files a part at a time: a whole one of many megabytes would stop the page of a phone.
enum PhoneText {
    static let partLength = 256 * 1024
    static let maximum = 20_000_000

    struct Part {
        var text: String
        /// Number of its first line, from 1.
        var firstLine: Int
        /// It begins in the middle of a very long line.
        var continuesLine: Bool
        /// Where the next one begins; nil at the end.
        var next: Int?
        var start: Int
    }

    /// Changes whenever the file does. Of a folder only the identity counts: its date changes with what it holds.
    static func version(of url: URL) -> String? {
        var s = stat()
        guard lstat(url.path, &s) == 0 else { return nil }
        if s.st_mode & S_IFMT == S_IFDIR { return "d\(s.st_ino)" }
        return "\(s.st_mtimespec.tv_sec).\(s.st_mtimespec.tv_nsec)-\(s.st_size)-\(s.st_ino)"
    }

    /// `offset` nil for the last part. Nil if it is not text. Parts end with a line, or between two characters.
    static func part(of data: Data, from offset: Int?, length: Int = partLength) -> Part? {
        let data = data.startIndex == 0 ? data : Data(data)
        let newline = UInt8(ascii: "\n")
        func boundary(_ i: Int) -> Int { // never inside a character
            var i = i
            while i > 0, i < data.count, data[i] & 0xC0 == 0x80 { i -= 1 }
            return i
        }
        // The file may have changed since the page learned the offset.
        var start = offset.map { boundary(min(max($0, 0), data.count)) } ?? max(0, data.count - length)
        if offset == nil, start > 0 { start = data[start..<(data.count - 1)].firstIndex(of: newline).map { $0 + 1 } ?? boundary(start) }
        var end = offset == nil ? data.count : start + min(length, data.count - start)
        if end < data.count { end = data[start..<end].lastIndex(of: newline).map { $0 + 1 } ?? boundary(end) }
        if end <= start, start < data.count { return nil }
        guard let text = String(data: data[start..<end], encoding: .utf8) else { return nil }
        let before = data[..<start]
        return Part(text: text, firstLine: before.count { $0 == newline } + 1, continuesLine: start > 0 && data[start - 1] != newline,
                    next: end < data.count ? end : nil, start: start)
    }

    /// What a command wrote after `after`, or the end of all it wrote. Nil if the file is gone.
    static func tail(_ file: URL, after: Int?, length: Int = 64 * 1024) -> (text: String, isAppend: Bool, start: Int, end: Int)? {
        guard let handle = try? FileHandle(forReadingFrom: file), let size = try? handle.seekToEnd() else { return nil }
        defer { try? handle.close() }
        let total = Int(size)
        if let after, total == after { return ("", true, after, after) }
        // Too much at once, or a file started again: the end is enough.
        let isAppend = after.map { total > $0 && total - $0 <= length } ?? false
        let start = isAppend ? after ?? 0 : max(0, total - length)
        guard (try? handle.seek(toOffset: UInt64(start))) != nil, var data = try? handle.read(upToCount: total - start) else { return nil }
        // The last character may still be on its way.
        let kept = whole(data)
        data = Data(data.prefix(kept))
        return (String(decoding: data, as: UTF8.self), isAppend, start, start + kept)
    }

    /// The part that ends at `end`.
    static func part(of file: URL, endingAt end: Int, length: Int = 64 * 1024) -> (text: String, start: Int)? {
        guard end > 0, let handle = try? FileHandle(forReadingFrom: file) else { return nil }
        defer { try? handle.close() }
        let start = max(0, end - length)
        guard (try? handle.seek(toOffset: UInt64(start))) != nil, let data = try? handle.read(upToCount: end - start) else { return nil }
        return (String(decoding: data, as: UTF8.self), start)
    }

    /// Length without a last character of which only some bytes are there.
    private static func whole(_ data: Data) -> Int {
        let data = Data(data)
        var i = data.count - 1, back = 0
        while i >= 0, back < 3, data[i] & 0xC0 == 0x80 { i -= 1; back += 1 }
        guard i >= 0, data[i] >= 0xC0 else { return data.count }
        let needed = data[i] >= 0xF0 ? 4 : data[i] >= 0xE0 ? 3 : 2
        return data.count - i < needed ? i : data.count
    }
}
