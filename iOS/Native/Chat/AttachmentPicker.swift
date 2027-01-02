import SwiftUI
import PhotosUI
import UIKit
import ImageIO
import UniformTypeIdentifiers

/// The button that adds files to the message: photos, camera, files of the phone or of the project.
struct AttachButton: View {
    let writer: ChatWriter
    /// What the user sent in this chat, newest first.
    var prompts: () -> [String] = { [] }
    @State private var showsPrompts = false
    @State private var showsPhotos = false
    @State private var photos: [PhotosPickerItem] = []
    @State private var showsCamera = false
    @State private var showsFiles = false
    @State private var showsProject = false
    /// A counter, because two imports may overlap.
    @State private var working = 0

    var body: some View {
        Menu {
            if writer.canAttach {
                Button("Foto", systemImage: "photo.on.rectangle") { showsPhotos = true }
                if UIImagePickerController.isSourceTypeAvailable(.camera) {
                    Button("Scatta una foto", systemImage: "camera") { showsCamera = true }
                }
                Button("File dell'iPhone", systemImage: "folder") { showsFiles = true }
                Button("File del progetto", systemImage: "doc.text.magnifyingglass") { showsProject = true }
            } else {
                Text("Aggiorna ClaudeCollection sul Mac per allegare file").disabled(true)
            }
            if writer.chat != nil {
                Section { Button("Messaggi inviati", systemImage: "clock.arrow.circlepath") { showsPrompts = true } }
            }
        } label: {
            Group { if working > 0 { ProgressView() } else { Image(systemName: "plus") } }
                .frame(minWidth: 44, minHeight: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .foregroundStyle(.secondary)
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
        .accessibilityLabel("Allega file o riprendi un messaggio")
        .disabled(writer.isSending || !writer.session.isLinked)
        .photosPicker(
            isPresented: $showsPhotos,
            selection: $photos,
            maxSelectionCount: max(1, Attachment.most - writer.attachments.count),
            matching: .images,
            preferredItemEncoding: .current // keeps HEIC as it is on the phone: it is converted below
        )
        .onChange(of: photos) { _, items in
            guard !items.isEmpty else { return }
            // Emptied at once, so that the same photo can be picked again.
            photos = []
            importPhotos(items)
        }
        .fileImporter(isPresented: $showsFiles, allowedContentTypes: [.item], allowsMultipleSelection: true) { result in
            switch result {
            case .success(let urls): importFiles(urls)
            case .failure(let error): writer.refuseAttachment(error.localizedDescription)
            }
        }
        .fullScreenCover(isPresented: $showsCamera) {
            CameraPicker(
                onCapture: { image in
                    showsCamera = false
                    importCamera(image)
                },
                onCancel: { showsCamera = false }
            )
            .ignoresSafeArea()
        }
        .sheet(isPresented: $showsProject) {
            ProjectFilePicker(writer: writer)
        }
        .sheet(isPresented: $showsPrompts) { SentMessages(prompts: prompts()) { writer.text = $0 } }
    }

    // MARK: Importing. Each file is read and copied off the main actor, in order; the chat gets the list at the end.

    private func importPhotos(_ items: [PhotosPickerItem]) {
        let writer = writer, folder = writer.folder, stamp = Date()
        let several = items.count > 1
        working += 1
        Task {
            defer { working -= 1 }
            var made: [Attachment] = []
            for (index, item) in items.enumerated() {
                let base = "Foto " + Imports.stamp(stamp) + (several ? " (\(index + 1))" : "")
                do {
                    guard let data = try await item.loadTransferable(type: Data.self) else {
                        throw Imports.Failure.unreadable(base)
                    }
                    made.append(try await Task.detached { try Imports.photo(data, base: base, into: folder) }.value)
                } catch {
                    writer.refuseAttachment(error.localizedDescription)
                }
            }
            if !made.isEmpty { writer.attach(made) }
        }
    }

    private func importCamera(_ image: UIImage) {
        let writer = writer, folder = writer.folder
        let base = "Scatto " + Imports.stamp(Date())
        working += 1
        Task {
            defer { working -= 1 }
            do {
                let made = try await Task.detached { try Imports.camera(image, base: base, into: folder) }.value
                writer.attach([made])
            } catch {
                writer.refuseAttachment(error.localizedDescription)
            }
        }
    }

    private func importFiles(_ urls: [URL]) {
        let writer = writer, folder = writer.folder
        working += 1
        Task {
            defer { working -= 1 }
            var made: [Attachment] = []
            for url in urls {
                do {
                    made.append(try await Task.detached { try Imports.file(url, into: folder) }.value)
                } catch {
                    writer.refuseAttachment(error.localizedDescription)
                }
            }
            if !made.isEmpty { writer.attach(made) }
        }
    }
}

/// Chooses files of the project, folder by folder. The choice is kept while the user browses.
struct ProjectFilePicker: View {
    let writer: ChatWriter
    @State private var chosen: [RemoteEntry] = []
    @Environment(\.dismiss) private var dismiss

    private var limit: Int { max(0, Attachment.most - writer.attachments.count) }

    var body: some View {
        NavigationStack {
            FolderPage(writer: writer, folder: "", chosen: $chosen, limit: limit, close: { dismiss() })
                .navigationDestination(for: String.self) { folder in
                    FolderPage(writer: writer, folder: folder, chosen: $chosen, limit: limit, close: { dismiss() })
                }
        }
    }
}

/// One folder of the project. It has its own toolbar: a dismiss from a pushed page would only pop it.
private struct FolderPage: View {
    let writer: ChatWriter
    let folder: String
    @Binding var chosen: [RemoteEntry]
    let limit: Int
    let close: () -> Void
    @State private var entries: [RemoteEntry]?
    @State private var problem: String?

    var body: some View {
        Group {
            if let problem {
                ContentUnavailableView {
                    Label("File non disponibili", systemImage: "exclamationmark.triangle")
                } description: {
                    Text(problem)
                } actions: {
                    Button("Riprova") { Task { await load() } }.buttonStyle(.borderedProminent)
                }
            } else if let entries {
                if entries.isEmpty {
                    ContentUnavailableView("Cartella vuota", systemImage: "folder")
                } else {
                    List(entries) { entry in row(entry) }
                }
            } else {
                ProgressView("Lettura dei file…")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .navigationTitle(folder.isEmpty ? "File del progetto" : RemoteEntry(path: folder).name)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button("Annulla", action: close)
            }
            ToolbarItem(placement: .confirmationAction) {
                Button(chosen.isEmpty ? "Allega" : "Allega (\(chosen.count))") {
                    writer.attach(chosen.map { Attachment.inProject($0.path, name: $0.name, size: $0.size ?? 0) })
                    close()
                }
                .disabled(chosen.isEmpty)
            }
        }
        .task(id: folder) { await load() }
    }

    @ViewBuilder private func row(_ entry: RemoteEntry) -> some View {
        if entry.isDirectory {
            NavigationLink(value: entry.path) {
                Label(entry.name, systemImage: "folder")
            }
        } else {
            let picked = chosen.contains { $0.path == entry.path }
            Button { toggle(entry) } label: {
                HStack(spacing: 12) {
                    Image(systemName: picked ? "checkmark.circle.fill" : "circle")
                        .foregroundStyle(picked ? Color.accentColor : Color.secondary)
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(entry.name)
                            .lineLimit(1)
                            .truncationMode(.middle)
                        if let size = entry.size {
                            Text(Int64(size).formatted(ByteCountFormatStyle(style: .file)))
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                    Spacer(minLength: 0)
                }
                .frame(minHeight: 44)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(!picked && chosen.count >= limit)
            .accessibilityAddTraits(picked ? .isSelected : [])
        }
    }

    private func toggle(_ entry: RemoteEntry) {
        if let index = chosen.firstIndex(where: { $0.path == entry.path }) {
            chosen.remove(at: index)
        } else if chosen.count < limit {
            chosen.append(entry)
        }
    }

    private func load() async {
        entries = nil
        problem = nil
        do {
            let list = try await writer.session.files(of: writer.project).entries(folder)
            guard !Task.isCancelled else { return }
            entries = list
        } catch {
            guard !Task.isCancelled else { return }
            problem = MacSession.words(for: error)
        }
    }
}

/// The attachments of the message being written, above the box. Nothing is shown when there are none.
struct AttachmentStrip: View {
    let writer: ChatWriter

    var body: some View {
        if !writer.attachments.isEmpty {
            VStack(alignment: .leading, spacing: 4) {
                ScrollView(.horizontal) {
                    HStack(alignment: .top, spacing: 12) {
                        ForEach(writer.attachments) { attachment in chip(attachment) }
                    }
                    // Room for the remove buttons, which reach out of the chips.
                    .padding(.trailing, 10)
                    .padding(.top, 10)
                }
                .scrollIndicators(.hidden)
                .dynamicTypeSize(...DynamicTypeSize.xxxLarge) // the chips have a fixed height

                ForEach(writer.attachments) { attachment in
                    if case .failed(let reason) = writer.state(of: attachment) {
                        Text("\(attachment.name): \(reason)")
                            .font(.caption)
                            .foregroundStyle(.red)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
            }
            .dynamicTypeSize(...DynamicTypeSize.accessibility2)
        }
    }

    // MARK: Chips

    private func chip(_ attachment: Attachment) -> some View {
        ZStack(alignment: .topTrailing) {
            card(attachment)
            // A sibling of the card, not a child: VoiceOver reaches it on its own.
            if !writer.isSending {
                Button { writer.detach(attachment.id) } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.title3)
                        .symbolRenderingMode(.palette)
                        .foregroundStyle(.white, .gray)
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .offset(x: 10, y: -10)
                .accessibilityLabel("Togli \(attachment.name)")
            }
        }
    }

    @ViewBuilder private func card(_ attachment: Attachment) -> some View {
        let state = writer.state(of: attachment)
        if case .failed = state {
            Button { writer.retry(attachment.id) } label: { face(attachment, state) }
                .buttonStyle(.plain)
        } else {
            face(attachment, state)
        }
    }

    private func face(_ attachment: Attachment, _ state: Attachment.State) -> some View {
        let picture = writer.location(of: attachment).flatMap { url in isImage(attachment.name) ? url : nil }
        let shape = RoundedRectangle(cornerRadius: picture == nil ? 16 : 10, style: .continuous)
        return Group {
            if let picture {
                Thumbnail(url: picture)
            } else {
                FileCard(attachment: attachment)
            }
        }
        .overlay { cover(state) }
        .clipShape(shape)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(spoken(attachment, state))
        .accessibilityAddTraits(isFailed(state) ? .isButton : [])
    }

    @ViewBuilder private func cover(_ state: Attachment.State) -> some View {
        switch state {
        case .ready:
            EmptyView()
        case .waiting:
            ZStack {
                Color.black.opacity(0.45)
                ProgressView().controlSize(.small).tint(.white)
            }
        case .uploading(let progress):
            ZStack {
                Color.black.opacity(0.45)
                ProgressView(value: progress, total: 1)
                    .progressViewStyle(.circular)
                    .controlSize(.small)
                    .tint(.white)
            }
        case .failed:
            ZStack {
                Color.black.opacity(0.45)
                Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.red)
            }
        }
    }

    // MARK: Words

    private func spoken(_ attachment: Attachment, _ state: Attachment.State) -> String {
        let words: String
        switch state {
        case .waiting:
            words = "in attesa"
        case .uploading(let progress):
            words = "invio, \(Int((min(max(progress, 0), 1) * 100).rounded())) per cento"
        case .ready:
            words = "pronto"
        case .failed(let reason):
            words = "non inviato: \(reason)"
        }
        return "\(attachment.name), \(words)"
    }

    private func isFailed(_ state: Attachment.State) -> Bool {
        if case .failed = state { return true }
        return false
    }

    private func isImage(_ name: String) -> Bool {
        UTType(filenameExtension: URL(fileURLWithPath: name).pathExtension)?.conforms(to: .image) == true
    }
}

/// A picture of the chat, 56 points, from its local copy.
private struct Thumbnail: View {
    let url: URL
    @State private var picture: UIImage?

    var body: some View {
        Group {
            if let picture {
                Image(uiImage: picture).resizable().scaledToFill()
            } else {
                Image(systemName: "photo").font(.title3).foregroundStyle(.secondary)
            }
        }
        .frame(width: 56, height: 56)
        .background(.background.secondary)
        .task(id: url) { picture = await Self.make(url) }
    }

    /// Decoding the full picture would be slow in a strip: ImageIO makes a small copy instead.
    private static func make(_ url: URL) async -> UIImage? {
        await Task.detached(priority: .utility) {
            guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
                  let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                      kCGImageSourceCreateThumbnailFromImageAlways: true,
                      kCGImageSourceCreateThumbnailWithTransform: true,
                      kCGImageSourceThumbnailMaxPixelSize: 168,
                  ] as CFDictionary) else { return nil }
            return UIImage(cgImage: image)
        }.value
    }
}

/// A file that is not shown as a picture: its symbol, its name and its size.
private struct FileCard: View {
    let attachment: Attachment

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: symbol)
                .font(.title3)
                .foregroundStyle(.secondary)
                .frame(width: 28)
            VStack(alignment: .leading, spacing: 2) {
                Text(attachment.name)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Text(Int64(attachment.size).formatted(ByteCountFormatStyle(style: .file)))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.leading, 12)
        .padding(.trailing, 30) // clear of the remove button
        .frame(height: 56)
        .frame(maxWidth: 200, alignment: .leading)
        .background(.background.secondary)
    }

    private var symbol: String {
        switch URL(fileURLWithPath: attachment.name).pathExtension.lowercased() {
        case "pdf": return "doc.richtext"
        case "zip", "gz", "tar": return "doc.zipper"
        case "md", "markdown", "txt", "rtf": return "doc.text"
        case "swift", "js", "ts", "jsx", "tsx", "py", "rb", "go", "rs", "java", "kt", "c", "h", "m", "cpp", "cs", "php", "sh", "json", "yml", "yaml", "html", "css":
            return "chevron.left.forwardslash.chevron.right"
        case "png", "jpg", "jpeg", "gif", "webp", "heic", "heif", "tiff", "svg": return "photo"
        default: return "doc"
        }
    }
}

/// The camera, for photos only.
private struct CameraPicker: UIViewControllerRepresentable {
    let onCapture: (UIImage) -> Void
    let onCancel: () -> Void

    func makeCoordinator() -> Coordinator { Coordinator(onCapture: onCapture, onCancel: onCancel) }

    func makeUIViewController(context: Context) -> UIImagePickerController {
        let picker = UIImagePickerController()
        picker.sourceType = .camera
        picker.cameraCaptureMode = .photo
        picker.mediaTypes = [UTType.image.identifier]
        picker.delegate = context.coordinator
        return picker
    }

    func updateUIViewController(_ picker: UIImagePickerController, context: Context) {}

    final class Coordinator: NSObject, UIImagePickerControllerDelegate, UINavigationControllerDelegate {
        let onCapture: (UIImage) -> Void
        let onCancel: () -> Void

        init(onCapture: @escaping (UIImage) -> Void, onCancel: @escaping () -> Void) {
            self.onCapture = onCapture
            self.onCancel = onCancel
        }

        func imagePickerController(_ picker: UIImagePickerController, didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey: Any]) {
            if let image = info[.originalImage] as? UIImage { onCapture(image) } else { onCancel() }
        }

        func imagePickerControllerDidCancel(_ picker: UIImagePickerController) { onCancel() }
    }
}

/// Turns what the user picks into files Claude reads. PNG, JPEG, GIF and WebP are kept as they are; any other
/// picture becomes JPEG. The decision is made on the bytes, never on the name.
private enum Imports {
    enum Failure: LocalizedError {
        case unreadable(String)

        var errorDescription: String? {
            switch self {
            case .unreadable(let name):
                return "Non riesco a leggere “\(name)”."
            }
        }
    }

    /// The image types Claude reads, with their extensions.
    private static let kept: [String: String] = [
        "public.png": "png",
        "public.jpeg": "jpg",
        "com.compuserve.gif": "gif",
        "org.webmproject.webp": "webp",
    ]

    nonisolated static func stamp(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd HH.mm.ss"
        return formatter.string(from: date)
    }

    nonisolated static func photo(_ data: Data, base: String, into folder: URL) throws -> Attachment {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { throw Failure.unreadable(base) }
        let scratch = scratchFile()
        defer { try? FileManager.default.removeItem(at: scratch) }
        if let ext = keptExtension(source) {
            try data.write(to: scratch)
            return try Attachment.adopt(scratch, name: "\(base).\(ext)", into: folder)
        }
        try jpeg(source, to: scratch, name: base)
        return try Attachment.adopt(scratch, name: "\(base).jpg", into: folder)
    }

    /// A photo taken now, already upright and JPEG.
    nonisolated static func camera(_ image: UIImage, base: String, into folder: URL) throws -> Attachment {
        // Drawing bakes the orientation in, so the file needs no orientation tag.
        let format = UIGraphicsImageRendererFormat()
        format.scale = image.scale
        format.opaque = true
        let upright = UIGraphicsImageRenderer(size: image.size, format: format).image { _ in
            image.draw(in: CGRect(origin: .zero, size: image.size))
        }
        guard let data = upright.jpegData(compressionQuality: 0.9) else { throw Failure.unreadable(base) }
        let scratch = scratchFile()
        defer { try? FileManager.default.removeItem(at: scratch) }
        try data.write(to: scratch)
        return try Attachment.adopt(scratch, name: "\(base).jpg", into: folder)
    }

    /// A file of the phone. Pictures that Claude does not read become JPEG; everything else is copied as it is.
    nonisolated static func file(_ url: URL, into folder: URL) throws -> Attachment {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        let name = url.lastPathComponent
        // ImageIO also opens what is not a picture, such as a PDF, and would keep only its first page.
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil), let type = (CGImageSourceGetType(source) as String?).flatMap({ UTType($0) }),
              [UTType.heic, .heif, .tiff, .bmp, .rawImage].contains(where: type.conforms) else {
            return try Attachment.adopt(url, name: name, into: folder)
        }
        let scratch = scratchFile()
        defer { try? FileManager.default.removeItem(at: scratch) }
        try jpeg(source, to: scratch, name: name)
        return try Attachment.adopt(scratch, name: url.deletingPathExtension().lastPathComponent + ".jpg", into: folder)
    }

    nonisolated private static func keptExtension(_ source: CGImageSource) -> String? {
        guard let type = CGImageSourceGetType(source) as String? else { return nil }
        return kept[type]
    }

    /// Writes the picture upright at full size, as JPEG at quality 0.9.
    nonisolated private static func jpeg(_ source: CGImageSource, to url: URL, name: String) throws {
        let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any]
        let width = properties?[kCGImagePropertyPixelWidth] as? Int ?? 0
        let height = properties?[kCGImagePropertyPixelHeight] as? Int ?? 0
        let largest = max(width, height)
        guard largest > 0,
              // The transform turns the picture upright, so the rotation is not needed as a tag.
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                  kCGImageSourceCreateThumbnailFromImageAlways: true,
                  kCGImageSourceCreateThumbnailWithTransform: true,
                  kCGImageSourceThumbnailMaxPixelSize: largest,
              ] as CFDictionary),
              let destination = CGImageDestinationCreateWithURL(url as CFURL, UTType.jpeg.identifier as CFString, 1, nil)
        else { throw Failure.unreadable(name) }
        CGImageDestinationAddImage(destination, image, [kCGImageDestinationLossyCompressionQuality: 0.9] as CFDictionary)
        guard CGImageDestinationFinalize(destination) else { throw Failure.unreadable(name) }
    }

    nonisolated private static func scratchFile() -> URL {
        FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    }
}
