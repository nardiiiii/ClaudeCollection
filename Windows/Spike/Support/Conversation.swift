import CPlatform
import Foundation

/// Kinds of message received, without their content.
private final class Kinds: @unchecked Sendable {
    private let lock = NSLock()
    private var counts: [String: Int] = [:]

    func add(_ line: Data) {
        guard let o = (try? JSONSerialization.jsonObject(with: line)) as? JSONObject else { return count("riga illeggibile") }
        let inner = (o["request"] as? JSONObject)?["subtype"] as? String ?? (o["event"] as? JSONObject)?["type"] as? String
        count([o["type"] as? String, o["subtype"] as? String, inner].compactMap { $0 }.joined(separator: "/"))
    }
    private func count(_ kind: String) { lock.withLock { counts[kind, default: 0] += 1 } }
    var summary: String { lock.withLock { counts.sorted { $0.key < $1.key }.map { "\($0.key) ×\($0.value)" }.joined(separator: ", ") } }
}

/// Drives the app's own `LiveChat`, so what works here is what the app will use.
@MainActor
enum Conversation {
    static func installation(_ report: Report?) async -> ClaudeInstallation? {
        #if os(Windows)
        var environment = ProcessInfo.processInfo.environment
        for key in ["CLAUDECODE", "CLAUDE_CODE_ENTRYPOINT", "CLAUDE_CODE_SSE_PORT", "CLAUDE_CODE_SESSION_ID"] { environment[key] = nil }
        let path = environment.first { $0.key.uppercased() == "PATH" }?.value ?? ""
        let folders = ["\(environment["USERPROFILE"] ?? "")\\.local\\bin"] + path.split(separator: ";").map(String.init)
        let fm = FileManager.default
        guard let binary = folders.map({ "\($0)\\claude.exe" }).first(where: fm.fileExists(atPath:)) else {
            let shim = folders.contains { fm.fileExists(atPath: "\($0)\\claude.cmd") }
            report?.check("Claude Code trovato", false, shim ? "c'è solo claude.cmd" : "")
            return nil
        }
        let version = Processes.output(binary, ["--version"], environment).flatMap(ClaudeLocator.parseVersion)
        let found = ClaudeInstallation(binary: binary, environment: environment, version: version)
        #else
        guard let found = await ClaudeLocator.locate() else {
            report?.check("Claude Code trovato", false)
            return nil
        }
        #endif
        report?.check("Claude Code trovato", !found.isOutdated, "\(found.binary), versione \(found.version ?? "sconosciuta")")
        return found
    }

    private static func chat(in folder: String, _ installation: ClaudeInstallation) -> LiveChat {
        let id = UUID().uuidString.lowercased()
        return LiveChat(id: id, projectPath: folder, configuredMode: .ask, backend: ChatBackend(
            start: { start, mode, model, onEvents, onExit in
                try ClaudeProcess(installation: installation,
                                  arguments: ClaudeProtocol.streamArguments(start, mode: mode ?? .ask, model: model ?? "haiku", extra: []),
                                  directory: folder, onEvents: onEvents, onExit: onExit)
            },
            openTerminal: { start, mode, model, onChange, onExit in
                ClaudeTerminal(installation: installation, arguments: [], directory: folder, onChange: onChange, onExit: onExit)
            },
            transcript: { TranscriptReader.url(session: id, project: folder) }))
    }

    private static func temporaryFolder(_ name: String) throws -> URL {
        let url = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("spike-\(UUID().uuidString.prefix(8))").appendingPathComponent(name)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    // MARK: Checks 2 and 3

    static func run(_ report: Report) async {
        guard let installation = await installation(report) else { return }
        let kinds = Kinds()
        ClaudeProcess.onLine = { kinds.add($0) }
        do {
            let folder = try temporaryFolder("Prova àè").appendingPathComponent("uno.due")
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            async let long: Void = longPath(report, installation)
            let c = chat(in: folder.path, installation)
            await talk(report, c, folder)
            await history(report, c, "con spazi e accenti")
            await end(c)

            _ = try await long
        } catch { report.check("Cartelle di prova", false, "\(error)") }
        report.note("\nMessaggi ricevuti: \(kinds.summary)")
    }

    private static func longPath(_ report: Report, _ installation: ClaudeInstallation) async throws {
        let long = try temporaryFolder((0..<4).map { _ in String(repeating: "cartella-lunga-", count: 4) }.joined(separator: "/"))
        let l = chat(in: long.path, installation)
        l.send("Answer with the single word: ok")
        let answered = await Spike.until(seconds: 60) { l.state == .ready || l.state == .failed } && l.state == .ready
        report.check("Chat in un percorso lungo (\(long.path.count) caratteri)", answered)
        if answered { await history(report, l, "lungo") }
        await end(l)
    }

    private static func talk(_ report: Report, _ c: LiveChat, _ folder: URL) async {
        c.prepare()
        guard await Spike.until(seconds: 60, { c.state == .ready || c.state == .failed }), c.state == .ready else {
            return report.check("Claude pronto", false, lastNotice(c))
        }
        report.check("Claude pronto", true, "modalità \(c.shownMode.rawValue)")
        report.check("Elenco dei comandi", !(c.commands ?? []).isEmpty, "\(c.commands?.count ?? 0)")
        report.check("Elenco dei modelli", !c.models.isEmpty, "\(c.models.count)")
        let limits: String = switch ClaudeProtocol.limitResult(await c.ask(.limits, timeout: .seconds(20))) {
        case .limits: "ricevuti"
        case .noSubscription: "account senza abbonamento"
        default: "non disponibili"
        }
        report.check("Lettura dei limiti", limits != "non disponibili", limits)
        report.check("Lettura del contesto", ClaudeProtocol.contextUsage(await c.ask(.context, timeout: .seconds(20))) != nil)

        let file = folder.appendingPathComponent("a.txt")
        for (decision, name, exists) in [(RequestDecision.deny("No"), "rifiutata", false), (.allow, "approvata", true)] {
            c.send("Create the file a.txt containing just 1 with the Write tool. If it is refused, stop and say so. The secret word is ORTICA.")
            guard await Spike.until(seconds: 90, { !c.pending.isEmpty || c.state == .failed }), let request = c.pending.first else {
                report.check("Richiesta di consenso, poi \(name)", false, "non è arrivata. \(lastNotice(c))")
                return
            }
            let early = FileManager.default.fileExists(atPath: file.path)
            _ = await Spike.until(seconds: 5) { c.pending.first?.isDiffPending != true }
            let diff = c.pending.first?.diff
            c.respond(to: request, decision)
            let ended = await Spike.until(seconds: 90) { c.state == .ready }
            report.check("Azione \(name)", ended && !early && FileManager.default.fileExists(atPath: file.path) == exists,
                         "azione \(request.toolName), diff \(diff == nil ? "assente" : "presente")\(early ? ", FILE CREATO PRIMA DEL CONSENSO" : "")")
        }

        c.send("Write a 600 word story, without tools.")
        _ = await Spike.until(seconds: 60) { if case .assistant? = c.items.last?.content { true } else { false } }
        c.interrupt()
        report.check("Interruzione", await Spike.until(seconds: 15) { c.state == .ready })

        let marker = Spike.marker()
        if await startBackground(c, marker), let task = c.backgroundTasks.first(where: { $0.shownOutcome == .running }) {
            _ = await Spike.until(seconds: 60) { c.state == .ready }
            let accepted = await c.stopTask(task)
            var left = Processes.matching(marker)
            for _ in 0..<20 where left > 0 {
                try? await Task.sleep(for: .milliseconds(300))
                left = Processes.matching(marker)
            }
            report.check("Interruzione di un comando in background", accepted && left == 0, "processi rimasti: \(left)")
        } else { report.check("Comando in background", false, lastNotice(c)) }

        c.suspend()
        c.send("What is the secret word? Answer with that word only.")
        let resumed = await Spike.until(seconds: 90) { c.state == .ready || c.state == .failed }
        report.check("Ripresa con il contesto intatto", resumed && c.items.last?.isAnswer(containing: "ORTICA") == true)
    }

    /// Approves only the command with the marker.
    private static func startBackground(_ c: LiveChat, _ marker: String) async -> Bool {
        c.send("Run exactly this command with your shell tool, with run_in_background set to true, then stop: sleep \(marker)")
        let end = Date.now + 120
        while Date.now < end, c.state != .failed {
            if let request = c.pending.first {
                let command = request.input["command"] as? String ?? ""
                c.respond(to: request, command.contains(marker) ? .allow : .deny("Only the requested command"))
            }
            if c.backgroundTasks.contains(where: { $0.shownOutcome == .running }), Processes.matching(marker) > 0 { return true }
            try? await Task.sleep(for: .milliseconds(200))
        }
        return false
    }

    /// Compares where Claude Code saved the conversation with where the app looks for it.
    private static func history(_ report: Report, _ c: LiveChat, _ what: String) async {
        let base = SessionScanner.claudeProjectsDir
        let expected = SessionScanner.encode(realPath(c.projectPath))
        let folders = (try? FileManager.default.contentsOfDirectory(atPath: base.path)) ?? []
        let actual = folders.first { FileManager.default.fileExists(atPath: base.appendingPathComponent("\($0)/\(c.id).jsonl").path) }
        report.check("Cronologia del percorso \(what)", actual == expected,
                     actual == nil ? "non trovata" : actual == expected ? "nome previsto" : "previsto \(expected), trovato \(actual!)")
        report.check("Elenco delle chat del percorso \(what)", SessionScanner.chats(for: c.projectPath).count == 1)
        guard let actual, SessionScanner.encode(actual) == actual, !actual.isEmpty else { return }
        // Only what this probe created.
        let folder = base.appendingPathComponent(actual)
        try? FileManager.default.removeItem(at: folder.appendingPathComponent("\(c.id).jsonl"))
        try? FileManager.default.removeItem(at: folder.appendingPathComponent(c.id))
        if (try? FileManager.default.contentsOfDirectory(atPath: folder.path))?.isEmpty == true { try? FileManager.default.removeItem(at: folder) }
    }

    private static func end(_ c: LiveChat) async {
        await withCheckedContinuation { done in c.shutDown { done.resume() } }
    }

    private static func lastNotice(_ c: LiveChat) -> String {
        for item in c.items.reversed() { if case .notice(let n) = item.content { return n.text } }
        return "stato \(c.state)"
    }

    // MARK: Check 4

    static func hold(marker: String) async -> Int32 {
        cc_adopt_orphans()
        guard let installation = await installation(nil), let folder = try? temporaryFolder("chiusura") else { print("Claude Code non trovato"); return 1 }
        let c = chat(in: folder.path, installation)
        guard await startBackground(c, marker) else { print("Il comando in background non è partito: \(lastNotice(c))"); return 1 }
        await Spike.holdUntilInputEnds()
        c.shutDown()
        _ = await Spike.until(seconds: 4) { Processes.matching(marker) <= 1 } // this program has the marker too
        cc_kill_descendants()
        return 0
    }
}

private extension ChatItem {
    func isAnswer(containing word: String) -> Bool {
        if case .assistant(let text, _) = content { text.contains(word) } else { false }
    }
}
