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
            let (status, body) = try await ask("/api/messages?project=\(project)&chat=chat-1", base, key: key)
            #expect(status == 401)
            #expect(!body.contains("Ciao"))
        }
    }

    @Test func aLinkedPhoneReadsListsAndMessages() async throws {
        let (server, project) = try makeServer()
        server.enable()
        defer { server.disable() }
        let base = try await address(server), key = try await pair(server, base)
        #expect(try await ask("/api/overview", base, key: key).1.contains("Prova"))
        #expect(try await ask("/api/chats?project=\(project)", base, key: key).1.contains("chat-1"))
        #expect(try await ask("/api/messages?project=\(project)&chat=chat-1", base, key: key).1.contains("Ciao dal Mac"))
    }

    @Test func onlyListedContentCanBeAskedFor() async throws {
        let (server, project) = try makeServer()
        server.enable()
        defer { server.disable() }
        let base = try await address(server), key = try await pair(server, base)
        for path in ["/api/messages?project=\(project)&chat=segreta", "/api/messages?project=\(project)&chat=../segreta",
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
