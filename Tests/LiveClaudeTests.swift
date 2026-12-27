import AppKit
import Foundation
import Testing
@testable import ClaudeCollection

/// Talks to the installed Claude Code, so it uses the subscription. Off unless asked:
/// CLAUDE_LIVE_TESTS=1 swift test --filter LiveClaudeTests
@MainActor
@Suite(.enabled(if: ProcessInfo.processInfo.environment["CLAUDE_LIVE_TESTS"] == "1"))
struct LiveClaudeTests {
    private func eventually(within seconds: Double = 60, _ what: String, until done: () -> Bool) async throws {
        let end = Date.now + seconds
        while !done() {
            guard Date.now < end else { Issue.record("timeout: \(what)"); throw CancellationError() }
            try await Task.sleep(for: .milliseconds(50))
        }
    }

    private func manager() async throws -> (ChatManager, ClaudeInstallation) {
        let d = temporaryDefaults()
        d.set("--model haiku --permission-mode manual", forKey: "extraFlags")
        let m = ChatManager(defaults: d)
        return (m, try #require(await m.installation()))
    }

    private func cleanUp(_ folder: URL) {
        let name = String(realPath(folder.path).map { $0.isASCII && ($0.isLetter || $0.isNumber) ? $0 : "-" })
        try? FileManager.default.removeItem(at: FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".claude/projects/\(name)"))
        try? FileManager.default.removeItem(at: folder)
    }

    @Test func permissionsMemoryAndTerminal() async throws {
        let folder = temporaryFolder()
        defer { cleanUp(folder) }
        let (m, claude) = try await manager()
        let c = m.open(path: folder.path, session: nil, installation: claude)
        try await eventually("ready") { c.state == .ready }

        // Denied, then allowed
        for (decision, exists) in [(RequestDecision.deny("No"), false), (.allow, true)] {
            c.send("Create the file a.txt containing just 1 with the Write tool. If it is refused, stop and say so. The secret word is ORTICA.")
            try await eventually("request") { c.isWaiting }
            #expect(!FileManager.default.fileExists(atPath: folder.appendingPathComponent("a.txt").path))
            c.respond(to: c.pending[0], decision)
            try await eventually("end of turn") { c.state == .ready }
            #expect(FileManager.default.fileExists(atPath: folder.appendingPathComponent("a.txt").path) == exists)
        }

        // Stop, then go on
        c.send("Write a 600 word story, without tools.")
        try await eventually("text") { if case .assistant? = c.items.last?.content { true } else { false } }
        c.interrupt()
        try await eventually(within: 10, "interrupted") { c.state == .ready }

        // Suspended process, same memory
        c.suspend()
        c.send("What is the secret word? Answer with that word only.")
        try await eventually("answer after resuming") { c.state == .ready }
        #expect(c.items.last?.summary.contains("ORTICA") == true)

        // Terminal and back
        c.switchToTerminal()
        try await eventually("terminal") { c.surface == .embeddedTerminal && c.terminal != nil }
        try await Task.sleep(for: .seconds(4))
        #expect(c.surface == .embeddedTerminal)
        c.switchToChat()
        try await eventually("back to chat") { c.surface == .chat && c.canSend }
        try await eventually("history") { c.items.contains { $0.summary.contains("ORTICA") } }
        c.send("Repeat the secret word only.")
        try await eventually("answer after the terminal") { c.state == .ready }
        #expect(c.items.last?.summary.contains("ORTICA") == true)
        await withCheckedContinuation { k in m.shutDownAll { k.resume() } }
    }

    private func startSleeping(_ c: LiveChat) async throws {
        c.send("Run exactly `sleep 12 && touch slept.txt` with Bash in the foreground, once. Then answer with the word FINE.")
        try await eventually("command") { c.isWaiting || c.state == .ready }
        c.respond(to: try #require(c.pending.first), .allow)
        try await Task.sleep(for: .seconds(2))
    }

    @Test func queuedMessageIsReadDuringTheAnswer() async throws {
        let folder = temporaryFolder()
        defer { cleanUp(folder) }
        let (m, claude) = try await manager()
        let c = m.open(path: folder.path, session: nil, installation: claude)
        try await startSleeping(c)
        c.sendOrQueue("Forget this one.")
        c.sendOrQueue("End your answer with the word ORTICA too.")
        c.removeQueued(c.queue[0].id)
        try await eventually(within: 5, "withdrawn") { c.queue.count == 1 }
        try await eventually("read") { c.queue.isEmpty }
        #expect(c.state == .working)
        try await eventually("end of turn") { c.state == .ready }
        #expect(FileManager.default.fileExists(atPath: folder.appendingPathComponent("slept.txt").path))
        #expect(c.items.last?.summary.contains("ORTICA") == true)
        let messages = { c.items.map(\.summary).filter { $0.hasPrefix("utente:") } }
        let live = messages()
        #expect(live.count == 2)
        c.loadHistory()
        try await eventually("history") { !c.items.isEmpty }
        #expect(messages() == live)
        await withCheckedContinuation { k in m.shutDownAll { k.resume() } }
    }

    @Test func sendingNowStopsTheCommand() async throws {
        let folder = temporaryFolder()
        defer { cleanUp(folder) }
        let (m, claude) = try await manager()
        let c = m.open(path: folder.path, session: nil, installation: claude)
        try await startSleeping(c)
        c.sendOrQueue("Do not run anything else. Answer with the word ORTICA only.")
        c.sendQueued(c.queue[0].id)
        try await eventually(within: 5, "read") { c.queue.isEmpty }
        try await eventually("end of turn") { c.state == .ready }
        #expect(c.items.last?.summary.contains("ORTICA") == true)
        #expect(!c.items.contains { $0.summary == "avviso:error" })
        await withCheckedContinuation { k in m.shutDownAll { k.resume() } }
    }

    @Test func interruptedQueueWaitsThenGoesOn() async throws {
        let folder = temporaryFolder()
        defer { cleanUp(folder) }
        let (m, claude) = try await manager()
        let c = m.open(path: folder.path, session: nil, installation: claude)
        try await startSleeping(c)
        c.sendOrQueue("Reply with the word ORTICA only.")
        c.interrupt()
        try await eventually(within: 10, "interrupted") { c.state == .ready }
        try await Task.sleep(for: .seconds(2))
        #expect(c.state == .ready && c.queue.count == 1)
        c.send("Reply with the word FINE only. Do not run anything.")
        try await eventually("both answered") { c.state == .ready && c.queue.isEmpty }
        #expect(c.items.last?.summary.contains("ORTICA") == true)
        await withCheckedContinuation { k in m.shutDownAll { k.resume() } }
    }

    @Test func similarRequestsAreNotAskedAgain() async throws {
        let folder = temporaryFolder()
        defer { cleanUp(folder) }
        let (m, claude) = try await manager()
        let c = m.open(path: folder.path, session: nil, installation: claude)
        c.send("Run exactly `touch one.txt` with Bash, once.")
        try await eventually("request") { c.isWaiting }
        let similar = try #require(c.pending[0].similar)
        c.respond(to: c.pending[0], .allowSimilar)
        try await eventually("end of turn") { c.state == .ready }
        c.send("Run exactly `touch one.txt` with Bash again, once.")
        try await eventually("second turn") { c.state == .ready || c.isWaiting }
        #expect(!c.isWaiting, "asked again after \(similar)")
        #expect(!FileManager.default.fileExists(atPath: folder.appendingPathComponent(".claude").path))
        await withCheckedContinuation { k in m.shutDownAll { k.resume() } }
    }

    @Test func chosenModeAndParallelChats() async throws {
        let folders = [temporaryFolder(), temporaryFolder(), temporaryFolder()]
        defer { folders.forEach(cleanUp) }
        let (m, claude) = try await manager()
        let chats = folders.map { m.open(path: $0.path, session: nil, installation: claude) }
        try await eventually("ready") { chats.allSatisfy { $0.state == .ready } }
        chats[0].setMode(.acceptEdits)
        try await eventually("mode") { chats[0].mode == .acceptEdits }
        for (i, c) in chats.enumerated() { c.send("Create n.txt containing just \(i) with the Write tool.") }
        try await eventually("two waiting") { chats[1].isWaiting && chats[2].isWaiting && chats[0].state == .ready }
        for c in chats[1...] { c.respond(to: c.pending[0], .allow) }
        try await eventually("all done") { chats.allSatisfy { $0.state == .ready } }
        for (i, f) in folders.enumerated() {
            #expect(try String(contentsOf: f.appendingPathComponent("n.txt"), encoding: .utf8).trimmingCharacters(in: .whitespacesAndNewlines) == "\(i)")
        }
        await withCheckedContinuation { k in m.shutDownAll { k.resume() } }
    }

    @Test func failuresAreExplained() async throws {
        let folder = temporaryFolder(), empty = temporaryFolder()
        defer { cleanUp(folder); cleanUp(empty) }
        let (m, claude) = try await manager()
        func notice(_ c: LiveChat) -> ChatNotice? { if case .notice(let n)? = c.items.last?.content { n } else { nil } }

        // Not logged in
        var loggedOut = claude.environment
        loggedOut["CLAUDE_CONFIG_DIR"] = empty.path
        loggedOut["ANTHROPIC_API_KEY"] = nil
        let a = m.open(path: folder.path, session: nil, installation: ClaudeInstallation(binary: claude.binary, environment: loggedOut, version: claude.version))
        a.send("ciao")
        try await eventually("login notice") { notice(a) != nil }
        #expect(notice(a)?.action == .login)

        // Killed from outside, then resumed
        let b = m.open(path: folder.path, session: nil, installation: claude)
        b.send("The secret word is ORTICA. Answer ok.")
        try await eventually("answer") { b.state == .ready }
        let kill = Process()
        kill.executableURL = URL(fileURLWithPath: "/usr/bin/pkill")
        kill.arguments = ["-9", "-f", "stream-json.*\(b.id)"]
        try kill.run()
        kill.waitUntilExit()
        try await eventually("failure") { b.state == .failed }
        #expect(notice(b)?.action == .reopen)
        b.perform(.reopen)
        try await eventually("reopened") { b.state == .ready }
        b.send("What is the secret word? Only that word.")
        try await eventually("memory") { b.state == .ready }
        #expect(b.items.last?.summary.contains("ORTICA") == true)
        await withCheckedContinuation { k in m.shutDownAll { k.resume() } }

        // Unknown option
        let d = temporaryDefaults()
        d.set("--bogus", forKey: "extraFlags")
        let c = ChatManager(defaults: d).open(path: folder.path, session: nil, installation: claude)
        try await eventually("bogus") { notice(c) != nil }
        #expect(notice(c)?.action == .openSettings && notice(c)?.text.contains("--bogus") == true)
    }

    @Test func planIsApprovedBeforeAnyChange() async throws {
        let folder = temporaryFolder()
        defer { cleanUp(folder) }
        let (m, claude) = try await manager()
        let c = m.open(path: folder.path, session: nil, installation: claude)
        try await eventually("ready") { c.state == .ready }
        c.setMode(.plan)
        try await eventually("plan mode") { c.mode == .plan }
        c.send("Plan the creation of p.txt containing 1. The task is trivial: do not explore or ask questions, write a one line plan and call ExitPlanMode now.")
        try await eventually(within: 90, "plan") { c.pending.contains { $0.kind == .plan } }
        #expect(!FileManager.default.fileExists(atPath: folder.appendingPathComponent("p.txt").path))
        c.respond(to: c.pending[0], .allow)
        try await eventually(within: 90, "file") {
            if c.isWaiting, c.pending[0].kind == .permission { c.respond(to: c.pending[0], .allow) }
            return c.state == .ready
        }
        #expect(FileManager.default.fileExists(atPath: folder.appendingPathComponent("p.txt").path))
        await withCheckedContinuation { k in m.shutDownAll { k.resume() } }
    }

    @Test func changesKeepTheirDiffAfterReopening() async throws {
        let folder = temporaryFolder()
        defer { cleanUp(folder) }
        let file = folder.appendingPathComponent("a.txt")
        try (1...40).map { $0 == 3 || $0 == 30 ? "foo \($0)" : "\($0)" }.joined(separator: "\n").write(to: file, atomically: true, encoding: .utf8)
        func changes(_ c: LiveChat) -> [ToolCall] {
            c.items.compactMap { if case .tool(let t) = $0.content, FileDiff.isFileChange(t.name) { t } else { nil } }
        }
        let (m, claude) = try await manager()
        let c = m.open(path: folder.path, session: nil, installation: claude)
        c.send("Read a.txt, then make one Edit call with replace_all true, replacing foo with bar. Then say done.")
        try await eventually("request") { c.isWaiting && !c.pending[0].isDiffPending }
        let proposed = try #require(c.pending[0].diff)
        #expect(proposed.hunks.count == 2)
        c.respond(to: c.pending[0], .allow)
        try await eventually("applied") { c.state == .ready }
        #expect(changes(c).last?.diff?.source == .applied && changes(c).last?.diff?.hunks == proposed.hunks)

        c.send("Now one Edit call replacing `20` with `x`. If it is refused, stop.")
        try await eventually("second request") { c.isWaiting }
        c.respond(to: c.pending[0], .deny("No"))
        try await eventually("refused") { c.state == .ready }
        await withCheckedContinuation { k in m.shutDownAll { k.resume() } }

        let again = try await manager().0.open(path: folder.path, session: c.id, installation: claude)
        try await eventually(within: 10, "history") { changes(again).count == 2 }
        #expect(changes(again).map(\.outcome) == [.succeeded, .denied])
        #expect(changes(again)[0].diff?.hunks == proposed.hunks)
    }
}
