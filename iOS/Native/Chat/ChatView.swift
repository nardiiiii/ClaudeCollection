import SwiftUI

/// A conversation of a Mac, followed while it is in front.
struct ChatView: View {
    let session: MacSession
    let view: RemoteView
    /// What was on screen, until the same conversation arrives again: coming back to it must not empty it.
    @State private var kept: RemoteChat?
    @State private var isAnswering = false
    @State private var isRenaming = false
    @State private var sent = 0
    @Environment(AppModel.self) private var model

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
                ConversationList(chat: chat, canShowOlder: session.canShowOlder, sent: sent) { session.showOlder() }
            } else if session.isLinked || session.state == .opening {
                ProgressView("Apertura della chat…").frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                Color.clear // the bar above says why
            }
        }
        .safeAreaInset(edge: .top, spacing: 0) { LinkBar(session: session) }
        .safeAreaInset(edge: .bottom, spacing: 0) { if session.goneReason == nil || session.view != view { controls } }
        .sheet(isPresented: $isAnswering) { RequestSheet(session: session, place: view, chatTitle: title, requests: chat?.fields.pending ?? []) }
        .renamesChat(isPresented: $isRenaming, session: session, project: view.project, chat: id, title: title)
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .principal) { heading }
            ToolbarItem(placement: .primaryAction) {
                Button("Rinomina", systemImage: "pencil") { isRenaming = true }.disabled(!session.canWrite || !session.isLinked || chat?.isLoaded != true)
            }
        }
        .environment(\.chatPlace, view)
        .environment(\.macSession, session)
        .environment(\.projectID, view.project)
        .environment(\.openURL, OpenURLAction { url in
            // Claude writes the links: nothing but pages and mail may leave the app.
            ["http", "https", "mailto"].contains(url.scheme?.lowercased() ?? "") ? .systemAction : .discarded
        })
        .onChange(of: current?.isLoaded, initial: true) { if current?.isLoaded == true { kept = current } }
    }

    private var id: String { if case .chat(_, let id) = view { id } else { "" } }

    /// Under the conversation and outside it.
    private var controls: some View {
        let writer = model.writer(session, view), fields = chat?.isLoaded == true ? chat?.fields : nil
        // Like the bars of the system these stop growing, or they would hide the conversation. What is asked is whole in its sheet.
        let most = DynamicTypeSize.accessibility2
        return ChatControls {
            if let fields {
                JobStrip(jobs: fields.jobs) { job in
                    let item = job.id
                    model.path.append(Place(mac: session.id, view: job.isAgent ? .agent(project: view.project, chat: id, item: item) : .shell(project: view.project, chat: id, item: item)))
                }
                .dynamicTypeSize(...most)
                if let request = fields.pending.first {
                    RequestBar(request: request, others: fields.pending.count - 1) { isAnswering = true }.dynamicTypeSize(...most)
                }
            }
            ComposerView(writer: writer, fields: fields)
            if let fields { ChatOptions(session: session, project: view.project, chat: id, fields: fields).dynamicTypeSize(...most) }
        }
        .onChange(of: writer.isSending) { if !writer.isSending, writer.text.isEmpty { sent += 1 } }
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

/// What stands at the bottom of a chat.
private struct ChatControls<Content: View>: View {
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 8) { content }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .frame(maxWidth: 900)
            .frame(maxWidth: .infinity)
            .background(.bar)
    }
}

/// A chat that will exist on the Mac only with its first message.
struct NewChatView: View {
    let session: MacSession
    let view: RemoteView
    @Environment(AppModel.self) private var model

    private var project: String { session.overview?.projects[view.project]?.name ?? "" }

    var body: some View {
        ScrollView {
            ContentUnavailableView("Nuova chat", systemImage: "bubble.left.and.text.bubble.right",
                                   description: Text("Scrivi il primo messaggio: Claude lavorerà in \(project), su \(session.name)."))
                .padding(.top, 40)
        }
        .scrollBounceBehavior(.basedOnSize)
        .scrollDismissesKeyboard(.interactively)
        .safeAreaInset(edge: .top, spacing: 0) { LinkBar(session: session) }
        .safeAreaInset(edge: .bottom, spacing: 0) { ChatControls { ComposerView(writer: model.writer(session, view), fields: nil) } }
        .navigationTitle("Nuova chat")
        .navigationSubtitle([project, session.name].filter { !$0.isEmpty }.joined(separator: " · "))
        .navigationBarTitleDisplayMode(.inline)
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
