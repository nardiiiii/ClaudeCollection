@preconcurrency import AVFoundation
import SwiftUI
import UIKit

/// Links a Mac, the first or one more: reads the QR code that ClaudeCollection shows there.
struct PairView: View {
    /// Why the last code did not work, in words for the user.
    let problem: String?
    let isWorking: Bool
    /// Nil if there is nothing to go back to.
    let onCancel: (() -> Void)?
    let onCode: (String) -> Void

    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.openURL) private var openURL
    @State private var access = AVCaptureDevice.authorizationStatus(for: .video)
    /// Checked once: a device without a usable camera (the simulator) stays on the text.
    @State private var hasCamera = AVCaptureDevice.default(for: .video) != nil

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    Text("Sul Mac apri ClaudeCollection, premi il pulsante QR in alto a destra e attiva l'accesso per l'app. Poi inquadra il codice.")
                        .font(.body)
                        .foregroundStyle(.secondary)
                    content
                    if let problem { problemView(problem) }
                }
                .frame(maxWidth: 420, alignment: .leading)
                .frame(maxWidth: .infinity)
                .padding()
            }
            .navigationTitle("Collega un Mac")
            .toolbar {
                if let onCancel {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Annulla", action: onCancel)
                    }
                }
            }
        }
        .task {
            // Asked only once: after a refusal the user must change the setting in Impostazioni.
            guard hasCamera, access == .notDetermined else { return }
            _ = await AVCaptureDevice.requestAccess(for: .video)
            access = AVCaptureDevice.authorizationStatus(for: .video)
        }
        .onChange(of: scenePhase) { _, phase in
            // The user may have changed the permission in Impostazioni while the app was in the background.
            if phase == .active { access = AVCaptureDevice.authorizationStatus(for: .video) }
        }
    }

    @ViewBuilder private var content: some View {
        if !hasCamera {
            ContentUnavailableView {
                Label("Fotocamera non disponibile", systemImage: "video.slash")
            } description: {
                Text("Questo dispositivo non ha una fotocamera utilizzabile.")
            }
        } else if access == .authorized {
            scanner
        } else if access == .notDetermined {
            ProgressView().frame(maxWidth: .infinity)
        } else {
            ContentUnavailableView {
                Label("Serve la fotocamera", systemImage: "camera.fill")
            } description: {
                Text("Consenti l'uso della fotocamera nelle Impostazioni per inquadrare il codice del Mac.")
            } actions: {
                Button("Apri Impostazioni") {
                    // Why: the settings address is a string that may not parse; then there is nothing to open.
                    if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
                }
                .buttonStyle(.borderedProminent)
            }
        }
    }

    private var scanner: some View {
        CameraPreview(isWorking: isWorking, onCode: onCode)
            .accessibilityLabel("Fotocamera: inquadra il codice QR del Mac")
            .aspectRatio(1, contentMode: .fit)
            .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
            .overlay {
                if isWorking { working }
            }
    }

    /// Covers the preview while the Mac is being reached, so the user does not point the camera elsewhere.
    private var working: some View {
        VStack(spacing: 12) {
            ProgressView()
            Text("Collegamento…").font(.headline)
        }
        .padding(24)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .accessibilityElement(children: .combine)
    }

    /// The problem is shown with a symbol and bold text, so it does not rely on colour alone.
    private func problemView(_ text: String) -> some View {
        Label(text, systemImage: "exclamationmark.triangle")
            .font(.body.weight(.semibold))
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// A view whose layer is the camera preview, so it follows the size of the view.
final class PreviewView: UIView {
    override class var layerClass: AnyClass { AVCaptureVideoPreviewLayer.self }

    var previewLayer: AVCaptureVideoPreviewLayer? { layer as? AVCaptureVideoPreviewLayer }
}

/// The camera in a UIKit view: a preview and a QR reader, kept apart from the SwiftUI view.
private struct CameraPreview: UIViewRepresentable {
    let isWorking: Bool
    let onCode: (String) -> Void

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> PreviewView {
        let view = PreviewView()
        context.coordinator.start(on: view)
        return view
    }

    func updateUIView(_ view: PreviewView, context: Context) {
        context.coordinator.isWorking = isWorking
        context.coordinator.onCode = onCode
    }

    static func dismantleUIView(_ view: PreviewView, coordinator: Coordinator) {
        coordinator.stop()
    }

    @MainActor
    final class Coordinator: NSObject, AVCaptureMetadataOutputObjectsDelegate {
        var isWorking = false
        var onCode: (String) -> Void = { _ in }

        private let session = AVCaptureSession()
        private let output = AVCaptureMetadataOutput()
        /// Serial, so that start and stop always run in their order and never on the main thread.
        private let queue = DispatchQueue(label: "local.claudecollection.pairing.camera")
        private var rotation: AVCaptureDevice.RotationCoordinator?
        private var angleObservation: NSKeyValueObservation?
        private var lastCode: String?
        private var lastDate = Date.distantPast

        /// Connects the camera to the preview and starts the session in the background.
        func start(on view: PreviewView) {
            guard let device = AVCaptureDevice.default(for: .video),
                  let input = try? AVCaptureDeviceInput(device: device) else { return }
            session.beginConfiguration()
            if session.canAddInput(input) { session.addInput(input) }
            if session.canAddOutput(output) {
                session.addOutput(output)
                // Why: the types can be set only once the output belongs to the session.
                output.setMetadataObjectsDelegate(self, queue: .main)
                output.metadataObjectTypes = [.qr]
            }
            session.commitConfiguration()
            view.previewLayer?.session = session
            view.previewLayer?.videoGravity = .resizeAspectFill
            if let layer = view.previewLayer {
                // Why: the preview must turn with the device, and the system reports the angle through this object.
                let rotation = AVCaptureDevice.RotationCoordinator(device: device, previewLayer: layer)
                angleObservation = rotation.observe(\.videoRotationAngleForHorizonLevelPreview, options: [.initial, .new]) {
                    [weak layer] coordinator, _ in
                    let angle = coordinator.videoRotationAngleForHorizonLevelPreview
                    DispatchQueue.main.async { layer?.connection?.videoRotationAngle = angle }
                }
                self.rotation = rotation
            }
            let session = session
            queue.async { session.startRunning() }
        }

        /// Stops the session in the background and removes what keeps it alive.
        func stop() {
            angleObservation = nil
            rotation = nil
            output.setMetadataObjectsDelegate(nil, queue: nil)
            let session = session
            queue.async { session.stopRunning() }
        }

        /// Called on the main queue, as set in `start`. Only the strings cross into the main actor.
        nonisolated func metadataOutput(_ output: AVCaptureMetadataOutput,
                                        didOutput objects: [AVMetadataObject],
                                        from connection: AVCaptureConnection) {
            let codes = objects.compactMap { ($0 as? AVMetadataMachineReadableCodeObject)?.stringValue }
            guard let code = codes.first else { return }
            MainActor.assumeIsolated { report(code) }
        }

        /// The camera sees the same code many times a second: it counts again only after 3 seconds out of sight.
        /// Insisting with one that has expired would make the Mac give up the good one too.
        private func report(_ code: String) {
            let now = Date(), isRepeat = code == lastCode && now.timeIntervalSince(lastDate) < 3
            if code == lastCode { lastDate = now }
            guard !isWorking, !isRepeat else { return }
            (lastCode, lastDate) = (code, now)
            onCode(code)
        }
    }
}
