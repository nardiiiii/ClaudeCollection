import Foundation

/// What the probe found. Never holds text of conversations, account data or the user's name.
@MainActor
final class Report {
    private var lines: [String] = []
    private(set) var failures = 0
    private let title: String

    init(_ title: String) {
        self.title = title
        note("# \(title)")
        note("Sistema: \(Self.system)")
    }

    static var system: String {
        #if os(Windows)
        let name = "Windows"
        #elseif os(Linux)
        let name = FileManager.default.fileExists(atPath: "/proc/sys/fs/binfmt_misc/WSLInterop") ? "Linux in WSL" : "Linux"
        #else
        let name = "macOS"
        #endif
        #if arch(x86_64)
        return name + " x64"
        #else
        return name + " arm64"
        #endif
    }

    func check(_ what: String, _ ok: Bool, _ detail: String = "") {
        if !ok { failures += 1 }
        note("- [\(ok ? "ok" : "NO")] \(what)\(detail.isEmpty ? "" : ": \(Self.masked(detail))")")
    }

    func note(_ text: String) {
        lines.append(text)
        print(text)
        fflush(stdout)
    }

    func save() {
        let name = title.lowercased().map { $0.isASCII && ($0.isLetter || $0.isNumber) ? $0 : "-" }
        let url = URL(fileURLWithPath: FileManager.default.currentDirectoryPath).appendingPathComponent("rapporto-\(String(name)).md")
        do {
            try Data(lines.joined(separator: "\n").utf8).write(to: url)
            print("\nRapporto salvato: \(url.lastPathComponent)")
        } catch { print("\nRapporto non salvato: \(error)") }
    }

    static func masked(_ text: String) -> String {
        let home = FileManager.default.homeDirectoryForCurrentUser.path, user = NSUserName()
        var result = text
        for (secret, name) in [(realPath(home), "~"), (home, "~"), (SessionScanner.encode(realPath(home)), "-CASA"),
                               (user, "UTENTE"), (SessionScanner.encode(user), "UTENTE")] where secret.count > 1 {
            result = result.replacingOccurrences(of: secret, with: name, options: .caseInsensitive)
        }
        return result
    }
}
