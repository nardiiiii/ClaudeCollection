import SwiftUI

/// The message box, with the keys that move through "/" commands and past messages.
struct Composer: View {
    @EnvironmentObject private var chats: ChatManager
    @ObservedObject var chat: LiveChat
    let onNewChat: () -> Void
    @FocusState private var isFocused: Bool
    @State private var history = PromptHistory()
    /// The text put here by the arrows: any other change is the user's.
    @State private var recalled: String?
    @State private var cursor = 0
    @State private var selectedCommand: SlashCommand.ID?
    @State private var isListDismissed = false
    @State private var terminalOnly: SlashCommand?
    @State private var pasteMonitor = PasteMonitor()

    private var isRunning: Bool { chat.state == .working || chat.state == .waiting }

    private var query: String? {
        isListDismissed || history.isBrowsing || !isFocused ? nil : SlashSearch.query(in: chat.draft, cursor: cursor)
    }

    var body: some View {
        let query = query
        let results = query.flatMap { q in chat.commands.map { SlashSearch.results($0, query: q) } }
        VStack(alignment: .leading, spacing: 8) {
            if chat.shownMode.skipsEveryRequest {
                Label("La tua configurazione esegue ogni azione senza chiedere il permesso.", systemImage: "exclamationmark.triangle")
                    .font(.callout)
                    .foregroundStyle(.orange)
            }
            if !chat.queue.isEmpty { QueueList(chat: chat) }
            if !chat.attachments.isEmpty {
                AttachmentRow(files: chat.attachments) { chat.removeAttachment($0) }
            }
            TextField("Messaggio per Claude", text: $chat.draft, prompt: Text(chat.suggestion ?? "Messaggio per Claude"), axis: .vertical)
                .textFieldStyle(.plain)
                .lineLimit(1...8)
                .focused($isFocused)
                .onKeyPress(keys: [.return, .upArrow, .downArrow, .rightArrow, .tab, .escape], phases: [.down, .repeat]) { press in
                    handle(press, results: query == nil ? nil : results ?? [])
                }
                .onChange(of: chat.draft) { draftChanged() }
                .onChange(of: isFocused, initial: true) { leaveDropsToTheChat() }
                .onReceive(NotificationCenter.default.publisher(for: NSWindow.didBecomeKeyNotification)) { _ in
                    leaveDropsToTheChat()
                }
                .onReceive(NotificationCenter.default.publisher(for: NSTextView.didChangeSelectionNotification)) { n in
                    guard let editor = n.object as? NSTextView, editor === Self.editor, isFocused else { return }
                    cursor = editor.selectedRange().location
                }
            HStack(spacing: 6) {
                Button { AttachmentSource.attach(AttachmentSource.choose(), to: chat) } label: { Label("Allega file", systemImage: "paperclip") }
                    .buttonStyle(SquircleButtonStyle())
                    .help("Allega file (puoi anche trascinarli o incollarli)")
                if let context = chat.context {
                    ContextIndicator(context: context, canCompact: chat.canSend, onCompact: { chat.send("/compact") }, onNewChat: onNewChat)
                }
                if chat.hasDraft, chat.canQueue {
                    Text("Claude lo leggerà al prossimo passo.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                } else if chat.draft.isEmpty, chat.suggestion != nil {
                    Text("Tab per inserire il suggerimento.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                modePicker
                if !chat.models.isEmpty { modelPicker }
                if isRunning {
                    // Esc only while Claude works: while it waits, Esc would throw away the answer being typed.
                    // With the list open, Esc closes the list.
                    Button { chat.interrupt() } label: { Label("Interrompi", systemImage: "stop.fill") }
                        .buttonStyle(SquircleButtonStyle())
                        .keyboardShortcut(chat.state == .working && query == nil ? KeyboardShortcut(.escape, modifiers: []) : nil)
                        .disabled(chat.isInterrupting)
                        .help(chat.state == .working ? "Interrompi la risposta (Esc)" : "Interrompi la risposta")
                }
                if !isRunning || chat.hasDraft {
                    Button { send() } label: { Label(chat.canQueue ? "Metti in coda" : "Invia", systemImage: "arrow.up") }
                        .buttonStyle(SquircleButtonStyle(isProminent: true))
                        .disabled(!chat.canSendDraft)
                        .help(chat.canQueue ? "Metti in coda (↩), a capo (⇧↩)" : "Invia (↩), a capo (⇧↩)")
                }
            }
        }
        .padding(12)
        .background(.background.secondary, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(.separator))
        // Under the "/" list.
        .overlay(alignment: .top) { ClawdPerch(chat: chat).padding(.horizontal, 14) }
        .overlay(alignment: .top) {
            if query != nil {
                // Over the conversation, so that opening it does not move the messages.
                SlashCommandList(commands: results, selection: $selectedCommand, onChoose: choose)
                    .padding(.bottom, 6)
                    .frame(height: 0, alignment: .bottom)
            }
        }
        .padding(.horizontal, 16)
        .padding(.bottom, 14)
        .padding(.top, 44) // where the messages start to blur, before they reach the box
        .frame(maxWidth: 1232)
        .onAppear {
            isFocused = true
            watchPaste()
        }
        .onDisappear { pasteMonitor.stop() }
        .onChange(of: chat.id) {
            isFocused = true
            watchPaste()
            history.reset()
        }
        .onChange(of: results?.map(\.id), initial: true) { selectedCommand = results?.first?.id }
        .confirmationDialog("Questo comando funziona solo nel terminale", isPresented: Binding { terminalOnly != nil } set: { if !$0 { terminalOnly = nil } },
                            presenting: terminalOnly) { _ in
            Button("Apri il terminale incorporato") { chats.requestSurfaceSwitch(chat) }
            Button("Annulla", role: .cancel) {}
        } message: { command in
            Text("Nel terminale incorporato prosegue questa stessa conversazione: lì potrai scrivere /\(command.name).")
        }
    }

    // MARK: Text

    private func draftChanged() {
        if chat.draft != recalled {
            history.reset()
            recalled = nil
        }
        // The selection notification may come later: without this the list would open one letter late.
        if let editor = Self.editor { cursor = editor.selectedRange().location }
        if !chat.draft.hasPrefix("/") { isListDismissed = false }
        if !chat.draft.isEmpty { chat.prepare() }
    }

    /// AppKit registers the editor for drops shortly after it gets the focus: this has to come later.
    private func leaveDropsToTheChat() {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { NSTextView.stopEditorsTakingDrops() }
    }

    /// Started again for each chat, because it keeps the one it was started with.
    private func watchPaste() {
        pasteMonitor.start { [chat] in
            guard isFocused, Self.editor != nil else { return false }
            do {
                let files = try AttachmentSource.pasted()
                guard !files.isEmpty else { return false }
                AttachmentSource.attach(files, to: chat)
            } catch {
                FileOps.fail(error)
            }
            return true
        }
    }

    private func send() {
        if let command = SlashSearch.exactMatch(chat.commands ?? [], in: chat.draft), command.isTerminalOnly {
            terminalOnly = command
            return
        }
        chat.sendDraft()
    }

    private func choose(_ command: SlashCommand) {
        guard !command.isTerminalOnly else { terminalOnly = command; return }
        // What follows the first word stays.
        let rest = chat.draft.drop { !$0.isWhitespace }.drop { $0 == " " }
        replaceDraft(with: "/\(command.name) \(rest)", cursor: command.name.utf16.count + 2)
        isFocused = true
    }

    private func replaceDraft(with text: String, cursor new: Int? = nil) {
        chat.draft = text
        let end = new ?? text.utf16.count
        cursor = end
        // The field gets the new text after this update.
        DispatchQueue.main.async {
            guard let editor = Self.editor, editor.string == text else { return }
            editor.setSelectedRange(NSRange(location: end, length: 0))
            editor.scrollRangeToVisible(NSRange(location: end, length: 0))
        }
    }

    // MARK: Keys

    /// The view that edits the focused text field.
    private static var editor: NSTextView? { NSApp.keyWindow?.firstResponder as? NSTextView }

    /// `results` is nil when the list is closed.
    private func handle(_ press: KeyPress, results: [SlashCommand]?) -> KeyPress.Result {
        let modifiers = press.modifiers.intersection([.shift, .command, .option, .control])
        // The keys belong to the system while a character is being composed.
        if let editor = Self.editor, editor.hasMarkedText() { return .ignored }
        switch press.key {
        case .return:
            if modifiers.contains(.shift) {
                NSApp.sendAction(#selector(NSTextView.insertNewlineIgnoringFieldEditor(_:)), to: nil, from: nil)
            } else if press.phase == .down {
                let isComplete = SlashSearch.exactMatch(chat.commands ?? [], in: chat.draft) != nil
                if !isComplete, let command = selected(in: results) { choose(command) } else { send() }
            }
            return .handled
        case .tab, .rightArrow:
            guard modifiers.isEmpty else { return .ignored }
            if press.key == .tab, let command = selected(in: results) {
                choose(command)
                return .handled
            }
            guard chat.draft.isEmpty, let suggestion = chat.suggestion else { return .ignored }
            replaceDraft(with: suggestion)
            return .handled
        case .escape:
            guard results != nil else { return .ignored }
            isListDismissed = true
            return .handled
        case .upArrow, .downArrow:
            guard modifiers.isEmpty else { return .ignored }
            let isUp = press.key == .upArrow
            if let results {
                guard !results.isEmpty else { return .ignored }
                let i = results.firstIndex { $0.id == selectedCommand } ?? 0
                selectedCommand = results[min(results.count - 1, max(0, i + (isUp ? -1 : 1)))].id
                return .handled
            }
            return recall(older: isUp) ? .handled : .ignored
        default:
            return .ignored
        }
    }

    private func selected(in results: [SlashCommand]?) -> SlashCommand? { results?.first { $0.id == selectedCommand } }

    /// False when the arrow should just move the cursor.
    private func recall(older: Bool) -> Bool {
        guard let editor = Self.editor, editor.selectedRange().length == 0, editor.isCursorOnEdgeRow(first: older) else { return false }
        // Only the text comes back, not the files.
        let prompts = chat.items.compactMap { item -> String? in
            guard case .user(let message, _) = item.content else { return nil }
            let text = MessageAttachments.split(message).text
            return text.isEmpty ? nil : text
        }
        let text = older ? history.older(in: prompts, draft: chat.draft) : history.newer(in: prompts)
        // Ahead of time, so that the next press finds something.
        if older, history.isAtOldest(in: prompts), chat.hasOlderItems { chat.loadOlderItems() }
        guard let text else { return false }
        recalled = text
        replaceDraft(with: text)
        return true
    }

    private var modePicker: some View {
        Menu {
            if case .configured = chat.shownMode {
                // In use, but not offered as a choice.
                Toggle(modeLabel, systemImage: chat.shownMode.symbol, isOn: .constant(true)).disabled(true)
                Divider()
            }
            ForEach(PermissionMode.selectable, id: \.rawValue) { mode in
                Toggle(mode.label, systemImage: mode.symbol, isOn: Binding { chat.shownMode == mode } set: { _ in chat.setMode(mode) })
            }
        } label: {
            Label(modeLabel, systemImage: chat.shownMode.symbol)
        }
        .menuStyle(.button)
        .buttonStyle(SquircleButtonStyle())
        .menuIndicator(.hidden)
        .fixedSize()
        .help("Permessi: \(modeLabel). Che cosa Claude può fare senza chiedere, in questa chat")
        .accessibilityLabel("Modalità di consenso: \(modeLabel)")
    }

    private var modelPicker: some View {
        Menu {
            ForEach(chat.models.filter { !$0.isSecondary }) { modelToggle($0) }
            let others = chat.models.filter(\.isSecondary)
            if !others.isEmpty {
                Menu("Altri modelli") { ForEach(others) { modelToggle($0) } }
            }
        } label: {
            Text(chat.modelName ?? "Modello")
        }
        .menuStyle(.button)
        .buttonStyle(SquircleButtonStyle(isText: true))
        .menuIndicator(.hidden)
        .fixedSize()
        .help("Modello di Claude per questa chat")
        .accessibilityLabel("Modello: \(chat.modelName ?? "dalla tua configurazione")")
    }

    private func modelToggle(_ model: ClaudeModel) -> some View {
        Toggle(model.isDefault ? "Predefinito (\(chat.name(of: model)))" : model.name,
               isOn: Binding { chat.shownModel == model } set: { _ in chat.setModel(model) })
    }

    private var modeLabel: String {
        if case .configured = chat.shownMode { return chat.shownMode.label + " (dalla tua configurazione)" }
        return chat.shownMode.label
    }
}

/// The messages Claude has not read yet.
private struct QueueList: View {
    @ObservedObject var chat: LiveChat
    private static let rowHeight: CGFloat = 24, mostRows = 4

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(chat.canSend ? "In coda, in pausa" : "In coda").font(.caption).foregroundStyle(.secondary)
            ScrollView {
                VStack(spacing: 0) {
                    ForEach(chat.queue) { message in row(message) }
                }
            }
            .scrollBounceBehavior(.basedOnSize)
            .frame(height: CGFloat(min(chat.queue.count, Self.mostRows)) * Self.rowHeight)
        }
    }

    private func row(_ message: QueuedMessage) -> some View {
        let title = MessageAttachments.title(of: message.text)
        return HStack(spacing: 6) {
            Image(systemName: "clock").foregroundStyle(.secondary)
            Text(title.replacingOccurrences(of: "\n", with: " ")).lineLimit(1).help(title)
            Spacer(minLength: 8)
            Button(message.isRequested ? "Invio…" : "Invia subito") { chat.sendQueued(message.id) }
                .disabled(message.isRequested || chat.isInterrupting)
                .help(chat.canSend ? "Invia il messaggio" : "Interrompe ciò che Claude sta facendo e gli fa leggere subito il messaggio")
            Button { chat.removeQueued(message.id) } label: {
                Image(systemName: "xmark").frame(width: 20, height: Self.rowHeight).contentShape(Rectangle())
            }
                .help("Togli dalla coda")
                .accessibilityLabel("Togli dalla coda")
        }
        .font(.callout)
        .buttonStyle(.borderless)
        .frame(height: Self.rowHeight)
    }
}

extension Color {
    /// Black on a light accent colour such as yellow, white on the others, like the system's buttons.
    static func onAccent(in environment: EnvironmentValues) -> Color {
        let c = Color.accentColor.resolve(in: environment)
        return 0.2126 * c.linearRed + 0.7152 * c.linearGreen + 0.0722 * c.linearBlue > 0.5 ? .black : .white
    }
}

/// A square icon button with continuous corners, as wide as its text with `isText`. The system styles are always wider than tall.
private struct SquircleButtonStyle: ButtonStyle {
    var isProminent = false
    var isText = false
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.self) private var environment

    func makeBody(configuration: Configuration) -> some View {
        let isFilled = isProminent && isEnabled
        configuration.label
            .labelStyle(.iconOnly)
            .foregroundStyle(isFilled ? AnyShapeStyle(Color.onAccent(in: environment)) : AnyShapeStyle(.primary))
            .opacity(isEnabled ? 1 : 0.35)
            .padding(.horizontal, isText ? 9 : 0)
            .frame(width: isText ? nil : 28, height: 28)
            .background(isFilled ? AnyShapeStyle(.tint) : AnyShapeStyle(.quaternary), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
            .brightness(configuration.isPressed ? -0.1 : 0)
            .contentShape(Rectangle())
    }
}

extension NSTextView {
    /// The editor of a text field would write the path of a dropped file, instead of leaving it to the chat.
    static func stopEditorsTakingDrops() {
        for case let editor as NSTextView in NSApp.windows.map(\.firstResponder) where editor.isFieldEditor {
            editor.unregisterDraggedTypes()
        }
    }

    /// Rows are counted as they appear, including where long text wraps.
    func isCursorOnEdgeRow(first: Bool) -> Bool {
        let length = (string as NSString).length, cursor = selectedRange().location
        let edge = first ? 0 : length
        if cursor == edge { return true }
        let a = firstRect(forCharacterRange: NSRange(location: cursor, length: 0), actualRange: nil)
        let b = firstRect(forCharacterRange: NSRange(location: edge, length: 0), actualRange: nil)
        guard a.height > 0, b.height > 0 else {
            let between = NSRange(location: min(cursor, edge), length: abs(cursor - edge))
            return !(string as NSString).substring(with: between).contains("\n")
        }
        return abs(a.midY - b.midY) < min(a.height, b.height) / 2
    }
}

// MARK: - Context

private struct ContextIndicator: View {
    let context: ContextUsage
    let canCompact: Bool
    let onCompact: () -> Void
    let onNewChat: () -> Void
    @State private var isOpen = false

    var body: some View {
        Button { isOpen.toggle() } label: {
            HStack(spacing: 4) {
                if context.isNearlyFull { Image(systemName: "exclamationmark.triangle.fill") }
                Text("Contesto \(context.percentage)%").monospacedDigit()
            }
            .foregroundStyle(context.isNearlyFull ? AnyShapeStyle(.orange) : AnyShapeStyle(.secondary))
        }
        .buttonStyle(.borderless)
        .fixedSize()
        .help("Quanto della conversazione Claude può ancora tenere a mente")
        .accessibilityLabel("Contesto occupato al \(context.percentage) per cento\(context.isNearlyFull ? ", quasi pieno" : "")")
        .popover(isPresented: $isOpen, arrowEdge: .top) {
            VStack(alignment: .leading, spacing: 10) {
                Text("Contesto").font(.headline)
                ProgressView(value: Double(min(context.used, context.capacity)), total: Double(context.capacity))
                    .tint(context.isNearlyFull ? .orange : .accentColor)
                Text("\(context.used.formatted()) token su \(context.capacity.formatted())").monospacedDigit()
                if !context.model.isEmpty { Text("Modello: \(context.model)").foregroundStyle(.secondary) }
                if context.isNearlyFull {
                    Text("Il contesto è quasi pieno. Puoi compattare la conversazione o iniziarne una nuova.")
                        .fixedSize(horizontal: false, vertical: true)
                }
                HStack {
                    Button("Compatta la conversazione") { isOpen = false; onCompact() }.disabled(!canCompact)
                    Button("Nuova chat") { isOpen = false; onNewChat() }
                }
            }
            .font(.callout)
            .padding(14)
            .frame(width: 340, alignment: .leading)
        }
    }
}
