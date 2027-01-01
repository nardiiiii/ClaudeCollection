import Foundation
#if !ENGINE
import Combine
#endif

/// What the Git view shows about the project on screen. Every load is a task that the next one of its kind cancels,
/// and publishes only if it was not cancelled: data of the previous project never reach the new one.
@MainActor
final class GitStore: ObservableObject {
    enum Phase: Equatable { case loading, ready, unavailable(GitError) }
    enum Content: Equatable {
        case loading
        case diff(FileDiff)
        /// The file as it is now, with the conflict markers.
        case conflict(FileDiff)
        case message(String)
    }
    struct HistoryRow: Equatable, Sendable, Identifiable {
        let commit: GitCommit
        let graph: GraphRow
        var id: String { commit.id }
        var isUncommitted: Bool { id == GitStore.uncommitted }
    }

    @Published private(set) var phase = Phase.loading
    @Published private(set) var repository: GitRepository?
    @Published private(set) var status: GitStatus?
    /// The last refresh failed: what is on screen may be old.
    @Published private(set) var problem: GitError?
    /// Grows at each refresh, so that the visible rows count their lines again.
    @Published private(set) var revision = 0
    /// Lines of the new files, which Git does not count.
    @Published private(set) var newFileLines: [String: GitChange.Lines] = [:]
    @Published var selectedChange: GitChange.ID? {
        didSet { if selectedChange != oldValue { loadChange() } }
    }
    @Published private(set) var changeContent: Content?

    /// The changes that are not in a commit yet, if any, are the first step of the graph; the commits follow.
    @Published private(set) var history: [HistoryRow] = []
    /// Changes when most rows do. Adding thousands of rows to a list on screen stops the app for seconds, making a new
    /// one does not; in a simple refresh the list stays, with its position.
    @Published private(set) var historyVersion = 0
    @Published private(set) var hasOlderCommits = false
    /// Set once the first page is there, also when it is empty.
    @Published private(set) var isHistoryLoaded = false
    @Published private(set) var historyProblem: GitError?
    @Published var showsAllBranches: Bool {
        didSet {
            guard showsAllBranches != oldValue else { return }
            defaults.set(showsAllBranches, forKey: Self.scopeKey)
            loadHistoryIfNeeded()
        }
    }

    @Published var selectedCommit: GitCommit.ID? {
        didSet { if selectedCommit != oldValue { loadCommit() } }
    }
    @Published private(set) var commit: GitCommitDetail?
    @Published private(set) var commitProblem: GitError?
    @Published var selectedFile: GitChange.ID? {
        didSet { if selectedFile != oldValue { loadFile() } }
    }
    @Published private(set) var fileContent: Content?

    struct TransferState: Equatable {
        let kind: GitCommand.Transfer
        /// Nil while it runs.
        var problem: String?
        var isRunning: Bool { problem == nil }
    }
    /// By root: a transfer goes on when the user opens another project.
    @Published private var transfers: [String: TransferState] = [:]
    /// The one of the repository on screen, running or failed.
    var transfer: TransferState? { repository.flatMap { transfers[$0.root] } }

    private struct RemoteCheck {
        var last = Date.distantPast
        var failures = 0
        var problem: String?
    }
    /// By root, as the transfers.
    @Published private var checks: [String: RemoteCheck] = [:]
    private var fetches: [String: Task<Void, Never>] = [:]
    /// Why the remote could not be asked: the comparison with it may be old.
    var remoteProblem: String? { repository.flatMap { checks[$0.root]?.problem } }

    /// The project is only a part of the repository.
    @Published private(set) var isProjectInsideRepository = false
    private(set) var projectPath: String?
    private var isVisible = false
    private var git: GitCommand?
    private var references: [GitReference] = []
    /// What the loaded history was built from.
    private var historySource: HistorySource?
    private var shownAllBranches: Bool?
    private var graph = GraphState()

    private var refreshTask: Task<Void, Never>?
    private var historyTask: Task<Void, Never>?
    private var isLoadingPage = false
    private var changeTask: Task<Void, Never>?
    private var commitTask: Task<Void, Never>?
    private var fileTask: Task<Void, Never>?

    /// Follows the disk and the remote while the view is shown. Otherwise it reads only when asked.
    private let isLive: Bool
    /// False while the window is hidden but the view is still there, as near the clock of Windows.
    var isFollowing = true
    private var followTask: Task<Void, Never>?
    private var rereadTask: Task<Void, Never>?
    private var needsReread = false
    private var wantsRemote = false
    #if os(macOS) && !ENGINE
    private var watches: [String: PhoneWatch] = [:]
    #endif
    private static let remoteInterval: TimeInterval = 60

    private let defaults: UserDefaults
    private let locate: () async throws -> String
    private static let scopeKey = "gitAllBranches"
    /// Takes the place of a commit id for the changes that are not in a commit yet.
    nonisolated static let uncommitted = "uncommitted"
    /// Large, because Git reads it in a moment, while adding rows to a long list stops its scrolling.
    nonisolated static let pageSize = 10_000

    init(defaults: UserDefaults = .standard, isLive: Bool = false, locate: @escaping () async throws -> String = GitCommand.locate) {
        self.defaults = defaults
        self.isLive = isLive
        self.locate = locate
        showsAllBranches = defaults.object(forKey: Self.scopeKey) as? Bool ?? true
    }

    // MARK: Refresh

    func show(_ path: String) {
        isVisible = true
        if path != projectPath {
            reset()
            projectPath = path
        }
        refresh()
        follow()
    }

    /// The view of the previous project disappears after the new one has appeared.
    func hide(_ path: String) {
        guard path == projectPath else { return }
        isVisible = false
        followTask?.cancel()
        watchDisk()
    }

    private func reset() {
        [refreshTask, historyTask, changeTask, commitTask, fileTask].forEach { $0?.cancel() }
        phase = .loading
        (repository, status, problem, git) = (nil, nil, nil, nil)
        newFileLines = [:]
        (selectedChange, selectedCommit, selectedFile) = (nil, nil, nil)
        (changeContent, commit, commitProblem, fileContent) = (nil, nil, nil, nil)
        clearHistory()
        references = []
    }

    private func clearHistory() {
        history = []
        (hasOlderCommits, isHistoryLoaded, isLoadingPage) = (false, false, false)
        (historyProblem, historySource) = (nil, nil)
        graph = GraphState()
    }

    /// Claude may have changed files of the same repository from another project.
    func chatFinished(in path: String) {
        guard let root = repository?.root ?? projectPath else { return }
        if path == projectPath || Paths.same(path, root) || Paths.relative(path, to: root) != nil { read() }
    }

    /// Reads again and asks the remote too.
    func refresh() {
        wantsRemote = true
        read()
    }

    private func read() {
        guard isVisible, let path = projectPath else { return }
        refreshTask?.cancel()
        refreshTask = Task {
            do {
                let (git, repository, prefix) = try await GitCommand.open(path, binary: try await locate())
                let loaded = try await Self.load(git, repository, prefix: prefix)
                guard !Task.isCancelled else { return }
                self.git = git
                references = loaded.references
                if self.repository != repository { self.repository = repository }
                if isProjectInsideRepository == prefix.isEmpty { isProjectInsideRepository = !prefix.isEmpty }
                if status != loaded.status { status = loaded.status }
                (phase, problem) = (.ready, nil)
                revision += 1
                keepChangeSelected()
                loadChange()
                loadHistoryIfNeeded()
                watchDisk()
                if wantsRemote {
                    wantsRemote = false
                    checkRemote(after: checks[repository.root]?.problem == nil ? 10 : Self.remoteInterval)
                }
            } catch {
                guard !Task.isCancelled else { return }
                let error = error as? GitError ?? .failed(error.localizedDescription)
                // A passing failure keeps the last data on screen.
                switch error {
                case .timedOut, .failed, .notOnThisMac: if phase == .ready { problem = error; return }
                default: break
                }
                reset()
                phase = .unavailable(error)
                watchDisk()
            }
        }
    }

    /// Until the last refresh is over, however it ends.
    func refreshed() async { await refreshTask?.value }

    private nonisolated static func load(_ git: GitCommand, _ repository: GitRepository, prefix: String) async throws
        -> (status: GitStatus, references: [GitReference]) {
        async let statusData = git.run(["status", "--porcelain=v2", "-z", "--branch", "--untracked-files=all", "--ignore-submodules=dirty"])
        async let unstagedData = git.run(["diff"] + GitCommand.diffOptions + ["--numstat", "-z"])
        async let stagedData = git.run(["diff", "--cached"] + GitCommand.diffOptions + ["--numstat", "-z"])
        async let referenceData = git.run(["for-each-ref", "--format=%(refname)%1f%(objectname)%1f%(*objectname)%1f%(symref)",
                                           "refs/heads", "refs/remotes", "refs/tags"])
        var status = GitParser.status(try await statusData)
        let unstaged = GitParser.counts(try await unstagedData), staged = GitParser.counts(try await stagedData)
        for i in status.changes.indices {
            let change = status.changes[i]
            switch change.group {
            case .staged: status.changes[i].lines = staged[change.path] ?? .unknown
            case .unstaged:
                status.changes[i].lines = unstaged[change.path] ?? .unknown
                if change.kind == .modified, unstaged[change.path] == .counted(added: 0, removed: 0) { status.changes[i].kind = .permissions }
            case .conflicted, nil: break
            }
            status.changes[i].isOutsideProject = !change.path.hasPrefix(prefix)
        }
        status.operation = operation(in: repository.gitDirectory)
        return (status, GitParser.references(try await referenceData, branch: status.head.branch))
    }

    private nonisolated static func operation(in directory: String) -> GitStatus.Operation? {
        let marks: [(String, GitStatus.Operation)] = [("rebase-merge", .rebase), ("rebase-apply", .rebase), ("MERGE_HEAD", .merge),
                                                      ("CHERRY_PICK_HEAD", .cherryPick), ("REVERT_HEAD", .revert), ("BISECT_LOG", .bisect)]
        return marks.first { FileManager.default.fileExists(atPath: directory + "/" + $0.0) }?.1
    }

    // MARK: Following

    /// Once a minute, also for what the watching leaves out: generated folders, network disks.
    private func follow() {
        followTask?.cancel()
        guard isLive else { return }
        followTask = Task { [weak self] in
            while true {
                try? await Task.sleep(for: .seconds(Self.remoteInterval))
                guard !Task.isCancelled, let self else { return }
                guard isFollowing else { continue }
                filesChanged()
                let failures = repository.flatMap { self.checks[$0.root]?.failures } ?? 0
                // A little less than the pause, or a check that took a second would skip the next one.
                checkRemote(after: min(Self.remoteInterval * pow(2, Double(failures)), 900) - 10)
            }
        }
    }

    /// One reading at a time, and never stopping the one at work: under continuous changes it would never end.
    func filesChanged() {
        guard isVisible else { return }
        needsReread = true
        guard rereadTask == nil else { return }
        rereadTask = Task {
            while needsReread, isVisible {
                await refreshTask?.value
                needsReread = false
                let start = ContinuousClock.now
                read()
                await refreshTask?.value
                // Longer where Git is slow, so that it does not work all the time.
                try? await Task.sleep(for: max(.seconds(1), (ContinuousClock.now - start) * 2))
            }
            rereadTask = nil
        }
    }

    /// On Windows the interface watches, and calls `filesChanged`.
    private func watchDisk() {
        #if os(macOS) && !ENGINE
        var wanted: Set<String> = [], gitFolders: Set<String> = []
        if isLive, isVisible {
            if let repository {
                gitFolders = [repository.gitDirectory, repository.commonDirectory]
                wanted = gitFolders.union([repository.root])
            } else if let projectPath {
                wanted = [projectPath] // a repository may be created
            }
        }
        for (folder, watch) in watches where !wanted.contains(folder) {
            watch.stop()
            watches[folder] = nil
        }
        for folder in wanted where watches[folder] == nil {
            let isGit = gitFolders.contains(folder)
            watches[folder] = PhoneWatch(folder, matters: { isGit ? GitRepository.isState($0) : FileIndex.matters($0, namesChanged: $1) },
                                         onChange: { [weak self] _ in self?.filesChanged() })
        }
        #endif
    }

    /// Never cancelled: stopped halfway, Git could leave its locks in the repository.
    private func checkRemote(after interval: TimeInterval) {
        guard isLive, isFollowing, isVisible, let git, let root = repository?.root, fetches[root] == nil, transfers[root]?.isRunning != true,
              Date.now.timeIntervalSince(checks[root]?.last ?? .distantPast) >= interval else { return }
        fetches[root] = Task {
            var check = checks[root] ?? RemoteCheck()
            do {
                switch try await git.fetch() {
                case .done, .noRemote: check.problem = nil
                case .refused(let setting):
                    check.problem = "La configurazione di questo repository (\(setting)) cambia il modo di collegarsi al remote: per sicurezza l'app non lo fa da sola. Usa git fetch nel terminale."
                }
                check.failures = 0
            } catch {
                check.problem = GitCommand.explanation(of: error)
                check.failures += 1
            }
            check.last = .now
            checks[root] = check
            fetches[root] = nil
            if repository?.root == root { filesChanged() }
        }
    }

    // MARK: Sending and receiving

    func start(_ kind: GitCommand.Transfer) {
        guard let git, let root = repository?.root, transfers[root]?.isRunning != true else { return }
        transfers[root] = TransferState(kind: kind)
        Task {
            await fetches[root]?.value // both write the remote branches
            do {
                try await git.transfer(kind)
                transfers[root] = nil
            } catch {
                transfers[root]?.problem = GitCommand.explanation(of: error)
            }
            chatFinished(in: root) // reads the repository again, if it is still on screen
        }
    }

    /// The user has read why it failed.
    func dismissTransferProblem() {
        guard let root = repository?.root, transfers[root]?.isRunning == false else { return }
        transfers[root] = nil
    }

    // MARK: Changes

    /// The changes in the order of the list.
    var changesByGroup: [(group: GitChange.Group, files: [GitChange])] {
        let groups = Dictionary(grouping: status?.changes ?? [], by: \.group)
        return GitChange.Group.allCases.compactMap { group in groups[group].map { (group, $0) } }
    }

    /// A file moves to another group when it is staged; the first one takes the place of a file that is gone.
    private func keepChangeSelected() {
        let files = changesByGroup.flatMap(\.files)
        guard !files.contains(where: { $0.id == selectedChange }) else { return }
        let path = selectedChange?.split(separator: "\0", maxSplits: 1).last.map(String.init)
        selectedChange = (files.first { $0.path == path } ?? files.first)?.id
    }

    /// Called by the rows on screen: a folder of generated files may hold thousands.
    func countLines(of change: GitChange) async {
        guard change.isUntracked, let path = absolutePath(change.path) else { return }
        let lines = await Task.detached(priority: .utility) { Self.countLines(at: path) }.value
        if !Task.isCancelled, newFileLines[change.path] != lines { newFileLines[change.path] = lines }
    }

    private nonisolated static func countLines(at path: String) -> GitChange.Lines {
        guard let attributes = try? FileManager.default.attributesOfItem(atPath: path) else { return .unknown }
        if attributes[.type] as? FileAttributeType == .typeSymbolicLink { return .counted(added: 1, removed: 0) }
        guard attributes[.type] as? FileAttributeType == .typeRegular, (attributes[.size] as? Int ?? .max) <= 20 * 1024 * 1024,
              let data = FileManager.default.contents(atPath: path) else { return .unknown }
        if data.prefix(8_000).contains(0) { return .binary }
        let count = data.count { $0 == UInt8(ascii: "\n") } + (data.isEmpty || data.last == UInt8(ascii: "\n") ? 0 : 1)
        return .counted(added: count, removed: 0)
    }

    func lines(of change: GitChange) -> GitChange.Lines { change.isUntracked ? newFileLines[change.path] ?? .unknown : change.lines }

    func absolutePath(_ path: String) -> String? { repository.map { $0.root + "/" + path } }

    private func loadChange() {
        changeTask?.cancel()
        guard let git, let change = status?.changes.first(where: { $0.id == selectedChange }), let path = absolutePath(change.path) else {
            changeContent = nil
            return
        }
        // During a refresh the old text stays until the new one is ready.
        if shownChange != change.id { changeContent = .loading }
        shownChange = change.id
        changeTask = Task {
            let content: Content
            if change.kind == .nestedRepository {
                content = .message("È un altro repository Git dentro questo: le sue modifiche si vedono aprendo quella cartella come progetto.")
            } else if change.isUntracked || change.kind == .conflicted {
                let file = await Task.detached(priority: .userInitiated) { FileDiff.untracked(path: path, shownAs: change.path) }.value
                content = switch file {
                case nil: .message("La modifica non c'è più.")
                case let file? where change.kind == .conflicted: .conflict(file.asContext())
                case let file?: .diff(file)
                }
            } else {
                content = await Self.content(of: change, git: git, arguments: change.group == .staged ? ["diff", "--cached"] : ["diff"])
            }
            if !Task.isCancelled, changeContent != content { changeContent = content }
        }
    }
    private var shownChange: GitChange.ID?

    private nonisolated static func content(of change: GitChange, git: GitCommand, arguments: [String], commit: String? = nil) async -> Content {
        // The name went through a replacement: Git would not find it.
        if change.path.contains("\u{FFFD}") { return .message("Il nome del file non è leggibile come testo: il diff non si può mostrare.") }
        let kind: FileDiff.Kind = switch change.kind {
        case .added: .created
        case .deleted: .deleted
        case .renamed: .renamed
        default: .updated
        }
        do {
            let data = try await git.run(arguments + GitCommand.diffOptions + ["--unified=3"] + (commit.map { [$0] } ?? [])
                                         + ["--"] + (change.oldPath.map { [$0] } ?? []) + [change.path])
            return switch GitParser.patch(data, path: change.path, kind: kind) {
            case .diff(let diff): .diff(diff)
            case .permissions: .message("Sono cambiati solo i permessi del file.")
            case .nothing: .message("La modifica non c'è più.")
            }
        } catch {
            return .message((error as? GitError ?? .failed(error.localizedDescription)).explanation)
        }
    }

    // MARK: History

    private struct HistorySource: Equatable {
        let references: [GitReference]
        let tips: [String]
        let head: String?
        let hasChanges: Bool
        let allBranches: Bool

        /// First step of the graph, joined to the current commit.
        func start(_ graph: inout GraphState) -> [HistoryRow] {
            guard hasChanges else { return [] }
            let step = GitCommit(id: GitStore.uncommitted, parents: head.map { [$0] } ?? [], author: "", date: .now, subject: "")
            return zip([step], graph.rows(for: [step])).map(HistoryRow.init)
        }
    }

    private func loadHistoryIfNeeded() {
        guard let git, let status else { return }
        // Tips and not names, so that a commit made between two pages does not move the rows.
        let tips = showsAllBranches ? Array(Set(references.map(\.target) + [status.head.commit].compactMap { $0 })).sorted()
            : [status.head.commit].compactMap { $0 }
        let source = HistorySource(references: references, tips: tips, head: status.head.commit, hasChanges: !status.changes.isEmpty, allBranches: showsAllBranches)
        guard source != historySource || historyProblem != nil else { return }
        historyTask?.cancel()
        let isNew = !isHistoryLoaded || source.allBranches != shownAllBranches
        historySource = source
        isLoadingPage = true
        let count = max(Self.pageSize, history.count)
        var graph = GraphState()
        let start = source.start(&graph)
        // The changes do not wait for the commits, which take long in a huge repository.
        if !isHistoryLoaded { history = start }
        if selectedCommit == nil, source.hasChanges { selectedCommit = Self.uncommitted }
        historyTask = Task {
            do {
                let page = try await Self.page(git, source, skip: 0, count: count, graph: graph)
                guard !Task.isCancelled else { return }
                if isNew { historyVersion += 1 }
                shownAllBranches = source.allBranches
                history = start + page.rows
                (self.graph, hasOlderCommits) = (page.graph, page.rows.count == count)
                (isHistoryLoaded, historyProblem, isLoadingPage) = (true, nil, false)
                if let selectedCommit, !history.contains(where: { $0.id == selectedCommit }) { self.selectedCommit = nil }
            } catch {
                historyFailed(error)
            }
        }
    }

    func loadOlderCommits() {
        guard hasOlderCommits, !isLoadingPage, historyProblem == nil, let git, let source = historySource else { return }
        isLoadingPage = true
        let skip = history.count { !$0.isUncommitted }, graph = graph
        historyTask = Task {
            do {
                let page = try await Self.page(git, source, skip: skip, count: Self.pageSize, graph: graph)
                guard !Task.isCancelled else { return }
                history += page.rows
                (self.graph, hasOlderCommits, isLoadingPage) = (page.graph, page.rows.count == Self.pageSize, false)
            } catch {
                historyFailed(error)
            }
        }
    }

    private func historyFailed(_ error: Error) {
        guard !Task.isCancelled else { return }
        historyProblem = error as? GitError ?? .failed(error.localizedDescription)
        (isLoadingPage, isHistoryLoaded) = (false, true)
    }

    private nonisolated static func page(_ git: GitCommand, _ source: HistorySource, skip: Int, count: Int, graph: GraphState) async throws
        -> (rows: [HistoryRow], graph: GraphState) {
        guard !source.tips.isEmpty else { return ([], graph) }
        let data = try await git.run(["log", "--stdin", "--date-order", "--no-color", "--skip=\(skip)", "-n", "\(count)", "-z",
                                      "--format=%H%x1f%P%x1f%an%x1f%ct%x1f%s"],
                                     input: Data((source.tips.joined(separator: "\n") + "\n").utf8))
        let commits = GitParser.commits(data, references: source.references)
        var graph = graph
        return (zip(commits, graph.rows(for: commits)).map(HistoryRow.init), graph)
    }

    private func loadCommit() {
        commitTask?.cancel()
        (commit, commitProblem, selectedFile) = (nil, nil, nil)
        guard let git, let id = selectedCommit, id != Self.uncommitted else { return }
        commitTask = Task {
            do {
                async let message = git.run(["show", "-s", "-z", "--no-color", "--format=%H%x1f%P%x1f%an%x1f%ae%x1f%ct%x1f%B", id])
                async let files = git.run(["show"] + GitCommand.diffOptions + ["--first-parent", "--format=", "--raw", "--numstat", "-z", id])
                let detail = GitParser.detail(try await message, files: try await files)
                guard !Task.isCancelled else { return }
                commit = detail
                if detail == nil { commitProblem = .failed("Il commit non è leggibile.") }
                selectedFile = detail?.files.first?.id
            } catch {
                if !Task.isCancelled { commitProblem = error as? GitError ?? .failed(error.localizedDescription) }
            }
        }
    }

    private func loadFile() {
        fileTask?.cancel()
        guard let git, let commit, let file = commit.files.first(where: { $0.id == selectedFile }) else { fileContent = nil; return }
        fileContent = .loading
        fileTask = Task {
            let content = await Self.content(of: file, git: git, arguments: ["show", "--first-parent", "--format="], commit: commit.id)
            if !Task.isCancelled { fileContent = content }
        }
    }
}

private extension FileDiff {
    /// The same lines, none of them marked as added.
    func asContext() -> FileDiff {
        var copy = self
        (copy.kind, copy.added) = (.updated, 0)
        for h in copy.hunks.indices {
            for l in copy.hunks[h].lines.indices { copy.hunks[h].lines[l].kind = .context }
        }
        return copy
    }
}

extension GitError {
    #if os(Windows)
    private static let computer = "del PC"
    private static let howToInstall = "Git non è installato. Scaricalo da git-scm.com, installalo e poi torna qui."
    #elseif os(Linux)
    private static let computer = "del sistema"
    private static let howToInstall = "Git non è installato in questa distribuzione Linux. Installalo dal suo terminale, poi torna qui."
    #else
    private static let computer = "del Mac"
    private static let howToInstall = "Git non è installato. Per installarlo apri Terminale ed esegui xcode-select --install, poi torna qui."
    #endif

    var explanation: String {
        switch self {
        case .missing: Self.howToInstall
        case .outdated(let version): "La versione di Git (\(version)) è troppo vecchia: serve la \(GitCommand.minimumVersion) o successiva."
        case .noRepository: "Questo progetto non fa parte di un repository Git."
        case .bare: "È un bare repository: non ha un working tree da mostrare."
        case .unsafeOwner: "La cartella appartiene a un altro utente \(Self.computer) e Git, per sicurezza, non la legge. Se ti fidi, autorizzala dal terminale con git config --global --add safe.directory seguito dal percorso."
        case .notOnThisMac: "Il contenuto non è su questo computer: è un partial clone."
        case .timedOut: "Git non ha risposto in tempo."
        case .failed(let text): text.isEmpty ? "Git non è riuscito a leggere il repository." : "Git non è riuscito a leggere il repository: \(text)"
        }
    }
}
