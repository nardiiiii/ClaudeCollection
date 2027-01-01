import AppKit
import UniformTypeIdentifiers

/// The icons the Finder gives to files, as pictures: only the Mac has them. The app draws the symbols by itself.
@MainActor
enum PhoneIcons {
    private static var made: [String: Data] = [:]

    /// `name` is an extension, or "folder".
    static func file(_ name: String) -> Data? {
        if let known = made[name] { return known }
        guard name.count <= 60, name.wholeMatch(of: #/[A-Za-z0-9]+/#) != nil else { return nil }
        let data = draw(NSWorkspace.shared.icon(for: name == "folder" ? .folder : UTType(filenameExtension: name) ?? .data))
        if made.count < 400 { made[name] = data }
        return data
    }

    private static func draw(_ image: NSImage) -> Data? {
        let side = 96
        guard let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: side, pixelsHigh: side, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true,
                                            isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0) else { return nil }
        NSGraphicsContext.saveGraphicsState()
        defer { NSGraphicsContext.restoreGraphicsState() }
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: bitmap)
        image.draw(in: NSRect(x: 0, y: 0, width: side, height: side))
        return bitmap.representation(using: .png, properties: [:])
    }
}
