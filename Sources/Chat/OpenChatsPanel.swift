import SwiftUI

/// The chats open in the app, whatever their project: a strip of icons that expands upwards into a list.
struct OpenChatsPanel: View {
    @EnvironmentObject var store: Store
    @EnvironmentObject var chats: ChatManager
    @State private var isExpanded = false
    @State private var width: CGFloat = 0
    /// A busy chat whose closing needs the user's confirmation. ChatView only asks about the chat on screen.
    @State private var closing: LiveChat?

    fileprivate static let slot: CGFloat = 28
    private static let blurHeight: CGFloat = 28

    /// The strip keeps room for the button; the list shows the chats that don't fit.
    private var fitting: Int { max(1, Int(width / Self.slot) - 1) }

    var body: some View {
        if !chats.chats.isEmpty {
            let shape = RoundedRectangle(cornerRadius: 10, style: .continuous)
            VStack(spacing: 4) {
                if isExpanded { list }
                strip
            }
            .padding(4)
            // The fill of the limits panel, over a material that hides the projects scrolling below.
            .background(.quaternary, in: shape)
            .background(.regularMaterial, in: shape)
            .clipShape(shape)
            .padding(.horizontal, 10)
            .padding(.bottom, 8)
            .padding(.top, Self.blurHeight)
            // The projects blur before reaching the panel, however tall it is.
            .background { ProgressiveBlur(ramp: Self.blurHeight, fades: false, radius: 3) }
            .confirmsClosing($closing)
        }
    }

    private var list: some View {
        ScrollView {
            LazyVStack(spacing: 0) {
                ForEach(chats.chats) { chat in
                    OpenChatRow(chat: chat, isCurrent: store.isOnScreen(chat)) { store.showChat(id: chat.id) }
                        .frame(height: Self.slot)
                        .contextMenu {
                            RenameChatButton(store: store, chat: chat)
                            CloseChatButton(chat: chat, chats: chats, closing: $closing)
                        }
                }
            }
        }
        .scrollBounceBehavior(.basedOnSize)
        .frame(height: Self.slot * CGFloat(min(chats.chats.count, 8)))
    }

    private var strip: some View {
        HStack(spacing: 0) {
            ForEach(chats.chats.prefix(fitting)) { chat in
                OpenChatIcon(chat: chat, isCurrent: store.isOnScreen(chat)) { store.showChat(id: chat.id) }
                    .contextMenu {
                        RenameChatButton(store: store, chat: chat)
                        CloseChatButton(chat: chat, chats: chats, closing: $closing)
                    }
            }
            Spacer(minLength: 0)
            Button { withAnimation(.snappy) { isExpanded.toggle() } } label: {
                Image(systemName: "ellipsis")
                    .foregroundStyle(.secondary)
                    .frame(width: Self.slot, height: Self.slot)
                    .overlay(alignment: .topTrailing) {
                        // Chats left out of the strip can need the user too.
                        if !isExpanded { ZStack { ForEach(chats.chats.dropFirst(fitting)) { AttentionDot(chat: $0) } } }
                    }
                    .modifier(Highlight(isOn: isExpanded))
            }
            .buttonStyle(.plain)
            .help(isExpanded ? "Nascondi l'elenco delle chat aperte" : "Mostra l'elenco delle chat aperte")
        }
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
    }
}

/// The confirmation for closing a busy chat, shown over the panel.
private struct ClosingConfirmation: ViewModifier {
    @EnvironmentObject var chats: ChatManager
    @Binding var closing: LiveChat?

    func body(content: Content) -> some View {
        content
            .confirmationDialog("Interrompere Claude e chiudere la chat?", isPresented: Binding { closing != nil } set: { if !$0 { closing = nil } },
                                presenting: closing) { chat in
                Button("Interrompi e chiudi", role: .destructive) { chats.close(chat) }
                Button("Annulla", role: .cancel) {}
            } message: { chat in
                Text(chat.isWaiting ? "In “\(chat.title)” Claude aspetta una tua risposta. La conversazione resta salvata."
                    : "“\(chat.title)” è ancora al lavoro. La conversazione resta salvata.")
            }
    }
}

extension View {
    func confirmsClosing(_ closing: Binding<LiveChat?>) -> some View {
        modifier(ClosingConfirmation(closing: closing))
    }
}

/// Closes a chat at once, or asks first when Claude is still working in it.
struct CloseChatButton: View {
    let chat: LiveChat
    let chats: ChatManager
    @Binding var closing: LiveChat?

    var body: some View {
        Button("Chiudi chat", systemImage: "xmark") {
            if chat.isBusy { closing = chat } else { chats.close(chat) }
        }
    }
}

/// Background of a row or an icon: full when selected, lighter under the pointer.
/// Goes inside the button's label: outside, only the drawn pixels of the label take clicks.
struct Highlight: ViewModifier {
    let isOn: Bool
    @State private var hover = false

    func body(content: Content) -> some View {
        content
            .background(.quaternary.opacity(isOn ? 1 : hover ? 0.5 : 0), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
            .contentShape(Rectangle())
            .onHover { hover = $0 }
    }
}

/// Marks a chat that stopped and needs the user; nothing for the others.
private struct AttentionDot: View {
    @ObservedObject var chat: LiveChat

    var body: some View {
        if chat.status == .waiting || chat.status == .failed {
            Circle()
                .fill(chat.status == .waiting ? .orange : .red)
                .frame(width: 7, height: 7)
                .padding(2)
        }
    }
}

private extension LiveChat {
    var projectName: String { URL(fileURLWithPath: projectPath).lastPathComponent }
}

private struct OpenChatIcon: View {
    @ObservedObject var chat: LiveChat
    let isCurrent: Bool
    let onOpen: () -> Void

    var body: some View {
        Button(action: onOpen) {
            ChatAvatar(id: chat.id)
                .frame(width: OpenChatsPanel.slot, height: OpenChatsPanel.slot)
                .overlay(alignment: .topTrailing) { AttentionDot(chat: chat) }
                .modifier(Highlight(isOn: isCurrent))
        }
        .buttonStyle(.plain)
        .help(chat.projectName)
        .accessibilityLabel("\(chat.title) - \(chat.projectName)")
    }
}

private struct OpenChatRow: View {
    @ObservedObject var chat: LiveChat
    let isCurrent: Bool
    let onOpen: () -> Void

    var body: some View {
        Button(action: onOpen) {
            HStack(spacing: 4) {
                ChatAvatar(id: chat.id).frame(width: OpenChatsPanel.slot)
                // Cut in the middle, so that a long title does not hide the project.
                Text("\(Text(chat.title))\(Text(" - \(chat.projectName)").foregroundStyle(.secondary))")
                    .font(.callout)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Spacer(minLength: 0)
                ChatStatusIcon(status: chat.status)
                    .frame(width: OpenChatsPanel.slot) // centered above the button of the strip
            }
            .frame(maxHeight: .infinity)
            .modifier(Highlight(isOn: isCurrent))
        }
        .buttonStyle(.plain)
        .help("\(chat.title) - \(chat.projectName)")
    }
}

struct ChatStatusIcon: View {
    let status: LiveChat.Status

    var body: some View {
        Group {
            switch status {
            case .working: ProgressView().controlSize(.small).scaleEffect(0.7)
            case .waiting: Image(systemName: "questionmark.bubble.fill").foregroundStyle(.orange)
            case .failed: Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.red)
            case .empty: Image(systemName: "circle.dashed").foregroundStyle(.tertiary)
            case .ready: Image(systemName: "checkmark.circle").foregroundStyle(.tertiary)
            }
        }
        .font(.callout)
        .frame(width: 18, height: 18)
        .help(status.label)
        .accessibilityLabel(status.label)
    }
}

extension LiveChat.Status {
    var label: String {
        switch self {
        case .working: "Al lavoro"
        case .waiting: "Claude aspetta una tua risposta"
        case .failed: "Si è fermata per un errore"
        case .empty: "Ancora nessun messaggio"
        case .ready: "Pronta"
        }
    }
}

/// A symmetric pattern and a color computed from the chat's id, so a chat always looks the same.
struct ChatAvatar: View {
    let id: String

    /// FNV-1a: Swift's own hashes change at every launch.
    private var hash: UInt64 {
        id.utf8.reduce(0xcbf2_9ce4_8422_2325) { ($0 ^ UInt64($1)) &* 0x100_0000_01b3 }
    }

    var body: some View {
        let hash = hash
        let color = Color(hue: Double((hash >> 32) % 360) / 360, saturation: 0.65, brightness: 0.8)
        Canvas { context, size in
            // 15 bits: the left half and the middle column of a 5×5 grid, then mirrored.
            var bits = hash & 0x7fff
            if bits.nonzeroBitCount < 5 { bits ^= 0x7fff }
            let cell = size.width / 5
            var path = Path()
            for i in 0..<15 where bits >> UInt64(i) & 1 == 1 {
                let (row, column) = (i / 3, i % 3)
                for x in Set([column, 4 - column]) {
                    path.addRect(CGRect(x: CGFloat(x) * cell, y: CGFloat(row) * cell, width: cell, height: cell))
                }
            }
            context.fill(path, with: .color(color))
        }
        .frame(width: 15, height: 15)
        .padding(2.5)
        .background(color.opacity(0.2), in: RoundedRectangle(cornerRadius: 5, style: .continuous))
        .accessibilityHidden(true)
    }
}
