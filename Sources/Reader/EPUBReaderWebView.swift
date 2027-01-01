import SwiftUI
import WebKit
#if os(macOS)
import AppKit
#endif

public enum ReaderContextAction: Sendable {
    case readFromHere(String)
    case highlight(String, HighlightColor, HighlightStyle)
    case annotate(String)
    case tapHighlight(String)
    case toggleChrome
    case pageInfo(current: Int, total: Int)
    case chapterBoundary(forward: Bool)
    case toggleSpeech
    case saveImage(String)
    case shareQuoteCard(String)
    case lookupDictionary(String)
    case navigateToResource(path: String, fragment: String?)
}

public struct HighlightRenderItem: Equatable, Sendable {
    public let quote: String
    public let colorRGBA: String
    public let style: String
    public let strokeColor: String
    public let note: String

    public init(quote: String, colorRGBA: String, style: String = "marker", strokeColor: String = "#C99214", note: String = "") {
        self.quote = quote
        self.colorRGBA = colorRGBA
        self.style = style
        self.strokeColor = strokeColor
        self.note = note
    }
}

public struct ReaderStyleSnapshot: Equatable, Sendable {
    public let backgroundHex: String
    public let textHex: String
    public let accentHex: String
    public let selectedHex: String
    public let popupHex: String
    public let bubbleBgHex: String
    public let bubbleFgHex: String
    public let fontFamilyCSS: String
    public let fontWeightCSS: Int
    public let fontSize: Double
    public let lineHeight: Double
    public let horizontalPadding: Double
    public let paragraphSpacing: Double
    public let firstLineIndent: Bool
    public let twoPage: Bool
    public let paginated: Bool
    public let speechSpotlight: Bool

    @MainActor
    public init(settings: ReaderSettingsStore) {
        self.backgroundHex = settings.theme.backgroundHex
        self.textHex = settings.theme.textHex
        self.accentHex = settings.theme.accentHex
        self.selectedHex = settings.theme.selectedHex
        self.popupHex = settings.theme.popupHex
        if settings.theme == .dark {
            self.bubbleBgHex = settings.theme.sideHex
            self.bubbleFgHex = settings.theme.textHex
        } else {
            self.bubbleBgHex = settings.theme.textHex
            self.bubbleFgHex = settings.theme.backgroundHex
        }
        self.fontFamilyCSS = settings.fontFamily.cssFamily
        self.fontWeightCSS = settings.fontWeight.cssWeight
        self.fontSize = settings.fontSize
        self.lineHeight = settings.lineHeight
        self.horizontalPadding = settings.horizontalPadding
        self.paragraphSpacing = settings.paragraphSpacing
        self.firstLineIndent = settings.firstLineIndent
        self.twoPage = settings.pageLayout == .double
        self.paginated = settings.effectivePaginated
        self.speechSpotlight = settings.speechSpotlightMode
    }
}

@MainActor
public final class EPUBWebBridge: ObservableObject {
    fileprivate weak var webView: WKWebView?
    fileprivate var webFontsDir: URL?
    fileprivate var currentStyle: ReaderStyleSnapshot?
    fileprivate var currentHighlights: [HighlightRenderItem] = []
    fileprivate var currentSpokenSentence: String = ""
    fileprivate var pendingScrollRatio: Double?
    fileprivate var pendingScrollQuote: String?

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

    public func scrollToSpokenSentence() {
        eval("window.__echoJumpToSpoken && window.__echoJumpToSpoken();")
    }

    public func scrollToQuote(_ quote: String) {
        let trimmed = quote.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        pendingScrollQuote = trimmed
        if let json = jsonString(trimmed) {
            eval("window.__echoJumpToQuote && window.__echoJumpToQuote(\(json));")
        }
    }

    public func updateSpokenProgress(_ progress: Double) {
        let clamped = min(max(progress, 0), 1)
        eval("window.__echoUpdateSpokenProgress && window.__echoUpdateSpokenProgress(\(clamped));")
    }

    fileprivate func applyAll() {
        if let style = currentStyle { applyStyle(style) }
        applyHighlights(currentHighlights)
        applySpokenSentence(currentSpokenSentence)
        if let quote = pendingScrollQuote {
            pendingScrollQuote = nil
            pendingScrollRatio = nil
            if let json = jsonString(quote) {
                eval("window.__echoJumpToQuote && window.__echoJumpToQuote(\(json));")
            }
        } else if let ratio = pendingScrollRatio {
            pendingScrollRatio = nil
            eval("window.__echoSetScrollRatio && window.__echoSetScrollRatio(\(ratio));")
        }
    }

    fileprivate func applyStyle(_ style: ReaderStyleSnapshot) {
        currentStyle = style
        let payload: [String: Any] = [
            "bg": style.backgroundHex,
            "fg": style.textHex,
            "accent": style.accentHex,
            "selected": style.selectedHex,
            "popup": style.popupHex,
            "bubbleBg": style.bubbleBgHex,
            "bubbleFg": style.bubbleFgHex,
            "font": style.fontFamilyCSS,
            "weight": style.fontWeightCSS,
            "fontFaceCSS": ReaderFontManager.webFontFaceCSS(fontsDir: webFontsDir),
            "size": style.fontSize,
            "lh": style.lineHeight,
            "pad": style.horizontalPadding,
            "pSpacing": style.paragraphSpacing,
            "indent": (L10n.isEnglish && !style.firstLineIndent) ? 0 : (style.firstLineIndent ? 2 : 0),
            "isEnglish": L10n.isEnglish,
            "twoPage": style.twoPage,
            "paginated": style.paginated,
            "spotlight": style.speechSpotlight
        ]
        if let json = jsonString(payload) {
            eval("window.__echoApplyStyle && window.__echoApplyStyle(\(json));")
        }
    }

    fileprivate func applyHighlights(_ items: [HighlightRenderItem]) {
        currentHighlights = items
        let payload = items.map { [
            "quote": $0.quote,
            "color": $0.colorRGBA,
            "style": $0.style,
            "stroke": $0.strokeColor,
            "note": $0.note
        ] }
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
    var contextImageProvider: (() -> String?)?
    var onContextAction: ((ReaderContextAction) -> Void)?

    override func willOpenMenu(_ menu: NSMenu, with event: NSEvent) {
        super.willOpenMenu(menu, with: event)
        // Remove browser-like reload/navigation/open-in-new-window/download items that don't apply in a local reader
        menu.items.removeAll { item in
            let id = item.identifier?.rawValue ?? ""
            let title = item.title
            return id.contains("Reload")
                || id.contains("Back")
                || id.contains("Forward")
                || id.contains("NewWindow")
                || id.contains("Download")
                || id.contains("OpenImage")
                || id.contains("OpenLink")
                || id.contains("OpenMedia")
                || id.contains("InspectElement")
                || title.contains("在新窗口中打开")
                || title.contains("下载图像")
                || title.contains("Open Image in New Window")
                || title.contains("Download Image")
        }
        // Clean up leading/trailing/duplicate separators
        while let first = menu.items.first, first.isSeparatorItem { menu.removeItem(first) }
        while let last = menu.items.last, last.isSeparatorItem { menu.removeItem(last) }

        var insertIndex = 0
        if let imgSrc = contextImageProvider?(), !imgSrc.isEmpty {
            let saveItem = NSMenuItem(
                title: L10n.t("保存图片…", "Save Image…"),
                action: #selector(handleSaveImage(_:)),
                keyEquivalent: ""
            )
            saveItem.target = self
            saveItem.representedObject = imgSrc
            menu.insertItem(saveItem, at: insertIndex); insertIndex += 1

            let zoomItem = NSMenuItem(
                title: L10n.t("放大查看图片", "View Image Fullscreen"),
                action: #selector(handleZoomImage(_:)),
                keyEquivalent: ""
            )
            zoomItem.target = self
            zoomItem.representedObject = imgSrc
            menu.insertItem(zoomItem, at: insertIndex); insertIndex += 1

            menu.insertItem(NSMenuItem.separator(), at: insertIndex); insertIndex += 1
        }

        let selected = selectionProvider?().trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard !selected.isEmpty else { return }

        let readItem = NSMenuItem(title: L10n.t("从这里开始朗读", "Read From Here"), action: #selector(handleReadFromHere(_:)), keyEquivalent: "")
        readItem.target = self
        readItem.representedObject = selected
        menu.insertItem(readItem, at: insertIndex); insertIndex += 1

        let lineHighlight = NSMenuItem(title: L10n.t("直线划线", "Underline"), action: #selector(handleHighlight(_:)), keyEquivalent: "")
        lineHighlight.target = self
        lineHighlight.representedObject = (selected, HighlightColor.blue, HighlightStyle.underline)
        menu.insertItem(lineHighlight, at: insertIndex); insertIndex += 1

        let wavyHighlight = NSMenuItem(title: L10n.t("波浪线划线", "Wavy Underline"), action: #selector(handleHighlight(_:)), keyEquivalent: "")
        wavyHighlight.target = self
        wavyHighlight.representedObject = (selected, HighlightColor.pink, HighlightStyle.wavy)
        menu.insertItem(wavyHighlight, at: insertIndex); insertIndex += 1

        let markerHighlight = NSMenuItem(title: L10n.t("荧光涂色", "Marker Highlight"), action: #selector(handleHighlight(_:)), keyEquivalent: "")
        markerHighlight.target = self
        markerHighlight.representedObject = (selected, HighlightColor.yellow, HighlightStyle.marker)
        menu.insertItem(markerHighlight, at: insertIndex); insertIndex += 1

        let colorParent = NSMenuItem(title: L10n.t("更多划线颜色与样式", "More Colors & Styles"), action: nil, keyEquivalent: "")
        let colorSubmenu = NSMenu(title: L10n.t("更多划线颜色与样式", "More Colors & Styles"))
        for style in HighlightStyle.allCases {
            for color in HighlightColor.allCases {
                let item = NSMenuItem(title: "\(color.displayName) · \(style.displayName)", action: #selector(handleHighlight(_:)), keyEquivalent: "")
                item.target = self
                item.representedObject = (selected, color, style)
                colorSubmenu.addItem(item)
            }
            if style != HighlightStyle.allCases.last {
                colorSubmenu.addItem(NSMenuItem.separator())
            }
        }
        colorParent.submenu = colorSubmenu
        menu.insertItem(colorParent, at: insertIndex); insertIndex += 1

        let annotateItem = NSMenuItem(title: L10n.t("批注 / 写评论…", "Add Note…"), action: #selector(handleAnnotate(_:)), keyEquivalent: "")
        annotateItem.target = self
        annotateItem.representedObject = selected
        menu.insertItem(annotateItem, at: insertIndex); insertIndex += 1

        let quoteCardItem = NSMenuItem(title: L10n.t("金句分享卡片…", "Quote Share Card…"), action: #selector(handleShareQuoteCard(_:)), keyEquivalent: "")
        quoteCardItem.target = self
        quoteCardItem.representedObject = selected
        menu.insertItem(quoteCardItem, at: insertIndex); insertIndex += 1

        let lookupItem = NSMenuItem(title: L10n.t("离线查词…", "Look Up…"), action: #selector(handleLookupDictionary(_:)), keyEquivalent: "")
        lookupItem.target = self
        lookupItem.representedObject = selected
        menu.insertItem(lookupItem, at: insertIndex); insertIndex += 1

        menu.insertItem(NSMenuItem.separator(), at: insertIndex)
    }

    @objc private func handleSaveImage(_ sender: NSMenuItem) {
        guard let src = sender.representedObject as? String else { return }
        DispatchQueue.main.async { [weak self] in
            self?.onContextAction?(.saveImage(src))
        }
    }

    @objc private func handleZoomImage(_ sender: NSMenuItem) {
        guard let src = sender.representedObject as? String,
              let data = try? JSONSerialization.data(withJSONObject: [src]),
              let json = String(data: data, encoding: .utf8) else { return }
        evaluateJavaScript("window.__echoOpenLightbox && window.__echoOpenLightbox(\(json)[0]);", in: nil, in: .defaultClient) { _ in }
    }

    @objc private func handleReadFromHere(_ sender: NSMenuItem) {
        guard let text = sender.representedObject as? String else { return }
        onContextAction?(.readFromHere(text))
    }

    @objc private func handleHighlight(_ sender: NSMenuItem) {
        guard let triple = sender.representedObject as? (String, HighlightColor, HighlightStyle) else { return }
        onContextAction?(.highlight(triple.0, triple.1, triple.2))
    }

    @objc private func handleAnnotate(_ sender: NSMenuItem) {
        guard let text = sender.representedObject as? String else { return }
        onContextAction?(.annotate(text))
    }

    @objc private func handleShareQuoteCard(_ sender: NSMenuItem) {
        guard let text = sender.representedObject as? String else { return }
        onContextAction?(.shareQuoteCard(text))
    }

    @objc private func handleLookupDictionary(_ sender: NSMenuItem) {
        guard let text = sender.representedObject as? String else { return }
        onContextAction?(.lookupDictionary(text))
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
    public let onSelectionChanged: (String, CGRect?) -> Void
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
        context.coordinator.onSelectionChanged = onSelectionChanged
        context.coordinator.onScrollRatioChanged = onScrollRatioChanged
        context.coordinator.onContextAction = onContextAction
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
#if os(iOS)
/// 隐藏 iOS WKWebView 选词时多余的系统白底「拷贝/查询/翻译」菜单（保留选词拖动手柄），
/// 让阅声自带的深色 6 键气泡（复制/划线/写想法/分享/查词/听当前）像微信读书一样干净悬浮、零重叠。
private final class EchoReaderIOSWKWebView: WKWebView {
    override func canPerformAction(_ action: Selector, withSender sender: Any?) -> Bool {
        false
    }

    override func buildMenu(with builder: any UIMenuBuilder) {
        super.buildMenu(with: builder)
        builder.remove(menu: .standardEdit)
        builder.remove(menu: .lookup)
        builder.remove(menu: .share)
        builder.remove(menu: .replace)
        builder.remove(menu: .format)
    }
}
#endif

public struct EPUBReaderWebView: UIViewRepresentable {
    public let url: URL
    public let root: URL
    public let style: ReaderStyleSnapshot
    public let highlights: [HighlightRenderItem]
    public let spokenSentence: String
    public let initialScrollRatio: Double
    public let bridge: EPUBWebBridge
    public let onSelectionChanged: (String, CGRect?) -> Void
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
        context.coordinator.onSelectionChanged = onSelectionChanged
        context.coordinator.onScrollRatioChanged = onScrollRatioChanged
        context.coordinator.onContextAction = onContextAction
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
    var onSelectionChanged: (String, CGRect?) -> Void
    var onScrollRatioChanged: (Double) -> Void
    var onContextAction: (ReaderContextAction) -> Void
    private var latestSelection: String = ""
    private var latestContextImage: String? = nil
    private var loadedURL: URL?
    private var rootURL: URL?
    private var lastStyle: ReaderStyleSnapshot?
    private var lastHighlights: [HighlightRenderItem] = []
    private var lastSpoken: String = ""

    init(
        bridge: EPUBWebBridge,
        onSelectionChanged: @escaping (String, CGRect?) -> Void,
        onScrollRatioChanged: @escaping (Double) -> Void,
        onContextAction: @escaping (ReaderContextAction) -> Void
    ) {
        self.bridge = bridge
        self.onSelectionChanged = onSelectionChanged
        self.onScrollRatioChanged = onScrollRatioChanged
        self.onContextAction = onContextAction
    }

    func makeWebView() -> WKWebView {
        ReaderFontManager.registerBundledFontsIfNeeded()
        let config = WKWebViewConfiguration()
        config.setURLSchemeHandler(EchoReadFontSchemeHandler(), forURLScheme: ReaderFontManager.scheme)
        config.defaultWebpagePreferences.allowsContentJavaScript = false
        config.websiteDataStore = .nonPersistent()

        let userContent = config.userContentController
        #if os(iOS)
        let viewportScript = WKUserScript(
            source: """
            (function() {
              function ensureViewport() {
                var head = document.head || document.documentElement;
                if (!head) return;
                var meta = document.querySelector('meta[name="viewport"]');
                if (!meta) {
                  meta = document.createElement('meta');
                  meta.name = 'viewport';
                  head.insertBefore(meta, head.firstChild);
                }
                meta.content = 'width=device-width, initial-scale=1.0, maximum-scale=1.0, user-scalable=no';
              }
              ensureViewport();
              document.addEventListener('DOMContentLoaded', ensureViewport, { once: true });
            })();
            """,
            injectionTime: .atDocumentStart,
            forMainFrameOnly: true,
            in: .defaultClient
        )
        userContent.addUserScript(viewportScript)
        #endif
        let script = WKUserScript(source: Self.readerScript, injectionTime: .atDocumentEnd, forMainFrameOnly: true, in: .defaultClient)
        userContent.addUserScript(script)
        userContent.add(self, contentWorld: .defaultClient, name: "echoSelection")
        userContent.add(self, contentWorld: .defaultClient, name: "echoScroll")
        userContent.add(self, contentWorld: .defaultClient, name: "echoHighlightTap")
        userContent.add(self, contentWorld: .defaultClient, name: "echoToggleChrome")
        userContent.add(self, contentWorld: .defaultClient, name: "echoPageInfo")
        userContent.add(self, contentWorld: .defaultClient, name: "echoBoundary")
        userContent.add(self, contentWorld: .defaultClient, name: "echoToggleSpeech")
        userContent.add(self, contentWorld: .defaultClient, name: "echoContextImage")
        userContent.add(self, contentWorld: .defaultClient, name: "echoSaveImage")

        #if os(macOS)
        let webView = EchoReaderWKWebView(frame: .zero, configuration: config)
        webView.navigationDelegate = self
        webView.setValue(false, forKey: "drawsBackground")
        webView.selectionProvider = { [weak self] in self?.latestSelection ?? "" }
        webView.contextImageProvider = { [weak self] in self?.latestContextImage }
        webView.onContextAction = { [weak self] action in self?.onContextAction(action) }
        #else
        let webView = EchoReaderIOSWKWebView(frame: .zero, configuration: config)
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
        let prepared = ReaderFontManager.prepareWebFonts(forBookRoot: root)
        bridge.webFontsDir = prepared.fontsDir
        let accessRoot = prepared.accessRoot
        let rules = #"[{"trigger":{"url-filter":"^https?://"},"action":{"type":"block"}}]"#
        WKContentRuleListStore.default().compileContentRuleList(forIdentifier: "EchoReadLocalOnly", encodedContentRuleList: rules) { [weak self, weak view] rule, _ in
            Task { @MainActor in
                guard let self, let view, self.loadedURL == url else { return }
                if let rule {
                    view.configuration.userContentController.removeAllContentRuleLists()
                    view.configuration.userContentController.add(rule)
                }
                view.loadFileURL(url, allowingReadAccessTo: accessRoot)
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
        // 拦截书内目录页 / 跨章节 <a href="..."> 跳转：交由 BookReaderView 同步切换 chapterIndex，避免页码与顶栏错位
        if navigationAction.navigationType == .linkActivated {
            let currentPath = webView.url?.resolvingSymlinksInPath().standardizedFileURL.path
            if currentPath != targetPath {
                let relPath = String(targetPath.dropFirst(rootPath.count + 1))
                onContextAction(.navigateToResource(path: relPath, fragment: url.fragment))
                decisionHandler(.cancel)
                return
            }
        }
        decisionHandler(.allow)
    }

    public func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
        if message.name == "echoSelection" {
            if let dict = message.body as? [String: Any], let text = dict["text"] as? String {
                latestSelection = text
                var rect: CGRect? = nil
                if let r = dict["rect"] as? [String: Any],
                   let x = (r["x"] as? NSNumber)?.doubleValue,
                   let y = (r["y"] as? NSNumber)?.doubleValue,
                   let w = (r["w"] as? NSNumber)?.doubleValue,
                   let h = (r["h"] as? NSNumber)?.doubleValue,
                   w > 0 || h > 0 {
                    rect = CGRect(x: x, y: y, width: w, height: h)
                }
                onSelectionChanged(text, rect)
            } else if let text = message.body as? String {
                latestSelection = text
                onSelectionChanged(text, nil)
            }
        } else if message.name == "echoScroll", let ratio = message.body as? Double {
            onScrollRatioChanged(ratio)
        } else if message.name == "echoHighlightTap", let quote = message.body as? String {
            onContextAction(.tapHighlight(quote))
        } else if message.name == "echoToggleChrome" {
            onContextAction(.toggleChrome)
        } else if message.name == "echoPageInfo", let dict = message.body as? [String: Int],
                  let cur = dict["current"], let tot = dict["total"] {
            onContextAction(.pageInfo(current: cur, total: tot))
        } else if message.name == "echoBoundary", let forward = message.body as? Bool {
            onContextAction(.chapterBoundary(forward: forward))
        } else if message.name == "echoToggleSpeech" {
            onContextAction(.toggleSpeech)
        } else if message.name == "echoContextImage" {
            let src = (message.body as? String) ?? ""
            latestContextImage = src.isEmpty ? nil : src
        } else if message.name == "echoSaveImage", let src = message.body as? String, !src.isEmpty {
            onContextAction(.saveImage(src))
        }
    }

    private static let readerScript: String = #"""
(function() {
  if (window.__echoInstalled) return;
  window.__echoInstalled = true;

  var styleEl = document.createElement('style');
  styleEl.id = 'echo-reader-style';
  document.head && document.head.appendChild(styleEl);

  var currentCfg = { paginated: false, twoPage: false, pad: 48 };
  var currentPageIndex = 0;
  var totalPageCount = 1;
  var autoFollowSpoken = true;
  var manualScrollPauseUntil = 0;
  var programmaticScrollUntil = 0;
  var pendingRestoreRatio = null;
  var suppressScrollReportUntil = 0;
  var boundaryArmedDir = 0;
  var boundaryArmTimer = null;
  var boundaryHintTimer = null;

  function showBoundaryHint(msg) {
    var el = document.getElementById('echo-boundary-hint');
    if (!el) {
      el = document.createElement('div');
      el.id = 'echo-boundary-hint';
      el.style.cssText = 'position:fixed;left:50%;bottom:24px;transform:translateX(-50%);padding:8px 16px;border-radius:999px;background:rgba(28,28,30,0.82);color:#fff;font-size:13px;font-family:-apple-system,sans-serif;z-index:99999;pointer-events:none;white-space:nowrap;box-shadow:0 4px 14px rgba(0,0,0,0.22);transition:opacity 0.2s ease;';
      document.body && document.body.appendChild(el);
    }
    el.textContent = msg;
    el.style.opacity = '1';
    clearTimeout(boundaryHintTimer);
    boundaryHintTimer = setTimeout(function() {
      if (el) el.style.opacity = '0';
    }, 1800);
  }

  function triggerChapterBoundary(forward, force) {
    var dir = forward ? 1 : -1;
    if (force || boundaryArmedDir === dir) {
      boundaryArmedDir = 0;
      clearTimeout(boundaryArmTimer);
      var el = document.getElementById('echo-boundary-hint');
      if (el) el.style.opacity = '0';
      if (window.webkit && window.webkit.messageHandlers && window.webkit.messageHandlers.echoBoundary) {
        window.webkit.messageHandlers.echoBoundary.postMessage(forward);
      }
      return;
    }
    boundaryArmedDir = dir;
    clearTimeout(boundaryArmTimer);
    boundaryArmTimer = setTimeout(function() { boundaryArmedDir = 0; }, 2500);
    if (currentCfg.paginated) {
      showBoundaryHint(forward
        ? '\(L10n.t("已到本章末尾 · 再翻一次或用力左滑进入下一章", "End of chapter · Turn again or swipe left for next chapter"))'
        : '\(L10n.t("已到本章开头 · 再翻一次或用力右滑返回上一章", "Start of chapter · Turn again or swipe right for previous chapter"))');
    } else {
      showBoundaryHint(forward
        ? '\(L10n.t("已到本章末尾 · 再上拉或用力上滑进入下一章", "End of chapter · Scroll further for next chapter"))'
        : '\(L10n.t("已到本章开头 · 再下拉或用力下滑返回上一章", "Start of chapter · Scroll up for previous chapter"))');
    }
  }

  function pageWidth() {
    return Math.max(window.innerWidth, 320);
  }

  function recalcPages() {
    if (!currentCfg.paginated) {
      currentPageIndex = 0;
      totalPageCount = 1;
      return;
    }
    var pw = pageWidth();
    var sw = document.documentElement.scrollWidth || document.body.scrollWidth || pw;
    totalPageCount = Math.max(1, Math.round(sw / pw));
    currentPageIndex = Math.min(Math.max(Math.round(window.scrollX / pw), 0), totalPageCount - 1);
    reportPageInfo();
  }

  function reportPageInfo() {
    if (window.webkit && window.webkit.messageHandlers && window.webkit.messageHandlers.echoPageInfo) {
      window.webkit.messageHandlers.echoPageInfo.postMessage({
        current: currentPageIndex + 1,
        total: totalPageCount
      });
    }
    if (Date.now() < suppressScrollReportUntil || pendingRestoreRatio !== null) return;
    if (currentCfg.paginated && window.webkit && window.webkit.messageHandlers && window.webkit.messageHandlers.echoScroll) {
      var ratio = totalPageCount <= 1 ? 0 : currentPageIndex / (totalPageCount - 1);
      window.webkit.messageHandlers.echoScroll.postMessage(ratio);
    }
  }

  var activePageAnimId = 0;

  function animateScrollToX(targetX, smooth) {
    if (activePageAnimId) {
      cancelAnimationFrame(activePageAnimId);
      activePageAnimId = 0;
    }
    var startX = window.scrollX;
    var delta = targetX - startX;
    if (!smooth || Math.abs(delta) < 2) {
      window.scrollTo(targetX, 0);
      return;
    }
    var duration = Math.min(340, Math.max(200, Math.abs(delta) * 0.45));
    var startTime = performance.now();
    suppressScrollReportUntil = Date.now() + duration + 140;
    function step(now) {
      var t = Math.min(1, (now - startTime) / duration);
      // Cubic ease-out for silky paper-slide deceleration
      var eased = 1 - Math.pow(1 - t, 3);
      var nextX = t >= 1 ? targetX : Math.round(startX + delta * eased);
      window.scrollTo(nextX, 0);
      if (t < 1) {
        activePageAnimId = requestAnimationFrame(step);
      } else {
        activePageAnimId = 0;
        window.scrollTo(targetX, 0);
      }
    }
    activePageAnimId = requestAnimationFrame(step);
  }

  function goToPage(index, smooth, forceBoundary) {
    if (!activePageAnimId) recalcPages();
    if (index < 0) {
      triggerChapterBoundary(false, !!forceBoundary);
      return;
    }
    if (index >= totalPageCount) {
      triggerChapterBoundary(true, !!forceBoundary);
      return;
    }
    boundaryArmedDir = 0;
    currentPageIndex = index;
    var targetX = currentPageIndex * pageWidth();
    animateScrollToX(targetX, smooth);
    reportPageInfo();
  }

  window.__echoApplyStyle = function(cfg) {
    currentCfg = cfg;
    if (document.head) {
      var vpMeta = document.querySelector('meta[name="viewport"]');
      if (!vpMeta) {
        vpMeta = document.createElement('meta');
        vpMeta.name = 'viewport';
        document.head.insertBefore(vpMeta, document.head.firstChild);
      }
      if (vpMeta.content.indexOf('width=device-width') === -1) {
        vpMeta.content = 'width=device-width, initial-scale=1.0, maximum-scale=1.0, user-scalable=no';
      }
    }
    if (!styleEl.parentNode && document.head) document.head.appendChild(styleEl);

    var layoutCSS = '';
    var vw = pageWidth();
    var isPhoneWidth = vw < 560;
    var effectiveTwoPage = cfg.twoPage && !isPhoneWidth;
    if (cfg.paginated) {
      var maxPhonePad = Math.max(48, Math.floor(vw * 0.18));
      var maxTwoPagePad = Math.max(48, Math.min(110, Math.floor((vw - 360) / 4)));
      var pad = isPhoneWidth
        ? Math.min(Math.max(cfg.pad || 20, 10), maxPhonePad)
        : (effectiveTwoPage
          ? Math.min(Math.max(cfg.pad || 44, 16), maxTwoPagePad)
          : Math.min(Math.max(cfg.pad || 48, 16), 120));
      // Keep spread pitch exact: 2 * colW + 2 * gap === vw (so gap MUST equal pad * 2)
      var gap = pad * 2;
      var colW = effectiveTwoPage
        ? (vw - pad * 2 - gap) / 2
        : (vw - pad * 2);
      var topPad = isPhoneWidth ? 18 : 30;
      var linePx = Math.max(16, (cfg.size || 19) * (cfg.lh || 1.78));
      var usableH = Math.max(linePx * 3, window.innerHeight - topPad - (isPhoneWidth ? 20 : 28));
      var snappedH = Math.floor(usableH / linePx) * linePx + 1;
      var botPad = Math.max(12, window.innerHeight - topPad - snappedH);
      var rule = effectiveTwoPage ? 'column-rule: 1px solid rgba(128,128,128,0.16) !important;' : 'column-rule: none !important;';
      layoutCSS =
        'html { height: 100vh !important; overflow-y: hidden !important; overflow-x: hidden !important; }' +
        'body {' +
        '  height: 100vh !important;' +
        '  margin: 0 !important;' +
        '  padding: ' + topPad + 'px ' + pad + 'px ' + botPad + 'px ' + pad + 'px !important;' +
        '  max-width: none !important;' +
        '  column-width: ' + colW + 'px !important;' +
        '  column-gap: ' + gap + 'px !important;' +
        '  column-fill: auto !important;' +
        '  ' + rule +
        '  box-sizing: border-box !important;' +
        '}' +
        'img, figure, blockquote { break-inside: avoid; max-height: calc(100vh - 120px) !important; object-fit: contain; }';
    } else {
      var maxScrollPhonePad = Math.max(48, Math.floor(vw * 0.18));
      var scrollPad = isPhoneWidth
        ? Math.min(Math.max(cfg.pad || 20, 10), maxScrollPhonePad)
        : Math.min(Math.max(cfg.pad || 48, 16), 120);
      layoutCSS =
        'html { height: auto !important; overflow-y: auto !important; overflow-x: hidden !important; }' +
        'body {' +
        '  height: auto !important;' +
        '  margin: 0 auto !important;' +
        '  padding: ' + (isPhoneWidth ? '18px ' : '32px ') + scrollPad + 'px 96px ' + scrollPad + 'px !important;' +
        '  max-width: ' + (isPhoneWidth ? 'none' : '820px') + ' !important;' +
        '  column-count: 1 !important;' +
        '  column-width: auto !important;' +
        '  column-rule: none !important;' +
        '  box-sizing: border-box !important;' +
        '}';
    }

    if (cfg.fontFaceCSS) {
      var fontEl = document.getElementById('echo-font-faces');
      if (!fontEl) {
        fontEl = document.createElement('style');
        fontEl.id = 'echo-font-faces';
        (document.head || document.documentElement).appendChild(fontEl);
      }
      if (fontEl.textContent !== cfg.fontFaceCSS) {
        fontEl.textContent = cfg.fontFaceCSS;
      }
    }
    styleEl.textContent =
      'html, body {' +
      '  background-color: ' + cfg.bg + ' !important;' +
      '  color: ' + cfg.fg + ' !important;' +
      '  font-family: ' + cfg.font + ' !important;' +
      '  font-weight: ' + (cfg.weight || 400) + ' !important;' +
      '  font-size: ' + cfg.size + 'px !important;' +
      '  line-height: ' + cfg.lh + ' !important;' +
      '  letter-spacing: 0.025em;' +
      '  line-break: strict;' +
      '  -webkit-text-size-adjust: 100% !important;' +
      '  text-size-adjust: 100% !important;' +
      '  font-kerning: normal;' +
      (cfg.isEnglish
        ? '  font-variant-ligatures: common-ligatures; text-rendering: optimizeLegibility; -webkit-hyphens: auto; hyphens: auto;'
        : '  font-feature-settings: "palt" 1;') +
      '  -webkit-font-smoothing: antialiased;' +
      '  word-break: normal;' +
      '}' +
      layoutCSS +
      'p, div:not(#echo-note-tooltip):not(#echo-lightbox):not(#echo-boundary-hint), span:not(.echo-note-badge), li, blockquote, td, th {' +
      '  color: inherit !important;' +
      '  background-color: transparent !important;' +
      '  font-family: inherit !important;' +
      '  font-weight: inherit;' +
      '  font-size: inherit !important;' +
      '  line-height: inherit !important;' +
      '}' +
      'b, strong { font-weight: 600 !important; }' +
      'p { margin: 0 0 ' + (cfg.isEnglish ? Math.max(cfg.pSpacing || 0.65, 0.85) : (cfg.pSpacing || 0.65)) + 'em 0 !important; text-align: ' + (cfg.isEnglish ? 'left' : 'justify') + '; text-indent: ' + (cfg.indent || 0) + 'em !important; orphans: 1; widows: 1; }' +
      'h1, h2, h3, h4 { color: inherit !important; font-family: inherit !important; line-height: 1.35 !important; margin: 1.2em 0 0.6em !important; text-indent: 0 !important; }' +
      'h1 { font-size: 1.48em !important; font-weight: 600 !important; }' +
      'h2 { font-size: 1.28em !important; font-weight: 600 !important; }' +
      'h3 { font-size: 1.14em !important; font-weight: 500 !important; }' +
      'h4 { font-size: 1.05em !important; font-weight: 500 !important; }' +
      'img, svg { max-width: 100% !important; height: auto !important; display: block; margin: 16px auto; border-radius: 6px; cursor: zoom-in; }' +
      'a { color: ' + cfg.accent + ' !important; text-decoration: none; }' +
      '::selection { background: ' + (cfg.selected || (cfg.accent + '30')) + '; }' +
      'mark.echo-hl { border-radius: 3px; padding: 1px 0; color: inherit !important; cursor: pointer; transition: box-shadow 0.25s ease; }' +
      'mark.echo-jump-pulse { box-shadow: 0 0 0 4px ' + cfg.accent + '66 !important; border-radius: 4px; }' +
      'mark.echo-hl-underline { background: transparent !important; border-radius: 0 !important; padding: 0 0 2px 0 !important; border-bottom: 2px solid var(--echo-stroke, #3B7DD8) !important; }' +
      'mark.echo-hl-wavy { background-color: transparent !important; background-repeat: repeat-x !important; background-position: 0 100% !important; background-size: 12px 6px !important; border-radius: 0 !important; padding: 0 0 4px 0 !important; text-decoration: none !important; }' +
      'span.echo-note-badge { display: inline-flex !important; align-items: center; justify-content: center; width: 18px; height: 18px; margin-left: 4px; vertical-align: middle; position: relative; top: -3px; line-height: 0 !important; border-radius: 999px; color: var(--echo-badge, ' + cfg.accent + ') !important; background-color: ' + (cfg.selected || 'rgba(139,94,60,0.14)') + ' !important; cursor: pointer; user-select: none; -webkit-user-select: none; opacity: 0.92; transition: transform 0.15s ease, opacity 0.15s ease; }' +
      'span.echo-note-badge:hover { opacity: 1; transform: scale(1.16); }' +
      'span.echo-note-badge svg { width: 11px !important; height: 11px !important; display: block !important; margin: 0 !important; border-radius: 0 !important; cursor: pointer !important; max-width: none !important; }' +
      '#echo-note-tooltip { position: fixed; z-index: 2147483640; max-width: 280px; padding: 11px 15px 12px; border-radius: 18px; background-color: ' + (cfg.bubbleBg || cfg.fg) + ' !important; color: ' + (cfg.bubbleFg || cfg.bg) + ' !important; border: none; box-shadow: 0 8px 22px rgba(0,0,0,0.22); font-family: -apple-system, BlinkMacSystemFont, "PingFang SC", sans-serif !important; font-size: 13px !important; line-height: 1.55 !important; white-space: pre-wrap; word-break: break-word; pointer-events: none; opacity: 0; transition: opacity 0.14s ease; overflow: visible; }' +
      '#echo-note-tooltip::after { content: ""; position: absolute; left: var(--echo-tip-tail, 22px); width: 12px; height: 12px; background-color: ' + (cfg.bubbleBg || cfg.fg) + ' !important; transform: translateX(-50%) rotate(45deg); border-radius: 2px; }' +
      '#echo-note-tooltip.echo-tip-above::after { bottom: -5px; }' +
      '#echo-note-tooltip.echo-tip-below::after { top: -5px; }' +
      'mark.echo-tts { background: ' + (cfg.selected || (cfg.accent + '30')) + ' !important; border-bottom: 1.5px solid ' + cfg.accent + '; border-radius: 3px; color: inherit !important; }' +
      'body.echo-spotlight-active p, body.echo-spotlight-active li, body.echo-spotlight-active blockquote, body.echo-spotlight-active h1, body.echo-spotlight-active h2, body.echo-spotlight-active h3, body.echo-spotlight-active h4 { opacity: 0.26; transition: opacity 0.28s ease; }' +
      'body.echo-spotlight-active .echo-tts-host, body.echo-spotlight-active .echo-tts-host * { opacity: 1 !important; }' +
      '#echo-lightbox { position: fixed; inset: 0; background: rgba(0,0,0,0.88); z-index: 999999; display: flex; align-items: center; justify-content: center; padding: 24px; cursor: zoom-out; }' +
      '#echo-lightbox img { max-width: 96vw !important; max-height: 92vh !important; object-fit: contain; border-radius: 8px; box-shadow: 0 12px 48px rgba(0,0,0,0.5); transition: transform 0.15s ease; }';
    if (!window.__echoNormalizedIndent && document.body) {
      window.__echoNormalizedIndent = true;
      document.querySelectorAll('p').forEach(function(p) {
        var first = p.firstChild;
        if (first && first.nodeType === 3 && /^[\u3000]{2,}/.test(first.nodeValue || '')) {
          first.nodeValue = (first.nodeValue || '').replace(/^[\u3000]+/, '');
        }
      });
    }
    syncSpotlightClasses();
    setTimeout(function() {
      if (currentCfg && Math.abs(pageWidth() - vw) > 20) {
        window.__echoApplyStyle(currentCfg);
        return;
      }
      recalcPages();
    }, 50);
  };

  function unwrapMarks(cls) {
    if (cls === 'echo-hl') {
      document.querySelectorAll('span.echo-note-badge').forEach(function(b) { b.remove(); });
    }
    var nodes = document.querySelectorAll('mark.' + cls);
    nodes.forEach(function(m) {
      var parent = m.parentNode;
      if (!parent) return;
      while (m.firstChild) parent.insertBefore(m.firstChild, m);
      parent.removeChild(m);
      parent.normalize();
    });
  }

  function applyMarkStyle(mark, bgColor, style, strokeColor) {
    if (style === 'underline') {
      mark.classList.add('echo-hl-underline');
      mark.style.setProperty('--echo-stroke', strokeColor || '#3B7DD8');
    } else if (style === 'wavy') {
      var waveColor = strokeColor || '#D45D79';
      var waveSvg = '<svg xmlns="http://www.w3.org/2000/svg" width="12" height="6" viewBox="0 0 12 6"><path d="M0 3.5 Q 3 0.6 6 3.5 T 12 3.5" fill="none" stroke="' + waveColor + '" stroke-width="1.8" stroke-linecap="round"/></svg>';
      mark.classList.add('echo-hl-wavy');
      mark.style.setProperty('--echo-stroke', waveColor);
      mark.style.setProperty('background-image', 'url("data:image/svg+xml,' + encodeURIComponent(waveSvg) + '")', 'important');
    } else if (bgColor) {
      mark.style.backgroundColor = bgColor;
    }
  }

  function createNoteBadge(quote, note, strokeColor) {
    var badge = document.createElement('span');
    badge.className = 'echo-note-badge';
    badge.dataset.quote = quote;
    badge.dataset.note = note;
    badge.setAttribute('aria-label', note);
    if (strokeColor) badge.style.setProperty('--echo-badge', strokeColor);
    var svgNS = 'http://www.w3.org/2000/svg';
    var svg = document.createElementNS(svgNS, 'svg');
    svg.setAttribute('viewBox', '0 0 16 16');
    svg.setAttribute('fill', 'none');
    svg.setAttribute('stroke', 'currentColor');
    svg.setAttribute('stroke-width', '1.6');
    svg.setAttribute('stroke-linecap', 'round');
    svg.setAttribute('stroke-linejoin', 'round');
    var path = document.createElementNS(svgNS, 'path');
    path.setAttribute('d', 'M2.5 3.5h11a1 1 0 0 1 1 1v6.2a1 1 0 0 1-1 1H6.8L3.4 14v-2.3h-.9a1 1 0 0 1-1-1V4.5a1 1 0 0 1 1-1Z');
    svg.appendChild(path);
    badge.appendChild(svg);
    return badge;
  }

  function showNoteTooltip(targetEl, noteText) {
    if (!noteText) return;
    var tip = document.getElementById('echo-note-tooltip');
    if (!tip) {
      tip = document.createElement('div');
      tip.id = 'echo-note-tooltip';
      (document.documentElement || document.body).appendChild(tip);
    }
    tip.textContent = noteText;
    tip.style.opacity = '0';
    tip.style.display = 'block';
    var rect = targetEl.getBoundingClientRect();
    var tipRect = tip.getBoundingClientRect();
    var left = Math.min(Math.max(12, rect.left + rect.width / 2 - tipRect.width / 2), window.innerWidth - tipRect.width - 12);
    var top = rect.top - tipRect.height - 12;
    var place = 'above';
    if (top < 12) {
      top = rect.bottom + 12;
      place = 'below';
    }
    tip.classList.remove('echo-tip-above', 'echo-tip-below');
    tip.classList.add(place === 'above' ? 'echo-tip-above' : 'echo-tip-below');
    var tail = rect.left + rect.width / 2 - left;
    tail = Math.max(16, Math.min(tipRect.width - 16, tail));
    tip.style.setProperty('--echo-tip-tail', tail + 'px');
    tip.style.left = left + 'px';
    tip.style.top = top + 'px';
    tip.style.opacity = '1';
  }

  function hideNoteTooltip() {
    var tip = document.getElementById('echo-note-tooltip');
    if (tip) {
      tip.style.opacity = '0';
      tip.style.display = 'none';
    }
  }

  document.addEventListener('mouseover', function(e) {
    var t = e.target && e.target.closest ? e.target.closest('span.echo-note-badge, mark.echo-hl[data-note]') : null;
    if (t && t.dataset && t.dataset.note) {
      showNoteTooltip(t, t.dataset.note);
    }
  });
  document.addEventListener('mouseout', function(e) {
    var t = e.target && e.target.closest ? e.target.closest('span.echo-note-badge, mark.echo-hl[data-note]') : null;
    if (t) {
      var rel = e.relatedTarget && e.relatedTarget.closest ? e.relatedTarget.closest('span.echo-note-badge, mark.echo-hl[data-note]') : null;
      if (!rel || rel.dataset.quote !== t.dataset.quote) hideNoteTooltip();
    }
  });

  function highlightQuote(quote, cls, bgColor, style, strokeColor, note) {
    if (!quote || quote.length < 2 || !document.body) return null;
    var needle = quote.trim();
    if (!needle) return null;

    // Build flattened character map across all text nodes (skipping script/style and already-highlighted marks)
    var walker = document.createTreeWalker(document.body, NodeFilter.SHOW_TEXT, null);
    var entries = [];
    var normChars = [];
    var normMap = []; // index -> { node, offset }
    var node;
    while ((node = walker.nextNode())) {
      var val = node.nodeValue;
      if (!val || val.length === 0) continue;
      var parentEl = node.parentElement;
      var parentTag = parentEl ? parentEl.tagName : '';
      if (parentTag === 'SCRIPT' || parentTag === 'STYLE') continue;
      if (cls === 'echo-hl' && parentEl && parentEl.closest && parentEl.closest('mark.echo-hl, span.echo-note-badge')) continue;
      entries.push(node);
      for (var i = 0; i < val.length; i++) {
        var ch = val[i];
        if (!/\s/.test(ch)) {
          normChars.push(ch);
          normMap.push({ node: node, offset: i });
        }
      }
    }

    var normNeedle = needle.replace(/\s+/g, '');
    if (!normNeedle) return null;
    var haystack = normChars.join('');

    // Collect all match positions so headings and repeated short phrases always highlight
    var matchPositions = [];
    if (cls === 'echo-tts') {
      var cursor = window.__echoLastTtsNormPos || 0;
      var ttsIdx = haystack.indexOf(normNeedle, cursor);
      if (ttsIdx === -1 && cursor > 0) {
        ttsIdx = haystack.indexOf(normNeedle, 0);
      }
      if (ttsIdx !== -1) {
        matchPositions.push(ttsIdx);
        window.__echoLastTtsNormPos = ttsIdx + normNeedle.length;
      }
    } else {
      var searchFrom = 0;
      while (searchFrom <= haystack.length - normNeedle.length) {
        var idx = haystack.indexOf(normNeedle, searchFrom);
        if (idx === -1) break;
        matchPositions.push(idx);
        searchFrom = idx + normNeedle.length;
        if (matchPositions.length >= 12) break;
      }
    }
    if (matchPositions.length === 0) return null;

    // If too many matches for a very short word, prefer matches inside headings (h1-h6) or first match
    var selectedPositions = matchPositions;
    if (cls === 'echo-hl' && matchPositions.length > 6) {
      var headingMatches = matchPositions.filter(function(pos) {
        var el = normMap[pos] && normMap[pos].node && normMap[pos].node.parentElement;
        return el && el.closest && !!el.closest('h1,h2,h3,h4,h5,h6');
      });
      selectedPositions = headingMatches.length > 0 ? headingMatches : [matchPositions[0]];
    }

    var trimmedNote = (cls === 'echo-hl' && note) ? String(note).trim() : '';
    var overallFirstMark = null;

    // Process matches in reverse document order so earlier text node offsets stay valid
    for (var m = selectedPositions.length - 1; m >= 0; m--) {
      var matchIdx = selectedPositions[m];
      var startEntry = normMap[matchIdx];
      var endEntry = normMap[matchIdx + normNeedle.length - 1];
      if (!startEntry || !endEntry) continue;

      var slices = [];
      var started = false;
      for (var j = 0; j < entries.length; j++) {
        var n = entries[j];
        if (n === startEntry.node) started = true;
        if (!started) continue;
        var sOff = (n === startEntry.node) ? startEntry.offset : 0;
        var eOff = (n === endEntry.node) ? (endEntry.offset + 1) : n.nodeValue.length;
        if (eOff > sOff && n.nodeValue.slice(sOff, eOff).trim().length > 0) {
          slices.push({ node: n, start: sOff, end: eOff });
        }
        if (n === endEntry.node) break;
      }

      var firstMark = null;
      var lastMark = null;
      for (var k = slices.length - 1; k >= 0; k--) {
        var sl = slices[k];
        try {
          var range = document.createRange();
          range.setStart(sl.node, sl.start);
          range.setEnd(sl.node, sl.end);
          var mark = document.createElement('mark');
          mark.className = cls;
          mark.dataset.quote = needle;
          if (trimmedNote.length > 0) mark.dataset.note = trimmedNote;
          applyMarkStyle(mark, bgColor, style, strokeColor);
          range.surroundContents(mark);
          if (!lastMark) lastMark = mark;
          firstMark = mark;
        } catch (e) {}
      }

      if (cls === 'echo-hl' && lastMark && trimmedNote.length > 0) {
        var badge = createNoteBadge(needle, trimmedNote, strokeColor);
        if (lastMark.parentNode) {
          lastMark.parentNode.insertBefore(badge, lastMark.nextSibling);
        }
      }
      if (firstMark) overallFirstMark = firstMark;
    }
    return overallFirstMark;
  }

  window.__echoApplyHighlights = function(items) {
    unwrapMarks('echo-hl');
    if (!Array.isArray(items)) return;
    items.forEach(function(item) {
      highlightQuote(item.quote, 'echo-hl', item.color, item.style || 'marker', item.stroke || '', item.note || '');
    });
  };

  function syncSpotlightClasses() {
    if (!document.body) return;
    document.querySelectorAll('.echo-tts-host').forEach(function(el) {
      el.classList.remove('echo-tts-host');
    });
    var ttsMarks = document.querySelectorAll('mark.echo-tts');
    if (currentCfg.spotlight && ttsMarks.length > 0) {
      document.body.classList.add('echo-spotlight-active');
      ttsMarks.forEach(function(m) {
        var host = m.closest ? m.closest('p, li, blockquote, h1, h2, h3, h4, h5, h6') : null;
        if (host) host.classList.add('echo-tts-host');
      });
    } else {
      document.body.classList.remove('echo-spotlight-active');
    }
  }

  var crossPageTurnedForSentence = false;

  function ensureSpokenMarkVisible(force) {
    var marks = document.querySelectorAll('mark.echo-tts');
    if (!marks || marks.length === 0) return;
    if (!force && (!autoFollowSpoken || Date.now() < manualScrollPauseUntil)) return;
    autoFollowSpoken = true;
    programmaticScrollUntil = Date.now() + 650;
    if (currentCfg.paginated) {
      if (!activePageAnimId) recalcPages();
      var pw = pageWidth();
      var firstMark = marks[0];
      var rects = firstMark.getClientRects();
      var rect = (rects && rects.length > 0) ? rects[0] : firstMark.getBoundingClientRect();
      var absLeft = rect.left + window.scrollX;
      var targetPage = Math.min(Math.max(Math.floor((absLeft + 4) / pw), 0), Math.max(totalPageCount - 1, 0));
      var expectedX = targetPage * pw;
      if (targetPage !== currentPageIndex || Math.abs(window.scrollX - expectedX) > 4) {
        goToPage(targetPage, true);
      }
    } else {
      var minTop = Infinity, maxBottom = -Infinity;
      for (var i = 0; i < marks.length; i++) {
        var r = marks[i].getBoundingClientRect();
        if (r.height > 0) {
          if (r.top < minTop) minTop = r.top;
          if (r.bottom > maxBottom) maxBottom = r.bottom;
        }
      }
      if (!isFinite(minTop)) return;
      var topMargin = 72;
      var bottomMargin = Math.max(110, Math.round(window.innerHeight * 0.18));
      if (force || minTop < topMargin || maxBottom > window.innerHeight - bottomMargin) {
        marks[0].scrollIntoView({ behavior: 'smooth', block: 'center' });
      }
    }
  }

  window.__echoHighlightSpoken = function(sentence) {
    unwrapMarks('echo-tts');
    crossPageTurnedForSentence = false;
    if (!sentence) {
      autoFollowSpoken = true;
      manualScrollPauseUntil = 0;
      syncSpotlightClasses();
      return;
    }
    var mark = highlightQuote(sentence, 'echo-tts', null);
    if (!mark && sentence.length > 12) {
      mark = highlightQuote(sentence.slice(0, 12), 'echo-tts', null);
    }
    syncSpotlightClasses();
    if (!mark) return;
    // If user paused follow briefly by scrolling, auto-resume once idle for 2.5s.
    if (!autoFollowSpoken && Date.now() >= manualScrollPauseUntil) {
      autoFollowSpoken = true;
    }
    ensureSpokenMarkVisible(false);
  };

  window.__echoUpdateSpokenProgress = function(progress) {
    if (!currentCfg.paginated || !autoFollowSpoken || activePageAnimId || crossPageTurnedForSentence) return;
    var marks = document.querySelectorAll('mark.echo-tts');
    if (!marks || marks.length === 0) return;
    var pw = pageWidth();
    var scrollXNow = window.scrollX;
    var pageWidths = {};
    var minPage = 999999;
    var maxPage = -1;
    var totalW = 0;
    for (var i = 0; i < marks.length; i++) {
      var rects = marks[i].getClientRects();
      for (var j = 0; j < rects.length; j++) {
        var r = rects[j];
        if (r.width < 1 || r.height < 1) continue;
        var p = Math.min(Math.max(Math.floor((r.left + scrollXNow + 4) / pw), 0), Math.max(totalPageCount - 1, 0));
        pageWidths[p] = (pageWidths[p] || 0) + r.width;
        totalW += r.width;
        if (p < minPage) minPage = p;
        if (p > maxPage) maxPage = p;
      }
    }
    if (maxPage > minPage && totalW > 0 && currentPageIndex === minPage) {
      var firstFraction = (pageWidths[minPage] || 0) / totalW;
      var threshold = Math.min(Math.max(firstFraction, 0.15), 0.90);
      if (progress >= threshold) {
        crossPageTurnedForSentence = true;
        goToPage(maxPage, true);
      }
    }
  };

  window.__echoJumpToQuote = function(quote) {
    if (!quote) return;
    function focusTarget() {
      var marks = Array.prototype.slice.call(document.querySelectorAll('mark.echo-hl'));
      var normTarget = quote.replace(/\s+/g, '');
      var targetEl = null;
      for (var i = 0; i < marks.length; i++) {
        var dq = (marks[i].dataset.quote || marks[i].getAttribute('data-echo-quote') || marks[i].textContent || '').replace(/\s+/g, '');
        if (dq === normTarget || (normTarget.length >= 4 && dq.indexOf(normTarget) !== -1) || (dq.length >= 4 && normTarget.indexOf(dq) !== -1)) {
          targetEl = marks[i];
          break;
        }
      }
      if (!targetEl && normTarget.length >= 2) {
        var snippet = normTarget.slice(0, Math.min(normTarget.length, 16));
        var walker = document.createTreeWalker(document.body, NodeFilter.SHOW_TEXT, null);
        var node;
        while ((node = walker.nextNode())) {
          if (node.nodeValue && node.nodeValue.replace(/\s+/g, '').indexOf(snippet) !== -1) {
            targetEl = node.parentElement;
            break;
          }
        }
      }
      if (!targetEl) return;
      recalcPages();
      if (currentCfg.paginated) {
        var vw = pageWidth();
        var rect = targetEl.getBoundingClientRect();
        var absLeft = rect.left + window.scrollX;
        var targetPage = Math.max(0, Math.min(totalPageCount - 1, Math.floor(absLeft / vw)));
        goToPage(targetPage, false);
      } else {
        targetEl.scrollIntoView({ behavior: 'smooth', block: 'center' });
      }
      if (targetEl.classList && targetEl.classList.contains('echo-hl')) {
        targetEl.classList.add('echo-jump-pulse');
        setTimeout(function() { targetEl.classList.remove('echo-jump-pulse'); }, 1400);
      }
    }
    setTimeout(focusTarget, 80);
    setTimeout(focusTarget, 260);
  };

  window.__echoJumpToSpoken = function() {
    autoFollowSpoken = true;
    var mark = document.querySelector('mark.echo-tts');
    if (!mark) return;
    programmaticScrollUntil = Date.now() + 600;
    if (currentCfg.paginated) {
      if (!activePageAnimId) recalcPages();
      var pw = pageWidth();
      var rects = mark.getClientRects();
      var rect = (rects && rects.length > 0) ? rects[0] : mark.getBoundingClientRect();
      var absLeft = rect.left + window.scrollX;
      var targetPage = Math.min(Math.max(Math.floor((absLeft + 4) / pw), 0), Math.max(totalPageCount - 1, 0));
      goToPage(targetPage, true);
    } else {
      mark.scrollIntoView({ behavior: 'smooth', block: 'center' });
    }
  };

  window.__echoScrollPage = function(dir) {
    autoFollowSpoken = false;
    if (currentCfg.paginated) {
      goToPage(currentPageIndex + (dir > 0 ? 1 : -1), true);
      return;
    }
    var step = Math.max(window.innerHeight * 0.85, 200);
    window.scrollBy({ top: dir * step, behavior: 'smooth' });
  };

  function applyScrollRatioNow(ratio) {
    if (currentCfg.paginated) {
      recalcPages();
      var idx = Math.min(Math.max(Math.round(ratio * Math.max(totalPageCount - 1, 0)), 0), Math.max(totalPageCount - 1, 0));
      currentPageIndex = idx;
      window.scrollTo({ left: currentPageIndex * pageWidth(), top: 0, behavior: 'auto' });
      if (window.webkit && window.webkit.messageHandlers && window.webkit.messageHandlers.echoPageInfo) {
        window.webkit.messageHandlers.echoPageInfo.postMessage({ current: currentPageIndex + 1, total: totalPageCount });
      }
      return;
    }
    var maxScroll = Math.max(document.documentElement.scrollHeight - window.innerHeight, 1);
    window.scrollTo(0, ratio * maxScroll);
  }

  window.__echoSetScrollRatio = function(ratio) {
    var clamped = Math.min(Math.max(Number(ratio) || 0, 0), 1);
    pendingRestoreRatio = clamped;
    suppressScrollReportUntil = Date.now() + 450;
    applyScrollRatioNow(clamped);
    requestAnimationFrame(function() {
      if (pendingRestoreRatio !== null) applyScrollRatioNow(pendingRestoreRatio);
    });
    setTimeout(function() {
      if (pendingRestoreRatio !== null) applyScrollRatioNow(pendingRestoreRatio);
    }, 100);
    setTimeout(function() {
      if (pendingRestoreRatio !== null) {
        applyScrollRatioNow(pendingRestoreRatio);
        pendingRestoreRatio = null;
      }
    }, 260);
    if (document.fonts && document.fonts.ready) {
      document.fonts.ready.then(function() {
        if (Date.now() < suppressScrollReportUntil + 600) {
          applyScrollRatioNow(clamped);
        }
      });
    }
  };

  var lastResizeW = window.innerWidth;
  var lastResizeH = window.innerHeight;
  window.addEventListener('resize', function() {
    var w = window.innerWidth;
    var h = window.innerHeight;
    if (Math.abs(w - lastResizeW) < 2 && Math.abs(h - lastResizeH) < 2) return;
    lastResizeW = w;
    lastResizeH = h;
    if (currentCfg.paginated) {
      var prevRatio = totalPageCount <= 1 ? 0 : currentPageIndex / (totalPageCount - 1);
      window.__echoApplyStyle(currentCfg);
      setTimeout(function() {
        recalcPages();
        var idx = Math.round(prevRatio * Math.max(totalPageCount - 1, 0));
        goToPage(idx, false);
      }, 60);
    }
  });

  var wheelLock = false;
  var scrollBoundaryOverscroll = 0;
  var scrollBoundaryResetTimer = null;
  window.addEventListener('wheel', function(e) {
    if (document.getElementById('echo-lightbox')) return;
    if (Math.abs(e.deltaX) > 6 || Math.abs(e.deltaY) > 6) {
      autoFollowSpoken = false;
      manualScrollPauseUntil = Date.now() + 2500;
    }
    if (currentCfg.paginated) {
      e.preventDefault();
      if (wheelLock) return;
      var delta = Math.abs(e.deltaX) > Math.abs(e.deltaY) ? e.deltaX : e.deltaY;
      if (Math.abs(delta) < 12) return;
      wheelLock = true;
      goToPage(currentPageIndex + (delta > 0 ? 1 : -1), true, Math.abs(delta) > 85);
      setTimeout(function() { wheelLock = false; }, 320);
      return;
    }
    var maxY = Math.max(document.documentElement.scrollHeight - window.innerHeight, 0);
    var atBottom = window.scrollY >= maxY - 6;
    var atTop = window.scrollY <= 6;
    if ((atBottom && e.deltaY > 14) || (atTop && e.deltaY < -14)) {
      var forward = e.deltaY > 0;
      scrollBoundaryOverscroll += Math.abs(e.deltaY);
      clearTimeout(scrollBoundaryResetTimer);
      scrollBoundaryResetTimer = setTimeout(function() { scrollBoundaryOverscroll = 0; }, 500);
      if (!wheelLock) {
        wheelLock = true;
        triggerChapterBoundary(forward, scrollBoundaryOverscroll > 180);
        if (scrollBoundaryOverscroll > 180) scrollBoundaryOverscroll = 0;
        setTimeout(function() { wheelLock = false; }, 380);
      }
    }
  }, { passive: false });

  var touchStartX = 0;
  var touchStartY = 0;
  var touchStartAtTop = false;
  var touchStartAtBottom = false;
  var touchSwipeHandled = false;

  document.addEventListener('touchstart', function(e) {
    if (document.getElementById('echo-lightbox') || e.touches.length !== 1) return;
    var t = e.touches[0];
    touchStartX = t.clientX;
    touchStartY = t.clientY;
    touchSwipeHandled = false;
    var maxY = Math.max(document.documentElement.scrollHeight - window.innerHeight, 0);
    touchStartAtTop = window.scrollY <= 14;
    touchStartAtBottom = window.scrollY >= maxY - 14;
  }, { passive: true });

  document.addEventListener('touchmove', function(e) {
    if (!currentCfg.paginated || document.getElementById('echo-lightbox') || e.touches.length !== 1) return;
    var t = e.touches[0];
    var dx = t.clientX - touchStartX;
    var dy = t.clientY - touchStartY;
    if (Math.abs(dx) > Math.abs(dy) && Math.abs(dx) > 12) {
      e.preventDefault();
    }
  }, { passive: false });

  document.addEventListener('touchend', function(e) {
    if (document.getElementById('echo-lightbox') || e.changedTouches.length !== 1) return;
    var sel = (window.getSelection() || '').toString().trim();
    if (sel.length > 0) return;
    var t = e.changedTouches[0];
    var dx = t.clientX - touchStartX;
    var dy = t.clientY - touchStartY;

    if (currentCfg.paginated) {
      if (Math.abs(dx) > 36 && Math.abs(dx) > Math.abs(dy) * 1.15) {
        autoFollowSpoken = false;
        touchSwipeHandled = true;
        var forward = dx < 0;
        var strongSwipe = Math.abs(dx) > 110;
        goToPage(currentPageIndex + (forward ? 1 : -1), true, strongSwipe);
      }
    } else {
      if (Math.abs(dy) > 20) {
        autoFollowSpoken = false;
        manualScrollPauseUntil = Date.now() + 2500;
      }
      if (touchStartAtBottom && dy < -45 && Math.abs(dy) > Math.abs(dx) * 1.2) {
        triggerChapterBoundary(true, Math.abs(dy) > 105);
      } else if (touchStartAtTop && dy > 45 && Math.abs(dy) > Math.abs(dx) * 1.2) {
        triggerChapterBoundary(false, Math.abs(dy) > 105);
      }
    }
  }, { passive: true });

  function postSelectionNow() {
    var sel = window.getSelection();
    var text = (sel ? sel.toString() : '').trim();
    var rect = null;
    if (text.length > 0 && sel && sel.rangeCount > 0) {
      try {
        var r = sel.getRangeAt(0).getBoundingClientRect();
        if (r && (r.width > 0 || r.height > 0)) {
          rect = { x: r.left, y: r.top, w: r.width, h: r.height };
        }
      } catch (e) {}
    }
    if (window.webkit && window.webkit.messageHandlers && window.webkit.messageHandlers.echoSelection) {
      window.webkit.messageHandlers.echoSelection.postMessage({ text: text, rect: rect });
    }
  }

  var selTimer = null;
  document.addEventListener('selectionchange', function() {
    clearTimeout(selTimer);
    selTimer = setTimeout(postSelectionNow, 80);
  });
  document.addEventListener('mouseup', postSelectionNow);
  document.addEventListener('contextmenu', function(e) {
    postSelectionNow();
    var imgSrc = extractClickedImageSrc(e.target) || '';
    if (window.webkit && window.webkit.messageHandlers && window.webkit.messageHandlers.echoContextImage) {
      window.webkit.messageHandlers.echoContextImage.postMessage(imgSrc);
    }
  });

  function openLightbox(src) {
    if (!src) return;
    var existing = document.getElementById('echo-lightbox');
    if (existing) existing.remove();
    var overlay = document.createElement('div');
    overlay.id = 'echo-lightbox';
    overlay.style.cssText = 'position:fixed;inset:0;width:100vw;height:100vh;background:rgba(0,0,0,0.92);z-index:2147483647;display:flex;align-items:center;justify-content:center;padding:24px;box-sizing:border-box;cursor:zoom-out;';
    var img = document.createElement('img');
    img.src = src;
    img.style.cssText = 'max-width:94vw;max-height:86vh;width:auto;height:auto;object-fit:contain;border-radius:8px;box-shadow:0 12px 48px rgba(0,0,0,0.55);transition:transform 0.15s ease;margin:0;display:block;';
    var scale = 1;
    overlay.appendChild(img);

    var saveBtn = document.createElement('button');
    saveBtn.textContent = '⬇ 保存图片 / Save';
    saveBtn.style.cssText = 'position:fixed;bottom:28px;right:28px;padding:9px 16px;border-radius:999px;border:1px solid rgba(255,255,255,0.28);background:rgba(30,30,34,0.85);color:#fff;font-size:13px;font-weight:600;font-family:-apple-system,sans-serif;cursor:pointer;z-index:2147483647;backdrop-filter:blur(8px);';
    saveBtn.addEventListener('click', function(e) {
      e.preventDefault();
      e.stopPropagation();
      if (window.webkit && window.webkit.messageHandlers && window.webkit.messageHandlers.echoSaveImage) {
        window.webkit.messageHandlers.echoSaveImage.postMessage(src);
      }
    });
    overlay.appendChild(saveBtn);

    overlay.addEventListener('wheel', function(e) {
      e.preventDefault();
      scale = Math.min(4, Math.max(0.5, scale + (e.deltaY < 0 ? 0.15 : -0.15)));
      img.style.transform = 'scale(' + scale + ')';
    }, { passive: false });
    overlay.addEventListener('click', function(e) {
      e.preventDefault();
      e.stopPropagation();
      overlay.remove();
    });
    (document.documentElement || document.body).appendChild(overlay);
  }
  window.__echoOpenLightbox = openLightbox;

  function extractClickedImageSrc(target) {
    if (!target) return null;
    var imgEl = target.closest ? target.closest('img') : (target.tagName && target.tagName.toUpperCase() === 'IMG' ? target : null);
    if (imgEl && (imgEl.currentSrc || imgEl.src)) {
      return imgEl.currentSrc || imgEl.src;
    }
    var svgImg = target.closest ? target.closest('image') : null;
    if (!svgImg && target.closest) {
      var svg = target.closest('svg');
      if (svg) svgImg = svg.querySelector('image');
    }
    if (svgImg) {
      var href = (svgImg.href && svgImg.href.baseVal) || svgImg.getAttribute('href') || svgImg.getAttribute('xlink:href');
      if (href) {
        try { return new URL(href, document.baseURI).href; } catch (_) { return href; }
      }
    }
    return null;
  }

  document.addEventListener('keydown', function(e) {
    if (e.key === 'Escape') {
      var lb = document.getElementById('echo-lightbox');
      if (lb) lb.remove();
      return;
    }
    var tag = e.target && e.target.tagName ? e.target.tagName : '';
    if (tag === 'INPUT' || tag === 'TEXTAREA' || (e.target && e.target.isContentEditable)) return;
    if (e.key === ' ' && !e.metaKey && !e.ctrlKey && !e.altKey && !document.getElementById('echo-lightbox')) {
      e.preventDefault();
      if (window.webkit && window.webkit.messageHandlers && window.webkit.messageHandlers.echoToggleSpeech) {
        window.webkit.messageHandlers.echoToggleSpeech.postMessage(true);
      }
      return;
    }
    if (currentCfg.paginated && !document.getElementById('echo-lightbox')) {
      if (e.key === 'ArrowRight' || e.key === 'PageDown') {
        e.preventDefault();
        goToPage(currentPageIndex + 1, true);
      } else if (e.key === 'ArrowLeft' || e.key === 'PageUp') {
        e.preventDefault();
        goToPage(currentPageIndex - 1, true);
      }
    }
  });

  var hadSelectionBeforePointer = false;
  var touchTapStartX = 0, touchTapStartY = 0, touchDidMove = false, lastUserScrollAt = 0;
  document.addEventListener('mousedown', function() {
    var sel = (window.getSelection() || '').toString().trim();
    hadSelectionBeforePointer = sel.length > 0;
  }, true);
  document.addEventListener('touchstart', function(e) {
    var sel = (window.getSelection() || '').toString().trim();
    hadSelectionBeforePointer = sel.length > 0;
    touchDidMove = false;
    if (e.touches && e.touches.length === 1) {
      touchTapStartX = e.touches[0].clientX;
      touchTapStartY = e.touches[0].clientY;
    } else {
      touchDidMove = true;
    }
  }, { capture: true, passive: true });
  document.addEventListener('touchmove', function(e) {
    if (!e.touches || e.touches.length !== 1) { touchDidMove = true; return; }
    var dx = Math.abs(e.touches[0].clientX - touchTapStartX);
    var dy = Math.abs(e.touches[0].clientY - touchTapStartY);
    if (dx > 8 || dy > 8) { touchDidMove = true; }
  }, { capture: true, passive: true });

  document.addEventListener('click', function(e) {
    if (touchSwipeHandled) { touchSwipeHandled = false; return; }
    if (touchDidMove) { touchDidMove = false; return; }
    if (Date.now() - lastUserScrollAt < 350) return;
    if (document.getElementById('echo-lightbox')) return;
    if (hadSelectionBeforePointer) {
      hadSelectionBeforePointer = false;
      postSelectionNow();
      return;
    }
    var sel = (window.getSelection() || '').toString().trim();
    if (sel.length > 0) return;
    var target = e.target;
    var clickedImgSrc = extractClickedImageSrc(target);
    if (clickedImgSrc) {
      e.preventDefault();
      e.stopPropagation();
      openLightbox(clickedImgSrc);
      return;
    }
    var hl = target && target.closest ? target.closest('mark.echo-hl, span.echo-note-badge') : null;
    if (hl && hl.dataset && hl.dataset.quote) {
      e.preventDefault();
      e.stopPropagation();
      hideNoteTooltip();
      if (window.webkit && window.webkit.messageHandlers && window.webkit.messageHandlers.echoHighlightTap) {
        window.webkit.messageHandlers.echoHighlightTap.postMessage(hl.dataset.quote);
      }
      return;
    }
    if (target && target.closest && target.closest('a, button, input, textarea')) return;
    if (currentCfg.paginated) {
      var w = pageWidth();
      var edgeZone = w >= 760 ? Math.min(w * 0.08, 68) : Math.min(w * 0.14, 56);
      if (e.clientX < edgeZone) {
        autoFollowSpoken = false;
        goToPage(currentPageIndex - 1, true);
        return;
      }
      if (e.clientX > w - edgeZone) {
        autoFollowSpoken = false;
        goToPage(currentPageIndex + 1, true);
        return;
      }
    }
    if (window.webkit && window.webkit.messageHandlers && window.webkit.messageHandlers.echoToggleChrome) {
      window.webkit.messageHandlers.echoToggleChrome.postMessage(true);
    }
  });

  var resizeFollowTimer = null;
  window.addEventListener('resize', function() {
    clearTimeout(resizeFollowTimer);
    resizeFollowTimer = setTimeout(function() {
      ensureSpokenMarkVisible(false);
      if ((window.getSelection() || '').toString().trim().length > 0) {
        postSelectionNow();
      }
    }, 140);
  });

  var scrollTimer = null;
  window.addEventListener('scroll', function() {
    lastUserScrollAt = Date.now();
    if ((window.getSelection() || '').toString().trim().length > 0) {
      postSelectionNow();
    }
    if (Date.now() < suppressScrollReportUntil || pendingRestoreRatio !== null) return;
    clearTimeout(scrollTimer);
    scrollTimer = setTimeout(function() {
      if (Date.now() < suppressScrollReportUntil || pendingRestoreRatio !== null) return;
      if (currentCfg.paginated) return;
      var maxScroll = Math.max(document.documentElement.scrollHeight - window.innerHeight, 1);
      var ratio = Math.min(Math.max(window.scrollY / maxScroll, 0), 1);
      if (window.webkit && window.webkit.messageHandlers && window.webkit.messageHandlers.echoScroll) {
        window.webkit.messageHandlers.echoScroll.postMessage(ratio);
      }
    }, 180);
  }, { passive: true });
})();
"""#
}
