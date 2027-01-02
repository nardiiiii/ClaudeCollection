import SwiftUI
import UIKit

/// A branch, tag, remote branch or stash beside a commit.
struct ReferenceChip: View {
    let reference: RemoteCommitRow.Reference
    var isFull = false

    private var symbol: String {
        switch reference.kind {
        case "branch": "arrow.triangle.branch"
        case "tag": "tag"
        case "stash": "tray"
        default: "cloud"
        }
    }

    private var kindName: String {
        switch reference.kind {
        case "branch": "Branch"
        case "tag": "Tag"
        case "stash": "Stash"
        default: "Branch remoto"
        }
    }

    var body: some View {
        HStack(spacing: 3) {
            Image(systemName: symbol).imageScale(.small)
            Text(reference.name).lineLimit(isFull ? nil : 1)
        }
        .font(.caption)
        .foregroundStyle(reference.isCurrent ? Color.white : Color.primary)
        .padding(.horizontal, 6)
        .padding(.vertical, 2)
        .background(reference.isCurrent ? Color.accentColor : Color(uiColor: .quaternarySystemFill), in: Capsule())
        .fixedSize(horizontal: false, vertical: true)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(kindName) \(reference.name)")
    }
}

/// Why the repository cannot be shown.
struct GitUnavailable: View {
    let fields: RemoteGitFields

    var body: some View {
        ContentUnavailableView {
            Label(fields.isNoRepository ? "Nessun repository Git" : "Git non disponibile", systemImage: "arrow.triangle.branch")
        } description: {
            Text(fields.error ?? "Git non ha risposto in tempo.")
        }
    }
}

/// What was searched for, and with which part of the history.
struct GitSearch: Hashable {
    let text: String
    let scope: GitScope
}

/// The Git tab of a project: the branch, what is to push or pull, and the history as a graph.
struct GitView: View {
    let session: MacSession
    let project: String
    @Binding var scope: GitScope
    @Environment(\.dynamicTypeSize) private var textSize
    @Environment(AppModel.self) private var model
    /// The last history received: the Mac drops it while another view is open, and the rows must not flash back.
    @State private var kept: RemoteGit?
    /// The push or pull the user is asked about, with the values shown in the question.
    @State private var asked: Move?
    @State private var runner: GitRunner
    @State private var query = ""
    @State private var found: Found?
    @State private var problem: String?
    /// The search on its way, so that the same one is not asked twice.
    @State private var running: GitSearch?

    struct Move {
        let isPush: Bool, branch: String, upstream: String, count: Int
    }

    private struct Found: Equatable {
        let search: GitSearch
        let rows: [RemoteCommitRow]
        let count: Int
    }

    init(session: MacSession, project: String, scope: Binding<GitScope>) {
        self.session = session
        self.project = project
        _scope = scope
        _runner = State(initialValue: GitRunner(session: session, project: project, scope: scope))
    }

    /// The history may still be the one of another view: only the one in front counts.
    private var current: RemoteGit? {
        session.view == .git(project: project, scope: scope) && session.git?.isLoaded == true ? session.git : nil
    }

    /// Filters beyond all and current branches, and search, are only there when the Mac has the feature.
    private var hasFeature: Bool { session.features.contains("gitActions") }

    private var search: GitSearch {
        GitSearch(text: query.trimmingCharacters(in: .whitespacesAndNewlines), scope: scope)
    }

    var body: some View {
        Group {
            if let git = current ?? kept {
                content(git)
            } else {
                waiting
            }
        }
        .safeAreaInset(edge: .top, spacing: 0) { LinkBar(session: session) }
        .onChange(of: current.map(ObjectIdentifier.init), initial: true) { _, _ in
            if let current { kept = current }
        }
        .task(id: search) { await searchAfterPause() }
        .gitActions(runner)
    }

    @ViewBuilder private var waiting: some View {
        if let reason = session.goneReason {
            VStack(spacing: 12) {
                Text(reason).foregroundStyle(.secondary)
                Button("Riprova") { session.reload() }.buttonStyle(.bordered)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            ProgressView("Lettura del repository…").frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    @ViewBuilder private func content(_ git: RemoteGit) -> some View {
        switch git.fields.phase {
        case "unavailable": GitUnavailable(fields: git.fields)
        case "loading": ProgressView("Lettura del repository…").frame(maxWidth: .infinity, maxHeight: .infinity)
        default: list(git)
        }
    }

    /// Nothing between a row and the next: the lines of the graph must meet.
    private static let insets = EdgeInsets(top: 0, leading: 12, bottom: 0, trailing: 12)

    private func list(_ git: RemoteGit) -> some View {
        let head = git.fields.head?.commit, count = git.fields.fileCount
        let isSearching = !search.text.isEmpty
        return ScrollViewReader { proxy in
            List {
                header(git).listRowSeparator(.hidden).listRowInsets(Self.insets)
                if isSearching {
                    results.listRowSeparator(.hidden).listRowInsets(Self.insets)
                } else {
                    ForEach(git.rows) { row in
                        CommitRow(mac: session.id, project: project, scope: scope, row: row, isCurrent: row.id == head, fileCount: count,
                                  onActions: session.canActOnGit ? { runner.open(.step(row.id), title: row.subject) } : nil)
                            .equatable()
                            .listRowSeparator(.hidden)
                            .listRowInsets(Self.insets)
                    }
                    tail(git).listRowSeparator(.hidden).listRowInsets(Self.insets)
                }
            }
            .listStyle(.plain)
            .environment(\.defaultMinListRowHeight, 0)
            .onChange(of: runner.scrollTarget) { _, id in
                guard let id else { return }
                withAnimation(.calm(.default)) { proxy.scrollTo(id, anchor: .top) }
                runner.scrollTarget = nil
            }
        }
        .confirmationDialog(asked?.isPush == false ? "Ricevere i commit?" : "Inviare i commit?", isPresented: isAsking, titleVisibility: .visible, presenting: asked) { move in
            Button(move.isPush ? "Push" : "Pull") {
                model.act(move.isPush ? "git.push" : "git.pull", ["project": project, "branch": move.branch, "confirmed": true], on: session)
            }
        } message: { move in
            Text(move.isPush
                 ? "Invierai \(move.count) commit di “\(move.branch)” a “\(move.upstream)”. Saranno visibili a chi usa il repository."
                 : "Riceverai \(move.count) commit di “\(move.upstream)” in “\(move.branch)”. I file del progetto sul Mac cambieranno.")
        }
    }

    private var isAsking: Binding<Bool> {
        Binding(get: { asked != nil }, set: { if !$0 { asked = nil } })
    }

    /// The rows found by the search, without the graph: they are not next to each other.
    @ViewBuilder private var results: some View {
        if let problem, found == nil {
            Label(problem, systemImage: "exclamationmark.triangle").foregroundStyle(.secondary).padding(.vertical, 12)
        } else if let found, found.search == search {
            VStack(alignment: .leading, spacing: 4) {
                Text(found.count == 1 ? "1 risultato" : "\(found.count) risultati").font(.callout).foregroundStyle(.secondary)
                if found.count > found.rows.count {
                    Text("Mostrati i primi \(found.rows.count)").font(.footnote).foregroundStyle(.secondary)
                }
            }
            .padding(.vertical, 8)
            ForEach(found.rows) { row in
                CommitRow(mac: session.id, project: project, scope: scope, row: row, isCurrent: false, fileCount: 0, showsGraph: false,
                          onActions: session.canActOnGit ? { runner.open(.step(row.id), title: row.subject) } : nil)
                    .equatable()
                    .listRowSeparator(.hidden)
                    .listRowInsets(Self.insets)
            }
        } else {
            ProgressView().frame(maxWidth: .infinity).padding(.vertical, 12)
        }
    }

    /// The branch, what is to push or pull, and the filter of the history.
    private func header(_ git: RemoteGit) -> some View {
        let fields = git.fields, head = fields.head, transfer = git.transfer
        let busy = transfer?.isRunning == true
        let acting = session.acting.contains { ["git.push", "git.pull", "git.begin", "git.perform"].contains($0.name) }
        let canMove = session.canWrite && session.isLinked && head?.kind == "branch" && !busy && !acting
        let branch = head?.name ?? "", short = head?.commit.map { String($0.prefix(7)) } ?? ""
        return VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline) {
                Label(head?.name ?? "Detached HEAD su \(short)", systemImage: "arrow.triangle.branch")
                    .font(.headline)
                Spacer(minLength: 8)
                if session.canActOnGit {
                    Button { runner.open(.repository, title: "Repository") } label: {
                        Image(systemName: "ellipsis.circle").font(.title3)
                    }
                    .accessibilityLabel("Repository")
                }
            }
            if let up = fields.upstream {
                if let ahead = up.ahead, let behind = up.behind {
                    if ahead == 0 && behind == 0 {
                        Text("Up to date").foregroundStyle(.secondary)
                    }
                    if canMove {
                        HStack(spacing: 8) {
                            if ahead > 0 {
                                Button { asked = Move(isPush: true, branch: branch, upstream: up.name, count: ahead) } label: {
                                    Label("Push (\(ahead))", systemImage: "arrow.up")
                                }
                                .buttonStyle(.bordered)
                            }
                            if behind > 0 {
                                Button { asked = Move(isPush: false, branch: branch, upstream: up.name, count: behind) } label: {
                                    Label("Pull (\(behind))", systemImage: "arrow.down")
                                }
                                .buttonStyle(.bordered)
                            }
                        }
                    } else {
                        if ahead > 0 { Label("\(ahead) da inviare", systemImage: "arrow.up").foregroundStyle(.secondary) }
                        if behind > 0 { Label("\(behind) da ricevere", systemImage: "arrow.down").foregroundStyle(.secondary) }
                    }
                } else {
                    Text("Branch remoto assente").foregroundStyle(.secondary)
                }
            }
            if let operation = fields.operation {
                if session.canActOnGit {
                    Button { runner.open(.operation, title: "Operazione in corso") } label: {
                        Label("\(operation) in corso", systemImage: "exclamationmark.triangle")
                    }
                    .foregroundStyle(.orange)
                } else {
                    Label("\(operation) in corso", systemImage: "exclamationmark.triangle").foregroundStyle(.orange)
                }
            }
            if acting {
                HStack(spacing: 8) {
                    ProgressView()
                    Text("Operazione in corso…")
                }
            }
            if fields.problem != nil {
                Label("Non aggiornato", systemImage: "exclamationmark.triangle").foregroundStyle(.secondary)
            }
            if fields.isInside, let repository = fields.repository {
                Label(repository, systemImage: "folder").foregroundStyle(.secondary)
            }
            if busy {
                HStack(spacing: 8) {
                    ProgressView()
                    Text(transfer?.isPush == true ? "Invio in corso…" : "Ricezione in corso…")
                }
            }
            if let transfer, !transfer.isRunning, let problem = transfer.problem {
                VStack(alignment: .leading, spacing: 8) {
                    Label(problem, systemImage: "exclamationmark.triangle")
                    if session.canWrite {
                        Button("Chiudi") { model.act("git.dismissTransfer", ["project": project], on: session) }
                            .buttonStyle(.bordered)
                    }
                }
                .foregroundStyle(.red)
                .padding(10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color.red.opacity(0.12), in: RoundedRectangle(cornerRadius: 10))
            }
            if let picked = runner.picked {
                HStack(spacing: 8) {
                    Label("Confronto: scelto \(String(picked.prefix(7)))", systemImage: "arrow.left.arrow.right")
                    Spacer(minLength: 8)
                    Button("Togli") { runner.picked = nil }.buttonStyle(.bordered)
                }
                .font(.callout)
            }
            // With the largest texts the menu takes the whole width, and nothing would be left to write in.
            let line = textSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8)) : AnyLayout(HStackLayout(spacing: 8))
            line {
                branchMenu(fields)
                if hasFeature {
                    TextField("Cerca nel grafo", text: $query)
                        .textFieldStyle(.roundedBorder)
                        .submitLabel(.search)
                        .autocorrectionDisabled()
                        .textInputAutocapitalization(.never)
                        .onSubmit { Task { await find(search) } }
                }
            }
        }
        .labelStyle(CloseLabel())
        .padding(.vertical, 12)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// All, the current branch, and with the feature the remote branches and a choice of them.
    private func branchMenu(_ fields: RemoteGitFields) -> some View {
        let only = scope.only
        let label: String = if only.count == 1 {
            fields.branches.first { $0.id == only[0] }?.name ?? "1 branch"
        } else if only.count > 1 {
            "\(only.count) branch"
        } else {
            scope.allBranches ? "Tutti i branch" : "Solo branch corrente"
        }
        return Menu {
            choiceButton("Tutti i branch", only.isEmpty && scope.allBranches) {
                scope.allBranches = true
                scope.only = []
            }
            choiceButton("Solo branch corrente", only.isEmpty && !scope.allBranches) {
                scope.allBranches = false
                scope.only = []
            }
            if hasFeature {
                Toggle("Mostra branch remoti", isOn: $scope.remoteBranches)
                Menu("Scegli i branch") {
                    ForEach(fields.branches) { branch in
                        Toggle(branch.name, isOn: Binding(
                            get: { scope.only.contains(branch.id) },
                            set: { on in
                                if on { scope.only.append(branch.id) } else { scope.only.removeAll { $0 == branch.id } }
                            }))
                    }
                }
            }
        } label: {
            Label(label, systemImage: "line.3.horizontal.decrease.circle")
                .font(.callout)
        }
        .fixedSize()
    }

    private func choiceButton(_ title: String, _ isSelected: Bool, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            if isSelected { Label(title, systemImage: "checkmark") } else { Text(title) }
        }
    }

    /// Waits a moment after typing, as the search is asked of the Mac.
    private func searchAfterPause() async {
        let key = search
        guard !key.text.isEmpty else {
            found = nil
            problem = nil
            return
        }
        try? await Task.sleep(for: .milliseconds(400))
        guard !Task.isCancelled else { return }
        await find(key)
    }

    private func find(_ key: GitSearch) async {
        guard !key.text.isEmpty, session.isLinked, running != key, found?.search != key else { return }
        running = key
        defer { running = nil }
        do {
            let result = try await session.findInGit(key.text, scope: key.scope, project: project)
            guard search == key else { return }
            found = Found(search: key, rows: result.rows, count: result.count)
            problem = nil
        } catch {
            guard search == key else { return }
            found = nil
            problem = MacSession.words(for: error)
        }
    }

    /// What the history says about itself: a problem, nothing at all, or how to ask for more.
    @ViewBuilder private func tail(_ git: RemoteGit) -> some View {
        if let problem = git.fields.historyProblem {
            VStack(alignment: .leading, spacing: 4) {
                Label("Cronologia non disponibile", systemImage: "exclamationmark.triangle")
                Text(problem).font(.callout).foregroundStyle(.secondary)
            }
            .padding(.vertical, 12)
        } else if git.rows.isEmpty {
            if git.fields.isHistoryLoaded {
                ContentUnavailableView("Nessun commit", systemImage: "clock", description: Text("In questo repository non ci sono ancora commit."))
            } else {
                ProgressView().frame(maxWidth: .infinity).padding(.vertical, 12)
            }
        } else if session.canShowOlder && git.rows.count >= (session.wantedCount ?? .max) {
            Button("Mostra altri commit") { session.showOlder() }
                .buttonStyle(.bordered)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 12)
        }
    }
}

/// A list gives the symbols a column of their own, too wide for a few words.
private struct CloseLabel: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            configuration.icon
            configuration.title
        }
    }
}

/// One commit of the history, or the uncommitted changes. Kept to one view: the list may hold many.
struct CommitRow: View, Equatable {
    let mac: String, project: String
    let scope: GitScope
    let row: RemoteCommitRow
    let isCurrent: Bool
    let fileCount: Int
    var showsGraph = true
    /// Nil when the Mac does not let this phone act on Git.
    var onActions: (() -> Void)?
    @Environment(AppModel.self) private var model
    @Environment(\.dynamicTypeSize) private var textSize

    static func == (a: CommitRow, b: CommitRow) -> Bool {
        a.mac == b.mac && a.project == b.project && a.scope == b.scope
            && a.row == b.row && a.isCurrent == b.isCurrent && a.fileCount == b.fileCount
            && a.showsGraph == b.showsGraph && (a.onActions == nil) == (b.onActions == nil)
    }

    var body: some View {
        let isUncommitted = row.id == "uncommitted"
        let isStash = row.references.contains { $0.kind == "stash" }
        // With the largest texts what stands side by side would be cut to nothing.
        let isLarge = textSize.isAccessibilitySize
        let line = isLarge ? AnyLayout(VStackLayout(alignment: .leading, spacing: 2)) : AnyLayout(HStackLayout(spacing: 6))
        Button {
            let view: RemoteView = isUncommitted
                ? .changes(project: project, scope: scope)
                : .commit(project: project, scope: scope, id: row.id)
            model.path.append(Place(mac: mac, view: view))
        } label: {
            HStack(spacing: 12) {
                if showsGraph {
                    GraphColumn(row: row, isCurrent: isCurrent, isHollow: isUncommitted || isStash)
                }
                VStack(alignment: .leading, spacing: 2) {
                    if isUncommitted {
                        Text("Uncommitted changes").foregroundStyle(.secondary)
                        Text(fileCount == 1 ? "1 file modificato" : "\(fileCount) file modificati")
                            .font(.caption).foregroundStyle(.secondary)
                    } else {
                        line {
                            ForEach(row.references.prefix(2).indices, id: \.self) { ReferenceChip(reference: row.references[$0]) }
                            if row.references.count > 2 {
                                Text("+\(row.references.count - 2)").font(.caption).foregroundStyle(.secondary)
                            }
                            Text(row.subject.isEmpty ? "Senza messaggio" : row.subject)
                                .lineLimit(isLarge ? 3 : 1)
                                .fontWeight(isCurrent ? .semibold : nil)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        line {
                            Text(row.author).lineLimit(1)
                            Text(row.date.formatted(.dateTime.day().month(.abbreviated).hour().minute())).lineLimit(1)
                            Text(String(row.id.prefix(7))).font(.caption.monospaced()).lineLimit(1)
                        }
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    }
                }
                .padding(.vertical, 8)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(minHeight: 48)
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
            .accessibilityElement(children: .combine)
        }
        .buttonStyle(.plain)
        .swipeActions(edge: .trailing) {
            if let onActions { Button("Azioni", systemImage: "ellipsis") { onActions() } }
        }
        .contextMenu {
            if let onActions { Button("Azioni…", systemImage: "ellipsis.circle") { onActions() } }
            if !isUncommitted {
                Button("Copia hash", systemImage: "doc.on.doc") { UIPasteboard.general.string = row.id }
            }
        }
    }
}
