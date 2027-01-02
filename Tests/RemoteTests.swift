import Foundation
import Testing
@testable import ClaudeCollection

/// The client of the iPhone, against the real server where the link counts.
@Suite(.timeLimit(.minutes(1))) @MainActor struct RemoteTests {
    // MARK: Format

    private func received(_ item: ChatItem) throws -> RemoteItem {
        let data = try JSONSerialization.data(withJSONObject: EngineMessages.item(item, project: "/p"))
        return RemoteItem(try #require(JSONSerialization.jsonObject(with: data) as? JSONObject))
    }

    @Test func nothingOfAConversationIsLeftOut() throws {
        let world = FakeWorld(), manager = ChatManager(defaults: temporaryDefaults(), locate: { nil }, makeBackend: { _, _, _, _ in world.backend })
        let chat = manager.open(path: temporaryFolder().path, session: nil, installation: ClaudeInstallation(binary: existingProgram, environment: [:], version: "2.1.358"))
        world.transports[0].becomeReady()
        for name in ["turno-semplice", "comando-con-consenso", "modifica-con-diff", "interruzione"] {
            chat.send("vai")
            for event in try fixture(name) { world.transports[0].onEvents([event]) }
        }
        #expect(chat.items.count > 6)
        for item in chat.items {
            let remote = try received(item)
            switch (item.content, remote.content) {
            case (.user, .user), (.assistant, .assistant), (.thinking, .thinking), (.notice, .notice): break
            case (.tool(let t), .tool(let r)):
                #expect(r.name == t.name && r.outcome.rawValue == EngineMessages.name(t.shownOutcome))
                #expect(r.diff?.hunks.map(\.count) == t.diff?.hunks.map(\.lines.count))
            default: Issue.record("Letto come altro: \(item.content)")
            }
        }
    }

    @Test func whatANewerMacSendsStaysVisible() {
        let chat = RemoteChat()
        chat.apply(LiveEvent(name: "chat.snapshot", data: ["fields": JSONObject(), "items": [["id": "a", "kind": "ologramma", "title": "Novità"], ["id": "b", "kind": "assistant", "text": "x"]]]))
        #expect(chat.items.map(\.id) == ["a", "b"])
        #expect(chat.items.first?.content == .unknown(title: "Novità"))
    }

    // MARK: List

    private func projects(_ paths: [String]) -> [Project] {
        paths.map { path in
            let parts = path.split(separator: "/").map(String.init)
            return Project(name: parts.last ?? "", path: "/" + path, root: "/" + parts[0], location: parts.dropFirst().dropLast().joined(separator: "/"),
                           isContainer: paths.contains { $0.hasPrefix(path + "/") }, chats: [])
        }
    }

    @Test func closedRowsHideTheSameAsOnTheMac() {
        let tree = SidebarNode.tree(projects(["r", "r/a", "r/a/b", "r/a/b/c", "r/a/d", "r/e", "s", "s/f"]), sort: .name)
        let all = SidebarNode.visible(tree, collapsed: []), keys = all.map(\.node.id.path)
        let rows = all.map { RemoteOverview.Row(key: $0.node.id.path, name: $0.node.name, depth: $0.depth, project: nil) }
        for mask in 0..<(1 << keys.count) {
            let closed = Set(keys.enumerated().filter { mask >> $0.offset & 1 == 1 }.map(\.element))
            #expect(RemoteOverview.visible(rows) { !closed.contains($0.key) }.map(\.key) == SidebarNode.visible(tree, collapsed: closed).map(\.node.id.path))
        }
    }

    // MARK: Search

    private func target(_ n: UInt8, last: String?, network: String) -> MacFinder {
        MacFinder(identity: Data(repeating: n, count: 32), port: 47616, last: last.flatMap { IPv4($0) },
                  remembered: [LocalNetwork(address: IPv4(network)!, prefix: 28)], here: [])
    }

    private final class Log: @unchecked Sendable {
        private let lock = NSLock()
        private var all: [IPv4] = []
        func add(_ a: IPv4) { lock.withLock { all.append(a) } }
        var asked: [IPv4] { lock.withLock { all } }
    }

    @Test func oneRoundFindsSeveralMacsAlsoIfTheySwappedAddress() async {
        let a = IPv4("10.0.0.3")!, b = IPv4("10.0.0.9")!, log = Log()
        let targets = [target(1, last: "10.0.0.3", network: "10.0.0.3"), target(2, last: "10.0.0.9", network: "10.0.0.9")]
        var found: [UInt8: MacSearch.Outcome] = [:]
        await MacSearch(targets: targets, probe: { address, _, wanted, _ in
            log.add(address)
            let there: UInt8? = address == a ? 2 : address == b ? 1 : nil // the other way round
            return there.map { Data(repeating: $0, count: 32) }.flatMap { wanted.contains($0) ? .success($0) : nil } ?? .failure(.silent)
        }).run { found[$0[0]] = $1 }
        #expect(found == [1: .found(b), 2: .found(a)])
        #expect(Set(log.asked).count == log.asked.count)
    }

    @Test func aMacThatDoesNotAnswerDelaysNobody() async {
        let good = IPv4("10.0.0.3")!, found = Log()
        var order: [UInt8] = []
        await MacSearch(targets: [target(1, last: "10.9.0.2", network: "10.9.0.2"), target(2, last: "10.0.0.3", network: "10.0.0.3")], probe: { address, _, _, _ in
            if address == good { return .success(Data(repeating: 2, count: 32)) }
            // Silent until the other one has been told: waiting for this answer first would go the wrong way round.
            for _ in 0..<500 where found.asked.isEmpty { try? await Task.sleep(for: .milliseconds(10)) }
            return .failure(.silent)
        }).run { identity, outcome in
            order.append(identity[0])
            if identity[0] == 2 { found.add(good) } else { #expect(outcome == .notFound(isDenied: false, isTooLarge: false)) }
        }
        #expect(order == [2, 1])
    }

    // MARK: Link

    /// A Mac with one project, always at the same path, and a phone already linked to it.
    private func makeMac(_ name: String, manager: ChatManager? = nil, path: String = "/lavoro/prova") async throws -> (server: PhoneServer, mac: KnownMac) {
        let project = Project(name: name, path: path, root: URL(fileURLWithPath: path).deletingLastPathComponent().path, location: "", isContainer: false, chats: [])
        let server = PhoneServer(defaults: temporaryDefaults(), identityFile: temporaryFolder().appendingPathComponent("identity"), port: 0,
                                 networks: { [LocalNetwork(address: IPv4("127.0.0.1")!, prefix: 30)] },
                                 source: PhoneSource(projects: { [project] }, manager: manager, listChats: { _ in [] }, chatFolder: temporaryFolder().path))
        server.enable()
        #expect(await eventually { server.state == .on })
        server.startPairing()
        let code = try #require(server.pairing)
        let host = MacHost(address: code.address, port: code.port, identity: code.identity)
        let (_, body) = try await MacConnection.ask(host, MacRequest(method: "POST", target: "/api/pair", key: code.code), within: 5)
        let key = try #require(JSONDecoder().decode(MacSession.About.self, from: body).key)
        return (server, KnownMac(identity: code.identity, key: key, port: code.port, address: code.address, networks: [], name: name))
    }

    @Test func twoMacsWithTheSameProjectStayApart() async throws {
        let (first, a) = try await makeMac("Uno"), (second, b) = try await makeMac("Due")
        defer { first.disable(); second.disable() }
        let list = MacList()
        list.here = { [] }
        list.add(a)
        list.add(b)
        list.activate()
        defer { list.deactivate() }
        for _ in 0..<500 where !list.sessions.allSatisfy({ $0.overview != nil }) { try await Task.sleep(for: .milliseconds(10)) }
        for session in list.sessions { for row in session.overview?.rows ?? [] { list.expanded.insert(session.id + "|" + row.key) } }
        let names = list.rows.compactMap { $0.project?.name }
        #expect(names.sorted() == ["Due", "Uno"])
        #expect(Set(list.rows.map(\.id)).count == list.rows.count)

        // One is revoked: the other does not notice.
        first.revoke(try #require(first.devices.first))
        for _ in 0..<500 where list.sessions[0].state != .revoked { try await Task.sleep(for: .milliseconds(10)) }
        #expect(list.sessions[0].state == .revoked && list.sessions[1].state == .linked)
    }

    @Test func aKeyNeverReachesAnotherMac() async throws {
        let (first, a) = try await makeMac("Uno"), (second, b) = try await makeMac("Due")
        defer { first.disable(); second.disable() }
        var moved = a
        moved.port = b.port // where the other one is now
        let session = MacSession(moved)
        session.onLost = { $0.found(at: a.address) } // as if the search had been wrong
        session.activate()
        defer { session.deactivate() }
        for _ in 0..<500 where session.state == .opening { try await Task.sleep(for: .milliseconds(10)) }
        #expect(session.state == .notFound(.noMac(isTooLarge: false)))
        #expect(session.overview == nil)
    }

    @Test func aChatIsFollowedFromTheListToItsEnd() async throws {
        let world = FakeWorld(), manager = ChatManager(defaults: temporaryDefaults(), locate: { nil }, makeBackend: { _, _, _, _ in world.backend })
        let chat = manager.open(path: "/lavoro/prova", session: nil, installation: ClaudeInstallation(binary: existingProgram, environment: [:], version: "2.1.358"))
        world.transports[0].becomeReady()
        let (server, mac) = try await makeMac("Uno", manager: manager)
        manager.onEvent = { server.happened($1, in: $0) }
        defer { server.disable() }
        let list = MacList()
        list.here = { [] }
        list.add(mac)
        list.activate()
        defer { list.deactivate() }
        let session = list.sessions[0]
        for _ in 0..<500 where session.overview == nil { try await Task.sleep(for: .milliseconds(10)) }
        // The project itself stays closed: its open chat can be seen all the same.
        list.expanded.insert(session.id + "|" + PhoneContent.id("/lavoro"))
        #expect(list.rows.contains { if case .chat(let c, _) = $0.kind { c.id == chat.id } else { false } })
        #expect(session.overview?.openChats.first?.attention == nil)

        list.show(.chat(project: PhoneContent.id("/lavoro/prova"), id: chat.id), on: session)
        for _ in 0..<500 where session.chat?.isLoaded != true { try await Task.sleep(for: .milliseconds(10)) }
        chat.send("vai")
        for event in try fixture("turno-semplice") { world.transports[0].onEvents([event]) }
        for _ in 0..<500 where session.overview?.openChats.first?.attention == nil { try await Task.sleep(for: .milliseconds(10)) }
        #expect(session.overview?.openChats.first?.attention?.kind == .finished)
        // The lists and the conversation are separate news: the second may come later.
        let all = try chat.items.map(received)
        for _ in 0..<500 where session.chat?.items != all { try await Task.sleep(for: .milliseconds(10)) }
        #expect(session.chat?.items == all)
        // Working again, there is nothing left to tell.
        chat.send("ancora")
        for _ in 0..<500 where session.overview?.openChats.first?.attention != nil { try await Task.sleep(for: .milliseconds(10)) }
        #expect(session.overview?.openChats.first?.attention == nil)
        // Coming back does not wait for the Mac.
        let view = session.view
        session.show(nil)
        session.show(view)
        #expect(session.chat?.isLoaded == true)
    }

    @Test func onlyWhatHappensWhileTheAppIsOpenIsNews() async throws {
        let world = FakeWorld(), manager = ChatManager(defaults: temporaryDefaults(), locate: { nil }, makeBackend: { _, _, _, _ in world.backend })
        let chat = manager.open(path: "/lavoro/prova", session: nil, installation: ClaudeInstallation(binary: existingProgram, environment: [:], version: "2.1.358"))
        world.transports[0].becomeReady()
        let (server, mac) = try await makeMac("Uno", manager: manager)
        manager.onEvent = { server.happened($1, in: $0) }
        defer { server.disable() }
        func turn() throws { chat.send("vai"); for event in try fixture("turno-semplice") { world.transports[0].onEvents([event]) } }
        try turn()

        let list = MacList(), alerts = RemoteAlerts(), here = RemoteView.chat(project: PhoneContent.id("/lavoro/prova"), id: chat.id)
        var front: RemoteView?, news: [RemoteAlert] = [], current: Set<String> = []
        list.here = { [] }
        list.onOverview = { let read = alerts.read($0, front: front); news += read.new; current = read.current }
        list.add(mac)
        list.activate()
        defer { list.deactivate() }
        for _ in 0..<500 where current.isEmpty { try await Task.sleep(for: .milliseconds(10)) }
        #expect(current.count == 1 && news.isEmpty)

        func wait(until isOver: () -> Bool) async throws { for _ in 0..<500 where !isOver() { try await Task.sleep(for: .milliseconds(10)) } }
        var before = current
        try turn()
        try await wait { !current.isEmpty && current != before }
        #expect(news.map(\.chat) == [chat.id] && Set(news.map(\.id)) == current)
        // The chat on screen needs no notification, but what was said of it before is over.
        front = here
        before = current
        try turn()
        try await wait { !current.isEmpty && current != before }
        #expect(news.count == 1 && current.isDisjoint(with: before))
    }

    /// The Mac reads the limits for the phones only while one is looking.
    @Test func theMacKnowsWhenNobodyIsLooking() async throws {
        let (server, mac) = try await makeMac("Uno")
        defer { server.disable() }
        var calls = 0
        server.onWatched = { calls += 1 }
        #expect(!server.isWatched)
        let session = MacSession(mac)
        session.onLost = { $0.found(at: mac.address) }
        session.activate()
        #expect(await eventually { server.isWatched && calls == 1 })
        session.deactivate()
        #expect(await eventually { !server.isWatched })
    }

    // MARK: Files

    /// Linked to a Mac whose project is a real folder.
    private func openProject(_ folder: String) async throws -> (server: PhoneServer, session: MacSession, project: String) {
        let (server, mac) = try await makeMac("Uno", path: folder)
        let session = MacSession(mac)
        session.onLost = { $0.found(at: mac.address) }
        session.activate()
        for _ in 0..<500 where !session.canWrite { try await Task.sleep(for: .milliseconds(10)) }
        return (server, session, PhoneContent.id(folder))
    }

    @Test func openFoldersFollowTheDiskAndTheActions() async throws {
        let root = URL(fileURLWithPath: realPath(temporaryFolder().path)), fm = FileManager.default
        try fm.createDirectory(at: root.appendingPathComponent("a/b"), withIntermediateDirectories: true)
        try Data("x".utf8).write(to: root.appendingPathComponent("a/b/fondo.txt"))
        let (server, session, project) = try await openProject(root.path)
        defer { session.deactivate(); server.disable() }
        let files = session.files(of: project)
        func shows(_ paths: [String]) async -> Bool { await eventually { files.rows.map(\.id) == paths } }

        session.show(.files(project: project))
        #expect(await shows(["a"]))
        // A result of the search opens what is above it.
        files.search = "fondo"
        #expect(await eventually { files.results?.count == 1 })
        files.reveal(try #require(files.results?.first))
        #expect(await shows(["a", "a/b", "a/b/fondo.txt"]))

        let outcome = await files.act("file.create", ["folder": "a/b", "name": "nuovo.txt", "isFolder": false], touching: ["a/b"])
        #expect(outcome.problem == nil)
        #expect(await shows(["a", "a/b", "a/b/fondo.txt", "a/b/nuovo.txt"]))

        // What happens while something else is on screen is there when coming back.
        session.show(.project(project))
        try fm.removeItem(at: root.appendingPathComponent("a/b"))
        session.show(.files(project: project))
        #expect(await shows(["a"]))
        #expect(await eventually { files.open == ["a"] })
    }

    @Test func aLongFileIsReadWholeAndStartsAgainIfItChanges() async throws {
        let root = URL(fileURLWithPath: realPath(temporaryFolder().path)), url = root.appendingPathComponent("lungo.log")
        let lines = (1...60_000).map { "riga \($0)" } + [String(repeating: "è", count: 5_000)]
        try Data(lines.joined(separator: "\n").utf8).write(to: url)
        let (server, session, project) = try await openProject(root.path)
        defer { session.deactivate(); server.disable() }
        session.show(.file(project: project, path: "lungo.log"))
        let file = try #require(session.file)
        /// The lines as they are in the file, with their numbers.
        func read() -> [String] {
            file.parts.flatMap(\.lines).reduce(into: []) { all, line in
                if let number = line.number { #expect(number == all.count + 1); all.append(line.text) } else { all[all.count - 1] += line.text }
            }
        }
        #expect(await eventually { file.content == .text && file.hasMore })
        // The stream says "here I am" and the file is read again: what comes next must wait for that.
        for _ in 0..<200 where file.hasMore { await file.showMore(); try await Task.sleep(for: .milliseconds(10)) }
        #expect(read() == lines)

        // The end is followed as it grows.
        await file.toEnd()
        #expect(file.isAtEnd && file.startsLater)
        let handle = try FileHandle(forWritingTo: url)
        try handle.seekToEnd()
        try handle.write(contentsOf: Data("\nultima".utf8))
        try handle.close()
        for _ in 0..<500 where file.parts.last?.lines.last?.text != "ultima" { try await Task.sleep(for: .milliseconds(10)) }
        #expect(file.parts.last?.lines.last?.text == "ultima")
        #expect(file.parts.last?.lines.last?.number == lines.count + 1)

        // Gone from the Mac, it stays readable.
        try FileManager.default.removeItem(at: url)
        for _ in 0..<500 where !file.isMissing { try await Task.sleep(for: .milliseconds(10)) }
        #expect(file.isMissing && file.content == .text)
    }

    // MARK: Actions

    /// The Mac takes longer than the phone waits: the chat is still opened once, and its first message sent once.
    @Test func anAnswerThatIsLostNeverRepeatsTheAction() async throws {
        let world = FakeWorld(), defaults = temporaryDefaults(), folder = realPath(temporaryFolder().path)
        let manager = ChatManager(defaults: defaults, locate: {
            try? await Task.sleep(for: .seconds(1))
            return ClaudeInstallation(binary: existingProgram, environment: [:], version: "2.1.358")
        }, makeBackend: { _, _, _, _ in world.backend })
        FolderTrust.trust(folder, defaults: defaults)
        let (server, mac) = try await makeMac("Uno", manager: manager, path: folder)
        let session = MacSession(mac)
        session.onLost = { $0.found(at: mac.address) }
        session.activate()
        defer { session.deactivate() }
        for _ in 0..<500 where !session.canWrite { try await Task.sleep(for: .milliseconds(10)) }

        let patience = ActionPatience(answer: 0.2, pause: 0.1), first = ChatWriter(session: session, project: PhoneContent.id(folder), chat: nil, text: " ciao ")
        var opened: (chat: String, message: String)?
        first.onOpened = { opened = ($0, $1); #expect($2 == .send) }
        await first.send(patience: patience)
        #expect(manager.chats.map(\.id) == [opened?.chat])
        #expect(first.text.isEmpty && first.problem == nil)
        let second = ChatWriter(session: session, project: first.project, chat: opened?.chat, text: opened?.message ?? "")
        await second.send(patience: patience)
        world.transports.first?.becomeReady()
        #expect(world.transports.flatMap(\.messages) == ["ciao"])

        // Looking at the settings of a new chat opens it, and what was being written is not sent.
        let third = ChatWriter(session: session, project: first.project, chat: nil, text: "bozza")
        var draft: (text: String, next: ChatWriter.Next)?
        third.onOpened = { draft = ($1, $2) }
        await third.showOptions(patience: patience)
        #expect(manager.chats.count == 2 && draft?.text == "bozza" && draft?.next == .options)
        #expect(world.transports.flatMap(\.messages) == ["ciao"])

        // What does not leave stays in the field.
        server.disable()
        second.text = "ancora"
        await second.send(patience: patience)
        #expect(second.text == "ancora" && second.problem != nil)
        #expect(session.acting.isEmpty)
    }

    @Test func theCommandsOfASavedChatComeOnceTheUserAsksForThem() async throws {
        let world = FakeWorld(), defaults = temporaryDefaults(), folder = realPath(temporaryFolder().path)
        let manager = ChatManager(defaults: defaults, locate: { ClaudeInstallation(binary: existingProgram, environment: [:], version: "2.1.358") }, makeBackend: { _, _, _, _ in world.backend })
        FolderTrust.trust(folder, defaults: defaults)
        let (server, mac) = try await makeMac("Uno", manager: manager, path: folder), session = MacSession(mac)
        session.onLost = { $0.found(at: mac.address) }
        session.activate()
        defer { session.deactivate(); server.disable() }
        #expect(await eventually { session.canWrite && session.isLinked })

        // Open on the Mac, but its process has not started, as when it is opened from the history.
        let chat = manager.open(path: folder, session: "salvata", installation: ClaudeInstallation(binary: existingProgram, environment: [:], version: "2.1.358"))
        let writer = ChatWriter(session: session, project: PhoneContent.id(folder), chat: chat.id, text: "/com")
        #expect(writer.commandQuery == "com" && world.transports.isEmpty)
        await writer.open(for: .commands)
        #expect(world.transports.count == 1 && !writer.wantsOptions && writer.text == "/com")
        world.transports[0].becomeReady()
        world.transports[0].onEvents([.commands([SlashCommand(name: "compact", description: "Compatta", aliases: ["riassumi"])])])
        await writer.loadCommands(isReady: true)
        #expect(writer.commands?.first?.aliases == ["riassumi"])
        writer.choose(try #require(writer.commands?.first))
        #expect(writer.text == "/compact " && writer.commandQuery == nil && world.transports[0].messages.isEmpty)
    }
}
