import Foundation

/// The user's own Claude Code and the environment their terminal would give it.
struct ClaudeInstallation: Codable {
    let binary: String
    let environment: [String: String]
    let version: String?
    /// False when the shell did not answer and the environment is only the app's own.
    var isFromShell = true

    static let minimumVersion = "2.1.358"
    /// An unreadable version is not treated as old.
    var isOutdated: Bool { version.map { Self.isVersion($0, olderThan: Self.minimumVersion) } ?? false }

    static func isVersion(_ a: String, olderThan b: String) -> Bool {
        a.compare(b, options: .numeric) == .orderedAscending
    }
}

enum ClaudeLocator {
    /// Apps started from the Finder don't get the PATH of the user's shell, so the login shell is asked for it.
    static func locate() async -> ClaudeInstallation? {
        await Task.detached(priority: .userInitiated) { () -> ClaudeInstallation? in
            let shellEnv = loginEnvironment()
            var env = shellEnv ?? ProcessInfo.processInfo.environment
            // Set when this app itself was started from inside a Claude session.
            for key in ["CLAUDECODE", "CLAUDE_CODE_ENTRYPOINT", "CLAUDE_CODE_SSE_PORT", "CLAUDE_CODE_SESSION_ID"] { env[key] = nil }
            guard let binary = findBinary(path: env["PATH"] ?? "") else { return nil }
            let output = run(binary, ["--version"], environment: env, timeout: 10).map { String(decoding: $0, as: UTF8.self) }
            return ClaudeInstallation(binary: binary, environment: env, version: output.flatMap(parseVersion), isFromShell: shellEnv != nil)
        }.value
    }

    static func findBinary(path: String) -> String? {
        let known = Launcher.knownBinaries
        let inPath = path.split(separator: ":").map { "\($0)/claude" }
        return (known + inPath).first { FileManager.default.isExecutableFile(atPath: $0) }
    }

    static func parseVersion(_ output: String) -> String? {
        output.split(whereSeparator: \.isWhitespace).first.map(String.init).flatMap { $0.first?.isNumber == true ? $0 : nil }
    }

    private static func loginEnvironment() -> [String: String]? {
        let shell = ProcessInfo.processInfo.environment["SHELL"] ?? "/bin/zsh"
        // Startup files may print anything, so the real output starts after a marker.
        let marker = "__claude_projects_env__"
        guard let out = run(shell, ["-ilc", "printf '%s\\0' \(marker); /usr/bin/env -0"], environment: nil, timeout: 10) else { return nil }
        return parseEnvironment(out, marker: marker)
    }

    static func parseEnvironment(_ data: Data, marker: String) -> [String: String]? {
        guard let start = data.range(of: Data((marker + "\0").utf8)) else { return nil }
        var env: [String: String] = [:]
        for entry in data[start.upperBound...].split(separator: 0) {
            let pair = String(decoding: entry, as: UTF8.self)
            guard let eq = pair.firstIndex(of: "=") else { continue }
            env[String(pair[..<eq])] = String(pair[pair.index(after: eq)...])
        }
        return env.isEmpty ? nil : env
    }

    private static func run(_ path: String, _ args: [String], environment: [String: String]?, timeout: TimeInterval) -> Data? {
        let p = Process(), out = Pipe()
        p.executableURL = URL(fileURLWithPath: path)
        p.arguments = args
        if let environment { p.environment = environment }
        p.standardInput = FileHandle.nullDevice
        p.standardOutput = out
        p.standardError = FileHandle.nullDevice
        guard (try? p.run()) != nil else { return nil }
        let killer = DispatchWorkItem { kill(p.processIdentifier, SIGKILL) }
        DispatchQueue.global().asyncAfter(deadline: .now() + timeout, execute: killer)
        let data = out.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        killer.cancel()
        return p.terminationStatus == 0 ? data : nil
    }
}

// MARK: - Last known installation

/// What the shell answered last time, so that the first chat after a launch does not wait for it.
struct InstallationCache {
    /// The environment may hold secrets, so only the user can read the file.
    let url: URL

    static let standard = InstallationCache(url: URL.applicationSupportDirectory
        .appendingPathComponent(Bundle.main.bundleIdentifier ?? "ClaudeCollection").appendingPathComponent("shell-environment.json"))

    /// Nil if Claude is no longer where it was.
    func load(current: [String: String] = ProcessInfo.processInfo.environment) -> ClaudeInstallation? {
        guard let data = try? Data(contentsOf: url),
              let saved = try? JSONDecoder().decode(ClaudeInstallation.self, from: data),
              FileManager.default.isExecutableFile(atPath: saved.binary) else { return nil }
        var env = saved.environment
        // The system's socket has a new path after every restart of the Mac; one set by the user stays.
        let socket = "SSH_AUTH_SOCK"
        if let path = env[socket], !FileManager.default.fileExists(atPath: path) { env[socket] = current[socket] }
        return ClaudeInstallation(binary: saved.binary, environment: env, version: saved.version)
    }

    func save(_ installation: ClaudeInstallation) {
        guard let data = try? JSONEncoder().encode(installation) else { return }
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        FileManager.default.createFile(atPath: url.path, contents: data, attributes: [.posixPermissions: 0o600])
    }
}

// MARK: - Extra options

/// The "Opzioni extra" setting, for processes started without a shell.
enum ExtraOptions {
    /// Options that would take the conversation, its folder or its history away from the app.
    private static let conflicting: Set<String> = [
        "-p", "--print", "-c", "--continue", "-r", "--resume", "--session-id", "--fork-session", "--from-pr", "--teleport",
        "--input-format", "--output-format", "--permission-prompt-tool", "--permission-prompts", "--no-session-persistence",
        "--cloud", "--bg", "--background", "-w", "--worktree", "--tmux", "--desktop",
    ]

    /// Splits like a shell would, honouring quotes and backslashes. Returns nil when a quote is left open.
    static func split(_ text: String) -> [String]? {
        var words: [String] = [], word = "", inWord = false
        var quote: Character?
        var chars = text.makeIterator()
        while let c = chars.next() {
            if let q = quote {
                if c == q { quote = nil }
                else if c == "\\", q == "\"", let next = chars.next() { word += next == "\"" || next == "\\" ? "\(next)" : "\\\(next)" }
                else { word.append(c) }
            } else if c == "'" || c == "\"" { quote = c; inWord = true }
            else if c == "\\" { if let next = chars.next() { word.append(next); inWord = true } }
            else if c.isWhitespace { if inWord { words.append(word); word = ""; inWord = false } }
            else { word.append(c); inWord = true }
        }
        guard quote == nil else { return nil }
        return inWord ? words + [word] : words
    }

    static func conflicts(in args: [String]) -> [String] {
        args.map(name).filter(conflicting.contains)
    }

    static func removing(_ option: String, from args: [String]) -> [String] {
        var result: [String] = [], skipValue = false
        for a in args {
            if skipValue { skipValue = false; continue }
            if a == option { skipValue = true; continue }
            if a.hasPrefix(option + "=") { continue }
            result.append(a)
        }
        return result
    }

    private static func name(_ arg: String) -> String {
        arg.hasPrefix("--") ? String(arg.prefix { $0 != "=" }) : arg
    }
}

// MARK: - Permission mode

/// The mode a new `claude -p` starts in, by the documented precedence. Only shown: Claude decides by itself and then reports the real one.
enum ConfiguredMode {
    static let managedSettings = URL(fileURLWithPath: "/Library/Application Support/ClaudeCode/managed-settings.json")

    static func read(project: String, extra: [String],
                     home: URL = FileManager.default.homeDirectoryForCurrentUser, managed: URL = managedSettings) -> PermissionMode {
        if extra.contains("--dangerously-skip-permissions") { return PermissionMode(rawValue: "bypassPermissions") }
        if let mode = option(in: extra) { return PermissionMode(rawValue: mode) }
        let folder = URL(fileURLWithPath: project)
        // Claude Code ignores these two when a project asks for them.
        let fromProject = [".claude/settings.local.json", ".claude/settings.json"]
            .compactMap { defaultMode(folder.appendingPathComponent($0)) }
            .filter { !["auto", "bypassPermissions"].contains($0) }
        let mode = defaultMode(managed) ?? fromProject.first ?? defaultMode(home.appendingPathComponent(".claude/settings.json"))
        return PermissionMode(rawValue: mode ?? "default")
    }

    private static func option(in args: [String]) -> String? {
        let name = "--permission-mode"
        guard let i = args.lastIndex(where: { $0 == name || $0.hasPrefix(name + "=") }) else { return nil }
        if args[i] != name { return String(args[i].dropFirst(name.count + 1)) }
        return i + 1 < args.count ? args[i + 1] : nil
    }

    private static func defaultMode(_ file: URL) -> String? {
        guard let data = try? Data(contentsOf: file),
              let settings = (try? JSONSerialization.jsonObject(with: data)) as? JSONObject else { return nil }
        return (settings["permissions"] as? JSONObject)?["defaultMode"] as? String
    }
}

// MARK: - Folder trust

/// `claude -p` skips the "do you trust this folder?" question, so the app has to ask it.
enum FolderTrust {
    static let defaultsKey = "trustedPaths"

    static func isTrusted(_ path: String, defaults: UserDefaults = .standard, claudeConfig: URL = claudeConfig) -> Bool {
        if (defaults.stringArray(forKey: defaultsKey) ?? []).contains(path) { return true }
        guard let data = try? Data(contentsOf: claudeConfig),
              let projects = ((try? JSONSerialization.jsonObject(with: data)) as? JSONObject)?["projects"] as? JSONObject else { return false }
        return [path, realPath(path)].contains { (projects[$0] as? JSONObject)?["hasTrustDialogAccepted"] as? Bool == true }
    }

    static func trust(_ path: String, defaults: UserDefaults = .standard) {
        let old = defaults.stringArray(forKey: defaultsKey) ?? []
        if !old.contains(path) { defaults.set(old + [path], forKey: defaultsKey) }
    }

    /// Owned by Claude Code: read only.
    static let claudeConfig = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".claude.json")
}

/// Claude Code identifies folders by their real path, e.g. /private/tmp instead of /tmp.
func realPath(_ path: String) -> String {
    guard let r = realpath(path, nil) else { return path }
    defer { free(r) }
    return String(cString: r)
}
