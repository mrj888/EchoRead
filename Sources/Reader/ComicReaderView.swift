import SwiftUI
#if os(macOS)
import AppKit
#else
import UIKit
#endif

/// 专用于 CBZ / 纯图漫画与图集的原生沉浸画布（支持单页严格居中、真双页对开、鼠标滚轮直接缩放、快捷键翻页与纯黑沉浸全屏）
public struct ComicReaderView: View {
    public let imageURLs: [URL]
    @Binding public var pageIndex: Int
    @Binding public var twoUp: Bool
    @Binding public var mangaRTL: Bool
    @Binding public var isImmersiveFullscreen: Bool
    public let onSaveImage: (URL) -> Void
    public let onToggleChrome: () -> Void

    @State private var zoomScale: CGFloat = 1.0
    @State private var lastZoomScale: CGFloat = 1.0
    @State private var panOffset: CGSize = .zero
    @State private var dragStartOffset: CGSize = .zero
    @State private var wheelZoomMode: Bool = true // 默认鼠标滚轮直接缩放
    @State private var showHUD: Bool = true
    #if os(macOS)
    @State private var eventMonitor: Any? = nil
    @State private var wheelPageCooldown: Date = .distantPast
    #endif

    public init(
        imageURLs: [URL],
        pageIndex: Binding<Int>,
        twoUp: Binding<Bool>,
        mangaRTL: Binding<Bool>,
        isImmersiveFullscreen: Binding<Bool>,
        onSaveImage: @escaping (URL) -> Void,
        onToggleChrome: @escaping () -> Void
    ) {
        self.imageURLs = imageURLs
        self._pageIndex = pageIndex
        self._twoUp = twoUp
        self._mangaRTL = mangaRTL
        self._isImmersiveFullscreen = isImmersiveFullscreen
        self.onSaveImage = onSaveImage
        self.onToggleChrome = onToggleChrome
    }

    private var safeIndex: Int {
        guard !imageURLs.isEmpty else { return 0 }
        return min(max(pageIndex, 0), imageURLs.count - 1)
    }

    /// 当前要渲染的 1 页或 2 页索引（双页模式：封面第 0 页独显居中，后续 1+2、3+4… 并排对开）
    private var visiblePageIndices: [Int] {
        guard !imageURLs.isEmpty else { return [] }
        let idx = safeIndex
        if !twoUp || imageURLs.count < 2 || idx == 0 {
            return [idx]
        }
        // 对齐到奇数起始页 (1, 3, 5...)，保持实体书左右页稳定
        let first = (idx % 2 == 1) ? idx : max(1, idx - 1)
        let second = first + 1
        if second < imageURLs.count {
            return mangaRTL ? [second, first] : [first, second]
        }
        return [first]
    }

    private var pageIndicatorText: String {
        let indices = visiblePageIndices
        guard !indices.isEmpty else { return "0 / 0" }
        if indices.count == 2 {
            let lo = min(indices[0], indices[1]) + 1
            let hi = max(indices[0], indices[1]) + 1
            return "\(lo)-\(hi) / \(imageURLs.count)"
        }
        return "\(indices[0] + 1) / \(imageURLs.count)"
    }

    public var body: some View {
        GeometryReader { geo in
            ZStack {
                Color(red: 0.05, green: 0.05, blue: 0.06)
                    .ignoresSafeArea()

                // 漫画主体画布：单页严格水平+垂直居中，双页紧贴并排居中
                HStack(spacing: twoUp ? 3 : 0) {
                    ForEach(visiblePageIndices, id: \.self) { idx in
                        comicPageImage(url: imageURLs[idx])
                            .frame(
                                maxWidth: visiblePageIndices.count == 2 ? (geo.size.width - 12) / 2 : geo.size.width,
                                maxHeight: geo.size.height
                            )
                    }
                }
                .frame(width: geo.size.width, height: geo.size.height, alignment: .center)
                .scaleEffect(zoomScale)
                .offset(panOffset)
                .animation(.interactiveSpring(response: 0.22, dampingFraction: 0.86), value: zoomScale)
                .contentShape(Rectangle())
                .gesture(combinedCanvasGesture(in: geo.size))
                .onTapGesture(count: 2) {
                    toggleDoubleTapZoom()
                }
                .onTapGesture(count: 1) { location in
                    handleSingleTap(at: location, in: geo.size)
                }

                // 底部半透明漫画控制胶囊
                if showHUD || !isImmersiveFullscreen {
                    VStack {
                        Spacer()
                        comicHUD
                            .padding(.bottom, isImmersiveFullscreen ? 24 : 16)
                    }
                    .transition(.opacity)
                }
            }
            #if os(macOS)
            .onHover { hovering in
                if isImmersiveFullscreen {
                    withAnimation(.easeInOut(duration: 0.18)) { showHUD = hovering }
                }
            }
            #endif
        }
        .onChange(of: pageIndex) { _, _ in
            resetZoom()
        }
        .onChange(of: twoUp) { _, _ in
            resetZoom()
        }
        #if os(macOS)
        .onAppear { installMacEventMonitor() }
        .onDisappear { removeMacEventMonitor() }
        #endif
    }

    @ViewBuilder
    private func comicPageImage(url: URL) -> some View {
        #if os(macOS)
        if let nsImg = NSImage(contentsOf: url) {
            Image(nsImage: nsImg)
                .resizable()
                .interpolation(.high)
                .aspectRatio(contentMode: .fit)
        } else {
            ProgressView().tint(.white)
        }
        #else
        if let uiImg = UIImage(contentsOfFile: url.path) {
            Image(uiImage: uiImg)
                .resizable()
                .interpolation(.high)
                .aspectRatio(contentMode: .fit)
        } else {
            ProgressView().tint(.white)
        }
        #endif
    }

    private var comicHUD: some View {
        HStack(spacing: 10) {
            hudButton("chevron.left", help: L10n.t("上一页 (←)", "Previous Page (←)")) { stepPage(forward: mangaRTL) }
            Text(pageIndicatorText)
                .font(.system(size: 12, weight: .semibold, design: .monospaced))
                .foregroundStyle(.white.opacity(0.92))
                .frame(minWidth: 64)
            hudButton("chevron.right", help: L10n.t("下一页 (→ / Space)", "Next Page (→ / Space)")) { stepPage(forward: !mangaRTL) }

            Divider().frame(height: 16).overlay(Color.white.opacity(0.22))

            // 单页 / 真双页切换
            Button {
                twoUp.toggle()
            } label: {
                Label(twoUp ? L10n.t("双页", "Two-Page") : L10n.t("单页", "Single"), systemImage: twoUp ? "book.pages" : "doc")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(Color.white.opacity(twoUp ? 0.22 : 0.10), in: Capsule())
            }
            .buttonStyle(.plain)
            .help(L10n.t("切换单页 / 双页对开 (2)", "Toggle Single / Two-Page Spread (2)"))

            // 日漫右翻 / 左翻切换
            Button {
                mangaRTL.toggle()
            } label: {
                Text(mangaRTL ? L10n.t("右→左", "R→L") : L10n.t("左→右", "L→R"))
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(.white.opacity(0.9))
                    .padding(.horizontal, 7)
                    .padding(.vertical, 4)
                    .background(Color.white.opacity(mangaRTL ? 0.22 : 0.10), in: Capsule())
            }
            .buttonStyle(.plain)
            .help(L10n.t("切换翻页方向（左→右 / 日漫右→左）", "Toggle Reading Direction (L→R / Manga R→L)"))

            Divider().frame(height: 16).overlay(Color.white.opacity(0.22))

            // 缩放控制
            hudButton("minus.magnifyingglass", help: L10n.t("缩小 (-)", "Zoom Out (-)")) { adjustZoom(by: -0.25) }
            Button {
                resetZoom()
            } label: {
                Text("\(Int(round(zoomScale * 100)))%")
                    .font(.system(size: 11, weight: .medium, design: .monospaced))
                    .foregroundStyle(.white.opacity(0.92))
                    .frame(minWidth: 38)
            }
            .buttonStyle(.plain)
            .help(L10n.t("重置缩放 100% (0)", "Reset Zoom 100% (0)"))
            hudButton("plus.magnifyingglass", help: L10n.t("放大 (+)", "Zoom In (+)")) { adjustZoom(by: 0.25) }

            #if os(macOS)
            Divider().frame(height: 16).overlay(Color.white.opacity(0.22))

            Button {
                wheelZoomMode.toggle()
            } label: {
                Text(wheelZoomMode ? L10n.t("滚轮:缩放", "Wheel: Zoom") : L10n.t("滚轮:翻页", "Wheel: Page"))
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(.white.opacity(0.9))
                    .padding(.horizontal, 7)
                    .padding(.vertical, 4)
                    .background(Color.white.opacity(0.12), in: Capsule())
            }
            .buttonStyle(.plain)
            .help(L10n.t("切换鼠标滚轮行为：直接缩放 / 翻页", "Toggle Mouse Wheel: Zoom / Page Turn"))

            hudButton(
                isImmersiveFullscreen ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right",
                help: isImmersiveFullscreen ? L10n.t("退出沉浸全屏 (F / Esc)", "Exit Fullscreen (F / Esc)") : L10n.t("纯黑沉浸全屏 (F)", "Immersive Fullscreen (F)")
            ) {
                withAnimation(.easeInOut(duration: 0.2)) {
                    isImmersiveFullscreen.toggle()
                }
            }
            #endif

            if imageURLs.indices.contains(safeIndex) {
                hudButton("square.and.arrow.down", help: L10n.t("保存当前页图片", "Save Current Page Image")) {
                    onSaveImage(imageURLs[safeIndex])
                }
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .background(.ultraThinMaterial.opacity(0.9), in: Capsule())
        .background(Color.black.opacity(0.55), in: Capsule())
        .overlay(Capsule().stroke(Color.white.opacity(0.14), lineWidth: 0.8))
        .shadow(color: .black.opacity(0.45), radius: 14, y: 6)
    }

    private func hudButton(_ systemName: String, help: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: systemName)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(.white.opacity(0.92))
                .frame(width: 26, height: 26)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(help)
    }

    // MARK: - Gestures & Navigation

    private func combinedCanvasGesture(in size: CGSize) -> some Gesture {
        let magnify = MagnificationGesture()
            .onChanged { value in
                let next = min(max(lastZoomScale * value, 1.0), 4.0)
                zoomScale = next
                if next <= 1.02 { panOffset = .zero }
            }
            .onEnded { _ in
                lastZoomScale = zoomScale
                if zoomScale <= 1.02 { resetZoom() }
            }

        let drag = DragGesture(minimumDistance: 8)
            .onChanged { value in
                if zoomScale > 1.02 {
                    let maxX = size.width * (zoomScale - 1.0) / 2.0
                    let maxY = size.height * (zoomScale - 1.0) / 2.0
                    let nx = min(max(dragStartOffset.width + value.translation.width, -maxX), maxX)
                    let ny = min(max(dragStartOffset.height + value.translation.height, -maxY), maxY)
                    panOffset = CGSize(width: nx, height: ny)
                }
            }
            .onEnded { value in
                if zoomScale > 1.02 {
                    dragStartOffset = panOffset
                } else if abs(value.translation.width) > 48 && abs(value.translation.width) > abs(value.translation.height) * 1.2 {
                    // 未放大时左右滑动直接翻页
                    let swipedLeft = value.translation.width < 0
                    stepPage(forward: mangaRTL ? !swipedLeft : swipedLeft)
                }
            }

        return SimultaneousGesture(magnify, drag)
    }

    private func handleSingleTap(at location: CGPoint, in size: CGSize) {
        guard zoomScale <= 1.02 else {
            onToggleChrome()
            return
        }
        let ratio = location.x / max(size.width, 1)
        if ratio < 0.22 {
            stepPage(forward: mangaRTL)
        } else if ratio > 0.78 {
            stepPage(forward: !mangaRTL)
        } else {
            onToggleChrome()
        }
    }

    private func toggleDoubleTapZoom() {
        if zoomScale > 1.05 {
            resetZoom()
        } else {
            zoomScale = 1.85
            lastZoomScale = 1.85
            panOffset = .zero
            dragStartOffset = .zero
        }
    }

    private func adjustZoom(by delta: CGFloat) {
        let next = min(max(zoomScale + delta, 1.0), 4.0)
        zoomScale = next
        lastZoomScale = next
        if next <= 1.02 {
            panOffset = .zero
            dragStartOffset = .zero
        }
    }

    private func resetZoom() {
        zoomScale = 1.0
        lastZoomScale = 1.0
        panOffset = .zero
        dragStartOffset = .zero
    }

    private func stepPage(forward: Bool) {
        guard !imageURLs.isEmpty else { return }
        if !twoUp {
            let next = forward ? min(safeIndex + 1, imageURLs.count - 1) : max(safeIndex - 1, 0)
            pageIndex = next
            return
        }
        // 双页模式步进：封面 0 ↔ (1,2) ↔ (3,4)...
        if forward {
            if safeIndex == 0 {
                pageIndex = min(1, imageURLs.count - 1)
            } else {
                let first = (safeIndex % 2 == 1) ? safeIndex : max(1, safeIndex - 1)
                pageIndex = min(first + 2, imageURLs.count - 1)
            }
        } else {
            if safeIndex <= 1 {
                pageIndex = 0
            } else {
                let first = (safeIndex % 2 == 1) ? safeIndex : max(1, safeIndex - 1)
                pageIndex = max(first - 2, 0)
            }
        }
    }

    #if os(macOS)
    private func installMacEventMonitor() {
        guard eventMonitor == nil else { return }
        eventMonitor = NSEvent.addLocalMonitorForEvents(matching: [.scrollWheel, .keyDown]) { event in
            if event.type == .scrollWheel {
                // 当焦点在文本输入框时不拦截
                if let responder = NSApp.keyWindow?.firstResponder, responder is NSTextView {
                    return event
                }
                let dy = event.scrollingDeltaY
                if abs(dy) < 0.2 { return event }
                if wheelZoomMode || event.modifierFlags.contains(.command) {
                    // 默认鼠标滚轮直接平滑缩放
                    let factor: CGFloat = event.hasPreciseScrollingDeltas ? 0.004 : 0.06
                    let next = min(max(zoomScale + dy * factor, 1.0), 4.0)
                    zoomScale = next
                    lastZoomScale = next
                    if next <= 1.02 {
                        panOffset = .zero
                        dragStartOffset = .zero
                    }
                    return nil
                } else {
                    // 滚轮翻页模式（防抖 220ms）
                    let now = Date()
                    if now.timeIntervalSince(wheelPageCooldown) > 0.22 {
                        wheelPageCooldown = now
                        stepPage(forward: dy < 0)
                    }
                    return nil
                }
            }

            if event.type == .keyDown {
                if let responder = NSApp.keyWindow?.firstResponder, responder is NSTextView {
                    return event
                }
                switch event.keyCode {
                case 123: // Left arrow
                    stepPage(forward: mangaRTL)
                    return nil
                case 124: // Right arrow
                    stepPage(forward: !mangaRTL)
                    return nil
                case 49: // Space
                    let shift = event.modifierFlags.contains(.shift)
                    stepPage(forward: !shift)
                    return nil
                case 53: // Esc
                    if zoomScale > 1.05 {
                        resetZoom()
                        return nil
                    } else if isImmersiveFullscreen {
                        withAnimation(.easeInOut(duration: 0.2)) { isImmersiveFullscreen = false }
                        return nil
                    }
                default:
                    break
                }
                if let chars = event.charactersIgnoringModifiers?.lowercased() {
                    switch chars {
                    case "f":
                        withAnimation(.easeInOut(duration: 0.2)) { isImmersiveFullscreen.toggle() }
                        return nil
                    case "2":
                        twoUp.toggle()
                        return nil
                    case "+", "=":
                        adjustZoom(by: 0.25)
                        return nil
                    case "-", "_":
                        adjustZoom(by: -0.25)
                        return nil
                    case "0":
                        resetZoom()
                        return nil
                    case "a":
                        stepPage(forward: mangaRTL)
                        return nil
                    case "d":
                        stepPage(forward: !mangaRTL)
                        return nil
                    default:
                        break
                    }
                }
            }
            return event
        }
    }

    private func removeMacEventMonitor() {
        if let monitor = eventMonitor {
            NSEvent.removeMonitor(monitor)
            eventMonitor = nil
        }
    }
    #endif
}
