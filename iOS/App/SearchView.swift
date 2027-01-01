import SwiftUI
import UIKit

/// Covers the open page while the app looks for the Mac, and says what to check when it is not found.
struct SearchView: View {
    let status: SearchStatus
    let onRetry: () -> Void
    let onCancel: () -> Void
    /// Tries an address written by hand. Nil if it worked, otherwise why not, in words for the user.
    let onAddress: (String) async -> String?
    /// To link another Mac, or to unlink this one.
    let onSettings: () -> Void

    @State private var showsAddress = false
    @Environment(\.openURL) private var openURL

    /// The page of this app in Settings; the system always provides it, so nil is never expected.
    private static let settingsURL = URL(string: UIApplication.openSettingsURLString)

    private static let hints: [SearchHint] = [
        SearchHint(text: "Il Mac è acceso e non è in stop.", symbol: "desktopcomputer"),
        SearchHint(text: "ClaudeCollection è aperta, con l'accesso per l'app attivo.", symbol: "lock.shield"),
        SearchHint(text: "Se sei fuori casa, WireGuard è acceso e dà accesso a tutta la rete di casa.", symbol: "network"),
        SearchHint(text: "Se hai cambiato Mac, collegalo di nuovo dalle impostazioni.", symbol: "arrow.triangle.2.circlepath")
    ]

    var body: some View {
        GeometryReader { proxy in
            ScrollView {
                content
                    .frame(maxWidth: 480)
                    .padding(24)
                    .frame(maxWidth: .infinity, minHeight: proxy.size.height)
            }
            .sheet(isPresented: $showsAddress) { AddressSheet(onAddress: onAddress) }
        }
        .background(Color(uiColor: .systemBackground).ignoresSafeArea())
        .overlay(alignment: .topTrailing) {
            Button("Impostazioni", systemImage: "gearshape", action: onSettings)
                .buttonStyle(.bordered)
                .controlSize(.small)
                .padding()
        }
        // Why: VoiceOver users do not see the page change, so the new state is announced once per title.
        .onChange(of: title) { _, newTitle in
            AccessibilityNotification.Announcement(newTitle).post()
        }
    }

    private var content: some View {
        VStack(spacing: 16) {
            icon
            Text(title)
                .font(.title2.bold())
                .multilineTextAlignment(.center)
                .accessibilityAddTraits(.isHeader)
            if let bodyText {
                Text(bodyText)
                    .font(.body)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }
            if showsHints { hintList }
            actions
        }
        .frame(maxWidth: .infinity)
    }

    @ViewBuilder private var icon: some View {
        if case .searching = status {
            ProgressView()
                .controlSize(.large)
                .padding(.bottom, 8)
        } else {
            Image(systemName: symbol)
                .font(.largeTitle)
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
        }
    }

    private var hintList: some View {
        VStack(alignment: .leading, spacing: 12) {
            ForEach(Self.hints) { hint in
                Label(hint.text, systemImage: hint.symbol)
            }
        }
        .foregroundStyle(.secondary)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.vertical, 4)
    }

    @ViewBuilder private var actions: some View {
        VStack(spacing: 12) {
            switch status {
            case .searching:
                button("Annulla", action: onCancel)
            case .cancelled:
                button("Riprova", prominent: true, action: onRetry)
                button("Inserisci indirizzo") { showsAddress = true }
            case .notFound(.offline):
                button("Riprova", prominent: true, action: onRetry)
            case .notFound(.denied):
                button("Apri Impostazioni", prominent: true) {
                    if let settingsURL = Self.settingsURL { openURL(settingsURL) }
                }
                button("Riprova", action: onRetry)
            case .notFound(.noMac):
                button("Riprova", prominent: true, action: onRetry)
                button("Inserisci indirizzo") { showsAddress = true }
            }
        }
        .controlSize(.large)
        .frame(maxWidth: .infinity)
    }

    /// Why: one helper keeps the primary action prominent everywhere, as the design asks.
    @ViewBuilder
    private func button(_ title: String, prominent: Bool = false, action: @escaping () -> Void) -> some View {
        if prominent {
            Button(title, action: action).buttonStyle(.borderedProminent).frame(maxWidth: .infinity)
        } else {
            Button(title, action: action).buttonStyle(.bordered).frame(maxWidth: .infinity)
        }
    }

    private var title: String {
        switch status {
        case .searching: "Cerco il Mac…"
        case .cancelled: "Ricerca interrotta"
        case .notFound(.offline): "iPhone senza rete"
        case .notFound(.denied): "Serve l'accesso alla rete locale"
        case .notFound(.noMac): "Mac non trovato"
        }
    }

    private var bodyText: String? {
        switch status {
        case .searching: "Provo gli indirizzi di questa rete e di quelle in cui l'ho già trovato."
        case .cancelled: nil
        case .notFound(.offline): "Attiva il Wi-Fi o i dati cellulare, poi riprova."
        case .notFound(.denied):
            "Senza questo permesso l'app non può raggiungere il Mac in casa. Attivalo in Impostazioni › ClaudeCollection › Rete locale."
        case .notFound(.noMac(let isTooLarge)):
            isTooLarge ? "Questa rete è molto grande: ho provato solo una parte degli indirizzi. Se conosci quello del Mac, inseriscilo." : nil
        }
    }

    private var symbol: String {
        switch status {
        case .searching: "magnifyingglass"
        case .cancelled: "xmark.circle"
        case .notFound(.offline): "wifi.slash"
        case .notFound(.denied): "lock.shield"
        case .notFound(.noMac): "desktopcomputer"
        }
    }

    private var showsHints: Bool {
        switch status {
        case .searching(let showsHelp): showsHelp
        case .notFound(.noMac): true
        default: false
        }
    }
}

/// One suggestion on the search page, with the symbol that goes beside it.
private struct SearchHint: Identifiable {
    let text: String
    let symbol: String
    var id: String { text }
}

/// Sheet where the user types the address of the Mac; it closes itself once the Mac answers.
private struct AddressSheet: View {
    let onAddress: (String) async -> String?
    @Environment(\.dismiss) private var dismiss
    @State private var text = ""
    @State private var busy = false
    @State private var problem: String?

    private var address: String { text.trimmingCharacters(in: .whitespacesAndNewlines) }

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
                        Button("Collega") { connect() }.disabled(IPv4(address) == nil)
                    }
                }
            }
        }
    }

    /// Why: a wrong answer keeps the sheet open with the text still there, so the user can correct it.
    private func connect() {
        let value = address
        guard IPv4(value) != nil else { return }
        busy = true
        problem = nil
        Task {
            let reason = await onAddress(value)
            busy = false
            if let reason { problem = reason } else { dismiss() }
        }
    }
}
