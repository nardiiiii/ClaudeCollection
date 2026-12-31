import Foundation

/// Tells the interface what changed in a chat. Applying the events in order gives the same state as `snapshot`.
@MainActor
final class ChatBridge {
    let chat: LiveChat
    private let emit: (String, JSONObject) -> Void
    private var revision = 0
    private var sentFields: [String: Data] = [:]
    private var sentItems: [(id: String, mark: ItemMark)] = []
    private var flush: Task<Void, Never>?
    private static let interval = Duration.milliseconds(33)
    /// Only the latest items are shown, from the one the first snapshot began with. Nil for all of them.
    private let window: Int?
    private var firstShown: String?

    init(chat: LiveChat, window: Int? = nil, emit: @escaping (String, JSONObject) -> Void) {
        self.chat = chat
        self.window = window
        self.emit = emit
    }

    /// At most 30 times a second, except for what the user is waiting for.
    func changed(isUrgent: Bool = false) {
        if isUrgent { flush?.cancel(); flush = nil }
        guard flush == nil else { return }
        flush = Task { [weak self] in
            if !isUrgent { try? await Task.sleep(for: Self.interval) }
            guard !Task.isCancelled, let self else { return }
            flush = nil
            sendChanges()
        }
    }

    private var shown: ArraySlice<ChatItem> {
        guard let window else { return chat.items[...] }
        if let firstShown, let i = chat.items.firstIndex(where: { $0.id == firstShown }) { return chat.items[i...] }
        let latest = chat.items.suffix(window)
        // While older messages are still being read, the beginning is not known yet.
        if chat.items.count >= window || !chat.hasOlderItems && !chat.isLoadingHistory { firstShown = latest.first?.id }
        return latest
    }

    private func fields(_ items: ArraySlice<ChatItem>) -> JSONObject {
        var fields = EngineMessages.fields(of: chat)
        if items.count < chat.items.count { fields["hasOlder"] = true }
        return fields
    }

    /// The whole state; the next events start from here.
    func snapshot() -> JSONObject {
        revision += 1
        firstShown = nil
        let items = shown, fields = fields(items)
        sentFields = fields.mapValues(Self.data)
        sentItems = items.map { ($0.id, ItemMark($0)) }
        return ["chat": chat.id, "rev": revision, "fields": fields, "items": items.map { EngineMessages.item($0, project: chat.projectPath) }]
    }

    func sendChanges() {
        let items = shown, fields = fields(items)
        var changedFields: JSONObject = [:]
        for (name, value) in fields {
            let data = Self.data(value)
            if sentFields[name] != data { sentFields[name] = data; changedFields[name] = value }
        }

        let old = Dictionary(sentItems.map { ($0.id, $0.mark) }) { $1 }
        let marks = items.map { ($0.id, ItemMark($0)) }
        var set: [JSONObject] = [], appended: (id: String, text: String)?
        for (item, mark) in zip(items, marks) where old[item.id] != mark.1 {
            if case .assistant(let text, true) = item.content, appended == nil, let before = old[item.id], before.isStreaming, before.length < text.utf8.count {
                appended = (item.id, String(decoding: Array(text.utf8.dropFirst(before.length)), as: UTF8.self))
            } else {
                set.append(EngineMessages.item(item, project: chat.projectPath))
            }
        }
        let present = Set(marks.map(\.0))
        let removed = sentItems.map(\.id).filter { !present.contains($0) }
        // What the interface has after replacing, removing and adding at the end.
        let natural = sentItems.map(\.id).filter(present.contains) + marks.map(\.0).filter { old[$0] == nil }
        let order = natural == marks.map(\.0) ? nil : marks.map(\.0)
        sentItems = marks

        if let appended { event("chat.text", ["id": appended.id, "text": appended.text]) }
        if !set.isEmpty || !removed.isEmpty || order != nil {
            event("chat.items", ["set": set, "removed": removed, "order": order ?? NSNull()])
        }
        // Last, so that a field never names an item that has not arrived yet.
        if !changedFields.isEmpty { event("chat.changed", ["fields": changedFields]) }
    }

    private func event(_ name: String, _ params: JSONObject) {
        revision += 1
        emit(name, params.merging(["chat": chat.id, "rev": revision]) { $1 })
    }

    private static func data(_ value: Any) -> Data {
        (try? JSONSerialization.data(withJSONObject: value, options: [.fragmentsAllowed, .sortedKeys])) ?? Data()
    }
}

/// Tells whether an item changed without comparing its whole content.
private struct ItemMark: Equatable {
    var length = 0
    var isStreaming = false
    var outcome: ToolCall.Outcome?
    var agent: ToolCall.Outcome?
    var actions: Int?
    var task: String?
    var hasDiff = false
    var isApplied = false

    init(_ item: ChatItem) {
        switch item.content {
        case .user(let text, _), .thinking(let text): length = text.utf8.count
        case .assistant(let text, let streaming): (length, isStreaming) = (text.utf8.count, streaming)
        case .notice(let n): length = n.text.utf8.count
        case .tool(let t):
            length = t.result.utf8.count
            outcome = t.outcome
            agent = t.agent?.outcome
            actions = t.agent?.actions
            task = t.agent?.taskID
            hasDiff = t.diff != nil
            isApplied = t.diff?.source == .applied
        }
    }
}
