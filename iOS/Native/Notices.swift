import SwiftUI
import UserNotifications

/// The notifications of the system for what happens in the chats. They only lead to the chat: no consent is given from here.
@MainActor @Observable
final class Notices: NSObject, UNUserNotificationCenterDelegate {
    /// The user said no to the system.
    private(set) var isDenied = false
    @ObservationIgnored var onOpen: (Place) -> Void = { _ in }

    @ObservationIgnored private let center = UNUserNotificationCenter.current()
    @ObservationIgnored private let log = RemoteAlerts()
    @ObservationIgnored private var hasAsked = false
    /// One thing at a time, or an older cleaning could take away a notification just shown.
    @ObservationIgnored private var work: Task<Void, Never>?

    /// Before the app has finished opening, or a touch on a notification that opens it is lost.
    override init() {
        super.init()
        center.delegate = self
    }

    /// The app is in front again.
    func startAgain() {
        log.startAgain()
        Task { isDenied = await center.notificationSettings().authorizationStatus == .denied }
    }

    /// The system asks the user only the first time.
    func ask() {
        guard !hasAsked else { return }
        hasAsked = true
        Task { isDenied = (try? await center.requestAuthorization(options: [.alert, .sound])) != true }
    }

    func read(_ session: MacSession, front: RemoteView?, isOn: Bool) {
        let (new, current) = log.read(session, front: front), prefix = session.id + "|"
        enqueue { center in
            await Self.remove(from: center) { $0.identifier.hasPrefix(prefix) && !current.contains($0.identifier) }
            guard isOn else { return }
            for notice in new { try? await center.add(Self.request(notice)) }
        }
    }

    /// The user is looking at that chat, or its Mac is gone.
    func forget(mac: String, chat: String? = nil) {
        enqueue { center in
            await Self.remove(from: center) { $0.content.userInfo["mac"] as? String == mac && (chat == nil || $0.content.userInfo["chat"] as? String == chat) }
        }
    }

    private func enqueue(_ job: @escaping @MainActor (UNUserNotificationCenter) async -> Void) {
        work = Task { [work, center] in
            await work?.value
            await job(center)
        }
    }

    private static func remove(from center: UNUserNotificationCenter, where isOver: (UNNotificationRequest) -> Bool) async {
        let ids = await center.deliveredNotifications().map(\.request).filter(isOver).map(\.identifier)
        if !ids.isEmpty { center.removeDeliveredNotifications(withIdentifiers: ids) }
    }

    private static func request(_ notice: RemoteAlert) -> UNNotificationRequest {
        let content = UNMutableNotificationContent()
        content.title = notice.title
        content.subtitle = [notice.macName, notice.projectName].filter { !$0.isEmpty }.joined(separator: " · ")
        content.body = notice.kind.label
        content.sound = .default
        content.threadIdentifier = notice.mac + "|" + notice.chat
        content.userInfo = ["mac": notice.mac, "project": notice.project, "chat": notice.chat]
        return UNNotificationRequest(identifier: notice.id, content: content, trigger: nil)
    }

    // MARK: Delegate

    /// The app is open: without this the system would show nothing.
    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification,
                                            withCompletionHandler done: @escaping (UNNotificationPresentationOptions) -> Void) {
        done([.banner, .list, .sound])
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse, withCompletionHandler done: @escaping () -> Void) {
        let info = response.notification.request.content.userInfo, mac = info["mac"] as? String, project = info["project"] as? String, chat = info["chat"] as? String
        let isTouched = response.actionIdentifier == UNNotificationDefaultActionIdentifier
        Task { @MainActor in
            if isTouched, let mac, let project, let chat { self.onOpen(Place(mac: mac, view: .chat(project: project, id: chat))) }
            done()
        }
    }
}
