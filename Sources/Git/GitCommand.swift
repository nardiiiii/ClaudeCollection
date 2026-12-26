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

    #if os(macOS)
    /// The system one is a placeholder that opens an installer when the developer tools are missing.
    static func locate() async throws -> String {
        for path in ["/opt/homebrew/bin/git", "/usr/local/bin/git"] where FileManager.default.isExecutableFile(atPath: path) {
            return try await checked(path)
        }
        guard (try? await execute("/usr/bin/xcode-select", ["-p"], environment: nil, input: nil))?.status == 0 else { throw GitError.missing }
        return try await checked("/usr/bin/git")
    }
    #else
    static func locate() async throws -> String {
        guard let found = findBinary() else { throw GitError.missing }
        return try await checked(found)
    }

    static func findBinary() -> String? {
        #if os(Windows)
        let name = "git.exe", separator: Character = ";", known = ["C:\\Program Files\\Git\\cmd"]
        #else
        let name = "git", separator: Character = ":", known = ["/usr/bin", "/usr/local/bin"]
        #endif
        // A relative folder in the PATH could be one of the repository being read.
        let folders = (userEnvironment.path ?? "").split(separator: separator).map(String.init).filter { Paths.isAbsolute($0) }
        return (folders + known).map { Paths.join($0, name) }.first { FileManager.default.isExecutableFile(atPath: $0) }
    }
    #endif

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
        var (env, path) = Self.userEnvironment
        env = env.filter { !$0.key.uppercased().hasPrefix("GIT_") }
        env["LC_ALL"] = "C"
        #if os(macOS)
        // Apps opened from the Finder would not find git-lfs.
        env["PATH"] = [URL(fileURLWithPath: binary).deletingLastPathComponent().path, "/opt/homebrew/bin", "/usr/local/bin",
                       "/usr/bin", "/bin", "/usr/sbin", "/sbin"].joined(separator: ":")
        #elseif os(Windows)
        for key in env.keys where key.uppercased() == "PATH" { env[key] = nil }
        env["Path"] = Paths.native(URL(fileURLWithPath: binary).deletingLastPathComponent()) + (path.map { ";" + $0 } ?? "")
        // Windows would look for programs in the current folder first.
        env["NoDefaultCurrentDirectoryInExePath"] = "1"
        #else
        env["PATH"] = URL(fileURLWithPath: binary).deletingLastPathComponent().path + (path.map { ":" + $0 } ?? "")
        #endif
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

    /// On Windows the names of the variables ignore case, and Git may have been installed after the app started.
    private static var userEnvironment: (all: [String: String], path: String?) {
        #if os(Windows)
        let env = ClaudeLocator.withSavedPath(ProcessInfo.processInfo.environment)
        #else
        let env = ProcessInfo.processInfo.environment
        #endif
        return (env, env.first { $0.key.uppercased() == "PATH" }?.value)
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

    private static let timeout: TimeInterval = 30

    #if ENGINE
    /// Holds the process for the cancellation, which may come before it starts, and collects what it prints.
    private final class Running: @unchecked Sendable {
        private let lock = NSLock()
        private var child: ChildProcess?
        private var isCancelled = false
        private var isTimedOut = false
        private var data = Data()
        private var errors = Data()

        func start(_ binary: String, _ arguments: [String], _ environment: [String: String]?, _ input: Data?,
                   then finish: @escaping @Sendable (Result<Output, Error>) -> Void) {
            lock.withLock {
                if isCancelled { finish(.failure(CancellationError())); return }
                do {
                    // The folder of the repository goes in the arguments: nothing must be looked up in it.
                    let child = try ChildProcess(program: binary, arguments: arguments,
                                                 environment: environment ?? ProcessInfo.processInfo.environment, directory: NSTemporaryDirectory(),
                                                 onOutput: { more in self.lock.withLock { self.data.append(more) } },
                                                 onErrors: { more in self.lock.withLock { self.errors.append(more) } },
                                                 onExit: { status in finish(self.result(status)) })
                    if let input { child.write(input) }
                    child.closeInput()
                    self.child = child
                } catch {
                    finish(.failure(GitError.failed("\(error)")))
                }
            }
        }

        private func result(_ status: Int32) -> Result<Output, Error> {
            lock.withLock {
                child = nil
                if isTimedOut { return .failure(GitError.timedOut) }
                if isCancelled { return .failure(CancellationError()) }
                return .success(Output(status: status, data: data, errorText: String(decoding: errors, as: UTF8.self)))
            }
        }

        func stop(timedOut: Bool = false) {
            lock.withLock {
                guard let child else { isCancelled = isCancelled || !timedOut; return }
                if timedOut { isTimedOut = true } else { isCancelled = true }
                child.kill()
            }
        }
    }

    private static func execute(_ binary: String, _ arguments: [String], environment: [String: String]?, input: Data?) async throws -> Output {
        let running = Running()
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                let timer = DispatchWorkItem { running.stop(timedOut: true) }
                DispatchQueue.global().asyncAfter(deadline: .now() + timeout, execute: timer)
                running.start(binary, arguments, environment, input) { result in
                    timer.cancel()
                    continuation.resume(with: result)
                }
            }
        } onCancel: {
            running.stop()
        }
    }
    #else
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
    #endif
}
