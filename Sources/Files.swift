import SwiftUI
import AppKit
import QuickLook
import UniformTypeIdentifiers

// MARK: - File model

/// A node in the project tree. Children are loaded lazily the first time a folder is expanded.
final class FileNode: Identifiable, Hashable {
    let url: URL
    let isDirectory: Bool
    let isPackage: Bool
    let modified: Date?
    let size: Int64?
    let showHidden: Bool
    private(set) var cachedChildren: [FileNode]?

    var id: String { url.path }
    var name: String { url.lastPathComponent }

    init(url: URL, showHidden: Bool) {
        self.url = url
        self.showHidden = showHidden
        let v = try? url.resourceValues(forKeys: [.isDirectoryKey, .isPackageKey, .contentModificationDateKey, .fileSizeKey])
        isPackage = v?.isPackage ?? false
        isDirectory = (v?.isDirectory ?? false) && !isPackage
        modified = v?.contentModificationDate
        size = v?.fileSize.map(Int64.init)
    }

    /// nil for files (no disclosure triangle), array for folders.
    var children: [FileNode]? {
        guard isDirectory else { return nil }
        if let cachedChildren { return cachedChildren }
        let loaded = FileNode.list(url, showHidden: showHidden)
        cachedChildren = loaded
        return loaded
    }

    static func list(_ dir: URL, showHidden: Bool) -> [FileNode] {
        let opts: FileManager.DirectoryEnumerationOptions = showHidden ? [] : [.skipsHiddenFiles]
        let urls = (try? FileManager.default.contentsOfDirectory(
            at: dir, includingPropertiesForKeys: [.isDirectoryKey, .contentModificationDateKey, .fileSizeKey], options: opts)) ?? []
        return urls
            .filter { $0.lastPathComponent != ".DS_Store" }
            .map { FileNode(url: $0, showHidden: showHidden) }
            .sorted {
                if $0.isDirectory != $1.isDirectory { return $0.isDirectory }
                return $0.name.localizedStandardCompare($1.name) == .orderedAscending
            }
    }

    static func == (a: FileNode, b: FileNode) -> Bool { a.url == b.url && a.modified == b.modified }
    func hash(into h: inout Hasher) { h.combine(url) }
}

// MARK: - File operations

enum FileOps {
    static let fm = FileManager.default

    /// "name.txt" -> "name copia.txt", "name copia 2.txt", … until free.
    static func uniqueURL(for name: String, in dir: URL, suffix: String = " copia") -> URL {
        var candidate = dir.appendingPathComponent(name)
        guard fm.fileExists(atPath: candidate.path) else { return candidate }
        let ext = (name as NSString).pathExtension
        let base = (name as NSString).deletingPathExtension
        var i = 1
        repeat {
            let n = base + suffix + (i > 1 ? " \(i)" : "") + (ext.isEmpty ? "" : ".\(ext)")
            candidate = dir.appendingPathComponent(n)
            i += 1
        } while fm.fileExists(atPath: candidate.path)
        return candidate
    }

    static func copy(_ urls: [URL], into dir: URL) throws {
        for u in urls {
            let dest = u.deletingLastPathComponent().standardizedFileURL == dir.standardizedFileURL
                ? uniqueURL(for: u.lastPathComponent, in: dir)
                : uniqueURL(for: u.lastPathComponent, in: dir, suffix: " 2")
            try fm.copyItem(at: u, to: dest)
        }
    }

    static func move(_ urls: [URL], into dir: URL) throws {
        for u in urls {
            let target = dir.standardizedFileURL
            // can't move a folder into itself / where it already is
            if u.standardizedFileURL == target || target.path.hasPrefix(u.standardizedFileURL.path + "/") { continue }
            if u.deletingLastPathComponent().standardizedFileURL == target { continue }
            try fm.moveItem(at: u, to: uniqueURL(for: u.lastPathComponent, in: dir, suffix: " 2"))
        }
    }

    static func trash(_ urls: [URL]) throws {
        for u in urls { try fm.trashItem(at: u, resultingItemURL: nil) }
    }

    static func newFolder(in dir: URL) throws -> URL {
        let u = uniqueURL(for: "nuova cartella", in: dir, suffix: "")
        try fm.createDirectory(at: u, withIntermediateDirectories: false)
        return u
    }

    static func newFile(in dir: URL) throws -> URL {
        let u = uniqueURL(for: "senza titolo.txt", in: dir, suffix: "")
        guard fm.createFile(atPath: u.path, contents: Data()) else { throw CocoaError(.fileWriteUnknown) }
        return u
    }

    static func rename(_ url: URL, to newName: String) throws -> URL {
        let dest = url.deletingLastPathComponent().appendingPathComponent(newName)
        try fm.moveItem(at: url, to: dest)
        return dest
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
    let rootPath: String
    @AppStorage("showHiddenFiles") private var showHidden = false
    @State private var nodes: [FileNode] = []
    @State private var selection = Set<FileNode.ID>()
    @State private var search = ""
    @State private var searchResults: [FileNode] = []
    @State private var searching = false
    @State private var previewURL: URL?
    @State private var renaming: FileNode?
    @State private var newName = ""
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
        .onAppear(perform: reload)
        .onChange(of: showHidden) { reload() }
        .onChange(of: rootPath) { selection = []; search = ""; reload() }
        .onChange(of: search) { runSearch() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in reload() }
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

            Group {
                Button { create(folder: true) } label: { Label("Nuova cartella", systemImage: "folder.badge.plus") }
                    .help("Nuova cartella")
                Button { create(folder: false) } label: { Label("Nuovo file", systemImage: "doc.badge.plus") }
                    .help("Nuovo file di testo")
                Button(action: importFiles) { Label("Importa", systemImage: "square.and.arrow.down") }
                    .help("Copia file dal Mac in questa cartella")
                Toggle(isOn: $showHidden) { Label("File nascosti", systemImage: showHidden ? "eye" : "eye.slash") }
                    .toggleStyle(.button)
                    .help(showHidden ? "Nascondi file nascosti" : "Mostra file nascosti")
                Button { Store.reveal(rootPath) } label: { Label("Apri nel Finder", systemImage: "macwindow") }
                    .help("Apri la cartella nel Finder")
            }
            .labelStyle(.iconOnly)
            .buttonStyle(.borderless)
            .font(.system(size: 14))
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
        if targets.isEmpty {
            Button("Nuova cartella", systemImage: "folder.badge.plus") { create(folder: true, in: root) }
            Button("Nuovo file", systemImage: "doc.badge.plus") { create(folder: false, in: root) }
            Button("Incolla", systemImage: "doc.on.clipboard") { paste(into: root) }
                .disabled(FileOps.pasteboardURLs().isEmpty)
        } else {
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
            Button("Incolla", systemImage: "doc.on.clipboard") { paste() }
                .disabled(FileOps.pasteboardURLs().isEmpty)
            Divider()
            Button("Mostra nel Finder", systemImage: "folder") {
                NSWorkspace.shared.activateFileViewerSelecting(targets)
            }
            Button("Copia percorso", systemImage: "link") {
                Store.copy(targets.map(\.path).joined(separator: "\n"))
            }
            Divider()
            Button("Sposta nel Cestino", systemImage: "trash", role: .destructive) { trash(targets) }
        }
    }

    // MARK: Empty state

    @ViewBuilder private var emptyState: some View {
        if !search.isEmpty {
            if searching {
                ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ContentUnavailableView.search(text: search)
            }
        } else {
            ContentUnavailableView {
                Label("Cartella vuota", systemImage: "folder")
            } description: {
                Text("Trascina qui dei file oppure creane di nuovi.")
            } actions: {
                Button("Nuova cartella") { create(folder: true) }
                Button("Importa file…", action: importFiles)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .contentShape(Rectangle())
            .dropDestination(for: URL.self) { urls, _ in receive(urls, into: root) }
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

    /// Folder that new items / pasted items go into: the selected folder, the selected file's folder, or the root.
    private var targetFolder: URL {
        guard selection.count == 1, let id = selection.first else { return root }
        let u = URL(fileURLWithPath: id)
        return (node(for: u)?.isDirectory ?? false) ? u : u.deletingLastPathComponent()
    }

    private func relativeFolder(_ url: URL) -> String {
        let dir = url.deletingLastPathComponent().path
        let rel = dir.hasPrefix(rootPath) ? String(dir.dropFirst(rootPath.count)) : dir
        return rel.isEmpty ? "/" : rel
    }

    private func reload() {
        nodes = FileNode.list(root, showHidden: showHidden)
        selection = selection.filter { FileManager.default.fileExists(atPath: $0) }
        if !search.isEmpty { runSearch() }
    }

    private func runSearch() {
        let q = search.trimmingCharacters(in: .whitespaces)
        guard !q.isEmpty else { searchResults = []; return }
        searching = true
        let rootURL = root, hidden = showHidden
        Task.detached(priority: .userInitiated) {
            let skip: Set<String> = ["node_modules", ".git", "build", "DerivedData", ".build", "Pods", ".venv", "__pycache__"]
            var found: [FileNode] = []
            let opts: FileManager.DirectoryEnumerationOptions = hidden ? [.skipsPackageDescendants] : [.skipsHiddenFiles, .skipsPackageDescendants]
            if let en = FileManager.default.enumerator(at: rootURL, includingPropertiesForKeys: [.isDirectoryKey], options: opts) {
                while let u = en.nextObject() as? URL {
                    if skip.contains(u.lastPathComponent) { en.skipDescendants(); continue }
                    if u.lastPathComponent.localizedCaseInsensitiveContains(q) {
                        found.append(FileNode(url: u, showHidden: hidden))
                        if found.count >= 500 { break }
                    }
                }
            }
            let results = found
            await MainActor.run {
                if self.search.trimmingCharacters(in: .whitespaces) == q {
                    self.searchResults = results
                    self.searching = false
                }
            }
        }
    }

    private func create(folder: Bool, in dir: URL? = nil) {
        do {
            let u = folder ? try FileOps.newFolder(in: dir ?? targetFolder) : try FileOps.newFile(in: dir ?? targetFolder)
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

    private func importFiles() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = true
        panel.prompt = "Importa"
        panel.message = "I file selezionati verranno copiati nel progetto"
        let dest = targetFolder
        if panel.runModal() == .OK {
            do { try FileOps.copy(panel.urls, into: dest); reload() }
            catch { FileOps.fail(error) }
        }
    }
}

extension FileNode {
    var loadedChildren: [FileNode]? { cachedChildren }
    var sortDate: Date { modified ?? .distantPast }
    var sortSize: Int64 { isDirectory ? -1 : (size ?? 0) }
}
