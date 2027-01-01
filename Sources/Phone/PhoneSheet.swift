import CoreImage.CIFilterBuiltins
import SwiftUI

private let phoneGuideURL = URL(string: "https://github.com/nardiiiii/ClaudeCollection#dal-telefono")!

struct PhoneSheet: View {
    @EnvironmentObject var phone: PhoneServer
    @Environment(\.dismiss) private var dismiss
    /// Measured height of the content above the buttons: a ScrollView alone would fill the sheet.
    @State private var contentHeight: CGFloat?
    /// The Mac had no local network when the code was asked for.
    @State private var noLocalNetwork = false

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Consulta dal telefono").font(.title2.bold())
            ScrollView {
                VStack(alignment: .leading, spacing: 14) { details }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { contentHeight = $0 }
            }
            .scrollBounceBehavior(.basedOnSize)
            .frame(height: contentHeight.map { min($0, 620) })
            buttons
        }
        .padding(20)
        .frame(width: 440)
        .onAppear { pairIfNeeded() }
        .onChange(of: phone.state) { _, _ in pairIfNeeded() }
        .onDisappear { phone.endPairing() }
    }

    @ViewBuilder private var details: some View {
        switch phone.state {
        case .off, .failed:
            explanation
        case .starting:
            ProgressView().frame(maxWidth: .infinity)
        case .on:
            Label("Attivo", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
            if let link = phone.pairing {
                code(link)
            } else {
                // With a phone linked, the button is at the bottom instead.
                if phone.devices.isEmpty { Button("Collega un iPhone") { startPairing() } }
                if noLocalNetwork {
                    Text("Il Mac non è collegato a una rete locale: collegalo al Wi-Fi o a un cavo per mostrare il codice.")
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Text("Se macOS lo chiede, consenti i collegamenti in entrata a ClaudeCollection.")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        if !phone.devices.isEmpty { devices }
    }

    private var buttons: some View {
        HStack {
            if phone.isEnabled, phone.state != .off { Button("Disattiva", role: .destructive) { phone.disable() } }
            Spacer()
            if phone.state == .on {
                if phone.pairing == nil, !phone.devices.isEmpty { Button("Collega un iPhone") { startPairing() } }
                Button("Chiudi") { dismiss() }.keyboardShortcut(.defaultAction)
            } else {
                Button("Annulla", role: .cancel) { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Attiva") { phone.enable() }.keyboardShortcut(.defaultAction).disabled(phone.state == .starting)
            }
        }
    }

    private var explanation: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label("Collega l'app per iPhone: trova questo Mac da sola anche quando cambia indirizzo.", systemImage: "iphone")
            Label("Il collegamento è sempre cifrato. Il Mac risponde anche sulle altre reti a cui lo colleghi, ma solo ai telefoni collegati.", systemImage: "lock")
            Label("Da fuori casa serve WireGuard.", systemImage: "network")
            Link("Come installare l'app sull'iPhone", destination: phoneGuideURL)
            Label("Un telefono collegato può leggere e scrivere nei progetti, e far lavorare Claude su questo Mac. Qui puoi togliergli la scrittura, o revocarlo.", systemImage: "pencil")
            if case .failed(let reason) = phone.state { Label(reason, systemImage: "exclamationmark.triangle").foregroundStyle(.red) }
        }
        .fixedSize(horizontal: false, vertical: true)
    }

    private var devices: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Telefoni collegati").font(.headline)
            ForEach(phone.devices) { device in
                HStack {
                    VStack(alignment: .leading) {
                        Text(device.name)
                        Text("Collegato il \(device.added.formatted(date: .abbreviated, time: .shortened))")
                            .font(.caption).foregroundStyle(.secondary)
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

    private func code(_ link: LinkCode) -> some View {
        VStack(spacing: 12) {
            qrPicture(link.text, label: "Codice QR per collegare l'app")
            Text("Inquadralo con l'app ClaudeCollection dell'iPhone, non con la Fotocamera. Vale una volta sola, per 10 minuti e finché questo riquadro è aperto.")
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity)
    }

    /// Opens the code when the sheet opens or the server turns on, if no phone is linked yet.
    private func pairIfNeeded() {
        guard phone.state == .on, phone.pairing == nil, phone.devices.isEmpty else { return }
        startPairing()
    }

    /// Records whether the Mac had an address to put in the code: the message says so only then.
    private func startPairing() {
        phone.startPairing()
        noLocalNetwork = phone.pairing == nil
    }

    /// The picture of a code: same size and style wherever it is shown.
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

/// Said once, when the browser portal has become the app: the old links are gone.
struct PhoneReplacedNotice: ViewModifier {
    @EnvironmentObject private var phone: PhoneServer
    @Environment(\.openURL) private var openURL

    func body(content: Content) -> some View {
        content.alert("Il portale per il telefono è diventato un'app", isPresented: Binding { phone.wasReplaced } set: { if !$0 { phone.dismissReplaced() } }) {
            Button("Apri la guida") {
                openURL(phoneGuideURL)
                phone.dismissReplaced()
            }
            Button("Chiudi", role: .cancel) { phone.dismissReplaced() }
        } message: {
            Text("La pagina nel browser non esiste più. Al suo posto c'è l'app per iPhone, sempre cifrata, che trova il Mac da sola. I telefoni collegati prima sono stati tolti: collegali di nuovo con un codice nuovo. L'accesso è spento finché non lo attivi con il pulsante QR in alto a destra.")
        }
    }
}
