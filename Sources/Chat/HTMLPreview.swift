import SwiftUI
import WebKit

/// HTML written by Claude, alive but closed: it reaches neither the internet nor the files of this Mac.
struct HTMLPreview: NSViewRepresentable {
    let html: String
    /// Height of the whole page, once loaded.
    var onHeight: ((CGFloat) -> Void)?

    static func page(_ html: String) -> String {
        // First, so nothing in the text can come before it.
        """
        <!doctype html><meta charset="utf-8"><meta http-equiv="Content-Security-Policy" content="default-src 'none'; \
        script-src 'unsafe-inline'; style-src 'unsafe-inline'; img-src data: blob:; font-src data:; media-src data: blob:">
        \(html)
        """
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> WKWebView {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        let view = PassiveWebView(frame: .zero, configuration: configuration)
        view.isPassive = onHeight != nil
        view.navigationDelegate = context.coordinator
        return view
    }

    func updateNSView(_ view: WKWebView, context: Context) {
        context.coordinator.onHeight = onHeight
        guard context.coordinator.shown != html else { return }
        context.coordinator.shown = html
        context.coordinator.mayLoad = true
        view.loadHTMLString(Self.page(html), baseURL: nil)
    }

    final class Coordinator: NSObject, WKNavigationDelegate {
        var shown: String?
        /// Only the page itself: an address could carry data out.
        var mayLoad = false
        var onHeight: ((CGFloat) -> Void)?

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            guard let onHeight else { return }
            webView.evaluateJavaScript("document.body ? document.body.getBoundingClientRect().bottom + 8 : 0") { value, _ in
                if let height = value as? Double, height > 0 { onHeight(height) }
            }
        }

        func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction) async -> WKNavigationActionPolicy {
            guard mayLoad, action.targetFrame?.isMainFrame == true else { return .cancel }
            mayLoad = false
            return .allow
        }
    }
}

/// Leaves the wheel to the conversation around it.
private final class PassiveWebView: WKWebView {
    var isPassive = false
    override func scrollWheel(with event: NSEvent) {
        if isPassive { nextResponder?.scrollWheel(with: event) } else { super.scrollWheel(with: event) }
    }
}

/// A page drawn by Claude as part of the conversation, as tall as its content.
struct HTMLCard: View {
    let html: String
    @State private var height: CGFloat = 200
    private static let maxHeight: CGFloat = 480

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HTMLPreview(html: html) { height = $0 }
                .frame(height: min(height, Self.maxHeight))
                .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
            if height > Self.maxHeight { HTMLPreviewButton(html: html, title: "Mostra tutto").buttonStyle(.borderless).font(.caption) }
        }
    }
}

struct HTMLPreviewButton: View {
    let html: String
    var title = "Anteprima"
    @State private var isOpen = false

    var body: some View {
        Button { isOpen = true } label: { Label(title, systemImage: "eye") }
            // Not a popover: a click outside would throw away what was done in the page.
            .sheet(isPresented: $isOpen) {
                VStack(spacing: 0) {
                    HTMLPreview(html: html)
                    Divider()
                    HStack(spacing: 12) {
                        Text("L'anteprima non si collega a internet: alcuni elementi potrebbero mancare.")
                            .font(.callout).foregroundStyle(.secondary)
                        Spacer(minLength: 8)
                        Button("Chiudi") { isOpen = false }.keyboardShortcut(.cancelAction)
                    }
                    .padding(12)
                }
                .buttonStyle(.automatic)
                .font(.body)
                .frame(minWidth: 480, idealWidth: 820, maxWidth: .infinity, minHeight: 360, idealHeight: 600, maxHeight: .infinity)
                .presentationSizing(.fitted)
            }
    }
}
