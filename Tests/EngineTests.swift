import Foundation
import Testing
@testable import ClaudeCollection

@Suite struct EngineTests {
    @Test func windowsArgumentsSurviveTheirOnlyLine() {
        #expect(WindowsArguments.quote("semplice") == "semplice")
        #expect(WindowsArguments.quote("") == "\"\"")
        #expect(WindowsArguments.quote(#"C:\a b\"#) == #""C:\a b\\""#)
        #expect(WindowsArguments.quote(#"di "x\""#) == #""di \"x\\\"""#)
    }

    @Test func portableDigestMatchesKnownValues() {
        #expect(PortableSHA256.hash(data: Data()).prefix(4).elementsEqual([0xe3, 0xb0, 0xc4, 0x42]))
        #expect(PortableSHA256.hash(data: Data("abc".utf8)).prefix(4).elementsEqual([0xba, 0x78, 0x16, 0xbf]))
    }

    /// What the interface does with the events.
    private struct Mirror {
        var fields: JSONObject = [:], items: [JSONObject] = [], revision = 0
        init(_ snapshot: JSONObject) {
            fields = snapshot["fields"] as! JSONObject
            items = snapshot["items"] as! [JSONObject]
            revision = snapshot["rev"] as! Int
        }
        mutating func apply(_ name: String, _ p: JSONObject) {
            #expect(p["rev"] as? Int == revision + 1)
            revision += 1
            func index(_ id: String) -> Int? { items.firstIndex { $0["id"] as? String == id } }
            switch name {
            case "chat.changed": fields.merge(p["fields"] as! JSONObject) { $1 }
            case "chat.text":
                let i = index(p["id"] as! String)!
                items[i]["text"] = items[i]["text"] as! String + (p["text"] as! String)
            case "chat.items":
                let removed = Set(p["removed"] as! [String])
                items.removeAll { removed.contains($0["id"] as! String) }
                for item in p["set"] as! [JSONObject] {
                    if let i = index(item["id"] as! String) { items[i] = item } else { items.append(item) }
                }
                if let order = p["order"] as? [String] { items = order.map { items[index($0)!] } }
            default: break
            }
        }
        var data: Data { try! JSONSerialization.data(withJSONObject: ["fields": fields, "items": items], options: .sortedKeys) }
    }

    @MainActor @Test(arguments: ["turno-semplice", "modifica-file", "piano"]) func eventsRebuildTheSnapshot(name: String) throws {
        let world = FakeWorld()
        let chat = world.chat()
        chat.prepare()
        var events: [(String, JSONObject)] = []
        let bridge = ChatBridge(chat: chat) { events.append(($0, $1)) }
        var mirror = Mirror(bridge.snapshot())
        chat.send("ciao")
        for event in [.textDelta("Uno è"), .textDelta(" due 😀")] + (try fixture(name)) {
            chat.handle(event)
            chat.flushStreamedText()
            bridge.sendChanges()
        }
        #expect(events.count > 3)
        for (name, params) in events { mirror.apply(name, params) }
        let whole = bridge.snapshot()
        #expect(mirror.data == Mirror(whole).data)
    }

    @MainActor private func engine(_ world: FakeWorld, _ sent: @escaping (JSONObject) -> Void) -> Engine {
        let claude = ClaudeInstallation(binary: existingProgram, environment: [:], version: nil)
        return Engine(send: sent, defaults: temporaryDefaults(), cache: nil, limitsFile: temporaryFolder().appendingPathComponent("limits.json"),
                      locate: { claude }, makeBackend: { _, _, _, _ in world.backend })
    }

    @MainActor @Test func answersOnlyRequestsStillWaiting() async throws {
        let world = FakeWorld(), engine = engine(world) { _ in }
        let folder = temporaryFolder().path
        await #expect(throws: EngineError.self) { try await engine.answer("chat.open", Params(["path": folder])) }
        _ = try await engine.answer("folder.trust", Params(["path": folder]))
        let id = try #require(try await engine.answer("chat.open", Params(["path": folder]))["chat"] as? String)
        let transport = world.transports[0]
        transport.becomeReady()
        _ = try await engine.answer("chat.send", Params(["chat": id, "text": "vai"]))
        transport.onEvents([.request(PendingRequest(requestId: "r1", kind: .permission, toolName: "Bash", input: ["command": "ls"], suggestions: []))])
        let before = transport.sent.count
        await #expect(throws: EngineError.self) { try await engine.answer("chat.answer", Params(["chat": id, "request": "altra", "decision": "allow"])) }
        #expect(transport.sent.count == before)
        _ = try await engine.answer("chat.answer", Params(["chat": id, "request": "r1", "decision": "allow"]))
        #expect(transport.sent.count == before + 1)
        await #expect(throws: EngineError.self) { try await engine.answer("chat.answer", Params(["chat": id, "request": "r1", "decision": "allow"])) }
        #expect(transport.sent.count == before + 1)
    }

    @MainActor @Test func listsProjectsWithTheContainersAbove() async throws {
        let engine = engine(FakeWorld()) { _ in }
        let root = temporaryFolder(), fm = FileManager.default
        for p in ["gruppo/alfa", "beta"] {
            try fm.createDirectory(at: root.appendingPathComponent(p), withIntermediateDirectories: true)
            #expect(fm.createFile(atPath: root.appendingPathComponent(p + "/README.md").path, contents: nil))
        }
        let base = Paths.native(root)
        _ = try await engine.answer("projects.scan", Params(["roots": [base]]))
        func rows(_ p: JSONObject) async throws -> [String] {
            let list = try await engine.answer("projects.rows", Params(p.merging(["sort": "name"]) { $1 }))["projects"] as? [JSONObject] ?? []
            return list.map { "\($0["depth"] ?? "-"):\($0["name"] ?? "")" }
        }
        #expect(try await rows([:]) == ["0:\(root.lastPathComponent)", "1:beta", "1:gruppo", "2:alfa"])
        #expect(try await rows(["search": "alf"]).suffix(2) == ["1:gruppo", "2:alfa"])
        #expect(try await rows(["favorites": [Paths.join(base, "beta")]]).contains("1:beta") == false)
    }

    @Test func deletesForGoodOnlyWhenConfirmed() async throws {
        let file = temporaryFolder().appendingPathComponent("a.txt")
        #expect(FileManager.default.createFile(atPath: file.path, contents: nil))
        await #expect(throws: EngineError.self) { try await FileRequests.answer("files.delete", Params(["paths": [file.path]])) }
        #expect(FileManager.default.fileExists(atPath: file.path))
    }

    #if os(Windows)
    @Test func comparesWindowsPaths() {
        #expect(Paths.native("/C:/Progetti/") == #"C:\Progetti"#)
        #expect(Paths.native("C:/") == #"C:\"#)
        #expect(Paths.same("c:/progetti/A", #"C:\Progetti\a"#))
        #expect(Paths.relative(#"C:\Progetti2\a"#, to: #"C:\Progetti"#) == nil)
        let (text, files) = MessageAttachments.split("guarda\n@\"C:\\a b\\c.txt\"")
        #expect(text == "guarda" && files.map { Paths.native($0) } == [#"C:\a b\c.txt"#])
        #expect(ExtraOptions.split(#"--add-dir C:\Dati\x"#) == ["--add-dir", #"C:\Dati\x"#])
    }
    #endif
}
