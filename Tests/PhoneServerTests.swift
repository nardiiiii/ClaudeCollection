import Foundation
import Testing
@testable import ClaudeCollection

@MainActor
@Suite struct PhoneServerTests {
    private final class Network { var address: String? = "127.0.0.1" }
    private let network = Network()
    private let defaults = UserDefaults(suiteName: "phone-tests-\(UUID().uuidString)")!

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
        let network = network
        let server = PhoneServer(webFolder: folder, defaults: defaults, port: 0, address: { network.address },
                                 source: PhoneSource(projects: { [project] }, listChats: { _ in [file] }))
        return (server, PhoneContent.id(project.path))
    }

    private func address(_ server: PhoneServer) async throws -> URL {
        for _ in 0..<100 {
            if case .on(let url) = server.state { return url }
            try await Task.sleep(for: .milliseconds(20))
        }
        throw CocoaError(.featureUnsupported)
    }

    private func ask(_ path: String, _ base: URL, key: String?, method: String = "GET") async throws -> (Int, String) {
        var r = URLRequest(url: try #require(URL(string: path, relativeTo: base)))
        r.httpMethod = method
        if let key { r.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization") }
        let (data, response) = try await URLSession(configuration: .ephemeral).data(for: r)
        return ((response as? HTTPURLResponse)?.statusCode ?? 0, String(decoding: data, as: UTF8.self))
    }

    private func pair(_ server: PhoneServer, _ base: URL) async throws -> String {
        let code = try #require(server.pairing?.fragment)
        let body = try await ask("/api/pair", base, key: code, method: "POST").1
        return try #require((try JSONSerialization.jsonObject(with: Data(body.utf8)) as? [String: String])?["key"])
    }

    @Test func withoutAKeyNothingIsShown() async throws {
        let (server, project) = try makeServer()
        server.enable()
        defer { server.disable() }
        let base = try await address(server), code = try #require(server.pairing?.fragment)
        for key in [nil, "", "sbagliata", code] {
            for path in ["/api/chats?project=\(project)", "/api/live?view=chat&project=\(project)&chat=chat-1", "/api/action?id=\(String(repeating: "a", count: 32))"] {
                let (status, body) = try await ask(path, base, key: key)
                #expect(status == 401, "\(path)")
                #expect(!body.contains("Ciao"))
            }
        }
    }

    /// The events of a stream until one makes `isLast` true, or it ends.
    private func events(_ path: String, _ base: URL, key: String, until isLast: (String) async throws -> Bool) async throws -> [String] {
        var r = URLRequest(url: try #require(URL(string: path, relativeTo: base)))
        r.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
        let (bytes, _) = try await URLSession(configuration: .ephemeral).bytes(for: r)
        var found: [String] = []
        for try await line in bytes.lines where line.hasPrefix("event: ") || line.hasPrefix("data: ") {
            found.append(line)
            if try await isLast(line) { break }
        }
        return found
    }

    @Test func revokingAPhoneClosesItsStream() async throws {
        let (server, project) = try makeServer()
        server.enable()
        defer { server.disable() }
        let base = try await address(server), key = try await pair(server, base)
        let all = try await events("/api/live?view=chat&project=\(project)&chat=chat-1", base, key: key) {
            if $0.contains("Ciao dal Mac") { server.revoke(server.devices[0]) }
            return false
        }
        #expect(all.first == "event: hello")
        #expect(all.suffix(2) == ["event: bye", #"data: {"reason":"revoked"}"#])
    }

    /// Another site may give its own name the address of the Mac: its pages would then share ours.
    @Test func onlyItsOwnAddressIsAnswered() async throws {
        let (server, _) = try makeServer()
        server.enable()
        defer { server.disable() }
        let base = try await address(server), key = try await pair(server, base)
        let port = try #require(base.port)
        let other = try #require(URL(string: "http://localhost:\(port)/"))
        for path in ["/", "/api/overview", "/api/live?view=none"] { #expect(try await ask(path, other, key: key).0 == 421, "\(path)") }
    }

    @Test func phonesLinkedBeforeCanWriteUntilTheMacSaysNo() async throws {
        let old = #"[{"id":"d1","name":"iPhone","added":0,"keyDigest":"\#(Digest.hex(Data("chiave".utf8), bytes: 32))"}]"#
        defaults.set(Data(old.utf8), forKey: "phoneDevices")
        let (server, _) = try makeServer()
        #expect(server.needsWriteNotice && server.devices[0].canWrite)
        server.enable()
        defer { server.disable() }
        let base = try await address(server)
        func write() async throws -> Int {
            var r = URLRequest(url: base.appendingPathComponent("api/action"))
            r.httpMethod = "POST"
            r.setValue("Bearer chiave", forHTTPHeaderField: "Authorization")
            r.setValue("application/json", forHTTPHeaderField: "Content-Type")
            r.httpBody = Data(#"{"id":"\#((0..<32).map { _ in "0123456789abcdef".randomElement().map(String.init) ?? "" }.joined())","name":"nulla"}"#.utf8)
            return (try await URLSession(configuration: .ephemeral).data(for: r).1 as? HTTPURLResponse)?.statusCode ?? 0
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
        let base = try await address(server), key = try await pair(server, base)
        #expect(try await ask("/api/overview", base, key: key).1.contains("Prova"))
        #expect(try await ask("/api/chats?project=\(project)", base, key: key).1.contains("chat-1"))
    }

    @Test func onlyListedContentCanBeAskedFor() async throws {
        let (server, project) = try makeServer()
        server.enable()
        defer { server.disable() }
        let base = try await address(server), key = try await pair(server, base)
        for path in ["/api/live?view=chat&project=\(project)&chat=segreta", "/api/live?view=chat&project=\(project)&chat=../segreta",
                     "/api/chats?project=/prova", "/segreta.jsonl", "/%2e%2e/segreta.jsonl"] {
            #expect(try await ask(path, base, key: key).0 == 404, "\(path)")
        }
        #expect(try await ask("/api/overview", base, key: key, method: "POST").0 == 405)
    }

    @Test func aCodeLinksOnlyOnePhone() async throws {
        let (server, _) = try makeServer()
        server.enable()
        defer { server.disable() }
        let base = try await address(server), code = try #require(server.pairing?.fragment)
        #expect(try await ask("/api/pair", base, key: code, method: "POST").0 == 200)
        #expect(try await ask("/api/pair", base, key: code, method: "POST").0 == 401)
        #expect(server.devices.count == 1)
    }

    @Test func aPhoneIsRememberedUntilRevoked() async throws {
        let (first, _) = try makeServer()
        first.enable()
        let key = try await pair(first, try await address(first))
        #expect(!String(decoding: try #require(defaults.data(forKey: "phoneDevices")), as: UTF8.self).contains(key))

        let (second, _) = try makeServer() // the app opened again
        second.resume()
        defer { first.disable(); second.disable() }
        let base = try await address(second)
        #expect(try await ask("/api/overview", base, key: key).0 == 200)
        second.revoke(try #require(second.devices.first))
        #expect(try await ask("/api/overview", base, key: key).0 == 401)
    }

    @Test func onAnotherNetworkItDoesNotListen() async throws {
        let (first, _) = try makeServer()
        first.enable()
        _ = try await address(first)
        network.address = "10.0.0.7"
        let (second, _) = try makeServer()
        second.resume()
        defer { first.disable(); second.disable() }
        #expect(second.state == .waiting(expected: "127.0.0.1"))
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
}

private extension String {
    func repeated(_ n: Int) -> String { String(repeating: self, count: n) }
}
