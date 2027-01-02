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
    @FocusState private var isWriting: Bool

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
                        .card()
                }
                if let query = writer.commandQuery { SlashList(writer: writer, query: query, isLive: fields?.isLive == true, isReady: fields?.hasCommands == true) }
                AttachmentStrip(writer: writer)
                GlassEffectContainer(spacing: 8) {
                    HStack(alignment: .bottom, spacing: 8) {
                        HStack(spacing: 0) {
                            AttachButton(writer: writer, prompts: prompts)
                            options
                        }
                        .glassEffect(.regular.interactive(), in: .capsule)
                        box
                    }
                }
                if fields?.mode?.skipsEveryRequest == true {
                    Label("Accesso completo: Claude non chiede conferme", systemImage: "exclamationmark.triangle")
                        .font(.callout)
                        .foregroundStyle(.orange)
                        .card()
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
            .card()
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
            .card()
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

    /// The field of the system messages: glass, one line tall until the text needs more, with what can be done now at its end.
    private var box: some View {
        HStack(alignment: .bottom, spacing: 0) {
            ZStack(alignment: .topLeading) {
                // The prompt of the field would be cut to one line: a suggestion may be longer.
                if writer.text.isEmpty {
                    Text(suggestion ?? "Scrivi a Claude").foregroundStyle(Color(uiColor: .placeholderText)).lineLimit(3).allowsHitTesting(false).accessibilityHidden(true)
                }
                TextField("", text: editable, axis: .vertical)
                    .lineLimit(dynamicTypeSize.isAccessibilitySize ? 1...4 : 1...8)
                    .textFieldStyle(.plain)
                    .focused($isWriting)
                    .foregroundStyle(writer.isSending ? .secondary : .primary)
                    .accessibilityLabel("Messaggio per Claude")
                    .accessibilityHint(suggestion.map { "Suggerimento: \($0)" } ?? "")
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(.leading, 16)
            .padding(.trailing, 8)
            .padding(.vertical, 11)
            .frame(minHeight: 44)
            .contentShape(Rectangle())
            .onTapGesture { isWriting = true } // around the text too

            if let suggestion {
                Button("Usa") { writer.text = suggestion }
                    .buttonStyle(.bordered)
                    .buttonBorderShape(.capsule)
                    .controlSize(.small)
                    .dynamicTypeSize(...DynamicTypeSize.accessibility2)
                    .frame(minHeight: 44)
                    .padding(.trailing, hasButtons ? 0 : 8)
                    .accessibilityLabel("Usa il suggerimento")
            }

            if canInterrupt {
                Button { call("chat.interrupt") } label: { symbol("stop.circle.fill") }
                    .buttonStyle(.plain)
                    .foregroundStyle(.white, Color.secondary)
                    .accessibilityLabel("Interrompi")
                    .disabled(writer.session.isActing("chat.interrupt", chat: writer.chat ?? ""))
            }

            if hasMessage {
                Button { Task { await writer.send() } } label: {
                    if writer.isSending, !writer.isOpening { ProgressView().frame(width: 44, height: 44) } else { symbol("arrow.up.circle.fill") }
                }
                .buttonStyle(.plain)
                .foregroundStyle(.white, canSend ? AnyShapeStyle(.tint) : AnyShapeStyle(.tertiary))
                .keyboardShortcut(.return, modifiers: .command) // Return alone makes a new line
                .accessibilityLabel("Invia")
                .disabled(!canSend)
                .transition(.scale.combined(with: .opacity))
            }
        }
        .animation(.calm(.snappy(duration: 0.2)), value: hasMessage)
        .glassEffect(.regular.interactive(), in: .rect(cornerRadius: 22, style: .continuous))
    }

    /// At the end of the field, as in Messages; the touch area is wider than the symbol.
    private func symbol(_ name: String) -> some View {
        Image(systemName: name)
            .symbolRenderingMode(.palette)
            .font(.system(size: 30))
            .frame(width: 44, height: 44)
            .contentShape(Rectangle())
    }

    // MARK: Rules

    /// While a message leaves its text stays as it is. The field is not disabled, or the keyboard would close at every message.
    private var editable: Binding<String> {
        let writer = writer
        return Binding { writer.text } set: { if !writer.isSending { writer.text = $0 } }
    }

    /// There is something to send: without it the button would only take room.
    private var hasMessage: Bool {
        writer.isSending || !writer.attachments.isEmpty || !writer.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private var canInterrupt: Bool { fields?.canInterrupt == true }
    private var hasButtons: Bool { canInterrupt || hasMessage }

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

private extension View {
    /// Under what is said around the box: the conversation scrolls behind it.
    func card() -> some View {
        padding(.horizontal, 14)
            .padding(.vertical, 10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(.background.secondary, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }
}
