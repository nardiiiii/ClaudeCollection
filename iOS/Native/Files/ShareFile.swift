import QuickLook
import SwiftUI
import UniformTypeIdentifiers

/// A file of a Mac copied here to be seen, shared or saved. One at a time, above the screens: it goes on if the user leaves the file.
/// The copy lives as long as what was opened with it.
@MainActor @Observable final class SharedFile {
    enum Purpose { case preview, share, save }

    struct Loading { let name: String; var part = 0.0 }
    private(set) var loading: Loading?
    private(set) var ready: (purpose: Purpose, url: URL)?
    @ObservationIgnored weak var model: AppModel?
    @ObservationIgnored private var work: Task<Void, Never>?

    private static let folder = URL.temporaryDirectory.appendingPathComponent("Condivisi")

    /// Copies left by an app closed halfway.
    static func forgetAll() { try? FileManager.default.removeItem(at: folder) }

    func start(_ purpose: Purpose, _ entry: RemoteEntry, of project: String, on session: MacSession) {
        close()
        loading = Loading(name: entry.name)
        work = Task { [weak self] in
            // The name is what the other app will see.
            let place = Self.folder.appendingPathComponent(UUID().uuidString), file = place.appendingPathComponent(entry.name)
            do {
                try FileManager.default.createDirectory(at: place, withIntermediateDirectories: true)
                try await session.download(entry.path, project: project, to: file) { part in
                    if self?.loading != nil { self?.loading?.part = part }
                }
                guard !Task.isCancelled else { try? FileManager.default.removeItem(at: place); return }
                guard let self else { return }
                loading = nil
                ready = (purpose, file)
            } catch {
                try? FileManager.default.removeItem(at: place)
                guard !Task.isCancelled, let self else { return }
                loading = nil
                let isFull = (error as? CocoaError)?.code == .fileWriteOutOfSpace
                model?.actionProblem = isFull ? "Sul telefono non c'è abbastanza spazio." : MacSession.words(for: error)
            }
        }
    }

    /// Stops what is arriving and deletes the copy.
    func close() {
        work?.cancel()
        work = nil
        loading = nil
        if let ready { try? FileManager.default.removeItem(at: ready.url.deletingLastPathComponent()) }
        ready = nil
    }

    /// Pages could call the internet, which the app never does on its own.
    static func canPreview(_ name: String) -> Bool {
        guard let type = UTType(filenameExtension: (name as NSString).pathExtension) else { return true }
        return ![UTType.html, .svg, .webArchive, .emailMessage].contains { type.conforms(to: $0) }
    }
}

extension MacSession {
    /// False also for a Mac too old.
    var canDownload: Bool { isLinked && features.contains("download") }
}

/// What can be done with a file without changing it.
struct ShareButtons: View {
    let entry: RemoteEntry
    let session: MacSession
    let project: String
    @Environment(AppModel.self) private var model

    var body: some View {
        if SharedFile.canPreview(entry.name) { Button("Anteprima", systemImage: "eye") { start(.preview) } }
        Button("Condividi…", systemImage: "square.and.arrow.up") { start(.share) }
        Button("Salva su File…", systemImage: "square.and.arrow.down") { start(.save) }
    }

    private func start(_ purpose: SharedFile.Purpose) { model.shared.start(purpose, entry, of: project, on: session) }
}

extension View {
    /// Attached once, at the root.
    func sharedFile(_ shared: SharedFile) -> some View { modifier(SharedFileScreens(shared: shared)) }
}

private struct SharedFileScreens: ViewModifier {
    let shared: SharedFile

    private func url(_ purpose: SharedFile.Purpose) -> URL? { shared.ready.flatMap { $0.purpose == purpose ? $0.url : nil } }
    private func isShown(_ purpose: SharedFile.Purpose) -> Binding<Bool> { Binding { url(purpose) != nil } set: { if !$0, url(purpose) != nil { shared.close() } } }

    func body(content: Content) -> some View {
        content
            .quickLookPreview(Binding { url(.preview) } set: { if $0 == nil, url(.preview) != nil { shared.close() } })
            .sheet(isPresented: isShown(.share)) {
                if let url = url(.share) { ShareSheet(url: url) { shared.close() }.presentationDetents([.medium, .large]).ignoresSafeArea() }
            }
            .background {
                // The system clears the binding before it says how it went: the copy must wait.
                Color.clear.fileMover(isPresented: Binding { url(.save) != nil } set: { _ in }, file: url(.save)) { result in
                    shared.close()
                    if case .failure = result { shared.model?.actionProblem = "Il file non è stato salvato. Riprova." }
                } onCancellation: { shared.close() }
            }
            .overlay(alignment: .bottom) {
                if let loading = shared.loading { progress(loading).transition(.opacity) }
            }
            .animation(.snappy, value: shared.loading == nil)
    }

    private func progress(_ loading: SharedFile.Loading) -> some View {
        HStack(spacing: 12) {
            ProgressView(value: loading.part) { Text("Copia di “\(loading.name)”…").font(.subheadline).lineLimit(1).truncationMode(.middle) }
            Button("Annulla") { shared.close() }
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 12)
        .frame(maxWidth: 420)
        .glassEffect(.regular, in: .rect(cornerRadius: 24))
        .padding(.horizontal, 16)
        .padding(.bottom, 64) // above the tabs
    }
}

private struct ShareSheet: UIViewControllerRepresentable {
    let url: URL
    let onDone: () -> Void

    func makeUIViewController(context: Context) -> UIActivityViewController {
        let sheet = UIActivityViewController(activityItems: [url], applicationActivities: nil)
        sheet.completionWithItemsHandler = { _, _, _, _ in onDone() }
        return sheet
    }

    func updateUIViewController(_ sheet: UIActivityViewController, context: Context) {}
}
