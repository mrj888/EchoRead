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
    public let note: String
    public let bookTitle: String
    public let author: String
    public let chapterTitle: String

    public init(quote: String, note: String = "", bookTitle: String, author: String = "", chapterTitle: String = "") {
        self.quote = quote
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

/// WeRead-inspired Morandi quote card rendered both in live preview and 3x PNG export.
public struct QuoteCardCanvas: View {
    public let payload: QuoteCardPayload
    public let theme: ReaderTheme
    public let aspect: QuoteCardAspect
    public let showNote: Bool
    public let showDate: Bool

    private let cardWidth: CGFloat = 360

    private var minHeight: CGFloat? {
        switch aspect {
        case .auto: return nil
        case .portrait: return cardWidth * 4.0 / 3.0
        case .square: return cardWidth
        }
    }

    private var formattedDate: String {
        let f = DateFormatter()
        f.dateFormat = "yyyy.MM.dd"
        return f.string(from: Date())
    }

    private var cleanedNote: String {
        payload.note.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var cleanedAuthor: String {
        let a = payload.author.trimmingCharacters(in: .whitespacesAndNewlines)
        return (a.isEmpty || a == "未知作者") ? "" : a
    }

    public var body: some View {
        ZStack {
            // Outer Morandi frame (WeRead-style soft tinted border around the paper card)
            theme.sideColor

            VStack(alignment: .leading, spacing: 0) {
                // Top decorative quote mark & date
                HStack(alignment: .top) {
                    Text("“")
                        .font(.custom("Songti SC", size: 50))
                        .foregroundStyle(theme.accent.opacity(0.68))
                        .frame(height: 30, alignment: .top)
                        .offset(x: -4, y: -6)
                    Spacer()
                    if showDate {
                        Text(formattedDate)
                            .font(.system(size: 11, weight: .regular, design: .monospaced))
                            .foregroundStyle(theme.textColor.opacity(0.45))
                    }
                }
                .padding(.bottom, 10)

                // Main quote body
                Text(payload.quote.trimmingCharacters(in: .whitespacesAndNewlines))
                    .font(.custom("Songti SC", size: 18))
                    .lineSpacing(10)
                    .tracking(0.6)
                    .foregroundStyle(theme.textColor)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)

                // Optional personal note / thought block
                if showNote && !cleanedNote.isEmpty {
                    HStack(alignment: .top, spacing: 10) {
                        RoundedRectangle(cornerRadius: 1.5)
                            .fill(theme.accent.opacity(0.75))
                            .frame(width: 2.5)
                        VStack(alignment: .leading, spacing: 4) {
                            Text(L10n.t("想法", "Note"))
                                .font(.system(size: 10.5, weight: .semibold))
                                .foregroundStyle(theme.accent)
                            Text(cleanedNote)
                                .font(.system(size: 13.5))
                                .lineSpacing(5)
                                .foregroundStyle(theme.textColor.opacity(0.84))
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    .padding(.vertical, 10)
                    .padding(.horizontal, 12)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(theme.selectedColor.opacity(0.38), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                    .padding(.top, 18)
                }

                if minHeight != nil {
                    Spacer(minLength: 20)
                } else {
                    Spacer().frame(height: 28)
                }

                // Hairline Morandi divider
                Rectangle()
                    .fill(theme.textColor.opacity(0.14))
                    .frame(height: 0.75)
                    .padding(.bottom, 14)

                // Footer: book metadata + subtle EchoRead mark
                HStack(alignment: .bottom, spacing: 12) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text("《\(payload.bookTitle)》")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(theme.textColor.opacity(0.9))
                            .lineLimit(2)

                        let subtitle = [cleanedAuthor, payload.chapterTitle]
                            .filter { !$0.isEmpty }
                            .joined(separator: " · ")
                        if !subtitle.isEmpty {
                            Text(subtitle)
                                .font(.system(size: 11))
                                .foregroundStyle(theme.textColor.opacity(0.55))
                                .lineLimit(1)
                        }
                    }

                    Spacer(minLength: 8)

                    VStack(alignment: .trailing, spacing: 1) {
                        Text("阅声")
                            .font(.custom("Songti SC", size: 12.5).weight(.semibold))
                            .foregroundStyle(theme.detailColor.opacity(0.85))
                        Text("EchoRead")
                            .font(.system(size: 9, weight: .medium, design: .rounded))
                            .tracking(0.6)
                            .foregroundStyle(theme.textColor.opacity(0.4))
                    }
                }
            }
            .padding(.horizontal, 26)
            .padding(.vertical, 28)
            .frame(maxWidth: .infinity, minHeight: minHeight.map { max(220, $0 - 36) }, alignment: .topLeading)
            .background(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill(theme.backgroundColor)
                    .shadow(color: Color.black.opacity(theme.isDark ? 0.35 : 0.08), radius: 14, x: 0, y: 6)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .stroke(theme.textColor.opacity(0.08), lineWidth: 0.75)
            )
            .padding(18)
        }
        .frame(width: cardWidth)
        .frame(minHeight: minHeight)
        .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
    }
}

public struct QuoteCardSheet: View {
    public let payload: QuoteCardPayload
    public let initialTheme: ReaderTheme
    public let onDismiss: () -> Void

    @State private var cardTheme: ReaderTheme
    @State private var aspect: QuoteCardAspect = .auto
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
        _cardTheme = State(initialValue: initialTheme)
        _showNote = State(initialValue: !payload.note.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
    }

    private var hasNote: Bool {
        !payload.note.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private var cardView: QuoteCardCanvas {
        QuoteCardCanvas(
            payload: payload,
            theme: cardTheme,
            aspect: aspect,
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
                VStack(spacing: 16) {
                    cardView
                        .padding(.top, 16)
                        .padding(.horizontal, 16)
                        .animation(.easeInOut(duration: 0.2), value: cardTheme)
                        .animation(.easeInOut(duration: 0.2), value: aspect)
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

            // Controls: 5 Morandi color swatches + aspect ratio + toggles + export actions
            VStack(spacing: 12) {
                HStack(spacing: 16) {
                    ForEach(ReaderTheme.allCases) { theme in
                        Button {
                            cardTheme = theme
                        } label: {
                            VStack(spacing: 4) {
                                Circle()
                                    .fill(
                                        LinearGradient(
                                            stops: [
                                                .init(color: theme.backgroundColor, location: 0.0),
                                                .init(color: theme.backgroundColor, location: 0.49),
                                                .init(color: theme.accent, location: 0.50),
                                                .init(color: theme.accent, location: 0.78),
                                                .init(color: theme.textColor, location: 0.79),
                                                .init(color: theme.textColor, location: 1.0)
                                            ],
                                            startPoint: .topLeading,
                                            endPoint: .bottomTrailing
                                        )
                                    )
                                    .frame(width: 26, height: 26)
                                    .overlay(Circle().stroke(theme.textColor.opacity(0.16), lineWidth: 0.75))
                                    .padding(2.5)
                                    .overlay(
                                        Circle().stroke(cardTheme == theme ? initialTheme.detailColor : .clear, lineWidth: 1.8)
                                    )
                                Text(theme.displayName)
                                    .font(.system(size: 10.5, weight: cardTheme == theme ? .semibold : .regular))
                                    .foregroundStyle(cardTheme == theme ? initialTheme.detailColor : initialTheme.textColor.opacity(0.7))
                            }
                        }
                        .buttonStyle(.plain)
                    }
                }

                HStack(spacing: 12) {
                    Picker("", selection: $aspect) {
                        ForEach(QuoteCardAspect.allCases) { mode in
                            Text(mode.displayName).tag(mode)
                        }
                    }
                    .pickerStyle(.segmented)
                    .frame(maxWidth: 210)

                    Spacer()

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
        .frame(minWidth: 440, idealWidth: 460, minHeight: 560, idealHeight: 640)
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
