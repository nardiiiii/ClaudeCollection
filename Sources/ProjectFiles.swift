import SwiftUI
import AppKit

extension FileOps {
    /// Files changed outside the File view, which then reloads.
    static let didChange = Notification.Name("ProjectFilesChanged")

    /// The apps that open a folder, the same for all: looked up once, because the sidebar builds the menu of each row in advance.
    @MainActor static let folderApps = apps(for: fm.homeDirectoryForCurrentUser).map {
        FolderApp(url: $0, name: fm.displayName(atPath: $0.path).replacingOccurrences(of: ".app", with: ""), icon: icon($0))
    }
}

struct FolderApp: Identifiable {
    let url: URL
    let name: String
    let icon: NSImage
    var id: URL { url }
}

/// What the File view does with a folder, for a project of the sidebar.
struct ProjectFileMenu: View {
    let store: Store
    let project: Project
    @Binding var canPaste: Bool
    @Binding var previewed: URL?

    private var url: URL { URL(fileURLWithPath: project.path) }

    var body: some View {
        let isFixed = store.holdsRoot(project.path)
        Button("Apri", systemImage: "arrow.up.forward.app") { FileOps.open([url]) }
        if !FileOps.folderApps.isEmpty {
            Menu("Apri con") {
                ForEach(FileOps.folderApps) { app in
                    Button { FileOps.open([url], with: app.url) } label: {
                        Label { Text(app.name) } icon: { Image(nsImage: app.icon) }
                    }
                }
            }
        }
        Button("Anteprima", systemImage: "eye") { previewed = url }
        Button("Apri nel terminale", systemImage: "apple.terminal") { Store.openInTerminal(project.path) }
        if Store.vscodeURL != nil {
            Button("Apri in VS Code", systemImage: "chevron.left.forwardslash.chevron.right") { Store.openInVSCode(project.path) }
        }
        Divider()
        Button("Rinomina…", systemImage: "pencil") { store.renameFolder(project.path) }
            .disabled(isFixed)
        Button("Duplica", systemImage: "plus.square.on.square") { store.copyFiles([url], into: url.deletingLastPathComponent()) }
            .disabled(store.roots.contains(project.path))
        Button("Copia", systemImage: "doc.on.doc") {
            FileOps.writeToPasteboard([url])
            canPaste = true
        }
        Button("Incolla", systemImage: "doc.on.clipboard") { store.copyFiles(FileOps.pasteboardURLs(), into: url) }
            .disabled(!canPaste)
        Divider()
        Button("Nuova cartella", systemImage: "folder.badge.plus") { store.createItem(folder: true, in: url) }
        Button("Nuovo file", systemImage: "doc.badge.plus") { store.createItem(folder: false, in: url) }
        Divider()
        Button("Mostra nel Finder", systemImage: "folder") { Store.reveal(project.path) }
        Button("Copia percorso", systemImage: "link") { Store.copy(project.path) }
        Divider()
        Button("Sposta nel Cestino", systemImage: "trash", role: .destructive) { store.trashFolder(project.path) }
            .disabled(isFixed)
    }
}

extension Store {
    /// True for a root and for what holds one: the user chose that path in the settings.
    func holdsRoot(_ path: String) -> Bool {
        roots.contains { Paths.same($0, path) || Paths.relative($0, to: path) != nil }
    }

    /// Away from the main thread: a project can hold thousands of files.
    func copyFiles(_ urls: [URL], into folder: URL) {
        guard !urls.isEmpty else { return }
        Task {
            do { try await Task.detached { try FileOps.copy(urls, into: folder) }.value } catch { FileOps.fail(error) }
            filesChanged()
        }
    }

    /// As in the File view: it is made first, then the user names it.
    func createItem(folder: Bool, in parent: URL) {
        do {
            let url = folder ? try FileOps.newFolder(in: parent) : try FileOps.newFile(in: parent)
            defer { filesChanged() }
            if let name = askName(for: url) { _ = try FileOps.rename(url, to: name) }
        } catch { FileOps.fail(error) }
    }

    func renameFolder(_ path: String) {
        guard hasNoOpenChats(in: path) else { return }
        let note = "Claude Code collega le chat al percorso della cartella: quelle già salvate non compariranno più nell'elenco, finché la cartella non riprende il nome di prima."
        let url = URL(fileURLWithPath: path)
        guard let name = askName(for: url, note: note) else { return }
        do {
            let target = try FileOps.rename(url, to: name).path
            // What the app remembers by path follows the folder.
            func moved(_ raw: String) -> String {
                raw.split(separator: "\n").map { Paths.moved(String($0), from: path, to: target) }.joined(separator: "\n")
            }
            favoritesRaw = moved(favoritesRaw)
            collapsedRaw = moved(collapsedRaw)
            selectedPath = selectedPath.map { Paths.moved($0, from: path, to: target) }
            filesChanged()
        } catch { FileOps.fail(error) }
    }

    func trashFolder(_ path: String) {
        guard hasNoOpenChats(in: path) else { return }
        let url = URL(fileURLWithPath: path)
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = "Spostare “\(url.lastPathComponent)” nel Cestino?"
        alert.informativeText = "\((path as NSString).abbreviatingWithTildeInPath)\n\nLa cartella verrà spostata con tutto quello che contiene."
        // Cancel comes first, so Return does not move it.
        alert.addButton(withTitle: "Annulla")
        alert.addButton(withTitle: "Sposta nel Cestino")
        guard alert.runModal() == .alertSecondButtonReturn else { return }
        do { try FileOps.trash([url]) } catch { FileOps.fail(error) }
        filesChanged()
    }

    private func filesChanged() {
        reload()
        NotificationCenter.default.post(name: FileOps.didChange, object: nil)
    }

    /// Claude is working in that folder: without it, its chats would break.
    private func hasNoOpenChats(in path: String) -> Bool {
        guard chats.chats.contains(where: { Paths.same($0.projectPath, path) || Paths.relative($0.projectPath, to: path) != nil }) else { return true }
        let alert = NSAlert()
        alert.messageText = "Ci sono chat aperte in questa cartella"
        alert.informativeText = "Chiudile dalla barra laterale, poi riprova."
        alert.runModal()
        return false
    }

    /// Nil if the user cancels, or leaves a name that changes nothing or is not valid.
    private func askName(for url: URL, note: String = "") -> String? {
        let old = url.lastPathComponent
        let field = NSTextField(string: old)
        field.frame = NSRect(x: 0, y: 0, width: 260, height: 24)
        field.setAccessibilityLabel("Nome")
        let alert = NSAlert()
        alert.messageText = "Rinomina"
        alert.informativeText = "Inserisci un nuovo nome per “\(old)”." + (note.isEmpty ? "" : "\n\n\(note)")
        alert.accessoryView = field
        alert.addButton(withTitle: "Rinomina")
        alert.addButton(withTitle: "Annulla")
        alert.window.initialFirstResponder = field
        guard alert.runModal() == .alertFirstButtonReturn else { return nil }
        let name = field.stringValue.trimmingCharacters(in: .whitespaces)
        return name.isEmpty || name == old || name.contains("/") ? nil : name
    }
}
