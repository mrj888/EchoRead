import SwiftUI
import UniformTypeIdentifiers
import CoreImage
import CoreImage.CIFilterBuiltins
#if os(macOS)
import AppKit
#else
import UIKit
#endif

public struct QuoteCardPayload: Identifiable, Equatable {
    public let id = UUID()
    public let quote: String
    public let contextBefore: String
    public let contextAfter: String
    public let note: String
    public let bookTitle: String
    public let author: String
    public let chapterTitle: String

    public init(
        quote: String,
        contextBefore: String = "",
        contextAfter: String = "",
        note: String = "",
        bookTitle: String,
        author: String = "",
        chapterTitle: String = ""
    ) {
        self.quote = quote
        self.contextBefore = contextBefore
        self.contextAfter = contextAfter
        self.note = note
        self.bookTitle = bookTitle
        self.author = author
        self.chapterTitle = chapterTitle
    }
}

public enum QuoteCardAspect: String, CaseIterable, Identifiable {
    case auto
    case portrait
    case square

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .auto: return L10n.t("自适应", "Auto")
        case .portrait: return L10n.t("竖版 3:4", "3:4")
        case .square: return L10n.t("方形 1:1", "1:1")
        }
    }
}

public enum QuoteCardFont: String, CaseIterable, Identifiable {
    case wenkai
    case songti
    case kaiti
    case fangsong
    case pingfang

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .wenkai:   return L10n.t("文楷", "New York")
        case .songti:   return L10n.t("宋体", "Georgia")
        case .kaiti:    return L10n.t("楷体", "Baskerville")
        case .fangsong: return L10n.t("仿宋", "Palatino")
        case .pingfang: return L10n.t("黑体", "Sans")
        }
    }

    public var preferredPostScriptNames: [String] {
        switch self {
        case .wenkai:   return ["LXGWWenKaiLite-Regular", "LXGW WenKai Lite"]
        case .songti:
            #if os(iOS)
            return ["FandolSong-Regular", "STSongti-SC-Light", "STSongti-SC-Regular", "Songti SC", "HiraMinProN-W3"]
            #else
            return ["STSongti-SC-Light", "STSongti-SC-Regular", "FandolSong-Regular", "Songti SC", "HiraMinProN-W3"]
            #endif
        case .kaiti:
            #if os(iOS)
            return ["FandolKai-Regular", "STKaitiSC-Regular", "Kaiti SC", "STKaiti"]
            #else
            return ["STKaitiSC-Regular", "FandolKai-Regular", "Kaiti SC", "STKaiti"]
            #endif
        case .fangsong: return ["STFangsong", "FangSong", "HiraMinProN-W3", "FandolSong-Regular"]
        case .pingfang: return ["PingFangSC-Light", "PingFangSC-Regular"]
        }
    }

    public var preferredTitlePostScriptNames: [String] {
        switch self {
        case .wenkai:   return ["LXGWWenKaiLite-Regular", "LXGW WenKai Lite"]
        case .songti:
            #if os(iOS)
            return ["FandolSong-Regular", "STSongti-SC-Regular", "STSongti-SC-Bold", "Songti SC", "HiraMinProN-W6"]
            #else
            return ["STSongti-SC-Regular", "STSongti-SC-Bold", "FandolSong-Regular", "Songti SC", "HiraMinProN-W6", "HiraMinProN-W3"]
            #endif
        case .kaiti:
            #if os(iOS)
            return ["FandolKai-Regular", "STKaitiSC-Regular", "Kaiti SC", "STKaiti"]
            #else
            return ["STKaitiSC-Regular", "FandolKai-Regular", "Kaiti SC", "STKaiti"]
            #endif
        case .fangsong: return ["STFangsong", "FangSong", "HiraMinProN-W6", "HiraMinProN-W3"]
        case .pingfang: return ["PingFangSC-Regular", "PingFangSC-Medium"]
        }
    }

    public var downloadableIOSPostScriptName: String? {
        switch self {
        case .songti:   return "STSongti-SC-Light"
        case .kaiti:    return "STKaitiSC-Regular"
        case .fangsong: return "STFangsong"
        default:        return nil
        }
    }

    public func font(size: CGFloat) -> Font {
        if L10n.isEnglish {
            switch self {
            case .wenkai:   return .system(size: size, weight: .regular, design: .serif)
            case .songti:   return .custom("Georgia", size: size)
            case .kaiti:    return .custom("Baskerville", size: size)
            case .fangsong: return .custom("Palatino-Roman", size: size)
            case .pingfang: return .system(size: size, weight: .light, design: .default)
            }
        }
        ReaderFontManager.registerBundledFontsIfNeeded()
        if let resolved = ReaderFontManager.resolveFirstAvailableFont(preferredPostScriptNames) {
            return .custom(resolved, size: size)
        }
        return self == .pingfang ? .system(size: size, weight: .light) : .system(size: size, weight: .regular, design: .serif)
    }

    public func titleFont(size: CGFloat) -> Font {
        if L10n.isEnglish {
            switch self {
            case .wenkai:   return .system(size: size, weight: .semibold, design: .serif)
            case .songti:   return .custom("Georgia", size: size)
            case .kaiti:    return .custom("Baskerville", size: size)
            case .fangsong: return .custom("Palatino-Roman", size: size)
            case .pingfang: return .system(size: size, weight: .medium, design: .default)
            }
        }
        ReaderFontManager.registerBundledFontsIfNeeded()
        if let resolved = ReaderFontManager.resolveFirstAvailableFont(preferredTitlePostScriptNames) {
            return .custom(resolved, size: size)
        }
        return self == .pingfang ? .system(size: size, weight: .medium) : .system(size: size, weight: .semibold, design: .serif)
    }
}

/// Six luminous, editorial-grade color palettes inspired by Kinfolk, Japanese bookplates, and fine-art prints.
public enum QuoteCardPalette: String, CaseIterable, Identifiable {
    case aurora    // 浮光：丝绸晨曦淡蓝粉渐变 + 素白宣纸卡
    case mountain  // 烟青：深黛山水青灰 + 象牙白纸卡（强对比高级感）
    case sunset    // 余晖：落日杏桃暖陶渐变 + 暖白卡
    case bamboo    // 竹影：清润竹叶青岚渐变 + 晨露白卡
    case noir      // 黑金：美术馆黑绒 + 哑光香槟金
    case gallery   // 画册：无外框纯棉宣纸 + 极细内框线 + 朱砂印

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .aurora:   return L10n.t("浮光", "Aurora")
        case .mountain: return L10n.t("烟青", "Teal")
        case .sunset:   return L10n.t("余晖", "Sunset")
        case .bamboo:   return L10n.t("竹影", "Bamboo")
        case .noir:     return L10n.t("黑金", "Noir")
        case .gallery:  return L10n.t("画册", "Gallery")
        }
    }

    public var outerGradientColors: [Color] {
        switch self {
        case .aurora:   return [Color(hex: "#D7E3F0"), Color(hex: "#E6E0EC"), Color(hex: "#F2E7DF")]
        case .mountain: return [Color(hex: "#314B52"), Color(hex: "#20333A"), Color(hex: "#152329")]
        case .sunset:   return [Color(hex: "#F0D1B4"), Color(hex: "#DEAA8A"), Color(hex: "#C5836B")]
        case .bamboo:   return [Color(hex: "#C9DCCB"), Color(hex: "#93B09A"), Color(hex: "#62826B")]
        case .noir:     return [Color(hex: "#1C1D22"), Color(hex: "#121317"), Color(hex: "#0B0C0F")]
        case .gallery:  return [Color(hex: "#FBF9F5"), Color(hex: "#F7F4EE")]
        }
    }

    public var cardBackground: Color {
        switch self {
        case .aurora:   return Color(hex: "#FFFFFF")
        case .mountain: return Color(hex: "#FAF9F6")
        case .sunset:   return Color(hex: "#FFFCF8")
        case .bamboo:   return Color(hex: "#FBFDF9")
        case .noir:     return Color(hex: "#18191E")
        case .gallery:  return Color(hex: "#FBF9F5")
        }
    }

    public var primaryInk: Color {
        switch self {
        case .aurora:   return Color(hex: "#1F2630")
        case .mountain: return Color(hex: "#1C292D")
        case .sunset:   return Color(hex: "#332219")
        case .bamboo:   return Color(hex: "#1D2B21")
        case .noir:     return Color(hex: "#EAE2D3")
        case .gallery:  return Color(hex: "#1B1A18")
        }
    }

    public var accentColor: Color {
        switch self {
        case .aurora:   return Color(hex: "#5D7694")
        case .mountain: return Color(hex: "#325861")
        case .sunset:   return Color(hex: "#B56345")
        case .bamboo:   return Color(hex: "#4A7356")
        case .noir:     return Color(hex: "#D4B684")
        case .gallery:  return Color(hex: "#AD3F2E")
        }
    }

    public var isDark: Bool { self == .noir }
    public var isBorderlessGallery: Bool { self == .gallery }

    public static func defaultPalette(for theme: ReaderTheme) -> QuoteCardPalette {
        switch theme {
        case .olive: return .bamboo
        case .malt:  return .sunset
        case .slate: return .aurora
        case .fog:   return .gallery
        case .dark:  return .noir
        }
    }
}

/// Refined gallery-edition quote card with delicate Light Chinese typography, faded book context, and clean colophon.
public struct QuoteCardCanvas: View {
    public let payload: QuoteCardPayload
    public let palette: QuoteCardPalette
    public let cardFont: QuoteCardFont
    public let aspect: QuoteCardAspect
    public let showContext: Bool
    public let showNote: Bool
    public let showDate: Bool
    public let showQRCode: Bool
    public let sharerSignature: String

    private let cardWidth: CGFloat = 376
    private static let repoURLString = "https://github.com/mrj888/EchoRead"

    private var fixedHeight: CGFloat? {
        switch aspect {
        case .auto: return nil
        case .portrait: return (cardWidth * 4.0 / 3.0).rounded() // exact 3:4 (376 × 501)
        case .square: return cardWidth                            // exact 1:1 (376 × 376)
        }
    }

    private var quoteFontSize: CGFloat {
        let len = cleanedQuote.count
        switch aspect {
        case .auto:
            return 19
        case .portrait:
            if len > 180 { return 14.5 }
            if len > 110 { return 16.5 }
            return 18.5
        case .square:
            if len > 120 { return 12.5 }
            if len > 75 { return 14.0 }
            if len > 38 { return 15.5 }
            return 17.5
        }
    }

    private var quoteLineSpacing: CGFloat {
        switch aspect {
        case .auto: return 11.5
        case .portrait: return quoteFontSize >= 18 ? 10.5 : 8.5
        case .square: return quoteFontSize >= 16 ? 8.5 : 6.5
        }
    }

    private var shouldRenderContext: Bool {
        guard showContext else { return false }
        // In 1:1 square mode, prioritize the hero quote when the quote itself is long
        if aspect == .square && cleanedQuote.count > 90 { return false }
        return true
    }

    private var contextLineLimit: Int? {
        switch aspect {
        case .auto: return nil
        case .portrait: return 2
        case .square: return 1
        }
    }

    private var formattedDate: String {
        let f = DateFormatter()
        f.dateFormat = "yyyy.MM.dd"
        return f.string(from: Date())
    }

    private var cleanedQuote: String {
        payload.quote
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "\\n\\s*\\n+", with: "\n", options: .regularExpression)
    }

    private var cleanedNote: String {
        payload.note.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var cleanedBefore: String {
        payload.contextBefore.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var cleanedAfter: String {
        payload.contextAfter.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var cleanedAuthor: String {
        let a = payload.author.trimmingCharacters(in: .whitespacesAndNewlines)
        return (a.isEmpty || a == "未知作者") ? "" : a
    }

    private var cleanedSignature: String {
        sharerSignature.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func makeQRCodeCGImage(from string: String) -> CGImage? {
        let context = CIContext()
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(string.utf8)
        filter.correctionLevel = "M"
        guard let output = filter.outputImage else { return nil }
        let scaled = output.transformed(by: CGAffineTransform(scaleX: 6, y: 6))
        // Make white pixels transparent so QR code blends seamlessly onto archival paper
        let maskFilter = CIFilter.maskToAlpha()
        let invertFilter = CIFilter.colorInvert()
        invertFilter.inputImage = scaled
        maskFilter.inputImage = invertFilter.outputImage
        guard let alphaImage = maskFilter.outputImage else { return nil }
        return context.createCGImage(alphaImage, from: alphaImage.extent)
    }

    public var body: some View {
        ZStack {
            // Backdrop
            LinearGradient(
                colors: palette.outerGradientColors,
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )

            if !palette.isBorderlessGallery {
                // Soft silk highlight sheen
                RadialGradient(
                    colors: [Color.white.opacity(palette.isDark ? 0.06 : 0.28), .clear],
                    center: .topTrailing,
                    startRadius: 8,
                    endRadius: 260
                )
            }

            VStack(alignment: .leading, spacing: 0) {
                // Minimalist top ornament: subtle opening mark + whisper-quiet date
                HStack(alignment: .center) {
                    Text("“")
                        .font(.custom("Georgia", size: 38))
                        .foregroundStyle(palette.accentColor.opacity(0.55))
                        .frame(height: 22, alignment: .top)
                        .offset(x: -2, y: -5)
                    Spacer()
                    if showDate {
                        Text(formattedDate)
                            .font(.system(size: 10, weight: .light, design: .monospaced))
                            .tracking(0.8)
                            .foregroundStyle(palette.primaryInk.opacity(0.32))
                    }
                }
                .padding(.bottom, aspect == .square ? 12 : 22)

                if fixedHeight != nil {
                    Spacer(minLength: 6)
                }

                // Faded preceding book context
                if shouldRenderContext && !cleanedBefore.isEmpty {
                    Text(cleanedBefore)
                        .font(cardFont.font(size: aspect == .square ? 12 : 13.5))
                        .lineSpacing(aspect == .square ? 5 : 8)
                        .tracking(0.5)
                        .foregroundStyle(palette.primaryInk.opacity(0.32))
                        .lineLimit(contextLineLimit)
                        .fixedSize(horizontal: false, vertical: contextLineLimit == nil)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .mask(
                            LinearGradient(
                                stops: [
                                    .init(color: .black.opacity(0.05), location: 0.0),
                                    .init(color: .black.opacity(0.5), location: 0.45),
                                    .init(color: .black, location: 1.0)
                                ],
                                startPoint: .top,
                                endPoint: .bottom
                            )
                        )
                        .padding(.bottom, aspect == .square ? 10 : 16)
                }

                // Pure, unadorned hero quote — delicate weight, spacious leading & letter-spacing
                Text(cleanedQuote)
                    .font(cardFont.font(size: quoteFontSize))
                    .lineSpacing(quoteLineSpacing)
                    .tracking(aspect == .square ? 0.6 : 1.0)
                    .foregroundStyle(palette.primaryInk)
                    .lineLimit(aspect == .square ? 9 : (aspect == .portrait ? 13 : nil))
                    .fixedSize(horizontal: false, vertical: fixedHeight == nil)
                    .frame(maxWidth: .infinity, alignment: .leading)

                // Faded following book context
                if shouldRenderContext && !cleanedAfter.isEmpty {
                    Text(cleanedAfter)
                        .font(cardFont.font(size: aspect == .square ? 12 : 13.5))
                        .lineSpacing(aspect == .square ? 5 : 8)
                        .tracking(0.5)
                        .foregroundStyle(palette.primaryInk.opacity(0.32))
                        .lineLimit(contextLineLimit)
                        .fixedSize(horizontal: false, vertical: contextLineLimit == nil)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .mask(
                            LinearGradient(
                                stops: [
                                    .init(color: .black, location: 0.0),
                                    .init(color: .black.opacity(0.5), location: 0.55),
                                    .init(color: .black.opacity(0.05), location: 1.0)
                                ],
                                startPoint: .top,
                                endPoint: .bottom
                            )
                        )
                        .padding(.top, aspect == .square ? 10 : 16)
                }

                // Optional personal note
                if showNote && !cleanedNote.isEmpty {
                    HStack(alignment: .top, spacing: 10) {
                        Rectangle()
                            .fill(palette.accentColor.opacity(0.6))
                            .frame(width: 1.5)
                            .padding(.vertical, 2)
                        Text(cleanedNote)
                            .font(.system(size: aspect == .square ? 11.5 : 12.5, weight: .regular))
                            .lineSpacing(aspect == .square ? 4 : 6)
                            .tracking(0.4)
                            .foregroundStyle(palette.primaryInk.opacity(0.72))
                            .lineLimit(aspect == .square ? 2 : (aspect == .portrait ? 3 : nil))
                            .fixedSize(horizontal: false, vertical: fixedHeight == nil)
                    }
                    .padding(.top, aspect == .square ? 12 : 22)
                }

                if fixedHeight != nil {
                    Spacer(minLength: 10)
                } else {
                    Spacer().frame(height: 36)
                }

                // Hairline editorial divider with small accent mark
                ZStack(alignment: .leading) {
                    Rectangle()
                        .fill(palette.primaryInk.opacity(0.1))
                        .frame(height: 0.5)
                    Rectangle()
                        .fill(palette.accentColor.opacity(0.75))
                        .frame(width: 18, height: 1)
                }
                .padding(.bottom, 16)

                // Clean Eastern colophon footer
                HStack(alignment: .bottom, spacing: 12) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("《\(payload.bookTitle)》")
                            .font(cardFont.titleFont(size: 13))
                            .tracking(0.6)
                            .foregroundStyle(palette.primaryInk.opacity(0.88))
                            .lineLimit(1)

                        let subtitle = [cleanedAuthor, payload.chapterTitle]
                            .filter { !$0.isEmpty }
                            .joined(separator: " · ")
                        if !subtitle.isEmpty {
                            Text(subtitle)
                                .font(.system(size: 10.5, weight: .light))
                                .tracking(0.3)
                                .foregroundStyle(palette.primaryInk.opacity(0.45))
                                .lineLimit(1)
                        }

                        if !cleanedSignature.isEmpty {
                            Text(L10n.t("分享自 \(cleanedSignature)", "Shared by \(cleanedSignature)"))
                                .font(.system(size: 9.5, weight: .regular))
                                .tracking(0.4)
                                .foregroundStyle(palette.accentColor.opacity(0.8))
                                .lineLimit(1)
                                .padding(.top, 2)
                        }
                    }

                    Spacer(minLength: 8)

                    if showQRCode, let qrCG = Self.makeQRCodeCGImage(from: Self.repoURLString) {
                        HStack(alignment: .bottom, spacing: 7) {
                            VStack(alignment: .trailing, spacing: 2) {
                                Text(L10n.t("阅声", "EchoRead"))
                                    .font(.custom("STSongti-SC-Regular", size: 10.5))
                                    .tracking(1.0)
                                    .foregroundStyle(palette.accentColor)
                                Text(L10n.t("扫码获取", "Scan App"))
                                    .font(.system(size: 8, weight: .light))
                                    .tracking(0.4)
                                    .foregroundStyle(palette.primaryInk.opacity(0.4))
                            }
                            Image(decorative: qrCG, scale: 1.0)
                                .interpolation(.none)
                                .renderingMode(.template)
                                .resizable()
                                .frame(width: 38, height: 38)
                                .foregroundStyle(palette.primaryInk.opacity(0.82))
                                .padding(3)
                                .background(
                                    RoundedRectangle(cornerRadius: 4, style: .continuous)
                                        .fill(palette.isDark ? Color.white.opacity(0.06) : Color.black.opacity(0.025))
                                )
                        }
                    } else {
                        // Minimalist single seal stamp
                        Text(L10n.t("阅声", "EchoRead"))
                            .font(.custom("STSongti-SC-Regular", size: 10.5))
                            .tracking(1.2)
                            .foregroundStyle(palette.accentColor)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 3)
                            .overlay(
                                RoundedRectangle(cornerRadius: 2, style: .continuous)
                                    .stroke(palette.accentColor.opacity(0.55), lineWidth: 0.75)
                            )
                    }
                }
            }
            .padding(.horizontal, aspect == .square ? 26 : 30)
            .padding(.vertical, aspect == .square ? 22 : 32)
            .frame(
                maxWidth: .infinity,
                minHeight: fixedHeight.map { max(240, $0 - (palette.isBorderlessGallery ? 28 : 44)) },
                maxHeight: fixedHeight.map { max(240, $0 - (palette.isBorderlessGallery ? 28 : 44)) },
                alignment: .topLeading
            )
            .background(
                Group {
                    if palette.isBorderlessGallery {
                        RoundedRectangle(cornerRadius: 2, style: .continuous)
                            .fill(palette.cardBackground)
                            .overlay(
                                RoundedRectangle(cornerRadius: 2, style: .continuous)
                                    .stroke(palette.primaryInk.opacity(0.14), lineWidth: 0.5)
                            )
                    } else {
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .fill(palette.cardBackground)
                            .shadow(color: Color.black.opacity(palette.isDark ? 0.45 : 0.14), radius: 22, x: 0, y: 10)
                            .overlay(
                                RoundedRectangle(cornerRadius: 10, style: .continuous)
                                    .stroke(Color.white.opacity(palette.isDark ? 0.08 : 0.75), lineWidth: 0.5)
                            )
                    }
                }
            )
            .padding(palette.isBorderlessGallery ? 14 : 22)
        }
        .frame(width: cardWidth, height: fixedHeight)
        .clipShape(RoundedRectangle(cornerRadius: palette.isBorderlessGallery ? 4 : 14, style: .continuous))
    }
}

public struct QuoteCardSheet: View {
    public let payload: QuoteCardPayload
    public let initialTheme: ReaderTheme
    public let onDismiss: () -> Void

    @State private var palette: QuoteCardPalette
    @State private var cardFont: QuoteCardFont = .wenkai
    @State private var aspect: QuoteCardAspect = .auto
    @State private var showContext: Bool
    @State private var showNote: Bool
    @State private var showDate: Bool = true
    @State private var showQRCode: Bool = true
    @AppStorage("echoRead.quoteCardShowSignature") private var showSignature: Bool = false
    @AppStorage("echoRead.quoteCardSignatureText") private var signatureText: String = ""
    @State private var feedbackMessage: String?
    @State private var fontRefreshTick: Int = 0

    #if os(macOS)
    @State private var macShareAnchorView: NSView?
    #else
    @State private var shareImage: UIImage?
    @State private var showShareSheet = false
    #endif

    public init(payload: QuoteCardPayload, initialTheme: ReaderTheme, onDismiss: @escaping () -> Void) {
        self.payload = payload
        self.initialTheme = initialTheme
        self.onDismiss = onDismiss
        _palette = State(initialValue: QuoteCardPalette.defaultPalette(for: initialTheme))
        let hasCtx = !payload.contextBefore.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            || !payload.contextAfter.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        _showContext = State(initialValue: hasCtx)
        _showNote = State(initialValue: !payload.note.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
    }

    private var hasContext: Bool {
        !payload.contextBefore.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            || !payload.contextAfter.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private var hasNote: Bool {
        !payload.note.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private var cardView: QuoteCardCanvas {
        QuoteCardCanvas(
            payload: payload,
            palette: palette,
            cardFont: cardFont,
            aspect: aspect,
            showContext: showContext,
            showNote: showNote,
            showDate: showDate,
            showQRCode: showQRCode,
            sharerSignature: showSignature ? signatureText : ""
        )
    }

    public var body: some View {
        VStack(spacing: 0) {
            // Header bar
            HStack {
                Text(L10n.t("金句分享卡片", "Quote Share Card"))
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(initialTheme.textColor)
                Spacer()
                Button(L10n.t("关闭", "Close")) { onDismiss() }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 12)
            .background(initialTheme.popupColor)
            .onChange(of: cardFont) { _, newFont in
                if let ps = newFont.downloadableIOSPostScriptName {
                    ReaderFontManager.requestSystemFontDownloadIfNeeded(ps) {
                        fontRefreshTick += 1
                    }
                }
            }
            .onAppear {
                ReaderFontManager.registerBundledFontsIfNeeded()
                for f in QuoteCardFont.allCases {
                    if let ps = f.downloadableIOSPostScriptName {
                        ReaderFontManager.requestSystemFontDownloadIfNeeded(ps) {
                            fontRefreshTick += 1
                        }
                    }
                }
            }

            Rectangle()
                .fill(initialTheme.textColor.opacity(0.1))
                .frame(height: 1)

            // Live preview area
            ScrollView {
                VStack(spacing: 14) {
                    cardView
                        .id(fontRefreshTick)
                        .padding(.top, 16)
                        .padding(.horizontal, 16)
                        .animation(.easeInOut(duration: 0.2), value: palette)
                        .animation(.easeInOut(duration: 0.2), value: cardFont)
                        .animation(.easeInOut(duration: 0.2), value: aspect)
                        .animation(.easeInOut(duration: 0.2), value: showContext)
                        .animation(.easeInOut(duration: 0.2), value: showNote)

                    if let feedbackMessage {
                        Text(feedbackMessage)
                            .font(.caption.weight(.medium))
                            .foregroundStyle(initialTheme.backgroundColor)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 6)
                            .background(initialTheme.detailColor, in: Capsule())
                            .transition(.opacity)
                    }
                }
                .frame(maxWidth: .infinity)
                .padding(.bottom, 16)
            }
            .scrollIndicators(.hidden)

            Rectangle()
                .fill(initialTheme.textColor.opacity(0.1))
                .frame(height: 1)

            // Controls: 6 palettes + font + ratio + toggles + export actions
            VStack(spacing: 11) {
                HStack(spacing: 14) {
                    ForEach(QuoteCardPalette.allCases) { p in
                        Button {
                            palette = p
                        } label: {
                            VStack(spacing: 4) {
                                Circle()
                                    .fill(
                                        LinearGradient(
                                            colors: p.outerGradientColors,
                                            startPoint: .topLeading,
                                            endPoint: .bottomTrailing
                                        )
                                    )
                                    .frame(width: 26, height: 26)
                                    .overlay(
                                        Circle()
                                            .fill(p.cardBackground)
                                            .frame(width: 11, height: 11)
                                            .overlay(
                                                Circle()
                                                    .fill(p.accentColor)
                                                    .frame(width: 4, height: 4)
                                            )
                                    )
                                    .overlay(Circle().stroke(Color.black.opacity(0.14), lineWidth: 0.75))
                                    .padding(2.5)
                                    .overlay(
                                        Circle().stroke(palette == p ? initialTheme.detailColor : .clear, lineWidth: 1.8)
                                    )
                                Text(p.displayName)
                                    .font(.system(size: 10.5, weight: palette == p ? .semibold : .regular))
                                    .foregroundStyle(palette == p ? initialTheme.detailColor : initialTheme.textColor.opacity(0.7))
                            }
                        }
                        .buttonStyle(.plain)
                    }
                }

                HStack(spacing: 8) {
                    Picker("", selection: $cardFont) {
                        ForEach(QuoteCardFont.allCases) { f in
                            Text(f.displayName).tag(f)
                        }
                    }
                    .pickerStyle(.segmented)
                    .frame(maxWidth: 210)

                    Spacer(minLength: 4)

                    Picker("", selection: $aspect) {
                        ForEach(QuoteCardAspect.allCases) { mode in
                            Text(mode.displayName).tag(mode)
                        }
                    }
                    .pickerStyle(.segmented)
                    .frame(maxWidth: 185)
                }

                HStack(spacing: 12) {
                    if hasContext {
                        Toggle(L10n.t("上下文", "Context"), isOn: $showContext)
                            .toggleStyle(.checkboxOrSwitch)
                            .font(.caption)
                    }
                    if hasNote {
                        Toggle(L10n.t("想法", "Note"), isOn: $showNote)
                            .toggleStyle(.checkboxOrSwitch)
                            .font(.caption)
                    }
                    Toggle(L10n.t("日期", "Date"), isOn: $showDate)
                        .toggleStyle(.checkboxOrSwitch)
                        .font(.caption)
                    Toggle(L10n.t("二维码", "QR"), isOn: $showQRCode)
                        .toggleStyle(.checkboxOrSwitch)
                        .font(.caption)
                    Spacer()
                }

                HStack(spacing: 8) {
                    Toggle(L10n.t("署名", "By"), isOn: $showSignature)
                        .toggleStyle(.checkboxOrSwitch)
                        .font(.caption)
                    if showSignature {
                        TextField(L10n.t("输入你的名字或 @账号", "Your name or @handle"), text: $signatureText)
                            .textFieldStyle(.roundedBorder)
                            .font(.caption)
                    } else {
                        Spacer()
                    }
                }

                HStack(spacing: 8) {
                    Button {
                        copyCardImage()
                    } label: {
                        Label(L10n.t("复制", "Copy"), systemImage: "doc.on.doc")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.large)

                    #if os(macOS)
                    Button {
                        shareCardOnMac()
                    } label: {
                        Label(L10n.t("分享 / 隔空投送", "Share / AirDrop"), systemImage: "square.and.arrow.up")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.large)
                    .background(MacShareAnchorRepresentable(viewRef: $macShareAnchorView))

                    Button {
                        saveOrShareCardImage()
                    } label: {
                        Label(L10n.t("保存 PNG…", "Save PNG…"), systemImage: "square.and.arrow.down")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(initialTheme.detailColor)
                    .controlSize(.large)
                    #else
                    Button {
                        saveOrShareCardImage()
                    } label: {
                        Label(L10n.t("分享 / 存相册", "Share / Save"), systemImage: "square.and.arrow.up")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(initialTheme.detailColor)
                    .controlSize(.large)
                    #endif
                }
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 13)
            .background(initialTheme.popupColor)
        }
        .foregroundStyle(initialTheme.textColor)
        .background(initialTheme.popupColor)
        .tint(initialTheme.detailColor)
        #if os(macOS)
        .frame(minWidth: 460, idealWidth: 480, minHeight: 650, idealHeight: 720)
        #else
        .sheet(isPresented: $showShareSheet) {
            if let shareImage {
                ActivityShareSheet(items: [shareImage])
            }
        }
        #endif
    }

    private func showFeedback(_ text: String) {
        withAnimation(.easeInOut(duration: 0.15)) {
            feedbackMessage = text
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.0) {
            withAnimation(.easeInOut(duration: 0.2)) {
                if feedbackMessage == text { feedbackMessage = nil }
            }
        }
    }

    @MainActor
    private func renderPNGData() -> Data? {
        let renderer = ImageRenderer(content: cardView)
        renderer.scale = 3.0
        #if os(macOS)
        guard let nsImage = renderer.nsImage,
              let tiff = nsImage.tiffRepresentation,
              let rep = NSBitmapImageRep(data: tiff) else { return nil }
        return rep.representation(using: .png, properties: [:])
        #else
        guard let uiImage = renderer.uiImage else { return nil }
        return uiImage.pngData()
        #endif
    }

    @MainActor
    private func copyCardImage() {
        let renderer = ImageRenderer(content: cardView)
        renderer.scale = 3.0
        #if os(macOS)
        guard let nsImage = renderer.nsImage, let pngData = renderPNGData() else {
            showFeedback(L10n.t("生成图片失败", "Failed to render image"))
            return
        }
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.writeObjects([nsImage])
        pb.setData(pngData, forType: .png)
        showFeedback(L10n.t("已复制高清卡片，可直接粘贴发送", "Copied card image"))
        #else
        guard let uiImage = renderer.uiImage else {
            showFeedback(L10n.t("生成图片失败", "Failed to render image"))
            return
        }
        UIPasteboard.general.image = uiImage
        showFeedback(L10n.t("已复制高清卡片，可直接粘贴发送", "Copied card image"))
        #endif
    }

    #if os(macOS)
    @MainActor
    private func shareCardOnMac() {
        guard let pngData = renderPNGData() else {
            showFeedback(L10n.t("生成图片失败", "Failed to render image"))
            return
        }
        let safeTitle = payload.bookTitle
            .replacingOccurrences(of: "/", with: "-")
            .replacingOccurrences(of: ":", with: "-")
        let tempURL = FileManager.default.temporaryDirectory.appendingPathComponent("\(safeTitle)\(L10n.t("-阅声金句.png", "-EchoRead-Quote.png"))")
        try? pngData.write(to: tempURL, options: .atomic)
        let picker = NSSharingServicePicker(items: [tempURL])
        if let anchor = macShareAnchorView {
            picker.show(relativeTo: anchor.bounds, of: anchor, preferredEdge: .minY)
        } else if let contentView = NSApp.keyWindow?.contentView {
            let rect = NSRect(x: contentView.bounds.midX - 10, y: 40, width: 20, height: 20)
            picker.show(relativeTo: rect, of: contentView, preferredEdge: .minY)
        }
    }
    #endif

    @MainActor
    private func saveOrShareCardImage() {
        #if os(macOS)
        guard let pngData = renderPNGData() else {
            showFeedback(L10n.t("生成图片失败", "Failed to render image"))
            return
        }
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.png]
        let safeTitle = payload.bookTitle
            .replacingOccurrences(of: "/", with: "-")
            .replacingOccurrences(of: ":", with: "-")
        panel.nameFieldStringValue = "\(safeTitle)\(L10n.t("-阅声金句.png", "-EchoRead-Quote.png"))"
        panel.canCreateDirectories = true
        let finishSave: (NSApplication.ModalResponse) -> Void = { response in
            guard response == .OK, let destURL = panel.url else { return }
            let accessed = destURL.startAccessingSecurityScopedResource()
            defer { if accessed { destURL.stopAccessingSecurityScopedResource() } }
            do {
                try pngData.write(to: destURL, options: .atomic)
                showFeedback(L10n.t("已保存高清金句卡片", "Saved PNG card"))
            } catch {
                showFeedback(L10n.t("保存失败：\(error.localizedDescription)", "Save failed"))
            }
        }
        if let window = NSApp.keyWindow ?? NSApp.mainWindow {
            panel.beginSheetModal(for: window, completionHandler: finishSave)
        } else {
            finishSave(panel.runModal())
        }
        #else
        let renderer = ImageRenderer(content: cardView)
        renderer.scale = 3.0
        guard let uiImage = renderer.uiImage else {
            showFeedback(L10n.t("生成图片失败", "Failed to render image"))
            return
        }
        shareImage = uiImage
        showShareSheet = true
        #endif
    }
}

private extension ToggleStyle where Self == SwitchToggleStyle {
    static var checkboxOrSwitch: SwitchToggleStyle { .switch }
}

#if os(macOS)
private struct MacShareAnchorRepresentable: NSViewRepresentable {
    @Binding var viewRef: NSView?

    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        DispatchQueue.main.async { viewRef = view }
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        if viewRef !== nsView {
            DispatchQueue.main.async { viewRef = nsView }
        }
    }
}
#else
private struct ActivityShareSheet: UIViewControllerRepresentable {
    let items: [Any]

    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: items, applicationActivities: nil)
    }

    func updateUIViewController(_ uiViewController: UIActivityViewController, context: Context) {}
}
#endif
