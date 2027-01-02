import SwiftUI

// Agents and commands in the background, as the Mac reports them. The phone only shows what the Mac decides.

/// The agents and the commands in the background, above the conversation. Nothing while there are none.
struct JobStrip: View {
    let jobs: [RemoteChatFields.Job]
    let onOpen: (RemoteChatFields.Job) -> Void

    var body: some View {
        if !jobs.isEmpty {
            ScrollView(.horizontal) {
                HStack(spacing: 8) {
                    ForEach(jobs) { job in
                        Button { onOpen(job) } label: {
                            HStack(spacing: 6) {
                                OutcomeSign(outcome: job.outcome)
                                // A command has no face of its own: the icon tells it apart from an agent.
                                if !job.isAgent { Image(systemName: "terminal").foregroundStyle(.secondary) }
                                Text(Self.shortTitle(job.title)).lineLimit(1)
                            }
                            .font(.callout)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 8)
                            // A touch target of at least 44 points, whatever the text size.
                            .frame(minHeight: 44)
                            .background(.background.secondary, in: Capsule())
                            .overlay(Capsule().strokeBorder(.separator))
                            .contentShape(Capsule())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("\(job.isAgent ? "Agente" : "Comando") \(job.title), \(job.status)")
                    }
                }
            }
            .scrollIndicators(.never)
        }
    }

    /// Long titles are cut here; VoiceOver reads the whole one from the label.
    private static func shortTitle(_ title: String) -> String {
        title.count > 36 ? String(title.prefix(35)) + "…" : title
    }
}

/// The state of an agent or a command: a spinner while it runs, then what became of it.
struct OutcomeSign: View {
    let outcome: RemoteTool.Outcome

    var body: some View {
        Group {
            switch outcome {
            case .running: ProgressView().controlSize(.small)
            case .succeeded: Image(systemName: "checkmark").foregroundStyle(.green)
            case .failed: Image(systemName: "xmark").foregroundStyle(.red)
            case .denied, .interrupted: Image(systemName: "stop.fill").foregroundStyle(.secondary)
            }
        }
        // The words next to it already say the state to VoiceOver.
        .accessibilityHidden(true)
    }
}

/// The conversation of an agent, read only: Claude writes to it, the user only follows it.
struct AgentView: View {
    let session: MacSession
    let view: RemoteView
    /// What was on screen, until the same conversation arrives again: coming back to it must not empty it.
    @State private var kept: RemoteChat?

    private var current: RemoteChat? { session.view == view ? session.chat : nil }
    private var chat: RemoteChat? { current?.isLoaded == true ? current : kept ?? current }
    private var project: String { session.overview?.projects[view.project]?.name ?? "" }
    private var title: String { chat?.fields.title ?? "Agente" }

    var body: some View {
        Group {
            if let reason = session.goneReason, session.view == view {
                ContentUnavailableView {
                    Label("Contenuto non disponibile", systemImage: "exclamationmark.triangle")
                } description: { Text(reason) } actions: {
                    Button("Riprova") { session.reload() }.buttonStyle(.bordered)
                }
            } else if let chat, chat.isLoaded {
                ConversationList(chat: chat, canShowOlder: session.canShowOlder) { session.showOlder() }
            } else if session.isLinked || session.state == .opening {
                ProgressView("Apertura dell'agente…").frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                Color.clear // the bar above says why
            }
        }
        .safeAreaInset(edge: .top, spacing: 0) { LinkBar(session: session) }
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
        .navigationSubtitle(subtitle)
        .environment(\.macSession, session)
        .environment(\.projectID, view.project)
        .environment(\.openURL, OpenURLAction { url in
            // Claude writes the links: nothing but pages and mail may leave the app.
            ["http", "https", "mailto"].contains(url.scheme?.lowercased() ?? "") ? .systemAction : .discarded
        })
        .onChange(of: current?.isLoaded, initial: true) { if current?.isLoaded == true { kept = current } }
    }

    /// The state of the agent comes first, as the Mac words it: the rest says where it is.
    private var subtitle: String {
        [chat?.fields.status, project, session.name].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · ")
    }
}

/// The command in the background, its output as far as the Mac has it, and a way to stop it while it runs.
struct ShellView: View {
    let session: MacSession
    let view: RemoteView
    @Environment(AppModel.self) private var model
    /// What was on screen, until the same command arrives again: coming back to it must not empty it.
    @State private var kept: RemoteShell?
    /// The output with its colours, computed off the main actor for the text it was made from.
    @State private var styled: Styled?
    @State private var isExpanded = false
    @State private var isAtBottom = true

    private struct Styled {
        let source: String
        let text: AttributedString
    }

    private var current: RemoteShell? { session.view == view ? session.shell : nil }
    private var shell: RemoteShell? { current?.isLoaded == true ? current : kept ?? current }
    private var project: String { session.overview?.projects[view.project]?.name ?? "" }
    private var title: String { shell.map { $0.title.isEmpty ? "Comando" : $0.title } ?? "Comando" }

    /// The chat and the item of the command, as the Mac names them when it is asked to stop it.
    private var target: (chat: String, item: String) {
        if case .shell(_, let chat, let item) = view { return (chat, item) }
        return ("", "")
    }

    var body: some View {
        Group {
            if let reason = session.goneReason, session.view == view {
                ContentUnavailableView {
                    Label("Contenuto non disponibile", systemImage: "exclamationmark.triangle")
                } description: { Text(reason) } actions: {
                    Button("Riprova") { session.reload() }.buttonStyle(.bordered)
                }
            } else if let shell, shell.isLoaded {
                content(shell)
            } else if session.isLinked || session.state == .opening {
                ProgressView("Apertura del comando…").frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                Color.clear // the bar above says why
            }
        }
        .safeAreaInset(edge: .top, spacing: 0) { LinkBar(session: session) }
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
        .navigationSubtitle([project, session.name].filter { !$0.isEmpty }.joined(separator: " · "))
        .toolbar {
            // Only a command the Mac can stop, from a Mac that lets this phone write.
            if let shell, shell.canStop, session.canWrite, session.isLinked {
                ToolbarItem(placement: .primaryAction) {
                    Button(action: stop) { Label("Interrompi", systemImage: "stop.fill") }
                        .disabled(session.isActing("chat.stopTask", chat: target.chat))
                }
            }
        }
        .onChange(of: current?.isLoaded, initial: true) { if current?.isLoaded == true { kept = current } }
    }

    private func content(_ shell: RemoteShell) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                OutcomeSign(outcome: shell.outcome)
                Text(shell.status).font(.callout).foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(16)

            VStack(alignment: .leading, spacing: 8) {
                let command = Text(shell.command)
                    .font(.system(.callout, design: .monospaced))
                    .textSelection(.enabled)
                    .lineLimit(isExpanded ? nil : 4)
                    .frame(maxWidth: .infinity, alignment: .leading)
                // A long one must not push its output off the screen.
                if isExpanded { ScrollView { command }.frame(maxHeight: 240) } else { command }
                if isLong(shell.command) {
                    Button(isExpanded ? "Mostra meno" : "Mostra tutto") { isExpanded.toggle() }
                        .font(.callout)
                }
            }
            .padding(16)
            Divider()

            // Outside the scroll view: it stays in sight while the output grows.
            if shell.start > 0 {
                Text("Sono mostrate solo le ultime righe")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 16)
                    .padding(.top, 10)
            }
            ScrollView {
                Group {
                    if shell.text.isEmpty {
                        Text(note(shell)).font(.caption).foregroundStyle(.secondary)
                    } else {
                        Text(output(shell))
                            .font(.system(.caption, design: .monospaced))
                            .textSelection(.enabled)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(16)
            }
            .defaultScrollAnchor(.top, for: .alignment)
            .defaultScrollAnchor(.bottom, for: .initialOffset)
            .defaultScrollAnchor(isAtBottom ? .bottom : .top, for: .sizeChanges)
            .onScrollGeometryChange(for: Bool.self) { $0.contentSize.height - $0.visibleRect.maxY < 40 } action: { isAtBottom = $1 }
        }
        // The output grows every second while it runs: it is coloured again only when the text changes.
        .task(id: shell.text) {
            let text = shell.text
            let result = await Task.detached(priority: .utility) {
                AnsiText.hasCodes(text) ? AnsiText.attributed(text) : AttributedString(text)
            }.value
            styled = Styled(source: text, text: result)
        }
    }

    /// The colours, once computed for this very text; until then the plain text, so nothing old is shown.
    private func output(_ shell: RemoteShell) -> AttributedString {
        if let styled, styled.source == shell.text { return styled.text }
        return AttributedString(shell.text)
    }

    /// What to show instead of an empty output, in the words of the Mac's own page.
    private func note(_ shell: RemoteShell) -> String {
        if shell.outcome == .running { return "Ancora nessun output" }
        return shell.isMissing ? "Output non più disponibile" : "Nessun output"
    }

    private func isLong(_ command: String) -> Bool {
        command.components(separatedBy: "\n").count > 4 || command.count > 300
    }

    private func stop() {
        model.act("chat.stopTask", ["project": view.project, "chat": target.chat, "item": target.item], on: session)
    }
}
