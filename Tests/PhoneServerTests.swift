import Foundation
import Testing
@testable import ClaudeCollection

/// What a linked phone may see and do. Who may link, and how, is in `PhoneLinkTests`.
@MainActor
@Suite struct PhoneServerTests {
    private let defaults = UserDefaults(suiteName: "phone-tests-\(UUID().uuidString)")!
    private let identityFile = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).appendingPathComponent("identity")

    /// One project with one chat, plus a file that no list mentions.
    private func makeServer() throws -> (PhoneServer, project: String) {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let line = #"{"type":"user","uuid":"u1","timestamp":"2026-01-01T10:00:00.000Z","message":{"role":"user","content":"Ciao dal Mac"}}"# + "\n"
        let chat = folder.appendingPathComponent("chat-1.jsonl")
        try Data(line.utf8).write(to: chat)
        try Data(line.utf8).write(to: folder.appendingPathComponent("segreta.jsonl"))
        let file = ChatFile(url: chat, modified: .now, sizeBytes: Int64(line.utf8.count))
        let project = Project(name: "Prova", path: "/prova", root: "/", location: "", isContainer: false, chats: [file])
        let server = PhoneServer(defaults: defaults, identityFile: identityFile, port: 0, networks: { [LocalNetwork(address: IPv4("127.0.0.1")!, prefix: 24)] },
                                 source: PhoneSource(projects: { [project] }, listChats: { _ in [file] }))
        return (server, PhoneContent.id(project.path))
    }

    /// Where the Mac is, once it listens.
    private func host(_ server: PhoneServer) async throws -> (MacHost, code: String) {
        for _ in 0..<200 where server.state != .on { try await Task.sleep(for: .milliseconds(20)) }
        server.startPairing()
        let code = try #require(server.pairing)
        return (MacHost(address: code.address, port: code.port, identity: code.identity), code.code)
    }

    private func ask(_ path: String, _ host: MacHost, key: String, method: String = "GET", body: String = "") async throws -> (Int, String) {
        let request = MacRequest(method: method, target: path, key: key, headers: body.isEmpty ? [:] : ["Content-Type": "application/json"], body: Data(body.utf8))
        let (status, data) = try await MacConnection.ask(host, request, within: 5)
        return (status, String(decoding: data, as: UTF8.self))
    }

    private func pair(_ server: PhoneServer) async throws -> (MacHost, key: String) {
        let (host, code) = try await host(server)
        let body = try await ask("/api/pair", host, key: code, method: "POST").1
        return (host, try #require((try JSONSerialization.jsonObject(with: Data(body.utf8)) as? [String: Any])?["key"] as? String))
    }

    @Test func aPhoneWritesUntilTheMacSaysNo() async throws {
        let (server, _) = try makeServer()
        server.enable()
        defer { server.disable() }
        let (host, key) = try await pair(server)
        func write() async throws -> Int {
            let id = (0..<32).map { _ in "0123456789abcdef".randomElement().map(String.init) ?? "" }.joined()
            return try await ask("/api/action", host, key: key, method: "POST", body: #"{"id":"\#(id)","name":"nulla"}"#).0
        }
        #expect(try await write() == 200)
        server.setWriting(false, for: server.devices[0])
        #expect(try await write() == 403)
        let (again, _) = try makeServer() // the app opened again
        #expect(again.devices[0].canWrite == false)
    }

    @Test func thePartsOfAFileGiveTheWholeOfIt() throws {
        for text in ["uno\ndue\ntre\n", "senza a capo finale\nfine", "àèì\u{1F600}ò".repeated(40), "", "\n\n\n"] {
            let data = Data(text.utf8)
            for length in [5, 7, 64] {
                var joined = "", offset: Int? = 0
                while let from = offset {
                    let part = try #require(PhoneText.part(of: data, from: from, length: length))
                    #expect(part.firstLine == Data(joined.utf8).count { $0 == 10 } + 1)
                    joined += part.text
                    offset = part.next
                }
                #expect(joined == text)
                let last = try #require(PhoneText.part(of: data, from: nil, length: length))
                #expect(text.hasSuffix(last.text) && last.next == nil)
            }
        }
    }

    /// Commands write while they are read: the last character may have only some of its bytes.
    @Test func theOutputOfACommandArrivesOnceAndWhole() throws {
        let file = temporaryFolder().appendingPathComponent("output"), all = Array("prima\nperché \u{1F600}\n".utf8)
        var read = "", end: Int?
        for count in 1...all.count {
            try Data(all[..<count]).write(to: file)
            let part = try #require(PhoneText.tail(file, after: end))
            #expect(part.isAppend || read.isEmpty)
            read += part.text
            end = part.end
        }
        #expect(read == String(decoding: all, as: UTF8.self))
    }

    @Test func changesOfHiddenFilesAreNotEvenMentioned() {
        #expect(PhoneFilesFeed.isShown("src/a.swift", true))
        for path in [".env", "src/.segreto", ".git/index", "src/.x/a.txt"] { #expect(!PhoneFilesFeed.isShown(path, true), "\(path)") }
    }

    @Test func aLinkedPhoneReadsTheLists() async throws {
        let (server, project) = try makeServer()
        server.enable()
        defer { server.disable() }
        let (host, key) = try await pair(server)
        #expect(try await ask("/api/overview", host, key: key).1.contains("Prova"))
        #expect(try await ask("/api/chats?project=\(project)", host, key: key).1.contains("chat-1"))
    }

    @Test func onlyListedContentCanBeAskedFor() async throws {
        let (server, project) = try makeServer()
        server.enable()
        defer { server.disable() }
        let (host, key) = try await pair(server)
        for path in ["/api/live?view=chat&project=\(project)&chat=segreta", "/api/live?view=chat&project=\(project)&chat=../segreta",
                     "/api/chats?project=/prova", "/", "/segreta.jsonl", "/%2e%2e/segreta.jsonl"] {
            #expect(try await ask(path, host, key: key).0 == 404, "\(path)")
        }
        #expect(try await ask("/api/overview", host, key: key, method: "POST").0 == 405)
    }

    @Test func aPhoneIsRememberedUntilRevoked() async throws {
        let (first, _) = try makeServer()
        first.enable()
        let key = try await pair(first).key
        #expect(!String(decoding: try #require(defaults.data(forKey: "phoneDevices")), as: UTF8.self).contains(key))

        let (second, _) = try makeServer() // the app opened again
        second.resume()
        defer { first.disable(); second.disable() }
        let host = try await host(second).0
        #expect(try await ask("/api/overview", host, key: key).0 == 200)
        second.revoke(try #require(second.devices.first))
        #expect(try await ask("/api/overview", host, key: key).0 == 401)
    }

    @Test func hiddenFilesAndLinksThatLeadOutsideAreRefused() throws {
        let fm = FileManager.default, base = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString), project = base.appendingPathComponent("progetto")
        try fm.createDirectory(at: project.appendingPathComponent(".git"), withIntermediateDirectories: true)
        for name in ["../fuori.txt", ".env", ".git/config", "dentro.txt"] { try Data("x".utf8).write(to: project.appendingPathComponent(name)) }
        try fm.createSymbolicLink(at: project.appendingPathComponent("uscita"), withDestinationURL: base)
        try fm.createSymbolicLink(at: project.appendingPathComponent("chiave"), withDestinationURL: project.appendingPathComponent(".env"))
        #expect(PhoneContent.resolve("dentro.txt", in: project.path) != nil)
        for path in ["../fuori.txt", ".env", ".git/config", "uscita/fuori.txt", "chiave", "dentro.txt\0.png", "manca.txt"] {
            #expect(PhoneContent.resolve(path, in: project.path) == nil, "\(path)")
        }
    }

    /// The name of a commit becomes an argument of Git, where an option could write files.
    @Test func gitReceivesOnlyCommitsOfTheList() async throws {
        let fm = FileManager.default, folder = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        for arguments in [["init", "-q"], ["-c", "user.name=a", "-c", "user.email=a@b", "commit", "-q", "--allow-empty", "-m", "Primo"]] {
            let p = Process()
            p.executableURL = URL(fileURLWithPath: "/usr/bin/git")
            p.arguments = ["-C", folder.path] + arguments
            try p.run()
            p.waitUntilExit()
        }
        let project = Project(name: "Prova", path: folder.path, root: "/", location: "", isContainer: false, chats: [])
        let content = PhoneContent(source: PhoneSource(projects: { [project] })), id = PhoneContent.id(project.path)
        let output = folder.appendingPathComponent("scritto").path
        #expect(await content.answer("/api/git", ["project": id, "commit": "--output=\(output)"]).status.hasPrefix("404"))
        #expect(!fm.fileExists(atPath: output))
        let list = await content.answer("/api/git", ["project": id])
        #expect(String(decoding: list.body, as: UTF8.self).contains("Primo"))
    }

    /// Installed apps are weeks older than the Mac and read these fields: taking one away breaks them without a word. New ones are fine.
    @Test func whatTheFirstAppReadsIsStillSent() async throws {
        let repo = try TemporaryRepository()
        try repo.write("uno\n", to: "testo.txt")
        try repo.commit("Primo")
        try repo.write("due\n", to: "testo.txt")
        let project = Project(name: "Prova", path: repo.path, root: "/", location: "", isContainer: false, chats: [])
        let chat = temporaryFolder().appendingPathComponent("chat-1.jsonl")
        try Data((#"{"type":"user","uuid":"u1","timestamp":"2026-01-01T10:00:00.000Z","message":{"role":"user","content":"Ciao"}}"# + "\n").utf8).write(to: chat)
        let content = PhoneContent(source: PhoneSource(projects: { [project] }, listChats: { _ in [ChatFile(url: chat, modified: .now, sizeBytes: 1)] }))
        func ask(_ path: String, _ values: [String: String] = [:]) async throws -> Any {
            try JSONSerialization.jsonObject(with: await content.answer(path, values.merging(["project": PhoneContent.id(repo.path)]) { $1 }).body)
        }
        func check(_ found: Any?, has names: String, _ what: String) {
            let missing = Set(names.split(separator: " ").map(String.init)).subtracting((found as? JSONObject ?? [:]).keys)
            #expect(missing.isEmpty, "\(what)")
        }
        let overview = try #require(try await ask("/api/overview") as? JSONObject)
        check(overview, has: "accent projects rows favorites limits", "elenco")
        check((overview["projects"] as? JSONObject)?.values.first, has: "name path isContainer chats isFavorite location inside date activity", "progetto")
        check((overview["rows"] as? [Any])?.first, has: "key name depth project", "riga")
        check((try await ask("/api/chats") as? [Any])?.first, has: "id title last date activity", "chat")
        check((try await ask("/api/files", ["path": ""]) as? [Any])?.first, has: "name path isDirectory size date version", "file")
        check((try await ask("/api/search", ["text": "testo"]) as? [Any])?.first, has: "name path isDirectory size date version", "ricerca")
        check(try await ask("/api/file", ["path": "testo.txt"]), has: "kind text firstLine continuesLine start next version", "testo")

        let git = try #require(try await ask("/api/git") as? JSONObject), fields = git["fields"] as? JSONObject
        check(fields, has: "phase error problem repository isInside head upstream operation changes fileCount history", "Git")
        check((fields?["changes"] as? [Any])?.first, has: "id path name folder group kind oldPath added removed isBinary", "modifica")
        let commit = try #require((git["rows"] as? [JSONObject])?.last)
        check(commit, has: "id subject author date refs lane color width incoming outgoing", "commit")
        let id = try #require(commit["id"] as? String)
        let opened = (try await ask("/api/git", ["commit": id]) as? JSONObject)?["fields"] as? JSONObject
        check(opened?["commit"], has: "id parents author email date message isMerge files", "commit aperto")
        let change = try #require((fields?["changes"] as? [JSONObject])?.first?["id"] as? String)
        let difference = (try await ask("/api/git", ["change": change]) as? JSONObject)?["fields"] as? JSONObject
        check(difference?["changeContent"], has: "kind diff", "differenze")
    }
}

private extension String {
    func repeated(_ n: Int) -> String { String(repeating: self, count: n) }
}
