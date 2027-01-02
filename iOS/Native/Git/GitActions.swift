import SwiftUI
import UIKit

/// Runs the actions of the Git view of one project. The Mac says what the menus hold and what the questions are:
/// this only shows them, and does on the phone what only the screen needs.
@MainActor
@Observable
final class GitRunner {
    struct Menu: Identifiable {
        let id = UUID()
        let title: String
        let target: MacSession.GitMenuTarget
        /// Nil while the Mac answers.
        var items: [GitMenuItem]?
        var problem: String?
    }

    struct Form: Identifiable {
        let id = UUID()
        let action: GitAction
        let form: GitForm
    }

    struct Notice: Equatable { let title: String, text: String }

    /// What is shown once the sheet or alert on screen has closed.
    private enum Next {
        case form(Form), notice(Notice), push(RemoteView), scroll(String)
    }

    let session: MacSession
    let project: String
    /// The part of the history chosen on the screen; the runner of a commit or of the changes only reads it.
    private let scope: Binding<GitScope>
    /// The Mac, to push a view on the phone; set by `gitActions`.
    @ObservationIgnored var model: AppModel?

    var menu: Menu?
    var form: Form?
    var notice: Notice?
    /// The commit chosen for a comparison, kept while the history is on screen.
    var picked: String?
    /// The commit the history scrolls to; cleared once it has.
    var scrollTarget: String?

    /// Goes up when a review changed: the commit on screen is read again.
    private(set) var reviewChanges = 0
    @ObservationIgnored private var queue: [Next] = []
    /// A sheet or an alert is on screen: nothing else is shown until its `screenClosed`.
    @ObservationIgnored private var isPresenting = false

    private static let reviewKinds: Set<GitAction.Kind> = [.beginReview, .endReview, .markReviewed, .markNotReviewed]

    init(session: MacSession, project: String, scope: Binding<GitScope>) {
        (self.session, self.project, self.scope) = (session, project, scope)
    }

    // MARK: Menus

    /// Opens the menu of a target. Its items come from the Mac.
    func open(_ target: MacSession.GitMenuTarget, title: String) {
        let menu = Menu(title: title, target: target)
        self.menu = menu
        isPresenting = true
        Task {
            do {
                let items = try await session.gitMenu(target, picked: picked, project: project)
                guard self.menu?.id == menu.id else { return }
                self.menu?.items = items
            } catch {
                guard self.menu?.id == menu.id else { return }
                self.menu?.problem = MacSession.words(for: error)
            }
        }
    }

    /// An item of a menu was chosen. The menu closes first: what it leads to is shown once it has gone.
    func choose(_ action: GitAction, in target: MacSession.GitMenuTarget) {
        menu = nil
        var file: (id: String, commit: String?, with: GitComparison?)?
        if case .file(let id, let commit, let with) = target { file = (id, commit, with) }
        switch action.kind {
        case .copy:
            UIPasteboard.general.string = action.value ?? action.commit ?? ""
        case .openIssue:
            open(link: action.value)
        case .pickForComparison:
            picked = action.commit
        case .filterBranch:
            guard let reference = action.reference else { return }
            let only = scope.wrappedValue.only
            scope.wrappedValue.only = only == [reference] ? [] : [reference]
        case .compareSelected:
            guard let commit = action.commit, let picked else { return }
            later(.push(.commit(project: project, scope: scope.wrappedValue, id: commit, with: .commit(picked))))
        case .compareFiles:
            guard let commit = action.commit else { return }
            later(.push(.commit(project: project, scope: scope.wrappedValue, id: commit, with: .files)))
        case .goToHead:
            guard let head = action.commit ?? session.git?.fields.head?.commit else { return }
            later(.scroll(head))
        case .showChange, .showWholeFile, .compareWithCurrent:
            let mode: GitFileMode = switch action.kind {
            case .showWholeFile: .whole
            case .compareWithCurrent: .current
            default: .change
            }
            guard let file else { return }
            later(.push(.difference(project: project, scope: scope.wrappedValue, commit: file.commit, file: file.id,
                                    path: action.value ?? "", with: file.with, mode: mode)))
        default:
            start(action)
        }
    }

    // MARK: Actions that ask

    /// What the Mac asks before the action, or what it does at once.
    private func start(_ action: GitAction) {
        Task {
            switch await session.beginGit(action, project: project) {
            case .form(let form): later(.form(Form(action: action, form: form)))
            case .done(let outcome): finish(action, outcome)
            case .failed(let text): later(.notice(Self.failure(text)))
            }
        }
    }

    /// The form was confirmed: the values go to the Mac, which does the action.
    func confirm(_ current: Form, values: [String: String]) {
        form = nil
        Task {
            switch await session.performGit(current.action, form: current.form, values: values, project: project) {
            case .form(let form): later(.form(Form(action: current.action, form: form)))
            case .done(let outcome): finish(current.action, outcome)
            case .failed(let text): later(.notice(Self.failure(text)))
            }
        }
    }

    private func finish(_ action: GitAction, _ outcome: GitOutcome) {
        if Self.reviewKinds.contains(action.kind) { reviewChanges += 1 }
        switch outcome {
        case .none, .reveal, .terminal: break
        case .copy(let text): UIPasteboard.general.string = text
        case .open(let url): open(link: url)
        case .message(let title, let text): later(.notice(Notice(title: title, text: text)))
        }
    }

    private static func failure(_ text: String) -> Notice {
        Notice(title: "Operazione non riuscita", text: text.isEmpty ? "Il Mac non ha potuto rispondere. Riprova." : text)
    }

    /// Only web addresses: what the Mac sends is not trusted to open anything else.
    private func open(link: String?) {
        guard let link, let url = URL(string: link), ["http", "https"].contains(url.scheme?.lowercased() ?? "") else { return }
        UIApplication.shared.open(url, options: [:], completionHandler: nil)
    }

    // MARK: Showing

    private func later(_ next: Next) {
        queue.append(next)
        flush()
    }

    /// Shows what waits, one sheet at a time: two cannot be swapped at once.
    private func flush() {
        while !isPresenting, !queue.isEmpty {
            switch queue.removeFirst() {
            case .form(let form):
                self.form = form
                isPresenting = true
            case .notice(let notice):
                self.notice = notice
                isPresenting = true
            case .push(let view):
                model?.path.append(Place(mac: session.id, view: view))
            case .scroll(let id):
                scrollTarget = id
            }
        }
    }

    /// Called by the sheets and the alert when they are gone.
    func screenClosed() {
        isPresenting = false
        flush()
    }
}

extension View {
    /// The menu, the form and the alert of a `GitRunner`: attached once to each screen that has them.
    func gitActions(_ runner: GitRunner) -> some View {
        modifier(GitActionsModifier(runner: runner))
    }

    /// The actions of one file of a commit or of the changes, from a swipe or a long press. Nothing when the Mac does not allow them.
    func gitFileMenu(_ runner: GitRunner, _ file: RemoteGitFile, commit: String?, with: GitComparison?) -> some View {
        let canAct = runner.session.canActOnGit
        return swipeActions(edge: .trailing) {
            if canAct {
                Button("Azioni", systemImage: "ellipsis") { runner.open(.file(file.id, commit: commit, with: with), title: file.name) }
            }
        }
        .contextMenu {
            if canAct {
                Button("Azioni…", systemImage: "ellipsis.circle") { runner.open(.file(file.id, commit: commit, with: with), title: file.name) }
            }
        }
    }
}

private struct GitActionsModifier: ViewModifier {
    let runner: GitRunner
    @Environment(AppModel.self) private var model

    func body(content: Content) -> some View {
        @Bindable var bound = runner
        content
            .onAppear { runner.model = model }
            .sheet(item: $bound.menu, onDismiss: runner.screenClosed) { menu in
                GitMenuSheet(runner: runner, menu: menu)
            }
            .sheet(item: $bound.form, onDismiss: runner.screenClosed) { form in
                GitFormSheet(runner: runner, current: form)
            }
            // A second alert goes on its own view: two on one view do not both show.
            .background {
                Color.clear
                    .alert(bound.notice?.title ?? "", isPresented: Binding(get: { bound.notice != nil }, set: { if !$0 { bound.notice = nil; runner.screenClosed() } })) {
                        Button("OK") {}
                    } message: {
                        Text(bound.notice?.text ?? "")
                    }
            }
    }
}

/// The items of a menu, in groups, as the Mac gives them; a submenu is another list.
struct GitMenuSheet: View {
    let runner: GitRunner
    /// The menu as the sheet was given it: it stays while the sheet closes.
    let menu: GitRunner.Menu

    var body: some View {
        NavigationStack {
            Group {
                if let problem = menu.problem {
                    ContentUnavailableView(problem, systemImage: "exclamationmark.triangle")
                } else if let items = menu.items {
                    if items.isEmpty {
                        ContentUnavailableView("Nessuna azione disponibile", systemImage: "checkmark.circle")
                    } else {
                        GitMenuList(runner: runner, items: items, target: menu.target)
                    }
                } else {
                    ProgressView("Lettura delle azioni…").frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
            .navigationTitle(menu.title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Chiudi") { runner.menu = nil } }
            }
        }
        .presentationDetents([.medium, .large])
    }
}

private struct GitMenuList: View {
    let runner: GitRunner
    let items: [GitMenuItem]
    let target: MacSession.GitMenuTarget

    var body: some View {
        List {
            ForEach(Array(Self.sections(items).enumerated()), id: \.offset) { _, group in
                Section {
                    ForEach(Array(group.enumerated()), id: \.offset) { _, item in
                        row(item)
                    }
                }
            }
        }
    }

    @ViewBuilder private func row(_ item: GitMenuItem) -> some View {
        switch item.content {
        case .submenu(let children):
            NavigationLink {
                GitMenuList(runner: runner, items: children, target: target)
                    .navigationTitle(item.title)
                    .navigationBarTitleDisplayMode(.inline)
            } label: {
                title(item)
            }
        case .action(let action):
            Button(role: item.isDestructive ? .destructive : nil) {
                runner.choose(action, in: target)
            } label: {
                title(item)
            }
        case .divider:
            EmptyView()
        }
    }

    @ViewBuilder private func title(_ item: GitMenuItem) -> some View {
        if let symbol = item.symbol {
            Label(item.title, systemImage: symbol)
        } else {
            Text(item.title)
        }
    }

    /// The dividers of the Mac separate the groups.
    private static func sections(_ items: [GitMenuItem]) -> [[GitMenuItem]] {
        var groups: [[GitMenuItem]] = [[]]
        for item in items {
            if case .divider = item.content { groups.append([]) } else { groups[groups.count - 1].append(item) }
        }
        return groups.filter { !$0.isEmpty }
    }
}

/// What an action asks: its text, and the fields the Mac listed.
struct GitFormSheet: View {
    let runner: GitRunner
    let current: GitRunner.Form
    @State private var values: [String: String]

    init(runner: GitRunner, current: GitRunner.Form) {
        self.runner = runner
        self.current = current
        _values = State(initialValue: Dictionary(current.form.fields.map { ($0.id, $0.value) }, uniquingKeysWith: { first, _ in first }))
    }

    private var canConfirm: Bool {
        !current.form.fields.contains { $0.isRequired && (values[$0.id] ?? "").trimmingCharacters(in: .whitespaces).isEmpty }
    }

    var body: some View {
        let form = current.form
        NavigationStack {
            Form {
                if !form.text.isEmpty {
                    Section { Text(form.text).textSelection(.enabled) }
                }
                if !form.fields.isEmpty {
                    Section {
                        ForEach(form.fields, id: \.id) { field in
                            input(field)
                        }
                    }
                }
            }
            .navigationTitle(form.title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Annulla") { runner.form = nil } }
                ToolbarItem(placement: .confirmationAction) {
                    Button(form.confirm) { runner.confirm(current, values: values) }
                        .tint(form.isDestructive ? .red : .accentColor)
                        .disabled(!canConfirm)
                }
            }
        }
    }

    @ViewBuilder private func input(_ field: GitForm.Field) -> some View {
        switch field.kind {
        case .text:
            VStack(alignment: .leading, spacing: 4) {
                Text(field.label).font(.footnote).foregroundStyle(.secondary)
                TextField("", text: text(field.id), prompt: field.hint.map { Text($0) })
                    .autocorrectionDisabled()
                    .textInputAutocapitalization(.never)
            }
        case .toggle:
            VStack(alignment: .leading, spacing: 4) {
                Toggle(field.label, isOn: flag(field.id))
                if let hint = field.hint { Text(hint).font(.footnote).foregroundStyle(.secondary) }
            }
        case .choice(let options):
            VStack(alignment: .leading, spacing: 4) {
                Picker(selection: text(field.id)) {
                    ForEach(options, id: \.value) { Text($0.label).tag($0.value) }
                } label: {
                    Text(field.label)
                }
                .pickerStyle(.menu)
                if let hint = field.hint { Text(hint).font(.footnote).foregroundStyle(.secondary) }
            }
        }
    }

    private func text(_ id: String) -> Binding<String> {
        Binding(get: { values[id] ?? "" }, set: { values[id] = $0 })
    }

    private func flag(_ id: String) -> Binding<Bool> {
        Binding(get: { values[id] == "true" }, set: { values[id] = $0 ? "true" : "false" })
    }
}
