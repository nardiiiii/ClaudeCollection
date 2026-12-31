import Foundation
import Testing
@testable import ClaudeCollection

@Suite struct SessionScannerTests {
    @Test func encodesEveryNonAlphanumericCharacter() {
        #expect(SessionScanner.encode("/Users/me/Il mio.progetto_è") == "-Users-me-Il-mio-progetto--")
    }

    #if !ENGINE
    @Test func quotesForTheShell() {
        #expect(Launcher.shellQuote("l'app") == "'l'\\''app'")
    }
    #endif
}

@Suite struct ChatTitleTests {
    @Test func aNewNameIsAddedWithoutTouchingTheConversation() throws {
        let file = temporaryFolder().appendingPathComponent("c1.jsonl")
        // The last line has no end, as after a crash.
        let before = #"{"type":"custom-title","customTitle":"Vecchio","sessionId":"c1"}"# + "\n" + #"{"type":"user","message":{"content":"ciao"}}"#
        try Data(before.utf8).write(to: file)
        let date = Date(timeIntervalSince1970: 1_700_000_000)
        try FileManager.default.setAttributes([.modificationDate: date], ofItemAtPath: file.path)
        let title = #"Perché "a/b" \ è 👍"#
        try ChatTitle.save(title, session: "c1", to: file)
        #expect(SessionScanner.readMeta(file).title == title)
        let text = String(decoding: try Data(contentsOf: file), as: UTF8.self)
        #expect(text.hasPrefix(before + "\n" + #"{"type":"custom-title","customTitle":"#) && text.hasSuffix("\n"))
        #expect(Paths.facts(file)?.modified == date)
    }
}

@Suite struct ToolDescriptionTests {
    @Test func showsProjectFilesWithTheirRelativePath() {
        #if os(Windows)
        #expect(ToolDescription.displayPath("c:/p/alfa/src/a.swift", project: "C:\\p\\Alfa") == "src\\a.swift")
        #else
        #expect(ToolDescription.displayPath("/p/alfa/src/a.swift", project: "/p/alfa") == "src/a.swift")
        #expect(ToolDescription.displayPath("/p/alfabeto/a.swift", project: "/p/alfa") == "/p/alfabeto/a.swift")
        #endif
        #if canImport(Darwin)
        #expect(ToolDescription.displayPath("/private/tmp/a.swift", project: "/tmp") == "a.swift")
        #endif
    }
}

@Suite struct FolderTests {
    @Test func aRenamedFolderTakesOnlyItsContentAlong() {
        let s = Paths.separator
        let old = Paths.native(URL(fileURLWithPath: "/lavoro/app")), new = Paths.native(URL(fileURLWithPath: "/lavoro/sito"))
        #expect(Paths.moved(old, from: old, to: new) == new)
        #expect(Paths.moved(old + s + "web", from: old, to: new) == new + s + "web")
        #expect(Paths.moved(old + "2", from: old, to: new) == old + "2")
    }

    @Test func aFolderIsNeverCopiedIntoItself() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let inner = folder.appendingPathComponent("dentro")
        try FileManager.default.createDirectory(at: inner, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        #expect(throws: CopyIntoItselfError.self) { try FileOps.copy([folder], into: folder) }
        #expect(throws: CopyIntoItselfError.self) { try FileOps.copy([folder], into: inner) }
        #expect(try FileManager.default.contentsOfDirectory(atPath: inner.path).isEmpty)
    }
}

@Suite struct FileSearchTests {
    private func project(_ files: [String]) throws -> URL {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        for file in files {
            let url = root.appendingPathComponent(file)
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data().write(to: url)
        }
        return root
    }

    /// The same rules whether the names are in memory or, in a huge project, still on the disk.
    @Test(arguments: [FileIndex.limit, 2]) func findsNamesButNotInHiddenOrGeneratedFolders(limit: Int) async throws {
        let root = try project(["a/b/Perche\u{301} Nota.txt", "node_modules/nota.js", ".nascosta/nota.txt", "nota.md", "altro.txt"])
        defer { try? FileManager.default.removeItem(at: root) }
        let search = FileSearch(limit: limit)
        #expect(await search.results("NOTA", in: root.path, showHidden: false, reread: true).map(\.name).first == "nota.md")
        #expect(await search.results("NOTA", in: root.path, showHidden: false, reread: false).count == 2)
        #expect(await search.results("perch\u{e9}", in: root.path, showHidden: false, reread: false).count == 1)
        #expect(await search.results("nota", in: root.path, showHidden: true, reread: false).count == 3)
    }

    /// Reading the disk at each letter is what the index avoids; not reading it after a change would hide new files.
    @Test func readsTheDiskAgainOnlyWhenAsked() async throws {
        let root = try project(["uno.txt"])
        defer { try? FileManager.default.removeItem(at: root) }
        let search = FileSearch()
        #expect(await search.results("txt", in: root.path, showHidden: false, reread: false).count == 1)
        try Data().write(to: root.appendingPathComponent("due.txt"))
        #expect(await search.results("txt", in: root.path, showHidden: false, reread: false).count == 1)
        #expect(await search.results("txt", in: root.path, showHidden: false, reread: true).count == 2)
    }

    @Test func aGeneratedFolderMattersOnlyWhenItAppearsOrGoes() {
        let s = Paths.separator
        #expect(FileIndex.matters("src\(s)a.txt", namesChanged: false))
        #expect(FileIndex.matters("web\(s)node_modules", namesChanged: true))
        #expect(!FileIndex.matters(".git", namesChanged: false))
        #expect(!FileIndex.matters("web\(s)node_modules\(s)x\(s)a.js", namesChanged: true))
    }
}
