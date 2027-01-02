import SwiftUI
import Observation

/// One file of a change or a commit: its kind, its name, where it is and how many lines moved.
struct GitFileRow: View {
    let file: RemoteGitFile

    var body: some View {
        let kind = Self.kind(file.kind)
        HStack(alignment: .center, spacing: 12) {
            Image(systemName: kind.symbol)
                .foregroundStyle(kind.color)
                .frame(minWidth: 24)
                .accessibilityLabel(kind.name)
            VStack(alignment: .leading, spacing: 2) {
                Text(file.name).lineLimit(1).truncationMode(.middle)
                if let location = place {
                    Text(location).font(.callout).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                }
            }
            Spacer(minLength: 8)
            if file.isBinary {
                Text("Binario").font(.callout).foregroundStyle(.secondary)
            } else if (file.added ?? 0) > 0 || (file.removed ?? 0) > 0 {
                HStack(spacing: 6) {
                    Text("+\(file.added ?? 0)").foregroundStyle(.green)
                    Text("\u{2212}\(file.removed ?? 0)").foregroundStyle(.red)
                }
                .font(.callout.monospacedDigit())
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("\(file.added ?? 0) righe aggiunte, \(file.removed ?? 0) tolte")
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var place: String? {
        if let old = file.oldPath, !old.isEmpty { return "da \(old)" }
        return file.folder.isEmpty ? nil : file.folder
    }

    /// The symbol, colour and name of each kind, as the Mac and the page of the phone show them.
    private static func kind(_ kind: String) -> (symbol: String, color: Color, name: String) {
        switch kind {
        case "added": ("plus.square", .green, "Nuovo")
        case "deleted": ("minus.square", .red, "Eliminato")
        case "renamed": ("arrow.right.square", .secondary, "Rinominato")
        case "conflicted": ("exclamationmark.triangle", .orange, "In conflitto")
        case "permissions": ("lock.square", .secondary, "Solo permessi cambiati")
        case "submodule": ("shippingbox", .secondary, "Submodule")
        case "nestedRepository": ("shippingbox", .secondary, "Altro repository")
        default: ("pencil", .secondary, "Modificato")
        }
    }
}

/// The uncommitted changes of a project, in groups.
struct ChangesView: View {
    let session: MacSession
    let project: String
    let allBranches: Bool
    @Environment(AppModel.self) private var model
    /// The last history loaded: the Mac drops it while another view is open, and the rows must not flash away.
    @State private var kept: RemoteGit?

    private var live: RemoteGit? { session.git?.isLoaded == true ? session.git : nil }
    private var git: RemoteGit? { live ?? kept }
    private var name: String { session.overview?.projects[project]?.name ?? "" }

    var body: some View {
        Group {
            if let git {
                if git.fields.phase == "unavailable" {
                    GitUnavailable(fields: git.fields)
                } else {
                    list(ChangeGroup.groups(git.fields.changes))
                }
            } else {
                ProgressView("Lettura delle modifiche…")
            }
        }
        .safeAreaInset(edge: .top, spacing: 0) { LinkBar(session: session) }
        .navigationTitle("Uncommitted changes")
        .navigationSubtitle(name)
        .navigationBarTitleDisplayMode(.inline)
        .onChange(of: live.map(ObjectIdentifier.init), initial: true) { _, new in
            if new != nil { kept = live }
        }
    }

    @ViewBuilder private func list(_ groups: [ChangeGroup]) -> some View {
        if groups.isEmpty {
            ContentUnavailableView("Nessuna modifica da mostrare.", systemImage: "checkmark.circle")
        } else {
            List {
                ForEach(groups) { group in
                    Section {
                        ForEach(group.files) { file in
                            Button {
                                model.path.append(Place(mac: session.id, view: .difference(project: project, allBranches: allBranches, commit: nil, file: file.id, path: file.path)))
                            } label: {
                                GitFileRow(file: file)
                                    .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                                    .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                        }
                    } header: {
                        Text(group.title)
                    }
                }
            }
        }
    }
}

/// A section of the changes, named as the Mac names it, in the order it first appears.
private struct ChangeGroup: Identifiable {
    let id: String, title: String, files: [RemoteGitFile]

    static func groups(_ changes: [RemoteGitFile]) -> [ChangeGroup] {
        let names = ["conflicted": "Conflitti", "staged": "Staged", "unstaged": "Unstaged"]
        var order: [String] = []
        var files: [String: [RemoteGitFile]] = [:]
        for file in changes {
            let key = file.group ?? ""
            if files[key] == nil { order.append(key) }
            files[key, default: []].append(file)
        }
        return order.map { key in
            let list = files[key] ?? []
            return ChangeGroup(id: key, title: "\(names[key] ?? key) (\(list.count))", files: list)
        }
    }
}

/// One commit: its message and references, its author and its files.
struct CommitView: View {
    let session: MacSession
    let project: String
    let allBranches: Bool
    let id: String
    @Environment(AppModel.self) private var model
    /// What the Mac said about the commit: read once, it never changes.
    @State private var read: Loaded?
    @State private var failure: String?
    /// The row of the history, kept because the graph may go away.
    @State private var found: RemoteCommitRow?

    private struct Loaded { let commit: RemoteCommit?, problem: String? }

    private var row: RemoteCommitRow? { session.git?.rows.first(where: { $0.id == id }) }

    private var title: String {
        let message = read?.commit?.message
        let line = message.map { $0.components(separatedBy: .newlines).first ?? "" } ?? found?.subject ?? ""
        let text = line.trimmingCharacters(in: .whitespaces)
        return text.isEmpty ? "Senza messaggio" : text
    }

    var body: some View {
        Group {
            if let read {
                if let commit = read.commit {
                    details(commit)
                } else {
                    ContentUnavailableView("Commit non leggibile", systemImage: "exclamationmark.triangle", description: Text(read.problem ?? ""))
                }
            } else if let failure {
                ContentUnavailableView {
                    Label(failure, systemImage: "exclamationmark.triangle")
                } actions: {
                    Button("Riprova") { Task { await load() } }.buttonStyle(.bordered)
                }
            } else {
                ProgressView("Lettura del commit…")
            }
        }
        .safeAreaInset(edge: .top, spacing: 0) { LinkBar(session: session) }
        .navigationTitle(title)
        .navigationSubtitle(String(id.prefix(7)))
        .navigationBarTitleDisplayMode(.inline)
        .task(id: session.isLinked) { await load() }
        .onChange(of: row, initial: true) { _, new in
            if let new { found = new }
        }
    }

    private func load() async {
        guard session.isLinked, read == nil else { return }
        failure = nil
        do {
            let result = try await session.commit(id, project: project)
            read = Loaded(commit: result.commit, problem: result.problem)
        } catch {
            failure = MacSession.words(for: error)
        }
    }

    private func details(_ commit: RemoteCommit) -> some View {
        let message = commit.message.trimmingCharacters(in: .whitespacesAndNewlines)
        let refs = found?.references ?? []
        return List {
            Section {
                Text(message.isEmpty ? "Senza messaggio" : message).textSelection(.enabled)
                if !refs.isEmpty {
                    Wrap {
                        ForEach(refs.indices, id: \.self) { i in ReferenceChip(reference: refs[i], isFull: true) }
                    }
                }
                if commit.parents.count > 1, let first = commit.parents.first {
                    Text("Merge commit: il diff è rispetto al primo parent (\(String(first.prefix(7)))).")
                        .font(.callout).foregroundStyle(.secondary)
                }
                Text("\(commit.author) <\(commit.email)>, \(commit.date.formatted(date: .abbreviated, time: .shortened))")
                    .font(.callout).foregroundStyle(.secondary)
                Text(commit.id)
                    .font(.system(.footnote, design: .monospaced))
                    .foregroundStyle(.secondary)
                    .textSelection(.enabled)
            }
            Section {
                ForEach(commit.files) { file in
                    Button {
                        model.path.append(Place(mac: session.id, view: .difference(project: project, allBranches: allBranches, commit: id, file: file.id, path: file.path)))
                    } label: {
                        GitFileRow(file: file)
                            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            } header: {
                Text(commit.files.isEmpty ? "Nessun file cambiato" : "File cambiati (\(commit.files.count))")
            }
        }
    }
}

/// Puts its children side by side, and on a new line when they no longer fit.
private struct Wrap<Content: View>: View {
    @ViewBuilder let content: Content

    var body: some View {
        let layout = WrapLayout()
        layout { content }
    }
}

private struct WrapLayout: Layout {
    var spacing: CGFloat = 6

    /// Wider than the row, its text goes on more lines.
    private static func size(_ view: LayoutSubview, atMost width: CGFloat) -> CGSize {
        let size = view.sizeThatFits(.unspecified)
        return size.width > width ? view.sizeThatFits(ProposedViewSize(width: width, height: nil)) : size
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? .infinity
        var x: CGFloat = 0, y: CGFloat = 0, rowHeight: CGFloat = 0, widest: CGFloat = 0
        for view in subviews {
            let size = Self.size(view, atMost: width)
            if x > 0, x + size.width > width {
                y += rowHeight + spacing
                x = 0
                rowHeight = 0
            }
            x += size.width + spacing
            rowHeight = max(rowHeight, size.height)
            widest = max(widest, x - spacing)
        }
        return CGSize(width: min(widest, width), height: y + rowHeight)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX, y = bounds.minY, rowHeight: CGFloat = 0
        for view in subviews {
            let size = Self.size(view, atMost: bounds.width)
            if x > bounds.minX, x + size.width > bounds.maxX {
                y += rowHeight + spacing
                x = bounds.minX
                rowHeight = 0
            }
            view.place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(size))
            x += size.width + spacing
            rowHeight = max(rowHeight, size.height)
        }
    }
}

/// The diff of one file, in a commit or outside of any. It is read again while the changes move.
struct DifferenceView: View {
    let session: MacSession
    let project: String
    let commit: String?
    let file: String
    let path: String
    @State private var reader = DiffReader()

    private var title: String { path.split(separator: "/").last.map(String.init) ?? path }

    var body: some View {
        VStack(spacing: 0) {
            if let notice = reader.notice, reader.content != nil {
                Label(notice, systemImage: "exclamationmark.triangle")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 8)
                    .background(.bar)
            }
            screen.frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .safeAreaInset(edge: .top, spacing: 0) { LinkBar(session: session) }
        .navigationTitle(title)
        .navigationSubtitle(path)
        .navigationBarTitleDisplayMode(.inline)
        .task(id: session.isLinked) {
            if session.isLinked, !reader.hasRead, !reader.isReading { load() }
        }
        .onChange(of: session.git?.readings) { old, _ in
            if commit == nil, old != nil, session.isLinked { load() }
        }
    }

    @ViewBuilder private var screen: some View {
        switch reader.content {
        case .diff(let diff)?, .conflict(let diff)?:
            ScrollView {
                DiffView(diff: diff, limit: .max).padding()
            }
        case .message(let text)?:
            ContentUnavailableView(text.isEmpty ? "Nessuna differenza da mostrare." : text, systemImage: "doc")
        case .loading?:
            ProgressView("Lettura delle differenze…")
        case nil:
            if let notice = reader.notice {
                ContentUnavailableView(notice, systemImage: "exclamationmark.triangle")
            } else if reader.hasRead {
                ContentUnavailableView("Nessuna differenza da mostrare.", systemImage: "doc")
            } else {
                ProgressView("Lettura delle differenze…")
            }
        }
    }

    private func load() {
        reader.reread { try await session.difference(file, commit: commit, project: project) }
    }
}

/// Reads a diff, one reading at a time. A request during a reading makes exactly one more after it.
@MainActor
@Observable
private final class DiffReader {
    /// The last diff read, kept on screen when a reading fails.
    private(set) var content: RemoteGitContent?
    private(set) var hasRead = false
    private(set) var notice: String?
    @ObservationIgnored private var task: Task<Void, Never>?
    @ObservationIgnored private var again = false

    var isReading: Bool { task != nil }

    func reread(_ read: @escaping () async throws -> RemoteGitContent?) {
        if task != nil { again = true; return }
        task = Task {
            repeat {
                again = false
                do {
                    content = try await read()
                    hasRead = true
                    notice = nil
                } catch {
                    notice = MacSession.isGone(error) ? "Questa modifica non c'è più." : MacSession.words(for: error)
                }
            } while again
            task = nil
        }
    }
}
