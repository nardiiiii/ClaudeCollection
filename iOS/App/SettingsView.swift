import SwiftUI

/// Settings of the app: the Mac it talks to, the lock, and the version.
struct SettingsView: View {
    @ObservedObject var lock: AppLock
    /// Where the Mac is now; nil if not found.
    let address: IPv4?
    /// May be empty.
    let macVersion: String
    /// Links another Mac.
    let onRelink: () -> Void
    /// Unlinks this Mac.
    let onUnlink: () -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var showsUnlinkConfirmation = false
    @State private var isWorkingOnLock = false
    @State private var lockProblem: String?

    private var appVersion: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "Sconosciuta"
    }

    /// Why: the toggle shows the saved state, which changes only after the recognition succeeds.
    private var lockBinding: Binding<Bool> {
        Binding(
            get: { lock.isOn },
            set: { newValue in
                isWorkingOnLock = true
                Task {
                    lockProblem = await lock.setOn(newValue)
                    isWorkingOnLock = false
                }
            }
        )
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("Mac") {
                    LabeledContent("Indirizzo", value: address?.description ?? "Non trovato")
                    LabeledContent("ClaudeCollection sul Mac", value: macVersion.isEmpty ? "Sconosciuta" : macVersion)
                    Button("Collega un altro Mac") {
                        dismiss()
                        onRelink()
                    }
                    Button("Scollega questo Mac", role: .destructive) {
                        showsUnlinkConfirmation = true
                    }
                }

                Section {
                    Toggle("Blocca con Face ID o codice", isOn: lockBinding)
                        .disabled(isWorkingOnLock)
                } header: {
                    Text("Protezione")
                } footer: {
                    Text("Chiede il riconoscimento all'apertura e dopo 5 minuti fuori dall'app, e nasconde i contenuti nell'elenco delle app aperte.")
                }

                Section("App") {
                    LabeledContent("Versione", value: appVersion)
                }
            }
            .navigationTitle("Impostazioni")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Fine") { dismiss() }
                }
            }
            .confirmationDialog("Scollegare questo Mac?", isPresented: $showsUnlinkConfirmation, titleVisibility: .visible) {
                Button("Scollega", role: .destructive) {
                    dismiss()
                    onUnlink()
                }
                Button("Annulla", role: .cancel) {}
            } message: {
                Text("Dal telefono si cancellano la chiave e le preferenze. Per ricollegarti servirà un nuovo codice. Sul Mac il telefono resta nell'elenco finché non lo revochi da lì.")
            }
            .alert("Protezione non cambiata", isPresented: Binding(
                get: { lockProblem != nil },
                set: { if !$0 { lockProblem = nil } }
            )) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(lockProblem ?? "")
            }
        }
    }
}
