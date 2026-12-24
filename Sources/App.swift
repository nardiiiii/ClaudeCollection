import SwiftUI
import AppKit

// MARK: - Model

struct ChatSession: Identifiable, Hashable {
    let id: String
    let title: String
    let lastPrompt: String?
    let modified: Date
    let sizeBytes: Int64
}

struct Project: Identifiable, Hashable {
    var id: String { path }
    let name: String
    let path: String
    var sessions: [ChatSession]
    var lastActivity: Date? { sessions.first?.modified }
}

enum TerminalApp: String, CaseIterable, Identifiable {
    case terminal = "Terminal"
    case iterm = "iTerm"
    var id: String { rawValue }
}

// MARK: - Session scanning

enum SessionScanner {
    static let claudeProjectsDir = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent(".claude/projects")

    /// Claude Code encodes the project path by replacing every non‑alphanumeric char with "-".
    static func encode(_ path: String) -> String {
        String(path.map { $0.isASCII && ($0.isLetter || $0.isNumber) ? $0 : "-" })
    }

    static func sessions(for projectPath: String) -> [ChatSession] {
        let dir = claudeProjectsDir.appendingPathComponent(encode(projectPath))
        let fm = FileManager.default
        guard let files = try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: [.contentModificationDateKey, .fileSizeKey]) else { return [] }
        var result: [ChatSession] = []
        for url in files where url.pathExtension == "jsonl" {
            let vals = try? url.resourceValues(forKeys: [.contentModificationDateKey, .fileSizeKey])
            let id = url.deletingPathExtension().lastPathComponent
            let (title, last) = readMeta(url)
            guard title != nil || last != nil else { continue } // empty / non-chat file
            result.append(ChatSession(
                id: id,
                title: title ?? last ?? "Chat senza titolo",
                lastPrompt: last,
                modified: vals?.contentModificationDate ?? .distantPast,
                sizeBytes: Int64(vals?.fileSize ?? 0)))
        }
        return result.sorted { $0.modified > $1.modified }
    }

    /// Reads only the head and tail of the (possibly huge) jsonl file.
    private static func readMeta(_ url: URL) -> (String?, String?) {
        guard let h = try? FileHandle(forReadingFrom: url) else { return (nil, nil) }
        defer { try? h.close() }
        let size = (try? h.seekToEnd()) ?? 0
        let tailLen: UInt64 = 512 * 1024
        try? h.seek(toOffset: size > tailLen ? size - tailLen : 0)
        let tail = h.readDataToEndOfFile()
        var title: String? = nil
        var customTitle: String? = nil
        var last: String? = nil
        for line in tail.split(separator: UInt8(ascii: "\n")).reversed() {
            guard let obj = try? JSONSerialization.jsonObject(with: Data(line)) as? [String: Any],
                  let type = obj["type"] as? String else { continue }
            if type == "custom-title", customTitle == nil { customTitle = obj["customTitle"] as? String }
            if type == "ai-title", title == nil { title = obj["aiTitle"] as? String }
            if type == "summary", title == nil { title = obj["summary"] as? String }
            if type == "last-prompt", last == nil { last = obj["lastPrompt"] as? String }
            if customTitle != nil && title != nil && last != nil { break }
        }
        if customTitle == nil && title == nil {
            // fall back to the first real user message in the head of the file
            try? h.seek(toOffset: 0)
            let head = h.readData(ofLength: 256 * 1024)
            for line in head.split(separator: UInt8(ascii: "\n")) {
                guard let obj = try? JSONSerialization.jsonObject(with: Data(line)) as? [String: Any],
                      obj["type"] as? String == "user",
                      let msg = obj["message"] as? [String: Any] else { continue }
                if let s = msg["content"] as? String, !s.hasPrefix("<") { title = s; break }
                if let arr = msg["content"] as? [[String: Any]],
                   let t = arr.first(where: { $0["type"] as? String == "text" })?["text"] as? String,
                   !t.hasPrefix("<") { title = t; break }
            }
        }
        func clean(_ s: String?) -> String? {
            guard let s else { return nil }
            let c = s.replacingOccurrences(of: "\n", with: " ").trimmingCharacters(in: .whitespaces)
            return c.isEmpty ? nil : String(c.prefix(200))
        }
        return (clean(customTitle ?? title), clean(last))
    }
}

// MARK: - Launcher

enum Launcher {
    static var claudeBinary: String {
        let candidates = ["~/.local/bin/claude", "/opt/homebrew/bin/claude", "/usr/local/bin/claude", "~/.claude/local/claude"]
            .map { NSString(string: $0).expandingTildeInPath }
        return candidates.first { FileManager.default.isExecutableFile(atPath: $0) } ?? "claude"
    }

    static func shellQuote(_ s: String) -> String { "'" + s.replacingOccurrences(of: "'", with: "'\\''") + "'" }
    static func asQuote(_ s: String) -> String {
        "\"" + s.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"") + "\""
    }

    static func open(projectPath: String, args: [String], terminal: TerminalApp, extraFlags: String) {
        var parts = [shellQuote(claudeBinary)] + args.map(shellQuote)
        let flags = extraFlags.trimmingCharacters(in: .whitespaces)
        if !flags.isEmpty { parts.append(flags) }
        let cmd = "cd \(shellQuote(projectPath)) && clear && \(parts.joined(separator: " "))"
        let script: String
        switch terminal {
        case .terminal:
            script = """
            tell application "Terminal"
                activate
                do script \(asQuote(cmd))
            end tell
            """
        case .iterm:
            script = """
            tell application "iTerm"
                activate
                set w to (create window with default profile)
                tell current session of w to write text \(asQuote(cmd))
            end tell
            """
        }
        var err: NSDictionary?
        NSAppleScript(source: script)?.executeAndReturnError(&err)
        if let err {
            let alert = NSAlert()
            alert.messageText = "Impossibile aprire \(terminal.rawValue)"
            alert.informativeText = "\(err[NSAppleScript.errorMessage] ?? err)\n\nControlla Impostazioni di Sistema → Privacy e sicurezza → Automazione."
            alert.runModal()
        }
    }
}

// MARK: - Store

@MainActor
final class Store: ObservableObject {
    @AppStorage("rootPath") var rootPath: String = ""
    @AppStorage("terminal") var terminalRaw: String = TerminalApp.terminal.rawValue
    @AppStorage("extraFlags") var extraFlags: String = ""
    @AppStorage("favorites") var favoritesRaw: String = ""
    @AppStorage("detailTab") var detailTab: DetailTab = .chats

    @Published var projects: [Project] = []
    @Published var loading = false
    @Published var selectedPath: String?
    @Published var showNewProject = false

    var terminal: TerminalApp { TerminalApp(rawValue: terminalRaw) ?? .terminal }
    var favorites: Set<String> { Set(favoritesRaw.split(separator: "\n").map(String.init)) }
    var selected: Project? { projects.first { $0.path == selectedPath } }

    func isFavorite(_ p: Project) -> Bool { favorites.contains(p.path) }

    func toggleFavorite(_ p: Project) {
        var f = favorites
        if f.contains(p.path) { f.remove(p.path) } else { f.insert(p.path) }
        favoritesRaw = f.sorted().joined(separator: "\n")
        objectWillChange.send()
    }

    func reload() {
        guard !rootPath.isEmpty else { projects = []; return }
        loading = true
        let root = rootPath
        Task.detached {
            let fm = FileManager.default
            let dirs = (try? fm.contentsOfDirectory(at: URL(fileURLWithPath: root), includingPropertiesForKeys: [.isDirectoryKey], options: [.skipsHiddenFiles])) ?? []
            let list: [Project] = dirs.compactMap { url in
                guard (try? url.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true else { return nil }
                let path = url.standardizedFileURL.path
                return Project(name: url.lastPathComponent, path: path, sessions: SessionScanner.sessions(for: path))
            }
            await MainActor.run {
                if list != self.projects { self.projects = list }
                if self.selected == nil {
                    self.selectedPath = list.max { ($0.lastActivity ?? .distantPast) < ($1.lastActivity ?? .distantPast) }?.path
                }
                self.loading = false
            }
        }
    }

    func chooseRoot() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.prompt = "Scegli"
        panel.message = "Seleziona la cartella che contiene i tuoi progetti Claude"
        if panel.runModal() == .OK, let url = panel.url {
            rootPath = url.path
            selectedPath = nil
            reload()
        }
    }

    func createProject(named name: String) -> String? {
        let trimmed = name.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty, !rootPath.isEmpty else { return nil }
        let url = URL(fileURLWithPath: rootPath).appendingPathComponent(trimmed)
        do {
            try FileManager.default.createDirectory(at: url, withIntermediateDirectories: false)
            reload()
            return url.standardizedFileURL.path
        } catch {
            NSAlert(error: error).runModal()
            return nil
        }
    }

    private func launch(_ p: Project, _ args: [String]) {
        Launcher.open(projectPath: p.path, args: args, terminal: terminal, extraFlags: extraFlags)
    }
    func newChat(_ p: Project) { launch(p, []) }
    func continueLast(_ p: Project) { launch(p, ["--continue"]) }
    func resume(_ p: Project, _ s: ChatSession) { launch(p, ["--resume", s.id]) }
    func pickResume(_ p: Project) { launch(p, ["--resume"]) }

    static func copy(_ s: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(s, forType: .string)
    }
    static func reveal(_ path: String) {
        NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: path)])
    }
    static let vscodeURL = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.microsoft.VSCode")
    static func openInVSCode(_ path: String) {
        guard let app = vscodeURL else { return }
        NSWorkspace.shared.open([URL(fileURLWithPath: path)], withApplicationAt: app, configuration: NSWorkspace.OpenConfiguration())
    }
}

// MARK: - Root view

enum DetailTab: String, CaseIterable, Identifiable {
    case chats, files
    var id: String { rawValue }
}

enum SortMode: String, CaseIterable, Identifiable {
    case recent = "Attività recente", name = "Nome"
    var id: String { rawValue }
}

struct ContentView: View {
    @EnvironmentObject var store: Store
    @State private var search = ""
    @AppStorage("sortMode") private var sort: SortMode = .recent

    private func sorted(_ list: [Project]) -> [Project] {
        list.sorted { a, b in
            switch sort {
            case .name: return a.name.localizedStandardCompare(b.name) == .orderedAscending
            case .recent: return (a.lastActivity ?? .distantPast) > (b.lastActivity ?? .distantPast)
            }
        }
    }

    var body: some View {
        Group {
            if store.rootPath.isEmpty {
                WelcomeView()
            } else {
                NavigationSplitView {
                    sidebar
                } detail: {
                    if let p = store.selected {
                        ProjectDetail(project: p).id(p.path)
                    } else {
                        ContentUnavailableView {
                            Label("Nessun progetto selezionato", systemImage: "sidebar.left")
                        } description: {
                            Text("Scegli un progetto dalla barra laterale per vedere le sue chat.")
                        }
                    }
                }
                .sheet(isPresented: $store.showNewProject) { NewProjectSheet() }
            }
        }
        .onAppear { store.reload() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in store.reload() }
    }

    private var sidebar: some View {
        let filtered = store.projects.filter { search.isEmpty || $0.name.localizedCaseInsensitiveContains(search) }
        let favs = sorted(filtered.filter { store.isFavorite($0) })
        let others = sorted(filtered.filter { !store.isFavorite($0) })
        return List(selection: $store.selectedPath) {
            if !favs.isEmpty {
                Section("Preferiti") { ForEach(favs) { row($0) } }
            }
            Section(favs.isEmpty ? "Progetti" : "Altri progetti") { ForEach(others) { row($0) } }
        }
        .listStyle(.sidebar)
        .searchable(text: $search, placement: .sidebar, prompt: "Cerca")
        .overlay {
            if filtered.isEmpty && !search.isEmpty {
                ContentUnavailableView.search(text: search)
            }
        }
        .navigationSplitViewColumnWidth(min: 220, ideal: 260, max: 360)
        .toolbar {
            ToolbarItem(placement: .automatic) {
                Menu {
                    Picker("Ordina per", selection: $sort) {
                        ForEach(SortMode.allCases) { Text($0.rawValue).tag($0) }
                    }
                    .pickerStyle(.inline)
                } label: {
                    Label("Ordina", systemImage: "line.3.horizontal.decrease")
                }
                .help("Ordina progetti")
            }
            ToolbarItem(placement: .automatic) {
                Button { store.showNewProject = true } label: {
                    Label("Nuovo progetto", systemImage: "folder.badge.plus")
                }
                .help("Nuovo progetto (⇧⌘N)")
            }
        }
    }

    private func row(_ p: Project) -> some View {
        ProjectRow(project: p)
            .tag(p.path)
            .contextMenu {
                Button("Nuova chat", systemImage: "plus.bubble") { store.newChat(p) }
                Button("Continua ultima chat", systemImage: "arrow.uturn.forward") { store.continueLast(p) }
                    .disabled(p.sessions.isEmpty)
                Divider()
                Button(store.isFavorite(p) ? "Rimuovi dai preferiti" : "Aggiungi ai preferiti",
                       systemImage: store.isFavorite(p) ? "star.slash" : "star") { store.toggleFavorite(p) }
                Button("Mostra nel Finder", systemImage: "folder") { Store.reveal(p.path) }
                Button("Copia percorso", systemImage: "doc.on.doc") { Store.copy(p.path) }
            }
    }
}

struct ProjectRow: View {
    let project: Project
    var body: some View {
        Label {
            VStack(alignment: .leading, spacing: 1) {
                Text(project.name).lineLimit(1)
                Text(project.lastActivity.map { $0.formatted(.relative(presentation: .named)) } ?? "Nessuna chat")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
        } icon: {
            Image(systemName: project.sessions.isEmpty ? "folder" : "folder.fill")
        }
        .badge(project.sessions.count)
        .padding(.vertical, 2)
    }
}

// MARK: - Detail

struct ProjectDetail: View {
    @EnvironmentObject var store: Store
    let project: Project
    @State private var showPath = false
    @State private var filter = ""

    private var sessions: [ChatSession] {
        filter.isEmpty ? project.sessions : project.sessions.filter {
            $0.title.localizedCaseInsensitiveContains(filter) || ($0.lastPrompt?.localizedCaseInsensitiveContains(filter) ?? false)
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 20) {
                header
                actions
            }
            .padding(.horizontal, 32)
            .padding(.top, 24)
            .padding(.bottom, 18)

            Divider()

            switch store.detailTab {
            case .chats:
                ScrollView {
                    sessionsSection
                        .padding(.horizontal, 32)
                        .padding(.vertical, 22)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            case .files:
                FileBrowser(rootPath: project.path)
            }
        }
        .navigationTitle(project.name)
        .toolbar(removing: .title)
        .toolbar {
            ToolbarItem(placement: .principal) {
                Picker("Vista", selection: $store.detailTab) {
                    Label("Chat", systemImage: "bubble.left.and.bubble.right").tag(DetailTab.chats)
                    Label("File", systemImage: "folder").tag(DetailTab.files)
                }
                .pickerStyle(.segmented)
                .labelStyle(.titleAndIcon)
                .frame(width: 200)
                .help("Passa tra chat (⌘1) e file (⌘2)")
            }
            ToolbarItem(placement: .primaryAction) {
                Button { store.reload() } label: {
                    Label("Aggiorna", systemImage: "arrow.clockwise")
                }
                .help("Aggiorna (⌘R)")
            }
        }
    }

    // Header: icon, name, meta, favorite, path info
    private var header: some View {
        HStack(alignment: .center, spacing: 16) {
            Image(systemName: "folder.fill")
                .font(.system(size: 26, weight: .medium))
                .foregroundStyle(.tint)
                .frame(width: 56, height: 56)
                .background(.tint.opacity(0.12), in: RoundedRectangle(cornerRadius: 14, style: .continuous))

            VStack(alignment: .leading, spacing: 4) {
                Text(project.name)
                    .font(.system(size: 26, weight: .bold))
                    .lineLimit(1)
                Text(meta)
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }

            Spacer(minLength: 12)

            HStack(spacing: 4) {
                Button {
                    withAnimation(.snappy) { store.toggleFavorite(project) }
                } label: {
                    Image(systemName: store.isFavorite(project) ? "star.fill" : "star")
                        .foregroundStyle(store.isFavorite(project) ? AnyShapeStyle(.yellow) : AnyShapeStyle(.secondary))
                        .contentTransition(.symbolEffect(.replace))
                        .frame(width: 28, height: 28)
                }
                .help(store.isFavorite(project) ? "Rimuovi dai preferiti" : "Aggiungi ai preferiti")
                .accessibilityLabel("Preferito")

                Button { showPath.toggle() } label: {
                    Image(systemName: "info.circle")
                        .foregroundStyle(.secondary)
                        .frame(width: 28, height: 28)
                }
                .help("Mostra percorso")
                .accessibilityLabel("Mostra percorso")
                .popover(isPresented: $showPath, arrowEdge: .bottom) {
                    PathPopover(path: project.path)
                }
            }
            .buttonStyle(.borderless)
            .font(.title3)
        }
    }

    private var meta: String {
        let n = project.sessions.count
        let chats = n == 0 ? "Nessuna chat" : (n == 1 ? "1 chat" : "\(n) chat")
        guard let d = project.lastActivity else { return chats }
        return "\(chats) · ultima attività \(d.formatted(.relative(presentation: .named)))"
    }

    // Primary actions
    private var actions: some View {
        HStack(spacing: 12) {
            Button { store.newChat(project) } label: {
                Label("Nuova chat", systemImage: "plus")
                    .padding(.horizontal, 6)
            }
            .buttonStyle(.glassProminent)
            .controlSize(.extraLarge)
            .help("Nuova chat (⌘N)")

            Button { store.continueLast(project) } label: {
                Label("Continua ultima", systemImage: "arrow.uturn.forward")
                    .padding(.horizontal, 6)
            }
            .buttonStyle(.glass)
            .controlSize(.extraLarge)
            .disabled(project.sessions.isEmpty)
            .help(project.sessions.first.map { "Riprende: \($0.title)" } ?? "Nessuna chat da continuare")

            Menu {
                Button("Scegli dal selettore di Claude", systemImage: "list.bullet") { store.pickResume(project) }
                Divider()
                Button("Mostra nel Finder", systemImage: "folder") { Store.reveal(project.path) }
                if Store.vscodeURL != nil {
                    Button("Apri in Visual Studio Code", systemImage: "chevron.left.forwardslash.chevron.right") {
                        Store.openInVSCode(project.path)
                    }
                }
                Button("Copia percorso", systemImage: "doc.on.doc") { Store.copy(project.path) }
            } label: {
                Image(systemName: "ellipsis")
                    .frame(height: 20)
            }
            .menuIndicator(.hidden)
            .buttonStyle(.glass)
            .controlSize(.extraLarge)
            .fixedSize()
            .help("Altre azioni")
            .accessibilityLabel("Altre azioni")
        }
    }

    // Sessions grouped by day
    @ViewBuilder private var sessionsSection: some View {
        if project.sessions.isEmpty {
            ContentUnavailableView {
                Label("Ancora nessuna chat", systemImage: "bubble.left.and.bubble.right")
            } description: {
                Text("Inizia la prima conversazione con Claude su questo progetto.")
            } actions: {
                Button("Nuova chat") { store.newChat(project) }
            }
            .frame(maxWidth: .infinity)
            .padding(.top, 24)
        } else {
            VStack(alignment: .leading, spacing: 14) {
                HStack {
                    Spacer()
                    if project.sessions.count > 4 {
                        TextField("Filtra chat", text: $filter)
                            .textFieldStyle(.roundedBorder)
                            .frame(maxWidth: 200)
                    }
                }

                if sessions.isEmpty {
                    Text("Nessuna chat corrisponde a “\(filter)”.")
                        .foregroundStyle(.secondary)
                        .padding(.vertical, 12)
                }

                ForEach(groups, id: \.0) { title, items in
                    VStack(alignment: .leading, spacing: 6) {
                        Text(title)
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.secondary)
                            .padding(.leading, 4)
                        VStack(spacing: 0) {
                            ForEach(Array(items.enumerated()), id: \.element.id) { i, s in
                                if i > 0 { Divider().padding(.leading, 52) }
                                SessionRow(session: s) { store.resume(project, s) }
                            }
                        }
                        .background(.background.secondary, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(.separator.opacity(0.6)))
                    }
                }
            }
        }
    }

    private var groups: [(String, [ChatSession])] {
        let cal = Calendar.current
        var order: [String] = []
        var dict: [String: [ChatSession]] = [:]
        for s in sessions {
            let key: String
            if cal.isDateInToday(s.modified) { key = "Oggi" }
            else if cal.isDateInYesterday(s.modified) { key = "Ieri" }
            else if let d = cal.dateComponents([.day], from: s.modified, to: .now).day, d < 7 { key = "Ultimi 7 giorni" }
            else if let d = cal.dateComponents([.day], from: s.modified, to: .now).day, d < 30 { key = "Ultimi 30 giorni" }
            else { key = s.modified.formatted(.dateTime.month(.wide).year()).capitalized }
            if dict[key] == nil { order.append(key) }
            dict[key, default: []].append(s)
        }
        return order.map { ($0, dict[$0]!) }
    }
}

struct PathPopover: View {
    let path: String
    @State private var copied = false

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Percorso")
                .font(.headline)
            Text(path)
                .font(.system(.callout, design: .monospaced))
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
                .padding(10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            HStack {
                Button {
                    Store.copy(path)
                    withAnimation(.snappy) { copied = true }
                    DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { withAnimation { copied = false } }
                } label: {
                    Label(copied ? "Copiato" : "Copia", systemImage: copied ? "checkmark" : "doc.on.doc")
                        .contentTransition(.symbolEffect(.replace))
                }
                Button("Mostra nel Finder", systemImage: "folder") { Store.reveal(path) }
                Spacer()
            }
            .controlSize(.regular)
        }
        .padding(16)
        .frame(width: 380)
    }
}

struct SessionRow: View {
    let session: ChatSession
    let onResume: () -> Void
    @State private var hover = false

    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            Image(systemName: "bubble.left.and.text.bubble.right")
                .font(.system(size: 15))
                .foregroundStyle(.tint)
                .frame(width: 28, height: 28)
                .background(.tint.opacity(0.1), in: Circle())

            VStack(alignment: .leading, spacing: 2) {
                Text(session.title)
                    .font(.body.weight(.medium))
                    .lineLimit(1)
                if let lp = session.lastPrompt, lp != session.title {
                    Text(lp)
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }

            Spacer(minLength: 12)

            Text(session.modified.formatted(Calendar.current.isDateInToday(session.modified)
                                            ? .dateTime.hour().minute()
                                            : .dateTime.day().month(.abbreviated)))
                .font(.callout)
                .foregroundStyle(.secondary)
                .monospacedDigit()

            Button(action: onResume) {
                Label("Riprendi", systemImage: "arrow.uturn.forward")
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .opacity(hover ? 1 : 0.0)
            .accessibilityHidden(!hover)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .background(hover ? Color.primary.opacity(0.05) : .clear)
        .contentShape(Rectangle())
        .onHover { h in withAnimation(.easeOut(duration: 0.15)) { hover = h } }
        .onTapGesture(count: 2, perform: onResume)
        .help("Doppio clic per riprendere la chat")
        .accessibilityElement(children: .combine)
        .accessibilityAction(named: "Riprendi", onResume)
        .contextMenu {
            Button("Riprendi chat", systemImage: "arrow.uturn.forward", action: onResume)
            Button("Copia ID sessione", systemImage: "number") { Store.copy(session.id) }
        }
    }
}

// MARK: - Sheets & onboarding

struct NewProjectSheet: View {
    @EnvironmentObject var store: Store
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var openChat = true

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 12) {
                Image(systemName: "folder.badge.plus")
                    .font(.system(size: 22))
                    .foregroundStyle(.tint)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Nuovo progetto").font(.headline)
                    Text("Verrà creata una cartella in \(URL(fileURLWithPath: store.rootPath).lastPathComponent).")
                        .font(.callout).foregroundStyle(.secondary)
                }
            }
            TextField("Nome del progetto", text: $name)
                .textFieldStyle(.roundedBorder)
                .onSubmit(create)
            Toggle("Avvia subito una chat con Claude", isOn: $openChat)
            HStack {
                Spacer()
                Button("Annulla", role: .cancel) { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button("Crea", action: create)
                    .buttonStyle(.borderedProminent)
                    .keyboardShortcut(.defaultAction)
                    .disabled(name.trimmingCharacters(in: .whitespaces).isEmpty)
            }
        }
        .padding(20)
        .frame(width: 400)
    }

    private func create() {
        guard let path = store.createProject(named: name) else { return }
        if openChat {
            Launcher.open(projectPath: path, args: [], terminal: store.terminal, extraFlags: store.extraFlags)
        }
        store.selectedPath = path
        dismiss()
    }
}

struct WelcomeView: View {
    @EnvironmentObject var store: Store
    var body: some View {
        ContentUnavailableView {
            Label("Benvenuto in Claude Projects", systemImage: "folder.badge.plus")
        } description: {
            Text("Scegli la cartella che contiene i tuoi progetti.\nOgni sottocartella diventerà un progetto.")
        } actions: {
            Button("Scegli cartella…") { store.chooseRoot() }
                .buttonStyle(.glassProminent)
                .controlSize(.large)
        }
    }
}

struct SettingsView: View {
    @EnvironmentObject var store: Store
    var body: some View {
        Form {
            Section("Progetti") {
                LabeledContent("Cartella") {
                    HStack(spacing: 8) {
                        Text(store.rootPath.isEmpty ? "Nessuna" : (store.rootPath as NSString).abbreviatingWithTildeInPath)
                            .lineLimit(1).truncationMode(.middle)
                            .foregroundStyle(.secondary)
                        Button("Cambia…") { store.chooseRoot() }
                    }
                }
            }
            Section("Claude") {
                Picker("Apri in", selection: $store.terminalRaw) {
                    ForEach(TerminalApp.allCases) { Text($0.rawValue).tag($0.rawValue) }
                }
                TextField("Opzioni extra", text: $store.extraFlags, prompt: Text("es. --model opus"))
                LabeledContent("Eseguibile") {
                    Text((Launcher.claudeBinary as NSString).abbreviatingWithTildeInPath)
                        .font(.callout.monospaced())
                        .foregroundStyle(.secondary)
                        .textSelection(.enabled)
                }
            }
        }
        .formStyle(.grouped)
        .frame(width: 460)
        .fixedSize(horizontal: false, vertical: true)
    }
}

// MARK: - App

@main
struct ClaudeProjectsApp: App {
    @StateObject private var store = Store()

    var body: some Scene {
        Window("Claude Projects", id: "main") {
            ContentView()
                .environmentObject(store)
                .frame(minWidth: 760, minHeight: 480)
        }
        .defaultSize(width: 1040, height: 680)
        .commands {
            SidebarCommands()
            CommandGroup(replacing: .newItem) {
                Button("Nuova chat") { store.selected.map(store.newChat) }
                    .keyboardShortcut("n")
                    .disabled(store.selected == nil)
                Button("Continua ultima chat") { store.selected.map(store.continueLast) }
                    .keyboardShortcut(.return)
                    .disabled(store.selected?.sessions.isEmpty ?? true)
                Divider()
                Button("Nuovo progetto…") { store.showNewProject = true }
                    .keyboardShortcut("n", modifiers: [.command, .shift])
                    .disabled(store.rootPath.isEmpty)
            }
            CommandGroup(after: .sidebar) {
                Picker("Vista", selection: $store.detailTab) {
                    Text("Chat").tag(DetailTab.chats).keyboardShortcut("1")
                    Text("File").tag(DetailTab.files).keyboardShortcut("2")
                }
                .pickerStyle(.inline)
                Divider()
                Button("Aggiorna") { store.reload() }
                    .keyboardShortcut("r")
                Divider()
            }
            CommandMenu("Progetto") {
                Button("Mostra percorso nel Finder") { store.selected.map { Store.reveal($0.path) } }
                    .keyboardShortcut("r", modifiers: [.command, .shift])
                    .disabled(store.selected == nil)
                Button("Copia percorso") { store.selected.map { Store.copy($0.path) } }
                    .keyboardShortcut("c", modifiers: [.command, .option])
                    .disabled(store.selected == nil)
                Divider()
                Button(store.selected.map { store.isFavorite($0) ? "Rimuovi dai preferiti" : "Aggiungi ai preferiti" } ?? "Aggiungi ai preferiti") {
                    store.selected.map(store.toggleFavorite)
                }
                .keyboardShortcut("d")
                .disabled(store.selected == nil)
            }
        }

        Settings { SettingsView().environmentObject(store) }

        MenuBarExtra("Claude Projects", systemImage: "terminal") {
            MenuBarContent().environmentObject(store)
        }
    }
}

struct MenuBarContent: View {
    @EnvironmentObject var store: Store
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        let recent = store.projects
            .sorted { ($0.lastActivity ?? .distantPast) > ($1.lastActivity ?? .distantPast) }
            .prefix(10)
        Section("Progetti recenti") {
            ForEach(Array(recent)) { p in
                Menu(p.name) {
                    Button("Nuova chat") { store.newChat(p) }
                    Button("Continua ultima chat") { store.continueLast(p) }.disabled(p.sessions.isEmpty)
                    if !p.sessions.isEmpty {
                        Divider()
                        ForEach(p.sessions.prefix(8)) { s in
                            Button(String(s.title.prefix(60))) { store.resume(p, s) }
                        }
                    }
                }
            }
        }
        Divider()
        Button("Apri Claude Projects") {
            openWindow(id: "main")
            NSApp.activate()
        }
        Button("Aggiorna") { store.reload() }
        Divider()
        Button("Esci") { NSApp.terminate(nil) }.keyboardShortcut("q")
    }
}
