import SwiftUI

/// The agents and the commands in the background, at work or just finished, above the text field. A click shows what each one is doing.
struct AgentStrip: View {
    let calls: [ToolCall]

    var body: some View {
        if !calls.isEmpty {
            ScrollView(.horizontal) {
                HStack(spacing: 6) {
                    ForEach(calls, id: \.id) { call in
                        if call.isAgent { AgentChip(call: call) } else { ShellChip(call: call) }
                    }
                }
                .padding(.vertical, 4)
            }
            .scrollIndicators(.never)
            .scrollClipDisabled()
            .padding(.horizontal, 16)
            .frame(maxWidth: 892)
        }
    }
}

private struct AgentChip: View {
    let call: ToolCall
    @State private var isOpen = false

    var body: some View {
        Button { isOpen.toggle() } label: {
            HStack(spacing: 6) {
                AgentSymbol(outcome: call.shownOutcome)
                Text(chipTitle(call.agentTitle)).lineLimit(1)
            }
            .chipAppearance(isOpen: isOpen)
        }
        .buttonStyle(.plain)
        .help("\(call.agentTitle): \(call.agentStatus)")
        .accessibilityLabel("Agente \(call.agentTitle), \(call.agentStatus)")
        .popover(isPresented: $isOpen, arrowEdge: .top) { AgentDetail(call: call) }
    }
}

private struct ShellChip: View {
    let call: ToolCall
    @State private var isOpen = false

    var body: some View {
        Button { isOpen.toggle() } label: {
            HStack(spacing: 6) {
                AgentSymbol(outcome: call.shownOutcome)
                Image(systemName: "terminal").foregroundStyle(.secondary)
                Text(chipTitle(call.shellTitle)).lineLimit(1)
            }
            .chipAppearance(isOpen: isOpen)
        }
        .buttonStyle(.plain)
        .help("\(call.shellTitle): \(call.shellStatus)")
        .accessibilityLabel("Comando \(call.shellTitle), \(call.shellStatus)")
        .popover(isPresented: $isOpen, arrowEdge: .top) { ShellDetail(call: call) }
    }
}

/// The look shared by the chips above the text field: a capsule that is outlined while its popover is open.
extension View {
    func chipAppearance(isOpen: Bool) -> some View {
        self
            .font(.callout)
            .padding(.horizontal, 11)
            .padding(.vertical, 6)
            // The same look as the box below.
            .background(.background.secondary, in: Capsule())
            .overlay(Capsule().strokeBorder(isOpen ? AnyShapeStyle(.tint) : AnyShapeStyle(.separator)))
            .contentShape(Capsule())
    }
}

/// Long titles are cut in the chips, the full text is in the popover.
func chipTitle(_ title: String) -> String {
    title.count > 36 ? String(title.prefix(35)) + "…" : title
}

struct AgentSymbol: View {
    let outcome: ToolCall.Outcome

    var body: some View {
        Group {
            switch outcome {
            case .running: ProgressView().controlSize(.mini)
            case .succeeded: Image(systemName: "checkmark").foregroundStyle(.green)
            case .failed: Image(systemName: "xmark").foregroundStyle(.red)
            case .denied, .interrupted: Image(systemName: "stop.fill").foregroundStyle(.secondary)
            }
        }
        .frame(width: 14, height: 14)
    }
}

private extension ToolCall {
    var agentTitle: String {
        guard let text = input["description"] as? String, !text.isEmpty else { return "Agente" }
        return text
    }

    var agentStatus: String {
        let status = switch shownOutcome {
        case .running: "al lavoro"
        case .succeeded: "ha finito"
        case .failed: "non riuscito"
        case .denied: "rifiutato"
        case .interrupted: "interrotto"
        }
        guard let actions = agent?.actions, actions > 0 else { return status }
        return "\(status), \(actions == 1 ? "1 azione" : "\(actions) azioni")"
    }
}

// MARK: - Conversation of an agent

/// Read from the file Claude Code writes, so it is the same during the work and in saved chats.
struct AgentDetail: View {
    let call: ToolCall
    @Environment(\.liveChat) private var chat
    @State private var page: Page?
    @State private var minimum = 80
    @State private var isAtBottom = true

    private struct Page {
        var file: URL
        var size: Int
        var minimum: Int
        var isRunning: Bool
        var items: [ChatItem]
        var hasMore: Bool
    }

    private struct Request: Equatable {
        var isRunning: Bool
        var minimum: Int
    }

    private var isRunning: Bool { call.shownOutcome == .running }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                AgentSymbol(outcome: call.shownOutcome)
                VStack(alignment: .leading, spacing: 1) {
                    Text(call.agentTitle).font(.headline).lineLimit(2)
                    Text("\(call.input["subagent_type"] as? String ?? "general-purpose") · \(call.agentStatus)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            .padding(14)
            Divider()
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 14) {
                    if let page {
                        if page.hasMore {
                            Button("Mostra i messaggi precedenti") { minimum += 200 }
                                .frame(maxWidth: .infinity)
                        }
                        let checklistID = page.items.latestChecklistID
                        ForEach(page.items) { item in
                            // Here Claude is the one who writes to the agent, not the user.
                            if case .user(let text, _) = item.content {
                                AgentInstructions(text: text)
                            } else {
                                ChatItemView(item: item, isLatestChecklist: item.id == checklistID) { _ in }
                            }
                        }
                    } else {
                        // Not written yet, or deleted by Claude Code: what the chat itself knows.
                        if let prompt = call.input["prompt"] as? String { AgentInstructions(text: prompt) }
                        if !isRunning, !call.result.isEmpty { DetailText(text: call.result, wraps: true) }
                    }
                    if isRunning { ProgressView().controlSize(.small) }
                }
                .padding(14)
            }
            .defaultScrollAnchor(.top, for: .alignment)
            .defaultScrollAnchor(.bottom, for: .initialOffset)
            .defaultScrollAnchor(isAtBottom ? .bottom : .top, for: .sizeChanges)
            .onScrollGeometryChange(for: Bool.self) { $0.contentSize.height - $0.visibleRect.maxY < 40 } action: { isAtBottom = $1 }
        }
        .frame(width: 520, height: 460)
        .task(id: Request(isRunning: isRunning, minimum: minimum)) {
            await refresh()
            while isRunning, !Task.isCancelled {
                try? await Task.sleep(for: .seconds(1))
                await refresh()
            }
        }
    }

    /// Reads the file again only if something changed.
    private func refresh() async {
        guard let session = chat?.transcriptURL else { return }
        let id = call.id, known = page, minimum = minimum, isRunning = isRunning
        let new = await Task.detached(priority: .userInitiated) { () -> Page? in
            guard let file = known?.file ?? TranscriptReader.agentURL(startedBy: id, session: session),
                  let size = (try? FileManager.default.attributesOfItem(atPath: file.path))?[.size] as? Int else { return nil }
            if let known, known.size == size, known.minimum == minimum, known.isRunning == isRunning { return nil }
            guard let read = TranscriptReader(url: file, isAgent: true, isRunning: isRunning)?.previousPage(minimum: minimum) else { return nil }
            return Page(file: file, size: size, minimum: minimum, isRunning: isRunning, items: read.items, hasMore: read.hasMore)
        }.value
        if let new, !Task.isCancelled { page = new }
    }
}

private struct AgentInstructions: View {
    let text: String
    @State private var isExpanded = false

    var body: some View {
        DisclosureGroup("Istruzioni di Claude", isExpanded: $isExpanded) {
            DetailText(text: text, wraps: true).padding(.top, 6)
        }
        .font(.callout)
    }
}
