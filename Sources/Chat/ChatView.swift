import SwiftUI

/// An open conversation, in place of the project's chat list.
struct ChatView: View {
    @EnvironmentObject var store: Store
    @EnvironmentObject var chats: ChatManager
    @ObservedObject var chat: LiveChat
    let project: Project
    @AppStorage(ChatListStyle.key) private var listStyle: ChatListStyle = .popover
    @Environment(\.openSettings) private var openSettings
    @Environment(\.displayScale) private var displayScale
    @AppStorage(ClawdSettings.isShownKey) private var showsClawd = true
    @State private var width: CGFloat = 0
    @State private var inputWidth: CGFloat = 0
    @State private var isDropTarget = false

    private var showsPopover: Binding<Bool> {
        Binding { chats.isListOpen && listStyle == .popover } set: { chats.isListOpen = $0 }
    }

    /// Only a question about this chat: another one may have taken its place on screen.
    private func isConfirming(_ change: ChatConfirmation.Change) -> Binding<Bool> {
        Binding { chats.confirming?.chatID == chat.id && chats.confirming?.change == change } set: { if !$0 { chats.confirming = nil } }
    }

    var body: some View {
        // Not an inspector: inside a split view it makes the content wider than the window.
        HStack(spacing: 0) {
            VStack(spacing: 0) {
                header
                Divider()
                if let terminal = chat.terminal as? ClaudeTerminal {
                    EmbeddedTerminalView(terminal: terminal).padding(6)
                } else if chat.state == .switching {
                    ProgressView("Cambio vista…").frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    // The messages scroll under the composer and blur progressively as they reach it.
                    Conversation(chat: chat, onAction: perform).id(chat.id)
                        .safeAreaInset(edge: .bottom, spacing: 0) {
                            // The agents sit in the space the composer leaves above its box for the blur.
                            VStack(spacing: -36) {
                                AgentStrip(calls: chat.backgroundTasks, reserved: showsClawd ? ClawdPerch.reserved(for: chat, boxWidth: min(1232, inputWidth) - 60, scale: displayScale) : 0)
                                    .padding(.top, 36)
                                Composer(chat: chat) { store.newChat(project) }
                            }
                            .frame(maxWidth: .infinity)
                            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { inputWidth = $0 }
                            .background { ProgressiveBlur() }
                        }
                        .environment(\.projectPath, project.path)
                        .environment(\.liveChat, chat)
                        .environment(\.openURL, OpenURLAction { ChatLinks.open($0, project: project.path) })
                        .overlay {
                            if isDropTarget {
                                RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(.tint, lineWidth: 2).padding(6).allowsHitTesting(false)
                            }
                        }
                        .dropDestination(for: URL.self) { urls, _ in
                            let files = urls.filter(\.isFileURL)
                            AttachmentSource.attach(files, to: chat)
                            return !files.isEmpty
                        } isTargeted: {
                            isDropTarget = $0
                            if $0 { NSTextView.stopEditorsTakingDrops() }
                        }
                }
            }
            .frame(maxWidth: .infinity)
            if chats.isListOpen, listStyle == .sidebar {
                Divider()
                ScrollView { list.padding(12) }
                    .frame(width: min(260, max(180, width * 0.36)))
                    .transition(.move(edge: .trailing))
            }
        }
        .animation(.snappy(duration: 0.2), value: chats.isListOpen)
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
        .confirmationDialog("Cambiare vista?", isPresented: isConfirming(.changeSurface)) {
            Button("Interrompi e cambia vista", role: .destructive) { chats.switchSurface(chat) }
            Button("Annulla", role: .cancel) {}
        } message: {
            Text("Claude sta lavorando, aspetta una tua risposta o ha comandi aperti in background. Tutto ciò che è in corso verrà interrotto; la conversazione resta salvata.")
        }
        // A question left without an answer must not come back later.
        .onChange(of: chat.id) { chats.confirming = nil }
        .onDisappear { chats.confirming = nil }
    }

    private var list: some View {
        ChatListPanel(project: project, isCompact: true) {
            if listStyle == .popover { chats.isListOpen = false }
        }
    }

    private var header: some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 1) {
                Text(chat.title).font(.headline).lineLimit(1)
                ChatStatus(chat: chat, project: project.name)
            }
            .contentShape(Rectangle())
            .onTapGesture(count: 2) { store.renameChat(chat.id, in: chat.projectPath, title: chat.title) }
            .contextMenu { RenameChatButton(store: store, chat: chat) }
            Spacer(minLength: 8)
            HStack(spacing: 2) {
                icon("plus.bubble", store.shortcuts.hint("Nuova chat", .newChat)) { store.newChat(project) }
                icon("list.bullet", "Elenco chat") { chats.isListOpen.toggle() }
                    .popover(isPresented: showsPopover, arrowEdge: .bottom) {
                        ScrollView { list.padding(14) }
                            .frame(width: 360, height: 420)
                    }
                icon("pencil", "Rinomina chat") { store.renameChat(chat.id, in: chat.projectPath, title: chat.title) }
                icon(chat.surface == .chat ? "terminal" : "bubble.left.and.bubble.right",
                     chat.surface == .chat ? "Passa al terminale incorporato" : "Torna alla chat") {
                    chats.requestSurfaceSwitch(chat)
                }
                .disabled(chat.state == .switching)
                icon("xmark", "Chiudi la chat") {
                    chats.requestClose(chat)
                }
                .popover(isPresented: isConfirming(.close), arrowEdge: .bottom) {
                    CloseChoice(isWaiting: chat.isWaiting) {
                        chats.confirming = nil
                        chats.leaveWorking(chat)
                    } onStop: {
                        chats.confirming = nil
                        chats.close(chat)
                    }
                }
            }
            .buttonStyle(.borderless)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
    }

    private func icon(_ symbol: String, _ label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol).frame(width: 28, height: 28).contentShape(Rectangle())
        }
        .help(label)
        .accessibilityLabel(label)
    }

    private func perform(_ action: ChatNotice.Action) {
        guard action == .openSettings else { return chat.perform(action) }
        SettingsPage.claude.select()
        openSettings()
    }
}

/// Asked by the close button while Claude is busy. Clicking elsewhere or Esc leaves everything as it is.
private struct CloseChoice: View {
    let isWaiting: Bool
    let onLeave: () -> Void
    let onStop: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(isWaiting ? "Claude aspetta una tua risposta" : "La chat è ancora al lavoro").font(.headline)
                Text("Se non lo interrompi, ritrovi la chat tra quelle aperte nella barra laterale.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            VStack(spacing: 6) {
                Button(action: onLeave) {
                    Text(isWaiting ? "Chiudi e rispondi dopo" : "Chiudi e lascia lavorare").frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.defaultAction)
                Button(role: .destructive, action: onStop) {
                    Text("Interrompi e chiudi").frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
            }
            .controlSize(.large)
        }
        .padding(14)
        .frame(width: 260)
    }
}

/// Always visible: project, then ready, working, waiting or failed.
private struct ChatStatus: View {
    @ObservedObject var chat: LiveChat
    let project: String

    var body: some View {
        HStack(spacing: 5) {
            if chat.isWaiting || chat.isBusy {
                ActivityIndicator(activity: chat.isWaiting ? .waiting : .working).scaleEffect(0.7).frame(width: 12, height: 12)
            }
            Text(project).lineLimit(1).truncationMode(.middle)
            Text("· \(label)")
                .fixedSize()
                .foregroundStyle(chat.state == .failed ? AnyShapeStyle(.red) : AnyShapeStyle(.secondary))
        }
        .font(.caption)
        .foregroundStyle(.secondary)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Progetto \(project), stato: \(label)")
    }

    private var label: String {
        if chat.isInterrupting { return "Interruzione…" }
        if chat.isWaiting { return "Aspetta una tua risposta" }
        if chat.isBusy { return "Al lavoro" }
        switch chat.state {
        case .starting: return "Avvio di Claude…"
        case .switching: return "Cambio vista…"
        case .failed: return "Errore"
        default: return "Pronta"
        }
    }
}

// MARK: - Conversation

private struct Conversation: View {
    @ObservedObject var chat: LiveChat
    let onAction: (ChatNotice.Action) -> Void
    @AppStorage(ClawdSettings.isShownKey) private var showsClawd = true
    @State private var isAtBottom = true
    @State private var position = ScrollPosition()

    private struct Extent: Equatable {
        var isAtBottom: Bool
        var height: CGFloat
        /// Grows with the composer.
        var inset: CGFloat
    }

    var body: some View {
        let copyIDs = turnEndIDs
        let actionableID = chat.actionableNoticeID
        let checklistID = chat.items.latestChecklistID
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 14) {
                if chat.hasOlderItems {
                    ProgressView()
                        .controlSize(.small)
                        .frame(maxWidth: .infinity)
                        .accessibilityLabel("Carico i messaggi precedenti")
                        .onAppear { chat.loadOlderItems() }
                        .id(chat.items.first?.id) // a new page makes it appear again
                }
                ForEach(chat.items) { item in
                    ChatItemView(item: item, isActionable: item.id == actionableID,
                                 showsCopy: copyIDs.contains(item.id), isLatestChecklist: item.id == checklistID, onAction: onAction)
                }
                ForEach(chat.pending) { request in
                    RequestView(request: request) { chat.respond(to: request, $0) }
                }
                if let activity = chat.activity { ActivityRow(chat: chat, activity: activity) }
            }
            .padding(.horizontal, 20)
            .padding(.top, 16)
            .padding(.bottom, showsClawd ? 30 : 0) // he is taller than the space the composer leaves for the blur
            .frame(maxWidth: 1200)
            .frame(maxWidth: .infinity)
        }
        .scrollPosition($position)
        .defaultScrollAnchor(.bottom, for: .initialOffset)
        // Follows new text only from the bottom; while older messages load, the visible ones stay still.
        .defaultScrollAnchor(isAtBottom || chat.isLoadingHistory ? .bottom : .top, for: .sizeChanges)
        .onScrollGeometryChange(for: Extent.self) { g in
            // The visible part includes what is under the composer.
            Extent(isAtBottom: g.contentSize.height + g.contentInsets.bottom - g.visibleRect.maxY < 40, height: g.contentSize.height,
                   inset: g.contentInsets.bottom)
        } action: { old, new in
            // The anchors stop working while the conversation ends just under the composer.
            // The first call, on opening, has equal values.
            if isAtBottom, new == old || !new.isAtBottom && (new.height > old.height || new.inset > old.inset) {
                position.scrollTo(edge: .bottom)
            } else {
                isAtBottom = new.isAtBottom
            }
        }
        .onChange(of: chat.items.last?.id) { _, _ in
            // A message from the queue leaves by itself: who is reading above stays there.
            if let last = chat.items.last, case .user = last.content, last.id != chat.dequeuedItemID { jump() }
        }
        .overlay {
            if chat.items.isEmpty, chat.pending.isEmpty {
                if chat.isLoadingHistory {
                    ProgressView("Apertura della chat…")
                } else {
                    ContentUnavailableView("Scrivi a Claude", systemImage: "bubble.left.and.bubble.right",
                                           description: Text("Lavorerà nella cartella di questo progetto."))
                }
            }
        }
        .overlay(alignment: .bottom) {
            if !isAtBottom, !(chat.items.isEmpty && chat.pending.isEmpty) {
                jumpButton.buttonBorderShape(.capsule).controlSize(.large)
            }
        }
    }

    /// Ids of the assistant messages that end a turn, computed in one pass.
    private var turnEndIDs: Set<String> {
        var ids = Set<String>()
        let items = chat.items
        for (index, item) in items.enumerated() {
            guard case .assistant(_, false) = item.content else { continue }
            let endsTurn: Bool
            if index + 1 < items.count {
                switch items[index + 1].content {
                case .assistant, .tool: endsTurn = false
                default: endsTurn = true
                }
            } else {
                endsTurn = !chat.isAnswering
            }
            if endsTurn { ids.insert(item.id) }
        }
        return ids
    }

    @ViewBuilder private var jumpButton: some View {
        if chat.pending.isEmpty {
            Button(action: jump) { Label("Vai in fondo", systemImage: "arrow.down") }
                .buttonStyle(.glass)
        } else {
            Button(action: jump) { Label("Claude aspetta una risposta", systemImage: "questionmark.bubble.fill") }
                .buttonStyle(.glassProminent)
        }
    }

    private func jump() {
        withAnimation { position.scrollTo(edge: .bottom) }
    }
}

/// What Claude is doing and for how long, until the answer is complete.
private struct ActivityRow: View {
    let chat: LiveChat
    let activity: ChatActivity
    @Environment(\.projectPath) private var projectPath
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        HStack(spacing: 8) {
            if reduceMotion {
                Image(systemName: "hourglass").foregroundStyle(.secondary)
            } else {
                ProgressView().controlSize(.small)
            }
            TimelineView(.periodic(from: activity.startedAt, by: 1)) { context in
                Text("\(label) \(elapsed(at: context.date))").monospacedDigit()
            }
            if !chat.isInterrupting { Text("· Esc per interrompere").foregroundStyle(.tertiary) }
        }
        .font(.callout)
        .foregroundStyle(.secondary)
        // The time is left out, or it would be read again every second.
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(label) Esc per interrompere")
        .onChange(of: label, initial: true) { AccessibilityNotification.Announcement(label).post() }
    }

    private var label: String {
        if chat.isInterrupting { return "Interruzione…" }
        switch activity.phase {
        case .thinking: return "Sta pensando…"
        case .writing: return "Sta scrivendo…"
        case .compacting: return "Compatta la conversazione…"
        case .retrying(let attempt, let most): return "Il servizio non risponde, riprovo (\(attempt) di \(most))…"
        case .running(let tool, let others):
            guard let item = chat.items.last(where: { $0.id == tool.id }), case .tool(let call) = item.content else { return "Azione in corso…" }
            let title = ToolDescription(name: call.name, input: call.input, project: projectPath).title
            switch others {
            case 0: return "\(title) in corso…"
            case 1: return "\(title) e un'altra azione in corso…"
            default: return "\(title) e altre \(others) azioni in corso…"
            }
        }
    }

    private func elapsed(at now: Date) -> String {
        let seconds = max(0, Int(now.timeIntervalSince(activity.startedAt)))
        return seconds < 60 ? "\(seconds) s" : "\(seconds / 60) min \(seconds % 60) s"
    }
}

// MARK: - Questions before a chat starts

/// Alerts instead of sheets: a chat can also start from the menu bar, with no window open.
@MainActor
enum LaunchDialogs {
    /// Nil if the user cancels.
    static func askDestination() -> TerminalApp? {
        let alert = NSAlert()
        alert.messageText = "Dove vuoi aprire le chat con Claude?"
        alert.informativeText = "Puoi cambiare idea in qualsiasi momento nelle Impostazioni."
        let popup = NSPopUpButton(frame: NSRect(x: 0, y: 0, width: 240, height: 26))
        popup.addItems(withTitles: TerminalApp.allCases.map(\.label))
        popup.setAccessibilityLabel("Destinazione delle chat")
        alert.accessoryView = popup
        alert.addButton(withTitle: "Continua")
        alert.addButton(withTitle: "Annulla")
        NSApp.activate()
        guard alert.runModal() == .alertFirstButtonReturn else { return nil }
        return TerminalApp.allCases[popup.indexOfSelectedItem]
    }

    static func confirmTrust(_ path: String) -> Bool {
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = "Ti fidi di questa cartella?"
        alert.informativeText = "\((path as NSString).abbreviatingWithTildeInPath)\n\nI file di un progetto possono eseguire codice sul tuo Mac quando Claude si avvia. Continua solo se conosci chi li ha creati."
        // Cancel comes first, so Return does not grant trust.
        alert.addButton(withTitle: "Annulla")
        alert.addButton(withTitle: "Mi fido")
        NSApp.activate()
        return alert.runModal() == .alertSecondButtonReturn
    }

    /// True to go on with the old version anyway.
    static func confirmOutdated(_ version: String) -> Bool {
        let alert = NSAlert()
        alert.messageText = "Claude Code va aggiornato"
        alert.informativeText = "È installata la versione \(version). Le chat nell'app sono state provate dalla \(ClaudeInstallation.minimumVersion) in poi e potrebbero non funzionare.\n\nPer aggiornare, esegui nel terminale: claude update"
        alert.addButton(withTitle: "Annulla")
        alert.addButton(withTitle: "Continua lo stesso")
        NSApp.activate()
        return alert.runModal() == .alertSecondButtonReturn
    }

    /// True if the user wants to open the Settings.
    static func explain(_ obstacle: LaunchObstacle, path: String) -> Bool {
        let alert = NSAlert()
        var offersSettings = false
        switch obstacle {
        case .folderMissing:
            alert.messageText = "La cartella del progetto non è disponibile"
            alert.informativeText = "\((path as NSString).abbreviatingWithTildeInPath)\n\nPotrebbe essere stata spostata, rinominata o eliminata. Aggiorna l'elenco dei progetti."
        case .claudeMissing:
            alert.messageText = "Claude Code non è installato"
            alert.informativeText = "Installalo da claude.com/claude-code e controlla che il comando “claude” funzioni nel Terminale, poi riprova."
        case .invalidOptions(let reason):
            alert.messageText = "Controlla le opzioni extra"
            alert.informativeText = reason
            offersSettings = true
        case .untrusted:
            return false
        }
        alert.addButton(withTitle: "OK")
        if offersSettings { alert.addButton(withTitle: "Apri Impostazioni") }
        NSApp.activate()
        return alert.runModal() == .alertSecondButtonReturn
    }

    static func confirmQuit(busy: Int) -> Bool {
        let alert = NSAlert()
        alert.messageText = busy == 1 ? "Una chat è ancora al lavoro" : "\(busy) chat sono ancora al lavoro"
        alert.informativeText = "Uscendo, il lavoro in corso verrà interrotto. Le conversazioni restano salvate."
        alert.addButton(withTitle: "Annulla")
        let quit = alert.addButton(withTitle: "Interrompi ed esci")
        quit.hasDestructiveAction = true
        NSApp.activate()
        return alert.runModal() == .alertSecondButtonReturn
    }
}
