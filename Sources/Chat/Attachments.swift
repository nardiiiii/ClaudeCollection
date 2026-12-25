import AppKit
import ImageIO
import QuickLook
import SwiftUI
import UniformTypeIdentifiers

/// Files linked to a message. They travel inside its text, as the `@"/path"` references Claude Code understands,
/// so a saved chat gives them back without anything stored by this app.
enum MessageAttachments {
    static func compose(text: String, files: [URL]) -> String {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        // A line break right after a command could end up in its name.
        let separator = text.hasPrefix("/") ? " " : "\n"
        return ([text] + files.map { "@\"\($0.path)\"" }).filter { !$0.isEmpty }.joined(separator: separator)
    }

    /// Only the references at the end are attachments: the others are part of what the user wrote.
    static func split(_ message: String) -> (text: String, files: [URL]) {
        var rest = Substring(message)
        var files: [URL] = []
        while true {
            while rest.last?.isWhitespace == true { rest.removeLast() }
            guard rest.last == "\"" else { break }
            let body = rest.dropLast()
            guard let open = body.lastIndex(of: "\"") else { break }
            let path = body[body.index(after: open)...]
            let before = body[..<open]
            guard path.hasPrefix("/"), !path.contains(where: \.isNewline), before.last == "@" else { break }
            let remaining = before.dropLast()
            guard remaining.last?.isWhitespace ?? true else { break }
            files.insert(URL(fileURLWithPath: String(path)), at: 0)
            rest = remaining
        }
        return files.isEmpty ? (message, []) : (String(rest), files)
    }

    /// What names a message in lists and titles: its text or, without any, its first file.
    static func title(of message: String) -> String {
        let (text, files) = split(message)
        return text.isEmpty ? files.first?.lastPathComponent ?? "" : text
    }

    /// The references have no way to escape these characters.
    static func canAttach(_ url: URL) -> Bool {
        url.isFileURL && !url.path.contains { $0 == "\"" || $0.isNewline }
    }
}

/// Adding files from the pasteboard and from the open panel.
@MainActor
enum AttachmentSource {
    /// Files, or an image that is not a file yet. Empty when the pasteboard holds something else, such as text.
    static func pasted() throws -> [URL] {
        let files = FileOps.pasteboardURLs()
        if !files.isEmpty { return files }
        let pasteboard = NSPasteboard.general
        guard pasteboard.string(forType: .string) == nil, let png = png(from: pasteboard) else { return [] }
        return [try save(png)]
    }

    private static func png(from pasteboard: NSPasteboard) -> Data? {
        if let data = pasteboard.data(forType: .png) { return data }
        return pasteboard.data(forType: .tiff).flatMap(NSBitmapImageRep.init(data:))?.representation(using: .png, properties: [:])
    }

    /// Never deleted: the saved chat keeps pointing to it.
    private static func save(_ png: Data) throws -> URL {
        let folder = URL.applicationSupportDirectory
            .appendingPathComponent(Bundle.main.bundleIdentifier ?? "ClaudeCollection").appendingPathComponent("Allegati")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let url = folder.appendingPathComponent("Immagine \(UUID().uuidString.prefix(8)).png")
        try png.write(to: url, options: .withoutOverwriting)
        return url
    }

    static func choose() -> [URL] {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = true
        panel.prompt = "Allega"
        panel.message = "Scegli i file da collegare al messaggio"
        return panel.runModal() == .OK ? panel.urls : []
    }

    static func attach(_ urls: [URL], to chat: LiveChat) {
        let refused = urls.filter { !MessageAttachments.canAttach($0) }
        chat.attach(urls.filter(MessageAttachments.canAttach))
        guard !refused.isEmpty else { return }
        let alert = NSAlert()
        alert.messageText = refused.count == 1 ? "Impossibile allegare il file" : "Impossibile allegare \(refused.count) file"
        alert.informativeText = "Il percorso contiene virgolette o un a capo, che Claude Code non accetta. Rinomina e riprova:\n\n"
            + refused.map(\.lastPathComponent).joined(separator: "\n")
        alert.runModal()
    }
}

/// Watches ⌘V, because a text field only pastes text and offers no way to handle anything else.
@MainActor
final class PasteMonitor {
    private var monitor: Any?

    /// `handle` returns true when it took care of the paste.
    func start(_ handle: @escaping @MainActor () -> Bool) {
        stop()
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            let modifiers = event.modifierFlags.intersection([.command, .shift, .option, .control])
            guard modifiers == .command, event.charactersIgnoringModifiers?.lowercased() == "v" else { return event }
            return MainActor.assumeIsolated(handle) ? nil : event
        }
    }

    func stop() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
    }
}

// MARK: - Views

/// A small preview for images, icon and name for everything else. A click opens Quick Look.
struct AttachmentView: View {
    let url: URL
    var isLarge = false
    var onRemove: (() -> Void)?
    @State private var thumbnail: CGImage?
    @State private var exists = true
    @State private var previewed: URL?

    var body: some View {
        Button { previewed = url } label: {
            if let thumbnail {
                Image(decorative: thumbnail, scale: 2)
                    .resizable()
                    .scaledToFill()
                    .frame(width: isLarge ? 160 : 72, height: isLarge ? 120 : 48)
                    .clipShape(shape)
                    .overlay(shape.strokeBorder(.separator))
                    .contentShape(shape)
            } else {
                HStack(spacing: 8) {
                    Image(nsImage: FileOps.icon(url)).resizable().frame(width: 28, height: 28)
                    Text(url.lastPathComponent).font(.callout).lineLimit(1).truncationMode(.middle)
                }
                .padding(.leading, 8)
                .padding(.trailing, onRemove == nil ? 12 : 24)
                .frame(height: 48)
                .frame(maxWidth: 220)
                .fixedSize(horizontal: true, vertical: false)
                .background(.quaternary.opacity(0.5), in: shape)
                .contentShape(shape)
            }
        }
        .buttonStyle(.plain)
        .disabled(!exists)
        .help(exists ? url.path : "\(url.path)\nIl file non esiste più")
        .accessibilityLabel("Allegato: \(url.lastPathComponent)")
        .overlay(alignment: .topTrailing) {
            if let onRemove {
                Button(action: onRemove) {
                    Image(systemName: "xmark.circle.fill")
                        .symbolRenderingMode(.palette)
                        .foregroundStyle(.white, .black.opacity(0.6))
                        .padding(3)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("Togli l'allegato")
                .accessibilityLabel("Togli \(url.lastPathComponent)")
            }
        }
        .quickLookPreview($previewed)
        .task(id: url) {
            exists = FileManager.default.fileExists(atPath: url.path)
            thumbnail = await Thumbnails.load(url)
        }
    }

    private var shape: RoundedRectangle { RoundedRectangle(cornerRadius: 10, style: .continuous) }
}

/// Attachments side by side, scrolling only when they don't fit.
struct AttachmentRow: View {
    let files: [URL]
    var isLarge = false
    var onRemove: ((URL) -> Void)?

    var body: some View {
        ViewThatFits(in: .horizontal) {
            row
            ScrollView(.horizontal) { row }.scrollIndicators(.never)
        }
    }

    private var row: some View {
        HStack(alignment: .bottom, spacing: 8) {
            // By position: a message may name the same file twice.
            ForEach(Array(files.enumerated()), id: \.offset) { _, url in
                AttachmentView(url: url, isLarge: isLarge, onRemove: onRemove.map { remove in { remove(url) } })
            }
        }
    }
}

@MainActor
private enum Thumbnails {
    private final class Box { let image: CGImage; init(_ image: CGImage) { self.image = image } }
    private static let cache: NSCache<NSString, Box> = {
        let cache = NSCache<NSString, Box>()
        cache.countLimit = 100
        return cache
    }()

    /// Nil when the file is not an image or cannot be read as one.
    static func load(_ url: URL) async -> CGImage? {
        guard UTType(filenameExtension: url.pathExtension)?.conforms(to: .image) == true,
              let date = (try? FileManager.default.attributesOfItem(atPath: url.path))?[.modificationDate] as? Date else { return nil }
        let key = "\(date.timeIntervalSince1970) \(url.path)" as NSString
        if let hit = cache.object(forKey: key) { return hit.image }
        let image = await Task.detached(priority: .userInitiated) { () -> CGImage? in
            guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
            return CGImageSourceCreateThumbnailAtIndex(source, 0, [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: 480,
            ] as CFDictionary)
        }.value
        if let image { cache.setObject(Box(image), forKey: key) }
        return image
    }
}
