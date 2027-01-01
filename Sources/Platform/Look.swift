import SwiftUI

// The names that change between Mac and iPhone for what both draw. Only names and system parts: no rule goes here.
#if os(macOS)
typealias SystemColor = NSColor
typealias SystemImage = NSImage
#else
typealias SystemColor = UIColor
typealias SystemImage = UIImage
#endif

enum Look {
    /// Height of a line of code at the standard size of the text.
    #if os(macOS)
    static let captionLine: CGFloat = 14, calloutLine: CGFloat = 17
    #else
    static let captionLine: CGFloat = 17, calloutLine: CGFloat = 22
    #endif

    static func copy(_ text: String) {
        #if os(macOS)
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        #else
        UIPasteboard.general.string = text
        #endif
    }

    /// A colour that follows the light or dark look.
    static func color(_ pick: @escaping @Sendable (_ isDark: Bool) -> SystemColor) -> Color {
        #if os(macOS)
        Color(nsColor: NSColor(name: nil) { pick($0.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua) })
        #else
        Color(uiColor: UIColor { pick($0.userInterfaceStyle == .dark) })
        #endif
    }

    /// The only page of a PDF. On the iPhone it becomes dots, sharp enough to be enlarged.
    static func image(pdf: Data, size: CGSize) -> SystemImage? {
        #if os(macOS)
        let image = NSImage(data: pdf)
        image?.size = size
        return image
        #else
        guard let provider = CGDataProvider(data: pdf as CFData), let page = CGPDFDocument(provider)?.page(at: 1) else { return nil }
        let format = UIGraphicsImageRendererFormat()
        format.scale = min(3, 4096 / max(size.width, size.height, 1))
        return UIGraphicsImageRenderer(size: size, format: format).image { context in
            context.cgContext.translateBy(x: 0, y: size.height)
            context.cgContext.scaleBy(x: 1, y: -1)
            context.cgContext.drawPDFPage(page)
        }
        #endif
    }
}

extension Image {
    init(system image: SystemImage) {
        #if os(macOS)
        self.init(nsImage: image)
        #else
        self.init(uiImage: image)
        #endif
    }
}
