import Foundation
import Testing
@testable import ClaudeCollection

@MainActor
@Suite struct ChatManagerTests {
    let world = FakeWorld()
    let defaults = temporaryDefaults()
    let claude = ClaudeInstallation(binary: existingProgram, environment: [:], version: "2.1.358")
    let manager: ChatManager

    init() {
        let world = world
        manager = ChatManager(defaults: defaults, locate: { nil }, makeBackend: { _, _, _, _ in world.backend })
    }

    @Test func rememberedInstallationIsUsedUntilTheShellAnswers() async {
        let cache = InstallationCache(url: temporaryFolder().appendingPathComponent("env.json"))
        cache.save(ClaudeInstallation(binary: existingProgram, environment: ["A": "old"], version: "2.1.358"))
        let (answers, shell) = AsyncStream.makeStream(of: ClaudeInstallation.self)
        let m = ChatManager(defaults: defaults, cache: cache, locate: { await answers.first { _ in true } },
                            makeBackend: { [world] _, _, _, _ in world.backend })
        #expect(await m.installation()?.environment["A"] == "old")
        shell.yield(ClaudeInstallation(binary: existingProgram, environment: ["A": "new"], version: "2.1.358"))
        for _ in 0..<200 where cache.load()?.environment["A"] != "new" { try? await Task.sleep(for: .milliseconds(10)) }
        #expect(await m.installation()?.environment["A"] == "new")
        #expect(cache.load()?.environment["A"] == "new")
    }

    @Test func opensEachConversationOnce() {
        let a = manager.open(path: "/tmp/a", session: "s1", installation: claude)
        let b = manager.open(path: "/tmp/a", session: nil, installation: claude)
        #expect(manager.visible["/tmp/a"] == b.id)
        #expect(manager.open(path: "/tmp/a", session: "s1", installation: claude) === a)
        #expect(manager.chats.count == 2 && manager.visible["/tmp/a"] == "s1")
    }

    @Test func reopeningWhileClosingKeepsOneProcess() {
        let c = manager.open(path: "/tmp/a", session: nil, installation: claude)
        world.transports[0].becomeReady()
        manager.close(c)
        #expect(manager.visibleChat(in: "/tmp/a") == nil && manager.chats.isEmpty)
        #expect(manager.open(path: "/tmp/a", session: c.id, installation: claude) === c)
        c.send("ancora")
        #expect(world.transports.count == 1)
        world.transports[0].exit()
        #expect(world.transports.count == 2)
    }

    @Test func asksBeforeStoppingWork() {
        let c = manager.open(path: "/tmp/a", session: nil, installation: claude)
        world.transports[0].becomeReady()
        c.send("vai")
        manager.requestClose(c)
        #expect(manager.chats.count == 1 && manager.confirming?.chatID == c.id)
        world.transports[0].onEvents([.turnEnded(isError: false, message: nil)])
        manager.requestClose(c)
        #expect(manager.chats.isEmpty)
    }

    @Test func leavingAChatKeepsItWorking() {
        let c = manager.open(path: "/tmp/a", session: nil, installation: claude)
        world.transports[0].becomeReady()
        c.send("vai")
        manager.leaveWorking(c)
        #expect(manager.visibleChat(in: "/tmp/a") == nil)
        #expect(manager.busyChats.count == 1 && manager.activity["/tmp/a"] == .working)
        world.transports[0].onEvents([.assistant([.text("fatto")], failure: nil), .turnEnded(isError: false, message: nil)])
        #expect(manager.show(id: c.id) === c && c.items.map(\.summary) == ["utente:vai", "claude:fatto"])
    }

    @Test func refusesToStartWithoutWhatItNeeds() {
        let folder = temporaryFolder().path
        #expect(manager.obstacle(path: "/non/esiste", installation: claude) == .folderMissing)
        #expect(manager.obstacle(path: folder, installation: nil) == .claudeMissing)
        #expect(manager.obstacle(path: folder, installation: claude) == .untrusted)
        FolderTrust.trust(folder, defaults: defaults)
        #expect(manager.obstacle(path: folder, installation: claude) == nil)
        defaults.set("--no-session-persistence", forKey: "extraFlags")
        guard case .invalidOptions(let why)? = manager.obstacle(path: folder, installation: claude) else { Issue.record("accepted"); return }
        #expect(why.contains("--no-session-persistence"))
    }

    @Test func messagesStayInTheirChat() {
        let a = manager.open(path: "/tmp/a", session: nil, installation: claude)
        let b = manager.open(path: "/tmp/b", session: nil, installation: claude)
        world.transports.forEach { $0.becomeReady() }
        a.send("uno"); b.send("due")
        world.transports[1].onEvents([.assistant([.text("per b")], failure: nil)])
        world.transports[0].onEvents([.assistant([.text("per a")], failure: nil)])
        #expect(a.items.map(\.summary) == ["utente:uno", "claude:per a"])
        #expect(b.items.map(\.summary) == ["utente:due", "claude:per b"])
    }

    @Test func waitingWinsInTheProjectIndicator() {
        let a = manager.open(path: "/tmp/a", session: nil, installation: claude)
        let b = manager.open(path: "/tmp/a", session: nil, installation: claude)
        world.transports.forEach { $0.becomeReady() }
        #expect(manager.activity.isEmpty)
        a.send("uno"); b.send("due")
        #expect(manager.activity["/tmp/a"] == .working && manager.busyChats.count == 2)
        world.transports[0].onEvents([.request(PendingRequest(requestId: "r", kind: .permission, toolName: "Bash", input: [:], suggestions: []))])
        #expect(manager.activity["/tmp/a"] == .waiting)
        world.transports.forEach { $0.onEvents([.turnEnded(isError: false, message: nil)]) }
        #expect(manager.activity.isEmpty)
    }

    @Test func suspendsOnlyIdleHiddenChats() {
        let chats = ["a", "b", "c"].map { manager.open(path: "/tmp/\($0)", session: nil, installation: claude) }
        world.transports.forEach { $0.becomeReady() }
        chats[1].send("lavora")
        manager.isDisplayed = { $0 === chats[2] }
        manager.suspendIdleChats(now: .now + 29 * 60)
        #expect(chats[0].state == .ready)
        manager.suspendIdleChats(now: .now + 31 * 60)
        #expect(chats.map(\.state) == [.suspended, .working, .ready])
    }

    #if !ENGINE
    @Test func notifiesOnlyWhatIsNotOnScreen() {
        #expect(Notifier.shouldNotify(.finished, isInFront: false, defaults: defaults))
        #expect(!Notifier.shouldNotify(.finished, isInFront: true, defaults: defaults))
        #expect(!Notifier.shouldNotify(.changed, isInFront: false, defaults: defaults))
        defaults.set(false, forKey: Notifier.enabledKey)
        #expect(!Notifier.shouldNotify(.needsAnswer, isInFront: false, defaults: defaults))
    }
    #endif
}
