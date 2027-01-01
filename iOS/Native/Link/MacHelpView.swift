import SwiftUI
import UIKit

/// Help for one Mac that is not linked: what it shows, what to check, and the address written by hand.
struct MacHelpView: View {
    let session: MacSession
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    @State private var showsAddress = false

    /// Same hints as the search page; the last one is about changing Mac, which the list handles.
    private static let tips: [(text: String, symbol: String)] = [
        ("Il Mac è acceso e non è in stop.", "desktopcomputer"),
        ("ClaudeCollection è aperta, con l'accesso per l'app attivo.", "lock.shield"),
        ("Se sei fuori casa, WireGuard è acceso e dà accesso a tutta la rete di casa.", "network"),
        ("Se hai cambiato Mac, collega quello nuovo con il suo codice.", "arrow.triangle.2.circlepath")
    ]

    var body: some View {
        NavigationStack {
            ScrollView {
                content
                    .frame(maxWidth: 480)
                    .padding(24)
                    .frame(maxWidth: .infinity)
            }
            .navigationTitle(session.name)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Fine") { dismiss() }
                }
            }
            .sheet(isPresented: $showsAddress) { MacAddressSheet(session: session) }
            // Why: once the Mac answers there is nothing left to explain.
            .onChange(of: session.isLinked) { _, linked in
                if linked { dismiss() }
            }
        }
    }

    private var content: some View {
        VStack(spacing: 16) {
            icon
            Text(title)
                .font(.title2.bold())
                .multilineTextAlignment(.center)
                .accessibilityAddTraits(.isHeader)
            if let detail {
                Text(detail)
                    .font(.body)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }
            if showsHints { hints }
            actions
        }
        .frame(maxWidth: .infinity)
    }

    @ViewBuilder private var icon: some View {
        if let symbol {
            Image(systemName: symbol)
                .font(.largeTitle)
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
        } else {
            ProgressView().controlSize(.large)
        }
    }

    private var hints: some View {
        VStack(alignment: .leading, spacing: 12) {
            ForEach(Self.tips, id: \.text) { hint in
                Label(hint.text, systemImage: hint.symbol)
            }
        }
        .foregroundStyle(.secondary)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.vertical, 4)
    }

    @ViewBuilder private var actions: some View {
        if case .notFound(let reason) = session.state {
            VStack(spacing: 12) {
                if reason == .denied {
                    button("Apri Impostazioni", prominent: true, action: openSettings)
                }
                button("Riprova", prominent: reason != .denied) { session.retry() }
                button("Inserisci indirizzo") { showsAddress = true }
            }
            .controlSize(.large)
        }
    }

    /// Why: one helper keeps the primary action prominent, as on the search page.
    @ViewBuilder
    private func button(_ title: String, prominent: Bool = false, action: @escaping () -> Void) -> some View {
        if prominent {
            Button(title, action: action).buttonStyle(.borderedProminent).frame(maxWidth: .infinity)
        } else {
            Button(title, action: action).buttonStyle(.bordered).frame(maxWidth: .infinity)
        }
    }

    private func openSettings() {
        if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
    }

    private var title: String {
        switch session.state {
        case .opening, .reconnecting, .linked: "Collegamento…"
        case .searching: "Cerco il Mac…"
        case .notFound(.offline): "iPhone senza rete"
        case .notFound(.denied): "Serve l'accesso alla rete locale"
        case .notFound(.noMac): "Mac non trovato"
        case .revoked: "Non più collegato"
        case .incompatible: "Versione non compatibile"
        }
    }

    private var detail: String? {
        switch session.state {
        case .notFound(.offline): "Attiva il Wi-Fi o i dati cellulare, poi riprova."
        case .notFound(.denied): "Senza questo permesso l'app non può raggiungere il Mac in casa. Attivalo in Impostazioni › ClaudeCollection › Rete locale."
        case .notFound(.noMac(let isTooLarge)):
            isTooLarge ? "Questa rete è molto grande: ho provato solo una parte degli indirizzi. Se conosci quello del Mac, inseriscilo." : nil
        case .revoked: "Il collegamento è stato tolto dal Mac. Inquadra un nuovo codice."
        case .incompatible(let isAppOld):
            isAppOld ? "Questa versione dell'app è troppo vecchia per il Mac: aggiornala." : "ClaudeCollection sul Mac è troppo vecchia per questa app: aggiornala."
        default: nil
        }
    }

    /// The symbol of a state that waits for the user; nil while the app is still working on it.
    private var symbol: String? {
        switch session.state {
        case .notFound(.offline): "wifi.slash"
        case .notFound(.denied): "lock.shield"
        case .notFound(.noMac): "desktopcomputer"
        case .revoked: "xmark.circle"
        case .incompatible: "exclamationmark.triangle"
        default: nil
        }
    }

    private var showsHints: Bool {
        switch session.state {
        case .searching, .notFound(.noMac): true
        default: false
        }
    }
}

/// Sheet where the address of the Mac is typed; it closes itself once the Mac answers.
private struct MacAddressSheet: View {
    let session: MacSession
    @Environment(\.dismiss) private var dismiss
    @State private var text = ""
    @State private var busy = false
    @State private var problem: String?

    private var address: IPv4? { IPv4(text.trimmingCharacters(in: .whitespacesAndNewlines)) }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("192.168.1.20", text: $text)
                        .keyboardType(.numbersAndPunctuation)
                        .autocorrectionDisabled()
                        .disabled(busy)
                } footer: {
                    Text("Lo trovi sul Mac in Impostazioni di Sistema › Rete.")
                }
                if let problem {
                    Section {
                        Label(problem, systemImage: "exclamationmark.triangle")
                    }
                }
            }
            .navigationTitle("Inserisci indirizzo")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Annulla") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    if busy {
                        ProgressView()
                    } else {
                        Button("Collega", action: connect).disabled(address == nil)
                    }
                }
            }
        }
    }

    /// Why: a wrong answer keeps the sheet open with the text still there, so the user can correct it.
    private func connect() {
        guard let address else { return }
        busy = true
        problem = nil
        Task {
            let failure = await session.connect(to: address)
            busy = false
            if let failure { problem = message(for: failure) } else { dismiss() }
        }
    }

    private func message(for failure: LinkFailure) -> String {
        switch failure {
        case .stranger: "A questo indirizzo risponde un altro dispositivo, non questo Mac. Non gli è stato inviato nulla."
        case .denied: "Serve l'accesso alla rete locale: attivalo nelle Impostazioni dell'iPhone."
        case .silent: "Nessuna risposta. Controlla l'indirizzo e che ClaudeCollection sia aperta sul Mac."
        case .broken: "Il collegamento si è interrotto. Riprova."
        }
    }
}
