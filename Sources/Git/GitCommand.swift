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
    /// Said by the app and not by Git: shown as it is.
    case refused(String)
}

/// Runs the user's own Git. A repository can name programs that Git starts even while reading, so every command goes
/// through here. Only `transfer`, `act` and `fetch` write and use the network. See contracts/git-commands.md of specs/004-git-view
/// and contracts/git-actions.md of specs/013-git-actions.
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

    // MARK: Sending and receiving

    enum Transfer: String, Sendable { case push, pull }

    /// What the user asked for with a click, never on the app's own initiative. It runs as in their terminal, with the
    /// filters and hooks of the repository: without them Git LFS, for example, would leave its placeholders in the files.
    func transfer(_ kind: Transfer) async throws {
        // Only a simple advance: nothing is merged, and no conflict can be left behind.
        try await act(kind == .push ? ["push"] : ["pull", "--no-rebase", "--ff-only"])
    }

    /// One step of what the user asked for from a menu: as `transfer`, only after a click. The names in `arguments` must have
    /// gone through `GitStore.safe`, or they could pass for options.
    @discardableResult
    func act(_ arguments: [String]) async throws -> String {
        // Programs that stay on after Git would keep its output open.
        let options = ["--no-pager", "-C", folder, "-c", "core.fsmonitor=false", "-c", "maintenance.auto=false", "-c", "gc.auto=0"]
        var env = try await transferEnvironment()
        // The messages Git proposes are taken as they are: nobody could close the editor.
        env["GIT_EDITOR"] = ":"
        env["GIT_SEQUENCE_EDITOR"] = ":"
        // Long, because of large files and of the window where the user signs in.
        let output = try await Self.execute(binary, options + arguments, environment: env, input: nil, timeout: 600)
        guard output.status == 0 else {
            // Conflicts are told on the normal output.
            let text = [output.text, output.errorText].map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
            throw GitError.failed(text.joined(separator: "\n"))
        }
        return output.text
    }

    private func transferEnvironment() async throws -> [String: String] {
        var env = environment.filter { !$0.key.hasPrefix("GIT_CONFIG_") }
        env["GIT_LITERAL_PATHSPECS"] = nil
        env["GIT_NO_LAZY_FETCH"] = nil
        let user = Self.userEnvironment.all
        let access = ["GIT_SSH", "GIT_SSH_COMMAND", "GIT_SSH_VARIANT", "GIT_ASKPASS"]
        for (key, value) in user where access.contains(key.uppercased()) { env[key.uppercased()] = value }
        #if !os(Windows)
        // Hooks look for their programs where the user's terminal finds them.
        if let saved = InstallationCache.standard.load()?.environment {
            if let path = saved["PATH"], let own = env["PATH"] { env["PATH"] = own + ":" + path }
            if let socket = saved["SSH_AUTH_SOCK"] { env["SSH_AUTH_SOCK"] = socket }
        }
        #endif
        // Nobody could answer the questions of ssh: it must fail instead of waiting.
        let hasOwnSSH = ["GIT_SSH", "GIT_SSH_COMMAND", "SSH_ASKPASS"].contains { env[$0] != nil }
        if !hasOwnSSH, try await execute(["config", "--get", "core.sshCommand"], input: nil).status == 1 {
            env["GIT_SSH_COMMAND"] = "ssh -o BatchMode=yes"
        }
        return env
    }

    // MARK: Asking the remote

    enum Fetch: Equatable { case done, noRemote, refused(setting: String) }

    /// Brings the news of the remote, without touching files or local branches. It starts by itself, so unlike `transfer` it
    /// runs no program named by the repository, hands the user's access to no one else and never asks anything.
    func fetch(protocols: String = "https:ssh") async throws -> Fetch {
        let listed = try await execute(["config", "--null", "--show-scope", "--name-only", "--list"], input: nil)
        guard listed.status == 0 else { throw Self.error(listed.errorText) }
        let fields = listed.data.split(separator: 0, omittingEmptySubsequences: false).map { String(decoding: $0, as: UTF8.self) }
        let settings = stride(from: 0, to: fields.count - 1, by: 2).map { (scope: fields[$0], key: fields[$0 + 1]) }
        guard settings.contains(where: { $0.key.hasPrefix("remote.") && $0.key.hasSuffix(".url") }) else { return .noRemote }
        if let setting = settings.first(where: { ["local", "worktree"].contains($0.scope) && Self.isUnsafeForFetch($0.key) }) {
            return .refused(setting: setting.key)
        }
        var env = try await transferEnvironment()
        env["GIT_ALLOW_PROTOCOL"] = protocols
        // No window asking to sign in, every minute.
        env["GIT_ASKPASS"] = ""
        env["SSH_ASKPASS_REQUIRE"] = "never"
        env["GCM_INTERACTIVE"] = "never"
        let options = ["--no-pager", "-C", folder, "-c", "core.fsmonitor=false", "-c", "core.hooksPath=/dev/null", "-c", "credential.interactive=false",
                       "-c", "maintenance.auto=false", "-c", "gc.auto=0"]
        let output = try await Self.execute(binary, options + ["fetch", "--quiet", "--no-recurse-submodules", "--no-write-fetch-head"],
                                            environment: env, input: nil, timeout: 120)
        guard output.status == 0 else { throw GitError.failed(output.errorText.trimmingCharacters(in: .whitespacesAndNewlines)) }
        return .done
    }

    /// Settings of a repository that start a program during a fetch, or could send the user's access elsewhere.
    static func isUnsafeForFetch(_ key: String) -> Bool {
        let key = key.lowercased()
        let name = key.split(separator: ".").last.map(String.init) ?? ""
        switch key.prefix(while: { $0 != "." }) {
        case "core": return ["sshcommand", "askpass", "gitproxy", "alternaterefscommand"].contains(name)
        case "hook": return true
        case "credential": return !["username", "usehttppath", "provider"].contains(name)
        case "http": return !["postbuffer", "version", "extraheader", "lowspeedlimit", "lowspeedtime"].contains(name)
        case "remote": return ["uploadpack", "vcs", "proxy", "proxyauthmethod"].contains(name)
        default: return false
        }
    }

    /// Why sending or receiving failed, for the user.
    static func explanation(of error: Error) -> String {
        if case .refused(let text)? = error as? GitError { return text }
        guard case .failed(let text)? = error as? GitError else {
            return error as? GitError == .timedOut ? "Git non ha finito in tempo ed è stato fermato." : error.localizedDescription
        }
        func has(_ parts: String...) -> Bool { parts.contains { text.contains($0) } }
        if has("CONFLICT (", "could not apply", "after resolving the conflicts") {
            return "Ci sono conflitti: i file sono tra le modifiche non committate. Risolvili, anche chiedendolo a Claude nella chat, e poi scegli Continua dal menu Repository della barra; oppure interrompi l'operazione dallo stesso menu."
        }
        if has("stale info") {
            return "Il branch remoto è cambiato dopo l'ultimo fetch: il push forzato è stato rifiutato per non cancellare il lavoro di altri."
        }
        if has("is not fully merged") {
            return "Il branch ha commit che non sono in nessun altro: eliminandolo si perderebbero. Se è quello che vuoi, riprova con l'eliminazione forzata."
        }
        if has("used by worktree", "checked out at") { return "Il branch è in uso in un'altra cartella di lavoro (worktree) dello stesso repository." }
        if has("index.lock") { return "Un altro programma sta usando il repository, forse Claude in una chat. Aspetta che finisca e riprova." }
        if has("Author identity unknown", "Please tell me who you are") {
            return "Git non sa chi è l'autore dei commit. Imposta nome ed email dal menu Repository della barra."
        }
        if has("No local changes to save") { return "Non c'è niente da mettere da parte." }
        if has("nothing to commit", "The previous cherry-pick is now empty", "nothing added to commit") {
            return "Non resta nessuna modifica da mettere in un commit: il contenuto c'è già. Se l'operazione è rimasta in corso, saltala o interrompila dal menu Repository."
        }
        if has("(fetch first)", "(non-fast-forward)") {
            return "Il remote ha commit che qui mancano. Prima serve un pull, un merge o un rebase: li trovi nel menu del branch remoto, sul grafo."
        }
        if has("Not possible to fast-forward", "Diverging branches") {
            return "Il branch locale e quello remoto sono divergenti: serve un merge o un rebase. Li trovi nel menu del branch remoto, sul grafo."
        }
        if has("would be overwritten by", "You have unstaged changes", "contains uncommitted changes", "your local changes would be") {
            return "Alcuni file con modifiche non committate verrebbero sovrascritti o impediscono l'operazione. Fai prima un commit o uno stash."
        }
        if has("Authentication failed", "could not read Username", "could not read Password", "Permission denied (publickey") {
            return "Il remote non ha accettato l'accesso. Esegui una volta git push o git pull nel terminale per accedere, poi riprova."
        }
        if has("transport '"), has("not allowed") {
            return "L'app controlla da sola soltanto i remote HTTPS e SSH. Per questo usa git fetch nel terminale."
        }
        if has("Host key verification failed") {
            return "Il server non è ancora tra quelli conosciuti. Collegati una volta dal terminale per confermarlo, poi riprova."
        }
        if has("Could not resolve host", "Failed to connect", "Could not connect", "Connection timed out") {
            return "Il remote non è raggiungibile. Controlla la connessione e riprova."
        }
        // Hooks may write a lot, and the reason comes last.
        return text.isEmpty ? "Git non ha indicato il motivo." : "Risposta di Git: \(text.suffix(1_000))"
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

    private static func execute(_ binary: String, _ arguments: [String], environment: [String: String]?, input: Data?,
                                timeout: TimeInterval = GitCommand.timeout) async throws -> Output {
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

    /// A command holds a thread and needs up to two more for its pipes. The system gives 64 in all: without a limit, many
    /// commands at once would take them all and wait for each other forever.
    private static let commands: OperationQueue = {
        let queue = OperationQueue()
        queue.maxConcurrentOperationCount = 16
        queue.qualityOfService = .userInitiated
        return queue
    }()

    private static func execute(_ binary: String, _ arguments: [String], environment: [String: String]?, input: Data?,
                                timeout: TimeInterval = GitCommand.timeout) async throws -> Output {
        let running = Running()
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                commands.addOperation {
                    continuation.resume(with: Result { try wait(running, binary, arguments, environment, input, timeout) })
                }
            }
        } onCancel: {
            running.stop()
        }
    }

    /// Blocks its thread until the process ends.
    private static func wait(_ running: Running, _ binary: String, _ arguments: [String], _ environment: [String: String]?, _ input: Data?,
                             _ timeout: TimeInterval) throws -> Output {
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
