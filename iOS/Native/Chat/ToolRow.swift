import SwiftUI

/// An action of the conversation as the Mac sends it: a header, then what is open of it.
/// What opens by itself and what waits for a tap follows the Mac: the latest list of things to do is always open.
struct ToolRow: View {
    let tool: RemoteTool
    /// Id of the element: needed to ask the Mac for a text that arrived cut.
    let item: String
    var isLatestChecklist = true
    @Environment(AppModel.self) private var model
    @Environment(\.macSession) private var session
    @Environment(\.chatPlace) private var place
    @State private var isExpanded = false
    @State private var showsAllImages = false
    @ScaledMetric(relativeTo: .callout) private var symbolWidth: CGFloat = 20

    private static let imageExtensions: Set<String> = ["png", "jpg", "jpeg", "gif", "webp"]
    private static let gridLimit = 6

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if hasDetails {
                Button { withAnimation(.calm(.snappy(duration: 0.2))) { isExpanded.toggle() } } label: { header(showsChevron: true) }
                    .buttonStyle(.plain)
                    .accessibilityLabel(accessibilityLabel)
                    .accessibilityHint(isExpanded ? "Nasconde i dettagli" : "Mostra i dettagli")
            } else {
                header(showsChevron: false)
                    .accessibilityElement(children: .combine)
                    .accessibilityLabel(accessibilityLabel)
            }

            if let diff = tool.diff {
                DiffView(diff: diff, isApplied: isApplied).equatable()
            }
            if let checklist, isLatestChecklist || isExpanded {
                ChecklistView(items: checklist)
            }
            if !tool.answers.isEmpty {
                AnswersView(answers: tool.answers)
            }
            files
            images
            if let widget = tool.widget, isApplied {
                // HTML written by Claude is never drawn here: only its code.
                DisclosureGroup("Pagina HTML: si vede solo come codice") {
                    DetailText(text: widget, language: CodeLanguage(label: "html"))
                }
                .frame(minHeight: 44, alignment: .leading)
            }
            if isExpanded, hasDetails, checklist == nil {
                details
            }
            job
        }
        .font(.callout)
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(.background.secondary, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    }

    /// What an agent or a command in the background does is not in the conversation.
    @ViewBuilder private var job: some View {
        if let background = tool.background, let session, case .chat(let project, let chat) = place {
            Button(background == .agent ? "Mostra il lavoro dell'agente" : "Mostra l'output del comando") {
                model.path.append(Place(mac: session.id, view: background == .agent ? .agent(project: project, chat: chat, item: item) : .shell(project: project, chat: chat, item: item)))
            }
            .buttonStyle(.borderless)
            .frame(minHeight: 44, alignment: .leading)
        }
    }

    // MARK: Header

    private func header(showsChevron: Bool) -> some View {
        // On a narrow screen the summary goes under the title instead of beside it.
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 8) {
                symbol
                titleText
                summaryText
                Spacer(minLength: 8)
                trailing(showsChevron: showsChevron)
            }
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 8) {
                    symbol
                    titleText
                    Spacer(minLength: 8)
                    trailing(showsChevron: showsChevron)
                }
                summaryText.padding(.leading, symbolWidth + 8)
            }
        }
        .frame(minHeight: 44)
        .contentShape(Rectangle())
    }

    private var symbol: some View {
        Image(systemName: tool.symbol).frame(width: symbolWidth).foregroundStyle(.secondary)
    }

    private var titleText: some View {
        Text(tool.title).fontWeight(.medium)
    }

    /// Not shown when the diff below already names the same file.
    private var summary: String? {
        let text = tool.summary.replacingOccurrences(of: "\n", with: " ")
        return text.isEmpty || text == tool.diff?.shownPath ? nil : text
    }

    @ViewBuilder private var summaryText: some View {
        if let summary {
            Text(summary).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
        }
    }

    @ViewBuilder private func trailing(showsChevron: Bool) -> some View {
        if let actions = tool.actions {
            Text(Self.actionsText(actions)).font(.caption).foregroundStyle(.secondary)
        }
        outcome
        if showsChevron {
            Image(systemName: "chevron.right")
                .font(.caption)
                .foregroundStyle(.tertiary)
                .rotationEffect(.degrees(isExpanded ? 90 : 0))
        }
    }

    @ViewBuilder private var outcome: some View {
        if tool.background != nil, tool.outcome == .running {
            Text("In background").font(.caption).foregroundStyle(.secondary)
        } else {
            switch tool.outcome {
            case .running: ProgressView().controlSize(.small)
            case .succeeded: Image(systemName: "checkmark").foregroundStyle(.green)
            case .failed: Text("Non riuscita").font(.caption).foregroundStyle(.red)
            case .denied: Text("Rifiutata").font(.caption).foregroundStyle(.secondary)
            case .interrupted: Text("Interrotta").font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    private var accessibilityLabel: String {
        [tool.title, summary, outcomeLabel].compactMap { $0 }.joined(separator: ", ")
    }

    private var outcomeLabel: String {
        switch tool.outcome {
        case .running: tool.background != nil ? "in background" : "in corso"
        case .succeeded: "riuscita"
        case .failed: "non riuscita"
        case .denied: "rifiutata"
        case .interrupted: "interrotta"
        }
    }

    private static func actionsText(_ count: Int) -> String {
        "\(count) " + (count == 1 ? "azione" : "azioni")
    }

    // MARK: What is open

    private var isApplied: Bool { tool.outcome == .running || tool.outcome == .succeeded }

    /// The list of things to do, once the action is applied; nil when there is none.
    private var checklist: [ChecklistItem]? {
        isApplied ? tool.checklist.flatMap { $0.isEmpty ? nil : $0 } : nil
    }

    /// What is always on screen is not repeated in the details.
    private var hasDetails: Bool {
        let isShown = (checklist != nil && isLatestChecklist) || !tool.answers.isEmpty
        return !isShown && (tool.diff == nil || !tool.result.isEmpty)
    }

    @ViewBuilder private var files: some View {
        if !tool.files.isEmpty {
            if !tool.caption.isEmpty {
                Text(tool.caption).textSelection(.enabled)
            }
            ForEach(tool.files, id: \.self) { path in
                if Self.isPicture(path) {
                    RemotePicture(path: path)
                } else {
                    Label(URL(fileURLWithPath: path).lastPathComponent, systemImage: "doc")
                }
            }
        }
    }

    private static func isPicture(_ path: String) -> Bool {
        imageExtensions.contains(URL(fileURLWithPath: path).pathExtension.lowercased())
    }

    @ViewBuilder private var images: some View {
        if let path = tool.images.first, tool.images.count == 1 {
            RemotePicture(path: path)
        } else if tool.images.count > 1 {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 130), spacing: 8)], spacing: 8) {
                ForEach(showsAllImages ? tool.images : Array(tool.images.prefix(Self.gridLimit)), id: \.self) { path in
                    RemotePicture(path: path)
                }
            }
            if tool.images.count > Self.gridLimit {
                Button(showsAllImages ? "Mostra meno" : "Mostra tutte le \(tool.images.count) immagini") {
                    showsAllImages.toggle()
                }
                .buttonStyle(.borderless)
                .frame(minHeight: 44, alignment: .leading)
            }
        }
    }

    // MARK: Details

    @ViewBuilder private var details: some View {
        if let code = tool.code {
            NumberedCodeView(code: code)
            whole("code", code.text)
        } else {
            if tool.diff == nil {
                if tool.name == "ExitPlanMode" {
                    MarkdownText(source: tool.details).equatable()
                } else {
                    DetailText(text: tool.details, language: detailLanguage)
                }
                whole("details", tool.details)
            }
            if !tool.sources.isEmpty {
                Text("Fonti").font(.caption).foregroundStyle(.secondary)
                SourcesView(sources: tool.sources)
            } else if !tool.result.isEmpty, tool.name != "ExitPlanMode" || tool.outcome != .succeeded {
                Text("Risultato").font(.caption).foregroundStyle(.secondary)
                result
                whole("result", tool.result)
            }
            if tool.savedOutput != nil {
                Text("L'output completo è salvato sul Mac.").font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    @ViewBuilder private var result: some View {
        if tool.name == "WebFetch", tool.outcome == .succeeded, tool.result.count < RemoteTool.longest {
            MarkdownText(source: tool.result).equatable()
        } else {
            DetailText(text: tool.result, language: resultLanguage, wraps: resultLanguage == nil && !hasColumns)
        }
    }

    /// Only a text the Mac cut needs the button: the rest is already whole.
    @ViewBuilder private func whole(_ key: String, _ text: String) -> some View {
        if text.count > RemoteTool.longest {
            WholeTextButton(key: key, item: item, title: tool.title)
        }
    }

    /// Lines of a terminal or of a search, which would lose their shape on a new line.
    private var hasColumns: Bool {
        ["Bash", "BashOutput", "TaskOutput", "Grep", "Glob", "Read", "Edit", "Write"].contains(tool.name)
    }

    /// Connectors often answer with JSON.
    private var resultLanguage: CodeLanguage? {
        guard let first = tool.result.first, first == "{" || first == "[", tool.name != "Bash" else { return nil }
        return CodeLanguage(label: "json")
    }

    /// Language of the details, when they hold code or structured text.
    private var detailLanguage: CodeLanguage? {
        switch tool.name {
        case "Bash": CodeLanguage(label: "shell")
        case "Write": tool.diff.flatMap { CodeLanguage(path: $0.path) }
        case "NotebookEdit": CodeLanguage(label: "python")
        case "Edit", "Read", "ExitPlanMode", "SendMessage": nil
        default: CodeLanguage(label: "json")
        }
    }
}

/// Asks the Mac for the whole of a text that arrived cut. It opens in a sheet, as it may be megabytes long.
private struct WholeTextButton: View {
    private enum Phase { case idle, loading, missing }

    /// What the sheet shows, once the Mac has answered.
    private struct WholeText: Identifiable {
        let id = UUID()
        let text: String
    }

    let key: String, item: String, title: String
    @Environment(\.macSession) private var session
    @State private var phase = Phase.idle
    @State private var whole: WholeText?

    var body: some View {
        Group {
            switch phase {
            case .idle:
                Button("Carica il testo intero", action: load)
                    .buttonStyle(.borderless)
            case .loading:
                ProgressView().accessibilityLabel("Caricamento del testo")
            case .missing:
                Text("Testo non disponibile.").foregroundStyle(.secondary)
            }
        }
        .font(.caption)
        .frame(minHeight: 44, alignment: .leading)
        .sheet(item: $whole) { SelectableTextSheet(title: title, text: $0.text, isCode: true) }
    }

    private func load() {
        guard let session else {
            phase = .missing
            return
        }
        phase = .loading
        Task {
            if let text = await session.wholeText(key, of: item) {
                whole = WholeText(text: text)
                phase = .idle
            } else {
                phase = .missing
            }
        }
    }
}
