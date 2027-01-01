import CoreImage.CIFilterBuiltins
import SwiftUI

struct PhoneSheet: View {
    @EnvironmentObject var phone: PhoneServer
    @Environment(\.dismiss) private var dismiss
    /// Measured height of the content above the buttons: a ScrollView alone would fill the sheet.
    @State private var contentHeight: CGFloat?
    /// The Mac had no local network when the code for the app was asked for.
    @State private var noLocalNetwork = false

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Consulta dal telefono").font(.title2.bold())
            if PhoneServer.offersApp { appAndPortal } else { portal }
            buttons
        }
        .padding(20)
        .frame(width: 440)
        .onAppear { pairAppIfNeeded() }
        .onChange(of: phone.appState) { _, _ in pairAppIfNeeded() }
        .onDisappear {
            phone.endPairing()
            phone.endAppPairing()
        }
    }

    /// Only with the app offered: its section, then the portal. The content scrolls, the buttons stay.
    private var appAndPortal: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                appSection
                Divider()
                Text("Portale nel browser").font(.headline)
                portal
            }
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { contentHeight = $0 }
        }
        .scrollBounceBehavior(.basedOnSize)
        .frame(height: contentHeight.map { min($0, 620) })
    }

    @ViewBuilder private var portal: some View {
        switch phone.state {
        case .on(let url):
            if let link = phone.pairing { code(link) } else { active(url) }
        case .starting: ProgressView().frame(maxWidth: .infinity)
        case .waiting(let expected): waiting(expected)
        case .off, .failed: explanation
        }
        if !phone.devices.isEmpty { devices }
    }

    private var buttons: some View {
        HStack {
            if phone.isEnabled, phone.state != .off { Button("Disattiva", role: .destructive) { phone.disable() } }
            Spacer()
            switch phone.state {
            case .on:
                if phone.pairing == nil { Button("Collega un telefono") { phone.startPairing() } }
                Button("Chiudi") { dismiss() }.keyboardShortcut(.defaultAction)
            case .waiting:
                Button("Usa questa rete") { phone.enable() }
                Button("Chiudi") { dismiss() }.keyboardShortcut(.defaultAction)
            default:
                Button("Annulla", role: .cancel) { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Attiva") { phone.enable() }.keyboardShortcut(.defaultAction).disabled(phone.state == .starting)
            }
        }
    }

    // MARK: The app

    private var appSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("App per iPhone").font(.headline)
            switch phone.appState {
            case .off:
                appExplanation
                Button("Attiva per l'app") { phone.enableApp() }
            case .starting:
                ProgressView().frame(maxWidth: .infinity)
            case .failed(let reason):
                Label(reason, systemImage: "exclamationmark.triangle").foregroundStyle(.red)
                Button("Disattiva per l'app") { phone.disableApp() }
            case .on:
                Label("Attivo", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
                if let link = phone.appPairing {
                    appCode(link)
                } else {
                    Button("Collega un iPhone") { startAppPairing() }
                    if noLocalNetwork, phone.appPairing == nil {
                        Text("Il Mac non è collegato a una rete locale: collegalo al Wi-Fi o a un cavo per mostrare il codice.")
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                Text("Se macOS lo chiede, consenti i collegamenti in entrata a ClaudeCollection.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Button("Disattiva per l'app", role: .destructive) { phone.disableApp() }
            }
        }
    }

    private var appExplanation: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label("Collega l'app per iPhone: trova questo Mac da sola anche quando cambia indirizzo.", systemImage: "iphone")
            Label("Il collegamento è sempre cifrato. Il Mac risponde anche sulle altre reti a cui lo colleghi, ma solo ai telefoni collegati.", systemImage: "lock")
            Label("Da fuori casa serve WireGuard.", systemImage: "network")
        }
        .fixedSize(horizontal: false, vertical: true)
    }

    private func appCode(_ link: LinkCode) -> some View {
        VStack(spacing: 12) {
            qrPicture(link.text, label: "Codice QR per collegare l'app")
            Text("Inquadralo con l'app ClaudeCollection dell'iPhone, non con la Fotocamera. Vale una volta sola, per 10 minuti e finché questo riquadro è aperto.")
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity)
    }

    /// Opens the code for a new iPhone, unless one is already linked with the app.
    private func pairAppIfNeeded() {
        guard PhoneServer.offersApp, phone.appState == .on, phone.appPairing == nil,
              !phone.devices.contains(where: { $0.isApp == true }) else { return }
        startAppPairing()
    }

    /// Records whether the Mac had an address to put in the code: the message says so only then.
    private func startAppPairing() {
        phone.startAppPairing()
        noLocalNetwork = phone.appPairing == nil
    }

    // MARK: The portal

    private var explanation: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Dai telefoni che colleghi potrai seguire dal vivo chat, file e Git, scrivere a Claude e rispondergli. Resta attivo anche quando riapri l'app.")
            Label("L'indirizzo funziona solo sulla rete in cui lo attivi. Da fuori casa usa WireGuard, che cifra il collegamento.", systemImage: "wifi")
            Label("Dentro la rete di casa il collegamento non è cifrato: chi la controlla potrebbe leggerlo, o agire al posto tuo. Non attivarlo su reti pubbliche.", systemImage: "lock.open")
            Label("Chi usa un telefono collegato può leggere e scrivere nei progetti, e far lavorare Claude su questo Mac. Puoi togliergli la scrittura, o revocarlo, da qui.", systemImage: "iphone")
            if case .failed(let reason) = phone.state { Label(reason, systemImage: "exclamationmark.triangle").foregroundStyle(.red) }
        }
        .fixedSize(horizontal: false, vertical: true)
    }

    private func active(_ url: URL) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Label("Attivo", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
            Text(url.absoluteString).font(.system(.callout, design: .monospaced)).textSelection(.enabled)
        }
    }

    private func waiting(_ expected: String) -> some View {
        Label("In attesa della rete di casa: lì il Mac ha l'indirizzo \(expected), ora ne ha un altro o è scollegato. Con “Usa questa rete” i telefoni andranno collegati di nuovo.",
              systemImage: "wifi.exclamationmark")
            .fixedSize(horizontal: false, vertical: true)
    }

    private var devices: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Telefoni collegati").font(.headline)
            ForEach(phone.devices) { device in
                HStack {
                    VStack(alignment: .leading) {
                        Text(device.name)
                        Text(linkCaption(for: device)).font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Toggle("Può scrivere", isOn: Binding { device.canWrite } set: { phone.setWriting($0, for: device) })
                        .toggleStyle(.switch)
                        .controlSize(.small)
                        .help("Scrivere a Claude e rispondergli, gestire i file, inviare e ricevere commit. Vale subito.")
                        .accessibilityLabel("\(device.name) può scrivere")
                    Button("Revoca", role: .destructive) { phone.revoke(device) }
                        .accessibilityLabel("Revoca \(device.name)")
                }
            }
        }
    }

    /// With the app offered, says how the phone is linked; otherwise only when it was linked.
    private func linkCaption(for device: PhoneDevice) -> String {
        let when = device.added.formatted(date: .abbreviated, time: .shortened)
        guard PhoneServer.offersApp else { return "Collegato il \(when)" }
        return device.isApp == true ? "Con l'app, dal \(when)" : "Nel browser, dal \(when)"
    }

    private func code(_ url: URL) -> some View {
        VStack(spacing: 12) {
            qrPicture(url.absoluteString, label: "Codice QR per collegare un telefono")
            Text("Inquadralo con la fotocamera dell'iPhone. Vale una volta sola, per 10 minuti e finché questo riquadro è aperto.")
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity)
    }

    /// The picture of a code, shared by the portal and the app: same size and style.
    @ViewBuilder private func qrPicture(_ text: String, label: String) -> some View {
        if let image = Self.qrCode(text) {
            Image(nsImage: image).interpolation(.none).resizable().frame(width: 260, height: 260)
                .padding(12).background(.white, in: RoundedRectangle(cornerRadius: 12))
                .accessibilityLabel(label)
        }
    }

    private static func qrCode(_ text: String) -> NSImage? {
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(text.utf8)
        guard let output = filter.outputImage, let image = CIContext().createCGImage(output, from: output.extent) else { return nil }
        return NSImage(cgImage: image, size: output.extent.size)
    }
}

/// Said once, to who linked a phone when it could only read.
struct PhoneWriteNotice: ViewModifier {
    @EnvironmentObject private var phone: PhoneServer

    func body(content: Content) -> some View {
        content.alert("I telefoni collegati ora possono scrivere", isPresented: Binding { phone.needsWriteNotice } set: { if !$0 { phone.dismissWriteNotice() } }) {
            Button("Ho capito") { phone.dismissWriteNotice() }
            Button("Lascia solo la lettura") {
                phone.devices.forEach { phone.setWriting(false, for: $0) }
                phone.dismissWriteNotice()
            }
        } message: {
            Text("Dal telefono si può scrivere a Claude, rispondere alle sue richieste, gestire i file e inviare o ricevere commit. Puoi cambiare idea per ogni telefono con il pulsante QR in alto a destra.")
        }
    }
}
