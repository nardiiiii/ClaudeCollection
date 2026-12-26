import Foundation

/// Check 5, and the others again inside a distribution. Runs on Windows.
@MainActor
enum Wsl {
    private static var environment: [String: String] {
        var e = ProcessInfo.processInfo.environment
        e["WSL_UTF8"] = "1" // or wsl.exe writes UTF-16
        return e
    }
    private static var program: String { "\(environment["SystemRoot"] ?? "C:\\Windows")\\System32\\wsl.exe" }

    static func run(_ report: Report, distribution: String, engine: String, withClaude: Bool) async {
        #if os(Windows)
        let running = { Processes.output(program, ["--list", "--running", "--quiet"], environment)?.split(whereSeparator: \.isNewline).count }
        let before = running()
        let list = Processes.output(program, ["--list", "--verbose"], environment)
        try? await Task.sleep(for: .seconds(3))
        let after = running()
        report.check("Elenco delle distribuzioni leggibile", list?.contains(distribution) == true)
        report.check("L'elenco non avvia distribuzioni", (after ?? 0) <= (before ?? 0), "attive prima \(before ?? -1), dopo \(after ?? -1)")

        guard let data = FileManager.default.contents(atPath: engine) else { return report.check("Programma Linux leggibile", false) }
        // Fixed text: nothing of the user's is ever interpreted by a shell.
        let install = "d=\"$HOME/.cache/claudecollection-spike\"; mkdir -p \"$d\" && cat > \"$d/spike\" && chmod 700 \"$d/spike\" && sha256sum \"$d/spike\""
        let answer = Processes.output(program, ["-d", distribution, "--exec", "/bin/sh", "-c", install], environment, input: data, timeout: 180) ?? ""
        let words = answer.split(whereSeparator: \.isWhitespace).map(String.init)
        let digest = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
        guard words.count == 2, words[0] == digest else { return report.check("Programma copiato nella distribuzione", false) }
        report.check("Programma copiato nella distribuzione", true, "\(data.count / 1_048_576) MB")
        let path = words[1], base = ["-d", distribution, "--exec", path]

        let line = Data("{\"testo\":\"".utf8) + Data(String(repeating: "àè€ 😀 \\r\\n", count: 600_000).utf8) + Data("\"}".utf8)
        let start = Date.now
        let back = Processes.output(program, base + ["eco"], environment, input: line + Data("\n".utf8), timeout: 120)
        report.check("Riga da \(line.count / 1_048_576) MB intatta", back.map { Data($0.utf8) } == line,
                     String(format: "%.1f s", Date.now.timeIntervalSince(start)))

        let odd = "a b;c\"d$HOME'è\\"
        let echoed = Processes.output(program, ["-d", distribution, "--exec", "/usr/bin/printf", "%s", odd], environment)
        report.check("Argomenti con spazi e simboli intatti", echoed == odd, echoed ?? "nessuna risposta")
        let converted = Processes.output(program, ["-d", distribution, "--exec", "/usr/bin/wslpath", "-u", "C:\\Windows"], environment)
        report.check("Conversione dei percorsi", converted?.hasSuffix("/Windows") == true, converted ?? "nessuna risposta")

        let count: (String) async -> Int = { marker in
            Processes.output(program, base + ["spike-find", marker], environment).flatMap { Int($0) } ?? -1
        }
        for hold in withClaude ? ["tieni", "tieni-claude"] : ["tieni"] {
            let what = hold == "tieni" ? "in WSL" : "in WSL con Claude"
            async let closed: Void = Spike.leftovers(report, "\(what), alla chiusura di stdin", abruptly: false, hold: hold, launch: (program, base), count: count)
            async let killed: Void = Spike.leftovers(report, "\(what), terminando wsl.exe di colpo", abruptly: true, hold: hold, launch: (program, base), count: count)
            _ = await (closed, killed)
        }
        if withClaude {
            report.note("\nDialogo con Claude nella distribuzione:\n")
            let text = Processes.output(program, ["-d", distribution, "--cd", "/tmp", "--exec", path, "claude"], environment, timeout: 900) ?? "nessuna risposta"
            report.note(text)
            report.check("Dialogo con Claude in WSL", text.contains("tutto riuscito"))
        }
        #else
        report.check("Prova eseguita da Windows", false)
        #endif
    }
}
