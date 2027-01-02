import UserNotifications

/// Writes the real words in a notification arrived while the app is closed. If it cannot, the generic ones sent by the Mac stay.
final class NoticeService: UNNotificationServiceExtension {
    private var content: UNNotificationContent?
    private var done: ((UNNotificationContent) -> Void)?

    override func didReceive(_ request: UNNotificationRequest, withContentHandler done: @escaping (UNNotificationContent) -> Void) {
        (self.content, self.done) = (request.content, done)
        if let written = Self.written(request.content) { content = written }
        finish()
    }

    override func serviceExtensionTimeWillExpire() { finish() }

    private func finish() {
        if let content { done?(content) }
        done = nil
    }

    private static func written(_ content: UNNotificationContent) -> UNNotificationContent? {
        guard let link = content.userInfo["l"] as? String, let box = content.userInfo["e"] as? String,
              let entry = try? NoticeKeys.all().first(where: { $0.link == link }),
              let notice = try? NoticeBox.open(box, key: entry.key, link: link), let words = Notice.words(notice.kind),
              let new = content.mutableCopy() as? UNMutableNotificationContent else { return nil }
        new.title = notice.title
        new.subtitle = [notice.mac, notice.project].filter { !$0.isEmpty }.joined(separator: " · ")
        new.body = words
        new.threadIdentifier = entry.mac + "|" + notice.chat
        new.userInfo = ["mac": entry.mac, "project": notice.projectID, "chat": notice.chat]
        return new
    }
}
