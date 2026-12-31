import SwiftUI

public enum ReaderTheme: String, CaseIterable, Identifiable, Sendable {
    case fog    // 雾灰
    case malt   // 麦芽
    case olive  // 橄榄
    case slate  // 灰蓝
    case dark   // 松烟（夜读）

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .fog:   return L10n.t("雾灰", "Fog")
        case .malt:  return L10n.t("麦芽", "Malt")
        case .olive: return L10n.t("橄榄", "Olive")
        case .slate: return L10n.t("灰蓝", "Slate")
        case .dark:  return L10n.t("松烟", "Charcoal")
        }
    }

    /// --paper: main reading canvas
    public var backgroundHex: String {
        switch self {
        case .fog:   return "#EAE6E2"
        case .malt:  return "#F2E9D2"
        case .olive: return "#E6ECE2"
        case .slate: return "#F5F6F7"
        case .dark:  return "#232220"
        }
    }

    /// --ink: primary text ink
    public var textHex: String {
        switch self {
        case .fog:   return "#313735"
        case .malt:  return "#5D4433"
        case .olive: return "#2E382C"
        case .slate: return "#2F2F2F"
        case .dark:  return "#D5CFC5"
        }
    }

    /// --accent: Morandi accent for progress bar and links
    public var accentHex: String {
        switch self {
        case .fog:   return "#7A8E93"
        case .malt:  return "#AA8963"
        case .olive: return "#6B7E5C"
        case .slate: return "#4A6C8C"
        case .dark:  return "#B39A82"
        }
    }

    /// --side: sidebar & docked chrome surface
    public var sideHex: String {
        switch self {
        case .fog:   return "#D1C6BF"
        case .malt:  return "#E0D4BD"
        case .olive: return "#D3DDD0"
        case .slate: return "#E5E5E5"
        case .dark:  return "#1B1A18"
        }
    }

    /// --selected: active state & spoken sentence highlight
    public var selectedHex: String {
        switch self {
        case .fog:   return "#BAC0BD"
        case .malt:  return "#E3CB99"
        case .olive: return "#C3D0BD"
        case .slate: return "#C4D3E0"
        case .dark:  return "#35312C"
        }
    }

    /// --popup: floating panels & cards
    public var popupHex: String {
        switch self {
        case .fog:   return "#CFD3D0"
        case .malt:  return "#E9D6AD"
        case .olive: return "#DCE5D7"
        case .slate: return "#DCE5ED"
        case .dark:  return "#2E2B27"
        }
    }

    /// --detail: high-contrast play button & active indicator
    public var detailHex: String {
        switch self {
        case .malt:  return "#934E2C"
        case .olive: return "#4D6140"
        case .dark:  return "#B39A82"
        default:     return textHex
        }
    }

    public var accent: Color { Color(hex: accentHex) }
    public var backgroundColor: Color { Color(hex: backgroundHex) }
    public var textColor: Color { Color(hex: textHex) }
    public var sideColor: Color { Color(hex: sideHex) }
    public var selectedColor: Color { Color(hex: selectedHex) }
    public var popupColor: Color { Color(hex: popupHex) }
    public var detailColor: Color { Color(hex: detailHex) }
    public var isDark: Bool { self == .dark }

    static func restored(from value: String?) -> ReaderTheme {
        switch value {
        case "black", "gray", "dark": return .dark
        case "green", "pine", "olive": return .olive
        case "brown", "oat", "warm", "malt": return .malt
        case "white", "mist", "fog": return .fog
        case "slate": return .slate
        default: return .malt
        }
    }
}

public enum ReaderFontFamily: String, CaseIterable, Identifiable, Sendable {
    case wenkai
    case songti
    case pingfang
    case kaiti

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .wenkai:   return L10n.t("霞鹜文楷", "New York")
        case .songti:   return L10n.t("书卷宋体", "Palatino")
        case .pingfang: return L10n.t("Inter 现代", "Inter")
        case .kaiti:    return L10n.t("清秀楷体", "Baskerville")
        }
    }

    public var subtitle: String {
        switch self {
        case .wenkai:   return L10n.t("温润书卷", "Literary Serif")
        case .songti:   return L10n.t("精装印刷", "Classic Print")
        case .pingfang: return L10n.t("清爽混排", "Clean Sans")
        case .kaiti:    return L10n.t("传统手书", "Editorial")
        }
    }

    public var cssFamily: String {
        if L10n.isEnglish {
            switch self {
            case .wenkai:   return "ui-serif, 'New York', 'Iowan Old Style', Georgia, serif"
            case .songti:   return "'Palatino', 'Palatino Linotype', 'Book Antiqua', Georgia, serif"
            case .pingfang: return "'Inter', -apple-system, BlinkMacSystemFont, 'SF Pro Text', sans-serif"
            case .kaiti:    return "'Baskerville', 'Hoefler Text', 'Iowan Old Style', Georgia, serif"
            }
        }
        switch self {
        case .wenkai:   return "'LXGW WenKai Lite', 'FandolKai', 'Kaiti SC', 'STKaiti', 'Songti SC', serif"
        case .songti:
            #if os(iOS)
            return "'FandolSong', 'Songti SC', 'STSong', 'Hiragino Mincho ProN', 'HiraMinProN-W3', serif"
            #else
            return "'Songti SC', 'FandolSong', 'STSong', 'Hiragino Mincho ProN', 'HiraMinProN-W3', Georgia, serif"
            #endif
        case .pingfang: return "'Inter', 'PingFang SC', 'Hiragino Sans GB', -apple-system, BlinkMacSystemFont, sans-serif"
        case .kaiti:
            #if os(iOS)
            return "'FandolKai', 'Kaiti SC', 'STKaiti', 'LXGW WenKai Lite', 'Hiragino Mincho ProN', serif"
            #else
            return "'Kaiti SC', 'STKaiti', 'FandolKai', 'LXGW WenKai Lite', 'Hiragino Mincho ProN', serif"
            #endif
        }
    }

    public func previewFontName(weight: ReaderFontWeight) -> String? {
        if L10n.isEnglish {
            switch self {
            case .wenkai:   return "Georgia"
            case .songti:   return "Palatino-Roman"
            case .pingfang: return weight == .light ? "HelveticaNeue-Light" : "HelveticaNeue"
            case .kaiti:    return "Baskerville"
            }
        }
        ReaderFontManager.registerBundledFontsIfNeeded()
        switch self {
        case .wenkai:
            return ReaderFontManager.resolveFirstAvailableFont(["LXGWWenKaiLite-Regular", "LXGW WenKai Lite"]) ?? "LXGWWenKaiLite-Regular"
        case .songti:
            #if os(iOS)
            let cands = ["FandolSong-Regular", "STSongti-SC-Regular", "STSongti-SC-Light", "HiraMinProN-W3"]
            #else
            let cands = weight == .light
                ? ["STSongti-SC-Light", "STSongti-SC-Regular", "FandolSong-Regular", "Songti SC", "HiraMinProN-W3"]
                : ["STSongti-SC-Regular", "STSongti-SC-Bold", "FandolSong-Regular", "Songti SC", "HiraMinProN-W6", "HiraMinProN-W3"]
            #endif
            return ReaderFontManager.resolveFirstAvailableFont(cands) ?? "FandolSong-Regular"
        case .pingfang:
            return weight == .light ? "PingFangSC-Light" : "PingFangSC-Regular"
        case .kaiti:
            #if os(iOS)
            return ReaderFontManager.resolveFirstAvailableFont(["FandolKai-Regular", "STKaitiSC-Regular", "Kaiti SC", "STKaiti"]) ?? "FandolKai-Regular"
            #else
            return ReaderFontManager.resolveFirstAvailableFont(["STKaitiSC-Regular", "FandolKai-Regular", "Kaiti SC", "STKaiti"]) ?? "FandolKai-Regular"
            #endif
        }
    }

    public var previewSample: String {
        switch self {
        case .pingfang: return L10n.t("Aa 阅声", "Aa 123")
        default:        return L10n.t("阅声", "Aa")
        }
    }

    static func restored(from raw: String?) -> ReaderFontFamily {
        switch raw {
        case "wenkai": return .wenkai
        case "songti", "fangsong": return .songti
        case "pingfang", "yuanti": return .pingfang
        case "kaiti": return .kaiti
        default: return .wenkai
        }
    }
}

public enum ReaderFontWeight: String, CaseIterable, Identifiable, Sendable {
    case light
    case regular

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .light:   return L10n.t("轻盈", "Light")
        case .regular: return L10n.t("标准", "Regular")
        }
    }

    public var cssWeight: Int {
        switch self {
        case .light:   return 300
        case .regular: return 400
        }
    }
}

public enum ReaderFontSizePreset: String, CaseIterable, Identifiable, Sendable {
    case small
    case standard
    case large
    case xlarge

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .small:    return L10n.t("小", "Small")
        case .standard: return L10n.t("标准", "Standard")
        case .large:    return L10n.t("偏大", "Large")
        case .xlarge:   return L10n.t("超大", "XL")
        }
    }

    /// Ergonomic point sizes tuned for viewing distance & screen width:
    /// - Compact (iPhone ~30cm): 15 / 17 / 20 / 24 pt
    /// - Regular (iPad & Mac ~50cm): 16 / 19 / 22 / 26 pt
    public func pointSize(compact: Bool) -> Double {
        if compact {
            switch self {
            case .small:    return 15
            case .standard: return 17
            case .large:    return 20
            case .xlarge:   return 24
            }
        } else {
            switch self {
            case .small:    return 16
            case .standard: return 19
            case .large:    return 22
            case .xlarge:   return 26
            }
        }
    }

    public static func steps(compact: Bool) -> [Double] {
        compact
            ? [14, 15, 16, 17, 18, 20, 22, 24, 28]
            : [15, 16, 17, 19, 21, 22, 24, 26, 30]
    }
}

public enum ReaderPageLayout: String, CaseIterable, Identifiable, Sendable {
    case single
    case double

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .single: return L10n.t("单页", "Single")
        case .double: return L10n.t("双页", "Two-Page")
        }
    }
}

public enum ReaderTurnMode: String, CaseIterable, Identifiable, Sendable {
    case scroll
    case paginated

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .scroll: return L10n.t("上下滚动", "Scroll")
        case .paginated: return L10n.t("左右翻页", "Paginated")
        }
    }
}

public enum HighlightColor: String, CaseIterable, Identifiable, Sendable {
    case yellow
    case blue
    case green
    case pink

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .yellow: return L10n.t("明黄", "Yellow")
        case .blue: return L10n.t("阅读蓝", "Blue")
        case .green: return L10n.t("青绿", "Green")
        case .pink: return L10n.t("浅粉", "Pink")
        }
    }

    public var swiftUIColor: Color {
        switch self {
        case .yellow: return Color(hex: "#D8B565")
        case .blue:   return Color(hex: "#6B8EAD")
        case .green:  return Color(hex: "#6E9C7B")
        case .pink:   return Color(hex: "#C8828E")
        }
    }

    public var cssRGBA: String {
        switch self {
        case .yellow: return "rgba(216, 181, 101, 0.36)"
        case .blue:   return "rgba(107, 142, 173, 0.28)"
        case .green:  return "rgba(110, 156, 123, 0.30)"
        case .pink:   return "rgba(200, 130, 142, 0.30)"
        }
    }

    public var strokeHex: String {
        switch self {
        case .yellow: return "#B89342"
        case .blue:   return "#527799"
        case .green:  return "#50805E"
        case .pink:   return "#B06673"
        }
    }

    public static func encode(color: HighlightColor, style: HighlightStyle) -> String {
        style == .marker ? color.rawValue : "\(color.rawValue):\(style.rawValue)"
    }

    public static func decode(_ raw: String) -> (color: HighlightColor, style: HighlightStyle) {
        let parts = raw.split(separator: ":", maxSplits: 1).map(String.init)
        let color = HighlightColor(rawValue: parts.first ?? "") ?? .yellow
        let style = parts.count > 1 ? (HighlightStyle(rawValue: parts[1]) ?? .marker) : .marker
        return (color, style)
    }
}

public enum HighlightStyle: String, CaseIterable, Identifiable, Sendable {
    case marker
    case underline
    case wavy

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .marker: return L10n.t("荧光", "Marker")
        case .underline: return L10n.t("直线", "Line")
        case .wavy: return L10n.t("波浪", "Wavy")
        }
    }

    public var iconName: String {
        switch self {
        case .marker: return "highlighter"
        case .underline: return "underline"
        case .wavy: return "water.waves"
        }
    }
}

@MainActor
public final class ReaderSettingsStore: ObservableObject {
    public static let shared = ReaderSettingsStore()

    @Published public var theme: ReaderTheme {
        didSet { UserDefaults.standard.set(theme.rawValue, forKey: "echoread.theme") }
    }
    @Published public var fontSize: Double {
        didSet { UserDefaults.standard.set(fontSize, forKey: "echoread.fontSize") }
    }
    @Published public var lineHeight: Double {
        didSet { UserDefaults.standard.set(lineHeight, forKey: "echoread.lineHeight") }
    }
    @Published public var fontFamily: ReaderFontFamily {
        didSet { UserDefaults.standard.set(fontFamily.rawValue, forKey: "echoread.fontFamily") }
    }
    @Published public var fontWeight: ReaderFontWeight {
        didSet { UserDefaults.standard.set(fontWeight.rawValue, forKey: "echoread.fontWeight") }
    }
    @Published public var horizontalPadding: Double {
        didSet { UserDefaults.standard.set(horizontalPadding, forKey: "echoread.padding") }
    }
    @Published public var paragraphSpacing: Double {
        didSet { UserDefaults.standard.set(paragraphSpacing, forKey: "echoread.paragraphSpacing") }
    }
    @Published public var firstLineIndent: Bool {
        didSet { UserDefaults.standard.set(firstLineIndent, forKey: "echoread.firstLineIndent") }
    }
    @Published public var pageLayout: ReaderPageLayout {
        didSet { UserDefaults.standard.set(pageLayout.rawValue, forKey: "echoread.pageLayout") }
    }
    @Published public var turnMode: ReaderTurnMode {
        didSet { UserDefaults.standard.set(turnMode.rawValue, forKey: "echoread.turnMode") }
    }
    @Published public var highlightStyle: HighlightStyle {
        didSet { UserDefaults.standard.set(highlightStyle.rawValue, forKey: "echoread.highlightStyle") }
    }
    @Published public var speechSpotlightMode: Bool {
        didSet { UserDefaults.standard.set(speechSpotlightMode, forKey: "echoread.speechSpotlightMode") }
    }
    @Published public var appLanguage: AppLanguage {
        didSet {
            UserDefaults.standard.set(appLanguage.rawValue, forKey: "echoread.language")
            switch appLanguage {
            case .system:
                UserDefaults.standard.removeObject(forKey: "AppleLanguages")
            case .zhHans:
                UserDefaults.standard.set(["zh-Hans"], forKey: "AppleLanguages")
            case .en:
                UserDefaults.standard.set(["en"], forKey: "AppleLanguages")
            }
        }
    }

    public var effectivePaginated: Bool {
        pageLayout == .double || turnMode == .paginated
    }

    public func activeFontSizePreset(compact: Bool) -> ReaderFontSizePreset? {
        ReaderFontSizePreset.allCases.first { abs($0.pointSize(compact: compact) - fontSize) < 0.5 }
    }

    public func nearestFontSizeStepIndex(compact: Bool) -> Int {
        let steps = ReaderFontSizePreset.steps(compact: compact)
        return steps.enumerated().min(by: { abs($0.element - fontSize) < abs($1.element - fontSize) })?.offset ?? 3
    }

    public func stepFontSize(delta: Int, compact: Bool) {
        let steps = ReaderFontSizePreset.steps(compact: compact)
        let current = nearestFontSizeStepIndex(compact: compact)
        let target = min(max(current + delta, 0), steps.count - 1)
        fontSize = steps[target]
    }

    private init() {
        ReaderFontManager.registerBundledFontsIfNeeded()
        let d = UserDefaults.standard
        self.theme = ReaderTheme.restored(from: d.string(forKey: "echoread.theme"))
        let size = d.double(forKey: "echoread.fontSize")
        #if os(iOS)
        let defaultSize: Double = 17
        #else
        let defaultSize: Double = 19
        #endif
        self.fontSize = size >= 12 && size <= 36 ? size : defaultSize
        let lh = d.double(forKey: "echoread.lineHeight")
        self.lineHeight = lh >= 1.3 && lh <= 2.4 ? lh : 1.75
        self.fontFamily = ReaderFontFamily.restored(from: d.string(forKey: "echoread.fontFamily"))
        self.fontWeight = ReaderFontWeight(rawValue: d.string(forKey: "echoread.fontWeight") ?? "") ?? .regular
        let pad = d.double(forKey: "echoread.padding")
        self.horizontalPadding = pad >= 16 && pad <= 120 ? pad : 48
        let pSpacing = d.double(forKey: "echoread.paragraphSpacing")
        self.paragraphSpacing = pSpacing >= 0.2 && pSpacing <= 2.0 ? pSpacing : 0.75
        self.firstLineIndent = d.bool(forKey: "echoread.firstLineIndent")
        self.pageLayout = ReaderPageLayout(rawValue: d.string(forKey: "echoread.pageLayout") ?? "") ?? .single
        self.turnMode = ReaderTurnMode(rawValue: d.string(forKey: "echoread.turnMode") ?? "") ?? .scroll
        self.highlightStyle = HighlightStyle(rawValue: d.string(forKey: "echoread.highlightStyle") ?? "") ?? .marker
        self.speechSpotlightMode = d.bool(forKey: "echoread.speechSpotlightMode")
        self.appLanguage = AppLanguage(rawValue: d.string(forKey: "echoread.language") ?? "") ?? .system

        NotificationCenter.default.addObserver(
            forName: .echoReadSettingsDidRestore,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                self?.reloadFromDefaults()
            }
        }
    }

    public func reloadFromDefaults() {
        let d = UserDefaults.standard
        theme = ReaderTheme.restored(from: d.string(forKey: "echoread.theme"))
        let size = d.double(forKey: "echoread.fontSize")
        if size >= 12 && size <= 36 { fontSize = size }
        let lh = d.double(forKey: "echoread.lineHeight")
        if lh >= 1.3 && lh <= 2.4 { lineHeight = lh }
        fontFamily = ReaderFontFamily.restored(from: d.string(forKey: "echoread.fontFamily"))
        fontWeight = ReaderFontWeight(rawValue: d.string(forKey: "echoread.fontWeight") ?? "") ?? .regular
        let pad = d.double(forKey: "echoread.padding")
        if pad >= 16 && pad <= 120 { horizontalPadding = pad }
        let pSpacing = d.double(forKey: "echoread.paragraphSpacing")
        if pSpacing >= 0.2 && pSpacing <= 2.0 { paragraphSpacing = pSpacing }
        firstLineIndent = d.bool(forKey: "echoread.firstLineIndent")
        pageLayout = ReaderPageLayout(rawValue: d.string(forKey: "echoread.pageLayout") ?? "") ?? .single
        turnMode = ReaderTurnMode(rawValue: d.string(forKey: "echoread.turnMode") ?? "") ?? .scroll
        highlightStyle = HighlightStyle(rawValue: d.string(forKey: "echoread.highlightStyle") ?? "") ?? .marker
        speechSpotlightMode = d.bool(forKey: "echoread.speechSpotlightMode")
        appLanguage = AppLanguage(rawValue: d.string(forKey: "echoread.language") ?? "") ?? .system
    }
}

public extension Color {
    static let echoBlue = Color(red: 57/255, green: 132/255, blue: 237/255)

    init(hex: String) {
        let clean = hex.trimmingCharacters(in: CharacterSet.alphanumerics.inverted)
        var int: UInt64 = 0
        Scanner(string: clean).scanHexInt64(&int)
        let r = Double((int >> 16) & 0xFF) / 255
        let g = Double((int >> 8) & 0xFF) / 255
        let b = Double(int & 0xFF) / 255
        self.init(red: r, green: g, blue: b)
    }
}
