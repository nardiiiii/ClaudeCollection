import Foundation

/// The latest thing each open chat has to tell the user. It is a state and not an event: a phone that was away finds it, and nothing waits in a queue.
@MainActor
final class PhoneAttention: ObservableObject {
    enum Kind: String { case needsAnswer, finished, failed }

    private struct Notice {
        let id = UUID().uuidString
        let kind: Kind
        let date = Date.now
        /// The message it is about: another one makes it old.
        let prompt: String?
    }

    @Published private var notices: [String: Notice] = [:]

    func happened(_ event: LiveChat.Event, in chat: LiveChat) {
        let kind: Kind? = switch event {
        case .needsAnswer: .needsAnswer
        case .finished: .finished
        case .failed: .failed
        case .changed: nil
        }
        if let kind { notices[chat.id] = Notice(kind: kind, prompt: Self.prompt(of: chat)) }
    }

    /// Nil once Claude works again, the answer was given or the chat was closed.
    func message(of chat: LiveChat) -> JSONObject? {
        guard let notice = notices[chat.id] else { return nil }
        let holds = notice.kind == .needsAnswer ? chat.isWaiting : !chat.isAnswering && notice.prompt == Self.prompt(of: chat)
        return holds ? ["id": notice.id, "kind": notice.kind.rawValue, "date": EngineMessages.date(notice.date)] : nil
    }

    func forget(except open: [LiveChat]) {
        let ids = Set(open.map(\.id)), left = notices.filter { ids.contains($0.key) }
        if left.count < notices.count { notices = left }
    }

    private static func prompt(of chat: LiveChat) -> String? {
        chat.items.last { if case .user = $0.content { true } else { false } }?.id
    }
}
