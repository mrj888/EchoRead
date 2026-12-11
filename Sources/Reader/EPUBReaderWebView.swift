import SwiftUI
import WebKit
#if os(macOS)
import AppKit
#endif

public enum ReaderContextAction: Sendable {
    case readFromHere(String)
    case highlight(String, HighlightColor)
    case annotate(String)
    case tapHighlight(String)
    case toggleChrome
}

public struct HighlightRenderItem: Equatable, Sendable {
    public let quote: String
    public let colorRGBA: String

    public init(quote: String, colorRGBA: String) {
        self.quote = quote
        self.colorRGBA = colorRGBA
    }
}

public struct ReaderStyleSnapshot: Equatable, Sendable {
    public let backgroundHex: String
    public let textHex: String
    public let fontFamilyCSS: String
    public let fontSize: Double
    public let lineHeight: Double
    public let horizontalPadding: Double
    public let paragraphSpacing: Double
    public let firstLineIndent: Bool
    public let twoPage: Bool

    @MainActor
    public init(settings: ReaderSettingsStore) {
        self.backgroundHex = settings.theme.backgroundHex
        self.textHex = settings.theme.textHex
        self.fontFamilyCSS = settings.fontFamily.cssFamily
        self.fontSize = settings.fontSize
        self.lineHeight = settings.lineHeight
        self.horizontalPadding = settings.horizontalPadding
        self.paragraphSpacing = settings.paragraphSpacing
        self.firstLineIndent = settings.firstLineIndent
        self.twoPage = settings.pageLayout == .double
    }
}

@MainActor
public final class EPUBWebBridge: ObservableObject {
    fileprivate weak var webView: WKWebView?
    fileprivate var currentStyle: ReaderStyleSnapshot?
    fileprivate var currentHighlights: [HighlightRenderItem] = []
    fileprivate var currentSpokenSentence: String = ""
    fileprivate var pendingScrollRatio: Double?

    public init() {}

    public func scrollPage(forward: Bool) {
        let dir = forward ? 1 : -1
        eval("window.__echoScrollPage && window.__echoScrollPage(\(dir));")
    }

    public func scrollTo(ratio: Double) {
        let clamped = min(max(ratio, 0), 1)
        pendingScrollRatio = clamped
        eval("window.__echoSetScrollRatio && window.__echoSetScrollRatio(\(clamped));")
    }

    public func clearSelection() {
        eval("window.getSelection && window.getSelection().removeAllRanges();")
    }

    fileprivate func applyAll() {
        if let style = currentStyle { applyStyle(style) }
        applyHighlights(currentHighlights)
        applySpokenSentence(currentSpokenSentence)
        if let ratio = pendingScrollRatio {
            eval("window.__echoSetScrollRatio && window.__echoSetScrollRatio(\(ratio));")
            pendingScrollRatio = nil
        }
    }

    fileprivate func applyStyle(_ style: ReaderStyleSnapshot) {
        currentStyle = style
        let payload: [String: Any] = [
            "bg": style.backgroundHex,
            "fg": style.textHex,
            "font": style.fontFamilyCSS,
            "size": style.fontSize,
            "lh": style.lineHeight,
            "pad": style.horizontalPadding,
            "pSpacing": style.paragraphSpacing,
            "indent": style.firstLineIndent ? 2 : 0,
            "twoPage": style.twoPage
        ]
        if let json = jsonString(payload) {
            eval("window.__echoApplyStyle && window.__echoApplyStyle(\(json));")
        }
    }

    fileprivate func applyHighlights(_ items: [HighlightRenderItem]) {
        currentHighlights = items
        let payload = items.map { ["quote": $0.quote, "color": $0.colorRGBA] }
        if let json = jsonString(payload) {
            eval("window.__echoApplyHighlights && window.__echoApplyHighlights(\(json));")
        }
    }

    fileprivate func applySpokenSentence(_ sentence: String) {
        currentSpokenSentence = sentence
        if let json = jsonString(["text": sentence]) {
            eval("window.__echoHighlightSpoken && window.__echoHighlightSpoken(\(json).text);")
        }
    }

    private func eval(_ js: String) {
        webView?.evaluateJavaScript(js, in: nil, in: .defaultClient) { _ in }
    }

    private func jsonString(_ object: Any) -> String? {
        guard let data = try? JSONSerialization.data(withJSONObject: object) else { return nil }
        return String(data: data, encoding: .utf8)
    }
}

#if os(macOS)
private final class EchoReaderWKWebView: WKWebView {
    var selectionProvider: (() -> String)?
    var onContextAction: ((ReaderContextAction) -> Void)?

    override func willOpenMenu(_ menu: NSMenu, with event: NSEvent) {
        super.willOpenMenu(menu, with: event)
        // Remove browser-like reload/navigation items
        menu.items.removeAll { item in
            let id = item.identifier?.rawValue ?? ""
            return id.contains("Reload") || id.contains("Back") || id.contains("Forward")
        }

        let selected = selectionProvider?().trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard !selected.isEmpty else { return }

        var insertIndex = 0
        let readItem = NSMenuItem(title: "从这里开始朗读", action: #selector(handleReadFromHere(_:)), keyEquivalent: "")
        readItem.target = self
        readItem.representedObject = selected
        menu.insertItem(readItem, at: insertIndex); insertIndex += 1

        let quickHighlight = NSMenuItem(title: "划线（明黄）", action: #selector(handleHighlight(_:)), keyEquivalent: "")
        quickHighlight.target = self
        quickHighlight.representedObject = (selected, HighlightColor.yellow)
        menu.insertItem(quickHighlight, at: insertIndex); insertIndex += 1

        let colorParent = NSMenuItem(title: "更多划线颜色", action: nil, keyEquivalent: "")
        let colorSubmenu = NSMenu(title: "更多划线颜色")
        for color in HighlightColor.allCases {
            let item = NSMenuItem(title: "\(color.displayName)划线", action: #selector(handleHighlight(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = (selected, color)
            colorSubmenu.addItem(item)
        }
        colorParent.submenu = colorSubmenu
        menu.insertItem(colorParent, at: insertIndex); insertIndex += 1

        let annotateItem = NSMenuItem(title: "批注 / 写评论…", action: #selector(handleAnnotate(_:)), keyEquivalent: "")
        annotateItem.target = self
        annotateItem.representedObject = selected
        menu.insertItem(annotateItem, at: insertIndex); insertIndex += 1

        menu.insertItem(NSMenuItem.separator(), at: insertIndex)
    }

    @objc private func handleReadFromHere(_ sender: NSMenuItem) {
        guard let text = sender.representedObject as? String else { return }
        onContextAction?(.readFromHere(text))
    }

    @objc private func handleHighlight(_ sender: NSMenuItem) {
        guard let pair = sender.representedObject as? (String, HighlightColor) else { return }
        onContextAction?(.highlight(pair.0, pair.1))
    }

    @objc private func handleAnnotate(_ sender: NSMenuItem) {
        guard let text = sender.representedObject as? String else { return }
        onContextAction?(.annotate(text))
    }
}

public struct EPUBReaderWebView: NSViewRepresentable {
    public let url: URL
    public let root: URL
    public let style: ReaderStyleSnapshot
    public let highlights: [HighlightRenderItem]
    public let spokenSentence: String
    public let initialScrollRatio: Double
    public let bridge: EPUBWebBridge
    public let onSelectionChanged: (String) -> Void
    public let onScrollRatioChanged: (Double) -> Void
    public let onContextAction: (ReaderContextAction) -> Void

    public func makeCoordinator() -> EPUBReaderCoordinator {
        EPUBReaderCoordinator(
            bridge: bridge,
            onSelectionChanged: onSelectionChanged,
            onScrollRatioChanged: onScrollRatioChanged,
            onContextAction: onContextAction
        )
    }

    public func makeNSView(context: Context) -> WKWebView {
        context.coordinator.makeWebView()
    }

    public func updateNSView(_ view: WKWebView, context: Context) {
        context.coordinator.update(
            view: view,
            url: url,
            root: root,
            style: style,
            highlights: highlights,
            spokenSentence: spokenSentence,
            initialScrollRatio: initialScrollRatio
        )
    }
}
#else
public struct EPUBReaderWebView: UIViewRepresentable {
    public let url: URL
    public let root: URL
    public let style: ReaderStyleSnapshot
    public let highlights: [HighlightRenderItem]
    public let spokenSentence: String
    public let initialScrollRatio: Double
    public let bridge: EPUBWebBridge
    public let onSelectionChanged: (String) -> Void
    public let onScrollRatioChanged: (Double) -> Void
    public let onContextAction: (ReaderContextAction) -> Void

    public func makeCoordinator() -> EPUBReaderCoordinator {
        EPUBReaderCoordinator(
            bridge: bridge,
            onSelectionChanged: onSelectionChanged,
            onScrollRatioChanged: onScrollRatioChanged,
            onContextAction: onContextAction
        )
    }

    public func makeUIView(context: Context) -> WKWebView {
        context.coordinator.makeWebView()
    }

    public func updateUIView(_ view: WKWebView, context: Context) {
        context.coordinator.update(
            view: view,
            url: url,
            root: root,
            style: style,
            highlights: highlights,
            spokenSentence: spokenSentence,
            initialScrollRatio: initialScrollRatio
        )
    }
}
#endif

@MainActor
public final class EPUBReaderCoordinator: NSObject, WKNavigationDelegate, WKScriptMessageHandler {
    private let bridge: EPUBWebBridge
    private let onSelectionChanged: (String) -> Void
    private let onScrollRatioChanged: (Double) -> Void
    private let onContextAction: (ReaderContextAction) -> Void
    private var latestSelection: String = ""
    private var loadedURL: URL?
    private var rootURL: URL?
    private var lastStyle: ReaderStyleSnapshot?
    private var lastHighlights: [HighlightRenderItem] = []
    private var lastSpoken: String = ""

    init(
        bridge: EPUBWebBridge,
        onSelectionChanged: @escaping (String) -> Void,
        onScrollRatioChanged: @escaping (Double) -> Void,
        onContextAction: @escaping (ReaderContextAction) -> Void
    ) {
        self.bridge = bridge
        self.onSelectionChanged = onSelectionChanged
        self.onScrollRatioChanged = onScrollRatioChanged
        self.onContextAction = onContextAction
    }

    func makeWebView() -> WKWebView {
        let config = WKWebViewConfiguration()
        config.defaultWebpagePreferences.allowsContentJavaScript = false
        config.websiteDataStore = .nonPersistent()

        let userContent = config.userContentController
        let script = WKUserScript(source: Self.readerScript, injectionTime: .atDocumentEnd, forMainFrameOnly: true, in: .defaultClient)
        userContent.addUserScript(script)
        userContent.add(self, contentWorld: .defaultClient, name: "echoSelection")
        userContent.add(self, contentWorld: .defaultClient, name: "echoScroll")
        userContent.add(self, contentWorld: .defaultClient, name: "echoHighlightTap")
        userContent.add(self, contentWorld: .defaultClient, name: "echoToggleChrome")

        #if os(macOS)
        let webView = EchoReaderWKWebView(frame: .zero, configuration: config)
        webView.navigationDelegate = self
        webView.setValue(false, forKey: "drawsBackground")
        webView.selectionProvider = { [weak self] in self?.latestSelection ?? "" }
        webView.onContextAction = { [weak self] action in self?.onContextAction(action) }
        #else
        let webView = WKWebView(frame: .zero, configuration: config)
        webView.navigationDelegate = self
        webView.isOpaque = false
        webView.backgroundColor = .clear
        #endif
        bridge.webView = webView
        return webView
    }

    func update(
        view: WKWebView,
        url: URL,
        root: URL,
        style: ReaderStyleSnapshot,
        highlights: [HighlightRenderItem],
        spokenSentence: String,
        initialScrollRatio: Double
    ) {
        bridge.webView = view
        if loadedURL != url {
            loadedURL = url
            rootURL = root
            lastStyle = style
            lastHighlights = highlights
            lastSpoken = spokenSentence
            bridge.currentStyle = style
            bridge.currentHighlights = highlights
            bridge.currentSpokenSentence = spokenSentence
            bridge.pendingScrollRatio = initialScrollRatio > 0.005 ? initialScrollRatio : nil
            loadSecurely(url: url, root: root, in: view)
            return
        }
        if lastStyle != style {
            lastStyle = style
            bridge.applyStyle(style)
        }
        if lastHighlights != highlights {
            lastHighlights = highlights
            bridge.applyHighlights(highlights)
        }
        if lastSpoken != spokenSentence {
            lastSpoken = spokenSentence
            bridge.applySpokenSentence(spokenSentence)
        }
    }

    private func loadSecurely(url: URL, root: URL, in view: WKWebView) {
        let rules = #"[{"trigger":{"url-filter":"^https?://"},"action":{"type":"block"}}]"#
        WKContentRuleListStore.default().compileContentRuleList(forIdentifier: "EchoReadLocalOnly", encodedContentRuleList: rules) { [weak self, weak view] rule, _ in
            Task { @MainActor in
                guard let self, let view, self.loadedURL == url else { return }
                if let rule {
                    view.configuration.userContentController.removeAllContentRuleLists()
                    view.configuration.userContentController.add(rule)
                }
                view.loadFileURL(url, allowingReadAccessTo: root)
            }
        }
    }

    public func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        bridge.applyAll()
    }

    public func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction, decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        guard let url = navigationAction.request.url, let rootURL, url.isFileURL else {
            decisionHandler(.cancel)
            return
        }
        let targetPath = url.resolvingSymlinksInPath().standardizedFileURL.path
        let rootPath = rootURL.resolvingSymlinksInPath().standardizedFileURL.path
        guard targetPath.hasPrefix(rootPath + "/") else {
            decisionHandler(.cancel)
            return
        }
        decisionHandler(.allow)
    }

    public func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
        if message.name == "echoSelection", let text = message.body as? String {
            latestSelection = text
            onSelectionChanged(text)
        } else if message.name == "echoScroll", let ratio = message.body as? Double {
            onScrollRatioChanged(ratio)
        } else if message.name == "echoHighlightTap", let quote = message.body as? String {
            onContextAction(.tapHighlight(quote))
        } else if message.name == "echoToggleChrome" {
            onContextAction(.toggleChrome)
        }
    }

    private static let readerScript: String = #"""
(function() {
  if (window.__echoInstalled) return;
  window.__echoInstalled = true;

  var styleEl = document.createElement('style');
  styleEl.id = 'echo-reader-style';
  document.head && document.head.appendChild(styleEl);

  window.__echoApplyStyle = function(cfg) {
    if (!styleEl.parentNode && document.head) document.head.appendChild(styleEl);
    var twoPageCSS = cfg.twoPage
      ? 'body { max-width: 1200px !important; column-count: 2 !important; column-gap: 56px !important; column-rule: 1px solid rgba(128,128,128,0.18) !important; } h1, h2 { column-span: all !important; } p, blockquote, figure, img { break-inside: avoid; }'
      : 'body { max-width: 780px !important; column-count: 1 !important; column-rule: none !important; }';
    styleEl.textContent =
      'html, body {' +
      '  background-color: ' + cfg.bg + ' !important;' +
      '  color: ' + cfg.fg + ' !important;' +
      '  font-family: ' + cfg.font + ' !important;' +
      '  font-size: ' + cfg.size + 'px !important;' +
      '  line-height: ' + cfg.lh + ' !important;' +
      '  margin: 0 auto !important;' +
      '  padding: 28px ' + cfg.pad + 'px 96px ' + cfg.pad + 'px !important;' +
      '  box-sizing: border-box !important;' +
      '  -webkit-font-smoothing: antialiased;' +
      '  word-break: break-word;' +
      '}' +
      twoPageCSS +
      'p, div, span, li, blockquote, td, th {' +
      '  color: inherit !important;' +
      '  background-color: transparent !important;' +
      '  font-family: inherit !important;' +
      '  line-height: inherit !important;' +
      '}' +
      'p { margin: ' + (cfg.pSpacing || 0.75) + 'em 0 !important; text-align: justify; text-indent: ' + (cfg.indent || 0) + 'em !important; }' +
      'h1, h2, h3, h4 { color: inherit !important; line-height: 1.35 !important; margin: 1.2em 0 0.6em !important; text-indent: 0 !important; }' +
      'img, svg { max-width: 100% !important; height: auto !important; display: block; margin: 16px auto; border-radius: 6px; cursor: zoom-in; }' +
      'a { color: #3984ED !important; text-decoration: none; }' +
      'mark.echo-hl { border-radius: 3px; padding: 1px 0; color: inherit !important; cursor: pointer; }' +
      'mark.echo-tts { background: rgba(57, 132, 237, 0.24) !important; border-bottom: 2px solid #3984ED; border-radius: 3px; color: inherit !important; }' +
      '#echo-lightbox { position: fixed; inset: 0; background: rgba(0,0,0,0.88); z-index: 999999; display: flex; align-items: center; justify-content: center; padding: 24px; cursor: zoom-out; }' +
      '#echo-lightbox img { max-width: 96vw !important; max-height: 92vh !important; object-fit: contain; border-radius: 8px; box-shadow: 0 12px 48px rgba(0,0,0,0.5); transition: transform 0.15s ease; }';
  };

  function unwrapMarks(cls) {
    var nodes = document.querySelectorAll('mark.' + cls);
    nodes.forEach(function(m) {
      var parent = m.parentNode;
      if (!parent) return;
      while (m.firstChild) parent.insertBefore(m.firstChild, m);
      parent.removeChild(m);
      parent.normalize();
    });
  }

  function highlightQuote(quote, cls, bgColor) {
    if (!quote || quote.length < 2 || !document.body) return null;
    var needle = quote.trim();
    if (!needle) return null;
    var walker = document.createTreeWalker(document.body, NodeFilter.SHOW_TEXT, null);
    var node;
    while ((node = walker.nextNode())) {
      if (!node.nodeValue || node.nodeValue.trim().length === 0) continue;
      if (node.parentElement && (node.parentElement.tagName === 'SCRIPT' || node.parentElement.tagName === 'STYLE')) continue;
      var idx = node.nodeValue.indexOf(needle);
      if (idx !== -1) {
        var range = document.createRange();
        range.setStart(node, idx);
        range.setEnd(node, idx + needle.length);
        var mark = document.createElement('mark');
        mark.className = cls;
        mark.dataset.quote = needle;
        if (bgColor) mark.style.backgroundColor = bgColor;
        try {
          range.surroundContents(mark);
          return mark;
        } catch (e) {
          return null;
        }
      }
    }
    return null;
  }

  window.__echoApplyHighlights = function(items) {
    unwrapMarks('echo-hl');
    if (!Array.isArray(items)) return;
    items.forEach(function(item) {
      highlightQuote(item.quote, 'echo-hl', item.color);
    });
  };

  window.__echoHighlightSpoken = function(sentence) {
    unwrapMarks('echo-tts');
    if (!sentence) return;
    var mark = highlightQuote(sentence, 'echo-tts', null);
    if (!mark && sentence.length > 12) {
      mark = highlightQuote(sentence.slice(0, 12), 'echo-tts', null);
    }
    if (mark) {
      mark.scrollIntoView({ behavior: 'smooth', block: 'center' });
    }
  };

  window.__echoScrollPage = function(dir) {
    var step = Math.max(window.innerHeight * 0.85, 200);
    window.scrollBy({ top: dir * step, behavior: 'smooth' });
  };

  window.__echoSetScrollRatio = function(ratio) {
    var maxScroll = Math.max(document.documentElement.scrollHeight - window.innerHeight, 1);
    window.scrollTo(0, ratio * maxScroll);
  };

  function postSelectionNow() {
    var text = (window.getSelection() || '').toString().trim();
    if (window.webkit && window.webkit.messageHandlers && window.webkit.messageHandlers.echoSelection) {
      window.webkit.messageHandlers.echoSelection.postMessage(text);
    }
  }

  var selTimer = null;
  document.addEventListener('selectionchange', function() {
    clearTimeout(selTimer);
    selTimer = setTimeout(postSelectionNow, 80);
  });
  document.addEventListener('mouseup', postSelectionNow);
  document.addEventListener('contextmenu', postSelectionNow);

  function openLightbox(src) {
    var existing = document.getElementById('echo-lightbox');
    if (existing) existing.remove();
    var overlay = document.createElement('div');
    overlay.id = 'echo-lightbox';
    var img = document.createElement('img');
    img.src = src;
    var scale = 1;
    overlay.appendChild(img);
    overlay.addEventListener('wheel', function(e) {
      e.preventDefault();
      scale = Math.min(4, Math.max(0.5, scale + (e.deltaY < 0 ? 0.15 : -0.15)));
      img.style.transform = 'scale(' + scale + ')';
    }, { passive: false });
    overlay.addEventListener('click', function() { overlay.remove(); });
    document.body.appendChild(overlay);
  }

  document.addEventListener('keydown', function(e) {
    if (e.key === 'Escape') {
      var lb = document.getElementById('echo-lightbox');
      if (lb) lb.remove();
    }
  });

  document.addEventListener('click', function(e) {
    if (document.getElementById('echo-lightbox')) return;
    var sel = (window.getSelection() || '').toString().trim();
    if (sel.length > 0) return;
    var target = e.target;
    if (target && target.tagName === 'IMG' && target.src) {
      e.preventDefault();
      openLightbox(target.src);
      return;
    }
    var hl = target && target.closest ? target.closest('mark.echo-hl') : null;
    if (hl && hl.dataset && hl.dataset.quote) {
      e.preventDefault();
      if (window.webkit && window.webkit.messageHandlers && window.webkit.messageHandlers.echoHighlightTap) {
        window.webkit.messageHandlers.echoHighlightTap.postMessage(hl.dataset.quote);
      }
      return;
    }
    if (target && target.closest && target.closest('a, button, input, textarea')) return;
    if (window.webkit && window.webkit.messageHandlers && window.webkit.messageHandlers.echoToggleChrome) {
      window.webkit.messageHandlers.echoToggleChrome.postMessage(true);
    }
  });

  var scrollTimer = null;
  window.addEventListener('scroll', function() {
    clearTimeout(scrollTimer);
    scrollTimer = setTimeout(function() {
      var maxScroll = Math.max(document.documentElement.scrollHeight - window.innerHeight, 1);
      var ratio = Math.min(Math.max(window.scrollY / maxScroll, 0), 1);
      if (window.webkit && window.webkit.messageHandlers && window.webkit.messageHandlers.echoScroll) {
        window.webkit.messageHandlers.echoScroll.postMessage(ratio);
      }
    }, 200);
  }, { passive: true });
})();
"""#
}
