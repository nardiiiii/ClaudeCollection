import AppKit
import UniformTypeIdentifiers

/// The icons of the Mac as pictures: the symbols take their colour in the page, the ones of the files are the Finder's.
@MainActor
enum PhoneIcons {
    private static var made: [String: Data] = [:]

    static func png(kind: String, name: String) -> Data? {
        let key = kind + "/" + name
        if let known = made[key] { return known }
        guard name.count <= 60, let image = image(kind, name), let data = draw(image, fills: kind == "filetype") else { return nil }
        if made.count < 400 { made[key] = data }
        return data
    }

    private static func image(_ kind: String, _ name: String) -> NSImage? {
        switch kind {
        case "symbol":
            if name == "claude" { return .claudeLogo }
            guard name.wholeMatch(of: #/[a-z0-9.]+/#) != nil else { return nil }
            return NSImage(systemSymbolName: name, accessibilityDescription: nil)?.withSymbolConfiguration(.init(pointSize: 64, weight: .regular))
        case "filetype":
            if name == "folder" { return NSWorkspace.shared.icon(for: .folder) }
            guard name.wholeMatch(of: #/[A-Za-z0-9]+/#) != nil else { return nil }
            return NSWorkspace.shared.icon(for: UTType(filenameExtension: name) ?? .data)
        default: return nil
        }
    }

    /// In a square, so that every symbol keeps its proportions to the others.
    private static func draw(_ image: NSImage, fills: Bool) -> Data? {
        let side = 96
        guard let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: side, pixelsHigh: side, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true,
                                            isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0),
              image.size.width > 0, image.size.height > 0 else { return nil }
        let full = CGFloat(side), fit = full / max(image.size.width, image.size.height)
        let scale = fills || image.size.width < 40 ? fit : min(1, fit)
        let size = NSSize(width: image.size.width * scale, height: image.size.height * scale)
        NSGraphicsContext.saveGraphicsState()
        defer { NSGraphicsContext.restoreGraphicsState() }
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: bitmap)
        image.draw(in: NSRect(x: (full - size.width) / 2, y: (full - size.height) / 2, width: size.width, height: size.height))
        return bitmap.representation(using: .png, properties: [:])
    }
}
