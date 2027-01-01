import SwiftUI
import WebKit

/// The pages for chats, files and Git, drawn by the page in `Resources/web/phone`.
struct PageView: UIViewRepresentable {
    @ObservedObject var link: MacLink
    let onSettings: () -> Void

    func makeCoordinator() -> Coordinator { Coordinator(link: link) }

    func makeUIView(context: Context) -> WKWebView {
        let handler = context.coordinator.handler, configuration = WKWebViewConfiguration()
        configuration.setURLSchemeHandler(handler, forURLScheme: PageHandler.scheme)
        configuration.dataDetectorTypes = []
        // Only to the page itself: the frames show text written by others.
        configuration.userContentController.addUserScript(WKUserScript(source: "window.collectionApp = { token: \"\(handler.token)\" };", injectionTime: .atDocumentStart, forMainFrameOnly: true))
        configuration.userContentController.add(Messages(context.coordinator), name: "app")
        let view = WKWebView(frame: .zero, configuration: configuration)
        view.navigationDelegate = context.coordinator
        view.uiDelegate = context.coordinator
        view.allowsBackForwardNavigationGestures = true
        view.allowsLinkPreview = false
        view.isOpaque = false
        view.backgroundColor = .systemBackground
        // The page keeps clear of the edges by itself.
        view.scrollView.contentInsetAdjustmentBehavior = .never
        view.scrollView.bounces = false
        #if DEBUG
        view.isInspectable = true
        #endif
        context.coordinator.timesFound = link.timesFound
        view.load(URLRequest(url: PageHandler.home))
        return view
    }

    func updateUIView(_ view: WKWebView, context: Context) {
        context.coordinator.onSettings = onSettings
        guard context.coordinator.timesFound != link.timesFound else { return }
        context.coordinator.timesFound = link.timesFound
        view.evaluateJavaScript("window.collectionApp?.found?.(); 0")
    }

    /// Filters, tabs and closed folders: nothing stays after the Mac is unlinked.
    static func forget() {
        WKWebsiteDataStore.default().removeData(ofTypes: WKWebsiteDataStore.allWebsiteDataTypes(), modifiedSince: .distantPast) {}
    }

    /// WebKit holds on to who receives the messages: this keeps the page from staying alive for ever.
    private final class Messages: NSObject, WKScriptMessageHandler {
        weak var target: Coordinator?
        init(_ target: Coordinator) { self.target = target }
        func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) { target?.receive(message) }
    }

    @MainActor
    final class Coordinator: NSObject, WKNavigationDelegate, WKUIDelegate {
        let handler: PageHandler
        private let link: MacLink
        var onSettings: () -> Void = {}
        var timesFound = 0

        init(link: MacLink) {
            self.link = link
            handler = PageHandler(link: link)
        }

        /// The frames can write here too, so who speaks is checked. Nothing here acts on the Mac or reads what is saved.
        func receive(_ message: WKScriptMessage) {
            guard message.frameInfo.isMainFrame, let body = message.body as? [String: Any] else { return }
            switch body["type"] as? String {
            case "settings": onSettings()
            case "unlinked": link.checkLink()
            case "copy": if let text = body["text"] as? String { UIPasteboard.general.string = text }
            default: break
            }
        }

        func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction) async -> WKNavigationActionPolicy {
            guard let url = action.request.url, let target = action.targetFrame else { return .allow } // a new window: below
            guard url.scheme == PageHandler.scheme, url.host() == "app" else { return .cancel }
            return (target.isMainFrame ? url.path() == "/" : PageHandler.frames.contains(url.path())) ? .allow : .cancel
        }

        /// The page opens links in a new window, after a touch: here they go to the browser.
        func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration, for action: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
            if action.sourceFrame.isMainFrame, let url = action.request.url, ["http", "https"].contains(url.scheme?.lowercased()) { UIApplication.shared.open(url) }
            return nil
        }

        /// iOS closes the page of an app left in the background when memory is short.
        func webViewWebContentProcessDidTerminate(_ webView: WKWebView) { webView.load(URLRequest(url: PageHandler.home)) }
    }
}
