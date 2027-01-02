// Only in the version made by `scripts/make_ipa.sh --prova-notifiche`, to learn what reaches an app installed by AltStore or SideStore
// (trial P of `specs/011-native-ios/quickstart.md`). Never in the published app.
#if NOTICE_TRIAL
import SwiftUI
import UIKit
import UserNotifications

@MainActor @Observable final class NoticeTrial {
    static let shared = NoticeTrial()
    var token: String?
    var problem: String?
    private(set) var keychain = "Non ancora provato"
    private(set) var entry: NoticeKeys.Entry?

    /// From the profile of who signed the app: nothing else knows the real name of the app nor whether Apple lets it receive notices.
    let (topic, environment): (String?, String?) = {
        guard let url = Bundle.main.url(forResource: "embedded", withExtension: "mobileprovision"), let data = try? Data(contentsOf: url),
              let from = data.range(of: Data("<?xml".utf8)), let to = data.range(of: Data("</plist>".utf8), in: from.lowerBound..<data.endIndex),
              let plist = try? PropertyListSerialization.propertyList(from: data[from.lowerBound..<to.upperBound], format: nil) as? [String: Any],
              let rights = plist["Entitlements"] as? [String: Any] else { return (nil, nil) }
        return (Bundle.main.bundleIdentifier, rights["aps-environment"] as? String)
    }()

    func start() async {
        let new = entry ?? NoticeKeys.Entry(mac: "prova", link: UUID().uuidString, key: NoticeBox.newKey())
        do {
            try NoticeKeys.save(new)
            entry = try NoticeKeys.all().first { $0.link == new.link }
            keychain = entry == nil ? "Salvato ma non ritrovato" : "Funziona nell'app"
        } catch { (entry, keychain) = (new, "Errore \((error as? NoticeKeys.Failure)?.status ?? 0): arriverà solo il testo generico") }
        guard (try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound])) == true else {
            problem = "Le notifiche sono spente nelle Impostazioni dell'iPhone."
            return
        }
        UIApplication.shared.registerForRemoteNotifications()
    }

    /// For `scripts/prova-notifica.sh` on the Mac.
    var text: String? {
        guard let token, let topic, let environment, let entry,
              let data = try? JSONEncoder().encode(["token": token, "topic": topic, "environment": environment, "link": entry.link, "key": entry.key.base64EncodedString()]) else { return nil }
        return data.base64EncodedString()
    }
}

final class TrialDelegate: NSObject, UIApplicationDelegate {
    func application(_ app: UIApplication, didRegisterForRemoteNotificationsWithDeviceToken token: Data) {
        (NoticeTrial.shared.token, NoticeTrial.shared.problem) = (token.map { String(format: "%02x", $0) }.joined(), nil)
    }
    func application(_ app: UIApplication, didFailToRegisterForRemoteNotificationsWithError error: Error) {
        NoticeTrial.shared.problem = error.localizedDescription
    }
}

struct NoticeTrialView: View {
    private let trial = NoticeTrial.shared

    var body: some View {
        Form {
            Section {
                LabeledContent("Nome dell'app", value: trial.topic ?? "Profilo non trovato")
                LabeledContent("Ambiente di Apple", value: trial.environment ?? "Assente")
                LabeledContent("Portachiavi condiviso", value: trial.keychain)
                LabeledContent("Registrazione", value: trial.problem ?? (trial.token == nil ? "In attesa…" : "Riuscita"))
            } footer: {
                Text("Se l'ambiente è assente, l'account è gratuito oppure Push Notifications non è attivo per questo nome nel sito di Apple: attivalo, poi rinnova l'app.")
            }
            Section {
                Button("Copia i dati per il Mac", systemImage: "doc.on.doc") { UIPasteboard.general.string = trial.text }.disabled(trial.text == nil)
            } footer: {
                Text("Incollali sul Mac nel comando della prova, poi chiudi l'app e blocca il telefono. Servono solo a mandare avvisi a questo telefono.")
            }
        }
        .navigationTitle("Prova notifiche")
        .task { await trial.start() }
    }
}
#endif
