import SwiftUI
import WebKit
import UIKit

/// Hosts the Recall Aloud web app (bundled index.html) and wires it to native speech.
struct WebContainer: UIViewRepresentable {
    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.allowsInlineMediaPlayback = true
        config.mediaTypesRequiringUserActionForPlayback = []
        let controller = WKUserContentController()
        // Weak proxy so the content controller does not retain the bridge forever.
        controller.add(WeakScriptHandler(context.coordinator.bridge), name: "ra")
        controller.addUserScript(WKUserScript(
            source: "window.RA_NATIVE={platform:'ios'};",
            injectionTime: .atDocumentStart, forMainFrameOnly: true))
        config.userContentController = controller

        let webView = WKWebView(frame: .zero, configuration: config)
        webView.navigationDelegate = context.coordinator
        webView.uiDelegate = context.coordinator
        webView.isOpaque = false
        webView.backgroundColor = .systemBackground
        #if DEBUG
        if #available(iOS 16.4, *) { webView.isInspectable = true }  // Safari > Develop to debug
        #endif
        context.coordinator.bridge.webView = webView
        context.coordinator.webView = webView

        if let url = Bundle.main.url(forResource: "index", withExtension: "html") {
            webView.loadFileURL(url, allowingReadAccessTo: url.deletingLastPathComponent())
        } else {
            webView.loadHTMLString("<h2 style='font-family:-apple-system'>index.html is missing from the app bundle. Run scripts/sync-web.sh.</h2>", baseURL: nil)
        }
        return webView
    }

    func updateUIView(_ uiView: WKWebView, context: Context) {}

    final class Coordinator: NSObject, WKNavigationDelegate, WKUIDelegate {
        let bridge = NativeBridge()
        weak var webView: WKWebView?
        private var pageLoaded = false
        private var pendingDecks: [URL] = []

        override init() {
            super.init()
            NotificationCenter.default.addObserver(self, selector: #selector(openDeck(_:)), name: .raOpenDeck, object: nil)
        }

        // MARK: Decks opened from Files / AirDrop / "Open in Recall Aloud"

        @objc private func openDeck(_ note: Notification) {
            guard let url = note.object as? URL else { return }
            if pageLoaded { deliver(url) } else { pendingDecks.append(url) }
        }

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            pageLoaded = true
            let urls = pendingDecks
            pendingDecks.removeAll()
            urls.forEach(deliver)
        }

        private func deliver(_ url: URL) {
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            guard let data = try? Data(contentsOf: url) else { return }
            let name = (try? JSONEncoder().encode(url.lastPathComponent)).flatMap { String(data: $0, encoding: .utf8) } ?? "\"deck.apkg\""
            webView?.evaluateJavaScript("window.__raNative.openFile(\(name), '\(data.base64EncodedString())')", completionHandler: nil)
        }

        // Links to other sites (AnkiWeb, Khan Academy) open in Safari.
        func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction,
                     decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
            if let url = action.request.url, action.navigationType == .linkActivated,
               let scheme = url.scheme, scheme == "http" || scheme == "https" {
                UIApplication.shared.open(url)
                decisionHandler(.cancel)
                return
            }
            decisionHandler(.allow)
        }

        // target="_blank" links
        func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration,
                     for action: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
            if let url = action.request.url { UIApplication.shared.open(url) }
            return nil
        }

        // Let the page's YouTube lesson player use the mic/camera prompts if ever needed.
        func webView(_ webView: WKWebView, requestMediaCapturePermissionFor origin: WKSecurityOrigin,
                     initiatedByFrame frame: WKFrameInfo, type: WKMediaCaptureType,
                     decisionHandler: @escaping (WKPermissionDecision) -> Void) {
            decisionHandler(.prompt)
        }
    }
}

final class WeakScriptHandler: NSObject, WKScriptMessageHandler {
    weak var target: WKScriptMessageHandler?
    init(_ target: WKScriptMessageHandler) { self.target = target }
    func userContentController(_ c: WKUserContentController, didReceive message: WKScriptMessage) {
        target?.userContentController(c, didReceive: message)
    }
}
