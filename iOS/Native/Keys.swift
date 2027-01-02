import SwiftUI

/// What a keyboard can do, with the standard keys of the Mac app. On an iPad these are also the menus at the top. ⌘↩ sends, from the message box.
struct Keys: Commands {
    let model: AppModel

    /// Nothing of the app can be reached from behind the lock, or from under the settings.
    private var isFree: Bool { !model.lock.isShown && !model.isShowingSettings && !model.list.sessions.isEmpty }
    private var session: MacSession? { model.detail.flatMap { model.list.session($0.mac) } }
    private var project: String? { model.detail?.view.project }

    /// The chat in front, if Claude can be stopped there.
    private var running: (session: MacSession, project: String, chat: String)? {
        guard isFree, let front = model.front, case .chat(let project, let id) = front.view, let session = model.list.session(front.mac),
              session.canWrite, session.isLinked, session.view == front.view, session.chat?.fields.canInterrupt == true,
              !session.isActing("chat.interrupt", chat: id) else { return nil }
        return (session, project, id)
    }

    var body: some Commands {
        CommandGroup(replacing: .appSettings) {
            Button("Impostazioni…", systemImage: "gearshape") { model.isShowingSettings = true }.keyboardShortcut(",").disabled(!isFree)
        }
        CommandGroup(replacing: .newItem) {
            Button("Nuova chat", systemImage: "square.and.pencil") {
                guard let session, let project else { return }
                let new = Place(mac: session.id, view: .newChat(project: project))
                if model.path.last != new { model.path.append(new) }
                model.column = .detail
            }
            .keyboardShortcut("n")
            .disabled(!isFree || session?.canWrite != true)
            Button("Nuovo progetto…", systemImage: "folder.badge.plus") {
                if let session = session ?? model.list.sessions.first { model.desk.creation = .init(session: session, folder: nil) }
            }
            .keyboardShortcut("n", modifiers: [.command, .shift])
            .disabled(!isFree || (session ?? model.list.sessions.first)?.canChangeProjects != true)
        }
        CommandMenu("Progetto") {
            side("Chat", "bubble.left.and.bubble.right", "1", .chats)
            side("File", "folder", "2", .files)
            side("Git", "arrow.triangle.branch", "3", .git)
            Divider()
            Button("Cerca un progetto", systemImage: "magnifyingglass") { model.search() }.keyboardShortcut("f").disabled(!isFree)
            Button("Aggiorna", systemImage: "arrow.clockwise") { session?.reload() }.keyboardShortcut("r").disabled(!isFree || session == nil)
            Divider()
            Button("Interrompi Claude", systemImage: "stop.fill") {
                if let running { model.act("chat.interrupt", ["project": running.project, "chat": running.chat], on: running.session) }
            }
            .keyboardShortcut(".")
            .disabled(running == nil)
        }
    }

    private func side(_ title: String, _ symbol: String, _ key: KeyEquivalent, _ side: AppModel.Side) -> some View {
        Button(title, systemImage: symbol) { model.leap(to: side) }.keyboardShortcut(key).disabled(!isFree || project == nil)
    }
}
