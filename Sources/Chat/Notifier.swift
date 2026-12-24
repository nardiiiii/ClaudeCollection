import AppKit
import UserNotifications

@MainActor
final class Notifier: NSObject {
    static let enabledKey = "notificationsEnabled"
    var onOpen: (_ chatID: String) -> Void = { _ in }

    /// Notifications only exist for a real app bundle, not for test runs.
    private let center = Bundle.main.bundleIdentifier != nil && Bundle.main.bundlePath.hasSuffix(".app")
        ? UNUserNotificationCenter.current() : nil

    func activate() { center?.delegate = self }

    func requestPermission() {
        guard UserDefaults.standard.object(forKey: Self.enabledKey) as? Bool ?? true else { return }
        center?.requestAuthorization(options: [.alert, .sound]) { _, _ in }
    }

    func isDenied() async -> Bool {
        await center?.notificationSettings().authorizationStatus == .denied
    }

    /// No text of the messages: notifications are visible on a locked screen.
    static func body(for event: LiveChat.Event) -> String? {
        switch event {
        case .finished: "Ha finito"
        case .needsAnswer: "Aspetta una tua risposta"
        case .failed: "Si è fermata per un errore"
        case .changed: nil
        }
    }

    static func shouldNotify(_ event: LiveChat.Event, isInFront: Bool, defaults: UserDefaults = .standard) -> Bool {
        body(for: event) != nil && !isInFront && (defaults.object(forKey: enabledKey) as? Bool ?? true)
    }

    func notify(_ event: LiveChat.Event, chatID: String, title: String, project: String) {
        guard let center, let body = Self.body(for: event) else { return }
        let content = UNMutableNotificationContent()
        content.title = project
        content.subtitle = title
        content.body = body
        content.sound = .default
        content.userInfo = ["chat": chatID]
        // The same identifier replaces the previous notification of that chat.
        center.add(UNNotificationRequest(identifier: chatID, content: content, trigger: nil))
    }

    func clear(chatID: String) { center?.removeDeliveredNotifications(withIdentifiers: [chatID]) }
}

extension Notifier: UNUserNotificationCenterDelegate {
    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse) async {
        guard let id = response.notification.request.content.userInfo["chat"] as? String else { return }
        await MainActor.run { onOpen(id) }
    }

    /// The app may be in front with another chat on screen.
    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification) async -> UNNotificationPresentationOptions {
        [.banner, .sound]
    }
}
