import Foundation

/// What an action does, in one line and in full.
struct ToolDescription {
    let title: String
    let summary: String
    let symbol: String
    let details: String

    init(name: String, input: JSONObject, project: String) {
        func value(_ key: String) -> String? { input[key] as? String }
        let file = (value("file_path") ?? value("notebook_path")).map { Self.displayPath($0, project: project) }
        switch name {
        case "Bash":
            title = "Comando"; symbol = "terminal"
            summary = value("command") ?? ""; details = value("command") ?? ""
        case "Read":
            title = "Lettura"; symbol = "doc.text"; summary = file ?? ""; details = file ?? ""
        case "Write":
            title = "Scrittura"; symbol = "square.and.pencil"; summary = file ?? ""
            details = "\(file ?? "")\n\n\(value("content") ?? "")"
        case "Edit":
            title = "Modifica"; symbol = "square.and.pencil"; summary = file ?? ""
            details = "\(file ?? "")\n\n" + Self.lines(value("old_string"), prefix: "- ") + "\n" + Self.lines(value("new_string"), prefix: "+ ")
        case "Glob", "Grep":
            title = "Ricerca"; symbol = "magnifyingglass"; summary = value("pattern") ?? ""; details = Self.json(input)
        case "WebFetch", "WebSearch":
            title = "Web"; symbol = "globe"; summary = value("url") ?? value("query") ?? ""; details = Self.json(input)
        case "Task", "Agent":
            title = "Agente"; symbol = "person.2"; summary = value("description") ?? ""; details = Self.json(input)
        case "AskUserQuestion":
            title = "Domanda"; symbol = "questionmark.bubble"
            summary = (input["questions"] as? [JSONObject])?.first?["question"] as? String ?? ""; details = Self.json(input)
        case "ExitPlanMode":
            title = "Piano"; symbol = "list.bullet"; summary = "Proposta di piano"; details = value("plan") ?? Self.json(input)
        case "NotebookEdit":
            title = "Modifica del notebook"; symbol = "square.and.pencil"; summary = file ?? ""; details = value("new_source") ?? ""
        case "Skill":
            title = "Skill"; symbol = "sparkles"; summary = value("skill") ?? ""; details = Self.json(input)
        case "ToolSearch":
            title = "Ricerca di strumenti"; symbol = "magnifyingglass"; summary = value("query") ?? ""; details = Self.json(input)
        case "TodoWrite", "TaskCreate", "TaskUpdate", "TaskList", "TaskGet", "mcp__ccd_turn__update_plan":
            title = "Attività"; symbol = "checklist"
            summary = ChecklistItem.list(tool: name, input: input).map { l in "\(l.count { $0.state == .done }) di \(l.count) completate" } ?? value("subject") ?? ""; details = Self.json(input)
        case "SendUserFile":
            title = "File per te"; symbol = "paperclip"
            summary = (input["files"] as? [String] ?? []).map { ($0 as NSString).lastPathComponent }.joined(separator: ", ")
            details = Self.json(input)
        case "SendMessage":
            title = "Messaggio a un agente"; symbol = "paperplane"; summary = value("summary") ?? value("to") ?? ""; details = value("message") ?? Self.json(input)
        case "Artifact":
            title = "Artifact"; symbol = "doc.richtext"; summary = value("description") ?? value("action") ?? ""; details = Self.json(input)
        case "BashOutput", "TaskOutput", "KillShell", "TaskStop", "Monitor":
            title = "Comando in background"; symbol = "terminal"; summary = value("description") ?? ""; details = Self.json(input)
        case _ where Self.widget(name: name, input: input) != nil:
            title = "Contenuto interattivo"; symbol = "macwindow"; summary = value("title")?.replacingOccurrences(of: "_", with: " ") ?? ""; details = Self.json(input)
        case _ where name.hasPrefix("mcp__"):
            // mcp__server__tool
            let parts = name.dropFirst(5).components(separatedBy: "__")
            let tool = parts.dropFirst().joined(separator: " ").replacingOccurrences(of: "_", with: " ")
            title = tool.isEmpty ? name : tool.prefix(1).uppercased() + tool.dropFirst(); symbol = "puzzlepiece.extension"
            summary = value("description") ?? value("title") ?? parts[0].replacingOccurrences(of: "_", with: " "); details = Self.json(input)
        default:
            title = name; symbol = "gearshape"; summary = value("description") ?? ""; details = Self.json(input)
        }
    }

    /// The page some tools draw in the conversation instead of answering.
    static func widget(name: String, input: JSONObject) -> String? {
        name.hasSuffix("show_widget") ? input["widget_code"] as? String : nil
    }

    static func displayPath(_ path: String, project: String) -> String {
        for folder in [project, realPath(project)] {
            if !project.isEmpty, let inside = Paths.relative(path, to: folder) { return inside }
        }
        return (path as NSString).abbreviatingWithTildeInPath
    }

    private static func lines(_ text: String?, prefix: String) -> String {
        (text ?? "").components(separatedBy: "\n").map { prefix + $0 }.joined(separator: "\n")
    }

    static func json(_ object: JSONObject) -> String {
        (try? JSONSerialization.data(withJSONObject: object, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]))
            .map { String(decoding: $0, as: UTF8.self) } ?? ""
    }
}
