import SwiftUI

/// One row of the list of Macs: a Mac, what it shows while it is not linked, a favourite, a folder or an open chat.
struct ListRow: View {
    let row: MacRow
    var isSearching = false

    @Environment(AppModel.self) private var model
    @Environment(\.dynamicTypeSize) private var textSize
    @ScaledMetric(relativeTo: .body) private var step: CGFloat = 14
    /// The same for every symbol, so that the names line up.
    @ScaledMetric(relativeTo: .body) private var symbolWidth: CGFloat = 26
    /// Of the arrow that opens a folder, or of the space in its place.
    private static let disclosureWidth: CGFloat = 28
    @State private var showsHelp = false
    @State private var showsLimits = false
    @State private var renaming = false
    @State private var newName = ""
    @State private var confirmingUnlink = false

    private var session: MacSession { row.session }
    /// One line at the largest sizes would show only the beginning of a name.
    private var lines: Int { textSize.isAccessibilitySize ? 3 : 1 }

    var body: some View {
        Group {
            switch row.kind {
            case .mac(let isOpen):
                macLine(isOpen: isOpen)
            case .status:
                statusLine
            case .favorite(let project):
                projectLine(project.name, project: project, symbol: "star.fill", isFavorite: true)
            case .folder(let name, let project, let isOpen, let hasContent):
                HStack(spacing: 0) {
                    if hasContent {
                        disclosure(name, isOpen: isOpen)
                    } else {
                        Color.clear.frame(width: Self.disclosureWidth, height: 1).accessibilityHidden(true)
                    }
                    projectLine(name, project: project, symbol: folderSymbol(project), isFavorite: false)
                }
            case .chat(let chat, _):
                chatLine(chat).padding(.leading, Self.disclosureWidth) // under the name of its folder
            case .limits(let limits):
                limitsLine(limits)
            }
        }
        // What is in a Mac starts at the same edge as the Mac: only the folders inside others go further in.
        .padding(.leading, CGFloat(min(max(row.depth - 1, 0), 6)) * step)
        .padding(.vertical, 2) // for names on more lines
        .frame(minHeight: 44)
        // On a narrow screen the list has a margin of its own. Beside the content the highlight needs some room around the row.
        .listRowInsets(EdgeInsets(top: 0, leading: model.isCompact ? 0 : 10, bottom: 0, trailing: model.isCompact ? 0 : 10))
        .listRowSeparator(.hidden)
        .listRowBackground(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(isFront ? Color.accentColor.opacity(0.14) : Color.clear))
        .sheet(isPresented: $showsLimits) { LimitsView(session: session) }
        .sheet(isPresented: $showsHelp) { MacHelpView(session: session) }
        .alert("Rinomina", isPresented: $renaming) {
            TextField("Nome", text: $newName)
            Button("Annulla", role: .cancel) {}
            Button("Salva") { model.list.rename(session, to: newName) }
        } message: {
            Text("Lascia vuoto per usare il nome del Mac.")
        }
        .confirmationDialog("Scollegare \(session.name)?", isPresented: $confirmingUnlink, titleVisibility: .visible) {
            Button("Scollega", role: .destructive) { model.unlink(session) }
        } message: {
            Text("Dal telefono si cancellano la chiave e ciò che lo riguarda. Gli altri Mac restano collegati. Per ricollegarlo servirà un nuovo codice.")
        }
    }

    // MARK: Rows

    private func macLine(isOpen: Bool) -> some View {
        Button {
            if !isSearching { model.list.toggle(row) }
        } label: {
            HStack(spacing: 10) {
                Image(systemName: "desktopcomputer").foregroundStyle(.tint).frame(width: symbolWidth).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 0) {
                    Text(session.name).font(.headline)
                    if let caption = macCaption {
                        Text(caption).font(.caption).foregroundStyle(.secondary)
                    }
                }
                Spacer(minLength: 8)
                ActivitySign(activity: session.overview?.activity)
                if let kind = attention {
                    Circle()
                        .fill(kind == .needsAnswer ? Color.orange : Color.accentColor)
                        .frame(width: 8, height: 8)
                        .accessibilityLabel(kind.label)
                }
                if !isSearching {
                    Image(systemName: "chevron.right")
                        .font(.caption.bold())
                        .foregroundStyle(.tertiary)
                        .rotationEffect(.degrees(isOpen ? 90 : 0))
                        .animation(.calm(.snappy), value: isOpen)
                        .accessibilityHidden(true)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityValue(isSearching ? "" : (isOpen ? "Espanso" : "Compresso"))
        .contextMenu {
            if !isSearching { macMenu }
        }
    }

    @ViewBuilder private var statusLine: some View {
        switch session.state {
        case .opening, .reconnecting: progress("Collegamento…")
        case .searching: progress("Cerco il Mac…")
        case .linked: progress("Lettura dei progetti…")
        case .notFound(let reason):
            VStack(alignment: .leading, spacing: 8) {
                Text(notFoundTitle(reason)).foregroundStyle(.secondary)
                HStack {
                    Button("Riprova") { session.retry() }
                    Button("Aiuto") { showsHelp = true }
                }
                .buttonStyle(.bordered)
            }
        case .revoked:
            Text("Il collegamento è stato tolto dal Mac. Inquadra un nuovo codice.").foregroundStyle(.secondary)
        case .incompatible(let isAppOld):
            Text(isAppOld
                 ? "Questa versione dell'app è troppo vecchia per il Mac: aggiornala."
                 : "ClaudeCollection sul Mac è troppo vecchia per questa app: aggiornala.")
                .foregroundStyle(.secondary)
        }
    }

    /// A favourite, or a folder with a project; a folder without one only opens and closes.
    private func projectLine(_ name: String, project: RemoteOverview.Project?, symbol: String, isFavorite: Bool) -> some View {
        Button {
            if let place { model.open(place) } else { model.list.toggle(row) }
        } label: {
            HStack(spacing: 10) {
                Image(systemName: symbol).foregroundStyle(.tint).frame(width: symbolWidth).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 0) {
                    Text(name).lineLimit(lines)
                    if let caption = caption(project, isFavorite: isFavorite) {
                        Text(caption).font(.caption).foregroundStyle(.secondary).lineLimit(lines)
                    }
                }
                Spacer(minLength: 8)
                ActivitySign(activity: project?.activity)
                if let count = project?.chats, count > 0 {
                    Text(count.formatted())
                        .font(.caption.bold())
                        .padding(.horizontal, 8)
                        .padding(.vertical, 2)
                        .background(.quaternary, in: .capsule)
                        .accessibilityLabel("\(count) chat")
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .contextMenu { if let project { ProjectMenu(session: session, project: project) } }
    }

    private func chatLine(_ chat: RemoteOverview.OpenChat) -> some View {
        Button {
            if let place { model.open(place) }
        } label: {
            HStack(spacing: 8) {
                Image(systemName: "bubble.left").foregroundStyle(.secondary).accessibilityHidden(true)
                Text(chat.title).lineLimit(lines)
                Spacer(minLength: 8)
                if let kind = chat.attention?.kind {
                    Image(systemName: kind.symbol).foregroundStyle(kind.tint).accessibilityLabel(kind.label)
                } else {
                    ActivitySign(activity: chat.activity)
                }
            }
            .font(.subheadline)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    /// The limit to worry about; all of them are one tap away.
    private func limitsLine(_ limits: RemoteLimits) -> some View {
        Button { showsLimits = true } label: {
            HStack(spacing: 10) {
                Image(systemName: "gauge.with.dots.needle.50percent").foregroundStyle(.secondary).frame(width: symbolWidth).accessibilityHidden(true)
                LimitsSummary(limits: limits)
                Spacer(minLength: 0)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityHint("Mostra i limiti di Claude")
    }

    private func disclosure(_ name: String, isOpen: Bool) -> some View {
        Button {
            model.list.toggle(row)
        } label: {
            Image(systemName: "chevron.right")
                .font(.caption.bold())
                .rotationEffect(.degrees(isOpen ? 90 : 0))
                .animation(.calm(.snappy), value: isOpen)
                .frame(width: Self.disclosureWidth, height: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(isOpen ? "Comprimi \(name)" : "Espandi \(name)")
    }

    private func progress(_ text: String) -> some View {
        HStack(spacing: 8) {
            ProgressView()
            Text(text).foregroundStyle(.secondary)
        }
    }

    @ViewBuilder private var macMenu: some View {
        if session.canChangeProjects {
            Button("Nuovo progetto…", systemImage: "folder.badge.plus") { model.desk.creation = .init(session: session, folder: nil) }
        }
        Button("Rinomina", systemImage: "pencil") {
            newName = session.name
            renaming = true
        }
        if let index, index > 0 {
            Button("Sposta su", systemImage: "arrow.up") { model.list.move(session, to: index - 1) }
        }
        if let index, index < model.list.sessions.count - 1 {
            Button("Sposta giù", systemImage: "arrow.down") { model.list.move(session, to: index + 1) }
        }
        if !session.isLinked {
            Button("Aiuto per il collegamento", systemImage: "questionmark.circle") { showsHelp = true }
        }
        Button("Scollega", systemImage: "xmark.circle", role: .destructive) { confirmingUnlink = true }
    }

    // MARK: Values

    /// Where a row leads, if it is a project or a chat.
    private var place: Place? {
        switch row.kind {
        case .favorite(let project): Place(mac: session.id, view: .project(project.id))
        case .folder(_, let project?, _, _): Place(mac: session.id, view: .project(project.id))
        case .chat(let chat, _): Place(mac: session.id, view: .chat(project: chat.project, id: chat.id))
        default: nil
        }
    }

    /// Highlighted when it is the view in front.
    private var isFront: Bool {
        guard let mine = place, let front = model.front, mine.mac == front.mac else { return false }
        // A project stays highlighted on its files and on its history too.
        return mine.view == front.view || mine.view.isSide && front.view.isSide && mine.view.project == front.view.project
    }

    private var index: Int? { model.list.sessions.firstIndex { $0.id == session.id } }

    private var macCaption: String? {
        switch session.state {
        case .opening, .reconnecting: "Collegamento…"
        case .searching: "Cerco il Mac…"
        case .notFound: "Non trovato"
        case .revoked: "Non più collegato"
        case .incompatible(let isAppOld): isAppOld ? "Aggiorna l'app" : "Aggiorna il Mac"
        case .linked: nil
        }
    }

    /// The most urgent attention among the open chats of this Mac.
    private var attention: RemoteOverview.Attention.Kind? {
        let kinds = session.overview?.openChats.compactMap { $0.attention?.kind } ?? []
        let order: [RemoteOverview.Attention.Kind] = [.needsAnswer, .failed, .finished]
        return order.first { kinds.contains($0) }
    }

    private func notFoundTitle(_ reason: NotFoundReason) -> String {
        switch reason {
        case .offline: "iPhone senza rete"
        case .denied: "Serve l'accesso alla rete locale"
        case .noMac: "Mac non trovato"
        }
    }

    /// The Mac list shows the location only while searching, as the phone's web page does; a container with no chat gets none in the tree.
    private func caption(_ project: RemoteOverview.Project?, isFavorite: Bool) -> String? {
        guard let project else { return nil }
        if !isFavorite, !isSearching, project.isContainer, project.chats == 0 { return nil }
        let location = isFavorite || isSearching ? project.location : ""
        let date = project.date?.formatted(.relative(presentation: .named)) ?? "Nessuna chat"
        return [location, date].filter { !$0.isEmpty }.joined(separator: " · ")
    }

    private func folderSymbol(_ project: RemoteOverview.Project?) -> String {
        guard let project else { return "square.grid.2x2" }
        return (project.isContainer ? "square.grid.2x2" : "folder") + (project.chats > 0 ? ".fill" : "")
    }
}

/// Working, or waiting for an answer: shown on a Mac, a folder or a chat that has one.
struct ActivitySign: View {
    let activity: RemoteActivity?

    var body: some View {
        switch activity {
        case .working?:
            ProgressView().controlSize(.small).accessibilityLabel("Al lavoro")
        case .waiting?:
            Image(systemName: "questionmark.bubble.fill").foregroundStyle(.orange).accessibilityLabel("Claude aspetta una risposta")
        case nil:
            EmptyView()
        }
    }
}

extension RemoteOverview.Attention.Kind {
    var symbol: String {
        switch self {
        case .needsAnswer: "questionmark.bubble.fill"
        case .finished: "checkmark.circle.fill"
        case .failed: "exclamationmark.triangle.fill"
        }
    }

    var tint: Color {
        switch self {
        case .needsAnswer: .orange
        case .finished: .green
        case .failed: .red
        }
    }

    /// The same words as in the notifications that arrive with the app closed.
    var label: String { Notice.words(rawValue) ?? "" }
}
