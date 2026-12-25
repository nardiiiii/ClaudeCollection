import CryptoKit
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

extension [ChatItem] {
    /// The action with the current list of things to do: each one replaces those before it.
    var latestChecklistID: String? {
        last {
            guard case .tool(let t) = $0.content, t.outcome == .running || t.outcome == .succeeded else { return false }
            return ChecklistItem.list(tool: t.name, input: t.input) != nil
        }?.id
    }
}

/// Images arrive inside the messages, as text. On disk they take no memory and Quick Look can open them.
/// They are copies: the originals stay in Claude Code's own files, so the folder is emptied at each launch.
enum ImageStore {
    private static let extensions = ["image/png": "png", "image/jpeg": "jpg", "image/gif": "gif", "image/webp": "webp"]
    static let folder = URL.cachesDirectory
        .appendingPathComponent(Bundle.main.bundleIdentifier ?? "ClaudeCollection").appendingPathComponent("Immagini")

    static func empty() { try? FileManager.default.removeItem(at: folder) }

    /// From an `image` block. Nil if it holds no picture this app knows.
    static func save(_ block: JSONObject) -> URL? {
        guard block["type"] as? String == "image", let source = block["source"] as? JSONObject,
              let ext = extensions[source["media_type"] as? String ?? ""],
              let text = source["data"] as? String, let data = Data(base64Encoded: text) else { return nil }
        return save(data, extension: ext)
    }

    /// The same content always has the same name, so reading a chat again writes nothing.
    static func save(_ data: Data, extension ext: String) -> URL? {
        let name = SHA256.hash(data: data).prefix(12).map { String(format: "%02x", $0) }.joined()
        let url = folder.appendingPathComponent("\(name).\(ext)")
        if FileManager.default.fileExists(atPath: url.path) { return url }
        do {
            // Screenshots may be private.
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            try data.write(to: url, options: .atomic)
            return url
        } catch { return nil }
    }
}
