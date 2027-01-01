import Foundation

/// What the result of an action holds besides its text.
struct ToolDetails {
    /// Copies kept by `ImageStore`.
    var images: [URL] = []
    /// Files Claude chose to show to the user.
    var files: [URL] = []
    var caption = ""
    var sources: [WebSource] = []
    var answers: [QuestionAnswer] = []
    /// The part of a file that was read, without the line numbers added for Claude.
    var code: NumberedText?
    /// Where Claude Code saved an output too long for the conversation.
    var savedOutput: URL?
    /// Only for a command that goes on in the background.
    var backgroundTaskID: String?
    /// The file that collects what it writes. Not known for every command, and gone after a restart of the Mac.
    var backgroundOutput: URL?
}

struct WebSource: Equatable {
    let title: String
    let url: URL
}

struct QuestionAnswer: Equatable {
    let question: String
    let answer: String
}

struct NumberedText: Equatable {
    let path: String
    let text: String
    let firstLine: Int
}

struct ChecklistItem: Equatable {
    enum State { case pending, running, done }
    let text: String
    let state: State

    /// From the actions that write a list of things to do. Nil for the others.
    static func list(tool: String, input: JSONObject) -> [ChecklistItem]? {
        let raw: Any? = tool == "TodoWrite" ? input["todos"] : tool.hasSuffix("__update_plan") ? input["items"] : nil
        guard let raw = raw as? [JSONObject] else { return nil }
        let items = raw.compactMap { i in
            (i["content"] as? String).map { ChecklistItem(text: $0, state: state(i["status"])) }
        }
        return items.isEmpty ? nil : items
    }

    private static func state(_ status: Any?) -> State {
        switch status as? String {
        case "completed": .done
        case "in_progress": .running
        default: .pending
        }
    }
}
