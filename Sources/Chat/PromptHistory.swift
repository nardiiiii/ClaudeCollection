/// Walks back through what the user sent in one chat, with ↑ and ↓. Positions count from the newest,
/// so older pages loaded in front of `prompts` do not move the browsing.
struct PromptHistory: Equatable {
    private var position: Int?
    private var savedDraft = ""

    var isBrowsing: Bool { position != nil }

    /// The text to show for ↑, or nil if there is nothing older. The first call saves `draft`.
    mutating func older(in prompts: [String], draft: String) -> String? {
        let list = Self.newestFirst(prompts)
        let next = (position ?? -1) + 1
        guard list.indices.contains(next) else { return nil }
        if position == nil { savedDraft = draft }
        position = next
        return list[next]
    }

    /// The text to show for ↓: a newer message, then the saved draft. Nil when not browsing.
    mutating func newer(in prompts: [String]) -> String? {
        guard let current = position else { return nil }
        if current == 0 {
            let draft = savedDraft
            reset()
            return draft
        }
        let list = Self.newestFirst(prompts)
        guard list.indices.contains(current - 1) else { return nil }
        position = current - 1
        return list[current - 1]
    }

    /// Call when the text changed by hand or was sent.
    mutating func reset() {
        position = nil
        savedDraft = ""
    }

    /// True when ↑ would need messages older than `prompts`.
    func isAtOldest(in prompts: [String]) -> Bool {
        !Self.newestFirst(prompts).indices.contains((position ?? -1) + 1)
    }

    /// Oldest first in, newest first out; consecutive duplicates are kept once.
    private static func newestFirst(_ prompts: [String]) -> [String] {
        var result: [String] = []
        for prompt in prompts.reversed() where prompt != result.last {
            result.append(prompt)
        }
        return result
    }
}
