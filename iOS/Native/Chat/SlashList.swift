import SwiftUI

/// What Claude Code can do by name in this chat, above the message box while a "/" is being written.
struct SlashList: View {
    let writer: ChatWriter
    let query: String
    let isLive: Bool
    /// Claude Code has said its commands to the Mac.
    let isReady: Bool

    private struct Moment: Equatable { let isLive: Bool, isReady: Bool, isLinked: Bool }

    var body: some View {
        content
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(.background.secondary, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .overlay { RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(.separator) }
            .dynamicTypeSize(...DynamicTypeSize.accessibility2)
            .task(id: Moment(isLive: isLive, isReady: isReady, isLinked: writer.session.isLinked)) {
                if isLive, writer.session.isLinked { await writer.loadCommands(isReady: isReady) }
            }
    }

    @ViewBuilder private var content: some View {
        if !writer.canListCommands {
            note("Aggiorna ClaudeCollection sul Mac per vedere i comandi di Claude.")
        } else if let commands = writer.commands {
            let found = SlashSearch.results(commands, query: query)
            if found.isEmpty {
                note("Nessun comando corrisponde. Puoi inviare comunque il messaggio.")
            } else if found.count > 3 {
                ScrollView { rows(found) }.frame(height: 210).id(query) // from the top at every letter
            } else { rows(found) }
        } else if isLive || writer.isOpening {
            HStack(spacing: 8) {
                ProgressView().controlSize(.small)
                Text("Carico i comandi…").foregroundStyle(.secondary)
            }
            .font(.callout)
            .padding(12)
        } else {
            // Claude Code says them only once it has started, and a program on the Mac does not start by itself.
            Button("Mostra i comandi di Claude", systemImage: "chevron.up") { Task { await writer.open(for: .commands) } }
                .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                .padding(.horizontal, 12)
                .disabled(!writer.session.isLinked)
                .accessibilityHint("Apre la chat sul Mac, senza scrivere nulla")
        }
    }

    private func note(_ text: String) -> some View {
        Text(text).font(.callout).foregroundStyle(.secondary).padding(12)
    }

    private func rows(_ commands: [SlashCommand]) -> some View {
        LazyVStack(spacing: 0) {
            ForEach(commands) { command in
                row(command)
                if command.id != commands.last?.id { Divider().padding(.leading, 12) }
            }
        }
    }

    private func row(_ command: SlashCommand) -> some View {
        Button { writer.choose(command) } label: {
            VStack(alignment: .leading, spacing: 2) {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text("/\(command.name)").fontWeight(.semibold)
                    if !command.argumentHint.isEmpty { Text(command.argumentHint).foregroundStyle(.secondary) }
                    Spacer(minLength: 8)
                    Text(command.isTerminalOnly ? "Solo nel terminale" : command.origin).font(.caption).foregroundStyle(.secondary)
                }
                .lineLimit(1)
                if !command.description.isEmpty { Text(command.description).font(.caption).foregroundStyle(.secondary).lineLimit(1) }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
            .frame(maxWidth: .infinity, minHeight: 52, alignment: .leading)
            .contentShape(Rectangle())
            .accessibilityElement(children: .combine)
        }
        .buttonStyle(.plain)
        .disabled(command.isTerminalOnly) // there is no terminal on the phone
    }
}

/// What the user sent in a chat, to write it again.
struct SentMessages: View {
    let prompts: [String]
    let onChoose: (String) -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List(prompts.indices, id: \.self) { i in
                Button { onChoose(prompts[i]); dismiss() } label: {
                    Text(prompts[i]).lineLimit(3).frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
            .overlay { if prompts.isEmpty { ContentUnavailableView("Nessun messaggio inviato", systemImage: "clock.arrow.circlepath") } }
            .navigationTitle("Messaggi inviati")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Annulla") { dismiss() } } }
        }
        .presentationDetents([.medium, .large])
    }
}
