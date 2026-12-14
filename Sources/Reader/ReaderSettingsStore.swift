import SwiftUI

public enum ReaderTheme: String, CaseIterable, Identifiable, Sendable {
    case warm
    case white
    case green
    case slate
    case dark
    case black

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .warm: return L10n.t("暖白", "Warm")
        case .white: return L10n.t("纯白", "Paper")
        case .green: return L10n.t("护眼", "Sage")
        case .slate: return L10n.t("静蓝", "Slate")
        case .dark: return L10n.t("深灰", "Dark")
        case .black: return L10n.t("纯黑", "Black")
        }
    }

    public var backgroundHex: String {
        switch self {
        case .warm: return "#F6F1E7"
        case .white: return "#FFFFFF"
        case .green: return "#D6E8D5"
        case .slate: return "#E8F0F8"
        case .dark: return "#242528"
        case .black: return "#0E0E10"
        }
    }

    public var textHex: String {
        switch self {
        case .warm: return "#2C2620"
        case .white: return "#1E1F22"
        case .green: return "#1E3022"
        case .slate: return "#1D2A38"
        case .dark: return "#D9DCE1"
        case .black: return "#B8BCC4"
        }
    }

    public var backgroundColor: Color { Color(hex: backgroundHex) }
    public var textColor: Color { Color(hex: textHex) }
    public var isDark: Bool { self == .dark || self == .black }
}

public enum ReaderFontFamily: String, CaseIterable, Identifiable, Sendable {
    case pingfang
    case songti
    case kaiti
    case fangsong
    case yuanti

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .pingfang: return L10n.t("苹方黑体", "Sans")
        case .songti: return L10n.t("优雅宋体", "Serif")
        case .kaiti: return L10n.t("清秀楷体", "Kaiti")
        case .fangsong: return L10n.t("典雅仿宋", "FangSong")
        case .yuanti: return L10n.t("圆润圆体", "Rounded")
        }
    }

    public var cssFamily: String {
        switch self {
        case .pingfang: return "'PingFang SC', 'Hiragino Sans GB', -apple-system, BlinkMacSystemFont, sans-serif"
        case .songti: return "'Songti SC', 'STSong', 'Noto Serif SC', Georgia, serif"
        case .kaiti: return "'Kaiti SC', 'STKaiti', 'BiauKai', 'Songti SC', serif"
        case .fangsong: return "'STFangsong', 'FangSong', 'Songti SC', Georgia, serif"
        case .yuanti: return "'Yuanti SC', 'STYuanti-SC-Regular', 'PingFang SC', sans-serif"
        }
    }

    public var previewFontName: String? {
        switch self {
        case .pingfang: return "PingFangSC-Regular"
        case .songti: return "Songti SC"
        case .kaiti: return "Kaiti SC"
        case .fangsong: return "STFangsong"
        case .yuanti: return "Yuanti SC"
        }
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
        case .yellow: return Color(red: 0.96, green: 0.78, blue: 0.25)
        case .blue: return Color(red: 57/255, green: 132/255, blue: 237/255)
        case .green: return Color(red: 0.32, green: 0.74, blue: 0.48)
        case .pink: return Color(red: 0.93, green: 0.48, blue: 0.58)
        }
    }

    public var cssRGBA: String {
        switch self {
        case .yellow: return "rgba(245, 200, 66, 0.38)"
        case .blue: return "rgba(57, 132, 237, 0.28)"
        case .green: return "rgba(82, 189, 122, 0.32)"
        case .pink: return "rgba(238, 122, 148, 0.32)"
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

    private init() {
        let d = UserDefaults.standard
        self.theme = ReaderTheme(rawValue: d.string(forKey: "echoread.theme") ?? "") ?? .warm
        let size = d.double(forKey: "echoread.fontSize")
        self.fontSize = size >= 12 && size <= 36 ? size : 19
        let lh = d.double(forKey: "echoread.lineHeight")
        self.lineHeight = lh >= 1.3 && lh <= 2.4 ? lh : 1.75
        self.fontFamily = ReaderFontFamily(rawValue: d.string(forKey: "echoread.fontFamily") ?? "") ?? .songti
        let pad = d.double(forKey: "echoread.padding")
        self.horizontalPadding = pad >= 16 && pad <= 120 ? pad : 48
        let pSpacing = d.double(forKey: "echoread.paragraphSpacing")
        self.paragraphSpacing = pSpacing >= 0.2 && pSpacing <= 2.0 ? pSpacing : 0.75
        self.firstLineIndent = d.bool(forKey: "echoread.firstLineIndent")
        self.pageLayout = ReaderPageLayout(rawValue: d.string(forKey: "echoread.pageLayout") ?? "") ?? .single
        self.turnMode = ReaderTurnMode(rawValue: d.string(forKey: "echoread.turnMode") ?? "") ?? .scroll
        self.appLanguage = AppLanguage(rawValue: d.string(forKey: "echoread.language") ?? "") ?? .system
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
