import SwiftUI

struct ChatItemView: View {
    let item: ChatItem
    var isActionable = false
    var showsCopy = false
    /// An older list of things to do stays closed: the latest one replaces it.
    var isLatestChecklist = true
    let onAction: (ChatNotice.Action) -> Void

    var body: some View {
        switch item.content {
        case .user(let text, _):
            HStack {
                Spacer(minLength: 60)
                let (text, files) = MessageAttachments.split(text)
                VStack(alignment: .trailing, spacing: 6) {
                    if !(files + item.images).isEmpty { AttachmentRow(files: files + item.images, isLarge: true) }
                    if !text.isEmpty {
                        Text(text)
                            .textSelection(.enabled)
                            .padding(.horizontal, 14)
                            .padding(.vertical, 9)
                            .background(.tint.opacity(0.14), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                            .accessibilityLabel("Tu: \(text)")
                    }
                }
            }
        case .assistant(let text, let isStreaming):
            VStack(alignment: .leading, spacing: 4) {
                MarkdownText(source: text, isStreaming: isStreaming)
                    .equatable()
                if showsCopy { CopyAnswerButton(text: text) }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .contextMenu { Button("Copia risposta") { Store.copy(text) } }
        case .thinking(let text):
            ThinkingView(text: text)
        case .tool(let call):
            ToolCallView(call: call, isLatestChecklist: isLatestChecklist)
        case .notice(let notice):
            NoticeView(notice: notice, isActionable: isActionable, onAction: onAction)
        }
    }
}

/// What Claude told itself before answering, closed until asked for.
private struct ThinkingView: View {
    let text: String
    @State private var isExpanded = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Button { withAnimation(.snappy(duration: 0.2)) { isExpanded.toggle() } } label: {
                HStack(spacing: 8) {
                    Image(systemName: "brain").frame(width: 18)
                    Text("Ragionamento")
                    if !isExpanded {
                        Text(text.replacingOccurrences(of: "\n", with: " ")).foregroundStyle(.tertiary).lineLimit(1)
                    }
                    Spacer(minLength: 8)
                    Image(systemName: "chevron.right").font(.caption).foregroundStyle(.tertiary).rotationEffect(.degrees(isExpanded ? 90 : 0))
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            if isExpanded {
                MarkdownText(source: text).equatable()
                    .padding(.leading, 26)
                    .overlay(alignment: .leading) { Rectangle().fill(.separator).frame(width: 1).padding(.leading, 8) }
            }
        }
        .font(.callout)
        .foregroundStyle(.secondary)
        .padding(.horizontal, 12)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// Copies an answer and confirms it for a moment.
private struct CopyAnswerButton: View {
    let text: String
    @State private var copied = false

    var body: some View {
        Button {
            Store.copy(text)
            copied = true
            Task { try? await Task.sleep(for: .seconds(1.5)); copied = false }
        } label: {
            Image(systemName: copied ? "checkmark" : "doc.on.doc")
                .frame(minWidth: 24, minHeight: 24)
                .contentShape(Rectangle())
        }
        .buttonStyle(.borderless)
        .foregroundStyle(.secondary)
        .help(copied ? "Copiato" : "Copia risposta")
        .accessibilityLabel(copied ? "Copiato" : "Copia risposta")
    }
}

// MARK: - Actions

extension EnvironmentValues {
    /// Project of the chat on screen: its files are shown with their relative path.
    @Entry var projectPath = ""
    /// The chat on screen, to find the conversations of its agents.
    @Entry var liveChat: LiveChat?
}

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
        for folder in [project, realPath(project)] where !project.isEmpty && path.hasPrefix(folder + "/") {
            return String(path.dropFirst(folder.count + 1))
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

struct ToolCallView: View {
    let call: ToolCall
    var isLatestChecklist = true
    @Environment(\.projectPath) private var projectPath
    @State private var isExpanded = false
    @State private var showsAgent = false

    var body: some View {
        let d = ToolDescription(name: call.name, input: call.input, project: projectPath)
        // With a diff the file content is already on screen, so details are only the result.
        let checklist = isApplied ? ChecklistItem.list(tool: call.name, input: call.input) : nil
        // What is always on screen is not repeated in the details.
        let isShown = checklist != nil && isLatestChecklist || !call.details.answers.isEmpty
        let hasDetails = !isShown && (call.diff == nil || !call.result.isEmpty)
        VStack(alignment: .leading, spacing: 8) {
            if call.isAgent {
                Button { showsAgent = true } label: { header(d, showsChevron: true) }
                    .buttonStyle(.plain)
                    .accessibilityLabel(accessibilityLabel(d))
                    .accessibilityHint("Mostra la conversazione dell'agente")
                    .popover(isPresented: $showsAgent, arrowEdge: .bottom) { AgentDetail(call: call) }
            } else if hasDetails {
                Button { withAnimation(.snappy(duration: 0.2)) { isExpanded.toggle() } } label: {
                    header(d, showsChevron: true)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(accessibilityLabel(d))
                .accessibilityHint(isExpanded ? "Nasconde i dettagli" : "Mostra i dettagli")
            } else {
                header(d, showsChevron: false)
                    .accessibilityElement(children: .combine)
                    .accessibilityLabel(accessibilityLabel(d))
            }

            if let diff = call.diff {
                DiffView(diff: diff, limit: 20, isApplied: isApplied).equatable()
            }
            if let checklist, isLatestChecklist || isExpanded { ChecklistView(items: checklist) }
            if !call.details.answers.isEmpty { AnswersView(answers: call.details.answers) }
            if let widget = ToolDescription.widget(name: call.name, input: call.input), isApplied {
                HTMLCard(html: widget)
            }
            if !call.details.files.isEmpty {
                if !call.details.caption.isEmpty { Text(call.details.caption).textSelection(.enabled) }
                ForEach(call.details.files.indices, id: \.self) { SharedFileView(url: call.details.files[$0]) }
            }
            if !call.details.images.isEmpty { ResultImages(images: call.details.images) }
            if isExpanded, hasDetails, checklist == nil { details(d) }
        }
        .font(.callout)
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(.background.secondary, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    }

    @ViewBuilder private func details(_ d: ToolDescription) -> some View {
        if let code = call.details.code {
            NumberedCodeView(code: code)
        } else {
            if call.diff == nil {
                if call.name == "ExitPlanMode" {
                    MarkdownText(source: d.details).equatable()
                } else {
                    DetailText(text: d.details, language: detailLanguage)
                }
            }
            if !call.details.sources.isEmpty {
                Text("Fonti").font(.caption).foregroundStyle(.secondary)
                SourcesView(sources: call.details.sources)
            } else if !call.result.isEmpty, call.name != "ExitPlanMode" || call.outcome != .succeeded {
                Text("Risultato").font(.caption).foregroundStyle(.secondary)
                if call.name == "WebFetch", call.outcome == .succeeded, call.result.count < 20_000 {
                    MarkdownText(source: call.result).equatable()
                } else {
                    DetailText(text: call.result, language: resultLanguage, wraps: resultLanguage == nil && !hasColumns)
                }
            }
            if let output = call.details.savedOutput {
                Button("Apri l'output completo") { _ = ChatLinks.open(output, project: projectPath) }
            }
        }
    }

    /// Lines of a terminal or of a search, which would lose their shape on a new line.
    private var hasColumns: Bool { ["Bash", "BashOutput", "TaskOutput", "Grep", "Glob", "Read", "Edit", "Write"].contains(call.name) }

    /// Connectors often answer with JSON.
    private var resultLanguage: CodeLanguage? {
        guard let first = call.result.first, first == "{" || first == "[", call.name != "Bash" else { return nil }
        return CodeLanguage(label: "json")
    }

    private func header(_ d: ToolDescription, showsChevron: Bool) -> some View {
        // The diff shows the same file, so the summary would repeat its path.
        let sameFile = call.diff.map { ToolDescription.displayPath($0.path, project: projectPath) == d.summary } ?? false
        return HStack(spacing: 8) {
            Image(systemName: d.symbol).frame(width: 18).foregroundStyle(.secondary)
            Text(d.title).fontWeight(.medium)
            if !sameFile {
                Text(d.summary.replacingOccurrences(of: "\n", with: " "))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            Spacer(minLength: 8)
            outcome
            if showsChevron {
                Image(systemName: "chevron.right")
                    .font(.caption)
                    .foregroundStyle(.tertiary)
                    .rotationEffect(.degrees(isExpanded ? 90 : 0))
            }
        }
        .contentShape(Rectangle())
    }

    private func accessibilityLabel(_ d: ToolDescription) -> String {
        "\(d.title), \(d.summary), \(outcomeLabel)"
    }

    private var isApplied: Bool {
        switch call.outcome {
        case .failed, .denied, .interrupted: false
        case .running, .succeeded: true
        }
    }

    /// Language of the details, when they hold code or structured text.
    private var detailLanguage: CodeLanguage? {
        switch call.name {
        case "Bash": CodeLanguage(label: "shell")
        case "Write": (call.input["file_path"] as? String).flatMap { CodeLanguage(path: $0) }
        case "NotebookEdit": CodeLanguage(label: "python")
        case "Edit", "Read", "ExitPlanMode", "SendMessage": nil
        default: CodeLanguage(label: "json")
        }
    }

    private var outcomeLabel: String {
        switch call.shownOutcome {
        case .running: call.isBackgroundShell ? "in background" : "in corso"
        case .succeeded: "riuscita"
        case .failed: "non riuscita"
        case .denied: "rifiutata"
        case .interrupted: "interrotta"
        }
    }

    @ViewBuilder private var outcome: some View {
        if call.isBackgroundShell, call.shownOutcome == .running {
            Text("In background").font(.caption).foregroundStyle(.secondary)
        } else {
            switch call.shownOutcome {
            case .running: ProgressView().controlSize(.small)
            case .succeeded: Image(systemName: "checkmark").foregroundStyle(.green)
            case .failed: Text("Non riuscita").font(.caption).foregroundStyle(.red)
            case .denied: Text("Rifiutata").font(.caption).foregroundStyle(.secondary)
            case .interrupted: Text("Interrotta").font(.caption).foregroundStyle(.secondary)
            }
        }
    }
}

/// The pictures an action gave back, such as screenshots: one as it is, several side by side.
private struct ResultImages: View {
    let images: [URL]
    @State private var showsAll = false
    private static let shown = 6

    var body: some View {
        if images.count == 1 {
            PictureView(url: images[0])
        } else {
            // By position: an action may give back the same picture twice.
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 150, maximum: 220), spacing: 8, alignment: .topLeading)], alignment: .leading, spacing: 8) {
                ForEach((showsAll ? images : Array(images.prefix(Self.shown))).indices, id: \.self) { PictureView(url: images[$0], maxHeight: 130) }
            }
            if images.count > Self.shown {
                Button(showsAll ? "Mostra meno" : "Mostra tutte le \(images.count) immagini") { showsAll.toggle() }
                    .buttonStyle(.borderless)
                    .font(.caption)
            }
        }
    }
}

/// Output, code or plain text of an action. Asking for consent sets `maxHeight`, so that nothing is left out of sight.
struct DetailText: View {
    let text: String
    var maxHeight: CGFloat?
    var language: CodeLanguage?
    var wraps = false
    @State private var colored: AttributedString?

    var body: some View {
        let (clip, isCut) = TextPanel.clipped(text)
        TextPanel(text: colored ?? AttributedString(clip), wraps: wraps, isCut: isCut, maxHeight: maxHeight)
            .task(id: text) {
                colored = nil
                let hasCodes = language == nil && AnsiText.hasCodes(clip)
                guard language != nil || hasCodes else { return }
                colored = await Task.detached(priority: .userInitiated) {
                    hasCodes ? AnsiText.attributed(clip) : Highlighter.attributed(clip, language: language)
                }.value
            }
    }
}

struct NoticeView: View {
    let notice: ChatNotice
    var isActionable = false
    let onAction: (ChatNotice.Action) -> Void

    var body: some View {
        switch notice.kind {
        case .interruption:
            Text(notice.text).font(.callout).foregroundStyle(.secondary)
        case .info:
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Image(systemName: "info.circle")
                if notice.text.count > 600 || notice.text.count(where: \.isNewline) > 8 {
                    DetailText(text: notice.text)
                } else {
                    Text(AnsiText.hasCodes(notice.text) ? AnsiText.attributed(notice.text) : AttributedString(notice.text))
                        .textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .font(.callout)
            .foregroundStyle(.secondary)
        case .compaction:
            HStack(spacing: 10) {
                Rectangle().fill(.separator).frame(height: 1)
                Label(notice.text, systemImage: "arrow.down.right.and.arrow.up.left")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .layoutPriority(1)
                Rectangle().fill(.separator).frame(height: 1)
            }
            .padding(.vertical, 4)
        case .error, .limit:
            let tint: Color = notice.kind == .error ? .red : .orange
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Image(systemName: notice.kind == .error ? "xmark.octagon" : "exclamationmark.triangle").foregroundStyle(tint)
                Text(notice.text).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 8)
                if isActionable, let action = notice.action {
                    Button(label(action)) { onAction(action) }
                }
            }
            .padding(12)
            .background(tint.opacity(0.1), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        }
    }

    private func label(_ action: ChatNotice.Action) -> String {
        switch action {
        case .retry: "Invia di nuovo"
        case .reopen: "Riprendi"
        case .login: "Accedi nel terminale"
        case .openSettings: "Apri Impostazioni"
        }
    }
}
