import AppKit
import SwiftUI

/// A key with its modifiers. As text it is also what is saved: "⇧⌘N".
struct KeyCombo: Equatable {
    static let symbols: [(symbol: Character, modifier: EventModifiers)] = [("⌃", .control), ("⌥", .option), ("⇧", .shift), ("⌘", .command)]
    static let enter: Character = "↩"
    /// Sends the message of the chat on screen.
    static let send = KeyCombo(enter)

    /// Lowercase.
    let key: Character
    let modifiers: EventModifiers

    init(_ key: Character, _ modifiers: EventModifiers = .command) {
        self.key = key
        self.modifiers = modifiers
    }

    init?(text: String) {
        guard let last = text.last, let key = Character(String(last).lowercased(), exactly: ()) else { return nil }
        self.init(key, Self.symbols.reduce(into: []) { if text.dropLast().contains($1.symbol) { $0.insert($1.modifier) } })
        guard self.text == text else { return nil }
    }

    /// Without Shift and Option, which would change the character. Nil if the key writes nothing, as the arrows.
    init?(event: NSEvent) {
        guard let written = event.characters(byApplyingModifiers: []), written.count == 1, let scalar = written.unicodeScalars.first else { return nil }
        let flags: [(NSEvent.ModifierFlags, EventModifiers)] = [(.control, .control), (.option, .option), (.shift, .shift), (.command, .command)]
        let modifiers = flags.reduce(into: EventModifiers()) { if event.modifierFlags.contains($1.0) { $0.insert($1.1) } }
        if written == "\r" { self.init(Self.enter, modifiers); return }
        // Keys without a character are in the private area that AppKit reserves to them.
        guard scalar.value > 32, scalar.value != 127, !(0xF700...0xF8FF).contains(scalar.value),
              let key = Character(written.lowercased(), exactly: ()) else { return nil }
        self.init(key, modifiers)
    }

    var text: String { String(Self.symbols.filter { modifiers.contains($0.modifier) }.map(\.symbol)) + String(key).uppercased() }
}

private extension Character {
    /// Nil if changing case made more than one character of it.
    init?(_ text: String, exactly: Void) {
        guard text.count == 1, text.uppercased().count == 1 else { return nil }
        self = text.first!
    }
}

/// The actions whose keys can be chosen in the settings. The same as `Keys` on Windows, except Settings, which macOS always opens with ⌘,.
enum AppShortcut: String, CaseIterable, Identifiable {
    case newChat, continueLast, newProject, chats, files, git, reload, search, reveal, copyPath, favorite

    var id: Self { self }

    var title: String {
        switch self {
        case .newChat: "Nuova chat"
        case .continueLast: "Continua ultima chat"
        case .newProject: "Nuovo progetto"
        case .chats: "Vista Chat"
        case .files: "Vista File"
        case .git: "Vista Git"
        case .reload: "Aggiorna"
        case .search: "Cerca un progetto"
        case .reveal: "Mostra nel Finder"
        case .copyPath: "Copia percorso"
        case .favorite: "Aggiungi o togli dai preferiti"
        }
    }

    var standard: KeyCombo {
        switch self {
        case .newChat: KeyCombo("n")
        case .continueLast: .send
        case .newProject: KeyCombo("n", [.command, .shift])
        case .chats: KeyCombo("1")
        case .files: KeyCombo("2")
        case .git: KeyCombo("3")
        case .reload: KeyCombo("r")
        case .search: KeyCombo("f")
        case .reveal: KeyCombo("r", [.command, .shift])
        case .copyPath: KeyCombo("c", [.command, .option])
        case .favorite: KeyCombo("d")
        }
    }
}

/// The keys of the actions: the standard ones, and those the user chose. Saved one per line, "newChat=⇧⌘N", with nothing after "=" for an action left without.
struct ShortcutKeys {
    static let key = "shortcuts"

    private struct Choice { let combo: KeyCombo? }
    private var chosen: [String: String]

    init(raw: String) {
        chosen = raw.split(separator: "\n").reduce(into: [:]) {
            let parts = $1.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false)
            if parts.count == 2 { $0[String(parts[0])] = String(parts[1]) }
        }
    }

    var raw: String { chosen.sorted { $0.key < $1.key }.map { "\($0.key)=\($0.value)" }.joined(separator: "\n") }

    /// Nil if the action has no keys. What the user chose wins over the standard keys of another action, also one added by an update.
    subscript(_ action: AppShortcut) -> KeyCombo? {
        if let choice = choice(action) { return choice.combo }
        return AppShortcut.allCases.contains { $0 != action && choice($0)?.combo == action.standard } ? nil : action.standard
    }

    func isStandard(_ action: AppShortcut) -> Bool { self[action] == action.standard }

    /// Why these keys cannot be used for the action, or nil.
    func problem(_ combo: KeyCombo, for action: AppShortcut) -> String? {
        Self.refusal(combo, for: action)
            ?? AppShortcut.allCases.first { $0 != action && self[$0] == combo }.map { "\(combo.text) è già usata per “\($0.title)”." }
    }

    /// Nil leaves the action without keys. The caller has checked `problem`.
    mutating func set(_ combo: KeyCombo?, for action: AppShortcut) {
        chosen[action.rawValue] = combo == action.standard ? nil : combo?.text ?? ""
    }

    /// "Nuova chat (⌘N)"
    func hint(_ name: String, _ action: AppShortcut) -> String { self[action].map { "\(name) (\($0.text))" } ?? name }

    func shortcut(_ action: AppShortcut) -> KeyboardShortcut? {
        guard let combo = self[action] else { return nil }
        let key = combo.key == KeyCombo.enter ? KeyEquivalent.return : KeyEquivalent(combo.key)
        // The user pressed them on this keyboard: SwiftUI must not adapt them to it again.
        return KeyboardShortcut(key, modifiers: combo.modifiers, localization: combo == action.standard ? .automatic : .custom)
    }

    /// Nil if the user never chose, or if the text saved cannot be used.
    private func choice(_ action: AppShortcut) -> Choice? {
        guard let text = chosen[action.rawValue] else { return nil }
        if text.isEmpty { return Choice(combo: nil) }
        guard let combo = KeyCombo(text: text), Self.refusal(combo, for: action) == nil else { return nil }
        return Choice(combo: combo)
    }

    /// Used by macOS or by the standard menus.
    private static let reserved: Set<String> = [
        "⌘A", "⌘C", "⌘V", "⌘X", "⌘Z", "⇧⌘Z", "⌥⇧⌘V", "⌘Q", "⇧⌘Q", "⌥⌘Q", "⌃⌘Q", "⌘W", "⌥⌘W", "⇧⌘W", "⌘H", "⌥⌘H", "⌘M", "⌥⌘M",
        "⌘,", "⌘.", "⌘`", "⇧⌘`", "⌘?", "⇧⌘?", "⇧⌘/", "⌃⌘S", "⌥⌘S", "⌃⌘F", "⇧⌘3", "⇧⌘4", "⇧⌘5",
    ]

    private static func refusal(_ combo: KeyCombo, for action: AppShortcut) -> String? {
        if combo.key == KeyCombo.enter {
            return action == .continueLast && combo == .send ? nil : "Invio serve a mandare i messaggi e ad andare a capo."
        }
        if !combo.modifiers.contains(.command) { return "Aggiungi ⌘: senza, questi tasti servono a scrivere." }
        return reserved.contains(combo.text) ? "\(combo.text) è riservata a macOS o ai menu standard." : nil
    }
}

/// The "Scorciatoie" settings: a click on the keys of an action, then the new ones.
struct ShortcutSettings: View {
    @ObservedObject var store: Store
    @State private var recording: AppShortcut?
    @State private var problem: (action: AppShortcut, text: String)?
    @State private var monitor: Any?

    var body: some View {
        Section {
            ForEach(AppShortcut.allCases) { row($0) }
        } footer: {
            HStack(alignment: .firstTextBaseline) {
                Text("Fai clic su una scorciatoia e premi i nuovi tasti: ⌫ la toglie, Esc annulla.")
                    .font(.callout).foregroundStyle(.secondary)
                Spacer()
                Button("Ripristina tutte") { stop(); store.shortcuts = ShortcutKeys(raw: "") }
                    .disabled(AppShortcut.allCases.allSatisfy(store.shortcuts.isStandard))
            }
        }
        .onDisappear { stop() }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didResignKeyNotification)) { _ in stop() }
    }

    private func row(_ action: AppShortcut) -> some View {
        let keys = recording == action ? "Premi i tasti…" : store.shortcuts[action]?.text ?? "Nessuna"
        return LabeledContent {
            HStack(spacing: 6) {
                if !store.shortcuts.isStandard(action) {
                    Button { choose(action.standard, for: action) } label: { Label("Ripristina “\(action.title)”", systemImage: "arrow.uturn.backward") }
                        .labelStyle(.iconOnly)
                        .buttonStyle(.borderless)
                        .help("Ripristina")
                }
                Button { recording == action ? stop() : start(action) } label: { Text(keys).frame(minWidth: 110) }
                    .accessibilityLabel("\(action.title): \(keys)")
            }
        } label: {
            Text(action.title)
            if let problem, problem.action == action { Text(problem.text).foregroundStyle(.red) }
        }
    }

    private func start(_ action: AppShortcut) {
        stop()
        recording = action
        // Before the menus, which would run the action that has those keys now.
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            MainActor.assumeIsolated { pressed(event, for: action) }
            return nil
        }
    }

    private func stop() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        recording = nil
        problem = nil
    }

    private func pressed(_ event: NSEvent, for action: AppShortcut) {
        guard !event.isARepeat else { return }
        let isPlain = event.modifierFlags.isDisjoint(with: [.command, .option, .control, .shift])
        switch event.keyCode {
        case 53 where isPlain: stop() // Esc
        case 51 where isPlain, 117 where isPlain: choose(nil, for: action) // the two delete keys
        default:
            if let combo = KeyCombo(event: event) { choose(combo, for: action) }
            else { problem = (action, "Usa una lettera, un numero o un segno di punteggiatura.") }
        }
    }

    private func choose(_ combo: KeyCombo?, for action: AppShortcut) {
        if let combo, let text = store.shortcuts.problem(combo, for: action) { problem = (action, text); return }
        store.shortcuts.set(combo, for: action)
        stop()
    }
}
