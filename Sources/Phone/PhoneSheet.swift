import CoreImage.CIFilterBuiltins
import SwiftUI

struct PhoneSheet: View {
    @EnvironmentObject var phone: PhoneServer
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Consulta dal telefono").font(.title2.bold())
            switch phone.state {
            case .on(let url):
                if let link = phone.pairing { code(link) } else { active(url) }
            case .starting: ProgressView().frame(maxWidth: .infinity)
            case .waiting(let expected): waiting(expected)
            case .off, .failed: explanation
            }
            if !phone.devices.isEmpty { devices }
            buttons
        }
        .padding(20)
        .frame(width: 440)
        .onDisappear { phone.endPairing() }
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

    private var explanation: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Progetti e chat salvate si potranno leggere, non modificare, dai telefoni che colleghi. Resta attivo anche quando riapri l'app.")
            Label("Attivalo solo sulla rete di casa: il collegamento non è cifrato. Da fuori usa una VPN, come WireGuard.", systemImage: "wifi")
            Label("Chi usa un telefono collegato può leggere tutte le chat finché non lo revochi.", systemImage: "iphone")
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
                        Text("Collegato il \(device.added.formatted(date: .abbreviated, time: .shortened))").font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button("Revoca", role: .destructive) { phone.revoke(device) }
                        .accessibilityLabel("Revoca \(device.name)")
                }
            }
        }
    }

    private func code(_ url: URL) -> some View {
        VStack(spacing: 12) {
            if let image = Self.qrCode(url.absoluteString) {
                Image(nsImage: image).interpolation(.none).resizable().frame(width: 260, height: 260)
                    .padding(12).background(.white, in: RoundedRectangle(cornerRadius: 12))
                    .accessibilityLabel("Codice QR per collegare un telefono")
            }
            Text("Inquadralo con la fotocamera dell'iPhone. Vale una volta sola, per 10 minuti e finché questo riquadro è aperto.")
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity)
    }

    private static func qrCode(_ text: String) -> NSImage? {
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(text.utf8)
        guard let output = filter.outputImage, let image = CIContext().createCGImage(output, from: output.extent) else { return nil }
        return NSImage(cgImage: image, size: output.extent.size)
    }
}
