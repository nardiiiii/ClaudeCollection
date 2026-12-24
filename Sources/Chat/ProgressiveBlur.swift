import SwiftUI

/// Blurs what is behind it, from nothing at the top to fully at the bottom, or after `ramp` points.
struct ProgressiveBlur: View {
    var ramp: CGFloat?
    /// Also fades into the window background. Off in the sidebar, whose color is another.
    var fades = true
    var radius = 14.0

    var body: some View {
        ZStack {
            VariableBlur(ramp: ramp, radius: radius)
                // Hides the seam where the blur starts.
                .mask(LinearGradient(stops: [.init(color: .clear, location: 0), .init(color: .black, location: 0.15)],
                                     startPoint: .top, endPoint: .bottom))
            if fades {
                Rectangle().fill(.background)
                    .mask(LinearGradient(colors: [.clear, .black.opacity(0.9)], startPoint: .top, endPoint: .bottom))
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

private struct VariableBlur: NSViewRepresentable {
    let ramp: CGFloat?
    let radius: Double
    func makeNSView(context: Context) -> VariableBlurView { VariableBlurView(ramp: ramp, radius: radius) }
    func updateNSView(_ view: VariableBlurView, context: Context) {}
}

/// The system's scroll edge effect only fades, and the public Core Image filters do not reach the content of a scroll view.
/// `variableBlur` is a private Core Animation filter: if a future macOS drops it, this view stays invisible and the gradient remains.
private final class VariableBlurView: NSVisualEffectView {
    private let radius: Double
    private let ramp: CGFloat?

    init(ramp: CGFloat?, radius: Double) {
        self.ramp = ramp
        self.radius = radius
        super.init(frame: .zero)
        blendingMode = .withinWindow
        material = .underWindowBackground
        state = .active
        alphaValue = 0
    }

    required init?(coder: NSCoder) { nil }

    override func layout() { super.layout(); apply() }
    // The system rebuilds its layers, for example when the appearance changes.
    override func updateLayer() { super.updateLayer(); apply() }
    override func viewDidChangeBackingProperties() { super.viewDidChangeBackingProperties(); apply() }

    private func apply() {
        guard bounds.height > 0, let layer else { return }
        let filter = makeFilter()
        var isApplied = false
        func visit(_ l: CALayer) {
            if String(describing: type(of: l)).contains("Backdrop") {
                // By default the content is captured at a fraction of its resolution, and a light blur shows the pixels.
                l.setValue(window?.backingScaleFactor ?? 2, forKey: "scale")
                l.filters = filter.map { [$0] }
                isApplied = filter != nil
                // The other layers beside it are the tint of the material.
                l.superlayer?.sublayers?.forEach { if $0 !== l { $0.isHidden = true } }
            } else {
                l.sublayers?.forEach(visit)
            }
        }
        layer.sublayers?.forEach(visit)
        alphaValue = isApplied ? 1 : 0
    }

    private func makeFilter() -> NSObject? {
        let make = NSSelectorFromString("filterWithType:")
        guard let type = NSClassFromString("CAFilter") as? NSObject.Type, type.responds(to: make),
              let filter = type.perform(make, with: "variableBlur")?.takeUnretainedValue() as? NSObject,
              let mask = makeMask() else { return nil }
        filter.setValue(radius, forKey: "inputRadius")
        filter.setValue(mask, forKey: "inputMaskImage")
        filter.setValue(true, forKey: "inputNormalizeEdges")
        return filter
    }

    /// Opacity is the share of the radius: 0 at the top, 1 at the end of the ramp, with soft ends.
    private func makeMask() -> CGImage? {
        let height = Int(bounds.height.rounded(.up))
        let stops = (0...16).map { CGFloat($0) / 16 }
        let colors = stops.map { t in CGColor(gray: 0, alpha: (1 - t) * (1 - t) * (1 + 2 * t)) }
        guard let context = CGContext(data: nil, width: 1, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue),
              let gradient = CGGradient(colorsSpace: nil, colors: colors as CFArray, locations: stops) else { return nil }
        // The origin is at the bottom: the ramp takes the top, and what is below it is fully blurred.
        let top = CGFloat(height)
        context.drawLinearGradient(gradient, start: CGPoint(x: 0, y: top - min(ramp ?? top, top)), end: CGPoint(x: 0, y: top),
                                   options: .drawsBeforeStartLocation)
        return context.makeImage()
    }
}
