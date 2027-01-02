import SwiftUI

/// The list of the Macs with what is open beside it, or over it on a narrow screen.
struct RootView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.horizontalSizeClass) private var width
    @State private var isAddingMac = false
    /// Once the settings are closed: only one panel can be open.
    @State private var isAddingNext = false
    @State private var cover = LockWindow()

    var body: some View {
        content
            // The window of the lock takes a moment to come: nothing must be seen before.
            .overlay { if model.lock.isShown { Color(uiColor: .systemBackground).ignoresSafeArea() } }
            .onChange(of: model.lock.isShown, initial: true) { cover.update(model.lock) }
            .onChange(of: model.lock.needsUnlock) {
                cover.update(model.lock)
                model.askForNotices()
            }
            .onChange(of: width, initial: true) { model.isCompact = width == .compact }
            .onChange(of: scenePhase, initial: true) { _, phase in
                model.lock.sceneChanged(phase)
                switch phase {
                case .active: model.activate()
                case .background: model.deactivate()
                default: break
                }
            }
            #if DEBUG
            .task { // the simulator has no camera: simctl launch … -code "claudecollection://link?…"
                if let code = UserDefaults.standard.string(forKey: "code") { _ = await model.pair(code) }
                if UserDefaults.standard.bool(forKey: "settings") { model.isShowingSettings = true } // nor a finger, from a script
            }
            #endif
    }

    @ViewBuilder private var content: some View {
        if model.isUnreadable {
            ContentUnavailableView {
                Label("Portachiavi non disponibile", systemImage: "key.slash")
            } description: {
                Text("L'iPhone non permette di leggere i collegamenti salvati. Sblocca l'iPhone e riprova.")
            } actions: {
                Button("Riprova") { model.activate() }.buttonStyle(.borderedProminent)
            }
        } else if model.list.sessions.isEmpty {
            pairing(onCancel: nil)
        } else {
            @Bindable var model = model
            columns.sheet(isPresented: $isAddingMac) { pairing { isAddingMac = false } }
                .projectDesk(model.desk)
                .sharedFile(model.shared)
                .sheet(isPresented: $model.isShowingSettings, onDismiss: { if isAddingNext { (isAddingNext, isAddingMac) = (false, true) } }) {
                    SettingsView { model.forgetPairingProblem(); isAddingNext = true }
                }
        }
    }

    private var columns: some View {
        @Bindable var model = model
        return split.alert("Azione non riuscita", isPresented: Binding { model.actionProblem != nil } set: { if !$0 { model.actionProblem = nil } }) {
            Button("OK") {}
        } message: { Text(model.actionProblem ?? "") }
    }

    private var split: some View {
        @Bindable var model = model
        return NavigationSplitView(columnVisibility: $model.columns, preferredCompactColumn: $model.column) {
            MacListView(onAddMac: addMac)
        } detail: {
            NavigationStack(path: $model.path) {
                Group {
                    if let place = model.detail { destination(place) } else {
                        ContentUnavailableView("Scegli un progetto", systemImage: "folder", description: Text("Le sue chat compaiono qui."))
                    }
                }
                .navigationDestination(for: Place.self, destination: destination)
            }
        }
    }

    @ViewBuilder private func destination(_ place: Place) -> some View {
        if let session = model.list.session(place.mac) {
            switch place.view {
            case .project, .files, .git: ProjectView(session: session, view: place.view).id(place.mac + "|" + place.view.project)
            case .chat: ChatView(session: session, view: place.view).id(place)
            case .newChat: NewChatView(session: session, view: place.view).id(place)
            case .agent: AgentView(session: session, view: place.view).id(place)
            case .shell: ShellView(session: session, view: place.view).id(place)
            case .file(let project, let path): FileView(session: session, project: project, path: path).id(place)
            case .changes(let project, let scope): ChangesView(session: session, project: project, scope: scope).id(place)
            case .commit(let project, let scope, let id, let with): CommitView(session: session, project: project, scope: scope, id: id, with: with).id(place)
            case .difference(let project, _, let commit, let file, let path, let with, let mode):
                DifferenceView(session: session, project: project, commit: commit, file: file, path: path, with: with, mode: mode).id(place)
            }
        }
    }

    private func addMac() {
        model.forgetPairingProblem()
        isAddingMac = true
    }

    private func pairing(onCancel: (() -> Void)?) -> some View {
        PairView(problem: model.pairingProblem, isWorking: model.isPairing, onCancel: onCancel) { code in
            Task { if await model.pair(code) { isAddingMac = false } }
        }
    }
}
