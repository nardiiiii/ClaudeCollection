import Foundation

/// A row of the sidebar: a folder, or a chat open in the app on the folder above it.
enum SidebarRow<Folder, Chat> {
    case folder(Folder)
    case chat(Chat, of: Folder, isLast: Bool)

    /// Puts the chats right after their folder. `folders` are the rows already visible, without what a collapsed folder hides:
    /// so its own chats stay, before any subfolder. `path` is nil for a folder whose chats are shown elsewhere.
    static func rows(_ folders: [Folder], path: (Folder) -> String?, chats: [Chat], chatPath: (Chat) -> String) -> [SidebarRow] {
        guard !chats.isEmpty else { return folders.map { .folder($0) } }
        let byFolder = Dictionary(grouping: chats) { Paths.key(chatPath($0)) }
        return folders.flatMap { folder -> [SidebarRow] in
            let own = path(folder).flatMap { byFolder[Paths.key($0)] } ?? []
            return [.folder(folder)] + own.enumerated().map { .chat($1, of: folder, isLast: $0 == own.count - 1) }
        }
    }
}
