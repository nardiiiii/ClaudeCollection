import SwiftUI

extension Store {
    /// Asks for the new name of a chat, open or only saved, and gives it.
    func renameChat(_ id: String, in path: String, title: String) {
        guard let name = askChatName(title) else { return }
        do {
            if let open = chats.chat(id: id) {
                try open.rename(name)
            } else if let file = TranscriptReader.url(session: id, project: path) {
                try ChatTitle.save(name, session: id, to: file)
            } else {
                throw CocoaError(.fileNoSuchFile)
            }
            refreshSessions(of: path)
        } catch {
            NSAlert(error: error).runModal()
        }
    }

    /// Nil if the user cancels, or leaves a name that changes nothing.
    private func askChatName(_ old: String) -> String? {
        let field = NSTextField(string: old)
        field.frame = NSRect(x: 0, y: 0, width: 300, height: 24)
        field.setAccessibilityLabel("Nome della chat")
        let alert = NSAlert()
        alert.messageText = "Rinomina chat"
        alert.informativeText = "Il nuovo nome si vede anche in Claude Code nel terminale."
        alert.accessoryView = field
        alert.addButton(withTitle: "Rinomina")
        alert.addButton(withTitle: "Annulla")
        alert.window.initialFirstResponder = field
        guard alert.runModal() == .alertFirstButtonReturn, let name = ChatTitle.clean(field.stringValue), name != old else { return nil }
        return name
    }
}

/// Used by every menu that acts on an open chat.
struct RenameChatButton: View {
    let store: Store
    let chat: LiveChat

    var body: some View {
        Button("Rinomina chat…", systemImage: "pencil") { store.renameChat(chat.id, in: chat.projectPath, title: chat.title) }
    }
}
