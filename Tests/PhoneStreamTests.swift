import Foundation
import Testing
@testable import ClaudeCollection

/// The client of the iPhone at the end of a stream, without the network in between.
@MainActor
private final class Page {
    let chat = RemoteChat(), git = RemoteGit()
    var names: [String] = []
    private var pending: [@MainActor () -> Void] = []
    /// A slow phone takes a piece only when `read` is called.
    var isSlow = false
    private var reader = EventReader()
    var stream: PhoneStream!
    var rows: [String] { git.rows.map(\.subject) }

    init(_ feeds: [PhoneFeed]) {
        stream = PhoneStream(device: "d", write: { [weak self] data, done in
            guard let self else { return }
            for event in reader.read(data) {
                names.append(event.name)
                chat.apply(event)
                git.apply(event)
            }
            if isSlow { pending.append(done) } else { Task { done() } }
        }, onClose: {})
        stream.start(feeds, hello: [:])
    }

    func read() {
        let all = pending
        pending = []
        all.forEach { $0() }
    }
}

@Suite(.timeLimit(.minutes(1))) @MainActor struct PhoneStreamTests {
    private func content(_ path: String, manager: ChatManager? = nil, list: @escaping @Sendable (String) -> [ChatFile] = { _ in [] }) -> (PhoneContent, String) {
        let project = Project(name: "Prova", path: path, root: "/", location: "", isContainer: false, chats: [])
        return (PhoneContent(source: PhoneSource(projects: { [project] }, manager: manager, listChats: list, chatFolder: temporaryFolder().path)), PhoneContent.id(path))
    }

    @Test(arguments: [false, true]) func theNewsGiveTheSameStateAsANewSnapshot(isSlow: Bool) async throws {
        let world = FakeWorld(), path = temporaryFolder().path
        let manager = ChatManager(defaults: temporaryDefaults(), locate: { nil }, makeBackend: { _, _, _, _ in world.backend })
        let chat = manager.open(path: path, session: nil, installation: ClaudeInstallation(binary: existingProgram, environment: [:], version: "2.1.358"))
        world.transports[0].becomeReady()
        let (content, project) = content(path, manager: manager), values = ["view": "chat", "project": project, "chat": chat.id, "count": "3"]
        let page = Page(try #require(content.feeds(values)))
        page.isSlow = isSlow
        for name in ["turno-semplice", "comando-con-consenso", "modifica-con-diff", "interruzione"] {
            chat.send("vai")
            for (i, event) in try fixture(name).enumerated() {
                world.transports[0].onEvents([event])
                if i % 7 == 0 { try await Task.sleep(for: .milliseconds(i % 3 == 0 ? 45 : 5)); if i % 14 == 0 { page.read() } }
            }
        }
        chat.send("racconta")
        for n in 0..<20 {
            world.transports[0].onEvents([.textDelta("parolà \(n) \u{1F600} ")])
            try await Task.sleep(for: .milliseconds(20))
            if n % 5 == 0 { page.read() }
        }
        page.isSlow = false
        page.read()
        #expect(page.names.contains("chat.text"))
        try await Task.sleep(for: .milliseconds(200))
        let fresh = Page(try #require(content.feeds(values)))
        #expect(await eventually { !fresh.chat.items.isEmpty })
        #expect(chat.items.count > 3 && fresh.chat.items.count == 3)
        #expect(Array(page.chat.items.suffix(3)) == fresh.chat.items)
        #expect(page.chat.fields.isSame(as: fresh.chat.fields) && page.chat.clawd as NSDictionary == fresh.chat.clawd as NSDictionary)
        page.stream.close()
        fresh.stream.close()
    }

    /// A chat that runs in a terminal is followed from its file.
    @Test func aChatOutsideTheAppIsFollowed() async throws {
        let folder = temporaryFolder(), path = "/prova-telefono", place = folder.appendingPathComponent(ChatFolders.name(of: path))
        try FileManager.default.createDirectory(at: place, withIntermediateDirectories: true)
        let file = place.appendingPathComponent("c1.jsonl")
        func line(_ n: Int) -> Data { Data((#"{"type":"user","uuid":"u\#(n)","timestamp":"2026-01-01T10:00:00.000Z","message":{"role":"user","content":"Messaggio \#(n)"}}"# + "\n").utf8) }
        try line(1).write(to: file)
        let project = Project(name: "Prova", path: path, root: "/", location: "", isContainer: false, chats: [])
        let content = PhoneContent(source: PhoneSource(projects: { [project] }, listChats: { _ in [ChatFile(url: file, modified: .now, sizeBytes: 1)] }, chatFolder: folder.path))
        let page = Page(try #require(content.feeds(["view": "chat", "project": PhoneContent.id(path), "chat": "c1"])))
        #expect(await eventually { page.chat.items.count == 1 })
        try await Task.sleep(for: .milliseconds(500)) // the system tells late about what happened just before watching
        let handle = try FileHandle(forWritingTo: file)
        try handle.seekToEnd()
        try handle.write(contentsOf: line(2))
        try handle.close()
        for _ in 0..<300 where page.chat.items.count < 2 { try await Task.sleep(for: .milliseconds(10)) }
        #expect(page.chat.items.compactMap { if case .user(let text, _, _, _) = $0.content { text } else { nil } } == ["Messaggio 1", "Messaggio 2"])
        #expect(page.names.count { $0 == "chat.snapshot" } == 1)
        page.stream.close()
    }

    /// A file with passwords usually is hidden and not in Git: neither its name nor its content may leave the Mac.
    @Test func hiddenFilesOutsideGitAreLeftOut() async throws {
        let repo = try TemporaryRepository()
        try repo.write("a", to: ".gitignore")
        try repo.commit("uno")
        for name in [".gitignore", ".env", "x/.chiave", "visibile.txt"] { try repo.write("SEGRETO", to: name) }
        let (content, project) = content(repo.path)
        for change in ["", ".env", "x/.chiave"] {
            let all = await content.answer("/api/git", ["project": project])
            let changes = ((try JSONSerialization.jsonObject(with: all.body) as? JSONObject)?["fields"] as? JSONObject)?["changes"] as? [JSONObject] ?? []
            #expect(changes.compactMap { $0["path"] as? String }.sorted() == [".gitignore", "visibile.txt"])
            let id = (changes.first { $0["path"] as? String == "visibile.txt" }?["id"] as? String ?? "").replacingOccurrences(of: "visibile.txt", with: change)
            #expect(await content.answer("/api/git", ["project": project, "change": id]).status.hasPrefix("404"))
        }
    }

    @Test func aCommitMadeElsewhereArrives() async throws {
        let repo = try TemporaryRepository()
        try repo.commit("uno")
        let (content, project) = content(repo.path)
        let page = Page(try #require(content.feeds(["view": "git", "project": project])))
        for _ in 0..<500 where page.rows.isEmpty { try await Task.sleep(for: .milliseconds(10)) }
        try await Task.sleep(for: .milliseconds(500))
        try repo.commit("due")
        for _ in 0..<800 where page.rows.count < 2 { try await Task.sleep(for: .milliseconds(10)) }
        #expect(page.rows == ["due", "uno"])
        page.stream.close()
    }

    /// Fetching writes thousands of objects, and each command of Git takes locks: reading at each would never end.
    @Test func onlyTheStateOfGitCausesAReading() {
        for path in ["HEAD", "index", "refs/heads/main", "packed-refs", "logs/HEAD", "MERGE_HEAD", "rebase-merge/done"] { #expect(GitRepository.isState(path), "\(path)") }
        for path in ["objects/ab/cdef", "index.lock", "refs/heads/main.lock", "logs/refs/heads/main", "COMMIT_EDITMSG"] { #expect(!GitRepository.isState(path), "\(path)") }
    }
}

private extension RemoteChatFields {
    /// Apart from `hasOlder`: the older page has more items than the new one asks for.
    func isSame(as other: Self) -> Bool {
        func parts(_ f: Self) -> [String: String] {
            Dictionary(uniqueKeysWithValues: Mirror(reflecting: f).children.compactMap { c in c.label.map { ($0, "\(c.value)") } }.filter { $0.0 != "hasOlder" })
        }
        return parts(self) == parts(other)
    }
}
