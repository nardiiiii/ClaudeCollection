import SwiftUI

/// The list of the Macs with what is open beside it, or over it on a narrow screen.
struct RootView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.horizontalSizeClass) private var width
    @State private var isAddingMac = false

    var body: some View {
        content
            .onChange(of: width, initial: true) { model.isCompact = width == .compact }
            .onChange(of: scenePhase, initial: true) { _, phase in
                switch phase {
                case .active: model.activate()
                case .background: model.deactivate()
                default: break
                }
            }
            #if DEBUG
            .task { // the simulator has no camera: simctl launch … -code "claudecollection://link?…"
                if let code = UserDefaults.standard.string(forKey: "code") { _ = await model.pair(code) }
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
            columns.sheet(isPresented: $isAddingMac) { pairing { isAddingMac = false } }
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
        return NavigationSplitView(preferredCompactColumn: $model.column) {
            MacListView {
                model.forgetPairingProblem()
                isAddingMac = true
            }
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
            case .project(let project): ChatListView(session: session, project: project).id(place)
            case .chat: ChatView(session: session, view: place.view).id(place)
            case .newChat: NewChatView(session: session, view: place.view).id(place)
            case .agent: AgentView(session: session, view: place.view).id(place)
            case .shell: ShellView(session: session, view: place.view).id(place)
            default: EmptyView()
            }
        }
    }

    private func pairing(onCancel: (() -> Void)?) -> some View {
        PairView(problem: model.pairingProblem, isWorking: model.isPairing, onCancel: onCancel) { code in
            Task { if await model.pair(code) { isAddingMac = false } }
        }
    }
}
