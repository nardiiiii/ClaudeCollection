import CryptoKit
import Foundation
import Network
import Testing
@testable import ClaudeCollection

/// What the iPhone app and the Mac say to each other, with the code of both.
@MainActor
@Suite(.serialized) struct PhoneLinkTests {
    private let defaults = UserDefaults(suiteName: "link-tests-\(UUID().uuidString)")!
    private let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    private var identityFile: URL { folder.appendingPathComponent("identity") }

    /// Apple carries the notices: it must not be able to read them, nor anyone to pass one for another Mac's.
    @Test func aNoticeOpensOnlyWithItsKeyAndItsLink() throws {
        let notice = Notice(mac: "Casa", project: "Diario", title: "Grafici", kind: "finished", projectID: "p", chat: "c", attention: "a"), key = NoticeBox.newKey()
        let box = try NoticeBox.close(notice, key: key, link: "l")
        #expect(try NoticeBox.open(box, key: key, link: "l") == notice)
        #expect(throws: (any Error).self) { try NoticeBox.open(box, key: NoticeBox.newKey(), link: "l") }
        #expect(throws: (any Error).self) { try NoticeBox.open(box, key: key, link: "m") }
        #expect(try Data(base64Encoded: box)?.range(of: Data("Grafici".utf8)) == nil)
    }

    private func makeServer() -> PhoneServer {
        PhoneServer(defaults: defaults, identityFile: identityFile, port: 0,
                    networks: { [LocalNetwork(address: IPv4("127.0.0.1")!, prefix: 24)] }, source: PhoneSource(projects: { [] }))
    }

    private func wait(_ isDone: () -> Bool) async throws {
        for _ in 0..<200 { if isDone() { return }; try await Task.sleep(for: .milliseconds(20)) }
        throw CocoaError(.featureUnsupported)
    }

    private func open(_ server: PhoneServer) async throws -> LinkCode {
        server.enable()
        try await wait { server.state == .on }
        server.startPairing()
        return try #require(server.pairing)
    }

    private func host(_ code: LinkCode) -> MacHost { MacHost(address: code.address, port: code.port, identity: code.identity) }

    private func ask(_ target: String, _ host: MacHost, key: String, method: String = "GET") async throws -> (status: Int, body: Data) {
        try await MacConnection.ask(host, MacRequest(method: method, target: target, key: key), within: 5)
    }

    private func pair(_ code: LinkCode) async throws -> String {
        let (status, body) = try await ask("/api/pair", host(code), key: code.code, method: "POST")
        #expect(status == 200)
        return try #require((try JSONSerialization.jsonObject(with: body) as? [String: Any])?["key"] as? String)
    }

    // MARK: Who answers

    private final class Log: @unchecked Sendable {
        private let lock = NSLock()
        private var data = Data()
        private var count = 0
        func add(_ more: Data) { lock.withLock { data += more } }
        func met() { lock.withLock { count += 1 } }
        var received: Data { lock.withLock { data } }
        var meetings: Int { lock.withLock { count } }
    }

    /// Another device on the same port, with an identity of its own: it keeps whatever it is told.
    private func stranger(_ log: Log) async throws -> (NWListener, UInt16) {
        let tls = NWProtocolTLS.Options(), identity = try #require(MacKey(key: P256.Signing.PrivateKey()).identity())
        sec_protocol_options_set_local_identity(tls.securityProtocolOptions, try #require(sec_identity_create(identity)))
        let listener = try NWListener(using: NWParameters(tls: tls, tcp: .init()), on: .any), queue = DispatchQueue(label: "stranger")
        listener.newConnectionHandler = { c in
            log.met()
            c.start(queue: queue)
            c.receive(minimumIncompleteLength: 1, maximumLength: 9999) { data, _, _, _ in if let data { log.add(data) } }
        }
        listener.start(queue: queue)
        try await wait { (listener.port?.rawValue ?? 0) != 0 }
        return (listener, try #require(listener.port?.rawValue))
    }

    @Test func aStrangerReceivesNothing() async throws {
        let log = Log(), (listener, port) = try await stranger(log)
        defer { listener.cancel() }
        let expected = MacHost(address: try #require(IPv4("127.0.0.1")), port: port, identity: MacKey(key: P256.Signing.PrivateKey()).fingerprint)
        await #expect(throws: LinkFailure.stranger) { try await ask("/api/mac", expected, key: "segreta") }
        #expect(await MacConnection.probe(expected, within: 5) == .stranger)
        try await Task.sleep(for: .milliseconds(200))
        #expect(log.meetings == 2 && log.received.isEmpty)
    }

    @Test func theIdentityLastsUntilItsFileBreaks() async throws {
        let first = try MacKey.load(from: identityFile)
        #expect(first.isNew)
        let again = try MacKey.load(from: identityFile)
        #expect(!again.isNew && again.key.fingerprint == first.key.fingerprint)
        #expect(try FileManager.default.attributesOfItem(atPath: identityFile.path)[.posixPermissions] as? Int == 0o600)

        let server = makeServer()
        _ = try await pair(try await open(server))
        #expect(server.devices.count == 1)
        server.disable()
        try Data("rotto".utf8).write(to: identityFile)
        _ = try await open(server)
        defer { server.disable() }
        #expect(server.devices.isEmpty)
    }

    // MARK: Who asks

    @Test func withoutAKeyEveryQuestionGetsTheSameAnswer() async throws {
        let server = makeServer(), code = try await open(server)
        defer { server.disable() }
        for key in ["", "sbagliata", code.code] {
            for path in ["/", "/phone.js", "/api/mac", "/api/overview", "/api/live?view=none", "/niente"] {
                let (status, body) = try await ask(path, host(code), key: key)
                #expect(status == 401 && body == Data("401 Unauthorized".utf8), "\(path)")
            }
        }
    }

    /// The keys of the portal in the browser travelled in the clear.
    @Test func phonesOfTheOldPortalAreForgottenAndItIsSaidOnce() async throws {
        let digest = Digest.hex(Data("vecchia".utf8), bytes: 32)
        let old = #"[{"id":"d1","name":"iPhone","added":0,"keyDigest":"\#(digest)"},{"id":"d2","name":"iPad","added":0,"keyDigest":"x","isApp":true}]"#
        defaults.set(Data(old.utf8), forKey: "phoneDevices")
        defaults.set(true, forKey: "phoneEnabled")
        _ = makeServer()
        let server = makeServer() // opened again before the notice was read
        #expect(server.devices.map(\.id) == ["d2"] && server.wasReplaced)
        server.resume()
        #expect(server.state == .off && !server.isEnabled)
        server.dismissReplaced()
        #expect(!makeServer().wasReplaced)

        _ = try MacKey.load(from: identityFile) // or a new identity would forget every phone anyway
        let code = try await open(server)
        defer { server.disable() }
        #expect(server.devices.count == 1)
        #expect(try await ask("/api/overview", host(code), key: "vecchia").status == 401)
    }

    @Test func aCodeWorksOnceAndEndsAfterFiveMistakes() async throws {
        let server = makeServer(), code = try await open(server)
        defer { server.disable() }
        _ = try await pair(code)
        #expect(try await ask("/api/pair", host(code), key: code.code, method: "POST").status == 401)

        server.startPairing()
        let second = try #require(server.pairing)
        for _ in 0..<5 { #expect(try await ask("/api/pair", host(second), key: "sbagliato", method: "POST").status == 401) }
        #expect(server.pairing == nil)
        #expect(try await ask("/api/pair", host(second), key: second.code, method: "POST").status == 401)
    }

    /// An app that is too old must not burn the code: after the update it is scanned again.
    @Test func anOldProtocolIsRefusedWithoutUsingTheCode() async throws {
        let server = makeServer(), code = try await open(server)
        defer { server.disable() }
        let old = MacRequest(method: "POST", target: "/api/pair", key: code.code, version: 0)
        #expect(try await MacConnection.ask(host(code), old, within: 5).status == 426)
        #expect(server.devices.isEmpty)
        _ = try await pair(code)
        #expect(server.devices.count == 1)
    }

    @Test func silentStrangersDoNotKeepPhonesOut() async throws {
        let server = makeServer(), code = try await open(server)
        defer { server.disable() }
        let key = try await pair(code)
        let crowd = (0..<40).map { _ in MacConnection(host(code)) }
        defer { crowd.forEach { $0.cancel() } }
        for c in crowd { try await c.open(within: 5) }
        #expect(try await ask("/api/mac", host(code), key: key).status == 200)
    }

    @Test func revokingEndsTheStreamOfTheApp() async throws {
        let server = makeServer(), code = try await open(server)
        defer { server.disable() }
        let key = try await pair(code), c = MacConnection(host(code))
        try await c.open(within: 5)
        #expect(try await c.send(MacRequest(target: "/api/live?view=none", key: key)).status == 200)
        var text = ""
        while let piece = try? await c.next() {
            text += String(decoding: piece, as: UTF8.self)
            if text.contains("event: hello"), !server.devices.isEmpty { server.revoke(server.devices[0]) }
        }
        #expect(text.contains(#"event: bye"#) && text.contains("revoked"))
        #expect(try await ask("/api/mac", host(code), key: key).status == 401)
    }

    // MARK: Codes, networks and search

    @Test func aCodeIsReadAsItWasWritten() throws {
        let code = LinkCode(identity: Data((0..<32).map { $0 &* 37 }), address: try #require(IPv4("192.168.1.20")), prefix: 24, port: 47616, code: "abc123")
        #expect(try LinkCode.read(code.text) == code)
        #expect(throws: LinkCode.Problem.tooNew) { try LinkCode.read(code.text.replacingOccurrences(of: "v=1", with: "v=2")) }
        for (text, problem) in [("https://example.com", LinkCode.Problem.notOurs), ("http://192.168.1.20:47615/#abc", .notOurs), (code.text + "&c=altro", .invalid),
                                (code.text.replacingOccurrences(of: "c=abc123", with: "c=é"), .invalid), (code.text.replacingOccurrences(of: "192.168.1.20", with: "mac.example.com"), .invalid)] {
            #expect(throws: problem, "\(text)") { try LinkCode.read(text) }
        }
    }

    @Test func theAddressesToTryCoverTheNetworkAndNoMore() throws {
        func addresses(_ text: String, _ prefix: Int) -> [String] { LocalNetwork(address: IPv4(text)!, prefix: prefix).candidates.map(\.description) }
        #expect(addresses("192.168.1.5", 30) == ["192.168.1.5", "192.168.1.6"])
        let home = addresses("192.168.1.20", 24)
        #expect(home.count == 254 && home.first == "192.168.1.1" && home.last == "192.168.1.254")
        #expect(addresses("10.0.5.9", 22).count == 1022)
        let large = addresses("10.255.255.9", 8)
        #expect(large.count == 255 && large.first == "10.255.255.0" && large.last == "10.255.255.254")
    }

    @Test func theSixthNetworkForgetsTheOldestAndHomeIsNotRepeated() {
        var list: [LocalNetwork] = []
        for i in 1...6 { list = LocalNetwork.remembering(LocalNetwork(address: IPv4("192.168.\(i).2")!, prefix: 24), in: list) }
        #expect(list.map(\.address.description) == ["192.168.6.2", "192.168.5.2", "192.168.4.2", "192.168.3.2", "192.168.2.2"])
        list = LocalNetwork.remembering(LocalNetwork(address: IPv4("192.168.3.77")!, prefix: 24), in: list)
        #expect(list.count == 5 && list[0].address.description == "192.168.3.77")
    }

    private func finder(last: String?, remembered: [(String, Int)], here: [(String, Int)], _ probe: @escaping @Sendable (IPv4) -> LinkFailure?) -> MacFinder {
        func networks(_ list: [(String, Int)]) -> [LocalNetwork] { list.map { LocalNetwork(address: IPv4($0.0)!, prefix: $0.1) } }
        return MacFinder(identity: Data(), port: 1, last: last.flatMap { IPv4($0) }, remembered: networks(remembered), here: networks(here)) { host, _ in probe(host.address) }
    }

    @Test func theMacIsFoundWhereverItMoved() async {
        // A stranger took the old address; the Mac is elsewhere, in a network remembered and not the one of the phone.
        let found = await finder(last: "192.168.1.20", remembered: [("10.0.0.3", 24), ("192.168.1.20", 24)], here: [("172.20.10.2", 28)]) {
            $0.description == "192.168.1.201" ? nil : $0.description == "192.168.1.20" ? .stranger : .silent
        }.find()
        #expect(found == .found(IPv4("192.168.1.201")!))
        let missing = await finder(last: nil, remembered: [], here: [("10.0.0.2", 16)]) { _ in .silent }.find()
        #expect(missing == .notFound(isDenied: false, isTooLarge: true))
    }

    @Test func eachAddressIsTriedOnceStartingFromThisNetwork() {
        let plan = finder(last: "192.168.1.20", remembered: [("10.0.0.3", 24), ("192.168.1.20", 24)], here: [("192.168.1.50", 24)]) { _ in .silent }.plan
        let addresses = plan.map(\.address.description)
        #expect(Set(addresses).count == addresses.count && addresses.count == 252 + 254)
        #expect(!addresses.contains("192.168.1.20") && !addresses.contains("192.168.1.50"))
        #expect(addresses[0] == "192.168.1.1" && addresses.last == "10.0.0.254")
    }
}
