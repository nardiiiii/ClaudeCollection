import Foundation

/// Something a chat has to tell the user, for a notification of the phone. Never what Claude or the user wrote.
struct RemoteAlert: Equatable, Sendable, Identifiable {
    let id: String
    /// `KnownMac.id`, and the name the user knows it by.
    let mac: String, macName: String
    let project: String, projectName: String
    let chat: String, title: String
    let kind: RemoteOverview.Attention.Kind
}

/// Tells which notices are new. They are a state of the chats and not events: what was there when the app was opened is not news, and what the Mac no longer says is over.
@MainActor
final class RemoteAlerts {
    /// What each Mac said last. Without one, its next lists only say where things stand.
    private var seen: [String: Set<String>] = [:]

    /// The app was away: what happened meanwhile is seen in the list.
    func startAgain() { seen = [:] }

    /// Called with each new list of a Mac. `front` is the view the user is looking at, if it is of that Mac. `current` has every notice still true, new or not.
    func read(_ session: MacSession, front: RemoteView?) -> (new: [RemoteAlert], current: Set<String>) {
        guard let overview = session.overview else { seen[session.id] = nil; return ([], []) }
        let all = overview.openChats.compactMap { chat in
            chat.attention.map {
                RemoteAlert(id: session.id + "|" + $0.id, mac: session.id, macName: session.name, project: chat.project,
                             projectName: overview.projects[chat.project]?.name ?? "", chat: chat.id, title: chat.title, kind: $0.kind)
            }
        }
        let current = Set(all.map(\.id)), known = seen.updateValue(current, forKey: session.id)
        guard let known else { return ([], current) }
        return (all.filter { !known.contains($0.id) && front != .chat(project: $0.project, id: $0.chat) }, current)
    }
}
