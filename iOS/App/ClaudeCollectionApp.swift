import SwiftUI

@main
struct ClaudeCollectionApp: App {
    @StateObject private var link = MacLink()
    @StateObject private var lock = AppLock()

    var body: some Scene {
        WindowGroup { RootView().environmentObject(link).environmentObject(lock) }
    }
}

/// What to show for each state of the link.
struct RootView: View {
    @EnvironmentObject private var link: MacLink
    @EnvironmentObject private var lock: AppLock
    @Environment(\.scenePhase) private var scenePhase
    private enum Panel: String, Identifiable { case settings, pairing; var id: String { rawValue } }
    @State private var panel: Panel?
    /// Read while another Mac is linked: replacing it needs a yes.
    @State private var otherCode: String?

    var body: some View {
        ZStack {
            // Kept under whatever covers it, so that the view comes back where it was.
            if link.showsPages, let key = link.mac?.key {
                PageView(link: link, onSettings: { panel = .settings })
                    .id(key) // another Mac, another page
                    .ignoresSafeArea(.container)
                    .accessibilityHidden(isCovered)
            }
            content.accessibilityHidden(lock.needsUnlock)
            if lock.needsUnlock || lock.isCovered { LockView(lock: lock) }
        }
            .onChange(of: scenePhase, initial: true) { _, phase in
                lock.sceneChanged(phase)
                switch phase {
                case .active: link.activate()
                case .background: link.deactivate()
                default: break
                }
            }
            // A panel stands above the lock too.
            .onChange(of: lock.needsUnlock) { _, needsUnlock in if needsUnlock { panel = nil } }
            .sheet(item: $panel) { panel in
                switch panel {
                case .settings:
                    SettingsView(lock: lock, address: link.host?.address, macVersion: link.macVersion, onRelink: { link.forgetProblem(); self.panel = .pairing }, onUnlink: unlink)
                case .pairing:
                    pairing { self.panel = nil }
                        .alert("Sostituire il Mac collegato?", isPresented: Binding { otherCode != nil } set: { if !$0 { otherCode = nil } }, presenting: otherCode) { code in
                            Button("Sostituisci", role: .destructive) { pair(code) }
                            Button("Annulla", role: .cancel) {}
                        } message: { _ in Text("L'app ricorda un solo Mac alla volta. Per tornare a quello attuale servirà un nuovo codice.") }
                }
            }
            #if DEBUG
            .task { // the simulator has no camera: simctl launch … -code "claudecollection://link?…"
                if let code = UserDefaults.standard.string(forKey: "code"), link.mac == nil { await link.pair(code) }
            }
            #endif
    }

    private var isCovered: Bool {
        if lock.needsUnlock { return true }
        if case .linked = link.state { return false }
        return true
    }

    private func unlink() {
        link.unlink()
        lock.reset()
        PageView.forget()
    }

    @ViewBuilder private var content: some View {
        switch link.state {
        case .unlinked: pairing(onCancel: nil)
        case .opening: Color(uiColor: .systemBackground).ignoresSafeArea()
        case .linked: EmptyView() // the pages
        case .searching(let status):
            SearchView(status: status, onRetry: link.retry, onCancel: link.cancelSearch, onAddress: link.connect(to:), onSettings: { panel = .settings })
        case .revoked:
            notice("Questo iPhone non è più collegato", "link.badge.plus", "Il collegamento è stato tolto dal Mac. Per usare di nuovo l'app inquadra un nuovo codice.") {
                Button("Collega di nuovo", action: unlink).buttonStyle(.borderedProminent)
            }
        case .incompatible(let isAppOld):
            notice(isAppOld ? "Aggiorna l'app" : "Aggiorna ClaudeCollection sul Mac", "arrow.down.circle",
                   isAppOld ? "Questa versione è troppo vecchia per il tuo Mac. Aggiornala dal programma con cui l'hai installata."
                            : "La versione sul Mac è troppo vecchia per questa app.") {
                Button("Riprova") { link.retry() }.buttonStyle(.borderedProminent)
            }
        case .unreadable:
            notice("Portachiavi non disponibile", "key.slash", "L'iPhone non permette di leggere il collegamento salvato. Sblocca l'iPhone e riprova.") {
                Button("Riprova") { link.activate() }.buttonStyle(.borderedProminent)
            }
        }
    }

    private func notice(_ title: String, _ symbol: String, _ text: String, @ViewBuilder actions: () -> some View) -> some View {
        ContentUnavailableView { Label(title, systemImage: symbol) } description: { Text(text) } actions: { actions() }
    }

    private func pairing(onCancel: (() -> Void)?) -> some View {
        PairView(problem: link.pairingProblem, isWorking: link.isPairing, onCancel: onCancel) { code in
            if link.mac == nil { pair(code) } else if otherCode == nil { otherCode = code }
        }
    }

    private func pair(_ code: String) {
        Task {
            await link.pair(code)
            if link.pairingProblem == nil { panel = nil }
        }
    }
}
