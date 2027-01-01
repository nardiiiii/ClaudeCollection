import SwiftUI

/// A conversation of a Mac, followed while it is in front.
struct ChatView: View {
    let session: MacSession
    let view: RemoteView
    /// What was on screen, until the same conversation arrives again: coming back to it must not empty it.
    @State private var kept: RemoteChat?

    private var current: RemoteChat? { session.view == view ? session.chat : nil }
    private var chat: RemoteChat? { current?.isLoaded == true ? current : kept ?? current }
    private var project: String { session.overview?.projects[view.project]?.name ?? "" }
    private var title: String { chat?.fields.title ?? "Chat" }

    var body: some View {
        Group {
            if let reason = session.goneReason, session.view == view {
                ContentUnavailableView {
                    Label("Contenuto non disponibile", systemImage: "exclamationmark.triangle")
                } description: { Text(reason) } actions: {
                    Button("Riprova") { session.reload() }.buttonStyle(.bordered)
                }
            } else if let chat, chat.isLoaded {
                ConversationList(chat: chat, canShowOlder: session.canShowOlder) { session.showOlder() }
            } else if session.isLinked || session.state == .opening {
                ProgressView("Apertura della chat…").frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                Color.clear // the bar above says why
            }
        }
        .safeAreaInset(edge: .top, spacing: 0) { LinkBar(session: session) }
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { ToolbarItem(placement: .principal) { heading } }
        .environment(\.macSession, session)
        .environment(\.projectID, view.project)
        .environment(\.openURL, OpenURLAction { url in
            // Claude writes the links: nothing but pages and mail may leave the app.
            ["http", "https", "mailto"].contains(url.scheme?.lowercased() ?? "") ? .systemAction : .discarded
        })
        .onChange(of: current?.isLoaded, initial: true) { if current?.isLoaded == true { kept = current } }
    }

    private var heading: some View {
        VStack(spacing: 1) {
            Text(title).font(.headline).lineLimit(1)
            Text([project, session.name, status].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · "))
                .font(.caption).foregroundStyle(.secondary).lineLimit(1)
        }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
    }

    private var status: String? {
        guard session.isLinked, let fields = chat?.fields else { return nil }
        if fields.isInTerminal { return "Nel terminale del Mac" }
        if fields.isInterrupting { return "Interruzione…" }
        return switch fields.status {
        case "waiting": "Aspetta una tua risposta"
        case "working": "Al lavoro"
        case "failed": "Errore"
        default: nil
        }
    }
}

/// How the link is when it is not good, and how old is what is on screen. Nothing while all is well.
struct LinkBar: View {
    let session: MacSession

    var body: some View {
        if let text {
            HStack(spacing: 8) {
                if isTrying { ProgressView().controlSize(.small) } else { Image(systemName: "exclamationmark.triangle").accessibilityHidden(true) }
                Text(text).frame(maxWidth: .infinity, alignment: .leading)
                if case .notFound = session.state { Button("Riprova") { session.retry() }.buttonStyle(.bordered) }
            }
            .font(.footnote)
            .padding(.horizontal, 16)
            .padding(.vertical, 8)
            .background(.bar)
        }
    }

    private var isTrying: Bool { [.opening, .searching, .reconnecting].contains(session.state) }

    private var text: String? {
        let age = session.lastData.map { " Dati delle \($0.formatted(date: .omitted, time: .shortened))." } ?? ""
        return switch session.state {
        case .linked, .opening: nil
        case .reconnecting: "Riconnessione…" + age
        case .searching: "Cerco \(session.name)…" + age
        case .notFound: "\(session.name) non si trova." + age
        case .revoked: "Il collegamento è stato tolto dal Mac."
        case .incompatible(let isAppOld): isAppOld ? "Aggiorna l'app per usare questo Mac." : "Aggiorna ClaudeCollection sul Mac."
        }
    }
}
