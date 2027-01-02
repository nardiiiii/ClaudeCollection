import Foundation
import Testing
@testable import ClaudeCollection

/// Files that a phone attaches to its messages.
@MainActor
@Suite struct PhoneUploadsTests {
    private let waiting = temporaryFolder(), attachments = temporaryFolder()
    private let id = String(repeating: "a", count: 32)

    private func piece(_ id: String, _ offset: Int, of size: Int, name: String = "foto.jpg") throws -> PhoneUploads.Piece {
        try #require(PhoneUploads.Piece(["id": id, "name": name, "size": String(size), "offset": String(offset)]))
    }
    private func received(_ a: PhoneServer.Answer) -> Int? { ((try? JSONSerialization.jsonObject(with: a.body)) as? JSONObject)?["received"] as? Int }
    private func makeUploads(free: Int = .max) -> PhoneUploads { PhoneUploads(folder: waiting, attachments: attachments, freeSpace: { _ in free }) }

    @Test func aFileGoesOnFromWhereItStoppedAndNeverGetsAPieceTwice() throws {
        let uploads = makeUploads()
        #expect(received(uploads.receive(try piece(id, 0, of: 6), Data("abc".utf8), device: "d1")) == 3)
        let again = uploads.receive(try piece(id, 0, of: 6), Data("abc".utf8), device: "d1")
        #expect(again.status.hasPrefix("409") && received(again) == 3)
        #expect(throws: EngineError.self) { try uploads.take([id], device: "d1") }
        // The app of the Mac opened again, and the phone asks where it was.
        let later = makeUploads()
        #expect(received(later.receive(try piece(id, 0, of: 6), Data(), device: "d1")) == 3)
        #expect(received(later.receive(try piece(id, 3, of: 6), Data("def".utf8), device: "d1")) == 6)
        #expect(throws: EngineError.self) { try later.take([id], device: "d2") }
        #expect(try String(contentsOf: #require(later.take([id], device: "d1").first).url, encoding: .utf8) == "abcdef")
    }

    @Test func anAttachmentNeverTakesThePlaceOfAnotherNorLeavesItsFolder() throws {
        let uploads = makeUploads()
        try Data("prima".utf8).write(to: attachments.appendingPathComponent("foto.jpg"))
        #expect(received(uploads.receive(try piece(id, 0, of: 1, name: "../../\"foto.jpg"), Data("x".utf8), device: "d1")) == 1)
        let url = try #require(try uploads.take([id], device: "d1").first).url
        #expect(realPath(url.deletingLastPathComponent().path) == realPath(attachments.path))
        #expect(MessageAttachments.canAttach(url))
        #expect(try String(contentsOf: attachments.appendingPathComponent("foto.jpg"), encoding: .utf8) == "prima")
    }

    @Test func whatWouldFillTheDiskIsRefused() throws {
        #expect(makeUploads(free: 1 << 20).refusal(try piece(id, 0, of: 10), length: 10, device: "d1")?.status.hasPrefix("507") == true)
        let uploads = makeUploads()
        for n in 0..<10 { #expect(received(uploads.receive(try piece(String(format: "%032x", n), 0, of: PhoneUploads.maxFile), Data(), device: "d1")) == 0) }
        #expect(uploads.refusal(try piece(id, 0, of: 1), length: 1, device: "d1")?.status.hasPrefix("413") == true)
    }

    // MARK: With a real link

    private func link(_ world: FakeWorld, _ folder: String) async throws -> (PhoneServer, MacSession, ChatManager) {
        let defaults = temporaryDefaults()
        let manager = ChatManager(defaults: defaults, locate: { ClaudeInstallation(binary: existingProgram, environment: [:], version: "2.1.358") }, makeBackend: { _, _, _, _ in world.backend })
        FolderTrust.trust(folder, defaults: defaults)
        let project = Project(name: "Prova", path: folder, root: "/", location: "", isContainer: false, chats: [])
        let server = PhoneServer(defaults: defaults, identityFile: temporaryFolder().appendingPathComponent("identity"), port: 0,
                                 networks: { [LocalNetwork(address: IPv4("127.0.0.1")!, prefix: 30)] },
                                 source: PhoneSource(projects: { [project] }, manager: manager, listChats: { _ in [] }, chatFolder: temporaryFolder().path), uploads: makeUploads())
        server.enable()
        #expect(await eventually { server.state == .on })
        server.startPairing()
        let code = try #require(server.pairing), host = MacHost(address: code.address, port: code.port, identity: code.identity)
        let (_, body) = try await MacConnection.ask(host, MacRequest(method: "POST", target: "/api/pair", key: code.code), within: 5)
        let key = try #require(JSONDecoder().decode(MacSession.About.self, from: body).key)
        let session = MacSession(KnownMac(identity: code.identity, key: key, port: code.port, address: code.address, networks: [], name: "Mac"))
        session.onLost = { $0.found(at: code.address) }
        session.activate()
        #expect(await eventually { session.canWrite && session.isLinked })
        return (server, session, manager)
    }

    @Test func aMessageLeavesWithItsFilesOnlyOnceTheyHaveArrivedWhole() async throws {
        let world = FakeWorld(), folder = realPath(temporaryFolder().path), drafts = temporaryFolder()
        let (server, session, manager) = try await link(world, folder)
        defer { session.deactivate(); server.disable() }
        let chat = manager.open(path: folder, session: nil, installation: ClaudeInstallation(binary: existingProgram, environment: [:], version: "2.1.358"))
        world.transports[0].becomeReady()
        // More than one piece, and not a round number of them.
        let bytes = Data((0..<(Uploads.piece * 2 + 777)).map { UInt8(truncatingIfNeeded: $0 &* 31) }), source = temporaryFolder().appendingPathComponent("origine")
        try bytes.write(to: source)
        try Data("nota".utf8).write(to: URL(fileURLWithPath: folder).appendingPathComponent("nota.txt"))

        let writer = ChatWriter(session: session, project: PhoneContent.id(folder), chat: chat.id, text: "guarda", folder: drafts)
        writer.attach([try Attachment.adopt(source, name: "dati.bin", into: drafts), .inProject("nota.txt", name: "nota.txt", size: 4)])
        #expect(!writer.canSend)
        #expect(await eventually { writer.canSend })
        await writer.send()
        #expect(writer.problem == nil && writer.attachments.isEmpty)
        let (text, files) = MessageAttachments.split(try #require(world.transports[0].messages.first))
        #expect(text == "guarda" && files.map(\.lastPathComponent) == ["dati.bin", "nota.txt"])
        #expect(try Data(contentsOf: #require(files.first)) == bytes)
        #expect(try FileManager.default.contentsOfDirectory(atPath: drafts.path).isEmpty)
    }

    @Test func aFileOfTheProjectArrivesWholeAndHiddenOnesNever() async throws {
        let folder = realPath(temporaryFolder().path), root = URL(fileURLWithPath: folder), outside = temporaryFolder().appendingPathComponent("segreto.txt")
        let (server, session, _) = try await link(FakeWorld(), folder)
        defer { session.deactivate(); server.disable() }
        // Several pieces, and not a round number of them.
        let bytes = Data((0..<1_000_777).map { UInt8(truncatingIfNeeded: $0 &* 31) })
        try bytes.write(to: root.appendingPathComponent("più + dati.bin"))
        try Data().write(to: root.appendingPathComponent("vuoto"))
        try Data("x".utf8).write(to: root.appendingPathComponent(".env"))
        try Data("x".utf8).write(to: outside)
        try FileManager.default.createSymbolicLink(at: root.appendingPathComponent("fuori.txt"), withDestinationURL: outside)
        let copies = temporaryFolder(), id = PhoneContent.id(folder)
        func copy(_ path: String) async throws -> Data {
            let file = copies.appendingPathComponent(UUID().uuidString)
            try await session.download(path, project: id, to: file) { _ in }
            defer { try? FileManager.default.removeItem(at: file) }
            return try Data(contentsOf: file)
        }
        #expect(try await copy("più + dati.bin") == bytes)
        #expect(try await copy("vuoto").isEmpty)
        for path in [".env", "fuori.txt", "", "../" + outside.lastPathComponent] { await #expect(throws: (any Error).self) { try await copy(path) } }
        #expect(try FileManager.default.contentsOfDirectory(atPath: copies.path).isEmpty)
    }

    /// Only the head of the request is sent: an answer means that the Mac did not wait for the rest.
    @Test func whatCannotBeAcceptedIsRefusedBeforeItIsRead() async throws {
        let (server, session, _) = try await link(FakeWorld(), realPath(temporaryFolder().path))
        defer { session.deactivate(); server.disable() }
        func status(_ target: String, _ length: Int) async throws -> Int {
            let request = MacRequest(method: "POST", target: target, key: session.mac.key, headers: ["Content-Length": String(length)])
            return try await MacConnection.ask(session.host, request, within: 5, silence: 5).status
        }
        let target = "/api/attachment?id=\(id)&name=a&offset=0&size="
        #expect(try await status(target + String(PhoneUploads.maxFile + 1), 1000) == 413)
        #expect(try await status(target + String(PhoneUploads.maxFile), PhoneUploads.maxPiece + 1) == 413)
        #expect(try await status("/api/action", 1 << 20) == 413)
        let phone = try #require(server.devices.first)
        server.setWriting(false, for: phone)
        #expect(try await status(target + "1000", 1000) == 403)
    }
}
