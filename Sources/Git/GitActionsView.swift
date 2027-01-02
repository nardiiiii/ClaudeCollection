import SwiftUI
import AppKit

// The menus and dialogs of the Git actions. What they do is decided in GitMenu and GitActions: here only drawing and the outcome.

/// Starts the actions of the Git view: asks with a form when needed, then does what the outcome says.
@MainActor
final class GitActionRunner: ObservableObject {
    struct Request: Identifiable {
        let id = UUID()
        let action: GitAction
        let form: GitForm
    }
    struct Notice: Identifiable {
        let id = UUID()
        let title: String
        let text: String
    }
    let git: GitStore
    /// The form on screen, if any.
    @Published var form: Request?
    @Published var notice: Notice?

    init(git: GitStore) { self.git = git }

    func run(_ action: GitAction) {
        Task {
            do {
                switch try await self.git.begin(action) {
                case .form(let form): self.form = Request(action: action, form: form)
                case .done(let outcome): self.handle(outcome)
                }
            } catch {
                self.fail(error)
            }
        }
    }

    func submit(_ request: Request, values: [String: String]) {
        form = nil
        Task {
            // An alert that comes while the sheet is still closing is lost.
            async let closed: Void? = try? Task.sleep(for: .milliseconds(500))
            do {
                let outcome = try await self.git.perform(request.action, values: values, head: request.form.head)
                if case .message = outcome { _ = await closed }
                self.handle(outcome)
            } catch {
                _ = await closed
                self.fail(error)
            }
        }
    }

    private func handle(_ outcome: GitOutcome) {
        switch outcome {
        case .none:
            break
        case .copy(let text):
            Store.copy(text)
        case .open(let address):
            guard let url = URL(string: address), let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https" else { return }
            NSWorkspace.shared.open(url)
        case .reveal(let path):
            Store.reveal(path)
        case .message(let title, let text):
            notice = Notice(title: title, text: text)
        case .terminal(let program, let arguments, let directory):
            let cmd = "cd \(Launcher.shellQuote(directory)) && clear && " + ([program] + arguments).map(Launcher.shellQuote).joined(separator: " ")
            let chosen = UserDefaults.standard.string(forKey: "terminal").flatMap(TerminalApp.init(rawValue:))
            Launcher.run(cmd, in: chosen.flatMap { $0 == .app ? nil : $0 } ?? .terminal)
        }
    }

    private func fail(_ error: Error) {
        notice = Notice(title: "Operazione non riuscita", text: GitCommand.explanation(of: error))
    }
}

// MARK: - Menus

/// The items of a menu, recursively. Submenus and dividers are drawn as they are.
struct GitMenuItems: View {
    let items: [GitMenuItem]
    let run: (GitAction) -> Void

    var body: some View {
        ForEach(items.indices, id: \.self) { index in
            let item = items[index]
            switch item.content {
            case .divider:
                Divider()
            case .submenu(let children):
                Menu { GitMenuItems(items: children, run: run) } label: { caption(item) }
            case .action(let action):
                Button(role: item.isDestructive ? .destructive : nil) { run(action) } label: { caption(item) }
            }
        }
    }

    @ViewBuilder private func caption(_ item: GitMenuItem) -> some View {
        if let symbol = item.symbol { Label(item.title, systemImage: symbol) } else { Text(item.title) }
    }
}

/// The menu of a step of the graph. The menu is computed only when it is opened.
struct GitStepMenu: View {
    let git: GitStore
    let id: String
    let run: (GitAction) -> Void

    var body: some View { GitMenuItems(items: git.menu(ofStep: id), run: run) }
}

/// The menu of a file of the list on screen.
struct GitFileMenu: View {
    let git: GitStore
    let id: String
    let run: (GitAction) -> Void

    var body: some View { GitMenuItems(items: git.menu(ofFile: id), run: run) }
}

struct GitRepositoryMenu: View {
    let git: GitStore
    let run: (GitAction) -> Void

    var body: some View { GitMenuItems(items: git.repositoryMenu, run: run) }
}

struct GitOperationMenu: View {
    let git: GitStore
    let run: (GitAction) -> Void

    var body: some View { GitMenuItems(items: git.operationMenu, run: run) }
}

// MARK: - Form

/// Asks what an action needs. Nothing starts until the confirm button.
struct GitFormSheet: View {
    let request: GitActionRunner.Request
    let submit: ([String: String]) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var values: [String: String]
    @FocusState private var focus: String?

    init(request: GitActionRunner.Request, submit: @escaping ([String: String]) -> Void) {
        self.request = request
        self.submit = submit
        _values = State(initialValue: Dictionary(request.form.fields.map { ($0.id, $0.value) }, uniquingKeysWith: { first, _ in first }))
    }

    private var isBlocked: Bool {
        request.form.fields.contains { $0.isRequired && (values[$0.id] ?? "").trimmingCharacters(in: .whitespaces).isEmpty }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(request.form.title).font(.headline)
            if !request.form.text.isEmpty {
                Text(request.form.text).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            Form {
                ForEach(request.form.fields, id: \.id) { field in row(field) }
            }
            .formStyle(.columns)
            .fixedSize(horizontal: false, vertical: true)
            HStack {
                Spacer()
                Button("Annulla") { dismiss() }.keyboardShortcut(.cancelAction)
                confirm
            }
        }
        .padding(20)
        .frame(width: 460)
        .onAppear { focus = request.form.fields.first { $0.kind == .text }?.id }
    }

    @ViewBuilder private var confirm: some View {
        if request.form.isDestructive {
            Button(request.form.confirm, role: .destructive) { submit(values) }.disabled(isBlocked)
        } else {
            Button(request.form.confirm) { submit(values) }.keyboardShortcut(.defaultAction).disabled(isBlocked)
        }
    }

    @ViewBuilder private func row(_ field: GitForm.Field) -> some View {
        switch field.kind {
        case .text:
            TextField(field.label, text: binding(field.id), prompt: field.hint.map { Text($0) })
                .focused($focus, equals: field.id)
                .fixedSize(horizontal: false, vertical: true)
        case .toggle:
            Toggle(field.label, isOn: Binding(get: { values[field.id] == "true" }, set: { values[field.id] = $0 ? "true" : "false" }))
                .toggleStyle(.checkbox)
                .fixedSize(horizontal: false, vertical: true)
        case .choice(let options):
            if options.count > 3 {
                picker(field, options).pickerStyle(.menu)
            } else {
                picker(field, options).pickerStyle(.radioGroup)
            }
        }
    }

    private func picker(_ field: GitForm.Field, _ options: [GitForm.Field.Option]) -> some View {
        Picker(field.label, selection: binding(field.id)) {
            ForEach(options, id: \.value) { Text($0.label).tag($0.value) }
        }
        .fixedSize(horizontal: false, vertical: true)
    }

    private func binding(_ id: String) -> Binding<String> {
        Binding(get: { values[id] ?? "" }, set: { values[id] = $0 })
    }
}
