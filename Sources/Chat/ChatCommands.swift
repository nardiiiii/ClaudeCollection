import SwiftUI

/// The "Chat" menu: acts on the chat on screen. Its items stay in the menu and are disabled when they don't apply.
struct ChatMenu: View {
    @ObservedObject var store: Store
    @ObservedObject var chats: ChatManager

    private var shown: LiveChat? {
        guard store.detailTab == .chats, let path = store.selected?.path else { return nil }
        return chats.visibleChat(in: path)
    }

    var body: some View {
        if let chat = shown {
            ObservedChatMenu(chat: chat, chats: chats)
        } else {
            chatMenuItems(nil, chats)
        }
    }
}

/// Menu items read the chat's own published state, which ChatManager does not forward.
private struct ObservedChatMenu: View {
    @ObservedObject var chat: LiveChat
    @ObservedObject var chats: ChatManager

    var body: some View {
        chatMenuItems(chat, chats)
    }
}

@MainActor @ViewBuilder
private func chatMenuItems(_ chat: LiveChat?, _ chats: ChatManager) -> some View {
    let canInterrupt = chat.map {
        $0.surface == .chat && ($0.state == .working || $0.state == .waiting) && !$0.isInterrupting
    } ?? false

    Button("Invia messaggio") { chat?.sendDraft() }
        .keyboardShortcut(chat == nil ? nil : KeyboardShortcut(.return)) // otherwise it belongs to "Continua ultima chat"
        .disabled(chat?.canSendDraft != true)
    Button("Interrompi risposta") { chat?.interrupt() }
        .disabled(!canInterrupt)
    Divider()
    Button(chats.isListOpen ? "Nascondi elenco chat" : "Mostra elenco chat") { chats.isListOpen.toggle() }
        .disabled(chat == nil)
    Button(chat?.surface == .embeddedTerminal ? "Torna alla chat" : "Passa al terminale incorporato") {
        chat.map(chats.requestSurfaceSwitch)
    }
    .disabled(chat == nil || chat?.state == .switching)
    Divider()
    Button("Chiudi chat") { chat.map(chats.requestClose) }
        .disabled(chat == nil)
}

/// "Continua ultima chat" in the File menu. ⌘↩ is taken by "Invia messaggio" while a chat is on screen.
struct ContinueLastCommand: View {
    @ObservedObject var store: Store
    @ObservedObject var chats: ChatManager

    var body: some View {
        // Only ⌘↩ belongs to the messages: other keys chosen for this action always work.
        let givesWay = store.shortcuts[.continueLast] == .send && store.detailTab == .chats && store.selected.flatMap { chats.visibleChat(in: $0.path) } != nil
        Button("Continua ultima chat") { store.selected.map(store.continueLast) }
            .keyboardShortcut(givesWay ? nil : store.shortcuts.shortcut(.continueLast))
            .disabled(store.selected?.chats.isEmpty ?? true)
    }
}
