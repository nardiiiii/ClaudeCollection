import SwiftUI

/// The chats of one project on a Mac, by day, as the chat list of the Mac shows them.
struct ChatListView: View {
    let session: MacSession
    let project: String
    @Environment(\.dynamicTypeSize) private var textSize
    @Environment(AppModel.self) private var model
    /// The last list received: the Mac drops its list while another view is open, and the rows must not flash back.
    @State private var kept: [RemoteChatSummary]?
    @State private var filter = ""

    init(session: MacSession, project: String) {
        self.session = session
        self.project = project
    }

    /// The list may still be the one of the project open before.
    private var current: [RemoteChatSummary]? { session.view == .project(project) ? session.chats : nil }

    var body: some View {
        Group {
            if let chats = current ?? kept {
                list(chats)
            } else {
                VStack(spacing: 12) {
                    if session.goneReason != nil { notice } else if session.isLinked || session.state == .opening { ProgressView("Lettura delle chat…") }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .safeAreaBar(edge: .top, spacing: 0) {
            VStack(spacing: 0) {
                LinkBar(session: session)
                if (current ?? kept ?? []).count > 4 { SearchField(text: $filter, prompt: "Filtra chat") }
            }
        }
        .onChange(of: current, initial: true) { _, new in
            if let new { kept = new }
        }
    }

    private func startChat() { model.path.append(Place(mac: session.id, view: .newChat(project: project))) }

    @ViewBuilder private func list(_ chats: [RemoteChatSummary]) -> some View {
        if chats.isEmpty {
            ContentUnavailableView {
                Label("Ancora nessuna chat", systemImage: "bubble.left.and.bubble.right")
            } description: {
                Text("Inizia la prima conversazione con Claude su questo progetto.")
            } actions: {
                Button("Nuova chat", action: startChat).buttonStyle(.borderedProminent).disabled(!session.canWrite)
            }
        } else {
            rows(chats).compactRows().scrollDismissesKeyboard(.immediately)
        }
    }

    private func rows(_ chats: [RemoteChatSummary]) -> some View {
        let shown = filtered(chats), groups = ChatGroups.groups(shown, date: \.date)
        return List {
            if session.goneReason != nil {
                Section { notice }
            }
            if filter.isEmpty, let last = chats.max(by: { $0.date < $1.date }) {
                Section {
                    Button("Continua ultima chat", systemImage: "arrow.uturn.forward") { model.path.append(Place(mac: session.id, view: .chat(project: project, id: last.id))) }
                        .foregroundStyle(.tint)
                        .listRowSeparator(.hidden)
                }
            }
            if shown.isEmpty {
                Text("Nessuna chat corrisponde a “\(filter)”.")
                    .foregroundStyle(.secondary)
            }
            ForEach(groups.indices, id: \.self) { i in
                Section(groups[i].title) {
                    ForEach(groups[i].chats) { chat in row(chat) }
                }
            }
        }
    }

    /// Why the chats are not there any more, and the way to ask again.
    @ViewBuilder private var notice: some View {
        if let reason = session.goneReason {
            VStack(alignment: .leading, spacing: 8) {
                Label(reason, systemImage: "exclamationmark.triangle")
                    .foregroundStyle(.secondary)
                Button("Riprova") { session.reload() }
                    .buttonStyle(.bordered)
            }
            .padding(.vertical, 4)
        }
    }

    private func row(_ chat: RemoteChatSummary) -> some View {
        // At the largest sizes the signs and the date leave the whole width to the title.
        let isLarge = textSize.isAccessibilitySize
        let line = isLarge ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4)) : AnyLayout(HStackLayout(alignment: .center, spacing: 12))
        return Button {
            model.path.append(Place(mac: session.id, view: .chat(project: project, id: chat.id)))
        } label: {
            line {
                VStack(alignment: .leading, spacing: 2) {
                    Text(chat.title)
                        .font(.body.weight(.medium))
                        .lineLimit(isLarge ? 4 : 2)
                    if !chat.last.isEmpty, chat.last != chat.title {
                        Text(chat.last)
                            .font(.callout)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }
                if !isLarge { Spacer(minLength: 8) }
                HStack(spacing: 12) {
                    ActivitySign(activity: chat.activity)
                    if chat.isOpen {
                        Image(systemName: "bubble.left.fill")
                            .font(.caption)
                            .foregroundStyle(.tint)
                            .accessibilityLabel("Aperta sul Mac")
                    }
                    Text(chat.date.formatted(Calendar.current.isDateInToday(chat.date)
                                             ? .dateTime.hour().minute()
                                             : .dateTime.day().month(.abbreviated)))
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                        .lineLimit(1)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
            .accessibilityElement(children: .combine)
        }
        .buttonStyle(.plain)
        .listRowInsets(EdgeInsets(top: 6, leading: 16, bottom: 6, trailing: 16))
    }

    private func filtered(_ chats: [RemoteChatSummary]) -> [RemoteChatSummary] {
        guard !filter.isEmpty else { return chats }
        return chats.filter { $0.title.localizedCaseInsensitiveContains(filter) || $0.last.localizedCaseInsensitiveContains(filter) }
    }
}
