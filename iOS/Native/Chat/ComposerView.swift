import SwiftUI

/// The message box at the bottom of a chat. It shows what the Mac allows: the Mac decides, this view only asks.
struct ComposerView: View {
    @Bindable var writer: ChatWriter
    /// Nil for a new chat or until the conversation is loaded.
    let fields: RemoteChatFields?
    /// What the user sent in this chat, newest first.
    var prompts: () -> [String] = { [] }
    @Environment(AppModel.self) private var model
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            // Read-only or in the terminal: the box would only mislead, so nothing else is shown.
            if writer.session.isReadOnly, writer.session.isLinked {
                HStack {
                    note("Questo iPhone può solo leggere. Il permesso di scrivere si dà dal Mac, nella finestra con il codice QR.", symbol: "eye")
                    options
                }
            } else if fields?.isInTerminal == true {
                note("Questa chat è aperta nel terminale sul Mac.", symbol: "terminal")
            } else {
                queueView.dynamicTypeSize(...DynamicTypeSize.accessibility2)
                if let problem = writer.problem {
                    Label(problem, systemImage: "exclamationmark.triangle")
                        .font(.callout)
                        .foregroundStyle(.red)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                if let query = writer.commandQuery { SlashList(writer: writer, query: query, isLive: fields?.isLive == true, isReady: fields?.hasCommands == true) }
                AttachmentStrip(writer: writer)
                HStack(alignment: .bottom, spacing: 8) {
                    box
                    options.padding(.bottom, 6) // level with the buttons inside the box
                }
                if fields?.mode?.skipsEveryRequest == true {
                    Label("Accesso completo: Claude non chiede conferme", systemImage: "exclamationmark.triangle")
                        .font(.callout)
                        .foregroundStyle(.orange)
                        .dynamicTypeSize(...DynamicTypeSize.accessibility2)
                }
            }
        }
        // Outside the branches, so that the question works in every case.
        .alert("Chat già in uso", isPresented: doubtBinding) {
            Button("Scrivi comunque") { Task { await writer.confirm() } }
            Button("Annulla", role: .cancel) { writer.dropDoubt() }
        } message: {
            Text(writer.doubt ?? "")
        }
    }

    // MARK: Pieces

    @ViewBuilder private var options: some View {
        // Who can only read cannot open a chat on the Mac: there is nothing to show until someone else does.
        if fields?.isLive == true || !writer.session.isReadOnly { ChatOptions(writer: writer, fields: fields) }
    }

    private func note(_ text: String, symbol: String) -> some View {
        Label(text, systemImage: symbol)
            .font(.callout)
            .foregroundStyle(.secondary)
            .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder private var queueView: some View {
        if let queue = fields?.queue, !queue.isEmpty {
            VStack(alignment: .leading, spacing: 4) {
                Text("In coda").font(.caption).foregroundStyle(.secondary)
                // Many queued messages scroll, so that the box always stays on screen.
                if queue.count > 3 {
                    ScrollView { queueStack(queue) }.frame(maxHeight: 160)
                } else {
                    queueStack(queue)
                }
            }
        }
    }

    private func queueStack(_ queue: [RemoteChatFields.Queued]) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            ForEach(queue) { queued in queuedRow(queued) }
        }
    }

    private func queuedRow(_ queued: RemoteChatFields.Queued) -> some View {
        HStack(spacing: 8) {
            Text(queued.text)
                .lineLimit(2)
                .frame(maxWidth: .infinity, alignment: .leading)
            Button(queued.isRequested ? "Invio…" : "Invia subito") { call("chat.sendQueued", message: queued.id) }
                .buttonStyle(.bordered)
                .frame(minHeight: 44)
                .disabled(queued.isRequested)
            Button { call("chat.unqueue", message: queued.id) } label: {
                Image(systemName: "xmark")
                    .frame(minWidth: 44, minHeight: 44)
            }
            .buttonStyle(.borderless)
            .accessibilityLabel("Togli dalla coda")
        }
    }

    private var box: some View {
        HStack(alignment: .bottom, spacing: 8) {
            AttachButton(writer: writer, prompts: prompts).padding(.leading, -8) // its touch area is wider than the symbol
            ZStack(alignment: .topLeading) {
                // The prompt of the field would be cut to one line: a suggestion may be longer.
                if writer.text.isEmpty {
                    Text(suggestion ?? "Scrivi a Claude").foregroundStyle(.tertiary).lineLimit(3).allowsHitTesting(false).accessibilityHidden(true)
                }
                TextField("", text: $writer.text, axis: .vertical)
                    .lineLimit(dynamicTypeSize.isAccessibilitySize ? 1...4 : 1...8)
                    .textFieldStyle(.plain)
                    .accessibilityLabel("Messaggio per Claude")
                    .disabled(writer.isSending)
                    .accessibilityHint(suggestion.map { "Suggerimento: \($0)" } ?? "")
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(.vertical, 10)

            if let suggestion {
                Button("Usa") { writer.text = suggestion }
                    .buttonStyle(.bordered)
                    .buttonBorderShape(.capsule)
                    .dynamicTypeSize(...DynamicTypeSize.accessibility2)
                    .frame(minHeight: 44)
                    .accessibilityLabel("Usa il suggerimento")
            }

            if fields?.canInterrupt == true {
                Button { call("chat.interrupt") } label: {
                    Image(systemName: "stop.fill").frame(width: 24, height: 24)
                }
                .frame(minWidth: 44, minHeight: 44)
                .contentShape(Rectangle())
                .buttonStyle(.bordered)
                .buttonBorderShape(.circle)
                .dynamicTypeSize(...DynamicTypeSize.xxxLarge) // the symbol, in a button of a fixed size
                .accessibilityLabel("Interrompi")
                .disabled(writer.session.isActing("chat.interrupt", chat: writer.chat ?? ""))
            }

            Button { Task { await writer.send() } } label: {
                Group { if writer.isSending, !writer.isOpening { ProgressView() } else { Image(systemName: "arrow.up") } }.frame(width: 24, height: 24)
            }
            .frame(minWidth: 44, minHeight: 44)
            .contentShape(Rectangle())
            .buttonStyle(.borderedProminent)
            .buttonBorderShape(.circle)
            .keyboardShortcut(.return, modifiers: .command) // Return alone makes a new line
            .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
            .accessibilityLabel("Invia")
            .disabled(!canSend)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .background {
            RoundedRectangle(cornerRadius: 20, style: .continuous).fill(.background.secondary)
        }
        .overlay {
            RoundedRectangle(cornerRadius: 20, style: .continuous).strokeBorder(.separator)
        }
    }

    // MARK: Rules

    /// What Claude Code proposes, until the user writes something.
    private var suggestion: String? { writer.text.isEmpty && !writer.isSending ? fields?.suggestion : nil }

    /// A live chat that can take neither a message nor a queued one would refuse it: the button stays off.
    /// A chat that is not live can always be tried, because the Mac opens it.
    private var canSend: Bool {
        let blocked = fields.map { $0.isLive && !$0.canSend && !$0.canQueue } ?? false
        return writer.canSend && writer.session.isLinked && !blocked
    }

    private var doubtBinding: Binding<Bool> {
        let writer = writer
        return Binding(
            get: { writer.doubt != nil },
            set: { if !$0 { writer.dropDoubt() } }
        )
    }

    private func call(_ name: String, message: String? = nil) {
        var params: JSONObject = ["project": writer.project, "chat": writer.chat ?? ""]
        if let message { params["message"] = message }
        model.act(name, params, on: writer.session)
    }
}
