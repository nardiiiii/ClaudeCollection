import SwiftUI

enum ChatListStyle: String, CaseIterable, Identifiable {
    case popover, sidebar
    static let key = "chatListStyle"
    var id: String { rawValue }
    var label: String { self == .popover ? "Popover" : "Barra laterale a destra" }
}

/// The chats of a project, grouped by day: in the project area, in the popover and in the right sidebar.
struct ChatListPanel: View {
    @EnvironmentObject var store: Store
    @EnvironmentObject var chats: ChatManager
    let project: Project
    /// Beside an open chat: tighter.
    var isCompact = false
    var onOpen: () -> Void = {}
    @State private var filter = ""

    /// Empty until the chats have been read.
    private var allSessions: [ChatSession] { store.sessions[project.path] ?? [] }
    private var sessions: [ChatSession] {
        filter.isEmpty ? allSessions : allSessions.filter {
            $0.title.localizedCaseInsensitiveContains(filter) || ($0.lastPrompt?.localizedCaseInsensitiveContains(filter) ?? false)
        }
    }

    var body: some View {
        if project.chats.isEmpty {
            ContentUnavailableView {
                Label("Ancora nessuna chat", systemImage: "bubble.left.and.bubble.right")
            } description: {
                Text(isCompact ? "La chat aperta comparirà qui dopo la prima risposta."
                     : project.isContainer ? "Una chat aperta qui può lavorare su tutti i progetti di questa cartella."
                     : "Inizia la prima conversazione con Claude su questo progetto.")
            } actions: {
                if !isCompact { Button("Nuova chat") { store.newChat(project) } }
            }
            .frame(maxWidth: .infinity)
            .padding(.top, 24)
        } else if allSessions.isEmpty {
            ProgressView("Lettura delle chat…")
                .controlSize(.small)
                .frame(maxWidth: .infinity)
                .padding(.top, 24)
        } else {
            VStack(alignment: .leading, spacing: 14) {
                if project.chats.count > 4 {
                    HStack {
                        if !isCompact { Spacer() }
                        SearchField(placeholder: "Filtra chat", text: $filter)
                            .frame(maxWidth: isCompact ? .infinity : 200)
                    }
                }

                if sessions.isEmpty {
                    Text("Nessuna chat corrisponde a “\(filter)”.")
                        .foregroundStyle(.secondary)
                        .padding(.vertical, 12)
                }

                ForEach(Self.groups(sessions), id: \.0) { title, items in
                    VStack(alignment: .leading, spacing: 6) {
                        Text(title)
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.secondary)
                            .padding(.leading, 4)
                        // Lazy: a project can have hundreds of chats.
                        LazyVStack(spacing: 0) {
                            ForEach(Array(items.enumerated()), id: \.element.id) { i, s in
                                if i > 0 { Divider().padding(.leading, isCompact ? 12 : 52) }
                                SessionRow(session: s, isCompact: isCompact,
                                           isCurrent: isCompact && chats.visible[project.path] == s.id,
                                           activity: activity(of: s),
                                           onRename: { store.renameChat(s.id, in: project.path, title: s.title) }) {
                                    store.resume(project, s.id)
                                    onOpen()
                                }
                            }
                        }
                        .background(.background.secondary, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(.separator.opacity(0.6)))
                    }
                }
            }
        }
    }

    private func activity(of s: ChatSession) -> ProjectActivity? {
        guard let c = chats.chat(id: s.id), c.isBusy else { return nil }
        return c.isWaiting ? .waiting : .working
    }

    static func groups(_ sessions: [ChatSession]) -> [(String, [ChatSession])] {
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

/// A macOS search field that sends each change as it is typed. Esc and its clear button empty it.
struct SearchField: NSViewRepresentable {
    let placeholder: String
    @Binding var text: String
    /// Each new value moves the focus here.
    var focusRequests = 0

    func makeNSView(context: Context) -> NSSearchField {
        let field = NSSearchField()
        field.placeholderString = placeholder
        field.delegate = context.coordinator
        field.target = context.coordinator
        field.action = #selector(Coordinator.changed(_:))
        field.sendsSearchStringImmediately = true
        return field
    }

    func updateNSView(_ field: NSSearchField, context: Context) {
        let wantsFocus = context.coordinator.parent.focusRequests != focusRequests
        context.coordinator.parent = self
        // Later, because a hidden sidebar is only now being shown.
        if wantsFocus { DispatchQueue.main.async { field.window?.makeFirstResponder(field) } }
        if field.stringValue != text { field.stringValue = text }
    }

    /// Takes the width offered, as a text field does; the height is its own.
    func sizeThatFits(_ proposal: ProposedViewSize, nsView field: NSSearchField, context: Context) -> CGSize? {
        let size = field.fittingSize
        let width = proposal.width.flatMap { $0.isFinite ? $0 : nil } ?? size.width
        return CGSize(width: width, height: size.height)
    }

    func makeCoordinator() -> Coordinator { Coordinator(parent: self) }

    @MainActor
    final class Coordinator: NSObject, NSSearchFieldDelegate {
        var parent: SearchField

        init(parent: SearchField) { self.parent = parent }

        @objc func changed(_ field: NSSearchField) {
            parent.text = field.stringValue
        }

        func controlTextDidChange(_ notification: Notification) {
            guard let field = notification.object as? NSSearchField else { return }
            parent.text = field.stringValue
        }

        func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
            guard selector == #selector(NSResponder.cancelOperation(_:)), !parent.text.isEmpty else { return false }
            control.stringValue = ""
            parent.text = ""
            return true
        }
    }
}

struct ActivityIndicator: View {
    let activity: ProjectActivity

    var body: some View {
        switch activity {
        case .working:
            ProgressView().controlSize(.small)
                .help("Al lavoro")
                .accessibilityLabel("Al lavoro")
        case .waiting:
            Image(systemName: "questionmark.bubble.fill")
                .foregroundStyle(.orange)
                .help("Claude aspetta una tua risposta")
                .accessibilityLabel("Claude aspetta una tua risposta")
        }
    }
}

struct SessionRow: View {
    let session: ChatSession
    var isCompact = false
    var isCurrent = false
    var activity: ProjectActivity?
    let onRename: () -> Void
    let onOpen: () -> Void
    @State private var hover = false
    @State private var lastOpen = Date.distantPast

    // A double click must not open the same chat twice
    private func open() {
        guard Date.now.timeIntervalSince(lastOpen) > NSEvent.doubleClickInterval else { return }
        lastOpen = .now
        onOpen()
    }

    var body: some View {
        Button(action: open) { content }
            .buttonStyle(.plain)
            .onHover { h in withAnimation(.easeOut(duration: 0.15)) { hover = h } }
            .help(isCompact ? session.title : "Apri la chat")
            .accessibilityAddTraits(isCurrent ? .isSelected : [])
            .contextMenu {
                Button("Apri chat", systemImage: "bubble.left.and.text.bubble.right", action: open)
                Button("Rinomina chat…", systemImage: "pencil", action: onRename)
                Button("Copia ID sessione", systemImage: "number") { Store.copy(session.id) }
            }
    }

    private var content: some View {
        HStack(alignment: .center, spacing: 12) {
            if !isCompact {
                Image(systemName: "bubble.left.and.text.bubble.right")
                    .font(.system(size: 15))
                    .foregroundStyle(.tint)
                    .frame(width: 28, height: 28)
                    .background(.tint.opacity(0.1), in: Circle())
            }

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

            Spacer(minLength: isCompact ? 4 : 12)

            if let activity { ActivityIndicator(activity: activity) }

            Text(session.modified.formatted(Calendar.current.isDateInToday(session.modified)
                                            ? .dateTime.hour().minute()
                                            : .dateTime.day().month(.abbreviated)))
                .font(.callout)
                .foregroundStyle(.secondary)
                .monospacedDigit()
        }
        .padding(.horizontal, 12)
        .padding(.vertical, isCompact ? 8 : 10)
        .background(isCurrent ? AnyShapeStyle(.tint.opacity(0.16)) : AnyShapeStyle(hover ? Color.primary.opacity(0.05) : .clear))
        .contentShape(Rectangle())
    }
}
