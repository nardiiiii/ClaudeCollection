import Foundation
import Testing
@testable import ClaudeCollection

@Suite struct ClaudeLocatorTests {
    @Test func savedEnvironmentIsPrivateAndDropsWhatNoLongerExists() throws {
        let cache = InstallationCache(url: temporaryFolder().appendingPathComponent("env.json"))
        cache.save(ClaudeInstallation(binary: existingProgram, environment: ["SSH_AUTH_SOCK": "/nonexistent/socket", "KEY": "x"], version: nil))
        #expect(try FileManager.default.attributesOfItem(atPath: cache.url.path)[.posixPermissions] as? Int == 0o600)
        #expect(cache.load(current: ["SSH_AUTH_SOCK": "/now"])?.environment == ["SSH_AUTH_SOCK": "/now", "KEY": "x"])
        cache.save(ClaudeInstallation(binary: "/nonexistent/claude", environment: [:], version: nil))
        #expect(cache.load()?.binary == nil)
    }

    @Test func splitsLikeAShell() {
        #expect(ExtraOptions.split("  --model opus  ") == ["--model", "opus"])
        #expect(ExtraOptions.split("--append-system-prompt 'parla italiano' \"a b\" ''") == ["--append-system-prompt", "parla italiano", "a b", ""])
        #if os(Windows)
        #expect(ExtraOptions.split("--add-dir C:\\Dati\\x") == ["--add-dir", "C:\\Dati\\x"]) // paths need no escaping there
        #else
        #expect(ExtraOptions.split("\"a \\\"b\\\"\" c\\ d") == ["a \"b\"", "c d"])
        #endif
        #expect(ExtraOptions.split("") == [])
        #expect(ExtraOptions.split("--x 'aperta") == nil)
    }

    @Test func findsConflicts() {
        #expect(ExtraOptions.conflicts(in: ["--model", "opus", "--permission-mode", "plan"]).isEmpty)
        #expect(ExtraOptions.conflicts(in: ["-c", "-r", "-p", "--resume=abc", "--no-session-persistence"]) == ["-c", "-r", "-p", "--resume", "--no-session-persistence"])
    }

    @Test func removesOptionInBothForms() {
        #expect(ExtraOptions.removing("--permission-mode", from: ["--permission-mode=plan", "--verbose", "--permission-mode", "auto", "x"]) == ["--verbose", "x"])
    }

    @Test func comparesVersions() {
        #expect(ClaudeInstallation.isVersion("2.1.99", olderThan: "2.1.358"))
        #expect(!ClaudeInstallation.isVersion("2.1.358", olderThan: "2.1.358"))
        #expect(!ClaudeInstallation.isVersion("2.2.0", olderThan: "2.1.358"))
        #expect(ClaudeLocator.parseVersion("2.1.358 (Claude Code)\n") == "2.1.358")
        #expect(ClaudeLocator.parseVersion("errore") == nil)
    }

    @Test func parsesEnvironmentAfterNoise() {
        let data = Data("benvenuto!\nMARK\0PATH=/a:/b\0MULTI=x\ny=z\0".utf8)
        #expect(ClaudeLocator.parseEnvironment(data, marker: "MARK") == ["PATH": "/a:/b", "MULTI": "x\ny=z"])
        #expect(ClaudeLocator.parseEnvironment(Data("niente".utf8), marker: "MARK") == nil)
    }

    @Test func readsTrust() throws {
        let folder = temporaryFolder(), defaults = temporaryDefaults()
        let config = folder.appendingPathComponent("claude.json")
        try Data(#"{"projects":{"/si":{"hasTrustDialogAccepted":true},"/no":{"hasTrustDialogAccepted":false}}}"#.utf8).write(to: config)
        func trusted(_ p: String) -> Bool { FolderTrust.isTrusted(p, defaults: defaults, claudeConfig: config) }
        #expect(trusted("/si"))
        #expect(!trusted("/no"))
        #expect(!trusted("/si/dentro"))
        #expect(!trusted("/altro"))
        FolderTrust.trust("/altro", defaults: defaults)
        #expect(trusted("/altro"))
    }

    @Test func configuredModeFollowsClaudeCodesPrecedence() throws {
        let home = temporaryFolder(), project = temporaryFolder(), managed = temporaryFolder().appendingPathComponent("managed.json")
        func write(_ mode: String, _ file: URL) throws {
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data(#"{"permissions": {"defaultMode": "\#(mode)"}}"#.utf8).write(to: file)
        }
        func mode(_ extra: [String] = []) -> String {
            ConfiguredMode.read(project: project.path, extra: extra, home: home, managed: managed).rawValue
        }
        #expect(mode() == "default")
        try write("auto", home.appendingPathComponent(".claude/settings.json"))
        #expect(mode() == "auto")
        try write("bypassPermissions", project.appendingPathComponent(".claude/settings.local.json"))
        #expect(mode() == "auto") // a project cannot switch the requests off
        try write("plan", project.appendingPathComponent(".claude/settings.json"))
        #expect(mode() == "plan")
        try write("dontAsk", managed)
        #expect(mode() == "dontAsk")
        #expect(mode(["--permission-mode=acceptEdits"]) == "acceptEdits" && mode(["--permission-mode", "auto"]) == "auto")
    }
}
