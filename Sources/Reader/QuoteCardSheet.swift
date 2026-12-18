import SwiftUI
import UniformTypeIdentifiers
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

/// Six museum/editorial print palettes designed for high-taste social quote sharing.
public enum QuoteCardPalette: String, CaseIterable, Identifiable {
    case paper     // 宣纸朱砂（原研哉式留白 + 印章朱砂）
    case moss      // 苔藓绿意（莫兰迪建筑深绿）
    case obsidian  // 松烟黑金（美术馆暗黑鎏金）
    case celadon   // 宋瓷天青（汝窑天青釉色）
    case amber     // 落日琥珀（Kinfolk 暖陶沙色）
    case rose      // 暮色玫瑰（莫兰迪灰粉）

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .paper:    return L10n.t("宣纸", "Archival")
        case .moss:     return L10n.t("苔藓", "Moss")
        case .obsidian: return L10n.t("黑金", "Obsidian")
        case .celadon:  return L10n.t("天青", "Celadon")
        case .amber:    return L10n.t("琥珀", "Amber")
        case .rose:     return L10n.t("暮玫", "Rose")
        }
    }

    public var outerGradientColors: [Color] {
        switch self {
        case .paper:    return [Color(hex: "#E8E4DC"), Color(hex: "#D7D1C6")]
        case .moss:     return [Color(hex: "#586A4F"), Color(hex: "#3B4A35")]
        case .obsidian: return [Color(hex: "#1F2024"), Color(hex: "#0E0F12")]
        case .celadon:  return [Color(hex: "#86A2A6"), Color(hex: "#5B767A")]
        case .amber:    return [Color(hex: "#CE9F76"), Color(hex: "#9B6A48")]
        case .rose:     return [Color(hex: "#B58D98"), Color(hex: "#865E6A")]
        }
    }

    public var cardBackground: Color {
        switch self {
        case .paper:    return Color(hex: "#FAF8F4")
        case .moss:     return Color(hex: "#F3F6F0")
        case .obsidian: return Color(hex: "#1A1B1F")
        case .celadon:  return Color(hex: "#F4F8F8")
        case .amber:    return Color(hex: "#FBF6EE")
        case .rose:     return Color(hex: "#FBF5F6")
        }
    }

    public var primaryInk: Color {
        switch self {
        case .paper:    return Color(hex: "#1C1B19")
        case .moss:     return Color(hex: "#1F2B1E")
        case .obsidian: return Color(hex: "#ECE4D7")
        case .celadon:  return Color(hex: "#1E2E32")
        case .amber:    return Color(hex: "#362318")
        case .rose:     return Color(hex: "#351F26")
        }
    }

    public var accentColor: Color {
        switch self {
        case .paper:    return Color(hex: "#9E4937") // 朱砂印泥
        case .moss:     return Color(hex: "#556A48")
        case .obsidian: return Color(hex: "#C5A472") // 哑光鎏金
        case .celadon:  return Color(hex: "#486F75")
        case .amber:    return Color(hex: "#9B5934")
        case .rose:     return Color(hex: "#8F5363")
        }
    }

    public var isDark: Bool { self == .obsidian }

    public static func defaultPalette(for theme: ReaderTheme) -> QuoteCardPalette {
        switch theme {
        case .olive: return .moss
        case .malt:  return .paper
        case .slate: return .celadon
        case .fog:   return .paper
        case .dark:  return .obsidian
        }
    }
}

/// Master-level editorial quote poster: Swiss grid metadata, vertical faded book context, refined seal mark.
public struct QuoteCardCanvas: View {
    public let payload: QuoteCardPayload
    public let palette: QuoteCardPalette
    public let aspect: QuoteCardAspect
    public let showContext: Bool
    public let showNote: Bool
    public let showDate: Bool

    private let cardWidth: CGFloat = 380

    private var minHeight: CGFloat? {
        switch aspect {
        case .auto: return nil
        case .portrait: return cardWidth * 4.0 / 3.0
        case .square: return cardWidth
        }
    }

    private var formattedDate: String {
        let f = DateFormatter()
        f.dateFormat = "yyyy · MM · dd"
        return f.string(from: Date())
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

    public var body: some View {
        ZStack {
            // Archival tonal backdrop
            LinearGradient(
                colors: palette.outerGradientColors,
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )

            // Subtle top-right museum skylight wash
            RadialGradient(
                colors: [Color.white.opacity(palette.isDark ? 0.05 : 0.16), .clear],
                center: .topTrailing,
                startRadius: 12,
                endRadius: 280
            )

            VStack(alignment: .leading, spacing: 0) {
                // Top Swiss editorial micro-header
                HStack(alignment: .firstTextBaseline) {
                    Text("EXCERPT")
                        .font(.system(size: 9, weight: .semibold, design: .monospaced))
                        .tracking(2.6)
                        .foregroundStyle(palette.accentColor.opacity(0.9))
                    Spacer()
                    if showDate {
                        Text(formattedDate)
                            .font(.system(size: 9.5, weight: .regular, design: .monospaced))
                            .tracking(0.8)
                            .foregroundStyle(palette.primaryInk.opacity(0.36))
                    }
                }
                .padding(.bottom, 10)

                // Asymmetric double-weight architectural rule
                ZStack(alignment: .leading) {
                    Rectangle()
                        .fill(palette.primaryInk.opacity(0.1))
                        .frame(height: 0.5)
                    Rectangle()
                        .fill(palette.accentColor)
                        .frame(width: 24, height: 1.5)
                }
                .padding(.bottom, 24)

                // Faded preceding book context (smooth vertical fade-in from top)
                if showContext && !cleanedBefore.isEmpty {
                    Text(cleanedBefore)
                        .font(.custom("Songti SC", size: 14.5))
                        .lineSpacing(8.5)
                        .tracking(0.5)
                        .foregroundStyle(palette.primaryInk.opacity(0.34))
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .mask(
                            LinearGradient(
                                stops: [
                                    .init(color: .black.opacity(0.08), location: 0.0),
                                    .init(color: .black.opacity(0.55), location: 0.45),
                                    .init(color: .black, location: 1.0)
                                ],
                                startPoint: .top,
                                endPoint: .bottom
                            )
                        )
                        .padding(.bottom, 16)
                }

                // Hero quote — pure typographic authority, refined left hairline accent
                HStack(alignment: .top, spacing: 14) {
                    Rectangle()
                        .fill(palette.accentColor)
                        .frame(width: 2)
                        .padding(.vertical, 4)

                    Text(payload.quote.trimmingCharacters(in: .whitespacesAndNewlines))
                        .font(.custom("Songti SC", size: 20).weight(.medium))
                        .lineSpacing(11.5)
                        .tracking(0.8)
                        .foregroundStyle(palette.primaryInk)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }

                // Faded following book context (smooth vertical fade-out to bottom)
                if showContext && !cleanedAfter.isEmpty {
                    Text(cleanedAfter)
                        .font(.custom("Songti SC", size: 14.5))
                        .lineSpacing(8.5)
                        .tracking(0.5)
                        .foregroundStyle(palette.primaryInk.opacity(0.34))
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .mask(
                            LinearGradient(
                                stops: [
                                    .init(color: .black, location: 0.0),
                                    .init(color: .black.opacity(0.55), location: 0.55),
                                    .init(color: .black.opacity(0.08), location: 1.0)
                                ],
                                startPoint: .top,
                                endPoint: .bottom
                            )
                        )
                        .padding(.top, 16)
                }

                // Optional personal annotation in restrained editorial block
                if showNote && !cleanedNote.isEmpty {
                    VStack(alignment: .leading, spacing: 5) {
                        Text(L10n.t("注记", "NOTE"))
                            .font(.system(size: 9.5, weight: .semibold, design: .monospaced))
                            .tracking(1.6)
                            .foregroundStyle(palette.accentColor.opacity(0.85))
                        Text(cleanedNote)
                            .font(.system(size: 13))
                            .lineSpacing(6)
                            .tracking(0.3)
                            .foregroundStyle(palette.primaryInk.opacity(0.78))
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .padding(.vertical, 11)
                    .padding(.horizontal, 13)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(palette.primaryInk.opacity(palette.isDark ? 0.06 : 0.035), in: RoundedRectangle(cornerRadius: 4, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 4, style: .continuous)
                            .stroke(palette.primaryInk.opacity(0.08), lineWidth: 0.5)
                    )
                    .padding(.top, 20)
                }

                if minHeight != nil {
                    Spacer(minLength: 24)
                } else {
                    Spacer().frame(height: 32)
                }

                // Bottom hairline
                Rectangle()
                    .fill(palette.primaryInk.opacity(0.12))
                    .frame(height: 0.5)
                    .padding(.bottom, 16)

                // Colophon footer: book attribution + seal stamp
                HStack(alignment: .center, spacing: 14) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("《\(payload.bookTitle)》")
                            .font(.custom("Songti SC", size: 13.5).weight(.semibold))
                            .tracking(0.5)
                            .foregroundStyle(palette.primaryInk.opacity(0.92))
                            .lineLimit(2)

                        let subtitle = [cleanedAuthor, payload.chapterTitle]
                            .filter { !$0.isEmpty }
                            .joined(separator: " · ")
                        if !subtitle.isEmpty {
                            Text(subtitle)
                                .font(.system(size: 10.5))
                                .tracking(0.3)
                                .foregroundStyle(palette.primaryInk.opacity(0.48))
                                .lineLimit(1)
                        }
                    }

                    Spacer(minLength: 8)

                    // Minimalist typographic colophon seal
                    HStack(spacing: 6) {
                        Text("ECHOREAD")
                            .font(.system(size: 8, weight: .medium, design: .monospaced))
                            .tracking(1.6)
                            .foregroundStyle(palette.primaryInk.opacity(0.36))
                        Text("阅声")
                            .font(.custom("Songti SC", size: 11).weight(.semibold))
                            .foregroundStyle(palette.accentColor)
                            .padding(.horizontal, 5)
                            .padding(.vertical, 3)
                            .overlay(
                                RoundedRectangle(cornerRadius: 2, style: .continuous)
                                    .stroke(palette.accentColor.opacity(0.65), lineWidth: 0.75)
                            )
                    }
                }
            }
            .padding(.horizontal, 28)
            .padding(.vertical, 30)
            .frame(maxWidth: .infinity, minHeight: minHeight.map { max(240, $0 - 44) }, alignment: .topLeading)
            .background(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(palette.cardBackground)
                    .shadow(color: Color.black.opacity(palette.isDark ? 0.5 : 0.16), radius: 22, x: 0, y: 10)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .stroke(Color.white.opacity(palette.isDark ? 0.08 : 0.55), lineWidth: 0.5)
            )
            .padding(22)
        }
        .frame(width: cardWidth)
        .frame(minHeight: minHeight)
        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
    }
}

public struct QuoteCardSheet: View {
    public let payload: QuoteCardPayload
    public let initialTheme: ReaderTheme
    public let onDismiss: () -> Void

    @State private var palette: QuoteCardPalette
    @State private var aspect: QuoteCardAspect = .auto
    @State private var showContext: Bool
    @State private var showNote: Bool
    @State private var showDate: Bool = true
    @State private var feedbackMessage: String?

    #if !os(macOS)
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
            aspect: aspect,
            showContext: showContext,
            showNote: showNote,
            showDate: showDate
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

            Rectangle()
                .fill(initialTheme.textColor.opacity(0.1))
                .frame(height: 1)

            // Live preview area
            ScrollView {
                VStack(spacing: 14) {
                    cardView
                        .padding(.top, 16)
                        .padding(.horizontal, 16)
                        .animation(.easeInOut(duration: 0.2), value: palette)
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

            // Controls: 6 gallery palettes + aspect ratio + toggles + export actions
            VStack(spacing: 12) {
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
                                    .overlay(Circle().stroke(Color.black.opacity(0.12), lineWidth: 0.75))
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

                HStack(spacing: 10) {
                    Picker("", selection: $aspect) {
                        ForEach(QuoteCardAspect.allCases) { mode in
                            Text(mode.displayName).tag(mode)
                        }
                    }
                    .pickerStyle(.segmented)
                    .frame(maxWidth: 196)

                    Spacer(minLength: 4)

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
                }

                HStack(spacing: 10) {
                    Button {
                        copyCardImage()
                    } label: {
                        Label(L10n.t("复制图片", "Copy Image"), systemImage: "doc.on.doc")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.large)

                    Button {
                        saveOrShareCardImage()
                    } label: {
                        #if os(macOS)
                        Label(L10n.t("保存高清图片…", "Save PNG…"), systemImage: "square.and.arrow.down")
                            .frame(maxWidth: .infinity)
                        #else
                        Label(L10n.t("分享 / 存相册", "Share / Save"), systemImage: "square.and.arrow.up")
                            .frame(maxWidth: .infinity)
                        #endif
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(initialTheme.detailColor)
                    .controlSize(.large)
                }
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 14)
            .background(initialTheme.popupColor)
        }
        .foregroundStyle(initialTheme.textColor)
        .background(initialTheme.popupColor)
        .tint(initialTheme.detailColor)
        #if os(macOS)
        .frame(minWidth: 460, idealWidth: 480, minHeight: 620, idealHeight: 700)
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
        panel.nameFieldStringValue = "\(safeTitle)-阅声金句.png"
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

#if !os(macOS)
private struct ActivityShareSheet: UIViewControllerRepresentable {
    let items: [Any]

    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: items, applicationActivities: nil)
    }

    func updateUIViewController(_ uiViewController: UIActivityViewController, context: Context) {}
}
#endif
