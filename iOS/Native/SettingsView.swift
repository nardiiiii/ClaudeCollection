import SwiftUI
import UIKit

/// Settings of the native app: the Macs, the notices, the lock and the version. Each Mac has its own page.
struct SettingsView: View {
    /// Links another Mac.
    let onAddMac: () -> Void

    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    @State private var isWorkingOnLock = false
    @State private var lockProblem: String?
    @AppStorage(ClawdSettings.isShownKey) private var showsClawd = true

    private var appVersion: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "Sconosciuta"
    }

    /// Why: the toggle shows the saved state, which changes only after the recognition succeeds.
    private var lockBinding: Binding<Bool> {
        Binding(
            get: { model.lock.isOn },
            set: { newValue in
                isWorkingOnLock = true
                Task {
                    lockProblem = await model.lock.setOn(newValue)
                    isWorkingOnLock = false
                }
            }
        )
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("Mac collegati") {
                    ForEach(model.list.sessions) { session in
                        NavigationLink(value: session.id) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(session.name)
                                Text(session.stateWords)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            .accessibilityElement(children: .combine)
                        }
                    }
                    Button("Collega un Mac", systemImage: "plus") {
                        dismiss()
                        onAddMac()
                    }
                }

                Section {
                    Toggle("Avvisa quando una chat ha bisogno di me", isOn: Binding(
                        get: { model.wantsNotices },
                        set: { model.wantsNotices = $0 }
                    ))
                    if model.wantsNotices && model.notices.isDenied {
                        Label("Le notifiche sono spente nelle Impostazioni dell'iPhone.", systemImage: "exclamationmark.triangle")
                        Button("Apri Impostazioni") {
                            if let url = URL(string: UIApplication.openNotificationSettingsURLString) {
                                openURL(url)
                            }
                        }
                    }
                } header: {
                    Text("Notifiche")
                } footer: {
                    Text("Quando una chat aspetta una risposta, finisce o si ferma per un errore. Per ora gli avvisi arrivano solo con l'app aperta.")
                }

                Section {
                    Toggle("Blocca con Face ID o codice", isOn: lockBinding)
                        .disabled(isWorkingOnLock)
                } header: {
                    Text("Protezione")
                } footer: {
                    Text("Chiede il riconoscimento all'apertura e dopo 5 minuti fuori dall'app, e nasconde i contenuti nell'elenco delle app aperte.")
                }

                Section("Clawd") {
                    Toggle("Mostra Clawd sopra il campo dei messaggi", isOn: $showsClawd)
                    NavigationLink("Guardaroba") { ClawdWardrobeView() }
                }

                Section("App") {
#if NOTICE_TRIAL
                    NavigationLink("Prova notifiche") { NoticeTrialView() }
#endif
                    LabeledContent("Versione", value: appVersion)
                }
            }
            .navigationTitle("Impostazioni")
            .navigationBarTitleDisplayMode(.inline)
            .navigationDestination(for: String.self) { id in
                if let session = model.list.session(id) {
                    MacSettings(session: session)
                }
            }
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Fine") { dismiss() }
                }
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

/// The settings of one linked Mac: its state, its address, its notices and unlinking.
private struct MacSettings: View {
    let session: MacSession

    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var confirmingUnlink = false

    var body: some View {
        Form {
            Section {
                LabeledContent("Stato", value: session.stateWords)
                LabeledContent("Indirizzo", value: session.mac.address.description)
                LabeledContent("ClaudeCollection sul Mac", value: session.version.isEmpty ? "Sconosciuta" : session.version)
            }

            Section {
                Toggle("Avvisi da questo Mac", isOn: Binding(
                    get: { !model.isMuted(session) },
                    set: { model.setMuted(!$0, session) }
                ))
                .disabled(!model.wantsNotices)
            } footer: {
                Text("Ad app chiusa non arrivano: questa versione li riceve solo mentre è aperta e collegata al Mac.")
            }

            Section {
                Button("Scollega questo Mac", role: .destructive) {
                    confirmingUnlink = true
                }
            }
        }
        .navigationTitle(session.name)
        .navigationBarTitleDisplayMode(.inline)
        .confirmationDialog("Scollegare \(session.name)?", isPresented: $confirmingUnlink, titleVisibility: .visible) {
            Button("Scollega", role: .destructive) {
                model.unlink(session)
                dismiss()
            }
        } message: {
            Text("Dal telefono si cancellano la chiave e ciò che lo riguarda. Gli altri Mac restano collegati. Per ricollegarlo servirà un nuovo codice.")
        }
    }
}

/// The state of a Mac in the words the list uses.
private extension MacSession {
    var stateWords: String {
        switch state {
        case .opening, .reconnecting: "Collegamento…"
        case .searching: "Cerco il Mac…"
        case .notFound: "Non trovato"
        case .revoked: "Non più collegato"
        case .incompatible(let isAppOld): isAppOld ? "Aggiorna l'app" : "Aggiorna il Mac"
        case .linked: "Collegato"
        }
    }
}
