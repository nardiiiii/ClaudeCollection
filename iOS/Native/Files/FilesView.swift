import SwiftUI
import Observation

/// The files of a project on a Mac, as a tree with a search: the tab "File" of the project.
struct FilesView: View {
    let session: MacSession
    let project: String
    @Environment(AppModel.self) private var model
    let actions: FileActions
    @ScaledMetric(relativeTo: .body) private var iconWidth: CGFloat = 24
    @Environment(\.dynamicTypeSize) private var textSize

    private var files: RemoteFolders { session.files(of: project) }

    var body: some View {
        @Bindable var tree = files
        Group {
            if tree.isSearching { results(tree) } else { content(tree) }
        }
        .safeAreaBar(edge: .top, spacing: 0) {
            VStack(spacing: 0) {
                LinkBar(session: session)
                SearchField(text: $tree.search, prompt: "Cerca file nel progetto")
            }
        }
    }

    // MARK: Tree

    @ViewBuilder private func content(_ tree: RemoteFolders) -> some View {
        VStack(spacing: 0) {
            notice
            if let problem = tree.problem {
                ContentUnavailableView {
                    Label("File non disponibili", systemImage: "exclamationmark.triangle")
                } description: {
                    Text(problem)
                } actions: {
                    Button("Riprova") { tree.changed(isAll: true) }.buttonStyle(.borderedProminent)
                }
            } else if !tree.isLoaded {
                ProgressView("Lettura dei file…")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if tree.rows.isEmpty {
                ContentUnavailableView("Cartella vuota", systemImage: "folder")
            } else {
                rows(tree)
            }
        }
        .frame(maxHeight: .infinity)
    }

    private func rows(_ tree: RemoteFolders) -> some View {
        ScrollViewReader { proxy in
            List(tree.rows) { row in
                treeRow(row, tree)
            }
            .compactRows()
            .scrollDismissesKeyboard(.immediately)
            .onChange(of: tree.revealed, initial: true) { _, path in
                guard let path else { return }
                withAnimation(.calm(.default)) { proxy.scrollTo(path, anchor: .center) }
                tree.forgetRevealed()
            }
        }
    }

    private func treeRow(_ row: RemoteFolders.Row, _ tree: RemoteFolders) -> some View {
        let entry = row.entry
        return Button {
            open(entry, tree)
        } label: {
            line(entry, depth: row.depth, disclosure: row.isOpen)
        }
        .buttonStyle(.plain)
        .accessibilityValue(entry.isDirectory ? (row.isOpen ? "Espansa" : "Compressa") : "")
        .listRowInsets(Self.insets)
        .listRowSeparator(row.id == tree.rows.first?.id ? .hidden : .automatic, edges: .top) // the search is there
        .contextMenu {
            FileMenu(entry: entry, actions: actions)
        }
    }

    // MARK: Search

    @ViewBuilder private func results(_ tree: RemoteFolders) -> some View {
        VStack(spacing: 0) {
            notice
            if let problem = tree.searchProblem {
                Text(problem)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 8)
            }
            if let found = tree.results {
                if found.isEmpty {
                    ContentUnavailableView("Nessun risultato", systemImage: "magnifyingglass",
                                           description: Text("Nessun file corrisponde a “\(tree.search)”."))
                } else {
                    List(found) { entry in resultRow(entry, tree) }.compactRows().scrollDismissesKeyboard(.immediately)
                }
            } else {
                ProgressView("Ricerca…")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .frame(maxHeight: .infinity)
    }

    private func resultRow(_ entry: RemoteEntry, _ tree: RemoteFolders) -> some View {
        let location = entry.folder.isEmpty ? (session.overview?.projects[project]?.name ?? "") : entry.folder
        return Button {
            if entry.isDirectory { tree.reveal(entry) } else { open(entry, tree) }
        } label: {
            line(entry, location: location)
        }
        .buttonStyle(.plain)
        .listRowInsets(Self.insets)
        .listRowSeparator(entry.id == tree.results?.first?.id ? .hidden : .automatic, edges: .top)
        .contextMenu {
            FileMenu(entry: entry, actions: actions)
        }
    }

    // MARK: Rows

    /// On the row, not on what is inside its button: there the list does not see them.
    private static let insets = EdgeInsets(top: 2, leading: 16, bottom: 2, trailing: 16)

    /// One file or folder; `disclosure` is nil where there is no tree to open.
    private func line(_ entry: RemoteEntry, depth: Int = 0, disclosure: Bool? = nil, location: String? = nil) -> some View {
        HStack(spacing: 10) {
            if let disclosure {
                Image(systemName: "chevron.right")
                    .font(.caption.bold())
                    .foregroundStyle(.tertiary)
                    .rotationEffect(.degrees(disclosure ? 90 : 0))
                    .animation(.calm(.snappy), value: disclosure)
                    .opacity(entry.isDirectory ? 1 : 0)
                    .accessibilityHidden(true)
            }
            Image(systemName: symbol(for: entry))
                .foregroundStyle(entry.isDirectory ? Color.accentColor : Color.secondary)
                .frame(width: iconWidth)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 0) {
                Text(entry.name)
                    .lineLimit(textSize.isAccessibilitySize ? 3 : 1)
                    .truncationMode(.middle)
                if let caption = caption(entry, location: location) {
                    Text(caption)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(textSize.isAccessibilitySize ? 3 : 1)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(.leading, CGFloat(min(depth, 8)) * 18)
        .frame(minHeight: 44)
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }

    private func caption(_ entry: RemoteEntry, location: String?) -> String? {
        let date = entry.date.map { $0.formatted(date: .abbreviated, time: .shortened) }
        let size = entry.isDirectory ? nil : entry.size.map { Int64($0).formatted(ByteCountFormatStyle(style: .file)) }
        let text = [location, date, size].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · ")
        return text.isEmpty ? nil : text
    }

    /// The symbol of a file by its extension; a folder has its own.
    private func symbol(for entry: RemoteEntry) -> String {
        if entry.isDirectory { return "folder.fill" }
        switch (entry.path as NSString).pathExtension.lowercased() {
        case "swift", "js", "ts", "jsx", "tsx", "py", "rb", "go", "rs", "java", "kt", "c", "h", "m", "cpp", "cs", "php", "sh", "json", "yml", "yaml", "html", "css":
            return "chevron.left.forwardslash.chevron.right"
        case "png", "jpg", "jpeg", "gif", "webp", "heic", "svg":
            return "photo"
        case "md", "markdown", "txt", "rtf":
            return "doc.text"
        case "pdf":
            return "doc.richtext"
        case "zip", "gz", "tar":
            return "doc.zipper"
        default:
            return "doc"
        }
    }

    /// Why the files are not there any more, and the way to ask again.
    @ViewBuilder private var notice: some View {
        if let reason = session.goneReason {
            VStack(alignment: .leading, spacing: 8) {
                Label(reason, systemImage: "exclamationmark.triangle")
                    .foregroundStyle(.secondary)
                Button("Riprova") { session.reload() }
                    .buttonStyle(.bordered)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 16)
            .padding(.vertical, 8)
        }
    }

    /// A folder opens and closes; a file opens its page.
    private func open(_ entry: RemoteEntry, _ tree: RemoteFolders) {
        if entry.isDirectory {
            withAnimation(.calm(.snappy)) { tree.toggle(entry) }
        } else {
            model.path.append(Place(mac: session.id, view: .file(project: project, path: entry.path)))
        }
    }
}

extension View {
    /// Rows from edge to edge and as tall as what they say, as in the Files app: each one keeps its own minimum for the finger.
    func compactRows() -> some View { listStyle(.plain).environment(\.defaultMinListRowHeight, 44) }
}

/// The search of a side of a project. The one of the system hangs inside a tab that is inside a navigation stack.
struct SearchField: View {
    @Binding var text: String
    let prompt: String

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass").foregroundStyle(.secondary).accessibilityHidden(true)
            TextField(prompt, text: $text)
                .autocorrectionDisabled()
                .textInputAutocapitalization(.never)
                .submitLabel(.search)
            if !text.isEmpty {
                Button("Cancella la ricerca", systemImage: "xmark.circle.fill") { text = "" }
                    .labelStyle(.iconOnly)
                    .buttonStyle(.plain)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.horizontal, 14)
        .frame(minHeight: 44)
        .glassEffect(.regular.interactive(), in: .capsule)
        .padding(.horizontal, 16)
        .padding(.vertical, 6)
    }
}

/// What the user is doing to a file or folder. One per screen.
@MainActor @Observable final class FileActions {
    enum Kind { case create, rename, duplicate, move, trash }

    /// What the last action started from. It stays until the next one, so that the alerts still have it once dismissed.
    struct Target {
        let kind: Kind
        /// Nil when something is created.
        let entry: RemoteEntry?
        /// Where a new item goes, or the folder of the entry.
        let folder: String
        let isFolder: Bool
    }

    let session: MacSession
    let project: String
    private(set) var target: Target?
    var draft = ""
    var isNaming = false
    var isConfirmingTrash = false
    var isMoving = false
    /// Cleared by its button.
    var failure: String?
    /// Called when an action is done, with the new path if there is one.
    var onDone: (Kind, String?) -> Void = { _, _ in }

    init(session: MacSession, project: String) { (self.session, self.project) = (session, project) }

    var namingTitle: String {
        if target?.kind == .rename { return "Rinomina" }
        return target?.isFolder == true ? "Nuova cartella" : "Nuovo file"
    }

    var namingButton: String { target?.kind == .rename ? "Rinomina" : "Crea" }
    var trashTitle: String { "Spostare “\(target?.entry?.name ?? "")” nel Cestino?" }

    var trashNote: String {
        "Potrai recuperarlo dal Cestino del Mac." + (target?.entry?.isDirectory == true ? " La cartella verrà spostata con tutto quello che contiene." : "")
    }

    // MARK: Starting

    func startCreate(in folder: String, isFolder: Bool) {
        target = Target(kind: .create, entry: nil, folder: folder, isFolder: isFolder)
        draft = ""
        isNaming = true
    }

    func startRename(_ entry: RemoteEntry) {
        target = Target(kind: .rename, entry: entry, folder: entry.folder, isFolder: entry.isDirectory)
        draft = entry.name
        isNaming = true
    }

    func duplicate(_ entry: RemoteEntry) {
        Task { await self.perform(.duplicate, "file.duplicate", ["path": entry.path], touching: [entry.folder]) }
    }

    func startTrash(_ entry: RemoteEntry) {
        target = Target(kind: .trash, entry: entry, folder: entry.folder, isFolder: entry.isDirectory)
        isConfirmingTrash = true
    }

    func startMove(_ entry: RemoteEntry) {
        target = Target(kind: .move, entry: entry, folder: entry.folder, isFolder: entry.isDirectory)
        isMoving = true
    }

    // MARK: Doing

    /// The name typed in the alert, for a new item or a new name.
    func confirmName() async {
        guard let target else { return }
        let name = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return }
        switch target.kind {
        case .create:
            await perform(.create, "file.create", ["folder": target.folder, "name": name, "isFolder": target.isFolder], touching: [target.folder])
        case .rename:
            guard let entry = target.entry, name != entry.name else { return }
            await perform(.rename, "file.rename", ["path": entry.path, "name": name], touching: [entry.folder], version: entry.version)
        default:
            return
        }
    }

    func trash() async {
        guard let entry = target?.entry else { return }
        await perform(.trash, "file.trash", ["path": entry.path, "confirmed": true], touching: [entry.folder], version: entry.version)
    }

    /// Called by the folder chooser; the entry is the one of the last move started.
    func move(to folder: String) async {
        guard let entry = target?.entry, folder != entry.folder else { return }
        await perform(.move, "file.move", ["path": entry.path, "folder": folder], touching: [entry.folder, folder], version: entry.version)
    }

    private func perform(_ kind: Kind, _ name: String, _ values: JSONObject, touching folders: [String], version: String? = nil) async {
        var values = values
        if let version { values["version"] = version }
        let outcome = await session.files(of: project).act(name, values, touching: folders)
        if case .done(let result) = outcome { onDone(kind, result["path"] as? String) } else { failure = outcome.problem }
    }
}

/// The actions of a file or folder, for a menu or a long press. Empty if there are none.
struct FileMenu: View {
    let entry: RemoteEntry
    let actions: FileActions

    var body: some View {
        if !entry.isDirectory, actions.session.canDownload {
            ShareButtons(entry: entry, session: actions.session, project: actions.project)
            if actions.session.canWrite { Divider() }
        }
        if actions.session.canWrite { changes }
    }

    @ViewBuilder private var changes: some View {
        if entry.isDirectory {
            Button("Nuovo file", systemImage: "doc.badge.plus") { actions.startCreate(in: entry.path, isFolder: false) }
            Button("Nuova cartella", systemImage: "folder.badge.plus") { actions.startCreate(in: entry.path, isFolder: true) }
        }
        Button("Rinomina…", systemImage: "pencil") { actions.startRename(entry) }
        Button("Duplica", systemImage: "plus.square.on.square") { actions.duplicate(entry) }
        Button("Sposta…", systemImage: "folder") { actions.startMove(entry) }
        Button("Sposta nel Cestino", systemImage: "trash", role: .destructive) { actions.startTrash(entry) }
    }
}

extension View {
    /// The alerts, the confirmation and the folder chooser of `FileActions`: attached once to each screen that has them.
    func fileActions(_ actions: FileActions) -> some View {
        modifier(FileActionsModifier(actions: actions))
    }
}

private struct FileActionsModifier: ViewModifier {
    let actions: FileActions

    func body(content: Content) -> some View {
        @Bindable var bound = actions
        content
            .alert(bound.namingTitle, isPresented: $bound.isNaming) {
                TextField("Nome", text: $bound.draft)
                Button("Annulla", role: .cancel) {}
                Button(bound.namingButton) { Task { await bound.confirmName() } }
            }
            .confirmationDialog(bound.trashTitle, isPresented: $bound.isConfirmingTrash, titleVisibility: .visible) {
                Button("Sposta nel Cestino", role: .destructive) { Task { await bound.trash() } }
            } message: {
                Text(bound.trashNote)
            }
            .sheet(isPresented: $bound.isMoving) {
                if let entry = bound.target?.entry { MoveSheet(actions: bound, entry: entry) }
            }
            // A second alert goes on its own view: two on one view do not both show.
            .background {
                Color.clear
                    .alert("Azione non riuscita", isPresented: Binding(get: { bound.failure != nil }, set: { _ in })) {
                        Button("OK") { bound.failure = nil }
                    } message: {
                        Text(bound.failure ?? "")
                    }
            }
    }
}

/// Chooses the folder where an entry goes, one level at a time, starting from its own folder.
private struct MoveSheet: View {
    let actions: FileActions
    let entry: RemoteEntry
    @State private var folder: String
    @State private var subfolders: [RemoteEntry]?
    @State private var problem: String?
    @Environment(\.dismiss) private var dismiss

    init(actions: FileActions, entry: RemoteEntry) {
        self.actions = actions
        self.entry = entry
        _folder = State(initialValue: entry.folder)
    }

    private var title: String {
        folder.isEmpty ? (actions.session.overview?.projects[actions.project]?.name ?? "") : RemoteEntry(path: folder).name
    }

    var body: some View {
        NavigationStack {
            Group {
                if let subfolders {
                    list(subfolders)
                } else if let problem {
                    VStack(spacing: 12) {
                        Text(problem).foregroundStyle(.secondary)
                        Button("Riprova") { Task { await load() } }.buttonStyle(.bordered)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    ProgressView("Lettura delle cartelle…")
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
            .task(id: folder) { await load() }
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Annulla") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Sposta qui") {
                        let here = folder
                        Task { await actions.move(to: here) }
                        dismiss()
                    }
                    .disabled(subfolders == nil || folder == entry.folder)
                }
            }
        }
    }

    private func list(_ rows: [RemoteEntry]) -> some View {
        List {
            if !folder.isEmpty {
                Button {
                    folder = RemoteEntry.folder(of: folder)
                } label: {
                    Label("Cartella superiore", systemImage: "arrow.up")
                }
            }
            ForEach(rows) { sub in
                Button {
                    folder = sub.path
                } label: {
                    Label(sub.name, systemImage: "folder")
                }
            }
        }
    }

    /// An answer about a folder the user has left is thrown away.
    private func load() async {
        let here = folder
        subfolders = nil
        problem = nil
        do {
            let list = try await actions.session.files(of: actions.project).entries(here)
            guard !Task.isCancelled, here == folder else { return }
            subfolders = list.filter { $0.isDirectory && $0.path != entry.path }
        } catch {
            guard !Task.isCancelled, here == folder else { return }
            problem = MacSession.words(for: error)
        }
    }
}
