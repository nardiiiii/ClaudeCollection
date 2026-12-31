import SwiftUI
import AppKit
import QuickLook
import UniformTypeIdentifiers

// MARK: - File operations

/// What needs the Mac: Trash, pasteboard and other apps.
extension FileOps {
    static func trash(_ urls: [URL]) throws {
        for u in urls { try fm.trashItem(at: u, resultingItemURL: nil) }
    }

    static func writeToPasteboard(_ urls: [URL]) {
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.writeObjects(urls as [NSURL])
    }

    static func pasteboardURLs() -> [URL] {
        (NSPasteboard.general.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL]) ?? []
    }

    static func apps(for url: URL) -> [URL] {
        let all = NSWorkspace.shared.urlsForApplications(toOpen: url)
        var seen = Set<String>()
        return all.filter { seen.insert($0.lastPathComponent).inserted }
    }

    static func open(_ urls: [URL], with app: URL? = nil) {
        if let app {
            NSWorkspace.shared.open(urls, withApplicationAt: app, configuration: NSWorkspace.OpenConfiguration())
        } else {
            urls.forEach { NSWorkspace.shared.open($0) }
        }
    }

    static func icon(_ url: URL) -> NSImage {
        let img = NSWorkspace.shared.icon(forFile: url.path)
        img.size = NSSize(width: 32, height: 32)
        return img
    }

    static func fail(_ error: Error) {
        NSAlert(error: error).runModal()
    }
}

// MARK: - Browser view

struct FileBrowser: View {
    static let showHiddenKey = "showHiddenFiles"
    let rootPath: String
    /// Chosen in the settings.
    @AppStorage(FileBrowser.showHiddenKey) private var showHidden = false
    @State private var nodes: [FileNode] = []
    @State private var selection = Set<FileNode.ID>()
    @State private var search = ""
    @State private var searchResults: [FileNode] = []
    @State private var searching = false
    @State private var fileSearch = FileSearch()
    /// Names may have changed since the last search.
    @State private var isStale = true
    /// Without a watcher every search reads the disk.
    @State private var isWatched = false
    /// Until the project has been read once.
    @State private var isLoading = true
    @State private var reloading: Task<Void, Never>?
    @State private var searchTask: Task<Void, Never>?
    @State private var previewURL: URL?
    @State private var renaming: FileNode?
    @State private var newName = ""
    /// For the menu of the empty folder, built before it is opened: updated by `reload`, so also when the app comes back.
    @State private var canPaste = false
    @FocusState private var emptyFocused: Bool
    @State private var sortOrder = [KeyPathComparator(\FileNode.name, comparator: .localizedStandard)]

    private var root: URL { URL(fileURLWithPath: rootPath) }
    private var rows: [FileNode] { search.isEmpty ? nodes : searchResults }

    var body: some View {
        VStack(spacing: 0) {
            bar
            Divider()
            if rows.isEmpty {
                emptyState
            } else {
                table
            }
        }
        .focusedSceneValue(\.newFileItem, NewFileItem(folder: targetFolder, create: create))
        .task(id: rootPath) { await watch() }
        .onChange(of: showHidden) { reload() }
        .onChange(of: rootPath) {
            reloading?.cancel()
            nodes = []
            isLoading = true
            selection = []
            search = ""
        }
        .onChange(of: search) { runSearch() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in reload() }
        .onReceive(NotificationCenter.default.publisher(for: FileOps.didChange)) { _ in reload() }
        .quickLookPreview($previewURL, in: selectedURLs.isEmpty ? (previewURL.map { [$0] } ?? []) : selectedURLs)
        .alert("Rinomina", isPresented: Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } })) {
            TextField("Nome", text: $newName)
            Button("Annulla", role: .cancel) { renaming = nil }
            Button("Rinomina") { commitRename() }
        } message: {
            Text("Inserisci un nuovo nome per “\(renaming?.name ?? "")”.")
        }
    }

    // MARK: Toolbar row

    private var bar: some View {
        HStack(spacing: 10) {
            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                TextField("Cerca file nel progetto", text: $search)
                    .textFieldStyle(.plain)
                if searching { ProgressView().controlSize(.small) }
                if !search.isEmpty {
                    Button { search = "" } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(.tertiary) }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Cancella ricerca")
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(.quaternary.opacity(0.6), in: Capsule())
            .frame(maxWidth: 300)

            Spacer()
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 10)
    }

    // MARK: Table

    private var table: some View {
        Table(sortedRows(rows), children: \.children, selection: $selection, sortOrder: $sortOrder) {
            TableColumn("Nome", value: \.name, comparator: .localizedStandard) { node in
                nameCell(node)
            }
            .width(min: 220, ideal: 380)

            TableColumn("Modificato", value: \.sortDate) { node in
                Text(node.modified?.formatted(date: .abbreviated, time: .shortened) ?? "—")
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
            }
            .width(min: 120, ideal: 150)

            TableColumn("Dimensione", value: \.sortSize) { node in
                Text(node.isDirectory ? "—" : ByteCountFormatter.string(fromByteCount: node.size ?? 0, countStyle: .file))
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
            }
            .width(min: 70, ideal: 90)
        }
        .tableStyle(.inset(alternatesRowBackgrounds: true))
        .contextMenu(forSelectionType: FileNode.ID.self) { ids in
            contextMenu(for: ids)
        } primaryAction: { ids in
            FileOps.open(urls(for: ids))
        }
        .onKeyPress(.space) {
            guard let first = selectedURLs.first else { return .ignored }
            previewURL = previewURL == nil ? first : nil
            return .handled
        }
        .onCopyCommand { selectedURLs.map { NSItemProvider(object: $0 as NSURL) } }
        .onPasteCommand(of: [.fileURL]) { _ in paste() }
        .onDeleteCommand { trash(selectedURLs) }
        .dropDestination(for: URL.self) { urls, _ in
            receive(urls, into: root)
        }
        .overlay { EmptySpaceMenu { emptySpaceMenu(canPaste: !FileOps.pasteboardURLs().isEmpty) } }
    }

    private func sortedRows(_ list: [FileNode]) -> [FileNode] {
        let sorted = list.sorted(using: sortOrder)
        // keep folders on top like Finder when sorting by name
        guard sortOrder.first?.keyPath == \FileNode.name else { return sorted }
        return sorted.filter(\.isDirectory) + sorted.filter { !$0.isDirectory }
    }

    private func nameCell(_ node: FileNode) -> some View {
        HStack(spacing: 8) {
            Image(nsImage: FileOps.icon(node.url))
                .resizable()
                .frame(width: 18, height: 18)
            Text(node.name)
                .lineLimit(1)
                .truncationMode(.middle)
            if !search.isEmpty {
                Text(relativeFolder(node.url))
                    .font(.caption)
                    .foregroundStyle(.tertiary)
                    .lineLimit(1)
                    .truncationMode(.head)
            }
        }
        .draggable(node.url) {
            Label(node.name, systemImage: node.isDirectory ? "folder" : "doc")
                .padding(6)
        }
        .dropDestination(for: URL.self) { urls, _ in
            guard node.isDirectory else { return false }
            return receive(urls, into: node.url)
        }
    }

    // MARK: Context menu

    @ViewBuilder private func contextMenu(for ids: Set<FileNode.ID>) -> some View {
        let targets = urls(for: ids)
        Button("Apri", systemImage: "arrow.up.forward.app") { FileOps.open(targets) }
        if targets.count == 1, let u = targets.first {
            let apps = FileOps.apps(for: u)
            if !apps.isEmpty {
                Menu("Apri con") {
                    ForEach(apps, id: \.self) { app in
                        Button { FileOps.open([u], with: app) } label: {
                            Label {
                                Text(FileManager.default.displayName(atPath: app.path).replacingOccurrences(of: ".app", with: ""))
                            } icon: {
                                Image(nsImage: FileOps.icon(app))
                            }
                        }
                    }
                }
            }
        }
        Button("Anteprima", systemImage: "eye") { previewURL = targets.first }
        Divider()
        if targets.count == 1, let node = node(for: targets[0]) {
            Button("Rinomina…", systemImage: "pencil") { startRename(node) }
        }
        Button("Duplica", systemImage: "plus.square.on.square") {
            do { for u in targets { try FileOps.copy([u], into: u.deletingLastPathComponent()) }; reload() }
            catch { FileOps.fail(error) }
        }
        Button("Copia", systemImage: "doc.on.doc") { FileOps.writeToPasteboard(targets) }
        Button("Incolla", systemImage: "doc.on.clipboard") { paste(into: targetFolder(for: ids)) }
            .disabled(FileOps.pasteboardURLs().isEmpty)
        Divider()
        if targets.count == 1 {
            Button("Nuova cartella", systemImage: "folder.badge.plus") { create(folder: true, in: targetFolder(for: ids)) }
            Button("Nuovo file", systemImage: "doc.badge.plus") { create(folder: false, in: targetFolder(for: ids)) }
            Divider()
        }
        Button("Mostra nel Finder", systemImage: "folder") {
            NSWorkspace.shared.activateFileViewerSelecting(targets)
        }
        Button("Copia percorso", systemImage: "link") {
            Store.copy(targets.map(\.path).joined(separator: "\n"))
        }
        Divider()
        Button("Sposta nel Cestino", systemImage: "trash", role: .destructive) { trash(targets) }
    }

    @ViewBuilder private func emptySpaceMenu(canPaste: Bool) -> some View {
        Button("Nuova cartella", systemImage: "folder.badge.plus") { create(folder: true, in: root) }
        Button("Nuovo file", systemImage: "doc.badge.plus") { create(folder: false, in: root) }
        Button("Incolla", systemImage: "doc.on.clipboard") { paste(into: root) }
            .disabled(!canPaste)
    }

    // MARK: Empty state

    @ViewBuilder private var emptyState: some View {
        if !search.isEmpty {
            if searching {
                ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ContentUnavailableView.search(text: search)
            }
        } else if isLoading {
            ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            ContentUnavailableView {
                Label("Cartella vuota", systemImage: "folder")
            } description: {
                Text("Trascina o incolla qui dei file, oppure creane di nuovi con il tasto destro.")
            } actions: {
                Button("Nuova cartella") { create(folder: true, in: root) }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .contentShape(Rectangle())
            .dropDestination(for: URL.self) { urls, _ in receive(urls, into: root) }
            .contextMenu { emptySpaceMenu(canPaste: canPaste) }
            // ⌘V reaches only the view with the focus: a click here gives it, as in the table.
            .focusable(interactions: .edit)
            .focused($emptyFocused)
            .focusEffectDisabled()
            .onTapGesture { emptyFocused = true }
            .onPasteCommand(of: [.fileURL]) { _ in paste(into: root) }
        }
    }

    // MARK: Helpers

    private var allNodes: [String: FileNode] {
        var map: [String: FileNode] = [:]
        func walk(_ list: [FileNode]) {
            for n in list {
                map[n.id] = n
                // only descend into already-loaded folders
                if n.isDirectory, let kids = n.loadedChildren { walk(kids) }
            }
        }
        walk(nodes)
        searchResults.forEach { map[$0.id] = $0 }
        return map
    }

    private func node(for url: URL) -> FileNode? { allNodes[url.path] }
    private func urls(for ids: Set<FileNode.ID>) -> [URL] { ids.sorted().map { URL(fileURLWithPath: $0) } }
    private var selectedURLs: [URL] { urls(for: selection) }

    /// Folder that pasted items and those created from the File menu go into: the selected folder, the selected file's folder, or the root.
    private var targetFolder: URL { targetFolder(for: selection) }

    /// The same for the rows of a context menu, which may not be the selected ones.
    private func targetFolder(for ids: Set<FileNode.ID>) -> URL {
        guard ids.count == 1, let id = ids.first else { return root }
        let u = URL(fileURLWithPath: id)
        return (node(for: u)?.isDirectory ?? false) ? u : u.deletingLastPathComponent()
    }

    private func relativeFolder(_ url: URL) -> String {
        let dir = url.deletingLastPathComponent().path
        let rel = dir.hasPrefix(rootPath) ? String(dir.dropFirst(rootPath.count)) : dir
        return rel.isEmpty ? "/" : rel
    }

    /// Reads the project and follows its changes for as long as it is on screen.
    private func watch() async {
        let watcher = FolderWatcher(rootPath)
        // Before reading, so that nothing is missed in between.
        isWatched = watcher.start()
        defer { watcher.stop() }
        reload()
        // The next changes wait for the reload to end, and then arrive together.
        for await _ in watcher.signals {
            let change = watcher.take()
            if change.names || change.everything { isStale = true }
            let shown = readFolders.union([rootPath])
            // A new file also changes the date of its folder, shown in the one above.
            let isShown = change.folders.contains { shown.contains($0) || shown.contains(($0 as NSString).deletingLastPathComponent) }
            guard change.everything || !search.isEmpty || isShown else { continue }
            reload(names: isStale)
            await reloading?.value
        }
    }

    /// The folders whose content is in the tree.
    private var readFolders: Set<String> {
        var found = Set<String>()
        func walk(_ list: [FileNode]) {
            for n in list {
                guard let kids = n.loadedChildren else { continue }
                found.insert(n.id)
                walk(kids)
            }
        }
        walk(nodes)
        return found
    }

    /// `names` is false when only the content of files changed.
    private func reload(names: Bool = true) {
        if names { isStale = true }
        canPaste = !FileOps.pasteboardURLs().isEmpty
        reloading?.cancel()
        let folder = root, hidden = showHidden, open = readFolders
        reloading = Task {
            let reading = Task.detached(priority: .userInitiated) { FileNode.tree(folder, showHidden: hidden, open: open) }
            let found = await withTaskCancellationHandler { await reading.value } onCancel: { reading.cancel() }
            guard !Task.isCancelled else { return }
            nodes = found
            isLoading = false
            selection = selection.filter { FileManager.default.fileExists(atPath: $0) }
            if !search.isEmpty { runSearch() }
        }
    }

    private func runSearch() {
        searchTask?.cancel()
        let q = search.trimmingCharacters(in: .whitespaces)
        guard !q.isEmpty else { searchResults = []; searching = false; return }
        searching = true
        let folder = rootPath, hidden = showHidden, reread = isStale || !isWatched
        // Before asking: what changes from now on needs another reading.
        isStale = false
        searchTask = Task {
            let results = await fileSearch.results(q, in: folder, showHidden: hidden, reread: reread)
            guard !Task.isCancelled else { return }
            searchResults = results
            searching = false
        }
    }

    private func create(folder: Bool, in dir: URL) {
        do {
            let u = folder ? try FileOps.newFolder(in: dir) : try FileOps.newFile(in: dir)
            reload()
            selection = [u.path]
            startRename(FileNode(url: u, showHidden: showHidden))
        } catch { FileOps.fail(error) }
    }

    private func startRename(_ node: FileNode) {
        newName = node.name
        renaming = node
    }

    private func commitRename() {
        guard let node = renaming else { return }
        let name = newName.trimmingCharacters(in: .whitespaces)
        renaming = nil
        guard !name.isEmpty, name != node.name, !name.contains("/") else { return }
        do {
            let u = try FileOps.rename(node.url, to: name)
            reload()
            selection = [u.path]
        } catch { FileOps.fail(error) }
    }

    private func paste(into dir: URL? = nil) {
        let urls = FileOps.pasteboardURLs()
        guard !urls.isEmpty else { return }
        do { try FileOps.copy(urls, into: dir ?? targetFolder); reload() }
        catch { FileOps.fail(error) }
    }

    private func trash(_ urls: [URL]) {
        guard !urls.isEmpty else { return }
        do { try FileOps.trash(urls); selection = []; reload() }
        catch { FileOps.fail(error) }
    }

    /// Items dragged from inside the project are moved, items from elsewhere are copied (like Finder on one disk).
    @discardableResult
    private func receive(_ urls: [URL], into dir: URL) -> Bool {
        let fileURLs = urls.filter(\.isFileURL)
        guard !fileURLs.isEmpty else { return false }
        let inside = fileURLs.filter { $0.standardizedFileURL.path.hasPrefix(rootPath + "/") }
        let outside = fileURLs.filter { !$0.standardizedFileURL.path.hasPrefix(rootPath + "/") }
        do {
            try FileOps.move(inside, into: dir)
            try FileOps.copy(outside, into: dir)
            reload()
            return true
        } catch {
            FileOps.fail(error)
            return false
        }
    }
}

/// What the File view offers to the File menu. Compared by folder, so the menu changes only with it.
struct NewFileItem: Equatable {
    let folder: URL
    let create: (_ isFolder: Bool, _ folder: URL) -> Void

    static func == (a: Self, b: Self) -> Bool { a.folder == b.folder }
}

extension FocusedValues {
    /// Nil when the File view is not on screen.
    @Entry var newFileItem: NewFileItem?
}

/// In the File menu, because a context menu is hidden until it is opened.
struct NewFileCommands: View {
    @FocusedValue(\.newFileItem) private var item

    var body: some View {
        Button("Nuova cartella") { item.map { $0.create(true, $0.folder) } }.disabled(item == nil)
        Button("Nuovo file") { item.map { $0.create(false, $0.folder) } }.disabled(item == nil)
    }
}

extension FileNode {
    var loadedChildren: [FileNode]? { cachedChildren }
    var sortDate: Date { modified ?? .distantPast }
    var sortSize: Int64 { isDirectory ? -1 : (size ?? 0) }
}
