import SwiftUI

/// A project on a Mac: its chats, its files and its history. Each side keeps its place while another one is on screen.
struct ProjectView: View {
    let session: MacSession
    let view: RemoteView
    @Environment(AppModel.self) private var model
    /// Chosen in the history and kept while the other sides are shown.
    @State private var allBranches: Bool
    @State private var actions: FileActions

    init(session: MacSession, view: RemoteView) {
        self.session = session
        self.view = view
        _actions = State(initialValue: FileActions(session: session, project: view.project))
        if case .git(_, let all) = view { _allBranches = State(initialValue: all) } else { _allBranches = State(initialValue: true) }
    }

    private enum Side: Hashable { case chats, files, git }

    private var project: String { view.project }

    private var side: Binding<Side> {
        Binding {
            switch view {
            case .files: .files
            case .git: .git
            default: .chats
            }
        } set: { side in
            switch side {
            case .chats: model.turn(to: .project(project))
            case .files: model.turn(to: .files(project: project))
            case .git: model.turn(to: .git(project: project, allBranches: allBranches))
            }
        }
    }

    @ViewBuilder private var newItem: some View {
        switch side.wrappedValue {
        case .chats:
            Button("Nuova chat", systemImage: "square.and.pencil") { model.path.append(Place(mac: session.id, view: .newChat(project: project))) }
                .disabled(!session.canWrite)
        case .files:
            Menu("Nuovo", systemImage: "plus") {
                Button("Nuovo file", systemImage: "doc.badge.plus") { actions.startCreate(in: "", isFolder: false) }
                Button("Nuova cartella", systemImage: "folder.badge.plus") { actions.startCreate(in: "", isFolder: true) }
            }
            .disabled(!session.canWrite)
        case .git: EmptyView()
        }
    }

    var body: some View {
        TabView(selection: side) {
            Tab("Chat", systemImage: "bubble.left.and.bubble.right", value: Side.chats) { ChatListView(session: session, project: project) }
            Tab("File", systemImage: "folder", value: Side.files) { FilesView(session: session, project: project, actions: actions) }
            Tab("Git", systemImage: "arrow.triangle.branch", value: Side.git) {
                GitView(session: session, project: project, allBranches: $allBranches)
            }
        }
        // Here and not inside: what a tab says about the bar does not reach the navigation stack around it.
        .navigationTitle(session.overview?.projects[project]?.name ?? "")
        .navigationSubtitle(session.name)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { ToolbarItem(placement: .primaryAction) { newItem } }
        .fileActions(actions)
        .onChange(of: allBranches) { model.turn(to: .git(project: project, allBranches: allBranches)) }
    }
}
