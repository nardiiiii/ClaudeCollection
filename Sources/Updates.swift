import SwiftUI
import AppKit

// MARK: - GitHub releases

enum Releases {
    private static let repository = "nardiiiii/ClaudeCollection"
    static let page = URL(string: "https://github.com/\(repository)/releases")!

    struct Asset: Decodable {
        let name: String
        let size: Int64
        let url: URL
        enum CodingKeys: String, CodingKey { case name, size, url = "browser_download_url" }
    }

    struct Release: Decodable {
        let tag: String
        let draft: Bool
        let prerelease: Bool
        let assets: [Asset]
        enum CodingKeys: String, CodingKey { case tag = "tag_name", draft, prerelease, assets }

        /// The DMG for Apple Silicon, only if it comes from the official repository.
        var dmg: Asset? {
            // GitHub may return the repository name with different letter case than the one configured here.
            let prefix = "\(Releases.page.absoluteString)/download/".lowercased()
            guard let asset = assets.first(where: { $0.name.hasSuffix("-arm64.dmg") }),
                  asset.url.absoluteString.lowercased().hasPrefix(prefix), asset.size > 0 else { return nil }
            return asset
        }
    }

    enum CheckError: Error {
        case unreachable
        /// GitHub also answers this for a private repository, since requests carry no credentials.
        case notFound
        case refused(Int)
        case unreadable

        var explanation: String {
            switch self {
            case .unreachable: "GitHub non risponde. Controlla la connessione e riprova."
            case .notFound: "GitHub non mostra nessuna versione pubblicata: il repository è privato oppure non ha ancora release."
            case .refused(403), .refused(429): "GitHub ha ricevuto troppe richieste da questa rete. Riprova più tardi."
            case .refused(let status): "GitHub ha risposto con l'errore \(status). Riprova più tardi."
            case .unreadable: "La risposta di GitHub non è leggibile."
            }
        }
    }

    static func latest() async throws(CheckError) -> Release {
        var request = URLRequest(url: URL(string: "https://api.github.com/repos/\(repository)/releases/latest")!,
                                 cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 5)
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        guard let (data, response) = try? await URLSession.shared.data(for: request),
              let status = (response as? HTTPURLResponse)?.statusCode else { throw .unreachable }
        guard status != 404 else { throw .notFound }
        guard status == 200 else { throw .refused(status) }
        guard let release = try? JSONDecoder().decode(Release.self, from: data),
              !release.draft, !release.prerelease else { throw .unreadable }
        return release
    }

    /// The published version, if newer than the installed one. Tags carry the workflow run number after it.
    static func newerVersion(tag: String, installed: String) -> String? {
        func version(_ s: String) -> String? {
            s.wholeMatch(of: #/v?(\d+\.\d+\.\d+)(?:-build\.\d+)?/#).map { String($0.1) }
        }
        guard let published = version(tag), let current = version(installed) else { return nil }
        return published.compare(current, options: .numeric) == .orderedDescending ? published : nil
    }
}

// MARK: - Installation

enum UpdateInstaller {
    struct Failure: Error {}

    /// Everything the replacement needs, in a temporary folder of its own.
    struct Prepared {
        let folder: URL
        var dmg: URL { folder.appendingPathComponent("update.dmg") }
        var script: URL { folder.appendingPathComponent("update-mac.sh") }

        /// Starts the script that replaces the app once `pid` has quit, then reopens it.
        func launch(appPath: String, pid: Int32) throws {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/bin/sh")
            process.arguments = [script.path, String(pid), appPath, dmg.path]
            process.standardInput = FileHandle.nullDevice
            process.standardOutput = FileHandle.nullDevice
            process.standardError = FileHandle.nullDevice
            try process.run()
        }

        func discard() { try? FileManager.default.removeItem(at: folder) }
    }

    static func prepare(_ asset: Releases.Asset, script: URL,
                        onProgress: @escaping @Sendable (Double) -> Void) async throws -> Prepared {
        let fm = FileManager.default
        let update = Prepared(folder: fm.temporaryDirectory.appendingPathComponent("claude-projects-update-\(UUID().uuidString)"))
        try fm.createDirectory(at: update.folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        do {
            try await download(asset, to: update.dmg, onProgress: onProgress)
            // Runs from a copy because replacing the app deletes the bundled file.
            try fm.copyItem(at: script, to: update.script)
        } catch {
            update.discard()
            throw error
        }
        return update
    }

    private static func download(_ asset: Releases.Asset, to file: URL,
                                 onProgress: @escaping @Sendable (Double) -> Void) async throws {
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForResource = 10 * 60
        let session = URLSession(configuration: config)
        defer { session.finishTasksAndInvalidate() }
        var observation: NSKeyValueObservation?
        defer { observation?.invalidate() }
        try await withCheckedThrowingContinuation { (done: CheckedContinuation<Void, Error>) in
            let task = session.downloadTask(with: asset.url) { temp, response, error in
                done.resume(with: Result {
                    if let error { throw error }
                    guard let temp, (response as? HTTPURLResponse)?.statusCode == 200 else { throw Failure() }
                    // The temporary file is deleted as soon as this closure returns.
                    try FileManager.default.moveItem(at: temp, to: file)
                    let size = try FileManager.default.attributesOfItem(atPath: file.path)[.size] as? Int64
                    guard size == asset.size else { throw Failure() }
                })
            }
            observation = task.observe(\.countOfBytesReceived) { task, _ in
                onProgress(min(Double(task.countOfBytesReceived) / Double(asset.size), 1))
            }
            task.resume()
        }
    }
}

// MARK: - State

/// Lives as long as the app, so checks go on when only the menu bar is showing.
@MainActor
final class Updater: ObservableObject {
    enum State { case idle, installing, failed }

    @Published private(set) var version: String?
    @Published private(set) var state: State = .idle
    @Published private(set) var progress = 0.0
    @Published private(set) var isChecking = false
    private var lastAnnounced: String?

    static let installedVersion = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? ""

    private static let checkInterval: Duration = .seconds(15 * 60)

    init() {
        Task { [weak self] in
            while !Task.isCancelled {
                await self?.check()
                try? await Task.sleep(for: Self.checkInterval)
            }
        }
    }

    /// The periodic check: a failure never disturbs the user, and each version is announced once.
    private func check() async {
        guard let release = try? await Releases.latest(),
              let newer = Releases.newerVersion(tag: release.tag, installed: Self.installedVersion),
              newer != lastAnnounced, state != .installing else { return }
        lastAnnounced = newer
        version = newer
    }

    /// The check asked by the user: always says how it went, and offers a version dismissed before.
    func checkNow() {
        guard !isChecking, state != .installing else { return }
        isChecking = true
        Task {
            let result: Result<Releases.Release, Releases.CheckError>
            do throws(Releases.CheckError) { result = .success(try await Releases.latest()) } catch { result = .failure(error) }
            isChecking = false
            // Not from this task: an alert would keep the main queue, and the chats, waiting.
            RunLoop.main.perform { MainActor.assumeIsolated { self.report(result) } }
        }
    }

    private func report(_ result: Result<Releases.Release, Releases.CheckError>) {
        let alert = NSAlert()
        var offersInstall = false
        switch result {
        case .failure(let error):
            alert.messageText = "Impossibile cercare aggiornamenti"
            alert.informativeText = error.explanation
        case .success(let release):
            if let newer = Releases.newerVersion(tag: release.tag, installed: Self.installedVersion) {
                lastAnnounced = newer
                version = newer
                offersInstall = true
                alert.messageText = "Versione \(newer) disponibile"
                alert.informativeText = "Hai la \(Self.installedVersion). L'app si chiuderà e si riaprirà aggiornata."
                alert.addButton(withTitle: "Aggiorna e riavvia")
                alert.addButton(withTitle: "Più tardi")
            } else {
                alert.messageText = "Nessun aggiornamento"
                alert.informativeText = "La versione \(Self.installedVersion) è la più recente."
            }
        }
        NSApp.activate()
        if alert.runModal() == .alertFirstButtonReturn, offersInstall { install() }
    }

    func dismiss() { version = nil }

    func install() {
        guard state != .installing else { return }
        progress = 0
        state = .installing
        Task {
            do {
                if let update = try await prepare() {
                    // Not from this task: it would keep the main queue busy while the chats shut down.
                    RunLoop.main.perform { MainActor.assumeIsolated { self.quit(installing: update) } }
                } else {
                    NSWorkspace.shared.open(Releases.page)
                    state = .idle
                }
            } catch {
                state = .failed
            }
        }
    }

    /// Nil when this copy cannot replace itself: the user downloads the release by hand.
    private func prepare() async throws -> UpdateInstaller.Prepared? {
        #if DEBUG
        return nil
        #else
        let app = Bundle.main.bundleURL
        guard app.pathExtension == "app",
              FileManager.default.isWritableFile(atPath: app.deletingLastPathComponent().path),
              let script = Bundle.main.url(forResource: "update-mac", withExtension: "sh", subdirectory: "scripts"),
              let asset = (try? await Releases.latest())?.dmg else { return nil }
        return try await UpdateInstaller.prepare(asset, script: script) { [weak self] fraction in
            Task { @MainActor in
                guard let self, fraction == 1 || fraction - self.progress >= 0.01 else { return }
                self.progress = fraction
            }
        }
        #endif
    }

    /// Returns only if the user cancels quitting because of chats at work.
    /// The script starts when quitting is certain, since it waits for at most a minute.
    private func quit(installing update: UpdateInstaller.Prepared) {
        let observer = NotificationCenter.default.addObserver(
            forName: NSApplication.willTerminateNotification, object: nil, queue: nil) { _ in
            try? update.launch(appPath: Bundle.main.bundlePath, pid: ProcessInfo.processInfo.processIdentifier)
        }
        // An open sheet would otherwise block quitting.
        NSApp.windows.forEach { $0.preventsApplicationTerminationWhenModal = false }
        NSApp.terminate(nil)
        NotificationCenter.default.removeObserver(observer)
        update.discard()
        state = .idle
    }
}

// MARK: - Notice

struct UpdateNotice: View {
    @EnvironmentObject var updater: Updater

    private var detail: String {
        switch updater.state {
        case .idle: "Clicca per aggiornare e riavviare"
        case .installing: "Aggiornamento in corso, l'app si riavvierà"
        case .failed: "Aggiornamento non riuscito"
        }
    }

    var body: some View {
        if let version = updater.version {
            HStack(alignment: .top, spacing: 8) {
                Button { updater.install() } label: {
                    HStack(spacing: 10) {
                        Image(systemName: "square.and.arrow.down").foregroundStyle(.tint)
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Versione \(version) disponibile").fontWeight(.semibold)
                            Text(detail).font(.callout).foregroundStyle(.secondary)
                        }
                    }
                    .contentShape(Rectangle())
                }
                .disabled(updater.state == .installing)

                Button { updater.dismiss() } label: {
                    Image(systemName: "xmark").foregroundStyle(.secondary).frame(width: 20, height: 20)
                }
                .help("Chiudi avviso di aggiornamento")
                .accessibilityLabel("Chiudi avviso di aggiornamento")
            }
            .buttonStyle(.plain)
            .padding(12)
            .background(.regularMaterial)
            .overlay(alignment: .bottom) {
                if updater.state == .installing {
                    Rectangle().fill(.tint)
                        .frame(height: 3)
                        .scaleEffect(x: updater.progress, anchor: .leading)
                        .accessibilityElement()
                        .accessibilityLabel("Avanzamento")
                        .accessibilityValue(Text(updater.progress, format: .percent.precision(.fractionLength(0))))
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(.separator))
            .shadow(color: .black.opacity(0.2), radius: 10, y: 4)
            .fixedSize()
        }
    }
}
