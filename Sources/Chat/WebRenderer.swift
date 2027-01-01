import QuickLook
import SwiftUI
import WebKit

/// Draws formulas, diagrams and SVG with the web libraries in Resources/web, and gives them back as images.
/// Web views inside a conversation would take over its scrolling and know their height too late.
@MainActor
final class WebRenderer: NSObject, WKNavigationDelegate {
    enum Source: Hashable {
        case math(String, display: Bool)
        case mermaid(String, dark: Bool)
        case svg(String)
    }

    final class Drawing {
        let image: SystemImage
        /// For Quick Look.
        let file: URL
        /// Space under the line of text, for formulas inside it.
        let descent: CGFloat
        init(image: SystemImage, file: URL, descent: CGFloat) { self.image = image; self.file = file; self.descent = descent }
    }

    static let shared = WebRenderer()
    private static let maxLength = 50_000
    private static let maxSide = 6_000.0

    /// Nil if the scripts did not copy it into the app: the source text is shown instead.
    private static let page = resource("render.html")

    /// A file of Resources/web.
    static func resource(_ name: String) -> URL? {
        var folders = [Bundle.main.resourceURL]
        #if DEBUG
        // "swift run" and the tests have no app bundle.
        folders.append(URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../../Resources").standardizedFileURL)
        #endif
        return folders.compactMap { $0?.appendingPathComponent("web/\(name)") }.first { FileManager.default.fileExists(atPath: $0.path) }
    }

    private let cache: NSCache<NSString, Drawing> = {
        let cache = NSCache<NSString, Drawing>()
        cache.countLimit = 300
        return cache
    }()
    private var failed: Set<Source> = []
    private var view: WKWebView?
    private var loading: CheckedContinuation<Bool, Never>?
    /// The page draws one thing at a time.
    private var last: Task<Void, Never>?

    func cached(_ source: Source) -> Drawing? { cache.object(forKey: key(source)) }

    /// Nil if the source has errors.
    func draw(_ source: Source) async -> Drawing? {
        let previous = last
        let task = Task { () -> Drawing? in
            await previous?.value
            if let hit = cached(source) { return hit }
            guard !failed.contains(source) else { return nil }
            let drawing = await render(source)
            if let drawing { cache.setObject(drawing, forKey: key(source)) } else { failed.insert(source) }
            return drawing
        }
        last = Task { _ = await task.value }
        return await task.value
    }

    private func key(_ source: Source) -> NSString { "\(source)" as NSString }

    private func render(_ source: Source) async -> Drawing? {
        let (script, arguments): (String, [String: Any]) = switch source {
        case .math(let text, let display): ("return await math(source, display)", ["source": text, "display": display])
        case .mermaid(let text, let dark): ("return await mermaidDiagram(source, dark)", ["source": text, "dark": dark])
        case .svg(let text): ("return await svg(source)", ["source": text])
        }
        guard (arguments["source"] as? String ?? "").utf8.count <= Self.maxLength, let view = await readyView() else { return nil }
        // A source made to never end must not block the others: without its page the call fails.
        let watchdog = Task {
            try? await Task.sleep(for: .seconds(10))
            if !Task.isCancelled { self.drop(view) }
        }
        defer { watchdog.cancel() }
        guard let size = await call(script, arguments, in: view),
              let width = size["width"], let height = size["height"], width > 0, height > 0,
              width <= Self.maxSide, height <= Self.maxSide else { return nil }
        let configuration = WKPDFConfiguration()
        configuration.rect = CGRect(x: 0, y: 0, width: width, height: height)
        configuration.allowTransparentBackground = true
        guard let pdf = try? await view.pdf(configuration: configuration), let image = Look.image(pdf: pdf, size: CGSize(width: width, height: height)),
              let file = ImageStore.save(pdf, extension: "pdf") else { return nil }
        return Drawing(image: image, file: file, descent: height - (size["baseline"] ?? height))
    }

    /// Ends also when the page is dropped, which would leave the call without an answer.
    private var pendingCall: CheckedContinuation<[String: Double]?, Never>?

    private func call(_ script: String, _ arguments: [String: Any], in view: WKWebView) async -> [String: Double]? {
        await withCheckedContinuation { continuation in
            pendingCall = continuation
            view.callAsyncJavaScript(script, arguments: arguments, in: nil, in: .page) { [weak self, weak view] result in
                guard let self, let view, view === self.view else { return }
                self.finishCall((try? result.get()) as? [String: Double])
            }
        }
    }

    private func finishCall(_ value: [String: Double]?) {
        pendingCall?.resume(returning: value)
        pendingCall = nil
    }

    private func readyView() async -> WKWebView? {
        if let view { return view }
        guard let page = Self.page else { return nil }
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        let new = WKWebView(frame: CGRect(x: 0, y: 0, width: 1400, height: 1000), configuration: configuration)
        new.navigationDelegate = self
        view = new
        let isLoaded = await withCheckedContinuation { continuation in
            loading = continuation
            new.loadFileURL(page, allowingReadAccessTo: page.deletingLastPathComponent())
        }
        if !isLoaded { drop(new) }
        return isLoaded ? new : nil
    }

    private func drop(_ old: WKWebView) {
        guard view === old else { return }
        view = nil
        old.navigationDelegate = nil
        finishLoading(false)
        finishCall(nil)
    }

    private func finishLoading(_ isLoaded: Bool) {
        loading?.resume(returning: isLoaded)
        loading = nil
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) { finishLoading(true) }
    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) { finishLoading(false) }
    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) { finishLoading(false) }
    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) { drop(webView) }
    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction) async -> WKNavigationActionPolicy {
        action.request.url == Self.page ? .allow : .cancel
    }
}

// MARK: - Views

/// A diagram, a formula on its own line or an SVG; `fallback` if it has errors.
struct DrawingView<Fallback: View>: View {
    let source: WebRenderer.Source
    let label: String
    var onFailure: () -> Void = {}
    @ViewBuilder let fallback: () -> Fallback
    @State private var drawing: WebRenderer.Drawing?
    @State private var hasFailed = false
    @State private var previewed: URL?

    private var isMath: Bool { if case .math = source { true } else { false } }

    var body: some View {
        Group {
            if let drawing = drawing ?? WebRenderer.shared.cached(source) {
                let size = drawing.image.size
                if isMath {
                    // Black in the drawing, the colour of the text on screen.
                    ScrollView(.horizontal) { Image(system: drawing.image).renderingMode(.template) }
                        .frame(maxWidth: .infinity, alignment: .leading)
                } else {
                    Button { previewed = drawing.file } label: {
                        Image(system: drawing.image)
                            .resizable()
                            .aspectRatio(size.width / size.height, contentMode: .fit)
                            .frame(maxWidth: size.width * min(1, 480 / size.height))
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help("Ingrandisci")
                    #if os(macOS)
                    .contextMenu { FileMenu(url: drawing.file) { previewed = drawing.file } }
                    #endif
                    .quickLookPreview($previewed)
                }
            } else if isMath || hasFailed {
                fallback()
            } else {
                // Not the source: it would appear for a moment and make the text below jump twice.
                ProgressView().controlSize(.small).frame(maxWidth: .infinity, minHeight: 120)
            }
        }
        .accessibilityLabel(label)
        .task(id: source) {
            drawing = await WebRenderer.shared.draw(source)
            hasFailed = drawing == nil && !Task.isCancelled
            if hasFailed { onFailure() }
        }
    }
}

/// Text with formulas inside. `markers` are the characters `MathText` left in their place.
struct FormulaText: View {
    let text: AttributedString
    let formulas: [String]
    @State private var drawn = 0

    var body: some View {
        composed
            .task(id: formulas) {
                for f in formulas where WebRenderer.shared.cached(.math(f, display: false)) == nil {
                    if await WebRenderer.shared.draw(.math(f, display: false)) != nil { drawn += 1 }
                }
            }
    }

    private var composed: Text {
        _ = drawn
        return MathText.pieces(of: text, formulas: formulas).reduce(Text("")) { result, piece in
            switch piece {
            case .text(let t): return Text("\(result)\(Text(t))")
            case .formula(let f):
                guard let d = WebRenderer.shared.cached(.math(f, display: false)) else {
                    return Text("\(result)\(Text(f).font(.system(.callout, design: .monospaced)))")
                }
                let image = Text(Image(system: d.image).renderingMode(.template)).baselineOffset(-d.descent)
                return Text("\(result)\(image)")
            }
        }
    }
}
