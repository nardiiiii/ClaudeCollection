import Foundation

enum GitError: Error, Equatable {
    case missing, outdated(String)
    case noRepository, bare
    /// The folder belongs to another user, and Git refuses to read it.
    case unsafeOwner(String)
    /// A partial clone without this content, which only the network could bring.
    case notOnThisMac
    case timedOut
    case failed(String)
}

/// Runs the user's own Git, only to read. A repository can name programs that Git starts even while reading, so
/// every command goes through here. See contracts/git-commands.md of specs/004-git-view.
struct GitCommand: Sendable {
    static let minimumVersion = "2.31"

    let binary: String
    /// Folder the commands run in: the root of the repository, once known.
    var folder: String
    /// Filters defined by the repository itself, emptied.
    private var overrides: [(key: String, value: String)] = []

    init(binary: String, folder: String) {
        self.binary = binary
        self.folder = folder
    }

    // MARK: Finding Git

    /// The system one is a placeholder that opens an installer when the developer tools are missing.
    static func locate() async throws -> String {
        for path in ["/opt/homebrew/bin/git", "/usr/local/bin/git"] where FileManager.default.isExecutableFile(atPath: path) {
            return try await checked(path)
        }
        guard (try? await execute("/usr/bin/xcode-select", ["-p"], environment: nil, input: nil))?.status == 0 else { throw GitError.missing }
        return try await checked("/usr/bin/git")
    }

    private static func checked(_ binary: String) async throws -> String {
        let output = try await execute(binary, ["--version"], environment: nil, input: nil)
        guard output.status == 0 else { throw GitError.missing }
        // "git version 2.54.0 (Apple Git-157)"
        let version = output.text.split(whereSeparator: \.isWhitespace).first { $0.first?.isNumber == true }.map(String.init) ?? ""
        guard version.compare(minimumVersion, options: .numeric) != .orderedAscending else { throw GitError.outdated(version) }
        return binary
    }

    // MARK: Opening a repository

    /// Must come before any other command: it finds the root and disarms the filters. `prefix` is the folder of the
    /// project inside the repository, empty or ending with a slash.
    static func open(_ path: String, binary: String) async throws -> (git: GitCommand, repository: GitRepository, prefix: String) {
        var git = GitCommand(binary: binary, folder: path)
        // One question at a time, because a path may contain a newline.
        let root = try await git.value(["rev-parse", "--show-toplevel"])
        let repository = GitRepository(root: root, gitDirectory: try await git.value(["rev-parse", "--absolute-git-dir"]),
                                       isShallow: try await git.value(["rev-parse", "--is-shallow-repository"]) == "true")
        let prefix = try await git.value(["rev-parse", "--show-prefix"])
        git.folder = root
        try await git.disarmFilters()
        return (git, repository, prefix)
    }

    private func value(_ arguments: [String]) async throws -> String {
        var text = String(decoding: try await run(arguments), as: UTF8.self)
        if text.hasSuffix("\n") { text.removeLast() }
        return text
    }

    /// Filters run while Git compares files. Those of the user, such as Git LFS, stay.
    private mutating func disarmFilters() async throws {
        let output = try await execute(["config", "--null", "--show-scope", "--name-only", "--get-regexp", "^filter\\."], input: nil)
        if output.status == 1 { return } // none
        guard output.status == 0 else { throw Self.error(output.errorText) }
        let fields = output.data.split(separator: 0, omittingEmptySubsequences: false).map { String(decoding: $0, as: UTF8.self) }
        var names = Set<String>()
        for i in stride(from: 0, to: fields.count - 1, by: 2) where fields[i] != "global" && fields[i] != "system" {
            // filter.<name>.<setting>, where the name may contain dots
            let key = fields[i + 1].dropFirst("filter.".count)
            if let dot = key.lastIndex(of: ".") { names.insert(String(key[..<dot])) }
        }
        overrides = names.sorted().flatMap { name in
            ["clean", "smudge", "process"].map { ("filter.\(name).\($0)", "") } + [("filter.\(name).required", "false")]
        }
    }

    // MARK: Running

    /// Options shared by `diff` and `show`.
    static let diffOptions = ["--no-ext-diff", "--no-textconv", "--no-color", "--no-relative", "--submodule=short", "--ignore-submodules=dirty", "-M"]

    func run(_ arguments: [String], input: Data? = nil) async throws -> Data {
        let output = try await execute(arguments, input: input)
        guard output.status == 0 else { throw Self.error(output.errorText) }
        return output.data
    }

    private func execute(_ arguments: [String], input: Data?) async throws -> Output {
        let options = ["--no-optional-locks", "--no-pager", "-C", folder,
                       "-c", "core.fsmonitor=false", "-c", "log.showSignature=false", "-c", "protocol.allow=never"]
        return try await Self.execute(binary, options + arguments, environment: environment, input: input)
    }

    private var environment: [String: String] {
        var env = ProcessInfo.processInfo.environment.filter { !$0.key.hasPrefix("GIT_") }
        env["LC_ALL"] = "C"
        // Apps opened from the Finder would not find git-lfs.
        env["PATH"] = [URL(fileURLWithPath: binary).deletingLastPathComponent().path, "/opt/homebrew/bin", "/usr/local/bin",
                       "/usr/bin", "/bin", "/usr/sbin", "/sbin"].joined(separator: ":")
        env["GIT_LITERAL_PATHSPECS"] = "1"
        env["GIT_TERMINAL_PROMPT"] = "0"
        env["GIT_NO_LAZY_FETCH"] = "1"
        // Not with -c, which would cut a filter name at its first "=".
        env["GIT_CONFIG_COUNT"] = String(overrides.count)
        for (i, item) in overrides.enumerated() {
            env["GIT_CONFIG_KEY_\(i)"] = item.key
            env["GIT_CONFIG_VALUE_\(i)"] = item.value
        }
        return env
    }

    static func error(_ text: String) -> GitError {
        if text.contains("dubious ownership") { return .unsafeOwner(text) }
        if text.contains("must be run in a work tree") { return .bare }
        if text.contains("not a git repository") { return .noRepository }
        if text.contains("from promisor remote") || text.contains("lazy fetching disabled") { return .notOnThisMac }
        return .failed(text.trimmingCharacters(in: .whitespacesAndNewlines))
    }

    private struct Output {
        let status: Int32
        let data: Data
        let errorText: String
        var text: String { String(decoding: data, as: UTF8.self) }
    }

    /// Holds the process for the cancellation, which may come before it starts.
    private final class Running: @unchecked Sendable {
        private let lock = NSLock()
        private let process = Process()
        private var isCancelled = false
        private(set) var isTimedOut = false

        func start(_ configure: (Process) -> Void) throws -> Process {
            try lock.withLock {
                if isCancelled { throw CancellationError() }
                configure(process)
                try process.run()
                return process
            }
        }
        func stop(timedOut: Bool = false) {
            lock.withLock {
                isCancelled = true
                guard process.isRunning else { return }
                if timedOut { isTimedOut = true }
                process.terminate()
            }
        }
    }

    private static let queue = DispatchQueue(label: "git", qos: .userInitiated, attributes: .concurrent)
    private static let timeout: TimeInterval = 30

    private static func execute(_ binary: String, _ arguments: [String], environment: [String: String]?, input: Data?) async throws -> Output {
        let running = Running()
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                queue.async {
                    continuation.resume(with: Result { try wait(running, binary, arguments, environment, input) })
                }
            }
        } onCancel: {
            running.stop()
        }
    }

    /// Blocks its thread until the process ends.
    private static func wait(_ running: Running, _ binary: String, _ arguments: [String], _ environment: [String: String]?, _ input: Data?) throws -> Output {
        let out = Pipe(), errors = Pipe(), source = input.map { _ in Pipe() }
        let process: Process
        do {
            process = try running.start { p in
                p.executableURL = URL(fileURLWithPath: binary)
                p.arguments = arguments
                if let environment { p.environment = environment }
                p.standardInput = source ?? FileHandle.nullDevice
                p.standardOutput = out
                p.standardError = errors
            }
        } catch let error as CancellationError {
            throw error
        } catch {
            throw GitError.failed(error.localizedDescription)
        }
        let timer = DispatchWorkItem { running.stop(timedOut: true) }
        DispatchQueue.global().asyncAfter(deadline: .now() + timeout, execute: timer)
        // All the pipes at once: a full one would stop the process while the others wait.
        let others = DispatchGroup()
        if let source, let input {
            let handle = source.fileHandleForWriting
            _ = fcntl(handle.fileDescriptor, F_SETNOSIGPIPE, 1) // the process may end without reading
            queue.async(group: others) {
                try? handle.write(contentsOf: input)
                try? handle.close()
            }
        }
        let errorData = Box()
        queue.async(group: others) { errorData.value = errors.fileHandleForReading.readDataToEndOfFile() }
        let data = out.fileHandleForReading.readDataToEndOfFile()
        others.wait()
        process.waitUntilExit()
        timer.cancel()
        if running.isTimedOut { throw GitError.timedOut }
        return Output(status: process.terminationStatus, data: data, errorText: String(decoding: errorData.value, as: UTF8.self))
    }

    private final class Box: @unchecked Sendable { var value = Data() }
}
