import SwiftUI

/// A branch, tag or remote branch beside a commit.
struct ReferenceChip: View {
    let reference: RemoteCommitRow.Reference
    var isFull = false

    private var symbol: String {
        switch reference.kind {
        case "branch": "arrow.triangle.branch"
        case "tag": "tag"
        default: "cloud"
        }
    }

    private var kindName: String {
        switch reference.kind {
        case "branch": "Branch"
        case "tag": "Tag"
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

/// The Git tab of a project: the branch, what is to push or pull, and the history as a graph.
struct GitView: View {
    let session: MacSession
    let project: String
    @Binding var allBranches: Bool
    @Environment(AppModel.self) private var model
    /// The last history received: the Mac drops it while another view is open, and the rows must not flash back.
    @State private var kept: RemoteGit?
    /// The push or pull the user is asked about, with the values shown in the question.
    @State private var asked: Move?

    struct Move {
        let isPush: Bool, branch: String, upstream: String, count: Int
    }

    init(session: MacSession, project: String, allBranches: Binding<Bool>) {
        self.session = session
        self.project = project
        _allBranches = allBranches
    }

    /// The history may still be the one of another view: only the one in front counts.
    private var current: RemoteGit? {
        session.view == .git(project: project, allBranches: allBranches) && session.git?.isLoaded == true ? session.git : nil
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
        return List {
            header(git).listRowSeparator(.hidden).listRowInsets(Self.insets)
            ForEach(git.rows) { row in
                CommitRow(mac: session.id, project: project, allBranches: allBranches, row: row, isCurrent: row.id == head, fileCount: count)
                    .equatable()
                    .listRowSeparator(.hidden)
                    .listRowInsets(Self.insets)
            }
            tail(git).listRowSeparator(.hidden).listRowInsets(Self.insets)
        }
        .listStyle(.plain)
        .environment(\.defaultMinListRowHeight, 0)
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

    /// The branch, what is to push or pull, and the filter of the history.
    private func header(_ git: RemoteGit) -> some View {
        let fields = git.fields, head = fields.head, transfer = git.transfer
        let busy = transfer?.isRunning == true
        let acting = session.acting.contains { $0.name == "git.push" || $0.name == "git.pull" }
        let canMove = session.canWrite && session.isLinked && head?.kind == "branch" && !busy && !acting
        let branch = head?.name ?? "", short = head?.commit.map { String($0.prefix(7)) } ?? ""
        return VStack(alignment: .leading, spacing: 8) {
            Label(head?.name ?? "Detached HEAD su \(short)", systemImage: "arrow.triangle.branch")
                .font(.headline)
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
                Label("\(operation) in corso", systemImage: "exclamationmark.triangle").foregroundStyle(.orange)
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
            Picker("Branch", selection: $allBranches) {
                Text("Tutti i branch").tag(true)
                Text("Solo branch corrente").tag(false)
            }
            .pickerStyle(.menu)
            .labelsHidden()
            .fixedSize()
        }
        .labelStyle(CloseLabel())
        .padding(.vertical, 12)
        .frame(maxWidth: .infinity, alignment: .leading)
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
    let mac: String, project: String, allBranches: Bool
    let row: RemoteCommitRow
    let isCurrent: Bool
    let fileCount: Int
    @Environment(AppModel.self) private var model
    @Environment(\.dynamicTypeSize) private var textSize

    static func == (a: CommitRow, b: CommitRow) -> Bool {
        a.mac == b.mac && a.project == b.project && a.allBranches == b.allBranches
            && a.row == b.row && a.isCurrent == b.isCurrent && a.fileCount == b.fileCount
    }

    var body: some View {
        let isUncommitted = row.id == "uncommitted"
        // With the largest texts what stands side by side would be cut to nothing.
        let isLarge = textSize.isAccessibilitySize
        let line = isLarge ? AnyLayout(VStackLayout(alignment: .leading, spacing: 2)) : AnyLayout(HStackLayout(spacing: 6))
        Button {
            let view: RemoteView = isUncommitted
                ? .changes(project: project, allBranches: allBranches)
                : .commit(project: project, allBranches: allBranches, id: row.id)
            model.path.append(Place(mac: mac, view: view))
        } label: {
            HStack(spacing: 12) {
                GraphColumn(row: row, isCurrent: isCurrent, isHollow: isUncommitted)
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
    }
}
