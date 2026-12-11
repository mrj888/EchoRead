import SwiftUI
import WebKit
import PDFKit
#if os(macOS)
public struct EPUBView: NSViewRepresentable {
    let url: URL; let root: URL
    public func makeCoordinator() -> LocalWebLoader { LocalWebLoader() }
    public func makeNSView(context: Context) -> WKWebView { makeWeb() }
    public func updateNSView(_ view: WKWebView, context: Context) { context.coordinator.load(url, root: root, in: view) }
}
public struct PDFReaderView: NSViewRepresentable {
    let document: PDFDocument
    public func makeNSView(context: Context) -> PDFView { let v = PDFView(); v.autoScales = true; return v }
    public func updateNSView(_ view: PDFView, context: Context) { if view.document !== document { view.document = document } }
}
#else
public struct EPUBView: UIViewRepresentable {
    let url: URL; let root: URL
    public func makeCoordinator() -> LocalWebLoader { LocalWebLoader() }
    public func makeUIView(context: Context) -> WKWebView { makeWeb() }
    public func updateUIView(_ view: WKWebView, context: Context) { context.coordinator.load(url, root: root, in: view) }
}
public struct PDFReaderView: UIViewRepresentable {
    let document: PDFDocument
    public func makeUIView(context: Context) -> PDFView { let v = PDFView(); v.autoScales = true; return v }
    public func updateUIView(_ view: PDFView, context: Context) { if view.document !== document { view.document = document } }
}
#endif
private func makeWeb() -> WKWebView {
    let configuration = WKWebViewConfiguration()
    configuration.defaultWebpagePreferences.allowsContentJavaScript = false
    configuration.websiteDataStore = .nonPersistent()
    return WKWebView(frame: .zero, configuration: configuration)
}

/// Local publications must not load remote tracking pixels, styles or navigation.
public final class LocalWebLoader: NSObject, WKNavigationDelegate {
    private var requested: URL?
    private var root: URL?
    func load(_ url: URL, root: URL, in view: WKWebView) {
        guard requested != url else { return }
        requested = url; self.root = root; view.navigationDelegate = self
        let rules = #"[{"trigger":{"url-filter":"^https?://"},"action":{"type":"block"}}]"#
        WKContentRuleListStore.default().compileContentRuleList(forIdentifier: "EchoReadLocalOnly", encodedContentRuleList: rules) { [weak self, weak view] rule, _ in
            guard let self, let view, self.requested == url else { return }
            guard let rule else { view.loadHTMLString("无法启用离线内容保护。", baseURL: nil); return }
            view.configuration.userContentController.removeAllContentRuleLists()
            view.configuration.userContentController.add(rule)
            view.loadFileURL(url, allowingReadAccessTo: root)
        }
    }
    public func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction, decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        guard let url = navigationAction.request.url, let root, url.isFileURL else { decisionHandler(.cancel); return }
        let targetPath = url.resolvingSymlinksInPath().standardizedFileURL.path
        let rootPath = root.resolvingSymlinksInPath().standardizedFileURL.path
        guard targetPath.hasPrefix(rootPath + "/") else { decisionHandler(.cancel); return }
        decisionHandler(.allow)
    }
}
