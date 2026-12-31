import SwiftUI

/// Claude Code's `remote-control` server for one project: the Claude app on a phone can then open chats in that folder.
@MainActor
final class RemoteControl: ObservableObject {
    struct Session {
        let terminal: ClaudeTerminal
        /// Kept until the server ends: the Mac must not fall asleep on its own meanwhile.
        let activity: NSObjectProtocol
        var hasEnded = false
    }

    @Published private(set) var sessions: [String: Session] = [:]
    @Published private(set) var starting: Set<String> = []
    @Published private(set) var claudeMissing = false

    func isActive(_ path: String) -> Bool { sessions[path].map { !$0.hasEnded } ?? false }

    func start(_ project: Project, chats: ChatManager) async {
        let path = project.path
        guard !isActive(path), starting.insert(path).inserted else { return }
        defer { starting.remove(path) }
        let installation = await chats.installation()
        claudeMissing = installation == nil
        guard let installation else { return }
        let activity = ProcessInfo.processInfo.beginActivity(options: .idleSystemSleepDisabled, reason: "Progetto raggiungibile da iPhone")
        // A real terminal, because Claude Code asks there whether to trust the folder and to enable the feature.
        let terminal = ClaudeTerminal(installation: installation, arguments: ["remote-control", "--name", project.name], directory: path,
                                      onChange: {}, onExit: { [weak self] in self?.ended(path, activity) })
        sessions[path] = Session(terminal: terminal, activity: activity)
    }

    func stop(_ path: String) {
        guard let session = sessions.removeValue(forKey: path) else { return }
        ProcessInfo.processInfo.endActivity(session.activity)
        if !session.hasEnded { session.terminal.terminate() }
    }

    func stopAll() { sessions.keys.forEach(stop) }

    /// The terminal stays, to show why the server ended.
    private func ended(_ path: String, _ activity: NSObjectProtocol) {
        guard let session = sessions[path], session.activity === activity, !session.hasEnded else { return }
        ProcessInfo.processInfo.endActivity(activity)
        sessions[path]?.hasEnded = true
    }
}

struct RemoteControlSheet: View {
    @EnvironmentObject var remote: RemoteControl
    @EnvironmentObject var chats: ChatManager
    @Environment(\.dismiss) private var dismiss
    let project: Project

    private var session: RemoteControl.Session? { remote.sessions[project.path] }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Raggiungibile da iPhone").font(.title2.bold())
            if let session { running(session) } else { explanation }
            buttons
        }
        .padding(20)
        .frame(width: session == nil ? 480 : 760)
    }

    private var explanation: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Dall'app Claude sull'iPhone potrai aprire chat in “\(project.name)” e farle lavorare su questo Mac.")
            Label("Chi accede al tuo account Claude può comandare Claude in questa cartella.", systemImage: "lock")
            Label("Le conversazioni sono conservate anche sui server di Anthropic.", systemImage: "cloud")
            Label("ClaudeCollection resta aperta e il Mac acceso, connesso e con il coperchio aperto.", systemImage: "powerplug")
            if remote.claudeMissing {
                Label("Claude Code non è stato trovato.", systemImage: "exclamationmark.triangle").foregroundStyle(.red)
            }
        }
        .fixedSize(horizontal: false, vertical: true)
    }

    private func running(_ session: RemoteControl.Session) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(session.hasEnded
                 ? "Il collegamento è terminato. Il motivo è di solito nelle ultime righe qui sotto."
                 : "Rispondi alle eventuali domande qui sotto, poi premi la barra spaziatrice per il codice QR e inquadralo con l'iPhone.")
                .foregroundStyle(session.hasEnded ? .red : .secondary)
                .fixedSize(horizontal: false, vertical: true)
            EmbeddedTerminalView(terminal: session.terminal)
                .frame(height: 480)
        }
    }

    private var buttons: some View {
        HStack {
            if let session {
                Button(session.hasEnded ? "Rimuovi" : "Disattiva", role: .destructive) { remote.stop(project.path) }
                Spacer()
                if session.hasEnded {
                    Button("Riprova") {
                        remote.stop(project.path)
                        start()
                    }
                }
                // No default key: Return belongs to the terminal.
                Button(session.hasEnded ? "Chiudi" : "Nascondi") { dismiss() }
            } else {
                Spacer()
                Button("Annulla", role: .cancel) { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Attiva", action: start)
                    .keyboardShortcut(.defaultAction)
                    .disabled(remote.starting.contains(project.path))
            }
        }
    }

    private func start() { Task { await remote.start(project, chats: chats) } }
}
