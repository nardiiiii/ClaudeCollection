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
        var isStash: Bool { commit.references.first?.kind == .stash }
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
    @Published var showsRemoteBranches: Bool {
        didSet {
            guard showsRemoteBranches != oldValue else { return }
            defaults.set(showsRemoteBranches, forKey: Self.remoteBranchesKey)
            loadHistoryIfNeeded()
        }
    }
    /// The only branches of the graph, by `GitReference.id`, until another project is opened. Empty: the choice above decides.
    @Published private(set) var branchFilter: Set<String> = []
    /// Goes up when the list has to bring the selected step on screen.
    @Published private(set) var revealRequests = 0

    @Published var selectedCommit: GitCommit.ID? {
        didSet { if selectedCommit != oldValue { comparison = nil; loadCommit() } }
    }
    @Published private(set) var commit: GitCommitDetail?
    /// The selected step is compared with this commit, instead of showing what it changed.
    private var comparison: Comparison?
    private struct Comparison: Equatable {
        let from: String
        /// Nil for the files on disk.
        let to: String?
    }
    /// How the selected file is shown.
    private var fileMode = FileMode.change
    private enum FileMode { case change, whole, current }
    @Published private(set) var commitProblem: GitError?
    @Published var selectedFile: GitChange.ID? {
        didSet { if selectedFile != oldValue { fileMode = .change; loadFile() } }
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

    /// Title of the action under way in each repository. One at a time, and never together with a transfer.
    @Published var actions: [String: String] = [:]
    var action: String? { repository.flatMap { actions[$0.root] } }
    /// Files already seen of the commits under review.
    @Published var reviews: [String: Set<String>] = [:]

    private struct RemoteCheck {
        var last = Date.distantPast
        var failures = 0
        var problem: String?
    }
    /// By root, as the transfers.
    @Published private var checks: [String: RemoteCheck] = [:]
    private(set) var fetches: [String: Task<Void, Never>] = [:]
    /// Why the remote could not be asked: the comparison with it may be old.
    var remoteProblem: String? { repository.flatMap { checks[$0.root]?.problem } }

    /// The project is only a part of the repository.
    @Published private(set) var isProjectInsideRepository = false
    private(set) var projectPath: String?
    private var isVisible = false
    private(set) var git: GitCommand?
    private(set) var references: [GitReference] = []
    private(set) var remotes: [GitRemote] = []
    private(set) var stashes: [GitStash] = []
    private let showsStashes: Bool
    /// What the loaded history was built from.
    private var historySource: HistorySource?
    private var shownScope: Scope?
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
    /// What the user decided about the repositories, the same on the Mac and on its phones: reviews, sites and issues.
    let records: UserDefaults
    /// Showing a file of a commit under review marks it as seen. A phone asks for the files one by one, and says it by itself.
    private let marksSeenFiles: Bool
    private let locate: () async throws -> String
    private static let scopeKey = "gitAllBranches", remoteBranchesKey = "gitRemoteBranches"
    /// Takes the place of a commit id for the changes that are not in a commit yet.
    nonisolated static let uncommitted = "uncommitted"
    /// Large, because Git reads it in a moment, while adding rows to a long list stops its scrolling.
    nonisolated static let pageSize = 10_000

    init(defaults: UserDefaults = .standard, isLive: Bool = false, showsStashes: Bool = true, records: UserDefaults? = nil, marksSeenFiles: Bool = true, locate: @escaping () async throws -> String = GitCommand.locate) {
        self.defaults = defaults
        self.isLive = isLive
        self.showsStashes = showsStashes
        self.records = records ?? defaults
        self.marksSeenFiles = marksSeenFiles
        self.locate = locate
        showsAllBranches = defaults.object(forKey: Self.scopeKey) as? Bool ?? true
        showsRemoteBranches = defaults.object(forKey: Self.remoteBranchesKey) as? Bool ?? true
        reviews = Self.savedReviews(self.records)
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
        (references, remotes, stashes, branchFilter) = ([], [], [], [])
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
                let loaded = try await Self.load(git, repository, prefix: prefix, stashes: showsStashes)
                guard !Task.isCancelled else { return }
                self.git = git
                (references, remotes, stashes) = (loaded.references, loaded.remotes, loaded.stashes)
                let saved = Self.savedReviews(records) // a phone may have changed them
                if reviews != saved { reviews = saved }
                let kept = branchFilter.intersection(references.map(\.id))
                if kept != branchFilter { branchFilter = kept }
                if self.repository != repository { self.repository = repository }
                if isProjectInsideRepository == prefix.isEmpty { isProjectInsideRepository = !prefix.isEmpty }
                if status != loaded.status { status = loaded.status }
                (phase, problem) = (.ready, nil)
                revision += 1
                keepChangeSelected()
                loadChange()
                loadHistoryIfNeeded()
                if let comparison, comparison.to == nil, commit != nil { loadCommit(quietly: true) }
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

    private nonisolated static func load(_ git: GitCommand, _ repository: GitRepository, prefix: String, stashes: Bool) async throws
        -> (status: GitStatus, references: [GitReference], remotes: [GitRemote], stashes: [GitStash]) {
        async let statusData = git.run(["status", "--porcelain=v2", "-z", "--branch", "--untracked-files=all", "--ignore-submodules=dirty"])
        async let unstagedData = git.run(["diff"] + GitCommand.diffOptions + ["--numstat", "-z"])
        async let stagedData = git.run(["diff", "--cached"] + GitCommand.diffOptions + ["--numstat", "-z"])
        async let referenceData = git.run(["for-each-ref", "--format=%(refname)%1f%(objectname)%1f%(*objectname)%1f%(symref)",
                                           "refs/heads", "refs/remotes", "refs/tags"])
        async let remoteData = git.run(["remote", "-v"])
        async let stashData = stashes ? git.run(["stash", "list", "-z", "--no-color", "--format=%H%x1f%P%x1f%an%x1f%ct%x1f%gs"]) : Data()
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
        return (status, GitParser.references(try await referenceData, branch: status.head.branch), GitParser.remotes(try await remoteData),
                GitParser.stashes(try await stashData))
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
        guard isLive, isFollowing, isVisible, let git, let root = repository?.root, fetches[root] == nil, !isBusy(root),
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

    func isBusy(_ root: String) -> Bool { transfers[root]?.isRunning == true || Self.working.contains(root) }
    /// Repositories where something is being done, by this store or by the one of a phone.
    static var working: Set<String> = []

    func start(_ kind: GitCommand.Transfer) {
        guard let git, let root = repository?.root, !isBusy(root) else { return }
        transfers[root] = TransferState(kind: kind)
        Self.working.insert(root)
        Task {
            await fetches[root]?.value // both write the remote branches
            do {
                try await git.transfer(kind)
                transfers[root] = nil
            } catch {
                transfers[root]?.problem = GitCommand.explanation(of: error)
            }
            Self.working.remove(root)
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

    private nonisolated static func content(of change: GitChange, git: GitCommand, arguments: [String], commits: [String] = []) async -> Content {
        // The name went through a replacement: Git would not find it.
        if change.path.contains("\u{FFFD}") { return .message("Il nome del file non è leggibile come testo: il diff non si può mostrare.") }
        let kind: FileDiff.Kind = switch change.kind {
        case .added: .created
        case .deleted: .deleted
        case .renamed: .renamed
        default: .updated
        }
        do {
            let data = try await git.run(arguments + GitCommand.diffOptions + ["--unified=3"] + commits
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

    private struct Scope: Equatable {
        let allBranches: Bool
        let remoteBranches: Bool
        let filter: Set<String>
    }

    private struct HistorySource: Equatable {
        let references: [GitReference]
        let tips: [String]
        let head: String?
        let hasChanges: Bool
        let scope: Scope
        let stashes: [GitStash]

        /// First step of the graph, joined to the current commit.
        func start(_ graph: inout GraphState) -> [HistoryRow] {
            guard hasChanges else { return [] }
            let step = GitCommit(id: GitStore.uncommitted, parents: head.map { [$0] } ?? [], author: "", date: .now, subject: "")
            return zip([step], graph.rows(for: [step])).map(HistoryRow.init)
        }
    }

    private func loadHistoryIfNeeded() {
        guard let git, let status else { return }
        let scope = Scope(allBranches: showsAllBranches, remoteBranches: showsRemoteBranches, filter: branchFilter)
        let shown = references.filter { $0.kind != .remoteBranch || showsRemoteBranches || branchFilter.contains($0.id) }
        // Tips and not names, so that a commit made between two pages does not move the rows.
        let tips: [String], head = status.head.commit
        if !branchFilter.isEmpty { tips = Array(Set(shown.filter { branchFilter.contains($0.id) }.map(\.target))).sorted() }
        else if showsAllBranches { tips = Array(Set(shown.map(\.target) + [head].compactMap { $0 })).sorted() }
        else { tips = [head].compactMap { $0 } }
        // Among chosen branches the changes have a place only above the commit they start from.
        let hasPlace = branchFilter.isEmpty || head.map(tips.contains) ?? true
        let source = HistorySource(references: shown, tips: tips, head: head, hasChanges: !status.changes.isEmpty && hasPlace, scope: scope, stashes: stashes)
        guard source != historySource || historyProblem != nil else { return }
        historyTask?.cancel()
        let isNew = !isHistoryLoaded || source.scope != shownScope
        historySource = source
        isLoadingPage = true
        let count = max(Self.pageSize, history.count { !$0.isUncommitted && !$0.isStash })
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
                shownScope = source.scope
                history = start + page.rows
                (self.graph, hasOlderCommits) = (page.graph, page.isFull)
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
        let skip = history.count { !$0.isUncommitted && !$0.isStash }, graph = graph
        historyTask = Task {
            do {
                let page = try await Self.page(git, source, skip: skip, count: Self.pageSize, graph: graph)
                guard !Task.isCancelled else { return }
                history += page.rows
                (self.graph, hasOlderCommits, isLoadingPage) = (page.graph, page.isFull, false)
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
        -> (rows: [HistoryRow], graph: GraphState, isFull: Bool) {
        guard !source.tips.isEmpty else { return ([], graph, false) }
        let data = try await git.run(["log", "--stdin", "--date-order", "--no-color", "--skip=\(skip)", "-n", "\(count)", "-z",
                                      "--format=%H%x1f%P%x1f%an%x1f%ct%x1f%s"],
                                     input: Data((source.tips.joined(separator: "\n") + "\n").utf8))
        var commits = GitParser.commits(data, references: source.references)
        let isFull = commits.count == count
        if !source.stashes.isEmpty {
            // Each one right above the commit it was made on, in whatever page that is.
            let stashes = Dictionary(grouping: source.stashes.map(\.commit), by: { $0.parents[0] })
            commits = commits.flatMap { (stashes[$0.id] ?? []) + [$0] }
        }
        var graph = graph
        return (zip(commits, graph.rows(for: commits)).map(HistoryRow.init), graph, isFull)
    }

    /// `quietly` leaves the old files on screen until the new ones are ready.
    private func loadCommit(quietly: Bool = false) {
        commitTask?.cancel()
        if !quietly { (commit, commitProblem, selectedFile) = (nil, nil, nil) }
        guard let git, let id = selectedCommit, id != Self.uncommitted else { return }
        let comparison = comparison, newFiles = stashes.first { $0.commit.id == id }?.newFiles
        commitTask = Task {
            do {
                let detail = if let comparison { try await Self.compare(comparison, git: git) } else { try await Self.detail(of: id, newFiles: newFiles, git: git) }
                guard !Task.isCancelled else { return }
                if quietly, commit == detail { return }
                commit = detail
                if detail == nil { commitProblem = .failed("Il commit non è leggibile.") }
                if quietly, detail?.files.contains(where: { $0.id == selectedFile }) == true { loadFile(quietly: true) } else { selectedFile = detail?.files.first?.id }
            } catch {
                if !Task.isCancelled { commitProblem = error as? GitError ?? .failed(error.localizedDescription) }
            }
        }
    }

    private static let fileList = ["--raw", "--numstat", "-z"]

    private nonisolated static func detail(of id: String, newFiles: String?, git: GitCommand) async throws -> GitCommitDetail? {
        async let message = git.run(["show", "-s", "-z", "--no-color", "--format=%H%x1f%P%x1f%an%x1f%ae%x1f%ct%x1f%B", id])
        async let files = git.run(["show"] + GitCommand.diffOptions + ["--first-parent", "--format="] + fileList + [id])
        var detail = GitParser.detail(try await message, files: try await files)
        if let newFiles {
            detail?.files += GitParser.changedFiles(try await git.run(["show"] + GitCommand.diffOptions + ["--format="] + fileList + [newFiles])).map {
                var file = $0
                file.revision = newFiles
                return file
            }
        }
        return detail
    }

    private nonisolated static func compare(_ comparison: Comparison, git: GitCommand) async throws -> GitCommitDetail {
        let data = try await git.run(["diff"] + GitCommand.diffOptions + fileList + [comparison.from] + [comparison.to].compactMap { $0 } + ["--"])
        return GitCommitDetail(id: comparison.to ?? "", parents: [], author: "", email: "", date: .distantPast, message: "",
                               files: GitParser.changedFiles(data), comparedWith: comparison.from)
    }

    /// Shows what changes from one commit to the other, or to the files on disk. The older one comes first.
    func compare(_ id: String, with other: String?) {
        let old: Comparison
        if let selected = other, selected != id, selected != Self.uncommitted {
            if selectedCommit == nil { selectedCommit = id }
            func place(_ id: String) -> Int { history.firstIndex { $0.id == id } ?? 0 }
            old = place(id) > place(selected) ? Comparison(from: id, to: selected) : Comparison(from: selected, to: id)
        } else {
            old = Comparison(from: id, to: nil)
            selectedCommit = id
        }
        comparison = old
        loadCommit()
    }

    func endComparison() {
        guard comparison != nil else { return }
        comparison = nil
        loadCommit()
    }

    func showWholeFile(_ path: String) { show(path, as: .whole) }
    func compareWithCurrent(_ path: String) { show(path, as: .current) }
    func showChange(_ path: String) { show(path, as: .change) }

    private func show(_ path: String, as mode: FileMode) {
        guard let file = commit?.files.first(where: { $0.path == path }) else { return }
        selectedFile = file.id
        fileMode = mode
        loadFile()
    }

    /// Commit where the files of the list are as it shows them; nil for the files on disk.
    private func revision(of file: GitChange) -> String? {
        guard let commit, !commit.id.isEmpty else { return nil }
        return file.revision ?? commit.id
    }

    private func loadFile(quietly: Bool = false) {
        fileTask?.cancel()
        guard let git, let commit, let file = commit.files.first(where: { $0.id == selectedFile }) else { fileContent = nil; return }
        if !quietly { fileContent = .loading }
        let revision = revision(of: file), mode = fileMode
        if marksSeenFiles { markReviewed(file.path, in: commit) }
        fileTask = Task {
            let content: Content
            switch mode {
            case .whole where revision != nil: content = await Self.whole(file, at: revision!, git: git)
            case .current where revision != nil: content = await Self.content(of: file.asModified, git: git, arguments: ["diff"], commits: [revision!])
            default:
                content = if let from = commit.comparedWith {
                    await Self.content(of: file, git: git, arguments: ["diff"], commits: [from] + [revision].compactMap { $0 })
                } else {
                    await Self.content(of: file, git: git, arguments: ["show", "--first-parent", "--format="], commits: [revision ?? commit.id])
                }
            }
            if !Task.isCancelled, fileContent != content { fileContent = content }
        }
    }

    /// The whole file as it was, with no line marked as changed.
    private nonisolated static func whole(_ file: GitChange, at commit: String, git: GitCommand) async -> Content {
        let copy = FileManager.default.temporaryDirectory.appendingPathComponent("git-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: copy) }
        do {
            try await git.run(["cat-file", "blob", "\(commit):\(file.path)"]).write(to: copy)
            return FileDiff.untracked(path: copy.path, shownAs: file.path).map { .diff($0.asContext()) } ?? .message("Il file non è leggibile.")
        } catch {
            return .message((error as? GitError ?? .failed(error.localizedDescription)).explanation)
        }
    }

    // MARK: Looking for steps

    func setFilter(_ ids: Set<String>) {
        guard ids != branchFilter else { return }
        branchFilter = ids
        loadHistoryIfNeeded()
    }

    func reveal(_ id: String) {
        selectedCommit = id
        revealRequests += 1
    }

    /// Selects the next step whose message, author, hash or references hold the text, going round at the end. Only the steps
    /// read so far. Returns the place of the selected one, from 1, and how many there are.
    func find(_ text: String, backwards: Bool = false, staying: Bool = false) -> (place: Int, count: Int) {
        let found = places(of: text)
        guard !found.isEmpty else { return (0, 0) }
        let current = history.firstIndex { $0.id == selectedCommit } ?? -1
        let place = if staying { found.firstIndex { $0 >= current } ?? 0 }
            else if backwards { found.lastIndex { $0 < current } ?? found.count - 1 }
            else { found.firstIndex { $0 > current } ?? 0 }
        reveal(history[found[place]].id)
        return (place + 1, found.count)
    }

    /// Where in the history the text is.
    func places(of text: String) -> [Int] {
        let text = text.trimmingCharacters(in: .whitespaces)
        guard !text.isEmpty else { return [] }
        func has(_ field: String) -> Bool { field.range(of: text, options: [.caseInsensitive, .diacriticInsensitive]) != nil }
        let hash = text.count < 4 ? "-" : text.lowercased() // a shorter one would be found in half of the commits
        return history.indices.filter { i in
            let c = history[i].commit
            return !history[i].isUncommitted && (c.id.hasPrefix(hash) || has(c.subject) || has(c.author) || c.references.contains { has($0.name) })
        }
    }
}

private extension GitChange {
    var asModified: GitChange {
        var copy = self
        (copy.kind, copy.oldPath) = (.modified, nil)
        return copy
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
        case .refused(let text): text
        case .failed(let text): text.isEmpty ? "Git non è riuscito a leggere il repository." : "Git non è riuscito a leggere il repository: \(text)"
        }
    }
}
