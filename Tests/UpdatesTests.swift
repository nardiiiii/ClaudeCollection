import Foundation
import Testing
@testable import ClaudeCollection

@Suite struct ReleasesTests {
    private func release(_ assets: [(name: String, url: String, size: Int)]) throws -> Releases.Release {
        let json: [String: Any] = [
            "tag_name": "v1.0.1-build.2", "draft": false, "prerelease": false,
            "assets": assets.map { ["name": $0.name, "browser_download_url": $0.url, "size": $0.size] },
        ]
        return try JSONDecoder().decode(Releases.Release.self, from: JSONSerialization.data(withJSONObject: json))
    }

    @Test func comparesTheNumericVersionInTheTag() {
        #expect(Releases.newerVersion(tag: "v0.10.0-build.25", installed: "0.9.9") == "0.10.0")
        #expect(Releases.newerVersion(tag: "v0.10.0-build.25", installed: "0.10.0") == nil)
        #expect(Releases.newerVersion(tag: "v0.10.0-build.25", installed: "1.0.0") == nil)
        #expect(Releases.newerVersion(tag: "v2.0.0", installed: "1.99.99") == "2.0.0")
        #expect(Releases.newerVersion(tag: "v2.0.0-rc.1", installed: "1.99.99") == nil)
    }

    @Test func picksTheAppleSiliconDMGFromTheOfficialRepositoryOnly() throws {
        let base = "\(Releases.page.absoluteString)/download/v1.0.1-build.2/"
        let name = "ClaudeCollection-1.0.1-arm64.dmg"
        #expect(try release([("altro.txt", base + "altro.txt", 5), (name, base + name, 7)]).dmg?.size == 7)
        #expect(try release([(name, base.uppercased().replacingOccurrences(of: "HTTPS", with: "https") + name, 7)]).dmg != nil)
        #expect(try release([(name, "https://evil.example/\(name)", 7)]).dmg == nil)
        #expect(try release([(name, base + name, 0)]).dmg == nil)
        #expect(try release([]).dmg == nil)
    }
}

/// Runs the real script on fake apps in a temporary folder.
@Suite struct UpdateScriptTests {
    private let root = temporaryFolder()
    private var app: URL { root.appendingPathComponent("Applications/Fake.app") }
    private var marker: URL { root.appendingPathComponent("launched") }

    @discardableResult
    private func run(_ tool: String, _ arguments: [String]) throws -> Int32 {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: tool)
        p.arguments = arguments
        p.standardOutput = FileHandle.nullDevice
        p.standardError = FileHandle.nullDevice
        try p.run()
        p.waitUntilExit()
        return p.terminationStatus
    }

    /// An app that writes its version to `marker` when it is opened.
    private func writeApp(_ app: URL, version: String) throws {
        let macOS = app.appendingPathComponent("Contents/MacOS")
        try FileManager.default.createDirectory(at: macOS, withIntermediateDirectories: true)
        let executable = macOS.appendingPathComponent("Fake")
        try "#!/bin/sh\necho \(version) > '\(marker.path)'\n".write(to: executable, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: executable.path)
        let info = ["CFBundleExecutable": "Fake", "CFBundleIdentifier": "test.fake.\(UUID().uuidString)", "CFBundlePackageType": "APPL"]
        try PropertyListSerialization.data(fromPropertyList: info, format: .xml, options: 0)
            .write(to: app.appendingPathComponent("Contents/Info.plist"))
        try version.write(to: app.appendingPathComponent("Contents/version"), atomically: true, encoding: .utf8)
    }

    /// What the script printed, to explain a failure: the folder is deleted at the end of the test.
    private var log: Comment {
        Comment(rawValue: (try? String(contentsOf: root.appendingPathComponent("update.log"), encoding: .utf8)) ?? "no log")
    }

    private func installedVersion() throws -> String {
        try String(contentsOf: app.appendingPathComponent("Contents/version"), encoding: .utf8)
    }

    /// Prepares an update as the app does after the download, then quits the "running app".
    private func update(dmg: (URL) throws -> Void) async throws {
        try writeApp(app, version: "old")
        let update = UpdateInstaller.Prepared(folder: root.appendingPathComponent("update"))
        try FileManager.default.createDirectory(at: update.folder, withIntermediateDirectories: true)
        try dmg(update.dmg)
        let script = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../scripts/update-mac.sh")
        try FileManager.default.copyItem(at: script.standardizedFileURL, to: update.script)

        let running = Process()
        running.executableURL = URL(fileURLWithPath: "/bin/sleep")
        running.arguments = ["30"]
        try running.run()
        try update.launch(appPath: app.path, pid: running.processIdentifier)
        try await Task.sleep(for: .milliseconds(500))
        #expect(try installedVersion() == "old")
        #expect(!FileManager.default.fileExists(atPath: marker.path))
        running.terminate()

        let end = Date.now + 30
        while !FileManager.default.fileExists(atPath: marker.path) {
            guard Date.now < end else { Issue.record("the app was not reopened"); return }
            try await Task.sleep(for: .milliseconds(100))
        }
        #expect(!FileManager.default.fileExists(atPath: update.folder.path))
        #expect(try FileManager.default.contentsOfDirectory(atPath: app.deletingLastPathComponent().path) == ["Fake.app"])
    }

    @Test func replacesTheAppAfterItQuitsAndReopensIt() async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        try await update { dmg in
            let source = root.appendingPathComponent("source")
            try writeApp(source.appendingPathComponent("Fake.app"), version: "new")
            #expect(try run("/usr/bin/hdiutil", ["create", "-quiet", "-srcfolder", source.path, "-format", "UDZO", dmg.path]) == 0)
        }
        #expect(try installedVersion() == "new", log)
    }

    @Test func keepsTheOldAppWhenTheDMGIsCorrupt() async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        try await update { try Data("not a disk image".utf8).write(to: $0) }
        #expect(try installedVersion() == "old")
    }
}
