import SwiftUI

struct ChatItemView: View {
    let item: ChatItem
    var isActionable = false
    var showsCopy = false
    let onAction: (ChatNotice.Action) -> Void

    var body: some View {
        switch item.content {
        case .user(let text, _):
            HStack {
                Spacer(minLength: 60)
                let (text, files) = MessageAttachments.split(text)
                VStack(alignment: .trailing, spacing: 6) {
                    if !files.isEmpty { AttachmentRow(files: files, isLarge: true) }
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
        case .tool(let call):
            ToolCallView(call: call)
        case .notice(let notice):
            NoticeView(notice: notice, isActionable: isActionable, onAction: onAction)
        }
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
        default:
            title = name; symbol = "gearshape"; summary = value("description") ?? ""; details = Self.json(input)
        }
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
    @Environment(\.projectPath) private var projectPath
    @State private var isExpanded = false
    @State private var showsAgent = false

    var body: some View {
        let d = ToolDescription(name: call.name, input: call.input, project: projectPath)
        // With a diff the file content is already on screen, so details are only the result.
        let hasDetails = call.diff == nil || !call.result.isEmpty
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
            if isExpanded {
                if call.diff == nil {
                    DetailText(text: d.details, language: detailLanguage)
                }
                if !call.result.isEmpty {
                    Text("Risultato").font(.caption).foregroundStyle(.secondary)
                    DetailText(text: call.result)
                }
            }
        }
        .font(.callout)
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(.background.secondary, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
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
        case "Edit", "Read", "ExitPlanMode": nil
        default: CodeLanguage(label: "json")
        }
    }

    private var outcomeLabel: String {
        switch call.shownOutcome {
        case .running: "in corso"
        case .succeeded: "riuscita"
        case .failed: "non riuscita"
        case .denied: "rifiutata"
        case .interrupted: "interrotta"
        }
    }

    @ViewBuilder private var outcome: some View {
        switch call.shownOutcome {
        case .running: ProgressView().controlSize(.small)
        case .succeeded: Image(systemName: "checkmark").foregroundStyle(.green)
        case .failed: Text("Non riuscita").font(.caption).foregroundStyle(.red)
        case .denied: Text("Rifiutata").font(.caption).foregroundStyle(.secondary)
        case .interrupted: Text("Interrotta").font(.caption).foregroundStyle(.secondary)
        }
    }
}

/// Long content in a limited space; huge results are cut, because laying them out would block the window.
struct DetailText: View {
    let text: String
    var maxHeight: CGFloat = 240
    var language: CodeLanguage?
    @State private var colored: AttributedString?
    private static let limit = 20_000

    private static func clipped(_ text: String) -> String {
        text.count > limit ? String(text.prefix(limit)) + "\n… (testo troncato)" : text
    }

    var body: some View {
        ScrollView([.vertical, .horizontal]) {
            Text(colored ?? AttributedString(Self.clipped(text)))
                .font(.system(.caption, design: .monospaced))
                .textSelection(.enabled)
                .padding(8)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .defaultScrollAnchor(.topLeading) // short text would be centered
        .frame(maxHeight: maxHeight)
        .fixedSize(horizontal: false, vertical: true)
        .background(.quaternary.opacity(0.4), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
        .task(id: text) {
            colored = nil
            guard let language else { return }
            let clip = Self.clipped(text)
            colored = await Task.detached(priority: .userInitiated) {
                Highlighter.attributed(clip, language: language)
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
