import SwiftUI

/// What the user is doing to the folder of a project. Above the lists and not in a row, which goes away with its project.
@MainActor @Observable final class ProjectDesk {
    struct Target { let session: MacSession, id: String, name: String }
    /// The Mac wants the user to confirm, with these words.
    struct Doubt { let target: Target, action: String, params: JSONObject, title: String, button: String, message: String }
    /// Where a new project may go; the folder is only the first one proposed.
    struct Creation: Identifiable { let session: MacSession, folder: String?; var id: String { session.id } }

    var creation: Creation?
    /// With what the Mac wants the user to know before.
    struct Renaming { let target: Target, note: String }
    var renaming: Renaming?
    var name = ""
    var doubt: Doubt?
    @ObservationIgnored weak var model: AppModel?

    /// The Mac is asked first, with the name as it is: whoever cannot rename it knows before writing. And there is one question
    /// only, because iOS drops an alert that comes while another one is closing.
    func startRename(_ target: Target) {
        Task {
            switch await target.session.act("project.rename", ["project": target.id, "name": target.name]) {
            case .refused("needsConfirmation", let note): (name, renaming) = (target.name, Renaming(target: target, note: note))
            case let outcome: model?.actionProblem = outcome.problem
            }
        }
    }

    func rename(_ target: Target) {
        let new = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !new.isEmpty, new != target.name else { return }
        ask("project.rename", ["name": new, "confirmed": true], target)
    }
    func trash(_ target: Target) { ask("project.trash", [:], target, title: "Spostare “\(target.name)” nel Cestino del Mac?", button: "Sposta nel Cestino") }
    func duplicate(_ target: Target) { ask("project.duplicate", [:], target) }
    func setFavorite(_ value: Bool, _ target: Target) { ask("project.favorite", ["value": value], target) }

    func confirm(_ doubt: Doubt) {
        var params = doubt.params
        params["confirmed"] = true
        ask(doubt.action, params, doubt.target)
    }

    private func ask(_ action: String, _ params: JSONObject, _ target: Target, title: String = "", button: String = "") {
        Task {
            switch await target.session.act(action, params.merging(["project": target.id]) { $1 }, patience: Self.patience) {
            case .done(let result):
                if action == "project.rename" { model?.projectLeft(target.id, for: result.text("project"), on: target.session) }
                if action == "project.trash" { model?.projectLeft(target.id, for: nil, on: target.session) }
            case .refused("needsConfirmation", let message):
                doubt = Doubt(target: target, action: action, params: params, title: title, button: button, message: message)
            case let outcome: model?.actionProblem = outcome.problem
            }
        }
    }

    /// A large project takes a while to copy.
    static let patience = ActionPatience(running: 900)
}

/// The actions on a project of the list, as in the sidebar of the Mac.
struct ProjectMenu: View {
    let session: MacSession
    let project: RemoteOverview.Project
    @Environment(AppModel.self) private var model

    var body: some View {
        let desk = model.desk, target = ProjectDesk.Target(session: session, id: project.id, name: project.name)
        if session.canChangeProjects {
            Button("Nuova chat", systemImage: "square.and.pencil") {
                model.open(Place(mac: session.id, view: .project(project.id)))
                model.path.append(Place(mac: session.id, view: .newChat(project: project.id)))
            }
            Button(project.isFavorite ? "Rimuovi dai preferiti" : "Aggiungi ai preferiti", systemImage: project.isFavorite ? "star.slash" : "star") {
                desk.setFavorite(!project.isFavorite, target)
            }
            if project.isContainer || project.isRoot {
                Button("Nuovo progetto…", systemImage: "folder.badge.plus") { desk.creation = .init(session: session, folder: project.id) }
            }
            Divider()
            Button("Rinomina…", systemImage: "pencil") { desk.startRename(target) }.disabled(project.isFixed)
            Button("Duplica", systemImage: "plus.square.on.square") { desk.duplicate(target) }.disabled(project.isRoot)
            Divider()
            Button("Sposta nel Cestino", systemImage: "trash", role: .destructive) { desk.trash(target) }.disabled(project.isFixed)
        }
    }
}

extension MacSession {
    /// False also for a Mac too old.
    var canChangeProjects: Bool { isLinked && canWrite && features.contains("projects") }
}

extension View {
    /// The questions of the desk.
    func projectDesk(_ desk: ProjectDesk) -> some View { modifier(DeskQuestions(desk: desk)) }
}

private struct DeskQuestions: ViewModifier {
    @Bindable var desk: ProjectDesk

    func body(content: Content) -> some View {
        content
            .sheet(item: $desk.creation) { NewProjectView(session: $0.session, folder: $0.folder) }
            .background {
                Color.clear.alert("Rinomina", isPresented: Binding { desk.renaming != nil } set: { if !$0 { desk.renaming = nil } }, presenting: desk.renaming) { renaming in
                    TextField("Nome", text: $desk.name)
                    Button("Annulla", role: .cancel) {}
                    Button("Rinomina") { desk.rename(renaming.target) }
                } message: { Text("Inserisci un nuovo nome per “\($0.target.name)”.\n\n\($0.note)") }
            }
            .background {
                Color.clear.alert(desk.doubt?.title ?? "", isPresented: Binding { desk.doubt != nil } set: { if !$0 { desk.doubt = nil } }, presenting: desk.doubt) { doubt in
                    Button("Annulla", role: .cancel) {}
                    Button(doubt.button, role: doubt.action == "project.trash" ? .destructive : nil) { desk.confirm(doubt) }
                } message: { Text($0.message) }
            }
    }
}

/// A new folder on the Mac, in one that already holds projects.
private struct NewProjectView: View {
    let session: MacSession
    @State var folder: String?
    @State private var name = ""
    @State private var startsChat = true
    @State private var isWorking = false
    @State private var problem: String?
    @FocusState private var isTyping: Bool
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss

    private var folders: [RemoteOverview.Project] {
        (session.overview?.projects.values.filter { $0.isContainer || $0.isRoot } ?? []).sorted { $0.path.localizedStandardCompare($1.path) == .orderedAscending }
    }
    private var chosen: RemoteOverview.Project? { folders.first { $0.id == folder } ?? folders.first(where: \.isRoot) ?? folders.first }
    private var canCreate: Bool { !isWorking && chosen != nil && !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Nome del progetto", text: $name).focused($isTyping).submitLabel(.done).onSubmit { if canCreate { create() } }
                    if folders.count > 1 {
                        Picker("Cartella", selection: Binding { chosen?.id } set: { folder = $0 }) {
                            ForEach(folders) { Text([$0.location, $0.name].filter { !$0.isEmpty }.joined(separator: "/")).tag(Optional($0.id)) }
                        }
                    }
                    Toggle("Avvia subito una chat con Claude", isOn: $startsChat)
                } footer: {
                    if let chosen { Text("Verrà creata una cartella con un CLAUDE.md in \(chosen.name), su \(session.name).") }
                    else { Text("Su \(session.name) non c'è ancora una cartella con dei progetti: sceglila dal Mac.") }
                }
                if let problem {
                    Section { Label(problem, systemImage: "exclamationmark.triangle").foregroundStyle(.red) }
                }
            }
            .navigationTitle("Nuovo progetto")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Annulla") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    if isWorking { ProgressView() } else { Button("Crea", action: create).disabled(!canCreate) }
                }
            }
            .onAppear { isTyping = true }
        }
        .presentationDetents([.medium, .large])
        .interactiveDismissDisabled(isWorking)
    }

    private func create() {
        guard let chosen else { return }
        (isWorking, problem) = (true, nil)
        Task {
            let outcome = await session.act("project.create", ["project": chosen.id, "name": name])
            isWorking = false
            guard case .done(let result) = outcome, let new = result.text("project") else { problem = outcome.problem; return }
            dismiss()
            model.open(Place(mac: session.id, view: .project(new)))
            if startsChat { model.path.append(Place(mac: session.id, view: .newChat(project: new))) }
        }
    }
}
