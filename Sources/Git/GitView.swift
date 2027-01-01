import SwiftUI

/// The Git view of a project: it only reads, except for the buttons that send and receive. The graph on the left, from the changes not in a commit yet down to the
/// first commit; what is in the selected step on the right.
struct GitView: View {
    @ObservedObject var git: GitStore
    let project: Project

    var body: some View {
        Group {
            switch git.phase {
            case .loading: ProgressView().controlSize(.small)
            case .unavailable(let error): unavailable(error)
            case .ready: content
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .onAppear { git.show(project.path) }
        .onChange(of: project.path) { git.show(project.path) }
        .onDisappear { git.hide(project.path) }
    }

    private func unavailable(_ error: GitError) -> some View {
        ContentUnavailableView {
            Label(error == .noRepository ? "Nessun repository Git" : "Git non disponibile", systemImage: "arrow.triangle.branch")
        } description: {
            Text(error.explanation)
            if error == .noRepository, project.isContainer { Text("Scegli nella barra laterale uno dei progetti che contiene.") }
        } actions: {
            Button("Riprova") { git.refresh() }
        }
        .textSelection(.enabled)
    }

    @ViewBuilder private var content: some View {
        VStack(spacing: 0) {
            GitBar(git: git)
            Divider()
            HSplitView {
                HistoryList(git: git)
                    .frame(minWidth: 250, idealWidth: 340, maxWidth: 620, maxHeight: .infinity)
                Group {
                    if git.selectedCommit == GitStore.uncommitted { ChangesDetail(git: git) } else { CommitDetail(git: git) }
                }
                .frame(minWidth: 260, maxWidth: .infinity, maxHeight: .infinity)
                .layoutPriority(1)
            }
        }
    }
}

// MARK: - Bar

private struct GitBar: View {
    @ObservedObject var git: GitStore

    var body: some View {
        HStack(spacing: 14) {
            if let head = git.status?.head {
                switch head {
                case .branch(let name, _), .unborn(let name):
                    Label(name, systemImage: "arrow.triangle.branch").fontWeight(.medium).help("Branch corrente: \(name)")
                case .detached(let commit):
                    Label("Detached HEAD su \(commit.prefix(7))", systemImage: "smallcircle.filled.circle")
                }
            }
            if let upstream = git.status?.upstream { upstreamView(upstream) }
            if let name = operationName {
                Label("\(name) in corso", systemImage: "exclamationmark.triangle").foregroundStyle(.orange)
            }
            Spacer(minLength: 0)
            if let problem = git.problem {
                Label("Non aggiornato", systemImage: "exclamationmark.triangle").foregroundStyle(.secondary).help(problem.explanation)
            }
            if let problem = git.remoteProblem {
                Label("Remote non controllato", systemImage: "exclamationmark.triangle").foregroundStyle(.secondary).help(problem)
            }
            if let repository = git.repository, git.isProjectInsideRepository {
                Label(repository.name, systemImage: "folder")
                    .foregroundStyle(.secondary)
                    .help("Il progetto fa parte del repository \(repository.root)")
            }
            Picker("Branch", selection: $git.showsAllBranches) {
                Text("Tutti i branch").tag(true)
                Text("Solo branch corrente").tag(false)
            }
            .labelsHidden()
            .fixedSize()
        }
        .lineLimit(1)
        .font(.callout)
        .padding(.horizontal, 20)
        .padding(.vertical, 9)
        .alert(git.transfer?.kind == .pull ? "Pull non riuscito" : "Push non riuscito",
               isPresented: Binding(get: { git.transfer?.problem != nil }, set: { if !$0 { git.dismissTransferProblem() } })) {
            Button("OK") {}
        } message: {
            Text(git.transfer?.problem ?? "")
        }
    }

    private func transferButton(_ kind: GitCommand.Transfer, _ title: String, systemImage: String, help: String) -> some View {
        let isRunning = git.transfer?.isRunning == true
        return Button { git.start(kind) } label: {
            if isRunning, git.transfer?.kind == kind {
                HStack(spacing: 5) {
                    ProgressView().controlSize(.mini)
                    Text(kind == .push ? "Push in corso…" : "Pull in corso…")
                }
            } else {
                Label(title, systemImage: systemImage)
            }
        }
        .controlSize(.small)
        .disabled(isRunning)
        .help(help + " Il numero segue l'ultimo fetch.")
    }

    @ViewBuilder private func upstreamView(_ upstream: GitStatus.Upstream) -> some View {
        if let ahead = upstream.ahead, let behind = upstream.behind {
            HStack(spacing: 8) {
                if ahead == 0, behind == 0 {
                    Text("Up to date")
                        .foregroundStyle(.secondary)
                        .help("Confronto con \(upstream.name), ricontrollato ogni minuto mentre la vista è aperta.")
                }
                if ahead > 0 {
                    transferButton(.push, "Push (\(ahead))", systemImage: "arrow.up", help: "Esegue git push di \(ahead) commit su \(upstream.name).")
                }
                if behind > 0 {
                    transferButton(.pull, "Pull (\(behind))", systemImage: "arrow.down", help: "Esegue git pull di \(behind) commit da \(upstream.name) (solo fast-forward).")
                }
            }
        } else {
            Text("Branch remoto assente").foregroundStyle(.secondary).help("\(upstream.name) non esiste più su questo Mac.")
        }
    }

    private var operationName: String? {
        switch git.status?.operation {
        case .merge: "Merge"
        case .rebase: "Rebase"
        case .cherryPick: "Cherry-pick"
        case .revert: "Revert"
        case .bisect: "Bisect"
        case nil: nil
        }
    }
}

// MARK: - Changes

/// The first step of the graph: what a commit made now could hold.
private struct ChangesDetail: View {
    @ObservedObject var git: GitStore

    var body: some View {
        VSplitView {
            List(selection: $git.selectedChange) {
                ForEach(git.changesByGroup, id: \.group) { group, files in
                    Section("\(title(group)) (\(files.count))") {
                        ForEach(files) { file in
                            ChangeRow(file: file, lines: git.lines(of: file))
                                .task(id: git.revision) { await git.countLines(of: file) }
                                .contextMenu { FileActions(git: git, file: file) }
                        }
                    }
                }
            }
            .listStyle(.inset)
            .frame(minHeight: 130, maxHeight: .infinity)
            Group {
                if let change = git.status?.changes.first(where: { $0.id == git.selectedChange }), let content = git.changeContent {
                    FilePane(git: git, file: change, content: content)
                } else {
                    Color.clear
                }
            }
            .frame(minHeight: 100, maxHeight: .infinity)
        }
    }

    private func title(_ group: GitChange.Group) -> String {
        switch group {
        case .conflicted: "Conflitti"
        case .staged: "Staged"
        case .unstaged: "Unstaged"
        }
    }
}

private struct ChangeRow: View {
    let file: GitChange
    let lines: GitChange.Lines

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: icon).foregroundStyle(color).frame(width: 16).help(kindName)
            VStack(alignment: .leading, spacing: 1) {
                Text(URL(fileURLWithPath: file.path).lastPathComponent).lineLimit(1).truncationMode(.middle)
                if !place.isEmpty {
                    Text(place).font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                }
            }
            Spacer(minLength: 4)
            if file.isOutsideProject {
                Image(systemName: "arrow.up.forward.square").foregroundStyle(.tertiary).help("Fuori dalla cartella del progetto")
            }
            switch lines {
            case .counted(0, 0): EmptyView() // only the name or the permissions changed
            case .counted(let added, let removed):
                HStack(spacing: 4) {
                    Text("+\(added)").foregroundStyle(.green)
                    Text("\u{2212}\(removed)").foregroundStyle(.red)
                }
                .font(.caption.monospacedDigit())
            case .binary: Text("Binario").font(.caption).foregroundStyle(.secondary)
            case .unknown: EmptyView()
            }
        }
        .padding(.vertical, 2)
        .help(file.path)
    }

    private var place: String {
        if let old = file.oldPath { return "da \(old)" }
        return file.path.split(separator: "/").dropLast().joined(separator: "/")
    }

    private var kindName: String {
        switch file.kind {
        case .added: "Nuovo"
        case .modified: "Modificato"
        case .deleted: "Eliminato"
        case .renamed: "Rinominato"
        case .conflicted: "In conflitto"
        case .permissions: "Solo permessi cambiati"
        case .submodule: "Submodule"
        case .nestedRepository: "Altro repository"
        }
    }

    private var icon: String {
        switch file.kind {
        case .added: "plus.square"
        case .modified: "pencil"
        case .deleted: "minus.square"
        case .renamed: "arrow.right.square"
        case .conflicted: "exclamationmark.triangle"
        case .permissions: "lock.square"
        case .submodule, .nestedRepository: "shippingbox"
        }
    }

    private var color: Color {
        switch file.kind {
        case .added: .green
        case .deleted: .red
        case .conflicted: .orange
        default: .secondary
        }
    }
}

/// Only for a file that still exists.
private struct FileActions: View {
    let git: GitStore
    let file: GitChange

    var body: some View {
        if let path = git.absolutePath(file.path), FileManager.default.fileExists(atPath: path) {
            Button("Apri", systemImage: "arrow.up.forward.app") { FileOps.open([URL(fileURLWithPath: path)]) }.help("Apri il file")
            Button("Mostra nel Finder", systemImage: "folder") { Store.reveal(path) }.help("Mostra nel Finder")
        }
    }
}

private struct FilePane: View {
    let git: GitStore
    let file: GitChange
    let content: GitStore.Content

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Text(file.path).lineLimit(1).truncationMode(.middle).textSelection(.enabled).help(file.path)
                Spacer(minLength: 0)
                FileActions(git: git, file: file).labelStyle(.iconOnly).buttonStyle(.borderless)
            }
            .font(.callout)
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            Divider()
            switch content {
            case .loading: ProgressView().controlSize(.small).frame(maxWidth: .infinity, maxHeight: .infinity)
            case .diff(let diff): DiffView(diff: diff, limit: 400, showsHeader: false).equatable()
            case .conflict(let file):
                Label("Il file ha parti in conflitto, tra i segni <<<<<<< e >>>>>>>.", systemImage: "exclamationmark.triangle")
                    .foregroundStyle(.orange)
                    .font(.callout)
                    .padding(8)
                DiffView(diff: file, limit: 400, showsHeader: false).equatable()
            case .message(let text):
                Text(text)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .padding(24)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
    }
}

// MARK: - History

private struct HistoryList: View {
    @ObservedObject var git: GitStore

    var body: some View {
        if !git.history.isEmpty {
            list
        } else if !git.isHistoryLoaded {
            ProgressView().controlSize(.small).frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if let problem = git.historyProblem {
            ContentUnavailableView("Cronologia non disponibile", systemImage: "exclamationmark.triangle", description: Text(problem.explanation))
        } else {
            ContentUnavailableView("Nessun commit", systemImage: "clock", description: Text("In questo repository non ci sono ancora commit."))
        }
    }

    private var list: some View {
        let current = git.status?.head.commit, count = git.status?.fileCount ?? 0
        return List(selection: $git.selectedCommit) {
            ForEach(git.history) { row in
                HistoryRowView(row: row, isCurrent: row.id == current, count: count)
                    .listRowInsets(EdgeInsets())
                    .listRowSeparator(.hidden)
            }
            footer.listRowSeparator(.hidden)
        }
        .listStyle(.plain)
        .id(git.historyVersion)
        .environment(\.defaultMinListRowHeight, CommitRow.height)
    }

    @ViewBuilder private var footer: some View {
        if let problem = git.historyProblem {
            Text(problem.explanation).font(.caption).foregroundStyle(.secondary)
        } else if !git.isHistoryLoaded {
            ProgressView().controlSize(.small).frame(maxWidth: .infinity)
        } else if git.hasOlderCommits {
            // A new identity for each page: one that stays on screen must ask again.
            ProgressView().controlSize(.small).frame(maxWidth: .infinity)
                .id(git.history.count)
                .onAppear { git.loadOlderCommits() }
        } else if git.repository?.isShallow == true {
            Text("La cronologia si ferma qui: è uno shallow clone.").font(.caption).foregroundStyle(.secondary)
        }
    }
}

private struct HistoryRowView: View {
    let row: GitStore.HistoryRow
    let isCurrent: Bool
    let count: Int

    var body: some View {
        // The stack makes it one view for the list, which would otherwise build all the rows, by the thousands, to count them.
        HStack(spacing: 0) {
            if row.isUncommitted {
                UncommittedRow(graph: row.graph, count: count)
            } else {
                CommitRow(row: row, isCurrent: isCurrent)
                    .contextMenu { Button("Copia hash") { Store.copy(row.id) } }
            }
        }
    }
}

private struct UncommittedRow: View {
    let graph: GraphRow
    let count: Int

    var body: some View {
        HStack(spacing: 6) {
            GraphView(row: graph, isCurrent: false, isHollow: true)
            VStack(alignment: .leading, spacing: 2) {
                Text("Uncommitted changes").foregroundStyle(.secondary) // faded: it is not a commit
                Text(count == 1 ? "1 file modificato" : "\(count) file modificati").font(.caption).foregroundStyle(.secondary)
            }
            .lineLimit(1)
            Spacer(minLength: 0)
        }
        .padding(.trailing, 8)
        .frame(height: CommitRow.height)
    }
}

private struct CommitRow: View {
    static let height: CGFloat = 42
    let row: GitStore.HistoryRow
    let isCurrent: Bool

    var body: some View {
        HStack(spacing: 6) {
            GraphView(row: row.graph, isCurrent: isCurrent)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 4) {
                    ForEach(row.commit.references.prefix(2)) { ReferenceBadge(reference: $0) }
                    if row.commit.references.count > 2 {
                        Text("+\(row.commit.references.count - 2)")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .help(row.commit.references.dropFirst(2).map(\.name).joined(separator: "\n"))
                    }
                    Text(row.commit.subject.isEmpty ? "Senza messaggio" : row.commit.subject)
                        .fontWeight(isCurrent ? .semibold : .regular)
                        .lineLimit(1)
                        .layoutPriority(1)
                }
                HStack(spacing: 6) {
                    Text(row.commit.author).lineLimit(1)
                    Text(row.commit.date.formatted(date: .abbreviated, time: .shortened)).lineLimit(1).layoutPriority(1)
                    Text(row.commit.shortID).monospaced().layoutPriority(1)
                }
                .font(.caption)
                .foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
        }
        .padding(.trailing, 8)
        .frame(height: Self.height)
        .help(row.commit.subject)
    }
}

private struct ReferenceBadge: View {
    let reference: GitReference

    var body: some View {
        Label(reference.name, systemImage: icon)
            .labelStyle(.titleAndIcon)
            .font(.caption)
            .lineLimit(1)
            .truncationMode(.middle)
            .padding(.horizontal, 5)
            .padding(.vertical, 1)
            .background(reference.isCurrent ? AnyShapeStyle(.tint.opacity(0.25)) : AnyShapeStyle(.quaternary), in: Capsule())
            .frame(maxWidth: 130)
            .fixedSize(horizontal: true, vertical: false)
            .help(kind + reference.name)
    }

    private var icon: String {
        switch reference.kind {
        case .branch: "arrow.triangle.branch"
        case .remoteBranch: "cloud"
        case .tag: "tag"
        }
    }
    private var kind: String {
        switch reference.kind {
        case .branch: reference.isCurrent ? "Branch corrente: " : "Branch: "
        case .remoteBranch: "Branch remoto: "
        case .tag: "Tag: "
        }
    }
}

/// The slice of the graph beside one row. Lines beyond the last column run together, faded, to leave room for the titles.
private struct GraphView: View {
    let row: GraphRow
    let isCurrent: Bool
    /// Not a commit yet.
    var isHollow = false
    private static let columns = 8, step: CGFloat = 12
    private static let colors: [Color] = [.blue, .orange, .green, .purple, .pink, .teal, .brown, .indigo]

    var body: some View {
        Canvas { context, size in
            let middle = size.height / 2
            for line in row.incoming { draw(line, from: 0, to: middle, in: context) }
            for line in row.outgoing { draw(line, from: middle, to: size.height, in: context) }
            let radius: CGFloat = isCurrent ? 5.5 : 4
            let dot = Path(ellipseIn: CGRect(x: Self.x(row.lane) - radius, y: middle - radius, width: radius * 2, height: radius * 2))
            let color = GraphicsContext.Shading.color(Self.colors[row.color % Self.colors.count])
            if isHollow {
                context.blendMode = .clear
                context.fill(dot, with: color) // hides the line behind it
                context.blendMode = .normal
                context.stroke(dot, with: color, lineWidth: 2)
            } else {
                context.fill(dot, with: color)
            }
            if isCurrent { context.stroke(dot, with: .color(.primary), lineWidth: 2) }
        }
        .frame(width: CGFloat(min(row.width, Self.columns)) * Self.step + 6, height: CommitRow.height)
        .accessibilityHidden(true)
    }

    private static func x(_ column: Int) -> CGFloat { CGFloat(min(column, columns - 1)) * step + step / 2 + 3 }

    private func draw(_ line: GraphRow.Line, from top: CGFloat, to bottom: CGFloat, in context: GraphicsContext) {
        let start = CGPoint(x: Self.x(line.from), y: top), end = CGPoint(x: Self.x(line.to), y: bottom)
        var path = Path()
        path.move(to: start)
        let half = (top + bottom) / 2
        path.addCurve(to: end, control1: CGPoint(x: start.x, y: half), control2: CGPoint(x: end.x, y: half))
        let isFar = max(line.from, line.to) >= Self.columns
        context.stroke(path, with: .color(Self.colors[line.color % Self.colors.count].opacity(isFar ? 0.3 : 1)), lineWidth: 2)
    }
}

private struct CommitDetail: View {
    @ObservedObject var git: GitStore

    var body: some View {
        if let commit = git.commit {
            VSplitView {
                VStack(alignment: .leading, spacing: 0) {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 8) {
                            Text(commit.message.isEmpty ? "Senza messaggio" : commit.message).textSelection(.enabled)
                            if commit.isMerge {
                                Text("Merge commit: il diff è rispetto al primo parent (\(commit.parents[0].prefix(7))).")
                                    .foregroundStyle(.secondary)
                            }
                            Text("\(commit.author) <\(commit.email)>, \(commit.date.formatted(date: .long, time: .shortened))")
                                .foregroundStyle(.secondary)
                                .textSelection(.enabled)
                            HStack(spacing: 6) {
                                Text(commit.id).monospaced().lineLimit(1).truncationMode(.middle).textSelection(.enabled)
                                Button("Copia hash", systemImage: "doc.on.doc") { Store.copy(commit.id) }
                                    .labelStyle(.iconOnly)
                                    .buttonStyle(.borderless)
                                    .help("Copia hash")
                            }
                            .foregroundStyle(.secondary)
                        }
                        .font(.callout)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(12)
                    }
                    .frame(minHeight: 70)
                    Divider()
                    if commit.files.isEmpty {
                        Text("Nessun file cambiato").foregroundStyle(.secondary).padding(12)
                    } else {
                        List(selection: $git.selectedFile) {
                            Section("File cambiati (\(commit.files.count))") {
                                ForEach(commit.files) { file in
                                    ChangeRow(file: file, lines: file.lines).contextMenu { FileActions(git: git, file: file) }
                                }
                            }
                        }
                        .listStyle(.inset)
                        .frame(minHeight: 60)
                    }
                }
                .frame(minHeight: 130, maxHeight: .infinity)
                Group {
                    if let file = commit.files.first(where: { $0.id == git.selectedFile }), let content = git.fileContent {
                        FilePane(git: git, file: file, content: content)
                    } else {
                        Color.clear
                    }
                }
                .frame(minHeight: 100, maxHeight: .infinity)
            }
        } else if let problem = git.commitProblem {
            ContentUnavailableView("Commit non leggibile", systemImage: "exclamationmark.triangle", description: Text(problem.explanation))
        } else if git.selectedCommit != nil {
            ProgressView().controlSize(.small).frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            Text("Scegli un commit del grafo per vederne il contenuto.")
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }
}
