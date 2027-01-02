import Foundation

// An action of the Git view, its menu, what it asks and how it ends: shared by the three apps, and sent as JSON to Windows
// and to the iPhone. See contracts/git-actions.md of specs/013-git-actions.

struct GitAction: Equatable, Sendable {
    enum Kind: String, Sendable {
        // a commit
        case openCommit, openIssue, addTag, createBranch, checkoutCommit, cherryPick, revert, drop, merge, rebase, reset
        case compareSelected, pickForComparison, compareFiles, beginReview, endReview, copy
        // a branch, a remote branch or a tag
        case checkoutBranch, renameBranch, deleteBranch, pushBranch, createPullRequest, openTree, filterBranch, archive
        case checkoutRemoteBranch, deleteRemoteBranch, fetchInto, pullInto
        case tagDetails, pushTag, deleteTag
        // a stash
        case applyStash, popStash, branchFromStash, dropStash
        // the changes that are not in a commit yet
        case stashChanges, resetChanges, cleanFiles
        case continueOperation, skipOperation, abortOperation
        // a file
        case showWholeFile, compareWithCurrent, showChange, restoreFile, markReviewed, markNotReviewed
        // the repository
        case openRemote, openFork, fetch, addRemote, editRemote, pruneRemote, deleteRemote, localUser, globalUser, links, goToHead
    }
    let kind: Kind
    var commit: String?
    /// `GitReference.id`
    var reference: String?
    /// Path of a file, name of a remote, address of a page or text to copy.
    var value: String?
}

struct GitMenuItem: Equatable, Sendable {
    enum Content: Equatable, Sendable { case action(GitAction), submenu([GitMenuItem]), divider }
    var title = ""
    /// An SF Symbol; `Icons.For` translates it on Windows.
    var symbol: String?
    /// It discards work or rewrites the history.
    var isDestructive = false
    let content: Content

    static let divider = GitMenuItem(content: .divider)
}

/// What an action asks before it starts.
struct GitForm: Equatable, Sendable {
    struct Field: Equatable, Sendable {
        enum Kind: Equatable, Sendable { case text, toggle, choice([Option]) }
        struct Option: Equatable, Sendable { let value: String; let label: String }
        let id: String
        let label: String
        var kind = Kind.text
        /// "true" or "false" for a toggle.
        var value = ""
        var hint: String?
        var isRequired = false

        static func toggle(_ id: String, _ label: String, _ value: Bool = false) -> Field { Field(id: id, label: label, kind: .toggle, value: value ? "true" : "false") }
        static func choice(_ id: String, _ label: String, _ options: [(String, String)], _ value: String? = nil) -> Field {
            Field(id: id, label: label, kind: .choice(options.map { Option(value: $0.0, label: $0.1) }), value: value ?? options.first?.0 ?? "")
        }
    }
    let title: String
    var text = ""
    let confirm: String
    var isDestructive = false
    var fields: [Field] = []
    /// Where the repository was when the form was shown: an action on the current branch refuses to start from another place.
    var head: String?
}

/// What is left to do for the interface.
enum GitOutcome: Equatable, Sendable {
    case none
    case copy(String)
    /// Always http or https.
    case open(String)
    case reveal(String)
    case message(title: String, text: String)
    /// A program that asks questions, to run in a terminal.
    case terminal(program: String, arguments: [String], directory: String)
}

enum GitStep: Equatable, Sendable { case form(GitForm), done(GitOutcome) }

// MARK: - JSON

extension GitAction {
    init?(_ o: JSONObject) {
        guard let kind = (o["kind"] as? String).flatMap(Kind.init) else { return nil }
        self.init(kind: kind, commit: o["commit"] as? String, reference: o["reference"] as? String, value: o["value"] as? String)
    }
    var json: JSONObject { ["kind": kind.rawValue, "commit": commit ?? NSNull(), "reference": reference ?? NSNull(), "value": value ?? NSNull()] }
}

extension GitMenuItem {
    /// Nil for an item this version does not know: the Mac may be newer than the iPhone.
    init?(_ o: JSONObject) {
        let content: Content
        switch o["kind"] as? String {
        case "divider": content = .divider
        case "submenu": content = .submenu((o["items"] as? [JSONObject] ?? []).compactMap(GitMenuItem.init))
        case "action":
            guard let action = (o["action"] as? JSONObject).flatMap(GitAction.init) else { return nil }
            content = .action(action)
        default: return nil
        }
        self.init(title: o["title"] as? String ?? "", symbol: o["symbol"] as? String, isDestructive: o["isDestructive"] as? Bool ?? false, content: content)
    }
    var json: JSONObject {
        var o: JSONObject = ["title": title, "symbol": symbol ?? NSNull(), "isDestructive": isDestructive]
        switch content {
        case .divider: o["kind"] = "divider"
        case .submenu(let items): (o["kind"], o["items"]) = ("submenu", items.map(\.json))
        case .action(let action): (o["kind"], o["action"]) = ("action", action.json)
        }
        return o
    }
}

extension GitForm {
    init(_ o: JSONObject) {
        func text(_ key: String) -> String { o[key] as? String ?? "" }
        self.init(title: text("title"), text: text("text"), confirm: text("confirm"), isDestructive: o["isDestructive"] as? Bool ?? false,
                  fields: (o["fields"] as? [JSONObject] ?? []).map(Field.init), head: o["head"] as? String)
    }
    var json: JSONObject {
        ["title": title, "text": text, "confirm": confirm, "isDestructive": isDestructive, "head": head ?? NSNull(), "fields": fields.map(\.json)]
    }
}

extension GitForm.Field {
    init(_ o: JSONObject) {
        let kind: Kind = switch o["kind"] as? String {
        case "toggle": .toggle
        case "choice": .choice((o["options"] as? [JSONObject] ?? []).map { Option(value: $0["value"] as? String ?? "", label: $0["label"] as? String ?? "") })
        default: .text
        }
        self.init(id: o["id"] as? String ?? "", label: o["label"] as? String ?? "", kind: kind, value: o["value"] as? String ?? "",
                  hint: o["hint"] as? String, isRequired: o["isRequired"] as? Bool ?? false)
    }
    var json: JSONObject {
        var o: JSONObject = ["id": id, "label": label, "value": value, "hint": hint ?? NSNull(), "isRequired": isRequired]
        switch kind {
        case .text: o["kind"] = "text"
        case .toggle: o["kind"] = "toggle"
        case .choice(let options): (o["kind"], o["options"]) = ("choice", options.map { ["value": $0.value, "label": $0.label] })
        }
        return o
    }
}

extension GitOutcome {
    init(_ o: JSONObject) {
        func text(_ key: String) -> String { o[key] as? String ?? "" }
        self = switch o["kind"] as? String {
        case "copy": .copy(text("text"))
        case "open": .open(text("url"))
        case "reveal": .reveal(text("path"))
        case "message": .message(title: text("title"), text: text("text"))
        case "terminal": .terminal(program: text("program"), arguments: o["arguments"] as? [String] ?? [], directory: text("directory"))
        default: .none
        }
    }
    var json: JSONObject {
        switch self {
        case .none: ["kind": "none"]
        case .copy(let text): ["kind": "copy", "text": text]
        case .open(let url): ["kind": "open", "url": url]
        case .reveal(let path): ["kind": "reveal", "path": path]
        case .message(let title, let text): ["kind": "message", "title": title, "text": text]
        case .terminal(let program, let arguments, let directory): ["kind": "terminal", "program": program, "arguments": arguments, "directory": directory]
        }
    }
}
