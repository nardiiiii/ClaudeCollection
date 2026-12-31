import Foundation
import Testing
@testable import ClaudeCollection

/// One at a time: each engine takes the place of the previous one in `ChangeHub`, which in the real program has only one.
@Suite(.serialized) struct EngineTests {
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

    #if os(Windows)
    /// There, preferences are written only on request: the question would come back at every launch.
    @MainActor @Test func trustIsWrittenToDisk() async throws {
        let name = "claudeprojects-tests-\(UUID().uuidString)"
        let file = URL.applicationSupportDirectory.appendingPathComponent("\(name).plist")
        defer { try? FileManager.default.removeItem(at: file) }
        let engine = Engine(send: { _ in }, defaults: UserDefaults(suiteName: name)!, cache: nil,
                            limitsFile: temporaryFolder().appendingPathComponent("limits.json"), locate: { nil })
        _ = try await engine.answer("folder.trust", Params(["path": "C:\\progetti"]))
        let saved = try #require(try PropertyListSerialization.propertyList(from: Data(contentsOf: file), format: nil) as? [String: Any])
        #expect(saved[FolderTrust.defaultsKey] as? [String] == ["C:\\progetti"])
    }
    #endif

    /// Reopening it would otherwise wait forever for the old terminal.
    @MainActor @Test func aChatClosedInTheTerminalEndsWithIt() async throws {
        var asked: [String] = []
        let world = FakeWorld(), folder = temporaryFolder().path
        let engine = engine(world) { ($0["event"] as? String).map { asked.append($0) } }
        _ = try await engine.answer("folder.trust", Params(["path": folder]))
        let id = try #require(try await engine.answer("chat.open", Params(["path": folder]))["chat"] as? String)
        weak var chat = engine.chats.chat(id: id)
        world.transports[0].becomeReady()
        _ = try await engine.answer("chat.openTerminal", Params(["chat": id]))
        world.transports[0].exit()
        try await waitUntil { chat?.surface == .embeddedTerminal }
        _ = try await engine.answer("chat.close", Params(["chat": id]))
        #expect(asked.contains("chat.terminalStop"))
        #expect(chat?.terminal != nil)
        _ = try await engine.answer("chat.terminalEnded", Params(["chat": id]))
        #expect(chat?.terminal == nil)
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
        // The menu near the clock has no levels, so a folder without chats would be a dead end.
        let recent = try await engine.answer("projects.recent", Params([:]))["projects"] as? [JSONObject] ?? []
        #expect(Set(recent.compactMap { $0["name"] as? String }) == ["alfa", "beta"])
        #expect(try await rows(["favorites": [Paths.join(base, "beta")]]).contains("1:beta") == false)
    }

    @MainActor @Test func openChatsFollowTheirFolderEvenWhenCollapsed() async throws {
        let engine = engine(FakeWorld()) { _ in }
        let root = temporaryFolder(), fm = FileManager.default
        for p in ["gruppo/alfa", "beta"] {
            try fm.createDirectory(at: root.appendingPathComponent(p), withIntermediateDirectories: true)
            #expect(fm.createFile(atPath: root.appendingPathComponent(p + "/README.md").path, contents: nil))
        }
        let base = Paths.native(root)
        let group = Paths.join(base, "gruppo"), beta = Paths.join(base, "beta")
        _ = try await engine.answer("projects.scan", Params(["roots": [base]]))
        var chats: [String: String] = [:]
        for path in [group, beta] {
            _ = try await engine.answer("folder.trust", Params(["path": path]))
            chats[try #require(try await engine.answer("chat.open", Params(["path": path]))["chat"] as? String)] = URL(fileURLWithPath: path).lastPathComponent
        }
        func rows(_ p: JSONObject) async throws -> [[String]] {
            let answer = try await engine.answer("projects.rows", Params(p.merging(["sort": "name", "favorites": [beta]]) { $1 }))
            return ["favorites", "projects"].map { list in
                (answer[list] as? [JSONObject] ?? []).map { row in
                    (row["chat"] as? String).map { "chat di \(chats[$0] ?? "?")" } ?? row["name"] as? String ?? ""
                }
            }
        }
        #expect(try await rows([:]) == [["beta", "chat di beta"], [root.lastPathComponent, "gruppo", "chat di gruppo", "alfa"]])
        #expect(try await rows(["collapsed": [group]]) == [["beta", "chat di beta"], [root.lastPathComponent, "gruppo", "chat di gruppo"]])
    }

    /// The interface rebuilds the Git view from what changed: anything missing would stay old on screen.
    @MainActor @Test func gitEventsRebuildTheSnapshot() async throws {
        let repo = try TemporaryRepository()
        try repo.write("a\n", to: "a.txt")
        try repo.commit("uno")
        var fields: JSONObject = [:], rows: [JSONObject] = []
        let engine = engine(FakeWorld()) { message in
            let p = message["params"] as? JSONObject ?? [:]
            switch message["event"] as? String {
            case "git.changed": fields.merge(p["fields"] as! JSONObject) { $1 }
            case "git.history": rows = rows.prefix(p["from"] as! Int) + (p["rows"] as! [JSONObject])
            default: break
            }
        }
        func show() async throws -> (JSONObject, [JSONObject]) {
            let all = try await engine.answer("git.show", Params(["path": repo.path]))
            return (all["fields"] as! JSONObject, all["rows"] as! [JSONObject])
        }
        (fields, rows) = try await show()
        try await waitUntil { rows.count == 1 && (fields["history"] as? JSONObject)?["isLoaded"] as? Bool == true }
        try repo.write("b\n", to: "a.txt")
        try repo.write("x\ny\n", to: "nuovo.txt")
        _ = try await engine.answer("git.refresh", Params([:]))
        try await waitUntil { rows.count == 2 && (fields["changes"] as? [JSONObject])?.last?["added"] as? Int == 2 }
        try repo.commit("due")
        _ = try await engine.answer("git.refresh", Params([:]))
        try await waitUntil { rows.first?["subject"] as? String == "due" }
        _ = try await engine.answer("git.select", Params(["commit": rows[0]["id"]!]))
        try await waitUntil { (fields["fileContent"] as? JSONObject)?["kind"] as? String == "diff" }
        let whole = try await show()
        func data(_ value: Any) -> Data { try! JSONSerialization.data(withJSONObject: value, options: .sortedKeys) }
        #expect(data(rows) == data(whole.1))
        for key in whole.0.keys { #expect(data([fields[key]!]) == data([whole.0[key]!]), "\(key)") }
    }

    /// The preview of an agent must tell who writes to it, and must not send the whole conversation again every second.
    @MainActor @Test func anAgentIsReadAgainOnlyWhenItWritesMore() async throws {
        let world = FakeWorld(), folder = temporaryFolder()
        let agents = folder.appendingPathComponent("s/subagents")
        try FileManager.default.createDirectory(at: agents, withIntermediateDirectories: true)
        try Data(#"{"toolUseId":"ag1"}"#.utf8).write(to: agents.appendingPathComponent("agent-a.meta.json"))
        try Data("""
            {"type":"user","uuid":"u","isSidechain":true,"message":{"role":"user","content":"controlla"}}
            {"type":"assistant","uuid":"a","isSidechain":true,"message":{"role":"assistant","content":[{"type":"text","text":"fatto"}]}}

            """.utf8).write(to: agents.appendingPathComponent("agent-a.jsonl"))
        world.transcript = folder.appendingPathComponent("s.jsonl")
        let call = ToolCall(id: "ag1", name: "Agent", input: ["prompt": "controlla"]), chat = world.chat()
        let first = try await BackgroundRequests.agent(call, Params([:]), in: chat)
        #expect((first["items"] as? [JSONObject])?.map { $0["kind"] as? String } == ["instructions", "assistant"])
        let again = try await BackgroundRequests.agent(call, Params(["size": try #require(first["size"])]), in: chat)
        #expect(again["unchanged"] as? Bool == true && again["items"] == nil)
        // Claude Code may not have written the file yet.
        world.transcript = nil
        let missing = try await BackgroundRequests.agent(call, Params([:]), in: chat)
        #expect((missing["items"] as? [JSONObject])?.map { $0["text"] as? String } == ["controlla"])
    }

    /// A value that JSON cannot hold would lose the message, or stop the engine.
    @MainActor @Test(arguments: [0, 42, 100] as [Double]) func limitsAreAlwaysValidJSON(used: Double) {
        let limits = LimitStore(fileURL: temporaryFolder().appendingPathComponent("limits.json"), defaults: temporaryDefaults(),
                                read: { LimitAnswer(result: .unavailable, account: nil) }, isInForeground: { false })
        #expect(JSONSerialization.isValidJSONObject(EngineMessages.limits(limits, now: .now)))
        limits.receive(LimitSnapshot(values: [.week: LimitValue(used: used, resetsAt: .now + 3 * 86400), .fiveHour: LimitValue(used: used, resetsAt: .now + 3600)]), account: "A")
        // Without active hours the calculations divide by zero.
        for hours in [ActiveHours.standard, ActiveHours(days: [], start: 0, end: 0)] {
            limits.hours = hours
            let message = EngineMessages.limits(limits, now: .now)
            #expect(JSONSerialization.isValidJSONObject(message))
            #expect(message["chart"] is JSONObject)
        }
    }

    /// Foundation takes Greenwich for the time zone of a Windows that is not in English.
    @MainActor @Test func timesFollowTheZoneOfTheInterface() async throws {
        defer { LocalTime.zone = nil }
        let engine = engine(FakeWorld()) { _ in }
        _ = try await engine.answer("configure", Params(["timeZone": "Asia/Tokyo"]))
        let date = Date(timeIntervalSince1970: 1_798_729_200) // Thursday 31 December 2026, 15:00 in Greenwich
        #expect(LimitsText.moment(date, now: date - 3 * 86400) == "ven 00:00")
    }

    /// Swift counts characters, the interface UTF-16 units: after an emoji the wrong letters would be marked.
    @Test func changedPartsUseThePositionsOfTheInterface() {
        #expect(EngineMessages.utf16([0..<1, 3..<5], in: "👍🏽 e\u{301}àb") == [[0, 4], [7, 2]])
        #expect(EngineMessages.utf16([2..<9], in: "ab") == [])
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

    /// Foundation ends the whole program when it examines a file of this size.
    @Test func filesBetweenTwoAndFourGigabytesAreListed() async throws {
        let root = temporaryFolder(), size: UInt64 = 3 << 30
        defer { try? FileManager.default.removeItem(at: root) }
        let project = root.appendingPathComponent("progetto"), big = root.appendingPathComponent("grande.bin")
        try FileManager.default.createDirectory(at: project, withIntermediateDirectories: true)
        try Data().write(to: project.appendingPathComponent("README.md"))
        try Data().write(to: big)
        let handle = try FileHandle(forWritingTo: big)
        try handle.truncate(atOffset: size)
        try handle.close()
        #expect(ProjectScanner.scan(roots: [root.path]).contains { $0.name == "progetto" })
        #expect(FileNode.list(root, showHidden: false).first { $0.name == "grande.bin" }?.size == Int64(size))
        #expect(await FileSearch().results("grande", in: root.path, showHidden: false, reread: true).first?.size == Int64(size))
    }

    /// Foundation finds nothing in the root of a drive, which can be chosen like any other folder.
    @Test func listsTheRootOfADrive() {
        #expect(FileNode.list(URL(fileURLWithPath: "C:/"), showHidden: false).contains { $0.name.lowercased() == "windows" && $0.isDirectory })
        #expect(Paths.standardized(URL(fileURLWithPath: #"C:\"#)) == #"C:\"#)
    }
    #endif

    /// A link to a folder above would never end.
    @Test func linksAndHiddenFoldersAreNotSearched() throws {
        let root = temporaryFolder(), fm = FileManager.default
        for path in ["gruppo/vero", "gruppo/.nascosta/a", "gruppo/node_modules/b"] {
            try fm.createDirectory(at: root.appendingPathComponent(path), withIntermediateDirectories: true)
            try Data().write(to: root.appendingPathComponent(path + "/README.md"))
        }
        let link = root.appendingPathComponent("gruppo/anello")
        #if os(Windows)
        let mklink = Process()
        mklink.executableURL = URL(fileURLWithPath: #"C:\Windows\System32\cmd.exe"#)
        mklink.arguments = ["/c", "mklink", "/J", Paths.native(link), Paths.native(root)]
        try mklink.run()
        mklink.waitUntilExit()
        #expect(mklink.terminationStatus == 0)
        #else
        try fm.createSymbolicLink(at: link, withDestinationURL: root)
        #endif
        #expect(Set(ProjectScanner.scan(roots: [Paths.native(root)]).map(\.name)) == [root.lastPathComponent, "gruppo", "vero"])
    }

    /// A folder whose name only starts the same is not inside, and neither are the levels between.
    @MainActor @Test func aContainerCountsOnlyTheProjectsInsideIt() async throws {
        let root = temporaryFolder()
        for path in ["gruppo/a", "gruppo/altri/b", "gruppo-due/c"] {
            let folder = root.appendingPathComponent(path)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try Data().write(to: folder.appendingPathComponent("CLAUDE.md"))
        }
        let engine = engine(FakeWorld()) { _ in }
        _ = try await engine.answer("projects.scan", Params(["roots": [root.path]]))
        let info = try await engine.answer("projects.info", Params(["path": root.appendingPathComponent("gruppo").path]))
        #expect(info["inside"] as? Int == 2)
        #expect(info["isContainer"] as? Bool == true)
    }
}
