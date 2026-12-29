import SwiftUI

/// The pages of the settings, in the order of the sidebar. The last one opened is remembered.
enum SettingsPage: String, CaseIterable, Identifiable {
    case projects, claude, chat, shortcuts, limits, updates

    static let key = "settingsPage"
    var id: Self { self }

    var title: String {
        switch self {
        case .projects: "Progetti"
        case .claude: "Claude"
        case .chat: "Chat"
        case .shortcuts: "Scorciatoie"
        case .limits: "Limiti"
        case .updates: "Aggiornamenti"
        }
    }

    var symbol: String {
        switch self {
        case .projects: "folder"
        case .claude: "terminal"
        case .chat: "bubble.left.and.bubble.right"
        case .shortcuts: "keyboard"
        case .limits: "gauge.with.dots.needle.50percent"
        case .updates: "arrow.triangle.2.circlepath"
        }
    }

    /// The settings show this page, now if they are open or the next time they open.
    func select() { UserDefaults.standard.set(rawValue, forKey: Self.key) }
}

struct SettingsView: View {
    @EnvironmentObject var store: Store
    @EnvironmentObject var updater: Updater
    @AppStorage(SettingsPage.key) private var page: SettingsPage = .projects
    @AppStorage(ChatListStyle.key) private var listStyle: ChatListStyle = .popover
    @AppStorage(Notifier.enabledKey) private var notifies = true
    @AppStorage(ClawdSettings.isShownKey) private var showsClawd = true
    @AppStorage(FileBrowser.showHiddenKey) private var showsHidden = false
    @State private var notificationsDenied = false
    @State private var binary: String?

    var body: some View {
        NavigationSplitView {
            List(SettingsPage.allCases, selection: Binding(get: { page }, set: { if let new = $0 { page = new } })) { page in
                Label(page.title, systemImage: page.symbol)
            }
            .navigationSplitViewColumnWidth(190)
            .toolbar(removing: .sidebarToggle)
        } detail: {
            Form { content }
                .formStyle(.grouped)
                .navigationTitle(page.title)
        }
        .frame(width: 700, height: 460)
        .task {
            binary = await store.chats.installation()?.binary
            notificationsDenied = await store.notifier.isDenied()
        }
    }

    @ViewBuilder private var content: some View {
        switch page {
        case .projects: projects
        case .claude: claude
        case .chat: chat
        case .shortcuts: ShortcutSettings(store: store)
        case .limits: Section("Ore attive") { ActiveHoursSettings(limits: store.limits) }
        case .updates: updates
        }
    }

    @ViewBuilder private var projects: some View {
        Section("Cartelle base") {
            ForEach(store.roots, id: \.self) { root in
                LabeledContent {
                    Button("Rimuovi") { store.removeRoot(root) }
                        .help("Smette di mostrarla: i file non vengono toccati")
                        .accessibilityLabel("Rimuovi \(root)")
                } label: {
                    Label((root as NSString).abbreviatingWithTildeInPath, systemImage: "folder")
                        .lineLimit(1).truncationMode(.middle)
                        .help(root)
                }
            }
            Button("Aggiungi cartella…") { store.addRoots() }
        }
        Section("Barra laterale") {
            Toggle("Mostra i progetti in un elenco unico", isOn: $store.flatSidebar)
            note("Senza livelli. Le cartelle che contengono progetti compaiono solo se hanno già delle chat o sono tra i preferiti.")
        }
        Section("File") {
            Toggle("Mostra i file nascosti", isOn: $showsHidden)
        }
    }

    private var claude: some View {
        Section {
            Picker("Apri in", selection: $store.terminalRaw) {
                if store.terminal == nil { Text("Chiedi alla prima chat").tag(store.terminalRaw) }
                ForEach(TerminalApp.allCases) { Text($0.label).tag($0.rawValue) }
            }
            TextField("Opzioni extra", text: $store.extraFlags, prompt: Text("es. --model opus"))
            LabeledContent("Eseguibile") {
                Text(((binary ?? Launcher.claudeBinary) as NSString).abbreviatingWithTildeInPath)
                    .font(.callout.monospaced())
                    .foregroundStyle(.secondary)
                    .textSelection(.enabled)
            }
        }
    }

    @ViewBuilder private var chat: some View {
        Section("Chat nell'app") {
            Picker("L'elenco delle chat si apre in", selection: $listStyle) {
                ForEach(ChatListStyle.allCases) { Text($0.label).tag($0) }
            }
            Toggle("Avvisami quando Claude finisce o aspetta una risposta", isOn: $notifies)
                .onChange(of: notifies) { if notifies { store.notifier.requestPermission() } }
            if notifies && notificationsDenied {
                note("macOS blocca le notifiche di questa app. Riattivale in Impostazioni di Sistema → Notifiche.")
            }
        }
        Section("Clawd") {
            Toggle("Mostra Clawd sopra il campo dei messaggi", isOn: $showsClawd)
            note("Recita quello che Claude sta facendo. Con un clic destro su di lui si apre il guardaroba.")
        }
    }

    private var updates: some View {
        Section {
            LabeledContent("Versione \(Updater.installedVersion)") {
                Button("Cerca aggiornamenti…") { updater.checkNow() }
                    .disabled(updater.isChecking || updater.state == .installing)
            }
        }
    }

    private func note(_ text: String) -> some View {
        Text(text).font(.callout).foregroundStyle(.secondary)
    }
}
