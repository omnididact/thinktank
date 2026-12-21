import SwiftUI
import WebKit

/// Renders model-written HTML with scripts blocked, network blocked by CSP, and navigation cancelled.
struct HTMLView: NSViewRepresentable {
    let html: String
    var frames = false   // WebKit leaves srcdoc frames empty when JavaScript is off; the CSP still blocks every script

    func makeNSView(context: Context) -> WKWebView {
        let cfg = WKWebViewConfiguration()
        cfg.defaultWebpagePreferences.allowsContentJavaScript = frames
        let v = WKWebView(frame: .zero, configuration: cfg)
        v.navigationDelegate = context.coordinator
        v.setValue(false, forKey: "drawsBackground")
        return v
    }

    func updateNSView(_ v: WKWebView, context: Context) {
        guard context.coordinator.loaded != html else { return }
        context.coordinator.loaded = html
        v.loadHTMLString(Brief.csp + html, baseURL: nil)
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    final class Coordinator: NSObject, WKNavigationDelegate {
        var loaded = ""
        func webView(_ w: WKWebView, decidePolicyFor a: WKNavigationAction, decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
            // Only our own loadHTMLString (about:blank). A meta refresh is also `.other`, and CSP doesn't stop it.
            decisionHandler(a.request.url?.scheme == "about" ? .allow : .cancel)
        }
    }
}
