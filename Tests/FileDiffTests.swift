import Foundation
import Testing
@testable import ClaudeCollection

@Suite struct FileDiffTests {
    private func file(_ text: String, named name: String = "f.txt") -> String {
        let url = temporaryFolder().appendingPathComponent(name)
        try! Data(text.utf8).write(to: url)
        return url.path
    }

    @Test func distantEditsGiveTwoHunksNumberedFromTheirOwnLines() throws {
        let old = (1...30).map { "line \($0)" }.joined(separator: "\n") + "\n"
        let new = old.replacingOccurrences(of: "line 3\n", with: "line three\n")
            .replacingOccurrences(of: "line 25\n", with: "line 25 changed\n")
        let d = try #require(FileDiff.proposed(tool: "Write", input: ["file_path": file(old), "content": new]))
        #expect(d.hunks.map(\.oldStart) == [1, 22])
        #expect(d.hunks.map(\.newStart) == [1, 22])
        #expect(d.added == 2 && d.removed == 2)
    }

    @Test func replaceAllChangesEveryOccurrenceAndFirstOnlyChangesTheFirst() throws {
        let path = file("foo bar\nfoo baz\nqux\n")
        let all = try #require(FileDiff.proposed(tool: "Edit", input: ["file_path": path, "old_string": "foo", "new_string": "X", "replace_all": true]))
        #expect(all.hunks.flatMap(\.lines).filter { $0.kind == .added }.map(\.text) == ["X bar", "X baz"])
        let first = try #require(FileDiff.proposed(tool: "Edit", input: ["file_path": path, "old_string": "foo", "new_string": "X"]))
        #expect(first.hunks.flatMap(\.lines).filter { $0.kind == .added }.map(\.text) == ["X bar"])
    }

    @Test func editIsPlacedInAFileWithWindowsLineEndings() throws {
        let path = file("a\r\nb\r\nc\r\nd\r\n")
        let d = try #require(FileDiff.proposed(tool: "Edit", input: ["file_path": path, "old_string": "b\nc", "new_string": "b\nX"]))
        #expect(d.added == 1 && d.removed == 1 && d.hunks.first?.oldStart == 1)
    }

    @Test func writingANewFileShowsAllLinesAsCreated() throws {
        let path = temporaryFolder().appendingPathComponent("nuovo.txt").path
        let d = try #require(FileDiff.proposed(tool: "Write", input: ["file_path": path, "content": "hello\nworld\n"]))
        #expect(d.kind == .created && d.removed == 0 && d.added == 2)
        #expect(d.hunks.flatMap(\.lines).compactMap(\.newNumber) == [1, 2])
    }

    @Test func textNotFoundFallsBackToADiffWithoutLineNumbers() throws {
        let d = try #require(FileDiff.proposed(tool: "Edit", input: ["file_path": file("foo bar\n"), "old_string": "nope", "new_string": "X"]))
        #expect(!d.hunks.isEmpty)
        #expect(d.hunks.flatMap(\.lines).allSatisfy { $0.oldNumber == nil && $0.newNumber == nil })
    }

    @Test func binaryFileShowsNoContent() throws {
        let d = try #require(FileDiff.proposed(tool: "Write", input: ["file_path": file("ab\0cd", named: "dati.bin"), "content": "x"]))
        #expect(d.unavailable == .binary && d.hunks.isEmpty)
    }

    @Test func appliedPatchNumbersEachLineFromTheHunkStart() {
        let d = FileDiff.applied(path: "a.txt", isNew: false, patch: [(oldStart: 3, newStart: 3, lines: [" c", "-old d", "+new d", " e", "\\ No newline at end of file", "+f"])], content: nil)
        let lines = d.hunks.flatMap(\.lines)
        #expect(lines.filter { $0.kind == .added }.compactMap(\.newNumber) == [4, 6])
        #expect(lines.filter { $0.kind == .removed }.compactMap(\.oldNumber) == [4])
        #expect(lines.filter { $0.kind == .context }.map { [$0.oldNumber, $0.newNumber] } == [[3, 3], [5, 5]])
    }

    @Test func noNewlineMarkerIsNotShownAsALine() {
        let d = FileDiff.applied(path: "a.txt", isNew: false, patch: [(oldStart: 3, newStart: 3, lines: [" c", "-old d", "+new d", " e", "\\ No newline at end of file", "+f"])], content: nil)
        let lines = d.hunks.flatMap(\.lines)
        #expect(lines.count == 5)
        #expect(!lines.contains { $0.text.contains("No newline") })
    }

    @Test func createdFileWithoutPatchUsesTheContent() {
        let d = FileDiff.applied(path: "n.txt", isNew: true, patch: [], content: "x\ny\n")
        #expect(d.kind == .created && d.added == 2)
        #expect(d.hunks.flatMap(\.lines).compactMap(\.newNumber) == [1, 2])
    }

    @Test func carriageReturnsAreNotPartOfTheShownText() throws {
        let path = file("one\r\ntwo\r\nthree\r\n", named: "crlf.txt")
        let d = try #require(FileDiff.proposed(tool: "Edit", input: ["file_path": path, "old_string": "two", "new_string": "TWO"]))
        let lines = d.hunks.flatMap(\.lines)
        #expect(lines.filter { $0.kind == .removed }.map(\.text) == ["two"])
        #expect(lines.filter { $0.kind == .added }.map(\.text) == ["TWO"])
        #expect(lines.allSatisfy { !$0.text.unicodeScalars.contains("\r") })
    }

    @Test func largeFilesStillCountOnlyTheChangedLines() {
        var new = (0..<6000).map { "row \($0) value" }
        let old = new.joined(separator: "\n") + "\n"
        for k in stride(from: 0, to: 6000, by: 7) { new[k] = "row \(k) CHANGED" }
        let d = FileDiff.compare(old: old, new: new.joined(separator: "\n") + "\n", path: "big.txt", kind: .updated, source: .proposed)
        #expect(d.added == 858)
        #expect(d.removed == 858)
    }
}
