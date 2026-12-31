import AVFoundation
import Combine
import EchoReadCore
import PDFKit
import SwiftData
import SwiftUI
import UniformTypeIdentifiers
#if os(macOS)
import AppKit
#else
import UIKit
#endif

private enum ReaderPanel: String, Identifiable {
    case toc
    case search
    case annotations
    case bookmarks
    case settings
    case voiceSettings
    var id: String { rawValue }
}

private enum ReaderModal: Identifiable {
    case panel(ReaderPanel)
    case noteEditor
    case quoteCard(QuoteCardPayload)
    case dictionary(DictionaryLookupItem)

    var id: String {
        switch self {
        case .panel(let p): return "panel-\(p.id)"
        case .noteEditor: return "noteEditor"
        case .quoteCard(let p): return "quoteCard-\(p.id)"
        case .dictionary(let d): return "dictionary-\(d.id)"
        }
    }
}

private struct SelectionBarSizeKey: PreferenceKey {
    static var defaultValue: CGSize = .zero
    static func reduce(value: inout CGSize, nextValue: () -> CGSize) {
        let next = nextValue()
        if next != .zero { value = next }
    }
}

private struct SearchHit: Identifiable {
    let id = UUID()
    let chapterIndex: Int
    let chapterTitle: String
    let snippet: String
}

public struct BookReaderView: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(\.scenePhase) private var scenePhase
    #if os(iOS)
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    #endif
    @ObservedObject private var settings = ReaderSettingsStore.shared
    @ObservedObject private var voicePack = OfflineVoicePackManager.shared
    @StateObject private var speech = ReaderSpeechController()
    @StateObject private var webBridge = EPUBWebBridge()

    private var isCompactLayout: Bool {
        #if os(iOS)
        return horizontalSizeClass == .compact
        #else
        return false
        #endif
    }

    public let book: BookRecord
    public let initialChapterIndex: Int?
    public let onClose: () -> Void

    private enum CompactDrawerTab: Equatable {
        case toc
        case notes
        case progress
        case theme
        case typography
    }

    @State private var epub: EPUBPublication?
    @State private var pdf: PDFDocument?
    @State private var comicImageURLs: [URL] = []
    @State private var comicTwoUp: Bool = false
    @State private var comicMangaRTL: Bool = false
    @State private var loadError: String?

    private var isComicBook: Bool { !comicImageURLs.isEmpty }
    @State private var chapterIndex: Int = 0
    @State private var pdfPageIndex: Int = 0
    @State private var scrollRatio: Double = 0
    @State private var selectedText: String = ""
    @State private var selectionRect: CGRect? = nil
    @State private var selectionBarSize: CGSize = .zero
    @State private var activeModal: ReaderModal? = nil
    @State private var inSheetEditMode = false
    @State private var inSheetQuoteCard: QuoteCardPayload? = nil
    @State private var inSheetToast: String? = nil
    @State private var compactDrawerTab: CompactDrawerTab? = nil
    @State private var compactFontStripExpanded = false
    @State private var showCompactHighlightColors = false
    @State private var screenBrightness: Double = 0.65
    @State private var tocAtBottom = false
    @State private var draftNoteText = ""
    @State private var draftHighlightColor: HighlightColor = .yellow
    @State private var draftHighlightStyle: HighlightStyle = .marker
    @State private var editingHighlight: HighlightRecord?
    @State private var showChrome = true
    @State private var showLeftRail = true
    @State private var showSpeechSettings = false
    @State private var showVoicePackImporter = false
    @State private var isTestingCustomTTS = false
    @State private var customTTSTestStatus: String? = nil
    @State private var customSleepMinutesText = ""
    @State private var sliderDragFraction: Double? = nil
    @State private var toastMessage: String?
    @State private var showMarkdownExporter = false
    @State private var exportMarkdownDoc = MarkdownExportDocument(text: "")
    @State private var estimatedChapterMinutes: Int = 1
    @State private var currentPageInChapter: Int = 1
    @State private var totalPagesInChapter: Int = 1
    @State private var spokenChapterIndex: Int = 0
    @State private var pdfOCRLines: [PDFOCRService.OCRLine] = []

    @State private var highlights: [HighlightRecord] = []
    @State private var bookmarks: [BookmarkRecord] = []
    @State private var isSelectingHighlights = false
    @State private var selectedHighlightIDs: Set<UUID> = []
    @State private var pendingDeleteHighlight: HighlightRecord?
    @State private var showBatchDeleteConfirm = false
    @State private var pendingDeleteBookmark: BookmarkRecord?
    @State private var showEditorDeleteConfirm = false
    @State private var reopenAnnotationsAfterEdit = false

    // Search state
    @State private var searchQuery = ""
    @State private var searchHits: [SearchHit] = []
    @State private var isSearching = false

    private let readingTicker = Timer.publish(every: 15, on: .main, in: .common).autoconnect()

    public init(book: BookRecord, initialChapterIndex: Int? = nil, onClose: @escaping () -> Void) {
        self.book = book
        self.initialChapterIndex = initialChapterIndex
        self.onClose = onClose
    }

    private var currentChapterTitle: String {
        if let epub, epub.chapters.indices.contains(chapterIndex) {
            return epub.chapters[chapterIndex].title
        }
        if let pdf {
            return "第 \(pdfPageIndex + 1) / \(max(pdf.pageCount, 1)) 页"
        }
        return book.title
    }

    private var chapterHighlights: [HighlightRenderItem] {
        highlights
            .filter { $0.chapterIndex == chapterIndex }
            .map {
                let decoded = HighlightColor.decode($0.color)
                return HighlightRenderItem(
                    quote: $0.quote,
                    colorRGBA: decoded.color.cssRGBA,
                    style: decoded.style.rawValue,
                    strokeColor: decoded.color.strokeHex,
                    note: $0.note
                )
            }
    }

    private func currentPageBookmark() -> BookmarkRecord? {
        if book.bookFormat == .pdf {
            return bookmarks.first { $0.pdfPage == pdfPageIndex }
        }
        let tolerance: Double = totalPagesInChapter > 1
            ? (0.45 / Double(totalPagesInChapter - 1))
            : 0.025
        return bookmarks.first {
            $0.chapterIndex == chapterIndex && abs($0.scrollOffset - scrollRatio) <= tolerance
        }
    }

    private var isCurrentLocationBookmarked: Bool {
        currentPageBookmark() != nil
    }

    private var progressPercent: Int {
        Int((computeProgressFraction() * 100).rounded())
    }

    private var isSpeechBarVisible: Bool {
        speech.state == .playing || speech.state == .paused || speech.state == .preparing || speech.errorMessage != nil
    }

    public var body: some View {
        ZStack {
            settings.theme.backgroundColor.ignoresSafeArea()

            HStack(spacing: 0) {
                if !isCompactLayout && showLeftRail && showChrome {
                    dockedLeftRail
                    Rectangle()
                        .fill(settings.theme.textColor.opacity(0.13))
                        .frame(width: 1)
                        .ignoresSafeArea()
                }

                VStack(spacing: 0) {
                    if showChrome {
                        topToolbar
                    }

                    ZStack(alignment: .bottom) {
                        readerCanvas
                            #if os(iOS)
                            .ignoresSafeArea(.keyboard, edges: .bottom)
                            #endif

                        if !selectedText.isEmpty && book.bookFormat == .epub {
                            GeometryReader { geo in
                                let pos = floatingSelectionBarPosition(in: geo.size)
                                selectionActionBar
                                    .background(
                                        GeometryReader { barGeo in
                                            Color.clear.preference(key: SelectionBarSizeKey.self, value: barGeo.size)
                                        }
                                    )
                                    .onPreferenceChange(SelectionBarSizeKey.self) { size in
                                        if size.width > 0 && size.height > 0 {
                                            selectionBarSize = size
                                        }
                                    }
                                    .position(x: pos.x, y: pos.y)
                                    .animation(.easeOut(duration: 0.14), value: selectionRect)
                            }
                            .transition(.opacity.combined(with: .scale(scale: 0.96)))
                        }

                        if let toast = toastMessage {
                            HStack(spacing: 7) {
                                Image(systemName: "checkmark.circle.fill")
                                    .font(.system(size: 13, weight: .semibold))
                                    .foregroundStyle(settings.theme.accent)
                                Text(toast)
                                    .font(.caption.weight(.medium))
                                    .foregroundStyle(settings.theme.textColor)
                            }
                            .padding(.horizontal, 15)
                            .padding(.vertical, 9)
                            .echoLiquidGlassCapsule(tint: settings.theme.sideColor, isDark: settings.theme.isDark, shadowRadius: 12)
                            .padding(.horizontal, 16)
                            .padding(.bottom, 12)
                            .transition(.move(edge: .bottom).combined(with: .opacity))
                        }
                    }

                    if isSpeechBarVisible && showChrome && !isComicBook {
                        speechPlayerBar
                    } else if showChrome && isCompactLayout {
                        bottomBar
                    }

                    if showChrome && (!isCompactLayout || isSpeechBarVisible) {
                        readingFooterBar
                    }
                }
            }
            #if os(iOS)
            .statusBarHidden(!showChrome)
            #endif
        }
        .preferredColorScheme(settings.theme == .dark ? .dark : .light)
        .onAppear {
            loadBook()
            refreshAnnotations()
            speech.nowPlayingBookTitle = book.title
            speech.nowPlayingChapterTitle = currentChapterTitle
            speech.onChapterFinished = {
                advanceChapterForSpeech()
            }
            speech.onSentenceChanged = { idx in
                book.lastSpokenChapterIndex = spokenChapterIndex
                book.lastSpokenSentenceIndex = idx
                book.lastOpenedAt = Date()
                if book.bookFormat == .pdf {
                    book.currentPDFPage = pdfPageIndex
                } else {
                    book.currentChapterIndex = spokenChapterIndex
                    if speech.totalSentences > 1 && spokenChapterIndex == chapterIndex {
                        let estimatedRatio = Double(idx) / Double(max(speech.totalSentences - 1, 1))
                        book.currentScrollOffset = max(scrollRatio, estimatedRatio)
                    } else {
                        book.currentScrollOffset = scrollRatio
                    }
                }
                book.progressFraction = computeProgressFraction()
                // Avoid flushing SQLite synchronously on MainActor every 2-3s during playback;
                // readingTicker (15s), pause/stop, resignActive, and onDisappear persist to disk.
            }
            speech.onWordProgress = { progress in
                if settings.effectivePaginated && speech.state == .playing && spokenChapterIndex == chapterIndex {
                    webBridge.updateSpokenProgress(progress)
                }
            }
            recomputeChapterEstimate()
        }
        .onReceive(readingTicker) { _ in
            book.readingSeconds += 15
            persistProgress()
        }
        #if os(macOS)
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.willTerminateNotification)) { _ in
            persistProgress()
            BookStore.syncLibraryManifestNow(context: modelContext)
        }
        #else
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.willResignActiveNotification)) { _ in
            persistProgress()
            BookStore.syncLibraryManifestNow(context: modelContext)
        }
        #endif
        .onDisappear {
            speech.stop()
            persistProgress()
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .inactive || phase == .background {
                persistProgress()
            }
        }
        .onChange(of: speech.state) { _, newState in
            if newState == .paused || newState == .idle {
                persistProgress()
            }
        }
        .background(keyboardShortcutsLayer)
        #if !os(macOS)
        .fileExporter(
            isPresented: $showMarkdownExporter,
            document: exportMarkdownDoc,
            contentType: .plainText,
            defaultFilename: "\(book.title)-阅声笔记.md"
        ) { result in
            switch result {
            case .success: showToast(L10n.t("已导出 Markdown 笔记文件", "Exported Markdown notes"))
            case .failure(let err): showToast(L10n.t("导出失败：\(err.localizedDescription)", "Export failed: \(err.localizedDescription)"))
            }
        }
        #endif
        .sheet(item: $activeModal) { modal in
            Group {
                switch modal {
                case .panel(let panel):
                    switch panel {
                    case .toc: tocSheet
                    case .search: searchSheet
                    case .annotations: annotationsSheet
                    case .bookmarks: bookmarksSheet
                    case .settings: settingsSheet
                    case .voiceSettings: voiceSettingsSheet
                    }
                case .noteEditor:
                    noteEditorSheet
                case .quoteCard(let payload):
                    QuoteCardSheet(payload: payload, initialTheme: settings.theme) {
                        activeModal = nil
                    }
                case .dictionary(let item):
                    DictionaryLookupSheet(term: item.term, theme: settings.theme) {
                        activeModal = nil
                    }
                }
            }
            .scrollContentBackground(.hidden)
            .foregroundStyle(settings.theme.textColor)
            .tint(settings.theme.detailColor)
            .preferredColorScheme(settings.theme == .dark ? .dark : .light)
            #if os(macOS)
            .frame(width: macModalWidth(for: modal), height: macModalHeight(for: modal))
            .background(settings.theme.popupColor)
            .presentationBackground(settings.theme.popupColor)
            #else
            .presentationBackground(modalPresentationBG(for: modal))
            .presentationDetents(modalDetents(for: modal))
            .presentationDragIndicator(.visible)
            #endif
        }
        .onChange(of: activeModal?.id) { oldID, newID in
            if newID == nil {
                inSheetEditMode = false
                inSheetQuoteCard = nil
                pendingDeleteHighlight = nil
                pendingDeleteBookmark = nil
                showBatchDeleteConfirm = false
                showEditorDeleteConfirm = false
                if oldID == "noteEditor" && reopenAnnotationsAfterEdit {
                    reopenAnnotationsAfterEdit = false
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
                        #if os(iOS)
                        if isCompactLayout && !isSpeechBarVisible {
                            withAnimation(EchoMotion.snappy) {
                                compactDrawerTab = .notes
                            }
                        } else {
                            activeModal = .panel(.annotations)
                        }
                        #else
                        activeModal = .panel(.annotations)
                        #endif
                    }
                }
            }
        }
    }

    #if os(macOS)
    private func macModalWidth(for modal: ReaderModal) -> CGFloat {
        switch modal {
        case .panel(.annotations):
            return inSheetQuoteCard != nil ? 620 : 500
        case .panel(.voiceSettings):
            return 520
        case .panel:
            return 480
        case .noteEditor:
            return 480
        case .quoteCard:
            return 620
        case .dictionary:
            return 480
        }
    }

    private func macModalHeight(for modal: ReaderModal) -> CGFloat {
        switch modal {
        case .panel(.annotations):
            return inSheetQuoteCard != nil ? 680 : 580
        case .panel(.voiceSettings):
            return 580
        case .panel:
            return 560
        case .noteEditor:
            return 420
        case .quoteCard:
            return 680
        case .dictionary:
            return 500
        }
    }

    private func exportNotesMarkdownMac() {
        let md = buildExportMarkdown()
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.plainText]
        panel.nameFieldStringValue = "\(book.title)-阅声笔记.md"
        panel.canCreateDirectories = true
        if panel.runModal() == .OK, let url = panel.url {
            do {
                try md.write(to: url, atomically: true, encoding: .utf8)
                let msg = isSelectingHighlights
                    ? L10n.t("已导出选中的 \(selectedHighlightIDs.count) 条笔记", "Exported \(selectedHighlightIDs.count) selected notes")
                    : L10n.t("已导出 Markdown 笔记文件", "Exported Markdown notes")
                showInSheetToast(msg)
                showToast(msg)
            } catch {
                showInSheetToast(L10n.t("导出失败：\(error.localizedDescription)", "Export failed"))
            }
        }
    }
    #else
    private func modalPresentationBG(for modal: ReaderModal) -> Color {
        switch modal {
        case .panel: return settings.theme.sideColor
        case .noteEditor, .quoteCard, .dictionary: return settings.theme.popupColor
        }
    }

    private func modalDetents(for modal: ReaderModal) -> Set<PresentationDetent> {
        switch modal {
        case .panel(.voiceSettings): return [.fraction(0.82), .large]
        case .quoteCard: return [.large]
        default: return [.medium, .large]
        }
    }
    #endif

    private func buildExportMarkdown() -> String {
        if isSelectingHighlights {
            let selected = highlights.filter { selectedHighlightIDs.contains($0.id) }
            return BookStore.exportMarkdown(for: book, highlights: selected, bookmarks: [])
        }
        return BookStore.exportMarkdown(for: book, highlights: highlights, bookmarks: bookmarks)
    }

    private var exportMenuTitle: String {
        if isSelectingHighlights {
            return L10n.t("导出已选(\(selectedHighlightIDs.count))", "Export(\(selectedHighlightIDs.count))")
        }
        return L10n.t("导出笔记", "Export")
    }

    private var isExportDisabled: Bool {
        if isSelectingHighlights {
            return selectedHighlightIDs.isEmpty
        }
        return highlights.isEmpty && bookmarks.isEmpty
    }

    private func showInSheetToast(_ message: String) {
        inSheetToast = message
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.2) {
            if inSheetToast == message { inSheetToast = nil }
        }
    }

    private func dismissModal() {
        inSheetEditMode = false
        inSheetQuoteCard = nil
        pendingDeleteHighlight = nil
        pendingDeleteBookmark = nil
        showBatchDeleteConfirm = false
        showEditorDeleteConfirm = false
        activeModal = nil
    }

    private func togglePanel(_ panel: ReaderPanel) {
        if case .panel(let current) = activeModal, current == panel {
            dismissModal()
        } else {
            inSheetEditMode = false
            inSheetQuoteCard = nil
            activeModal = .panel(panel)
        }
    }

    // MARK: - Docked Left Rail (Desktop / iPad)

    private var dockedLeftRail: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Text(book.title)
                    .font(.system(size: 15, weight: .semibold))
                    .tracking(0.5)
                    .lineLimit(1)
                    .foregroundStyle(settings.theme.textColor)
                Spacer(minLength: 4)
                toolbarIconButton("magnifyingglass", help: L10n.t("全书搜索", "Search")) { togglePanel(.search) }
                toolbarIconButton("sidebar.left", help: L10n.t("收起目录", "Collapse Sidebar")) {
                    withAnimation(EchoMotion.snappy) { showLeftRail = false }
                }
            }
            .padding(.horizontal, 14)
            .frame(height: 54)

            Rectangle()
                .fill(settings.theme.textColor.opacity(0.13))
                .frame(height: 1)
                .padding(.horizontal, 12)

            HStack {
                Text(L10n.t("目录", "CONTENTS"))
                    .font(.caption.weight(.medium))
                    .tracking(1.5)
                    .foregroundStyle(settings.theme.textColor.opacity(0.6))
                Spacer()
            }
            .padding(.horizontal, 16)
            .padding(.top, 16)
            .padding(.bottom, 8)

            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(spacing: 2) {
                        if let epub {
                            ForEach(Array(epub.chapters.enumerated()), id: \.offset) { idx, chapter in
                                Button {
                                    goToChapter(idx)
                                } label: {
                                    HStack(spacing: 10) {
                                        Text(String(format: "%02d", idx + 1))
                                            .font(.custom("Georgia", size: 11))
                                            .foregroundStyle(settings.theme.textColor.opacity(0.5))
                                            .frame(width: 22, alignment: .leading)
                                        Text(chapter.title)
                                            .font(.system(size: 13, weight: idx == chapterIndex ? .semibold : .regular))
                                            .lineLimit(2)
                                            .multilineTextAlignment(.leading)
                                            .foregroundStyle(idx == chapterIndex ? settings.theme.detailColor : settings.theme.textColor)
                                        Spacer(minLength: 4)
                                        if isSpeechBarVisible && idx == spokenChapterIndex {
                                            Image(systemName: "speaker.wave.2.fill")
                                                .font(.system(size: 10))
                                                .foregroundStyle(settings.theme.detailColor)
                                        } else if idx == chapterIndex {
                                            Circle()
                                                .fill(settings.theme.detailColor)
                                                .frame(width: 5, height: 5)
                                        }
                                    }
                                    .padding(.horizontal, 12)
                                    .padding(.vertical, 10)
                                    .background(
                                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                                            .fill(idx == chapterIndex ? settings.theme.selectedColor.opacity(0.65) : .clear)
                                    )
                                    .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                                .id(idx)
                            }
                        } else if let pdf {
                            ForEach(0..<pdf.pageCount, id: \.self) { idx in
                                Button {
                                    pdfPageIndex = idx
                                } label: {
                                    HStack {
                                        Text(L10n.t("第 \(idx + 1) 页", "Page \(idx + 1)"))
                                            .font(.system(size: 13, weight: idx == pdfPageIndex ? .semibold : .regular))
                                            .foregroundStyle(idx == pdfPageIndex ? settings.theme.detailColor : settings.theme.textColor)
                                        Spacer()
                                        if idx == pdfPageIndex {
                                            Circle().fill(settings.theme.detailColor).frame(width: 5, height: 5)
                                        }
                                    }
                                    .padding(.horizontal, 12)
                                    .padding(.vertical, 9)
                                    .background(
                                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                                            .fill(idx == pdfPageIndex ? settings.theme.selectedColor.opacity(0.65) : .clear)
                                    )
                                }
                                .buttonStyle(.plain)
                                .id(idx)
                            }
                        }
                    }
                    .padding(.horizontal, 10)
                    .padding(.bottom, 12)
                }
                .onAppear {
                    proxy.scrollTo(book.bookFormat == .pdf ? pdfPageIndex : chapterIndex, anchor: .center)
                }
            }

            Rectangle()
                .fill(settings.theme.textColor.opacity(0.13))
                .frame(height: 1)
                .padding(.horizontal, 12)

            HStack {
                Button(L10n.t("书签", "Bookmarks")) { togglePanel(.bookmarks) }
                    .buttonStyle(.plain)
                    .font(.caption.weight(.medium))
                    .foregroundStyle(settings.theme.textColor.opacity(0.85))
                Spacer()
                Button(L10n.t("笔记", "Notes")) { togglePanel(.annotations) }
                    .buttonStyle(.plain)
                    .font(.caption.weight(.medium))
                    .foregroundStyle(settings.theme.textColor.opacity(0.85))
                Spacer()
                Button(L10n.t("搜索", "Search")) { togglePanel(.search) }
                    .buttonStyle(.plain)
                    .font(.caption.weight(.medium))
                    .foregroundStyle(settings.theme.textColor.opacity(0.85))
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 12)
        }
        .frame(width: 248)
        .background(settings.theme.sideColor)
    }

    // MARK: - Top Toolbar

    private var topToolbar: some View {
        ZStack {
            HStack(spacing: isCompactLayout ? 8 : 10) {
                Button {
                    speech.stop()
                    persistProgress()
                    onClose()
                } label: {
                    if isCompactLayout {
                        Image(systemName: "chevron.left")
                            .font(.system(size: 19, weight: .semibold))
                            .frame(width: 34, height: 34)
                            .contentShape(Rectangle())
                    } else {
                        Label(L10n.t("书架", "Library"), systemImage: "chevron.left")
                            .font(.system(size: 15, weight: .semibold))
                            .padding(.horizontal, 6)
                            .padding(.vertical, 6)
                            .contentShape(Rectangle())
                    }
                }
                .buttonStyle(.plain)
                .foregroundStyle(settings.theme.textColor)

                if !isCompactLayout && !showLeftRail {
                    toolbarIconButton("sidebar.left", help: L10n.t("展开目录侧栏", "Show Sidebar")) {
                        withAnimation(EchoMotion.snappy) { showLeftRail = true }
                    }
                    Text(book.title)
                        .font(.subheadline.weight(.medium))
                        .tracking(0.4)
                        .lineLimit(1)
                        .foregroundStyle(settings.theme.textColor.opacity(0.85))
                } else if isCompactLayout {
                    Button {
                        if !isSpeechBarVisible {
                            withAnimation(EchoMotion.snappy) {
                                compactDrawerTab = (compactDrawerTab == .toc) ? nil : .toc
                                compactFontStripExpanded = false
                            }
                        } else {
                            togglePanel(.toc)
                        }
                    } label: {
                        VStack(alignment: .leading, spacing: 1) {
                            HStack(spacing: 4) {
                                Text(book.title)
                                    .font(.subheadline.weight(.semibold))
                                    .lineLimit(1)
                                    .foregroundStyle(settings.theme.textColor)
                                Image(systemName: "chevron.down")
                                    .font(.system(size: 10, weight: .semibold))
                                    .foregroundStyle(settings.theme.textColor.opacity(0.55))
                            }
                            Text(currentChapterTitle)
                                .font(.caption)
                                .lineLimit(1)
                                .foregroundStyle(settings.theme.textColor.opacity(0.65))
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }

                Spacer(minLength: 4)

                if isCompactLayout {
                    HStack(spacing: 10) {
                        toolbarIconButton("magnifyingglass", help: L10n.t("全书搜索", "Search")) { togglePanel(.search) }
                        toolbarIconButton(
                            isCurrentLocationBookmarked ? "bookmark.fill" : "bookmark",
                            tint: isCurrentLocationBookmarked ? settings.theme.detailColor : settings.theme.textColor,
                            help: L10n.t("书签", "Bookmark")
                        ) { toggleBookmark() }
                        if isSpeechBarVisible {
                            Button { togglePanel(.settings) } label: {
                                Text("Aa")
                                    .font(.custom("Georgia", size: 19))
                                    .foregroundStyle(settings.theme.textColor)
                                    .frame(width: 36, height: 34)
                                    .background(settings.theme.textColor.opacity(0.06), in: Circle())
                            }
                            .buttonStyle(EchoGlassPressButtonStyle())
                        } else {
                            toolbarIconButton(
                                speech.state == .playing ? "speaker.wave.2.fill" : "headphones",
                                tint: (speech.state == .playing || speech.state == .paused) ? settings.theme.detailColor : settings.theme.textColor,
                                help: L10n.t("听书朗读", "Listen")
                            ) {
                                toggleSpeechWithResume()
                            }
                        }
                    }
                } else {
                    HStack(spacing: 10) {
                        toolbarIconButton(
                            isCurrentLocationBookmarked ? "bookmark.fill" : "bookmark",
                            tint: isCurrentLocationBookmarked ? settings.theme.detailColor : settings.theme.textColor,
                            help: L10n.t("书签", "Bookmark")
                        ) { toggleBookmark() }
                        toolbarIconButton(
                            speech.state == .playing ? "speaker.wave.2.fill" : "headphones",
                            tint: (speech.state == .playing || speech.state == .paused) ? settings.theme.detailColor : settings.theme.textColor,
                            help: L10n.t("听书朗读", "Listen")
                        ) {
                            toggleSpeechWithResume()
                        }
                        Button { togglePanel(.settings) } label: {
                            Text("Aa")
                                .font(.custom("Georgia", size: 21))
                                .foregroundStyle(settings.theme.textColor)
                                .frame(width: 38, height: 36)
                                .background(settings.theme.textColor.opacity(0.06), in: Circle())
                                .contentShape(Circle())
                        }
                        .buttonStyle(EchoGlassPressButtonStyle())
                        .help(L10n.t("排版与配色", "Appearance"))
                    }
                }
            }

            if !isCompactLayout {
                Button {
                    withAnimation(EchoMotion.snappy) { showLeftRail.toggle() }
                } label: {
                    HStack(spacing: 6) {
                        Text(currentChapterTitle)
                            .font(.system(size: 14.5, weight: .medium))
                            .tracking(0.5)
                            .lineLimit(1)
                            .foregroundStyle(settings.theme.textColor.opacity(0.9))
                        Image(systemName: "chevron.down")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(settings.theme.textColor.opacity(0.6))
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .frame(maxWidth: 420)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(L10n.t("切换目录侧栏", "Toggle TOC Sidebar"))
            }
        }
        .padding(.horizontal, isCompactLayout ? 12 : 18)
        .frame(height: isCompactLayout ? 48 : 52)
        .echoLiquidGlassCapsule(
            tint: settings.theme.sideColor,
            isDark: settings.theme == .dark,
            shadowRadius: 10
        )
        .padding(.horizontal, isCompactLayout ? 10 : 22)
        .padding(.top, isCompactLayout ? 6 : 8)
        .padding(.bottom, 4)
    }

    private func toolbarIconButton(_ systemName: String, tint: Color? = nil, help: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: systemName)
                .font(.system(size: 17.5, weight: .medium))
                .foregroundStyle(tint ?? settings.theme.textColor)
                .frame(width: 36, height: 36)
                .background(settings.theme.textColor.opacity(0.06), in: Circle())
                .contentShape(Circle())
        }
        .buttonStyle(EchoGlassPressButtonStyle())
        .help(help)
    }

    // MARK: - Main Reader Canvas

    @ViewBuilder
    private var readerCanvas: some View {
        if let loadError {
            ContentUnavailableView(L10n.t("无法打开书籍", "Unable to Open Book"), systemImage: "exclamationmark.triangle", description: Text(loadError))
        } else if isComicBook {
            ComicReaderView(
                imageURLs: comicImageURLs,
                pageIndex: Binding(
                    get: { chapterIndex },
                    set: { newVal in
                        if newVal != chapterIndex {
                            chapterIndex = newVal
                            persistProgress()
                        }
                    }
                ),
                twoUp: $comicTwoUp,
                mangaRTL: $comicMangaRTL,
                isImmersiveFullscreen: Binding(
                    get: { !showChrome },
                    set: { showChrome = !$0 }
                ),
                onSaveImage: { url in saveBookImage(from: url.absoluteString) },
                onToggleChrome: {
                    withAnimation(EchoMotion.snappy) {
                        showChrome.toggle()
                    }
                }
            )
        } else if let epub, epub.chapters.indices.contains(chapterIndex) {
            let chapterURL = epub.root.appendingPathComponent(epub.chapters[chapterIndex].resource)
            EPUBReaderWebView(
                url: chapterURL,
                root: epub.root,
                style: ReaderStyleSnapshot(settings: settings),
                highlights: chapterHighlights,
                spokenSentence: speech.currentSentence,
                initialScrollRatio: scrollRatio,
                bridge: webBridge,
                onSelectionChanged: { text, rect in
                    selectedText = text
                    selectionRect = text.isEmpty ? nil : rect
                },
                onScrollRatioChanged: { ratio in
                    scrollRatio = ratio
                    persistProgress()
                },
                onContextAction: { action in
                    switch action {
                    case .readFromHere(let snippet):
                        selectedText = ""
                        webBridge.clearSelection()
                        spokenChapterIndex = chapterIndex
                        speech.nowPlayingChapterTitle = currentChapterTitle
                        speech.start(text: currentReadableText(), startingAtSnippet: snippet)
                    case .highlight(let quote, let color, let style):
                        settings.highlightStyle = style
                        addHighlight(quote: quote, note: "", color: color, style: style)
                        selectedText = ""
                        webBridge.clearSelection()
                    case .annotate(let quote):
                        selectedText = quote
                        openNoteEditor(forQuote: quote)
                    case .tapHighlight(let quote):
                        openNoteEditor(forQuote: quote)
                    case .toggleChrome:
                        withAnimation(EchoMotion.snappy) {
                            showChrome.toggle()
                        }
                    case .pageInfo(let cur, let tot):
                        currentPageInChapter = cur
                        totalPagesInChapter = tot
                    case .chapterBoundary(let forward):
                        if forward {
                            goToChapter(chapterIndex + 1, scroll: 0)
                        } else if chapterIndex > 0 {
                            goToChapter(chapterIndex - 1, scroll: 1.0)
                        }
                    case .toggleSpeech:
                        toggleSpeechWithResume()
                    case .saveImage(let src):
                        saveBookImage(from: src)
                    case .shareQuoteCard(let quote):
                        openQuoteCard(forQuote: quote)
                    case .lookupDictionary(let term):
                        openDictionaryLookup(for: term)
                    case .navigateToResource(let relPath, _):
                        let targetLower = relPath.removingPercentEncoding?.lowercased() ?? relPath.lowercased()
                        let targetBase = (targetLower as NSString).lastPathComponent
                        if let idx = epub.chapters.firstIndex(where: { ch in
                            let r = ch.resource.lowercased()
                            return r == targetLower || r.hasSuffix("/" + targetLower) || (r as NSString).lastPathComponent == targetBase
                        }) {
                            goToChapter(idx, scroll: 0)
                        }
                    }
                }
            )
        } else if let pdf {
            InteractivePDFView(
                document: pdf,
                pageIndex: $pdfPageIndex,
                twoUp: settings.pageLayout == .double,
                paginated: settings.effectivePaginated,
                spokenSentence: speech.currentSentence,
                spokenPageIndex: spokenChapterIndex,
                sentenceProgressRatio: Double(speech.currentIndex) / Double(max(speech.totalSentences, 1)),
                spotlightEnabled: settings.speechSpotlightMode,
                theme: settings.theme,
                ocrLines: pdfOCRLines,
                onAction: { action in
                    handlePDFContextAction(action, in: pdf)
                }
            )
            .onChange(of: pdfPageIndex) { _, _ in
                persistProgress()
            }
        } else {
            ProgressView(L10n.t("正在加载书籍…", "Loading book…"))
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    // MARK: - Selection Floating Action Bar

    /// 智能计算划词功能条锚点：
    /// - macOS：优先贴在选区**下方**（让豆包/PopClip/Bob 等第三方工具条自然显示在选区上方，上下分离互不遮挡）
    /// - iOS：优先贴在选区**上方**（避开系统拷贝/查询/翻译气泡在选区下方的位置，上下分离互不遮挡）
    private func floatingSelectionBarPosition(in container: CGSize) -> CGPoint {
        let barW = selectionBarSize.width > 0 ? selectionBarSize.width : (isCompactLayout ? 316 : 580)
        let barH = selectionBarSize.height > 0 ? selectionBarSize.height : (isCompactLayout ? 60 : 44)
        let edgePadX: CGFloat = isCompactLayout ? 10 : 16
        let edgePadY: CGFloat = 12

        guard let rect = selectionRect, container.width > 0, container.height > 0 else {
            return CGPoint(
                x: container.width / 2,
                y: max(barH / 2 + edgePadY, container.height - barH / 2 - 14)
            )
        }

        let minX = min(container.width / 2, barW / 2 + edgePadX)
        let maxX = max(container.width / 2, container.width - barW / 2 - edgePadX)
        let clampedX = min(max(rect.midX, minX), maxX)

        let minY = barH / 2 + edgePadY
        let maxY = max(minY, container.height - barH / 2 - edgePadY)

        let desiredY: CGFloat
        if isCompactLayout {
            // iOS 已屏蔽多余的系统白底编辑菜单（保留选词手柄），阅声深色 6 键气泡优先贴在选区上方，靠顶时自动翻到下方，零重叠
            let aboveY = rect.minY - 18 - barH / 2
            if aboveY >= minY {
                desiredY = aboveY
            } else {
                desiredY = min(rect.maxY + 22 + barH / 2, maxY)
            }
        } else {
            // macOS：优先放在选区下方，让豆包/PopClip 等第三方划词栏稳居选区上方
            let belowY = rect.maxY + 14 + barH / 2
            if belowY <= maxY {
                desiredY = belowY
            } else {
                // 选区贴近窗口底边时，翻到选区上方并留出第三方工具栏高度
                let aboveWithClearanceY = rect.minY - 58 - barH / 2
                desiredY = aboveWithClearanceY >= minY ? aboveWithClearanceY : max(minY, rect.minY - 14 - barH / 2)
            }
        }

        return CGPoint(x: clampedX, y: min(max(desiredY, minY), maxY))
    }

    private var selectionActionBar: some View {
        Group {
            if isCompactLayout {
                VStack(spacing: 8) {
                    if showCompactHighlightColors {
                        HStack(spacing: 14) {
                            ForEach(HighlightColor.allCases) { color in
                                Button {
                                    addHighlight(quote: selectedText, note: "", color: color, style: .marker)
                                    selectedText = ""
                                    showCompactHighlightColors = false
                                    webBridge.clearSelection()
                                } label: {
                                    Circle()
                                        .fill(color.swiftUIColor)
                                        .frame(width: 24, height: 24)
                                        .overlay(Circle().stroke(.white.opacity(0.8), lineWidth: 1.5))
                                }
                                .buttonStyle(.plain)
                            }
                            Divider().frame(height: 16).overlay(.white.opacity(0.2))
                            Button {
                                addHighlight(quote: selectedText, note: "", color: .blue, style: .underline)
                                selectedText = ""
                                showCompactHighlightColors = false
                                webBridge.clearSelection()
                            } label: {
                                Label(L10n.t("直线", "Line"), systemImage: "underline")
                                    .font(.caption.weight(.medium))
                                    .foregroundStyle(.white)
                            }
                            .buttonStyle(.plain)
                            Button {
                                addHighlight(quote: selectedText, note: "", color: .pink, style: .wavy)
                                selectedText = ""
                                showCompactHighlightColors = false
                                webBridge.clearSelection()
                            } label: {
                                Label(L10n.t("波浪", "Wavy"), systemImage: "water.waves")
                                    .font(.caption.weight(.medium))
                                    .foregroundStyle(.white)
                            }
                            .buttonStyle(.plain)
                        }
                        .padding(.horizontal, 16)
                        .padding(.vertical, 9)
                        .background(Color(red: 0.17, green: 0.17, blue: 0.18).opacity(0.96), in: Capsule())
                        .shadow(color: .black.opacity(0.24), radius: 10, y: 4)
                    }

                    // 微信读书风格：紧贴选区的深色极简 6 键气泡
                    HStack(spacing: 2) {
                        compactBubbleAction(L10n.t("复制", "Copy"), icon: "doc.on.doc") {
                            copyToClipboard(selectedText)
                            selectedText = ""
                            showCompactHighlightColors = false
                            webBridge.clearSelection()
                            showToast(L10n.t("已复制选中文字", "Copied"))
                        }
                        compactBubbleAction(L10n.t("划线", "Mark"), icon: "character.textbox", active: showCompactHighlightColors) {
                            withAnimation(EchoMotion.micro) {
                                showCompactHighlightColors.toggle()
                            }
                        }
                        compactBubbleAction(L10n.t("写想法", "Note"), icon: "square.and.pencil") {
                            showCompactHighlightColors = false
                            openNoteEditor(forQuote: selectedText)
                        }
                        compactBubbleAction(L10n.t("分享", "Card"), icon: "photo.artframe") {
                            showCompactHighlightColors = false
                            openQuoteCard(forQuote: selectedText)
                        }
                        compactBubbleAction(L10n.t("查词", "Look"), icon: "magnifyingglass") {
                            showCompactHighlightColors = false
                            openDictionaryLookup(for: selectedText)
                        }
                        compactBubbleAction(L10n.t("听当前", "Speak"), icon: "headphones") {
                            let snippet = selectedText
                            selectedText = ""
                            showCompactHighlightColors = false
                            webBridge.clearSelection()
                            spokenChapterIndex = chapterIndex
                            speech.nowPlayingChapterTitle = currentChapterTitle
                            speech.start(text: currentReadableText(), startingAtSnippet: snippet)
                        }
                    }
                    .padding(.horizontal, 8)
                    .padding(.vertical, 8)
                    .background(Color(red: 0.17, green: 0.17, blue: 0.18).opacity(0.96), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).stroke(.white.opacity(0.08), lineWidth: 0.75))
                    .shadow(color: .black.opacity(0.28), radius: 12, y: 5)
                }
                .onChange(of: selectedText) { _, newVal in
                    if newVal.isEmpty { showCompactHighlightColors = false }
                }
            } else {
                HStack(spacing: 10) {
                    ForEach(HighlightColor.allCases) { color in
                        Button {
                            addHighlight(quote: selectedText, note: "", color: color, style: .marker)
                            selectedText = ""
                            webBridge.clearSelection()
                        } label: {
                            Circle()
                                .fill(color.swiftUIColor)
                                .frame(width: 24, height: 24)
                                .overlay(Circle().stroke(.white.opacity(0.75), lineWidth: 1.5))
                                .padding(2)
                                .contentShape(Circle())
                        }
                        .buttonStyle(EchoGlassPressButtonStyle())
                        .help(L10n.t("\(color.displayName)涂色", "\(color.displayName) Highlight"))
                    }

                    Divider().frame(height: 20)

                    Button {
                        addHighlight(quote: selectedText, note: "", color: .blue, style: .underline)
                        selectedText = ""
                        webBridge.clearSelection()
                    } label: {
                        Label(L10n.t("直线", "Line"), systemImage: "underline")
                            .font(.system(size: 13.5, weight: .medium))
                            .padding(.horizontal, 6)
                            .padding(.vertical, 5)
                            .contentShape(Capsule())
                    }
                    .buttonStyle(EchoGlassPressButtonStyle())
                    .help(L10n.t("在文字底部画直线", "Underline"))

                    Button {
                        addHighlight(quote: selectedText, note: "", color: .pink, style: .wavy)
                        selectedText = ""
                        webBridge.clearSelection()
                    } label: {
                        Label(L10n.t("波浪", "Wavy"), systemImage: "water.waves")
                            .font(.system(size: 13.5, weight: .medium))
                            .padding(.horizontal, 6)
                            .padding(.vertical, 5)
                            .contentShape(Capsule())
                    }
                    .buttonStyle(EchoGlassPressButtonStyle())
                    .help(L10n.t("在文字底部画波浪线", "Wavy Underline"))

                    Divider().frame(height: 20)

                    Button {
                        openNoteEditor(forQuote: selectedText)
                    } label: {
                        Label(L10n.t("批注/评论", "Note"), systemImage: "square.and.pencil")
                            .font(.system(size: 13.5, weight: .medium))
                            .padding(.horizontal, 6)
                            .padding(.vertical, 5)
                            .contentShape(Capsule())
                    }
                    .buttonStyle(EchoGlassPressButtonStyle())

                    Button {
                        let snippet = selectedText
                        selectedText = ""
                        webBridge.clearSelection()
                        spokenChapterIndex = chapterIndex
                        speech.nowPlayingChapterTitle = currentChapterTitle
                        speech.start(text: currentReadableText(), startingAtSnippet: snippet)
                    } label: {
                        Label(L10n.t("从这里朗读", "Speak Here"), systemImage: "play.fill")
                            .font(.system(size: 13.5, weight: .medium))
                            .padding(.horizontal, 6)
                            .padding(.vertical, 5)
                            .contentShape(Capsule())
                    }
                    .buttonStyle(EchoGlassPressButtonStyle())

                    Button {
                        openDictionaryLookup(for: selectedText)
                    } label: {
                        Label(L10n.t("查词", "Look Up"), systemImage: "book.closed")
                            .font(.system(size: 13.5, weight: .medium))
                            .padding(.horizontal, 6)
                            .padding(.vertical, 5)
                            .contentShape(Capsule())
                    }
                    .buttonStyle(EchoGlassPressButtonStyle())

                    Button {
                        openQuoteCard(forQuote: selectedText)
                    } label: {
                        Label(L10n.t("金句卡片", "Quote Card"), systemImage: "photo.artframe")
                            .font(.system(size: 13.5, weight: .medium))
                            .padding(.horizontal, 6)
                            .padding(.vertical, 5)
                            .contentShape(Capsule())
                    }
                    .buttonStyle(EchoGlassPressButtonStyle())

                    Button {
                        copyToClipboard(selectedText)
                        selectedText = ""
                        webBridge.clearSelection()
                        showToast(L10n.t("已复制选中文字", "Copied selection"))
                    } label: {
                        Label(L10n.t("复制", "Copy"), systemImage: "doc.on.doc")
                            .font(.system(size: 13.5, weight: .medium))
                            .padding(.horizontal, 6)
                            .padding(.vertical, 5)
                            .contentShape(Capsule())
                    }
                    .buttonStyle(EchoGlassPressButtonStyle())
                }
                .padding(.horizontal, 18)
                .padding(.vertical, 11)
                .foregroundStyle(settings.theme.textColor)
                .echoLiquidGlassCapsule(
                    tint: settings.theme.popupColor,
                    isDark: settings.theme == .dark,
                    shadowRadius: 14
                )
            }
        }
    }

    // MARK: - Docked Speech Player Bar

    private var speechSpeedMenu: some View {
        Menu {
            ForEach([Float(0.75), 1.0, 1.25, 1.5, 1.75, 2.0], id: \.self) { rate in
                Button("\(String(format: "%.2gx", rate))") { speech.speedMultiplier = rate }
            }
        } label: {
            Text(isCompactLayout ? L10n.t("语速 \(String(format: "%.2gx", speech.speedMultiplier))", "Speed \(String(format: "%.2gx", speech.speedMultiplier))") : "\(String(format: "%.2gx", speech.speedMultiplier))")
                .font(.caption.weight(.medium))
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .background(.secondary.opacity(0.14), in: Capsule())
        }
    }

    private var speechVoiceMenu: some View {
        Menu {
            if SherpaOnnxOfflineTTS.isRuntimeAvailable {
                if voicePack.status.isInstalled {
                    Button {
                        speech.selectedVoiceIdentifier = OfflineVoicePackManager.femaleVoiceID
                    } label: {
                        HStack {
                            Text(L10n.t("阅声离线 · 温润女声（自然）", "EchoRead Offline · Female"))
                            if speech.selectedVoiceIdentifier == OfflineVoicePackManager.femaleVoiceID { Image(systemName: "checkmark") }
                        }
                    }
                    Button {
                        speech.selectedVoiceIdentifier = OfflineVoicePackManager.maleVoiceID
                    } label: {
                        HStack {
                            Text(L10n.t("阅声离线 · 沉稳男声（自然）", "EchoRead Offline · Male"))
                            if speech.selectedVoiceIdentifier == OfflineVoicePackManager.maleVoiceID { Image(systemName: "checkmark") }
                        }
                    }
                    Divider()
                } else {
                    Button {
                        togglePanel(.voiceSettings)
                    } label: {
                        Label(L10n.t("下载阅声离线自然人声（1男1女）…", "Download Offline Natural Voices…"), systemImage: "arrow.down.circle")
                    }
                    Divider()
                }
            }

            if speech.customTTSConfig.isConfigured {
                ForEach(speech.customTTSConfig.parsedVoices, id: \.self) { vName in
                    let vid = CustomTTSClient.voiceID(for: vName)
                    Button {
                        speech.selectedVoiceIdentifier = vid
                    } label: {
                        HStack {
                            Text(L10n.t("自定义接口 · \(vName)", "Custom API · \(vName)"))
                            if speech.selectedVoiceIdentifier == vid { Image(systemName: "checkmark") }
                        }
                    }
                }
                Divider()
            }

            Button {
                togglePanel(.voiceSettings)
            } label: {
                Label(L10n.t("语音包与自定义接口设置…", "Voice Pack & Custom TTS…"), systemImage: "slider.horizontal.3")
            }
            Divider()

            Button {
                speech.selectedVoiceIdentifier = ""
            } label: {
                HStack {
                    Text(L10n.t("系统自动优选（中文书不切英文）", "System Auto (Match Book Language)"))
                    if speech.selectedVoiceIdentifier.isEmpty { Image(systemName: "checkmark") }
                }
            }
            Divider()
            let voices = ReaderSpeechController.curatedVoices()
            if !voices.contains(where: { $0.language.hasPrefix("zh") }) {
                Text(L10n.t("未检测到已下载的高品质中文人声", "No downloaded high-quality voices found"))
                Text(L10n.t("请到系统「设置 → 辅助功能 → 朗读内容 → 声音 → 中文」免费下载 悦 / 丽莲 / 翰", "Download free Apple voices in System Settings → Accessibility → Spoken Content → Voices"))
                Divider()
            }
            ForEach(voices) { voice in
                Button {
                    speech.selectedVoiceIdentifier = voice.id
                } label: {
                    HStack {
                        Text(voice.displayName)
                        if speech.selectedVoiceIdentifier == voice.id { Image(systemName: "checkmark") }
                    }
                }
            }
        } label: {
            Label(L10n.t("音色", "Voice"), systemImage: "waveform")
                .font(.caption.weight(.medium))
                .padding(.horizontal, isCompactLayout ? 10 : 0)
                .padding(.vertical, isCompactLayout ? 5 : 0)
                .background(isCompactLayout ? AnyShapeStyle(.secondary.opacity(0.14)) : AnyShapeStyle(.clear), in: Capsule())
        }
    }

    private var speechSleepMenu: some View {
        Menu {
            ForEach(SleepTimerOption.allCases) { opt in
                Button(opt.label) { speech.sleepOption = opt }
            }
        } label: {
            Group {
                if let rem = speech.sleepRemainingSeconds {
                    Label("\(rem / 60):\(String(format: "%02d", rem % 60))", systemImage: "moon.zzz")
                        .font(.caption.monospacedDigit())
                } else if speech.sleepOption == .endOfChapter {
                    Label(L10n.t("本章结束", "End of Ch."), systemImage: "moon.zzz")
                        .font(.caption)
                } else if isCompactLayout {
                    Label(L10n.t("定时", "Sleep"), systemImage: "moon.zzz")
                        .font(.caption.weight(.medium))
                } else {
                    Image(systemName: "moon.zzz")
                }
            }
            .padding(.horizontal, isCompactLayout ? 10 : 0)
            .padding(.vertical, isCompactLayout ? 5 : 0)
            .background(isCompactLayout ? AnyShapeStyle(.secondary.opacity(0.14)) : AnyShapeStyle(.clear), in: Capsule())
        }
    }

    private var speechPlayerBar: some View {
        VStack(spacing: isCompactLayout ? 10 : 8) {
            if let err = speech.errorMessage {
                HStack(spacing: 8) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundStyle(.orange)
                    Text(err)
                        .font(.caption)
                        .lineLimit(2)
                    Spacer()
                    if isCompactLayout {
                        Button { speech.stop() } label: {
                            Image(systemName: "xmark.circle.fill")
                                .foregroundStyle(.secondary)
                        }
                        .buttonStyle(.plain)
                    }
                }
            } else if isCompactLayout && !speech.currentSentence.isEmpty {
                HStack(alignment: .top, spacing: 8) {
                    Button {
                        jumpToSpokenLocation()
                    } label: {
                        HStack(spacing: 6) {
                            if speech.state == .preparing {
                                ProgressView().controlSize(.mini)
                            }
                            Text(speech.currentSentence)
                                .font(.caption)
                                .lineLimit(2)
                                .multilineTextAlignment(.leading)
                                .frame(maxWidth: .infinity, minHeight: 34, maxHeight: 34, alignment: .topLeading)
                                .foregroundStyle(.secondary)
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help(L10n.t("点击回到正在朗读的位置", "Jump to current spoken sentence"))

                    if isCompactLayout {
                        Button { speech.stop() } label: {
                            Image(systemName: "xmark.circle.fill")
                                .font(.system(size: 18))
                                .foregroundStyle(.secondary)
                        }
                        .buttonStyle(.plain)
                    }
                }
            }

            if isCompactLayout {
                HStack(spacing: 12) {
                    Text("\(speech.currentIndex + 1)/\(max(speech.totalSentences, 1))")
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(.secondary)
                        .frame(minWidth: 42, alignment: .leading)

                    Spacer()

                    Button { speech.previousSentence() } label: {
                        Image(systemName: "backward.fill")
                            .font(.system(size: 18, weight: .medium))
                            .frame(width: 36, height: 36)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)

                    Button {
                        toggleSpeechWithResume()
                    } label: {
                        Image(systemName: (speech.state == .playing || speech.state == .preparing) ? "pause.circle.fill" : "play.circle.fill")
                            .font(.system(size: 42))
                            .foregroundStyle(settings.theme.detailColor)
                            .frame(width: 48, height: 48)
                            .contentShape(Circle())
                    }
                    .buttonStyle(.plain)

                    Button { speech.nextSentence() } label: {
                        Image(systemName: "forward.fill")
                            .font(.system(size: 18, weight: .medium))
                            .frame(width: 36, height: 36)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)

                    Spacer()

                    Button {
                        jumpToSpokenLocation()
                    } label: {
                        Label(L10n.t("定位", "Locate"), systemImage: "location.fill")
                            .font(.caption.weight(.medium))
                            .padding(.horizontal, 9)
                            .padding(.vertical, 5)
                            .background(settings.theme.detailColor.opacity(0.14), in: Capsule())
                            .foregroundStyle(settings.theme.detailColor)
                    }
                    .buttonStyle(.plain)
                }

                HStack(spacing: 10) {
                    speechSpeedMenu
                    Spacer()
                    speechVoiceMenu
                    Spacer()
                    speechSleepMenu
                }
            } else {
                HStack(spacing: 18) {
                    Button {
                        jumpToSpokenLocation()
                    } label: {
                        Label(L10n.t("回到朗读处", "Locate"), systemImage: "location.fill")
                            .font(.system(size: 14, weight: .medium))
                            .foregroundStyle(settings.theme.textColor.opacity(0.9))
                            .padding(.horizontal, 12)
                            .padding(.vertical, 7)
                            .background(settings.theme.textColor.opacity(0.06), in: Capsule())
                            .contentShape(Capsule())
                    }
                    .buttonStyle(EchoGlassPressButtonStyle())
                    .help(L10n.t("定位到当前朗读所在页", "Jump to Spoken Location"))

                    Button { speech.previousSentence() } label: {
                        Image(systemName: "backward.end.fill")
                            .font(.system(size: 17, weight: .medium))
                            .foregroundStyle(settings.theme.textColor.opacity(0.88))
                            .frame(width: 36, height: 36)
                            .background(settings.theme.textColor.opacity(0.05), in: Circle())
                            .contentShape(Circle())
                    }
                    .buttonStyle(EchoGlassPressButtonStyle())
                    .help(L10n.t("上一句", "Previous Sentence"))

                    Button {
                        toggleSpeechWithResume()
                    } label: {
                        ZStack {
                            Circle()
                                .fill(settings.theme.detailColor)
                                .frame(width: 46, height: 46)
                                .shadow(color: settings.theme.detailColor.opacity(0.3), radius: 6, y: 2)
                            Image(systemName: (speech.state == .playing || speech.state == .preparing) ? "pause.fill" : "play.fill")
                                .font(.system(size: 18, weight: .semibold))
                                .foregroundStyle(settings.theme.backgroundColor)
                                .offset(x: (speech.state == .playing || speech.state == .preparing) ? 0 : 1.5)
                        }
                        .contentShape(Circle())
                    }
                    .buttonStyle(EchoGlassPressButtonStyle())
                    .help(speech.state == .playing ? L10n.t("暂停", "Pause") : L10n.t("播放", "Play"))

                    Button { speech.nextSentence() } label: {
                        Image(systemName: "forward.end.fill")
                            .font(.system(size: 17, weight: .medium))
                            .foregroundStyle(settings.theme.textColor.opacity(0.88))
                            .frame(width: 36, height: 36)
                            .background(settings.theme.textColor.opacity(0.05), in: Circle())
                            .contentShape(Circle())
                    }
                    .buttonStyle(EchoGlassPressButtonStyle())
                    .help(L10n.t("下一句", "Next Sentence"))

                    Menu {
                        ForEach([Float(0.75), 1.0, 1.25, 1.5, 1.75, 2.0], id: \.self) { rate in
                            Button {
                                speech.speedMultiplier = rate
                            } label: {
                                HStack {
                                    Text("\(String(format: "%.2gx", rate))")
                                    if abs(speech.speedMultiplier - rate) < 0.01 { Image(systemName: "checkmark") }
                                }
                            }
                        }
                    } label: {
                        Text("\(String(format: "%.2gx", speech.speedMultiplier))")
                            .font(.system(size: 14.5, weight: .semibold).monospacedDigit())
                            .foregroundStyle(settings.theme.textColor.opacity(0.9))
                            .padding(.horizontal, 10)
                            .frame(minWidth: 44, minHeight: 34)
                            .background(settings.theme.textColor.opacity(0.06), in: Capsule())
                            .contentShape(Capsule())
                    }
                    .menuStyle(.borderlessButton)
                    .menuIndicator(.hidden)
                    .fixedSize()
                    .help(L10n.t("调节朗读语速", "Playback Speed"))

                    Button {
                        showSpeechSettings.toggle()
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: "slider.horizontal.3")
                                .font(.system(size: 17, weight: .medium))
                            if let rem = speech.sleepRemainingSeconds {
                                Text("\(rem / 60):\(String(format: "%02d", rem % 60))")
                                    .font(.system(size: 12.5, weight: .medium).monospacedDigit())
                            }
                        }
                        .foregroundStyle(showSpeechSettings || speech.sleepRemainingSeconds != nil || speech.sleepOption == .endOfChapter ? settings.theme.detailColor : settings.theme.textColor.opacity(0.88))
                        .padding(.horizontal, 9)
                        .frame(minWidth: 36, minHeight: 36)
                        .background(settings.theme.textColor.opacity(0.05), in: Capsule())
                        .contentShape(Capsule())
                    }
                    .buttonStyle(EchoGlassPressButtonStyle())
                    .help(L10n.t("听书设置（音色 / 定时停止）", "Audiobook Settings (Voice / Sleep Timer)"))
                    .popover(isPresented: $showSpeechSettings, arrowEdge: .top) {
                        speechSettingsPopover
                    }

                    Button { speech.stop() } label: {
                        Image(systemName: "xmark")
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(settings.theme.textColor.opacity(0.78))
                            .frame(width: 34, height: 34)
                            .background(settings.theme.textColor.opacity(0.05), in: Circle())
                            .contentShape(Circle())
                    }
                    .buttonStyle(EchoGlassPressButtonStyle())
                    .help(L10n.t("关闭听书", "Stop Listening"))
                }
            }
        }
        .padding(.horizontal, isCompactLayout ? 14 : 20)
        .padding(.vertical, isCompactLayout ? 10 : 10)
        .echoLiquidGlass(
            in: RoundedRectangle(cornerRadius: isCompactLayout ? 22 : 999, style: .continuous),
            tint: settings.theme.sideColor,
            isDark: settings.theme == .dark,
            shadowRadius: 14
        )
        .padding(.horizontal, isCompactLayout ? 10 : 22)
        .padding(.bottom, isCompactLayout ? 6 : 10)
    }

    private var speechSettingsPopover: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text(L10n.t("听书设置", "Audiobook Settings"))
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(settings.theme.textColor)
                Spacer()
                Button { showSpeechSettings = false } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(settings.theme.textColor.opacity(0.6))
                }
                .buttonStyle(.plain)
            }

            HStack {
                Text(L10n.t("音色", "Voice"))
                    .font(.system(size: 13))
                    .foregroundStyle(settings.theme.textColor.opacity(0.85))
                Spacer()
                Picker("", selection: $speech.selectedVoiceIdentifier) {
                    if SherpaOnnxOfflineTTS.isRuntimeAvailable && voicePack.status.isInstalled {
                        Text(L10n.t("阅声离线 · 温润女声", "Offline · Female")).tag(OfflineVoicePackManager.femaleVoiceID)
                        Text(L10n.t("阅声离线 · 沉稳男声", "Offline · Male")).tag(OfflineVoicePackManager.maleVoiceID)
                    }
                    if speech.customTTSConfig.isConfigured {
                        ForEach(speech.customTTSConfig.parsedVoices, id: \.self) { vName in
                            Text(L10n.t("自定义接口 · \(vName)", "Custom · \(vName)")).tag(CustomTTSClient.voiceID(for: vName))
                        }
                    }
                    Text(L10n.t("系统自动优选", "System Auto")).tag("")
                    ForEach(ReaderSpeechController.curatedVoices()) { voice in
                        Text(voice.displayName).tag(voice.id)
                    }
                }
                .labelsHidden()
                .frame(maxWidth: 190)
            }

            Button {
                showSpeechSettings = false
                togglePanel(.voiceSettings)
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "waveform.badge.mic")
                        .font(.system(size: 12, weight: .medium))
                    Text(voicePack.status.isInstalled
                         ? L10n.t("管理离线语音包 · 自定义 TTS 接口", "Manage Offline Voices & Custom TTS")
                         : L10n.t("下载阅声离线自然人声（1男1女）· 自定义 TTS", "Download Offline Voices & Custom TTS"))
                        .font(.caption.weight(.medium))
                    Spacer()
                    Image(systemName: "chevron.right")
                        .font(.system(size: 10, weight: .medium))
                }
                .foregroundStyle(settings.theme.detailColor)
                .padding(.horizontal, 10)
                .padding(.vertical, 7)
                .background(settings.theme.textColor.opacity(0.08), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            }
            .buttonStyle(.plain)

            Divider().opacity(0.25)

            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text(L10n.t("定时停止", "Sleep Timer"))
                        .font(.system(size: 13))
                        .foregroundStyle(settings.theme.textColor.opacity(0.85))
                    Spacer()
                    if let rem = speech.sleepRemainingSeconds {
                        Text(L10n.t("剩余 \(rem / 60):\(String(format: "%02d", rem % 60))", "\(rem / 60):\(String(format: "%02d", rem % 60)) left"))
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(settings.theme.detailColor)
                    }
                }

                HStack(spacing: 6) {
                    ForEach(SleepTimerOption.allCases) { opt in
                        let isSelected = speech.sleepOption == opt && (opt != .off || speech.sleepRemainingSeconds == nil)
                        Button {
                            speech.sleepOption = opt
                        } label: {
                            Text(opt.label)
                                .font(.caption2.weight(isSelected ? .semibold : .regular))
                                .padding(.horizontal, 8)
                                .padding(.vertical, 5)
                                .background(
                                    isSelected ? settings.theme.detailColor : settings.theme.textColor.opacity(0.08),
                                    in: RoundedRectangle(cornerRadius: 6, style: .continuous)
                                )
                                .foregroundStyle(isSelected ? settings.theme.backgroundColor : settings.theme.textColor)
                        }
                        .buttonStyle(.plain)
                    }
                }

                HStack(spacing: 8) {
                    Text(L10n.t("自定义", "Custom"))
                        .font(.caption)
                        .foregroundStyle(settings.theme.textColor.opacity(0.7))
                    TextField(L10n.t("分钟", "min"), text: $customSleepMinutesText)
                        .textFieldStyle(.roundedBorder)
                        .frame(width: 68)
                        .font(.caption.monospacedDigit())
                    Text(L10n.t("分钟后停止", "min"))
                        .font(.caption)
                        .foregroundStyle(settings.theme.textColor.opacity(0.7))
                    Spacer()
                    Button(L10n.t("设定", "Set")) {
                        if let mins = Int(customSleepMinutesText.trimmingCharacters(in: .whitespaces)), mins > 0 {
                            speech.setCustomSleepTimer(minutes: mins)
                            customSleepMinutesText = ""
                        }
                    }
                    .font(.caption.weight(.medium))
                    .buttonStyle(.borderedProminent)
                    .tint(settings.theme.detailColor)
                    .disabled((Int(customSleepMinutesText.trimmingCharacters(in: .whitespaces)) ?? 0) <= 0)
                }
            }

            Divider().opacity(0.25)

            Toggle(isOn: $settings.speechSpotlightMode) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(L10n.t("聚光灯听读模式", "Spotlight Focus"))
                        .font(.caption.weight(.medium))
                        .foregroundStyle(settings.theme.textColor)
                    Text(L10n.t("朗读时柔和淡化非当前段落，类似歌词聚焦", "Softly dim other paragraphs while listening"))
                        .font(.caption2)
                        .foregroundStyle(settings.theme.textColor.opacity(0.55))
                }
            }
            .tint(settings.theme.detailColor)
        }
        .padding(16)
        .frame(width: 320)
        .background(settings.theme.sideColor)
    }

    // MARK: - Bottom Progress Bar

    private var bottomBar: some View {
        Group {
            if isCompactLayout {
                VStack(spacing: 0) {
                    // 右下角悬浮极简圆形「听」按钮（抽屉收起时显示，不压抽屉）
                    if compactDrawerTab == nil {
                        HStack {
                            Spacer()
                            Button {
                                compactDrawerTab = nil
                                toggleSpeechWithResume()
                            } label: {
                                ZStack {
                                    Circle()
                                        .fill(Color.clear)
                                        .frame(width: 46, height: 46)
                                        .echoLiquidGlass(
                                            in: Circle(),
                                            tint: settings.theme.accent,
                                            isDark: settings.theme == .dark,
                                            prominent: true,
                                            shadowRadius: 12
                                        )
                                    if speech.state == .playing {
                                        Image(systemName: "waveform")
                                            .font(.system(size: 17, weight: .semibold))
                                            .foregroundStyle(settings.theme.textColor)
                                    } else {
                                        Text(L10n.t("听", "TTS"))
                                            .font(.system(size: 16, weight: .semibold))
                                            .foregroundStyle(settings.theme.textColor)
                                    }
                                }
                            }
                            .buttonStyle(EchoGlassPressButtonStyle())
                            .padding(.trailing, 18)
                            .padding(.bottom, 12)
                        }
                        .transition(.opacity.combined(with: .scale(scale: 0.9)))
                    }

                    // 底部统一主题色抽屉（目录 / 笔记 / 进度 / 主题 / 排版 视觉完全一致）
                    VStack(spacing: 0) {
                        if let tab = compactDrawerTab {
                            Capsule()
                                .fill(settings.theme.textColor.opacity(0.18))
                                .frame(width: 36, height: 4)
                                .padding(.top, 8)
                                .padding(.bottom, 4)

                            compactWYSIWYGDrawerContent(for: tab)
                                .padding(.horizontal, 18)
                                .padding(.top, 6)
                                .padding(.bottom, 10)
                                .transition(.move(edge: .bottom).combined(with: .opacity))

                            Rectangle()
                                .fill(settings.theme.textColor.opacity(0.08))
                                .frame(height: 0.5)
                        }

                        // 底部 5 图标 Dock：目录 | 笔记 | 进度 | 主题 | 排版
                        HStack(spacing: 0) {
                            compactDockIconButton("list.bullet", label: L10n.t("目录", "Contents"), active: compactDrawerTab == .toc) {
                                withAnimation(EchoMotion.snappy) {
                                    compactDrawerTab = (compactDrawerTab == .toc) ? nil : .toc
                                    compactFontStripExpanded = false
                                }
                            }
                            compactDockIconButton("highlighter", label: L10n.t("笔记", "Notes"), active: compactDrawerTab == .notes) {
                                withAnimation(EchoMotion.snappy) {
                                    compactDrawerTab = (compactDrawerTab == .notes) ? nil : .notes
                                    compactFontStripExpanded = false
                                }
                            }
                            compactDockIconButton("scope", label: L10n.t("进度", "Progress"), active: compactDrawerTab == .progress) {
                                withAnimation(EchoMotion.snappy) {
                                    compactDrawerTab = (compactDrawerTab == .progress) ? nil : .progress
                                    compactFontStripExpanded = false
                                }
                            }
                            compactDockIconButton("sun.max", label: L10n.t("主题", "Theme"), active: compactDrawerTab == .theme) {
                                #if canImport(UIKit)
                                screenBrightness = Double(UIScreen.main.brightness)
                                #endif
                                withAnimation(EchoMotion.snappy) {
                                    compactDrawerTab = (compactDrawerTab == .theme) ? nil : .theme
                                    compactFontStripExpanded = false
                                }
                            }
                            compactDockIconButton("textformat.size", label: L10n.t("排版", "Font"), active: compactDrawerTab == .typography) {
                                withAnimation(EchoMotion.snappy) {
                                    compactDrawerTab = (compactDrawerTab == .typography) ? nil : .typography
                                    if compactDrawerTab != .typography { compactFontStripExpanded = false }
                                }
                            }
                        }
                        .padding(.horizontal, 8)
                        .padding(.top, 6)
                        .padding(.bottom, 8)
                    }
                    .echoLiquidGlass(
                        in: RoundedRectangle(cornerRadius: compactDrawerTab == nil ? 24 : 22, style: .continuous),
                        tint: settings.theme.sideColor,
                        isDark: settings.theme == .dark,
                        shadowRadius: 14
                    )
                    .padding(.horizontal, 10)
                    .padding(.bottom, 6)
                }
                .onChange(of: showChrome) { _, visible in
                    if !visible {
                        compactDrawerTab = nil
                        compactFontStripExpanded = false
                    }
                }
            } else {
                HStack(spacing: 12) {
                    if let epub {
                        Button(L10n.t("上一章", "Prev")) { goToChapter(chapterIndex - 1) }
                            .disabled(chapterIndex <= 0)
                            .buttonStyle(.plain)
                            .foregroundStyle(chapterIndex > 0 ? settings.theme.textColor : settings.theme.textColor.opacity(0.3))

                        Button { webBridge.scrollPage(forward: false) } label: {
                            Image(systemName: settings.effectivePaginated ? "chevron.left.circle" : "arrow.up.circle")
                        }
                        .buttonStyle(.plain)
                        .foregroundStyle(settings.theme.textColor.opacity(0.75))
                        .help(settings.effectivePaginated ? L10n.t("上一页", "Previous Page") : L10n.t("上一屏", "Scroll Up"))

                        Slider(
                            value: Binding(
                                get: { Double(chapterIndex) },
                                set: { goToChapter(Int($0.rounded())) }
                            ),
                            in: 0...Double(max(epub.chapters.count - 1, 1)),
                            step: 1
                        )
                        .tint(settings.theme.accent)

                        Button { webBridge.scrollPage(forward: true) } label: {
                            Image(systemName: settings.effectivePaginated ? "chevron.right.circle" : "arrow.down.circle")
                        }
                        .buttonStyle(.plain)
                        .foregroundStyle(settings.theme.textColor.opacity(0.75))
                        .help(settings.effectivePaginated ? L10n.t("下一页", "Next Page") : L10n.t("下一屏", "Scroll Down"))

                        Button(L10n.t("下一章", "Next")) { goToChapter(chapterIndex + 1) }
                            .disabled(chapterIndex >= epub.chapters.count - 1)
                            .buttonStyle(.plain)
                            .foregroundStyle(chapterIndex < epub.chapters.count - 1 ? settings.theme.textColor : settings.theme.textColor.opacity(0.3))

                        Text(settings.effectivePaginated
                             ? "第 \(currentPageInChapter)/\(totalPagesInChapter) 页 · \(progressPercent)%"
                             : "本章约 \(estimatedChapterMinutes) 分钟 · \(progressPercent)%")
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(settings.theme.textColor.opacity(0.7))
                            .fixedSize()
                    } else if let pdf {
                        Button(L10n.t("上一页", "Prev")) { pdfPageIndex = max(0, pdfPageIndex - 1) }
                            .disabled(pdfPageIndex <= 0)
                            .buttonStyle(.plain)
                            .foregroundStyle(pdfPageIndex > 0 ? settings.theme.textColor : settings.theme.textColor.opacity(0.3))

                        Slider(
                            value: Binding(
                                get: { Double(pdfPageIndex) },
                                set: { pdfPageIndex = Int($0.rounded()) }
                            ),
                            in: 0...Double(max(pdf.pageCount - 1, 1)),
                            step: 1
                        )
                        .tint(settings.theme.accent)

                        Button(L10n.t("下一页", "Next")) { pdfPageIndex = min(pdf.pageCount - 1, pdfPageIndex + 1) }
                            .disabled(pdfPageIndex >= pdf.pageCount - 1)
                            .buttonStyle(.plain)
                            .foregroundStyle(pdfPageIndex < pdf.pageCount - 1 ? settings.theme.textColor : settings.theme.textColor.opacity(0.3))

                        Text("\(pdfPageIndex + 1)/\(max(pdf.pageCount, 1))")
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(settings.theme.textColor.opacity(0.7))
                    }
                }
                .font(.caption.weight(.medium))
                .padding(.horizontal, 18)
                .padding(.vertical, 9)
                .echoLiquidGlassCapsule(
                    tint: settings.theme.sideColor,
                    isDark: settings.theme == .dark,
                    shadowRadius: 12
                )
                .padding(.horizontal, 22)
                .padding(.bottom, 10)
            }
        }
    }

    private func compactBubbleAction(_ title: String, icon: String, active: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 4) {
                Image(systemName: icon)
                    .font(.system(size: 16, weight: .regular))
                Text(title)
                    .font(.system(size: 10, weight: .medium))
                    .lineLimit(1)
            }
            .foregroundStyle(active ? settings.theme.selectedColor : .white.opacity(0.92))
            .frame(minWidth: 48, minHeight: 42)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func compactDockIconButton(_ systemImage: String, label: String, active: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 3) {
                Image(systemName: systemImage)
                    .font(.system(size: 19, weight: active ? .semibold : .regular))
                Text(label)
                    .font(.system(size: 10, weight: active ? .semibold : .regular))
            }
            .foregroundStyle(active ? settings.theme.detailColor : settings.theme.textColor.opacity(0.76))
            .frame(maxWidth: .infinity, minHeight: 42)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    @ViewBuilder
    private var readerBookCoverThumbnail: some View {
        if let rel = book.coverRelativePath,
           let url = BookStore.fileURL(for: rel),
           let data = try? Data(contentsOf: url) {
            #if os(macOS)
            if let nsImage = NSImage(data: data) {
                Image(nsImage: nsImage).resizable().scaledToFill()
            } else {
                readerCoverPlaceholder
            }
            #else
            if let uiImage = UIImage(data: data) {
                Image(uiImage: uiImage).resizable().scaledToFill()
            } else {
                readerCoverPlaceholder
            }
            #endif
        } else {
            readerCoverPlaceholder
        }
    }

    private var readerCoverPlaceholder: some View {
        ZStack {
            settings.theme.accent.opacity(0.18)
            Image(systemName: "book.closed.fill")
                .font(.system(size: 18))
                .foregroundStyle(settings.theme.detailColor)
        }
    }

    private var formattedReadingDuration: String {
        let totalMinutes = max(1, Int((Double(book.readingSeconds) / 60.0).rounded()))
        let hours = totalMinutes / 60
        let mins = totalMinutes % 60
        if hours > 0 {
            return L10n.t("\(hours)小时\(mins)分", "\(hours)h \(mins)m")
        }
        return L10n.t("\(mins)分钟", "\(mins)m")
    }

    @ViewBuilder
    private func compactWYSIWYGDrawerContent(for tab: CompactDrawerTab) -> some View {
        let trackFill = settings.theme.textColor.opacity(settings.theme.isDark ? 0.16 : 0.10)
        let activeFill = settings.theme.accent.opacity(settings.theme.isDark ? 0.34 : 0.22)
        let knobFill = settings.theme.backgroundColor
        let labelColor = settings.theme.textColor.opacity(0.72)
        let knobTextColor = settings.theme.textColor

        switch tab {
        case .toc:
            let totalCount = book.bookFormat == .pdf ? (pdf?.pageCount ?? 0) : (epub?.chapters.count ?? 0)
            VStack(spacing: 10) {
                HStack(spacing: 8) {
                    Text(L10n.t("全书目录", "Table of Contents"))
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(settings.theme.textColor)
                    if totalCount > 0 {
                        Text(book.bookFormat == .pdf
                             ? L10n.t("共 \(totalCount) 页", "\(totalCount) pages")
                             : L10n.t("共 \(totalCount) 章", "\(totalCount) chapters"))
                            .font(.caption2.monospacedDigit())
                            .foregroundStyle(settings.theme.textColor.opacity(0.5))
                    }
                    Spacer()
                    Button {
                        withAnimation(EchoMotion.micro) { compactDrawerTab = nil }
                        togglePanel(.search)
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: "magnifyingglass")
                                .font(.system(size: 11, weight: .medium))
                            Text(L10n.t("搜本书", "Search"))
                                .font(.caption.weight(.medium))
                        }
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .background(trackFill, in: Capsule())
                        .foregroundStyle(settings.theme.textColor.opacity(0.85))
                    }
                    .buttonStyle(.plain)
                }

                ScrollViewReader { proxy in
                    ZStack(alignment: .bottom) {
                        ScrollView(.vertical, showsIndicators: false) {
                            LazyVStack(spacing: 0) {
                                if let epub {
                                    ForEach(Array(epub.chapters.enumerated()), id: \.offset) { idx, chapter in
                                        let isCurrent = idx == chapterIndex
                                        VStack(alignment: .leading, spacing: 6) {
                                            Button {
                                                goToChapter(idx)
                                                withAnimation(EchoMotion.snappy) {
                                                    compactDrawerTab = nil
                                                }
                                            } label: {
                                                HStack(spacing: 8) {
                                                    Text(chapter.title)
                                                        .padding(.leading, CGFloat(min(chapter.depth, 3) * 14))
                                                        .font(isCurrent ? .subheadline.weight(.semibold) : .subheadline)
                                                        .foregroundStyle(isCurrent ? settings.theme.detailColor : settings.theme.textColor.opacity(0.88))
                                                        .multilineTextAlignment(.leading)
                                                    Spacer(minLength: 8)
                                                    if isSpeechBarVisible && idx == spokenChapterIndex {
                                                        Label(L10n.t("朗读中", "Speaking"), systemImage: "speaker.wave.2.fill")
                                                            .font(.caption2.weight(.medium))
                                                            .foregroundStyle(settings.theme.detailColor)
                                                    }
                                                    Text("\(idx + 1)")
                                                        .font(.caption2.monospacedDigit())
                                                        .foregroundStyle(settings.theme.textColor.opacity(0.45))
                                                }
                                                .padding(.vertical, 11)
                                                .contentShape(Rectangle())
                                            }
                                            .buttonStyle(.plain)

                                            if isCurrent {
                                                HStack(spacing: 12) {
                                                    Label(L10n.t("当前读到", "Reading Here"), systemImage: "book.fill")
                                                        .font(.caption.weight(.semibold))
                                                        .foregroundStyle(settings.theme.detailColor)
                                                    Button {
                                                        toggleBookmark()
                                                    } label: {
                                                        Text(isCurrentLocationBookmarked ? L10n.t("已加书签", "Bookmarked") : L10n.t("添加书签", "Bookmark"))
                                                            .font(.caption.weight(.medium))
                                                            .padding(.horizontal, 8)
                                                            .padding(.vertical, 3)
                                                            .background(trackFill, in: Capsule())
                                                            .foregroundStyle(settings.theme.textColor.opacity(0.78))
                                                    }
                                                    .buttonStyle(.plain)
                                                }
                                                .padding(.leading, CGFloat(min(chapter.depth, 3) * 14) + 2)
                                                .padding(.bottom, 8)
                                            }

                                            Rectangle()
                                                .fill(settings.theme.textColor.opacity(0.08))
                                                .frame(height: 0.5)
                                        }
                                        .id(idx)
                                    }
                                } else if let pdf {
                                    ForEach(0..<pdf.pageCount, id: \.self) { idx in
                                        let isCurrent = idx == pdfPageIndex
                                        VStack(spacing: 0) {
                                            Button {
                                                pdfPageIndex = idx
                                                withAnimation(EchoMotion.snappy) {
                                                    compactDrawerTab = nil
                                                }
                                            } label: {
                                                HStack {
                                                    Text(L10n.t("第 \(idx + 1) 页", "Page \(idx + 1)"))
                                                        .font(isCurrent ? .subheadline.weight(.semibold) : .subheadline)
                                                        .foregroundStyle(isCurrent ? settings.theme.detailColor : settings.theme.textColor.opacity(0.88))
                                                    Spacer()
                                                    if isSpeechBarVisible && idx == spokenChapterIndex {
                                                        Label(L10n.t("朗读中", "Speaking"), systemImage: "speaker.wave.2.fill")
                                                            .font(.caption2.weight(.medium))
                                                            .foregroundStyle(settings.theme.detailColor)
                                                    }
                                                    if isCurrent {
                                                        Label(L10n.t("当前读到", "Here"), systemImage: "book.fill")
                                                            .font(.caption2.weight(.semibold))
                                                            .foregroundStyle(settings.theme.detailColor)
                                                    }
                                                }
                                                .padding(.vertical, 11)
                                                .contentShape(Rectangle())
                                            }
                                            .buttonStyle(.plain)

                                            Rectangle()
                                                .fill(settings.theme.textColor.opacity(0.08))
                                                .frame(height: 0.5)
                                        }
                                        .id(idx)
                                    }
                                }
                            }
                            .padding(.bottom, totalCount >= 12 ? 44 : 4)
                        }
                        .onAppear {
                            let target = book.bookFormat == .pdf ? pdfPageIndex : chapterIndex
                            tocAtBottom = totalCount > 2 && target > totalCount / 2
                            DispatchQueue.main.async {
                                proxy.scrollTo(target, anchor: .center)
                            }
                        }

                        if totalCount >= 12 {
                            Button {
                                withAnimation(EchoMotion.snappy) {
                                    if tocAtBottom {
                                        proxy.scrollTo(0, anchor: .top)
                                        tocAtBottom = false
                                    } else {
                                        proxy.scrollTo(totalCount - 1, anchor: .bottom)
                                        tocAtBottom = true
                                    }
                                }
                            } label: {
                                Label(
                                    tocAtBottom ? L10n.t("回顶部", "Top") : L10n.t("去底部", "Bottom"),
                                    systemImage: tocAtBottom ? "arrow.up.to.line" : "arrow.down.to.line"
                                )
                                .font(.caption.weight(.medium))
                                .foregroundStyle(settings.theme.textColor)
                                .padding(.horizontal, 14)
                                .padding(.vertical, 7)
                                .background(settings.theme.backgroundColor.opacity(0.94), in: Capsule())
                                .overlay(Capsule().stroke(settings.theme.textColor.opacity(0.14), lineWidth: 0.75))
                                .shadow(color: .black.opacity(0.12), radius: 5, y: 2)
                            }
                            .buttonStyle(.plain)
                            .padding(.bottom, 6)
                        }
                    }
                }
                .frame(height: 340)
            }

        case .notes:
            let cardFill = settings.theme.backgroundColor.opacity(settings.theme.isDark ? 0.55 : 0.62)
            VStack(spacing: 10) {
                HStack(spacing: 8) {
                    Text(L10n.t("本书笔记", "Notes"))
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(settings.theme.textColor)
                    Text("\(highlights.count)")
                        .font(.caption2.monospacedDigit().weight(.medium))
                        .padding(.horizontal, 7)
                        .padding(.vertical, 2)
                        .background(trackFill, in: Capsule())
                        .foregroundStyle(settings.theme.textColor.opacity(0.7))
                    Spacer()
                    Menu {
                        Button(L10n.t("保存为 .md 文件…", "Save as .md…")) {
                            let md = buildExportMarkdown()
                            exportMarkdownDoc = MarkdownExportDocument(text: md)
                            compactDrawerTab = nil
                            showMarkdownExporter = true
                        }
                        Button(L10n.t("复制 Markdown 到剪贴板", "Copy Markdown")) {
                            let md = buildExportMarkdown()
                            copyToClipboard(md)
                            let msg = isSelectingHighlights
                                ? L10n.t("已复制选中的 \(selectedHighlightIDs.count) 条笔记", "Copied \(selectedHighlightIDs.count) selected notes")
                                : L10n.t("已将全书笔记 Markdown 复制到剪贴板", "Copied notes Markdown to clipboard")
                            showToast(msg)
                        }
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: "square.and.arrow.up")
                                .font(.system(size: 11, weight: .medium))
                            Text(exportMenuTitle)
                                .font(.caption.weight(.medium))
                        }
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .background(trackFill, in: Capsule())
                        .foregroundStyle(isExportDisabled ? settings.theme.textColor.opacity(0.32) : settings.theme.textColor.opacity(0.88))
                    }
                    .disabled(isExportDisabled)

                    if !highlights.isEmpty {
                        Button {
                            EchoHaptics.selection()
                            withAnimation(EchoMotion.micro) {
                                isSelectingHighlights.toggle()
                                showBatchDeleteConfirm = false
                                if !isSelectingHighlights {
                                    selectedHighlightIDs.removeAll()
                                }
                            }
                        } label: {
                            Text(isSelectingHighlights ? L10n.t("完成", "Done") : L10n.t("多选", "Select"))
                                .font(.caption.weight(.semibold))
                                .padding(.horizontal, 10)
                                .padding(.vertical, 5)
                                .background(
                                    isSelectingHighlights ? settings.theme.detailColor.opacity(0.18) : trackFill,
                                    in: Capsule()
                                )
                                .foregroundStyle(isSelectingHighlights ? settings.theme.detailColor : settings.theme.textColor.opacity(0.88))
                        }
                        .buttonStyle(.plain)
                    }
                }

                if isSelectingHighlights && !highlights.isEmpty {
                    HStack(spacing: 12) {
                        if showBatchDeleteConfirm {
                            Text(L10n.t("删除选中 \(selectedHighlightIDs.count) 条？", "Delete \(selectedHighlightIDs.count)?"))
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.red)
                            Spacer()
                            Button(L10n.t("取消", "Cancel")) {
                                showBatchDeleteConfirm = false
                            }
                            .buttonStyle(.plain)
                            .font(.caption.weight(.medium))
                            .foregroundStyle(.secondary)
                            Button(L10n.t("确认删除", "Delete")) {
                                let targets = highlights.filter { selectedHighlightIDs.contains($0.id) }
                                let deletedCount = targets.count
                                for target in targets { modelContext.delete(target) }
                                try? modelContext.save()
                                selectedHighlightIDs.removeAll()
                                showBatchDeleteConfirm = false
                                isSelectingHighlights = false
                                refreshAnnotations()
                                if deletedCount > 0 {
                                    showToast(L10n.t("已删除 \(deletedCount) 条笔记", "Deleted \(deletedCount) notes"))
                                }
                            }
                            .buttonStyle(.plain)
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.red)
                        } else {
                            Button(L10n.t("全选", "Select All")) {
                                EchoHaptics.selection()
                                selectedHighlightIDs = Set(highlights.map(\.id))
                            }
                            .buttonStyle(.plain)
                            .font(.caption.weight(.medium))
                            .foregroundStyle(settings.theme.detailColor)

                            Button(L10n.t("反选", "Invert")) {
                                EchoHaptics.selection()
                                let allIDs = Set(highlights.map(\.id))
                                selectedHighlightIDs = allIDs.subtracting(selectedHighlightIDs)
                            }
                            .buttonStyle(.plain)
                            .font(.caption.weight(.medium))
                            .foregroundStyle(settings.theme.detailColor)

                            Spacer()

                            Button {
                                showBatchDeleteConfirm = true
                            } label: {
                                Text(L10n.t("删除(\(selectedHighlightIDs.count))", "Delete(\(selectedHighlightIDs.count))"))
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(selectedHighlightIDs.isEmpty ? settings.theme.textColor.opacity(0.32) : .red)
                            }
                            .buttonStyle(.plain)
                            .disabled(selectedHighlightIDs.isEmpty)
                        }
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 7)
                    .background(settings.theme.selectedColor.opacity(0.32), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                }

                // 手账风顶部书籍概览卡（与当前阅读配色完全融合）
                if !isSelectingHighlights {
                    HStack(spacing: 12) {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(book.title)
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(settings.theme.textColor)
                                .lineLimit(1)
                            HStack(spacing: 8) {
                                Text(L10n.t("已读 \(progressPercent)%", "\(progressPercent)%"))
                                Text("·")
                                Text(L10n.t("阅读 \(formattedReadingDuration)", "Read \(formattedReadingDuration)"))
                                    .foregroundStyle(settings.theme.detailColor)
                            }
                            .font(.caption)
                            .foregroundStyle(settings.theme.textColor.opacity(0.62))
                        }
                        Spacer(minLength: 6)
                        readerBookCoverThumbnail
                            .frame(width: 34, height: 46)
                            .clipShape(RoundedRectangle(cornerRadius: 5, style: .continuous))
                            .shadow(color: .black.opacity(0.12), radius: 2, y: 1)
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 9)
                    .background(cardFill, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                }

                ScrollView(.vertical, showsIndicators: false) {
                    if highlights.isEmpty {
                        VStack(spacing: 8) {
                            Image(systemName: "highlighter")
                                .font(.system(size: 24, weight: .light))
                                .foregroundStyle(settings.theme.textColor.opacity(0.35))
                            Text(L10n.t("在正文中选中文字即可划线或写想法。", "Select text in the book to highlight or add a note."))
                                .font(.caption)
                                .foregroundStyle(settings.theme.textColor.opacity(0.55))
                                .multilineTextAlignment(.center)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 72)
                    } else {
                        LazyVStack(spacing: 10) {
                            ForEach(highlights) { item in
                                let hlColor = HighlightColor.decode(item.color).color.swiftUIColor
                                let isSelected = selectedHighlightIDs.contains(item.id)
                                VStack(alignment: .leading, spacing: 7) {
                                    HStack(spacing: 8) {
                                        if isSelectingHighlights {
                                            Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                                                .font(.system(size: 18))
                                                .foregroundStyle(isSelected ? settings.theme.detailColor : settings.theme.textColor.opacity(0.35))
                                        } else {
                                            Circle()
                                                .fill(hlColor)
                                                .frame(width: 8, height: 8)
                                        }
                                        Text(item.chapterTitle)
                                            .font(.caption2)
                                            .foregroundStyle(settings.theme.textColor.opacity(0.55))
                                            .lineLimit(1)
                                        Spacer(minLength: 4)
                                        if !isSelectingHighlights {
                                            Button(L10n.t("卡片", "Card")) {
                                                let ctx = extractQuoteContext(forQuote: item.quote, inChapter: item.chapterIndex)
                                                let payload = QuoteCardPayload(
                                                    quote: item.quote,
                                                    contextBefore: ctx.before,
                                                    contextAfter: ctx.after,
                                                    note: item.note,
                                                    bookTitle: book.title,
                                                    author: book.author,
                                                    chapterTitle: item.chapterTitle
                                                )
                                                activeModal = .quoteCard(payload)
                                            }
                                            .buttonStyle(.plain)
                                            .font(.caption2.weight(.medium))
                                            .foregroundStyle(settings.theme.detailColor)

                                            Button(L10n.t("编辑", "Edit")) {
                                                editingHighlight = item
                                                draftNoteText = item.note
                                                let decoded = HighlightColor.decode(item.color)
                                                draftHighlightColor = decoded.color
                                                draftHighlightStyle = decoded.style
                                                activeModal = .noteEditor
                                            }
                                            .buttonStyle(.plain)
                                            .font(.caption2.weight(.medium))
                                            .foregroundStyle(settings.theme.textColor.opacity(0.7))

                                            if pendingDeleteHighlight?.id == item.id {
                                                Button(L10n.t("确认删", "Confirm")) {
                                                    modelContext.delete(item)
                                                    try? modelContext.save()
                                                    selectedHighlightIDs.remove(item.id)
                                                    pendingDeleteHighlight = nil
                                                    refreshAnnotations()
                                                    showToast(L10n.t("已删除笔记", "Note deleted"))
                                                }
                                                .buttonStyle(.plain)
                                                .font(.caption2.weight(.semibold))
                                                .foregroundStyle(.red)

                                                Button(L10n.t("取消", "Cancel")) {
                                                    pendingDeleteHighlight = nil
                                                }
                                                .buttonStyle(.plain)
                                                .font(.caption2)
                                                .foregroundStyle(.secondary)
                                            } else {
                                                Button(L10n.t("删除", "Delete")) {
                                                    pendingDeleteHighlight = item
                                                }
                                                .buttonStyle(.plain)
                                                .font(.caption2.weight(.medium))
                                                .foregroundStyle(.red.opacity(0.85))
                                            }
                                        }
                                    }

                                    Text(item.quote)
                                        .font(.subheadline)
                                        .foregroundStyle(settings.theme.textColor)
                                        .lineLimit(4)
                                        .frame(maxWidth: .infinity, alignment: .leading)

                                    if !item.note.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                                        Text(L10n.t("想法：\(item.note)", "Note: \(item.note)"))
                                            .font(.caption)
                                            .foregroundStyle(settings.theme.textColor.opacity(0.82))
                                            .padding(.horizontal, 9)
                                            .padding(.vertical, 6)
                                            .frame(maxWidth: .infinity, alignment: .leading)
                                            .background(trackFill, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                                    }
                                }
                                .padding(12)
                                .background(
                                    isSelectingHighlights && isSelected ? settings.theme.detailColor.opacity(0.14) : cardFill,
                                    in: RoundedRectangle(cornerRadius: 12, style: .continuous)
                                )
                                .overlay(alignment: .leading) {
                                    RoundedRectangle(cornerRadius: 2, style: .continuous)
                                        .fill(hlColor.opacity(0.85))
                                        .frame(width: 3)
                                        .padding(.vertical, 10)
                                        .padding(.leading, 3)
                                }
                                .contentShape(Rectangle())
                                .onTapGesture {
                                    if isSelectingHighlights {
                                        EchoHaptics.selection()
                                        if isSelected {
                                            selectedHighlightIDs.remove(item.id)
                                        } else {
                                            selectedHighlightIDs.insert(item.id)
                                        }
                                    } else {
                                        if item.chapterIndex == chapterIndex {
                                            webBridge.scrollToQuote(item.quote)
                                        } else {
                                            webBridge.scrollToQuote(item.quote)
                                            goToChapter(item.chapterIndex)
                                        }
                                        withAnimation(EchoMotion.snappy) {
                                            compactDrawerTab = nil
                                        }
                                    }
                                }
                            }
                        }
                        .padding(.bottom, 6)
                    }
                }
                .frame(height: 274)
            }
            .onDisappear {
                isSelectingHighlights = false
                showBatchDeleteConfirm = false
                selectedHighlightIDs.removeAll()
            }

        case .progress:
            VStack(spacing: 16) {
                HStack(spacing: 0) {
                    VStack(spacing: 4) {
                        Text("\(progressPercent)%")
                            .font(.system(size: 22, weight: .semibold).monospacedDigit())
                            .foregroundStyle(settings.theme.textColor)
                        Text(L10n.t("阅读进度", "Progress"))
                            .font(.caption2)
                            .foregroundStyle(settings.theme.textColor.opacity(0.55))
                    }
                    .frame(maxWidth: .infinity)

                    VStack(spacing: 4) {
                        Text(formattedReadingDuration)
                            .font(.system(size: 20, weight: .semibold).monospacedDigit())
                            .foregroundStyle(settings.theme.textColor)
                        Text(L10n.t("阅读时长", "Reading Time"))
                            .font(.caption2)
                            .foregroundStyle(settings.theme.textColor.opacity(0.55))
                    }
                    .frame(maxWidth: .infinity)

                    VStack(spacing: 4) {
                        Text(L10n.t("\(highlights.count)条", "\(highlights.count)"))
                            .font(.system(size: 22, weight: .semibold).monospacedDigit())
                            .foregroundStyle(settings.theme.textColor)
                        Text(L10n.t("笔记", "Notes"))
                            .font(.caption2)
                            .foregroundStyle(settings.theme.textColor.opacity(0.55))
                    }
                    .frame(maxWidth: .infinity)
                }

                if let epub {
                    ReaderCapsuleSlider(
                        value: Binding(
                            get: { Double(chapterIndex) },
                            set: { goToChapter(Int($0.rounded())) }
                        ),
                        range: 0...Double(max(epub.chapters.count - 1, 1)),
                        step: 1,
                        leadingSystemImage: "chevron.left",
                        trailingSystemImage: "chevron.right",
                        knobText: "\(chapterIndex + 1)",
                        trackFill: trackFill,
                        activeFill: activeFill,
                        knobFill: knobFill,
                        labelColor: labelColor,
                        knobTextColor: knobTextColor
                    )
                } else if let pdf {
                    ReaderCapsuleSlider(
                        value: Binding(
                            get: { Double(pdfPageIndex) },
                            set: { pdfPageIndex = Int($0.rounded()) }
                        ),
                        range: 0...Double(max(pdf.pageCount - 1, 1)),
                        step: 1,
                        leadingSystemImage: "chevron.left",
                        trailingSystemImage: "chevron.right",
                        knobText: "\(pdfPageIndex + 1)",
                        trackFill: trackFill,
                        activeFill: activeFill,
                        knobFill: knobFill,
                        labelColor: labelColor,
                        knobTextColor: knobTextColor
                    )
                }

                HStack(spacing: 12) {
                    Button {
                        if book.bookFormat == .pdf {
                            pdfPageIndex = max(0, pdfPageIndex - 1)
                        } else {
                            goToChapter(chapterIndex - 1)
                        }
                    } label: {
                        Text(book.bookFormat == .pdf ? L10n.t("上一页", "Prev Page") : L10n.t("上一章", "Prev Chapter"))
                            .font(.subheadline.weight(.medium))
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 9)
                            .background(trackFill, in: Capsule())
                            .foregroundStyle(settings.theme.textColor)
                    }
                    .buttonStyle(.plain)

                    Button {
                        if let pdf {
                            pdfPageIndex = min(pdf.pageCount - 1, pdfPageIndex + 1)
                        } else {
                            goToChapter(chapterIndex + 1)
                        }
                    } label: {
                        Text(book.bookFormat == .pdf ? L10n.t("下一页", "Next Page") : L10n.t("下一章", "Next Chapter"))
                            .font(.subheadline.weight(.medium))
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 9)
                            .background(trackFill, in: Capsule())
                            .foregroundStyle(settings.theme.textColor)
                    }
                    .buttonStyle(.plain)
                }
            }

        case .theme:
            VStack(alignment: .leading, spacing: 14) {
                #if canImport(UIKit)
                ReaderCapsuleSlider(
                    value: Binding(
                        get: { screenBrightness },
                        set: { newVal in
                            screenBrightness = newVal
                            UIScreen.main.brightness = CGFloat(newVal)
                        }
                    ),
                    range: 0.08...1.0,
                    leadingSystemImage: "sun.min",
                    trailingSystemImage: "sun.max",
                    knobText: "",
                    trackFill: trackFill,
                    activeFill: activeFill,
                    knobFill: knobFill,
                    labelColor: labelColor,
                    knobTextColor: knobTextColor
                )
                #endif

                Text(L10n.t("阅读配色", "Theme"))
                    .font(.caption.weight(.medium))
                    .foregroundStyle(settings.theme.textColor.opacity(0.6))

                HStack(spacing: 10) {
                    ForEach(ReaderTheme.allCases) { theme in
                        let isSelected = settings.theme == theme
                        Button {
                            settings.theme = theme
                        } label: {
                            VStack(spacing: 6) {
                                RoundedRectangle(cornerRadius: 12, style: .continuous)
                                    .fill(theme.backgroundColor)
                                    .frame(height: 38)
                                    .overlay {
                                        if theme.isDark {
                                            Image(systemName: "moon.fill")
                                                .font(.system(size: 13))
                                                .foregroundStyle(theme.accent)
                                        }
                                    }
                                    .overlay(
                                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                                            .stroke(isSelected ? settings.theme.detailColor : settings.theme.textColor.opacity(0.14), lineWidth: isSelected ? 2 : 0.75)
                                    )
                                Text(theme.displayName)
                                    .font(.caption2.weight(isSelected ? .semibold : .regular))
                                    .foregroundStyle(isSelected ? settings.theme.detailColor : settings.theme.textColor.opacity(0.75))
                            }
                            .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.plain)
                    }
                }
            }

        case .typography:
            let sizeSteps = ReaderFontSizePreset.steps(compact: true)
            let stepBinding = Binding<Double>(
                get: { Double(settings.nearestFontSizeStepIndex(compact: true)) },
                set: { newIdx in
                    let idx = min(max(Int(newIdx.rounded()), 0), sizeSteps.count - 1)
                    settings.fontSize = sizeSteps[idx]
                }
            )
            VStack(spacing: 12) {
                // 1. 字号粗胶囊滑轨（圆球内直接显示当前 pt 数字）
                ReaderCapsuleSlider(
                    value: stepBinding,
                    range: 0...Double(sizeSteps.count - 1),
                    step: 1,
                    leadingLabel: "A",
                    trailingLabel: "A",
                    knobText: "\(Int(settings.fontSize))",
                    trackFill: trackFill,
                    activeFill: activeFill,
                    knobFill: knobFill,
                    labelColor: labelColor,
                    knobTextColor: knobTextColor
                )

                // 2. 边距 + 行距 双列粗胶囊滑轨
                HStack(spacing: 10) {
                    ReaderCapsuleSlider(
                        value: $settings.horizontalPadding,
                        range: 12...64,
                        step: 4,
                        leadingLabel: L10n.t("小", "S"),
                        trailingLabel: L10n.t("大", "L"),
                        knobText: L10n.t("边距", "Pad"),
                        trackFill: trackFill,
                        activeFill: activeFill,
                        knobFill: knobFill,
                        labelColor: labelColor,
                        knobTextColor: knobTextColor
                    )

                    ReaderCapsuleSlider(
                        value: $settings.lineHeight,
                        range: 1.35...2.25,
                        step: 0.05,
                        leadingLabel: L10n.t("紧", "T"),
                        trailingLabel: L10n.t("松", "L"),
                        knobText: L10n.t("行距", "Line"),
                        trackFill: trackFill,
                        activeFill: activeFill,
                        knobFill: knobFill,
                        labelColor: labelColor,
                        knobTextColor: knobTextColor
                    )
                }

                // 3. 展开的四款字体 + 字重条（点击下方字体胶囊展开/收起）
                if compactFontStripExpanded {
                    VStack(spacing: 8) {
                        HStack(spacing: 8) {
                            ForEach(ReaderFontFamily.allCases) { font in
                                let active = settings.fontFamily == font
                                Button {
                                    settings.fontFamily = font
                                } label: {
                                    Text(font.displayName)
                                        .font(.caption.weight(active ? .semibold : .regular))
                                        .lineLimit(1)
                                        .minimumScaleFactor(0.8)
                                        .frame(maxWidth: .infinity)
                                        .padding(.vertical, 8)
                                        .background(
                                            RoundedRectangle(cornerRadius: 10, style: .continuous)
                                                .fill(active ? settings.theme.detailColor.opacity(0.18) : trackFill)
                                        )
                                        .overlay(
                                            RoundedRectangle(cornerRadius: 10, style: .continuous)
                                                .stroke(active ? settings.theme.detailColor : .clear, lineWidth: 1.2)
                                        )
                                        .foregroundStyle(active ? settings.theme.detailColor : settings.theme.textColor)
                                }
                                .buttonStyle(.plain)
                            }
                        }
                        HStack {
                            Text(L10n.t("字重", "Weight"))
                                .font(.caption)
                                .foregroundStyle(settings.theme.textColor.opacity(0.68))
                            Spacer()
                            ForEach(ReaderFontWeight.allCases) { weight in
                                let active = settings.fontWeight == weight
                                Button {
                                    settings.fontWeight = weight
                                } label: {
                                    Text(weight.displayName)
                                        .font(.caption.weight(active ? .semibold : .regular))
                                        .padding(.horizontal, 14)
                                        .padding(.vertical, 5)
                                        .background(active ? settings.theme.detailColor.opacity(0.18) : trackFill, in: Capsule())
                                        .foregroundStyle(active ? settings.theme.detailColor : settings.theme.textColor)
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                    .transition(.opacity.combined(with: .move(edge: .top)))
                }

                // 4. 三颗底部快捷胶囊：字体 > | 首行缩进 | 上下滚动/左右翻页
                HStack(spacing: 8) {
                    Button {
                        withAnimation(EchoMotion.micro) {
                            compactFontStripExpanded.toggle()
                        }
                    } label: {
                        HStack(spacing: 3) {
                            Text(settings.fontFamily.displayName)
                                .lineLimit(1)
                                .minimumScaleFactor(0.85)
                            Image(systemName: compactFontStripExpanded ? "chevron.down" : "chevron.right")
                                .font(.system(size: 10, weight: .semibold))
                        }
                        .font(.caption.weight(.medium))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 9)
                        .background(compactFontStripExpanded ? settings.theme.detailColor.opacity(0.18) : trackFill, in: Capsule())
                        .foregroundStyle(compactFontStripExpanded ? settings.theme.detailColor : settings.theme.textColor)
                    }
                    .buttonStyle(.plain)

                    Button {
                        settings.firstLineIndent.toggle()
                    } label: {
                        Text(L10n.t("首行缩进", "Indent"))
                            .font(.caption.weight(.medium))
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 9)
                            .background(settings.firstLineIndent ? settings.theme.detailColor.opacity(0.18) : trackFill, in: Capsule())
                            .foregroundStyle(settings.firstLineIndent ? settings.theme.detailColor : settings.theme.textColor)
                    }
                    .buttonStyle(.plain)

                    Button {
                        settings.turnMode = (settings.turnMode == .scroll) ? .paginated : .scroll
                    } label: {
                        Text(settings.turnMode.displayName)
                            .font(.caption.weight(.medium))
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 9)
                            .background(trackFill, in: Capsule())
                            .foregroundStyle(settings.theme.textColor)
                    }
                    .buttonStyle(.plain)
                }

                // 5. 更多设置入口（音色、聚光灯、自定义接口）
                HStack(spacing: 16) {
                    Button {
                        compactDrawerTab = nil
                        togglePanel(.voiceSettings)
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: "waveform.badge.mic")
                                .font(.system(size: 10, weight: .medium))
                            Text(L10n.t("离线语音包 · 自定义 TTS", "Offline Voices · Custom TTS"))
                            Image(systemName: "chevron.right")
                                .font(.system(size: 10, weight: .medium))
                        }
                        .font(.caption2.weight(.medium))
                        .foregroundStyle(settings.theme.detailColor)
                    }
                    .buttonStyle(.plain)

                    Button {
                        compactDrawerTab = nil
                        togglePanel(.settings)
                    } label: {
                        HStack(spacing: 3) {
                            Text(L10n.t("更多设置", "More"))
                            Image(systemName: "chevron.right")
                                .font(.system(size: 10, weight: .medium))
                        }
                        .font(.caption2.weight(.medium))
                        .foregroundStyle(settings.theme.textColor.opacity(0.62))
                    }
                    .buttonStyle(.plain)
                }
                .padding(.top, 2)
            }
        }
    }

    private func compactDockButton(_ title: String, systemImage: String, isActive: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 4) {
                Image(systemName: systemImage)
                    .font(.system(size: 18, weight: .medium))
                Text(title)
                    .font(.caption2)
            }
            .foregroundStyle(isActive ? settings.theme.accent : settings.theme.textColor.opacity(0.85))
            .frame(minWidth: 52, minHeight: 40)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func morandiProgressTrack(fraction: Double, onScrub: @escaping (Double, Bool) -> Void) -> some View {
        let displayed = min(max(sliderDragFraction ?? fraction, 0), 1)
        return GeometryReader { geo in
            let w = max(geo.size.width, 1)
            let thumbX = w * displayed
            ZStack(alignment: .leading) {
                Capsule()
                    .fill(settings.theme.textColor.opacity(0.14))
                    .frame(height: 2)
                Capsule()
                    .fill(settings.theme.accent)
                    .frame(width: max(thumbX, 0), height: 2)
                Circle()
                    .fill(settings.theme.accent)
                    .frame(width: sliderDragFraction == nil ? 9 : 11, height: sliderDragFraction == nil ? 9 : 11)
                    .offset(x: max(0, min(thumbX - (sliderDragFraction == nil ? 4.5 : 5.5), w - 11)))
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { value in
                        let f = min(max(value.location.x / w, 0), 1)
                        sliderDragFraction = f
                        onScrub(f, false)
                    }
                    .onEnded { value in
                        let f = min(max(value.location.x / w, 0), 1)
                        sliderDragFraction = nil
                        onScrub(f, true)
                    }
            )
        }
        .frame(height: 20)
    }

    private var readingFooterBar: some View {
        let displayPercent: Int = {
            if let f = sliderDragFraction { return Int((f * 100).rounded()) }
            return progressPercent
        }()
        return HStack(spacing: isCompactLayout ? 8 : 16) {
            Text("\(displayPercent)%")
                .font(.caption.monospacedDigit().weight(.medium))
                .foregroundStyle(settings.theme.detailColor)
                .frame(minWidth: 34, alignment: .leading)

            if let epub, epub.chapters.count > 1 {
                let total = Double(epub.chapters.count - 1)
                let currentFraction = total > 0 ? Double(chapterIndex) / total : 0
                morandiProgressTrack(fraction: currentFraction) { frac, _ in
                    let target = Int((frac * total).rounded())
                    if target != chapterIndex {
                        goToChapter(target)
                    }
                }
            } else if let pdf, pdf.pageCount > 1 {
                let total = Double(pdf.pageCount - 1)
                let currentFraction = total > 0 ? Double(pdfPageIndex) / total : 0
                morandiProgressTrack(fraction: currentFraction) { frac, _ in
                    let target = Int((frac * total).rounded())
                    if target != pdfPageIndex {
                        pdfPageIndex = target
                    }
                }
            } else {
                morandiProgressTrack(fraction: computeProgressFraction()) { _, _ in }
            }

            HStack(spacing: isCompactLayout ? 2 : 6) {
                Button {
                    if book.bookFormat == .pdf { pdfPageIndex = max(0, pdfPageIndex - 1) }
                    else if settings.effectivePaginated { webBridge.scrollPage(forward: false) }
                    else { goToChapter(chapterIndex - 1) }
                } label: {
                    Image(systemName: "chevron.left")
                        .font(.system(size: 12, weight: .medium))
                        .frame(width: isCompactLayout ? 34 : 26, height: 34)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .foregroundStyle(settings.theme.textColor.opacity(0.75))

                Button {
                    togglePanel(.toc)
                } label: {
                    Text(book.bookFormat == .pdf
                         ? "\(pdfPageIndex + 1) / \(max(pdf?.pageCount ?? 1, 1))"
                         : (settings.effectivePaginated ? "\(currentPageInChapter) / \(totalPagesInChapter)" : "\(chapterIndex + 1) / \(max(epub?.chapters.count ?? 1, 1))"))
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(settings.theme.textColor.opacity(0.82))
                        .padding(.horizontal, 6)
                        .frame(minHeight: 34)
                        .contentShape(Rectangle())
                        .fixedSize()
                }
                .buttonStyle(.plain)
                .help(L10n.t("点击打开目录", "Open Table of Contents"))

                Button {
                    if book.bookFormat == .pdf { pdfPageIndex = min((pdf?.pageCount ?? 1) - 1, pdfPageIndex + 1) }
                    else if settings.effectivePaginated { webBridge.scrollPage(forward: true) }
                    else { goToChapter(chapterIndex + 1) }
                } label: {
                    Image(systemName: "chevron.right")
                        .font(.system(size: 12, weight: .medium))
                        .frame(width: isCompactLayout ? 34 : 26, height: 34)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .foregroundStyle(settings.theme.textColor.opacity(0.75))
            }
        }
        .padding(.horizontal, isCompactLayout ? 14 : 28)
        .frame(height: isCompactLayout ? 36 : 44)
        .background(settings.theme.backgroundColor)
    }

    private var footerStatusText: String {
        if let pdf {
            return "第 \(pdfPageIndex + 1)/\(max(pdf.pageCount, 1)) 页 · 全书 \(progressPercent)%"
        }
        if settings.effectivePaginated {
            return "第 \(currentPageInChapter)/\(totalPagesInChapter) 页 · 全书 \(progressPercent)%"
        }
        return "本章约 \(estimatedChapterMinutes) 分钟 · 全书 \(progressPercent)%"
    }

    // MARK: - Sheets

    @ViewBuilder
    private func macOSOrNavStack<Content: View>(@ViewBuilder content: () -> Content) -> some View {
        #if os(macOS)
        content()
        #else
        NavigationStack {
            content()
        }
        #endif
    }

    private var tocSheet: some View {
        macOSOrNavStack {
            VStack(spacing: 0) {
                #if os(macOS)
                HStack(spacing: 10) {
                    Text(L10n.t("全书目录", "Table of Contents"))
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(settings.theme.textColor)
                    Spacer()
                    Button(L10n.t("关闭", "Close")) { dismissModal() }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 10)
                .background(settings.theme.popupColor)
                Rectangle()
                    .fill(settings.theme.textColor.opacity(0.1))
                    .frame(height: 1)
                #endif

            ScrollViewReader { proxy in
                ZStack(alignment: .bottom) {
                    List {
                        if let epub {
                            ForEach(Array(epub.chapters.enumerated()), id: \.offset) { idx, chapter in
                                VStack(alignment: .leading, spacing: 6) {
                                    Button {
                                        goToChapter(idx)
                                        dismissModal()
                                    } label: {
                                        HStack(spacing: 8) {
                                            Text(chapter.title)
                                                .padding(.leading, CGFloat(min(chapter.depth, 3) * 14))
                                                .font(idx == chapterIndex ? .body.weight(.semibold) : .body)
                                                .foregroundStyle(idx == chapterIndex ? settings.theme.detailColor : .primary)
                                            Spacer()
                                            if isSpeechBarVisible && idx == spokenChapterIndex {
                                                Label(L10n.t("朗读中", "Speaking"), systemImage: "speaker.wave.2.fill")
                                                    .font(.caption2.weight(.medium))
                                                    .foregroundStyle(settings.theme.detailColor)
                                            }
                                            Text("\(idx + 1)")
                                                .font(.caption2.monospacedDigit())
                                                .foregroundStyle(.secondary)
                                        }
                                        .contentShape(Rectangle())
                                    }
                                    .buttonStyle(.plain)

                                    if idx == chapterIndex {
                                        HStack(spacing: 12) {
                                            Label(L10n.t("当前读到", "Reading Here"), systemImage: "book.fill")
                                                .font(.caption.weight(.semibold))
                                                .foregroundStyle(settings.theme.detailColor)
                                            Button {
                                                toggleBookmark()
                                            } label: {
                                                Text(L10n.t("添加书签", "Bookmark"))
                                                    .font(.caption)
                                                    .foregroundStyle(.secondary)
                                            }
                                            .buttonStyle(.borderless)
                                        }
                                        .padding(.leading, CGFloat(min(chapter.depth, 3) * 14) + 4)
                                        .padding(.top, 2)
                                    }
                                }
                                .padding(.vertical, 2)
                                .listRowBackground(Color.clear)
                                .id(idx)
                            }
                        } else if let pdf {
                            ForEach(0..<pdf.pageCount, id: \.self) { idx in
                                Button {
                                    pdfPageIndex = idx
                                    dismissModal()
                                } label: {
                                    HStack {
                                        Text(L10n.t("第 \(idx + 1) 页", "Page \(idx + 1)"))
                                            .font(idx == pdfPageIndex ? .body.weight(.semibold) : .body)
                                            .foregroundStyle(idx == pdfPageIndex ? settings.theme.detailColor : .primary)
                                        Spacer()
                                        if isSpeechBarVisible && idx == spokenChapterIndex {
                                            Label(L10n.t("朗读中", "Speaking"), systemImage: "speaker.wave.2.fill")
                                                .font(.caption2.weight(.medium))
                                                .foregroundStyle(settings.theme.detailColor)
                                        }
                                        if idx == pdfPageIndex {
                                            Label(L10n.t("当前读到", "Here"), systemImage: "book.fill")
                                                .font(.caption2.weight(.semibold))
                                                .foregroundStyle(settings.theme.detailColor)
                                        }
                                    }
                                    .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                                .listRowBackground(Color.clear)
                                .id(idx)
                            }
                        }
                    }
                    .onAppear {
                        let target = book.bookFormat == .pdf ? pdfPageIndex : chapterIndex
                        let totalCount = book.bookFormat == .pdf ? (pdf?.pageCount ?? 0) : (epub?.chapters.count ?? 0)
                        tocAtBottom = totalCount > 2 && target > totalCount / 2
                        proxy.scrollTo(target, anchor: .center)
                    }

                    // 悬浮「去底部 / 回顶部」小胶囊（微信读书风格）
                    let totalCount = book.bookFormat == .pdf ? (pdf?.pageCount ?? 0) : (epub?.chapters.count ?? 0)
                    if totalCount >= 12 {
                        Button {
                            withAnimation(EchoMotion.snappy) {
                                if tocAtBottom {
                                    proxy.scrollTo(0, anchor: .top)
                                    tocAtBottom = false
                                } else {
                                    proxy.scrollTo(totalCount - 1, anchor: .bottom)
                                    tocAtBottom = true
                                }
                            }
                        } label: {
                            Label(
                                tocAtBottom ? L10n.t("回顶部", "Top") : L10n.t("去底部", "Bottom"),
                                systemImage: tocAtBottom ? "arrow.up.to.line" : "arrow.down.to.line"
                            )
                            .font(.caption.weight(.medium))
                            .padding(.horizontal, 14)
                            .padding(.vertical, 8)
                            .background(.ultraThinMaterial, in: Capsule())
                            .overlay(Capsule().stroke(settings.theme.textColor.opacity(0.12), lineWidth: 0.75))
                            .shadow(color: .black.opacity(0.12), radius: 6, y: 2)
                        }
                        .buttonStyle(.plain)
                        .padding(.bottom, 16)
                    }
                }
            }
            #if !os(macOS)
            .navigationTitle(L10n.t("全书目录", "Table of Contents"))
            .toolbar { Button(L10n.t("关闭", "Close")) { dismissModal() } }
            #endif
            }
        }
    }

    private var searchSheet: some View {
        macOSOrNavStack {
            VStack(spacing: 12) {
                #if os(macOS)
                HStack(spacing: 10) {
                    Text(L10n.t("全书搜索", "Search"))
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(settings.theme.textColor)
                    Spacer()
                    Button(L10n.t("关闭", "Close")) { dismissModal() }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                }
                .padding(.horizontal, 16)
                .padding(.top, 10)
                #endif
                HStack {
                    TextField(L10n.t("搜索本书内容（支持中英文）", "Search in book…"), text: $searchQuery)
                        .textFieldStyle(.roundedBorder)
                        .onSubmit { performFullTextSearch() }
                    Button(L10n.t("搜索", "Search")) { performFullTextSearch() }
                        .buttonStyle(.borderedProminent)
                        .tint(settings.theme.accent)
                }
                .padding(.horizontal)
                .padding(.top, 8)

                if isSearching {
                    ProgressView(L10n.t("正在索引与检索…", "Searching…")).padding()
                } else if searchHits.isEmpty && !searchQuery.trimmingCharacters(in: .whitespaces).isEmpty {
                    ContentUnavailableView(L10n.t("未找到匹配内容", "No Matches Found"), systemImage: "magnifyingglass")
                } else {
                    List(searchHits) { hit in
                        Button {
                            if book.bookFormat == .pdf {
                                pdfPageIndex = hit.chapterIndex
                            } else {
                                goToChapter(hit.chapterIndex)
                            }
                            dismissModal()
                        } label: {
                            VStack(alignment: .leading, spacing: 4) {
                                Text(hit.chapterTitle)
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(settings.theme.accent)
                                Text(hit.snippet)
                                    .font(.subheadline)
                                    .lineLimit(3)
                            }
                            .padding(.vertical, 2)
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            #if !os(macOS)
            .navigationTitle(L10n.t("全书搜索", "Search"))
            .toolbar { Button(L10n.t("关闭", "Close")) { dismissModal() } }
            .toolbarBackground(settings.theme.sideColor, for: .navigationBar)
            .toolbarBackground(.visible, for: .navigationBar)
            #endif
        }
        .background(settings.theme.sideColor)
    }

    private var annotationsSheet: some View {
        macOSOrNavStack {
            #if os(macOS)
            if let card = inSheetQuoteCard {
                QuoteCardSheet(payload: card, initialTheme: settings.theme) {
                    inSheetQuoteCard = nil
                }
            } else if inSheetEditMode {
                noteEditorContent(inNotesSheet: true)
            } else {
            VStack(spacing: 0) {
                HStack(spacing: 10) {
                    Text(L10n.t("笔记", "Notes"))
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(settings.theme.textColor)
                    Spacer()
                    Menu(exportMenuTitle) {
                        Button(L10n.t("保存为 .md 文件…", "Save as .md…")) {
                            exportNotesMarkdownMac()
                        }
                        Button(L10n.t("复制 Markdown 到剪贴板", "Copy Markdown")) {
                            let md = buildExportMarkdown()
                            copyToClipboard(md)
                            let msg = isSelectingHighlights
                                ? L10n.t("已复制选中的 \(selectedHighlightIDs.count) 条笔记", "Copied \(selectedHighlightIDs.count) selected notes")
                                : L10n.t("已复制 Markdown 到剪贴板", "Copied Markdown")
                            showInSheetToast(msg)
                        }
                    }
                    .menuStyle(.borderlessButton)
                    .fixedSize()
                    .font(.system(size: 13))
                    .disabled(isExportDisabled)

                    if !highlights.isEmpty {
                        Button(isSelectingHighlights ? L10n.t("完成", "Done") : L10n.t("多选", "Select")) {
                            isSelectingHighlights.toggle()
                            showBatchDeleteConfirm = false
                            if !isSelectingHighlights {
                                selectedHighlightIDs.removeAll()
                            }
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                    }

                    Button(L10n.t("关闭", "Close")) { dismissModal() }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 11)
                .background(settings.theme.popupColor)

                Rectangle()
                    .fill(settings.theme.textColor.opacity(0.1))
                    .frame(height: 1)

                if let msg = inSheetToast {
                    HStack(spacing: 6) {
                        Image(systemName: "checkmark.circle.fill")
                            .foregroundStyle(settings.theme.accent)
                        Text(msg)
                            .font(.caption.weight(.medium))
                        Spacer()
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 7)
                    .background(settings.theme.accent.opacity(0.12))
                }

                if isSelectingHighlights && !highlights.isEmpty {
                    HStack(spacing: 12) {
                        if showBatchDeleteConfirm {
                            Text(L10n.t("确定删除选中的 \(selectedHighlightIDs.count) 条笔记？", "Delete \(selectedHighlightIDs.count) selected?"))
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.red)
                            Spacer()
                            Button(L10n.t("取消", "Cancel")) {
                                showBatchDeleteConfirm = false
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                            Button(L10n.t("确认删除", "Delete"), role: .destructive) {
                                let targets = highlights.filter { selectedHighlightIDs.contains($0.id) }
                                let deletedCount = targets.count
                                for item in targets { modelContext.delete(item) }
                                try? modelContext.save()
                                selectedHighlightIDs.removeAll()
                                showBatchDeleteConfirm = false
                                isSelectingHighlights = false
                                refreshAnnotations()
                                if deletedCount > 0 {
                                    showInSheetToast(L10n.t("已删除 \(deletedCount) 条笔记", "Deleted \(deletedCount) notes"))
                                }
                            }
                            .buttonStyle(.borderedProminent)
                            .tint(.red)
                            .controlSize(.small)
                        } else {
                            Button(L10n.t("全选", "Select All")) {
                                selectedHighlightIDs = Set(highlights.map(\.id))
                            }
                            .buttonStyle(.borderless)
                            .font(.caption.weight(.medium))

                            Button(L10n.t("反选", "Invert")) {
                                let allIDs = Set(highlights.map(\.id))
                                selectedHighlightIDs = allIDs.subtracting(selectedHighlightIDs)
                            }
                            .buttonStyle(.borderless)
                            .font(.caption.weight(.medium))

                            Spacer()

                            Button(
                                L10n.t("删除(\(selectedHighlightIDs.count))", "Delete(\(selectedHighlightIDs.count))"),
                                role: .destructive
                            ) {
                                showBatchDeleteConfirm = true
                            }
                            .buttonStyle(.borderedProminent)
                            .tint(.red)
                            .controlSize(.small)
                            .disabled(selectedHighlightIDs.isEmpty)
                        }
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 8)
                    .background(settings.theme.selectedColor.opacity(0.35))

                    Rectangle()
                        .fill(settings.theme.textColor.opacity(0.08))
                        .frame(height: 1)
                }

                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 12) {
                        HStack(spacing: 14) {
                            VStack(alignment: .leading, spacing: 6) {
                                Text(book.title)
                                    .font(.headline)
                                    .lineLimit(2)
                                HStack(spacing: 10) {
                                    Label(L10n.t("已读 \(progressPercent)%", "\(progressPercent)%"), systemImage: "checkmark.circle")
                                    Text("·")
                                    Text(L10n.t("共 \(highlights.count) 条笔记", "\(highlights.count) notes"))
                                }
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                Label(L10n.t("阅读时长 \(formattedReadingDuration)", "Read \(formattedReadingDuration)"), systemImage: "clock")
                                    .font(.caption)
                                    .foregroundStyle(settings.theme.detailColor)
                            }
                            Spacer(minLength: 8)
                            readerBookCoverThumbnail
                                .frame(width: 48, height: 66)
                                .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                                .shadow(color: .black.opacity(0.12), radius: 3, y: 1)
                        }
                        .padding(12)
                        .background(settings.theme.sideColor.opacity(0.55), in: RoundedRectangle(cornerRadius: 12, style: .continuous))

                        Text(L10n.t("划线与想法（\(highlights.count)）", "Highlights & Notes (\(highlights.count))"))
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(settings.theme.textColor.opacity(0.62))
                            .padding(.horizontal, 2)

                        if highlights.isEmpty {
                            Text(L10n.t("在正文中选中文字即可划线或写想法。", "Select text in the book to highlight or add a note."))
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                                .padding(.vertical, 20)
                        } else {
                            ForEach(highlights) { item in
                                let isSelected = selectedHighlightIDs.contains(item.id)
                                let isConfirmingDelete = (pendingDeleteHighlight?.id == item.id)
                                HStack(alignment: .top, spacing: 10) {
                                    if isSelectingHighlights {
                                        Button {
                                            if isSelected {
                                                selectedHighlightIDs.remove(item.id)
                                            } else {
                                                selectedHighlightIDs.insert(item.id)
                                            }
                                        } label: {
                                            Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                                                .font(.system(size: 18))
                                                .foregroundStyle(isSelected ? settings.theme.detailColor : settings.theme.textColor.opacity(0.35))
                                                .padding(.top, 2)
                                        }
                                        .buttonStyle(.plain)
                                    }

                                    VStack(alignment: .leading, spacing: 6) {
                                        HStack(spacing: 10) {
                                            Circle()
                                                .fill(HighlightColor.decode(item.color).color.swiftUIColor)
                                                .frame(width: 10, height: 10)
                                            Text(item.chapterTitle)
                                                .font(.caption)
                                                .foregroundStyle(.secondary)
                                                .lineLimit(1)
                                            Spacer()
                                            if !isSelectingHighlights {
                                                if isConfirmingDelete {
                                                    Button(L10n.t("取消", "Cancel")) {
                                                        pendingDeleteHighlight = nil
                                                    }
                                                    .buttonStyle(.bordered)
                                                    .controlSize(.mini)

                                                    Button(L10n.t("确认删除", "Delete"), role: .destructive) {
                                                        modelContext.delete(item)
                                                        try? modelContext.save()
                                                        selectedHighlightIDs.remove(item.id)
                                                        pendingDeleteHighlight = nil
                                                        refreshAnnotations()
                                                        showInSheetToast(L10n.t("已删除笔记", "Note deleted"))
                                                    }
                                                    .buttonStyle(.borderedProminent)
                                                    .tint(.red)
                                                    .controlSize(.mini)
                                                } else {
                                                    Button(L10n.t("卡片", "Card")) {
                                                        let ctx = extractQuoteContext(forQuote: item.quote, inChapter: item.chapterIndex)
                                                        inSheetQuoteCard = QuoteCardPayload(
                                                            quote: item.quote,
                                                            contextBefore: ctx.before,
                                                            contextAfter: ctx.after,
                                                            note: item.note,
                                                            bookTitle: book.title,
                                                            author: book.author,
                                                            chapterTitle: item.chapterTitle
                                                        )
                                                    }
                                                    .buttonStyle(.borderless)
                                                    .font(.system(size: 12.5, weight: .medium))

                                                    Button(L10n.t("编辑", "Edit")) {
                                                        editingHighlight = item
                                                        draftNoteText = item.note
                                                        let decoded = HighlightColor.decode(item.color)
                                                        draftHighlightColor = decoded.color
                                                        draftHighlightStyle = decoded.style
                                                        showEditorDeleteConfirm = false
                                                        inSheetEditMode = true
                                                    }
                                                    .buttonStyle(.borderless)
                                                    .font(.system(size: 12.5, weight: .medium))

                                                    Button(L10n.t("删除", "Delete"), role: .destructive) {
                                                        pendingDeleteHighlight = item
                                                    }
                                                    .buttonStyle(.borderless)
                                                    .font(.system(size: 12.5, weight: .medium))
                                                }
                                            }
                                        }

                                        VStack(alignment: .leading, spacing: 6) {
                                            Text(item.quote)
                                                .font(.subheadline)
                                                .frame(maxWidth: .infinity, alignment: .leading)
                                            if !item.note.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                                                Text(L10n.t("想法：\(item.note)", "Note: \(item.note)"))
                                                    .font(.caption)
                                                    .padding(8)
                                                    .frame(maxWidth: .infinity, alignment: .leading)
                                                    .background(.secondary.opacity(0.1), in: RoundedRectangle(cornerRadius: 8))
                                            }
                                        }
                                        .contentShape(Rectangle())
                                        .onTapGesture {
                                            if isSelectingHighlights {
                                                if isSelected {
                                                    selectedHighlightIDs.remove(item.id)
                                                } else {
                                                    selectedHighlightIDs.insert(item.id)
                                                }
                                            } else {
                                                if item.chapterIndex == chapterIndex {
                                                    webBridge.scrollToQuote(item.quote)
                                                } else {
                                                    webBridge.scrollToQuote(item.quote)
                                                    goToChapter(item.chapterIndex)
                                                }
                                                dismissModal()
                                            }
                                        }
                                    }
                                }
                                .padding(10)
                                .background(settings.theme.sideColor.opacity(0.42), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                            }
                        }
                    }
                    .padding(14)
                }
                .onDisappear {
                    isSelectingHighlights = false
                    selectedHighlightIDs.removeAll()
                }
            }
            }
            #else
            VStack(spacing: 0) {
            List {
                // 手账风顶部书籍概览卡（封面 + 书名 + 阅读时长 + 笔记数）
                Section {
                    HStack(spacing: 14) {
                        VStack(alignment: .leading, spacing: 6) {
                            Text(book.title)
                                .font(.headline)
                                .lineLimit(2)
                            HStack(spacing: 10) {
                                Label(L10n.t("已读 \(progressPercent)%", "\(progressPercent)%"), systemImage: "checkmark.circle")
                                Text("·")
                                Text(L10n.t("共 \(highlights.count) 条笔记", "\(highlights.count) notes"))
                            }
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            Label(L10n.t("阅读时长 \(formattedReadingDuration)", "Read \(formattedReadingDuration)"), systemImage: "clock")
                                .font(.caption)
                                .foregroundStyle(settings.theme.detailColor)
                        }
                        Spacer(minLength: 8)
                        readerBookCoverThumbnail
                            .frame(width: 48, height: 66)
                            .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                            .shadow(color: .black.opacity(0.12), radius: 3, y: 1)
                    }
                    .padding(.vertical, 6)
                }

                Section {
                    #if os(macOS)
                    Text(L10n.t("划线与想法（\(highlights.count)）", "Highlights & Notes (\(highlights.count))"))
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(settings.theme.textColor.opacity(0.62))
                        .listRowBackground(Color.clear)
                        .listRowSeparator(.hidden)
                    #endif
                    if highlights.isEmpty {
                        Text(L10n.t("在正文中选中文字即可划线或写想法。", "Select text in the book to highlight or add a note."))
                            .foregroundStyle(.secondary)
                    } else {
                        #if !os(macOS)
                        if isSelectingHighlights {
                            HStack(spacing: 12) {
                                Button(L10n.t("全选", "Select All")) {
                                    selectedHighlightIDs = Set(highlights.map(\.id))
                                }
                                .buttonStyle(.borderless)
                                .font(.caption.weight(.medium))

                                Button(L10n.t("反选", "Invert")) {
                                    let allIDs = Set(highlights.map(\.id))
                                    selectedHighlightIDs = allIDs.subtracting(selectedHighlightIDs)
                                }
                                .buttonStyle(.borderless)
                                .font(.caption.weight(.medium))

                                Spacer()

                                Button(
                                    L10n.t("删除(\(selectedHighlightIDs.count))", "Delete(\(selectedHighlightIDs.count))"),
                                    role: .destructive
                                ) {
                                    showBatchDeleteConfirm = true
                                }
                                .buttonStyle(.borderless)
                                .font(.caption.weight(.semibold))
                                .disabled(selectedHighlightIDs.isEmpty)
                            }
                            .padding(.vertical, 2)
                        }
                        #endif

                        ForEach(highlights) { item in
                            let isSelected = selectedHighlightIDs.contains(item.id)
                            HStack(alignment: .top, spacing: 10) {
                                if isSelectingHighlights {
                                    Button {
                                        if isSelected {
                                            selectedHighlightIDs.remove(item.id)
                                        } else {
                                            selectedHighlightIDs.insert(item.id)
                                        }
                                    } label: {
                                        Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                                            .font(.system(size: 20))
                                            .foregroundStyle(isSelected ? settings.theme.detailColor : settings.theme.textColor.opacity(0.35))
                                            .padding(.top, 2)
                                    }
                                    .buttonStyle(.borderless)
                                }

                                VStack(alignment: .leading, spacing: 6) {
                                    HStack(spacing: 10) {
                                        Circle()
                                            .fill(HighlightColor.decode(item.color).color.swiftUIColor)
                                            .frame(width: 10, height: 10)
                                        Text(item.chapterTitle)
                                            .font(.caption)
                                            .foregroundStyle(.secondary)
                                            .lineLimit(1)
                                        Spacer()
                                        if !isSelectingHighlights {
                                            Button(L10n.t("卡片", "Card")) {
                                                let ctx = extractQuoteContext(forQuote: item.quote, inChapter: item.chapterIndex)
                                                let payload = QuoteCardPayload(
                                                    quote: item.quote,
                                                    contextBefore: ctx.before,
                                                    contextAfter: ctx.after,
                                                    note: item.note,
                                                    bookTitle: book.title,
                                                    author: book.author,
                                                    chapterTitle: item.chapterTitle
                                                )
                                                activeModal = nil
                                                DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
                                                    activeModal = .quoteCard(payload)
                                                }
                                            }
                                            .buttonStyle(.borderless)
                                            .font(.caption)

                                            Button(L10n.t("编辑", "Edit")) {
                                                editingHighlight = item
                                                draftNoteText = item.note
                                                let decoded = HighlightColor.decode(item.color)
                                                draftHighlightColor = decoded.color
                                                draftHighlightStyle = decoded.style
                                                reopenAnnotationsAfterEdit = true
                                                activeModal = nil
                                                DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
                                                    activeModal = .noteEditor
                                                }
                                            }
                                            .buttonStyle(.borderless)
                                            .font(.caption)

                                            Button(L10n.t("删除", "Delete"), role: .destructive) {
                                                pendingDeleteHighlight = item
                                            }
                                            .buttonStyle(.borderless)
                                            .font(.caption)
                                        }
                                    }
                                    Text(item.quote)
                                        .font(.subheadline)
                                    if !item.note.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                                        Text(L10n.t("想法：\(item.note)", "Note: \(item.note)"))
                                            .font(.caption)
                                            .padding(8)
                                            .frame(maxWidth: .infinity, alignment: .leading)
                                            .background(.secondary.opacity(0.1), in: RoundedRectangle(cornerRadius: 8))
                                    }
                                }
                                .contentShape(Rectangle())
                                .onTapGesture {
                                    if isSelectingHighlights {
                                        if isSelected {
                                            selectedHighlightIDs.remove(item.id)
                                        } else {
                                            selectedHighlightIDs.insert(item.id)
                                        }
                                    } else {
                                        if item.chapterIndex == chapterIndex {
                                            webBridge.scrollToQuote(item.quote)
                                        } else {
                                            webBridge.scrollToQuote(item.quote)
                                            goToChapter(item.chapterIndex)
                                        }
                                        dismissModal()
                                    }
                                }
                            }
                            .padding(.vertical, 4)
                            .listRowBackground(Color.clear)
                        }
                    }
                } header: {
                    #if !os(macOS)
                    Text(L10n.t("划线与想法（\(highlights.count)）", "Highlights & Notes (\(highlights.count))"))
                    #endif
                }
            }
            .scrollIndicators(.hidden)
            .navigationTitle(L10n.t("笔记", "Notes"))
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Menu(exportMenuTitle) {
                        Button(L10n.t("保存为 .md 文件…", "Save as .md…")) {
                            let md = buildExportMarkdown()
                            exportMarkdownDoc = MarkdownExportDocument(text: md)
                            dismissModal()
                            DispatchQueue.main.asyncAfter(deadline: .now() + 0.28) {
                                showMarkdownExporter = true
                            }
                        }
                        Button(L10n.t("复制 Markdown 到剪贴板", "Copy Markdown")) {
                            let md = buildExportMarkdown()
                            copyToClipboard(md)
                            let msg = isSelectingHighlights
                                ? L10n.t("已复制选中的 \(selectedHighlightIDs.count) 条笔记到剪贴板", "Copied \(selectedHighlightIDs.count) selected notes")
                                : L10n.t("已将全书笔记 Markdown 复制到剪贴板", "Copied notes Markdown to clipboard")
                            showToast(msg)
                        }
                    }
                    .disabled(isExportDisabled)
                }
                ToolbarItem(placement: .confirmationAction) {
                    HStack(spacing: 12) {
                        if !highlights.isEmpty {
                            Button(isSelectingHighlights ? L10n.t("完成", "Done") : L10n.t("多选", "Select")) {
                                withAnimation(EchoMotion.micro) {
                                    isSelectingHighlights.toggle()
                                    if !isSelectingHighlights {
                                        selectedHighlightIDs.removeAll()
                                    }
                                }
                            }
                        }
                        Button(L10n.t("关闭", "Close")) { dismissModal() }
                    }
                }
            }
            .confirmationDialog(
                L10n.t("确定删除这条笔记吗？", "Delete this note?"),
                isPresented: Binding(
                    get: { pendingDeleteHighlight != nil },
                    set: { if !$0 { pendingDeleteHighlight = nil } }
                ),
                titleVisibility: .visible
            ) {
                Button(L10n.t("删除", "Delete"), role: .destructive) {
                    if let target = pendingDeleteHighlight {
                        modelContext.delete(target)
                        try? modelContext.save()
                        selectedHighlightIDs.remove(target.id)
                        refreshAnnotations()
                        showToast(L10n.t("已删除笔记", "Note deleted"))
                    }
                    pendingDeleteHighlight = nil
                }
                Button(L10n.t("取消", "Cancel"), role: .cancel) {
                    pendingDeleteHighlight = nil
                }
            }
            .confirmationDialog(
                L10n.t("确定删除选中的 \(selectedHighlightIDs.count) 条笔记吗？", "Delete \(selectedHighlightIDs.count) selected notes?"),
                isPresented: $showBatchDeleteConfirm,
                titleVisibility: .visible
            ) {
                Button(
                    L10n.t("删除 \(selectedHighlightIDs.count) 条笔记", "Delete \(selectedHighlightIDs.count) Notes"),
                    role: .destructive
                ) {
                    let targets = highlights.filter { selectedHighlightIDs.contains($0.id) }
                    let deletedCount = targets.count
                    for item in targets {
                        modelContext.delete(item)
                    }
                    try? modelContext.save()
                    selectedHighlightIDs.removeAll()
                    isSelectingHighlights = false
                    refreshAnnotations()
                    if deletedCount > 0 {
                        showToast(L10n.t("已删除 \(deletedCount) 条笔记", "Deleted \(deletedCount) notes"))
                    }
                }
                Button(L10n.t("取消", "Cancel"), role: .cancel) {}
            }
            .confirmationDialog(
                L10n.t("确定删除这条书签吗？", "Delete this bookmark?"),
                isPresented: Binding(
                    get: { pendingDeleteBookmark != nil },
                    set: { if !$0 { pendingDeleteBookmark = nil } }
                ),
                titleVisibility: .visible
            ) {
                Button(L10n.t("删除", "Delete"), role: .destructive) {
                    if let target = pendingDeleteBookmark {
                        modelContext.delete(target)
                        try? modelContext.save()
                        refreshAnnotations()
                        showToast(L10n.t("已删除书签", "Bookmark deleted"))
                    }
                    pendingDeleteBookmark = nil
                }
                Button(L10n.t("取消", "Cancel"), role: .cancel) {
                    pendingDeleteBookmark = nil
                }
            }
            .onDisappear {
                isSelectingHighlights = false
                selectedHighlightIDs.removeAll()
            }
            }
            #endif
        }
    }

    private var bookmarksSheet: some View {
        macOSOrNavStack {
            VStack(spacing: 0) {
                #if os(macOS)
                HStack(spacing: 10) {
                    Text(L10n.t("书签（\(bookmarks.count)）", "Bookmarks (\(bookmarks.count))"))
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(settings.theme.textColor)
                    Spacer()
                    Button(L10n.t("关闭", "Close")) { dismissModal() }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 10)
                .background(settings.theme.popupColor)

                Rectangle()
                    .fill(settings.theme.textColor.opacity(0.1))
                    .frame(height: 1)
                #endif

                List {
                    if bookmarks.isEmpty {
                        Text(L10n.t("点击顶部书签图标可收藏当前位置。", "Tap the bookmark icon at the top to save this location."))
                            .foregroundStyle(.secondary)
                            .listRowBackground(Color.clear)
                    } else {
                        ForEach(bookmarks) { bm in
                            HStack {
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(bm.chapterTitle).font(.subheadline.weight(.medium))
                                    if !bm.excerpt.isEmpty {
                                        Text(bm.excerpt).font(.caption).foregroundStyle(.secondary).lineLimit(2)
                                    }
                                }
                                Spacer()
                                Button(L10n.t("跳转", "Go")) {
                                    if book.bookFormat == .pdf {
                                        pdfPageIndex = bm.pdfPage
                                    } else {
                                        goToChapter(bm.chapterIndex, scroll: bm.scrollOffset)
                                    }
                                    dismissModal()
                                }
                                .buttonStyle(.borderless)
                                .font(.caption)
                                if pendingDeleteBookmark?.id == bm.id {
                                    Button(L10n.t("取消", "Cancel")) {
                                        pendingDeleteBookmark = nil
                                    }
                                    .buttonStyle(.bordered)
                                    .controlSize(.mini)
                                    Button(L10n.t("确认删除", "Delete"), role: .destructive) {
                                        modelContext.delete(bm)
                                        try? modelContext.save()
                                        pendingDeleteBookmark = nil
                                        refreshAnnotations()
                                        showToast(L10n.t("已删除书签", "Bookmark deleted"))
                                    }
                                    .buttonStyle(.borderedProminent)
                                    .tint(.red)
                                    .controlSize(.mini)
                                } else {
                                    Button(role: .destructive) {
                                        pendingDeleteBookmark = bm
                                    } label: {
                                        Image(systemName: "trash")
                                    }
                                    .buttonStyle(.borderless)
                                    .foregroundStyle(.red)
                                }
                            }
                            .padding(.vertical, 4)
                            .listRowBackground(Color.clear)
                        }
                    }
                }
                .scrollIndicators(.hidden)
                #if !os(macOS)
                .navigationTitle(L10n.t("书签", "Bookmarks"))
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) {
                        Button(L10n.t("关闭", "Close")) { dismissModal() }
                    }
                }
                #endif
            }
        }
    }

    private var settingsSheet: some View {
        let cardFill = settings.theme.backgroundColor.opacity(settings.theme.isDark ? 0.55 : 0.68)
        return macOSOrNavStack {
            VStack(spacing: 0) {
                #if os(macOS)
                HStack(spacing: 10) {
                    Text(L10n.t("排版与主题", "Appearance"))
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(settings.theme.textColor)
                    Spacer()
                    Button(L10n.t("完成", "Done")) { dismissModal() }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 10)
                .background(settings.theme.popupColor)
                Rectangle()
                    .fill(settings.theme.textColor.opacity(0.1))
                    .frame(height: 1)
                #endif
            Form {
                Group {
                Section {
                    // 1. 跨设备人体工学 4 档预设：小 / 标准 / 偏大 / 超大
                    HStack(spacing: 8) {
                        ForEach(ReaderFontSizePreset.allCases) { preset in
                            let isActive = settings.activeFontSizePreset(compact: isCompactLayout) == preset
                            Button {
                                settings.fontSize = preset.pointSize(compact: isCompactLayout)
                            } label: {
                                Text(preset.displayName)
                                    .font(.subheadline.weight(isActive ? .semibold : .regular))
                                    .frame(maxWidth: .infinity)
                                    .padding(.vertical, 8)
                                    .background(
                                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                                            .fill(isActive ? settings.theme.accent.opacity(0.18) : Color.secondary.opacity(0.08))
                                    )
                                    .overlay(
                                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                                            .stroke(isActive ? settings.theme.accent : .clear, lineWidth: 1.2)
                                    )
                                    .foregroundStyle(isActive ? settings.theme.detailColor : settings.theme.textColor)
                                    .contentShape(Rectangle())
                            }
                            .buttonStyle(.borderless)
                        }
                    }
                    .padding(.vertical, 2)

                    // 2. 9 档精准刻度微调（A- / 刻度滑轨 / A+）
                    let sizeSteps = ReaderFontSizePreset.steps(compact: isCompactLayout)
                    let activeIdx = settings.nearestFontSizeStepIndex(compact: isCompactLayout)
                    let stepBinding = Binding<Double>(
                        get: { Double(settings.nearestFontSizeStepIndex(compact: isCompactLayout)) },
                        set: { newIndex in
                            let idx = min(max(Int(newIndex.rounded()), 0), sizeSteps.count - 1)
                            settings.fontSize = sizeSteps[idx]
                        }
                    )
                    VStack(spacing: 6) {
                        HStack(spacing: 10) {
                            Button {
                                settings.stepFontSize(delta: -1, compact: isCompactLayout)
                            } label: {
                                Text("A-")
                                    .font(.subheadline.weight(.medium))
                                    .frame(width: 38, height: 30)
                                    .background(
                                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                                            .fill(Color.secondary.opacity(0.12))
                                    )
                                    .foregroundStyle(activeIdx <= 0 ? settings.theme.textColor.opacity(0.32) : settings.theme.textColor)
                                    .contentShape(Rectangle())
                            }
                            .buttonStyle(.borderless)
                            .disabled(activeIdx <= 0)

                            Slider(value: stepBinding, in: 0...Double(sizeSteps.count - 1), step: 1)
                                .tint(settings.theme.accent)

                            Button {
                                settings.stepFontSize(delta: 1, compact: isCompactLayout)
                            } label: {
                                Text("A+")
                                    .font(.subheadline.weight(.semibold))
                                    .frame(width: 38, height: 30)
                                    .background(
                                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                                            .fill(Color.secondary.opacity(0.12))
                                    )
                                    .foregroundStyle(activeIdx >= sizeSteps.count - 1 ? settings.theme.textColor.opacity(0.32) : settings.theme.textColor)
                                    .contentShape(Rectangle())
                            }
                            .buttonStyle(.borderless)
                            .disabled(activeIdx >= sizeSteps.count - 1)
                        }

                        // 刻度指示点（与左右按钮等宽对称）
                        HStack {
                            Spacer().frame(width: 48)
                            HStack(spacing: 0) {
                                ForEach(0..<sizeSteps.count, id: \.self) { idx in
                                    Circle()
                                        .fill(idx == activeIdx ? settings.theme.detailColor : settings.theme.textColor.opacity(0.22))
                                        .frame(width: idx == activeIdx ? 6 : 4, height: idx == activeIdx ? 6 : 4)
                                    if idx < sizeSteps.count - 1 {
                                        Spacer(minLength: 0)
                                    }
                                }
                            }
                            Spacer().frame(width: 48)
                        }
                    }

                    // 3. 字重切换：轻盈 / 标准
                    HStack {
                        Text(L10n.t("字重", "Weight"))
                            .font(.subheadline)
                        Spacer()
                        Picker(L10n.t("字重", "Weight"), selection: $settings.fontWeight) {
                            ForEach(ReaderFontWeight.allCases) { weight in
                                Text(weight.displayName).tag(weight)
                            }
                        }
                        .pickerStyle(.segmented)
                        .frame(maxWidth: 160)
                    }

                    // 4. 精选四款字体（内置霞鹜文楷 + Inter，跨端一致；静态两行避免 iOS Form 内 LazyVGrid 滚动卡顿）
                    let allFonts = ReaderFontFamily.allCases
                    VStack(spacing: 10) {
                        ForEach([0, 2], id: \.self) { rowStart in
                            HStack(spacing: 10) {
                                ForEach(rowStart..<min(rowStart + 2, allFonts.count), id: \.self) { idx in
                                    let font = allFonts[idx]
                                    let isSelected = settings.fontFamily == font
                                    Button {
                                        settings.fontFamily = font
                                    } label: {
                                        VStack(spacing: 3) {
                                            Text(font.previewSample)
                                                .font(font.previewFontName(weight: settings.fontWeight).map { .custom($0, size: 18) } ?? .body)
                                                .foregroundStyle(isSelected ? settings.theme.detailColor : settings.theme.textColor)
                                            Text(font.displayName)
                                                .font(.caption.weight(isSelected ? .semibold : .regular))
                                                .foregroundStyle(isSelected ? settings.theme.detailColor : .primary)
                                            Text(font.subtitle)
                                                .font(.caption2)
                                                .foregroundStyle(.secondary)
                                        }
                                        .frame(maxWidth: .infinity)
                                        .padding(.vertical, 9)
                                        .background(
                                            RoundedRectangle(cornerRadius: 10, style: .continuous)
                                                .fill(isSelected ? settings.theme.accent.opacity(0.14) : Color.secondary.opacity(0.08))
                                        )
                                        .overlay(
                                            RoundedRectangle(cornerRadius: 10, style: .continuous)
                                                .stroke(isSelected ? settings.theme.accent : .clear, lineWidth: 1.5)
                                        )
                                        .contentShape(Rectangle())
                                    }
                                    .buttonStyle(.borderless)
                                }
                            }
                        }
                    }
                    .padding(.vertical, 4)
                } header: {
                    HStack {
                        Text(L10n.t("字体与字号", "Font & Size"))
                        Spacer()
                        Text("\(Int(settings.fontSize)) pt")
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                }

                Section(L10n.t("书架与阅读配色", "Library & Reader Theme")) {
                    HStack(spacing: 6) {
                        ForEach(ReaderTheme.allCases) { theme in
                            Button {
                                settings.theme = theme
                            } label: {
                                VStack(spacing: 7) {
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
                                        .frame(width: 30, height: 30)
                                        .overlay(
                                            Circle()
                                                .stroke(theme.textColor.opacity(0.16), lineWidth: 0.75)
                                        )
                                        .padding(3)
                                        .overlay(
                                            Circle()
                                                .stroke(settings.theme == theme ? settings.theme.detailColor : .clear, lineWidth: 1.5)
                                        )
                                    Text(theme.displayName)
                                        .font(.caption)
                                        .lineLimit(1)
                                        .foregroundStyle(settings.theme == theme ? settings.theme.detailColor : .primary)
                                }
                                .padding(.vertical, 6)
                                .frame(maxWidth: .infinity)
                                .background(
                                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                                        .fill(settings.theme == theme ? theme.selectedColor.opacity(0.45) : .clear)
                                )
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.borderless)
                        }
                    }
                    .padding(.vertical, 4)
                }

                Section(L10n.t("页面布局与翻页", "Layout & Paging")) {
                    if !isCompactLayout {
                        Picker(L10n.t("布局模式", "Layout"), selection: $settings.pageLayout) {
                            ForEach(ReaderPageLayout.allCases) { layout in
                                Text(layout.displayName).tag(layout)
                            }
                        }
                        .pickerStyle(.segmented)
                    }

                    if settings.pageLayout == .single || isCompactLayout {
                        Picker(L10n.t("翻页方式", "Turn Mode"), selection: $settings.turnMode) {
                            ForEach(ReaderTurnMode.allCases) { mode in
                                Text(mode.displayName).tag(mode)
                            }
                        }
                        .pickerStyle(.segmented)
                    } else {
                        Text(L10n.t("双页模式自动使用左右真实翻页（支持点击左右边缘、←/→ 键或滚轮翻页）。", "Two-page mode uses horizontal page turning."))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }

                Section(L10n.t("间距与缩进", "Spacing")) {
                    let trackFill = settings.theme.textColor.opacity(settings.theme.isDark ? 0.16 : 0.09)
                    let activeFill = settings.theme.accent.opacity(settings.theme.isDark ? 0.34 : 0.22)
                    VStack(spacing: 10) {
                        ReaderCapsuleSlider(
                            value: $settings.lineHeight,
                            range: 1.35...2.3,
                            step: 0.05,
                            leadingLabel: L10n.t("紧", "Tight"),
                            trailingLabel: L10n.t("松", "Loose"),
                            knobText: String(format: "%.2f", settings.lineHeight),
                            trackFill: trackFill,
                            activeFill: activeFill,
                            knobFill: settings.theme.backgroundColor,
                            labelColor: settings.theme.textColor.opacity(0.7),
                            knobTextColor: settings.theme.textColor,
                            height: 34
                        )

                        ReaderCapsuleSlider(
                            value: $settings.horizontalPadding,
                            range: 16...110,
                            step: 4,
                            leadingLabel: L10n.t("窄边距", "Narrow"),
                            trailingLabel: L10n.t("宽边距", "Wide"),
                            knobText: "\(Int(settings.horizontalPadding))",
                            trackFill: trackFill,
                            activeFill: activeFill,
                            knobFill: settings.theme.backgroundColor,
                            labelColor: settings.theme.textColor.opacity(0.7),
                            knobTextColor: settings.theme.textColor,
                            height: 34
                        )

                        ReaderCapsuleSlider(
                            value: $settings.paragraphSpacing,
                            range: 0.25...1.8,
                            step: 0.05,
                            leadingLabel: L10n.t("紧段距", "Close"),
                            trailingLabel: L10n.t("宽段距", "Open"),
                            knobText: String(format: "%.2f", settings.paragraphSpacing),
                            trackFill: trackFill,
                            activeFill: activeFill,
                            knobFill: settings.theme.backgroundColor,
                            labelColor: settings.theme.textColor.opacity(0.7),
                            knobTextColor: settings.theme.textColor,
                            height: 34
                        )
                    }
                    .padding(.vertical, 4)

                    Toggle(L10n.t("段首缩进（首行空两格）", "First-Line Indent"), isOn: $settings.firstLineIndent)
                        .tint(settings.theme.accent)
                }

                Section(L10n.t("听书音色", "Speech Voice")) {
                    Toggle(L10n.t("聚光灯听读模式（淡化非当前段）", "Spotlight Focus (Dim Other Paragraphs)"), isOn: $settings.speechSpotlightMode)
                        .tint(settings.theme.detailColor)
                    Picker(L10n.t("朗读人声", "Voice"), selection: $speech.selectedVoiceIdentifier) {
                        if SherpaOnnxOfflineTTS.isRuntimeAvailable && voicePack.status.isInstalled {
                            Text(L10n.t("阅声离线 · 温润女声（Kokoro 自然）", "EchoRead Offline · Female")).tag(OfflineVoicePackManager.femaleVoiceID)
                            Text(L10n.t("阅声离线 · 沉稳男声（Kokoro 自然）", "EchoRead Offline · Male")).tag(OfflineVoicePackManager.maleVoiceID)
                        }
                        if speech.customTTSConfig.isConfigured {
                            ForEach(speech.customTTSConfig.parsedVoices, id: \.self) { vName in
                                Text(L10n.t("自定义接口 · \(vName)", "Custom · \(vName)")).tag(CustomTTSClient.voiceID(for: vName))
                            }
                        }
                        Text(L10n.t("系统自动优选（中文书不切英文）", "System Auto (Match Book Language)")).tag("")
                        ForEach(ReaderSpeechController.curatedVoices()) { voice in
                            Text(voice.displayName).tag(voice.id)
                        }
                    }

                    // 阅声离线自然语音包（仅在链接了 sherpa-onnx 运行时的平台显示）
                    if SherpaOnnxOfflineTTS.isRuntimeAvailable {
                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            Label(L10n.t("阅声离线自然人声包（1男1女）", "EchoRead Offline Natural Voices"), systemImage: "waveform.badge.mic")
                                .font(.subheadline.weight(.medium))
                            Spacer()
                            if case .installed(let mb) = voicePack.status {
                                Text(L10n.t("已安装 · \(mb) MB", "Installed · \(mb) MB"))
                                    .font(.caption2.weight(.medium))
                                    .foregroundStyle(settings.theme.detailColor)
                            }
                        }

                        switch voicePack.status {
                        case .notInstalled:
                            Text(L10n.t("约 101 MB，含精选温润女声与沉稳男声（中英混读），下载后飞行模式永久离线可用。", "~101 MB (1 Female + 1 Male, ZH+EN). 100% offline in airplane mode."))
                                .font(.caption)
                                .foregroundStyle(.secondary)
                    VStack(spacing: 10) {
                        HStack(spacing: 10) {
                            Button {
                                voicePack.startDownload()
                            } label: {
                                Label(L10n.t("一键下载", "Download"), systemImage: "arrow.down.circle.fill")
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(settings.theme.backgroundColor)
                                    .padding(.horizontal, 14)
                                    .padding(.vertical, 8)
                                    .background(settings.theme.detailColor, in: Capsule())
                            }
                            .buttonStyle(.plain)

                            Button {
                                showVoicePackImporter = true
                            } label: {
                                Label(L10n.t("本地导入 .zip", "Import .zip"), systemImage: "folder")
                                    .font(.caption.weight(.medium))
                                    .foregroundStyle(settings.theme.textColor)
                                    .padding(.horizontal, 12)
                                    .padding(.vertical, 8)
                                    .background(settings.theme.textColor.opacity(0.10), in: Capsule())
                            }
                            .buttonStyle(.plain)
                        }
                    }

                        case .downloading(let progress, let detail):
                            ProgressView(value: progress)
                                .tint(settings.theme.detailColor)
                            HStack {
                                Text(detail)
                                    .font(.caption2.monospacedDigit())
                                    .foregroundStyle(.secondary)
                                Spacer()
                                Button(L10n.t("取消", "Cancel"), role: .cancel) {
                                    voicePack.cancelDownload()
                                }
                                .font(.caption)
                            }

                        case .installing:
                            HStack(spacing: 8) {
                                ProgressView()
                                    .controlSize(.small)
                                Text(L10n.t("正在解压并校验离线模型…", "Extracting & verifying model…"))
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }

                        case .installed:
                            HStack(spacing: 8) {
                                Button {
                                    speech.selectedVoiceIdentifier = OfflineVoicePackManager.femaleVoiceID
                                } label: {
                                    Text(L10n.t("温润女声", "Female"))
                                        .font(.caption.weight(.medium))
                                }
                                .buttonStyle(.bordered)
                                .tint(speech.selectedVoiceIdentifier == OfflineVoicePackManager.femaleVoiceID ? settings.theme.detailColor : .secondary)

                                Button {
                                    speech.selectedVoiceIdentifier = OfflineVoicePackManager.maleVoiceID
                                } label: {
                                    Text(L10n.t("沉稳男声", "Male"))
                                        .font(.caption.weight(.medium))
                                }
                                .buttonStyle(.bordered)
                                .tint(speech.selectedVoiceIdentifier == OfflineVoicePackManager.maleVoiceID ? settings.theme.detailColor : .secondary)

                                Spacer()

                                Button(L10n.t("删除语音包", "Remove"), role: .destructive) {
                                    if speech.selectedVoiceIdentifier == OfflineVoicePackManager.femaleVoiceID
                                        || speech.selectedVoiceIdentifier == OfflineVoicePackManager.maleVoiceID {
                                        speech.selectedVoiceIdentifier = ""
                                    }
                                    voicePack.deleteVoicePack()
                                }
                                .font(.caption)
                            }

                        case .failed(let msg):
                            Text(msg)
                                .font(.caption)
                                .foregroundStyle(.red)
                            HStack(spacing: 10) {
                                Button {
                                    voicePack.startDownload()
                                } label: {
                                    Text(L10n.t("重试下载", "Retry"))
                                        .font(.caption.weight(.semibold))
                                        .foregroundStyle(settings.theme.backgroundColor)
                                        .padding(.horizontal, 14)
                                        .padding(.vertical, 7)
                                        .background(settings.theme.detailColor, in: Capsule())
                                }
                                .buttonStyle(.plain)

                                Button {
                                    showVoicePackImporter = true
                                } label: {
                                    Text(L10n.t("本地导入 .zip", "Import .zip"))
                                        .font(.caption.weight(.medium))
                                        .foregroundStyle(settings.theme.textColor)
                                        .padding(.horizontal, 12)
                                        .padding(.vertical, 7)
                                        .background(settings.theme.textColor.opacity(0.10), in: Capsule())
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                    .padding(.vertical, 4)
                    }

                    Text(L10n.t(
                        "推荐在系统「设置 → 辅助功能 → 朗读内容 → 声音 → 中文」下载免费高品质人声（悦 / 丽莲 / 翰），零延迟、不发热且支持高倍速。",
                        "Tip: Download Apple's free Premium voices (Yue / Lilian / Han) in Settings → Accessibility → Spoken Content → Voices for zero-latency playback."
                    ))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                Section(L10n.t("自定义 TTS 接口（OpenAI /v1/audio/speech）", "Custom TTS API (/v1/audio/speech)")) {
                    TextField(L10n.t("接口地址（如 http://127.0.0.1:8880/v1/audio/speech）", "Endpoint URL (e.g. http://127.0.0.1:8880/v1/audio/speech)"), text: $speech.customTTSConfig.endpointURL)
                        #if os(iOS)
                        .keyboardType(.URL)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        #endif
                    TextField(L10n.t("Model（如 kokoro / tts-1 / cosyvoice）", "Model (e.g. kokoro / tts-1)"), text: $speech.customTTSConfig.model)
                        #if os(iOS)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        #endif
                    TextField(L10n.t("Voice 音色名（如 zf_001 / zm_009 / alloy）", "Voice (e.g. zf_001 / alloy)"), text: $speech.customTTSConfig.voice)
                        #if os(iOS)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        #endif
                    SecureField(L10n.t("API Key（本机/局域网服务可留空）", "API Key (optional for local server)"), text: $speech.customTTSConfig.apiKey)

                    HStack(spacing: 10) {
                        Button {
                            guard !isTestingCustomTTS else { return }
                            isTestingCustomTTS = true
                            customTTSTestStatus = nil
                            let cfg = speech.customTTSConfig
                            Task {
                                do {
                                    try await speech.previewCustomTTS(config: cfg)
                                    customTTSTestStatus = L10n.t("✓ 试听成功，接口正常", "✓ Test succeeded")
                                } catch {
                                    customTTSTestStatus = "✕ \(error.localizedDescription)"
                                }
                                isTestingCustomTTS = false
                            }
                        } label: {
                            HStack(spacing: 6) {
                                if isTestingCustomTTS {
                                    ProgressView().controlSize(.small)
                                } else {
                                    Image(systemName: "play.circle")
                                }
                                Text(L10n.t("试听测试", "Test Voice"))
                            }
                            .font(.caption.weight(.medium))
                        }
                        .buttonStyle(.bordered)
                        .disabled(!speech.customTTSConfig.isConfigured || isTestingCustomTTS)

                        Button {
                            speech.selectedVoiceIdentifier = CustomTTSClient.voiceIdentifier
                            showToast(L10n.t("已切换为自定义 TTS 接口朗读", "Switched to Custom TTS"))
                        } label: {
                            Text(speech.selectedVoiceIdentifier == CustomTTSClient.voiceIdentifier ? L10n.t("当前已启用", "Active") : L10n.t("启用此接口", "Use Custom"))
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(speech.customTTSConfig.isConfigured ? settings.theme.backgroundColor : settings.theme.textColor.opacity(0.35))
                                .padding(.horizontal, 14)
                                .padding(.vertical, 7)
                                .background(
                                    speech.customTTSConfig.isConfigured ? settings.theme.detailColor : settings.theme.textColor.opacity(0.10),
                                    in: Capsule()
                                )
                        }
                        .buttonStyle(.plain)
                        .disabled(!speech.customTTSConfig.isConfigured)
                    }

                    if let statusText = customTTSTestStatus {
                        Text(statusText)
                            .font(.caption)
                            .foregroundStyle(statusText.hasPrefix("✓") ? settings.theme.detailColor : .red)
                    }

                    Text(L10n.t("支持本机或局域网运行的 Kokoro-FastAPI、VoiceStudio、CosyVoice、Fish Speech、GPT-SoVITS 或任意 OpenAI 兼容服务。", "Compatible with local/LAN Kokoro-FastAPI, VoiceStudio, CosyVoice, Fish Speech, GPT-SoVITS, or OpenAI."))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                Section(L10n.t("界面语言 / Language", "Language / 界面语言")) {
                    Picker(L10n.t("语言", "Language"), selection: $settings.appLanguage) {
                        ForEach(AppLanguage.allCases) { lang in
                            Text(lang.displayName).tag(lang)
                        }
                    }
                    .pickerStyle(.segmented)
                }
                }
                .listRowBackground(cardFill)
            }
            .formStyle(.grouped)
            .scrollContentBackground(.hidden)
            .background(settings.theme.sideColor)
            #if !os(macOS)
            .navigationTitle(L10n.t("排版与主题", "Appearance"))
            .toolbar { Button(L10n.t("完成", "Done")) { dismissModal() } }
            .toolbarBackground(settings.theme.sideColor, for: .navigationBar)
            .toolbarBackground(.visible, for: .navigationBar)
            #endif
            .fileImporter(
                isPresented: $showVoicePackImporter,
                allowedContentTypes: [.zip],
                allowsMultipleSelection: false
            ) { result in
                if case .success(let urls) = result, let url = urls.first {
                    voicePack.importLocalZip(from: url)
                }
            }
            }
        }
    }

    /// 专属「听书与语音设置」弹窗：直达离线语音包下载/导入与自定义 `/v1/audio/speech` 接口，100% 统一当前阅读主题配色
    private var voiceSettingsSheet: some View {
        let cardFill = settings.theme.backgroundColor.opacity(settings.theme.isDark ? 0.55 : 0.68)
        let chipFill = settings.theme.textColor.opacity(settings.theme.isDark ? 0.16 : 0.09)
        return VStack(spacing: 0) {
            HStack {
                Text(L10n.t("听书音色与离线语音包", "Speech & Offline Voices"))
                    .font(.headline.weight(.semibold))
                    .foregroundStyle(settings.theme.textColor)
                Spacer()
                Button(L10n.t("完成", "Done")) { dismissModal() }
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(settings.theme.detailColor)
                    .buttonStyle(.plain)
            }
            .padding(.horizontal, 20)
            .padding(.top, 18)
            .padding(.bottom, 12)

            Rectangle()
                .fill(settings.theme.textColor.opacity(0.08))
                .frame(height: 0.5)

            ScrollView(.vertical, showsIndicators: false) {
                VStack(alignment: .leading, spacing: 14) {
                    // 1. 阅声离线自然人声包（仅在链接了 sherpa-onnx 运行时的平台显示）
                    if SherpaOnnxOfflineTTS.isRuntimeAvailable {
                    VStack(alignment: .leading, spacing: 10) {
                        HStack {
                            Label(L10n.t("阅声离线自然人声包（1男1女）", "EchoRead Offline Natural Voices"), systemImage: "waveform.badge.mic")
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(settings.theme.textColor)
                            Spacer()
                            if case .installed(let mb) = voicePack.status {
                                Text(L10n.t("已安装 · \(mb) MB", "Installed · \(mb) MB"))
                                    .font(.caption2.weight(.semibold))
                                    .foregroundStyle(settings.theme.detailColor)
                            }
                        }

                        switch voicePack.status {
                        case .notInstalled:
                            Text(L10n.t("约 101 MB（温润女声 + 沉稳男声，中英混读，飞行模式永久离线）。注：苹果设备更推荐系统免费「悦 (Premium)」音质更佳，本离线包主要适合 Android / Windows 或免系统设置开箱使用。", "~101 MB (Female + Male, ZH+EN, 100% offline). Tip: On Apple devices, Apple's free 'Yue (Premium)' voice is recommended for best quality; this pack is ideal for Android/Windows."))
                                .font(.caption)
                                .foregroundStyle(settings.theme.textColor.opacity(0.68))
                            HStack(spacing: 10) {
                                Button {
                                    voicePack.startDownload()
                                } label: {
                                    Label(L10n.t("一键下载", "Download"), systemImage: "arrow.down.circle.fill")
                                        .font(.caption.weight(.semibold))
                                        .foregroundStyle(settings.theme.backgroundColor)
                                        .padding(.horizontal, 14)
                                        .padding(.vertical, 8)
                                        .background(settings.theme.detailColor, in: Capsule())
                                }
                                .buttonStyle(.plain)

                                Button {
                                    showVoicePackImporter = true
                                } label: {
                                    Label(L10n.t("本地导入 .zip", "Import .zip"), systemImage: "folder")
                                        .font(.caption.weight(.medium))
                                        .foregroundStyle(settings.theme.textColor)
                                        .padding(.horizontal, 12)
                                        .padding(.vertical, 8)
                                        .background(chipFill, in: Capsule())
                                }
                                .buttonStyle(.plain)
                            }

                        case .downloading(let progress, let detail):
                            ProgressView(value: progress)
                                .tint(settings.theme.detailColor)
                            HStack {
                                Text(detail)
                                    .font(.caption2.monospacedDigit())
                                    .foregroundStyle(settings.theme.textColor.opacity(0.72))
                                Spacer()
                                Button {
                                    voicePack.cancelDownload()
                                } label: {
                                    Text(L10n.t("取消", "Cancel"))
                                        .font(.caption.weight(.semibold))
                                        .foregroundStyle(settings.theme.detailColor)
                                        .padding(.horizontal, 12)
                                        .padding(.vertical, 6)
                                        .background(chipFill, in: Capsule())
                                        .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                            }

                        case .installing:
                            HStack(spacing: 8) {
                                ProgressView().controlSize(.small)
                                Text(L10n.t("正在解压并校验离线模型…", "Extracting & verifying model…"))
                                    .font(.caption)
                                    .foregroundStyle(settings.theme.textColor.opacity(0.72))
                            }

                        case .installed:
                            HStack(spacing: 10) {
                                let femActive = speech.selectedVoiceIdentifier == OfflineVoicePackManager.femaleVoiceID
                                Button {
                                    speech.selectedVoiceIdentifier = OfflineVoicePackManager.femaleVoiceID
                                } label: {
                                    Text(L10n.t("温润女声", "Female"))
                                        .font(.caption.weight(.semibold))
                                        .foregroundStyle(femActive ? settings.theme.backgroundColor : settings.theme.textColor)
                                        .padding(.horizontal, 14)
                                        .padding(.vertical, 7)
                                        .background(femActive ? settings.theme.detailColor : chipFill, in: Capsule())
                                }
                                .buttonStyle(.plain)

                                let maleActive = speech.selectedVoiceIdentifier == OfflineVoicePackManager.maleVoiceID
                                Button {
                                    speech.selectedVoiceIdentifier = OfflineVoicePackManager.maleVoiceID
                                } label: {
                                    Text(L10n.t("沉稳男声", "Male"))
                                        .font(.caption.weight(.semibold))
                                        .foregroundStyle(maleActive ? settings.theme.backgroundColor : settings.theme.textColor)
                                        .padding(.horizontal, 14)
                                        .padding(.vertical, 7)
                                        .background(maleActive ? settings.theme.detailColor : chipFill, in: Capsule())
                                }
                                .buttonStyle(.plain)

                                Spacer()

                                Button(L10n.t("删除", "Remove")) {
                                    if speech.selectedVoiceIdentifier == OfflineVoicePackManager.femaleVoiceID
                                        || speech.selectedVoiceIdentifier == OfflineVoicePackManager.maleVoiceID {
                                        speech.selectedVoiceIdentifier = ""
                                    }
                                    voicePack.deleteVoicePack()
                                }
                                .font(.caption.weight(.medium))
                                .foregroundStyle(.red)
                                .buttonStyle(.plain)
                            }

                        case .failed(let msg):
                            Text(msg)
                                .font(.caption)
                                .foregroundStyle(.red)
                            HStack(spacing: 10) {
                                Button {
                                    voicePack.startDownload()
                                } label: {
                                    Text(L10n.t("重试下载", "Retry"))
                                        .font(.caption.weight(.semibold))
                                        .foregroundStyle(settings.theme.backgroundColor)
                                        .padding(.horizontal, 14)
                                        .padding(.vertical, 7)
                                        .background(settings.theme.detailColor, in: Capsule())
                                }
                                .buttonStyle(.plain)

                                Button {
                                    showVoicePackImporter = true
                                } label: {
                                    Text(L10n.t("本地导入 .zip", "Import .zip"))
                                        .font(.caption.weight(.medium))
                                        .foregroundStyle(settings.theme.textColor)
                                        .padding(.horizontal, 12)
                                        .padding(.vertical, 7)
                                        .background(chipFill, in: Capsule())
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                    .padding(14)
                    .background(cardFill, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                    }

                    // 2. 聚光灯 + 当前朗读人声
                    VStack(alignment: .leading, spacing: 12) {
                        Toggle(L10n.t("聚光灯听读模式（淡化非当前段）", "Spotlight Focus (Dim Other Paragraphs)"), isOn: $settings.speechSpotlightMode)
                            .font(.subheadline)
                            .tint(settings.theme.detailColor)

                        Rectangle().fill(settings.theme.textColor.opacity(0.08)).frame(height: 0.5)

                        HStack {
                            Text(L10n.t("朗读人声", "Voice"))
                                .font(.subheadline)
                                .foregroundStyle(settings.theme.textColor)
                            Spacer()
                            Picker("", selection: $speech.selectedVoiceIdentifier) {
                                if SherpaOnnxOfflineTTS.isRuntimeAvailable && voicePack.status.isInstalled {
                                    Text(L10n.t("阅声离线 · 温润女声", "Offline · Female")).tag(OfflineVoicePackManager.femaleVoiceID)
                                    Text(L10n.t("阅声离线 · 沉稳男声", "Offline · Male")).tag(OfflineVoicePackManager.maleVoiceID)
                                }
                                if speech.customTTSConfig.isConfigured {
                                    ForEach(speech.customTTSConfig.parsedVoices, id: \.self) { vName in
                                        Text(L10n.t("自定义接口 · \(vName)", "Custom · \(vName)")).tag(CustomTTSClient.voiceID(for: vName))
                                    }
                                }
                                Text(L10n.t("系统自动优选", "System Auto")).tag("")
                                ForEach(ReaderSpeechController.curatedVoices()) { voice in
                                    Text(voice.displayName).tag(voice.id)
                                }
                            }
                            .labelsHidden()
                            .tint(settings.theme.detailColor)
                        }
                    }
                    .padding(14)
                    .background(cardFill, in: RoundedRectangle(cornerRadius: 14, style: .continuous))

                    // 3. 自定义 TTS 接口（OpenAI /v1/audio/speech）— 清晰带标签高对比表单，支持 `/` 或 `,` 填多音色
                    VStack(alignment: .leading, spacing: 12) {
                        HStack {
                            Label(L10n.t("自定义 TTS 接口（OpenAI 兼容）", "Custom TTS API (OpenAI)"), systemImage: "network")
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(settings.theme.textColor)
                            Spacer()
                            Button {
                                if speech.customTTSConfig.endpointURL.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                                    speech.customTTSConfig.endpointURL = "http://127.0.0.1:8880/v1/audio/speech"
                                }
                            } label: {
                                Text(L10n.t("填入本机 8880", "Fill :8880"))
                                    .font(.caption2.weight(.medium))
                                    .foregroundStyle(settings.theme.detailColor)
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 4)
                                    .background(settings.theme.detailColor.opacity(0.12), in: Capsule())
                            }
                            .buttonStyle(.plain)
                        }

                        VStack(alignment: .leading, spacing: 5) {
                            Text(L10n.t("接口地址（支持 http://局域网IP:端口）", "Endpoint URL (supports LAN IP:port)"))
                                .font(.caption.weight(.medium))
                                .foregroundStyle(settings.theme.textColor.opacity(0.75))
                            TextField(L10n.t("例：http://10.0.0.10:8880/v1/audio/speech", "e.g. http://192.168.1.10:8880/v1/audio/speech"), text: $speech.customTTSConfig.endpointURL)
                                #if os(iOS)
                                .keyboardType(.URL)
                                .textInputAutocapitalization(.never)
                                .autocorrectionDisabled()
                                #endif
                                .font(.subheadline)
                                .foregroundStyle(settings.theme.textColor)
                                .padding(.horizontal, 12)
                                .padding(.vertical, 10)
                                .background(settings.theme.backgroundColor, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                                .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).stroke(settings.theme.textColor.opacity(0.18), lineWidth: 1))
                        }

                        HStack(spacing: 10) {
                            VStack(alignment: .leading, spacing: 5) {
                                Text(L10n.t("模型（Model）", "Model"))
                                    .font(.caption.weight(.medium))
                                    .foregroundStyle(settings.theme.textColor.opacity(0.75))
                                TextField("neutts-mini-1", text: $speech.customTTSConfig.model)
                                    #if os(iOS)
                                    .textInputAutocapitalization(.never)
                                    .autocorrectionDisabled()
                                    #endif
                                    .font(.subheadline)
                                    .foregroundStyle(settings.theme.textColor)
                                    .padding(.horizontal, 12)
                                    .padding(.vertical, 10)
                                    .background(settings.theme.backgroundColor, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                                    .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).stroke(settings.theme.textColor.opacity(0.18), lineWidth: 1))
                            }
                            VStack(alignment: .leading, spacing: 5) {
                                Text(L10n.t("音色（多个用 / 分隔）", "Voices (split by /)"))
                                    .font(.caption.weight(.medium))
                                    .foregroundStyle(settings.theme.textColor.opacity(0.75))
                                TextField("mei/hao/wei", text: $speech.customTTSConfig.voice)
                                    #if os(iOS)
                                    .textInputAutocapitalization(.never)
                                    .autocorrectionDisabled()
                                    #endif
                                    .font(.subheadline)
                                    .foregroundStyle(settings.theme.textColor)
                                    .padding(.horizontal, 12)
                                    .padding(.vertical, 10)
                                    .background(settings.theme.backgroundColor, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                                    .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).stroke(settings.theme.textColor.opacity(0.18), lineWidth: 1))
                            }
                        }

                        VStack(alignment: .leading, spacing: 5) {
                            Text(L10n.t("API Key（本机/局域网服务可留空）", "API Key (optional for local server)"))
                                .font(.caption.weight(.medium))
                                .foregroundStyle(settings.theme.textColor.opacity(0.75))
                            SecureField(L10n.t("选填", "Optional"), text: $speech.customTTSConfig.apiKey)
                                .font(.subheadline)
                                .foregroundStyle(settings.theme.textColor)
                                .padding(.horizontal, 12)
                                .padding(.vertical, 10)
                                .background(settings.theme.backgroundColor, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                                .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).stroke(settings.theme.textColor.opacity(0.18), lineWidth: 1))
                        }

                        HStack(spacing: 10) {
                            Button {
                                guard !isTestingCustomTTS else { return }
                                isTestingCustomTTS = true
                                customTTSTestStatus = nil
                                let cfg = speech.customTTSConfig
                                Task {
                                    do {
                                        try await speech.previewCustomTTS(config: cfg)
                                        customTTSTestStatus = L10n.t("✓ 试听成功，接口正常", "✓ Test succeeded")
                                    } catch {
                                        customTTSTestStatus = "✕ \(error.localizedDescription)"
                                    }
                                    isTestingCustomTTS = false
                                }
                            } label: {
                                HStack(spacing: 6) {
                                    if isTestingCustomTTS {
                                        ProgressView().controlSize(.small)
                                    } else {
                                        Image(systemName: "play.circle.fill")
                                    }
                                    Text(L10n.t("试听测试", "Test Voice"))
                                }
                                .font(.subheadline.weight(.medium))
                                .foregroundStyle(settings.theme.textColor)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 10)
                                .background(settings.theme.backgroundColor, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                                .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).stroke(settings.theme.textColor.opacity(0.18), lineWidth: 1))
                            }
                            .buttonStyle(.plain)
                            .disabled(!speech.customTTSConfig.isConfigured || isTestingCustomTTS)

                            Button {
                                let firstID = CustomTTSClient.voiceID(for: speech.customTTSConfig.parsedVoices.first ?? "default")
                                speech.selectedVoiceIdentifier = firstID
                                showToast(L10n.t("已切换为自定义 TTS 接口朗读", "Switched to Custom TTS"))
                            } label: {
                                Text(CustomTTSClient.isCustomVoiceID(speech.selectedVoiceIdentifier) ? L10n.t("当前已启用", "Active") : L10n.t("启用此接口", "Use Custom"))
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundStyle(speech.customTTSConfig.isConfigured ? settings.theme.backgroundColor : settings.theme.textColor.opacity(0.35))
                                    .frame(maxWidth: .infinity)
                                    .padding(.vertical, 10)
                                    .background(
                                        speech.customTTSConfig.isConfigured ? settings.theme.detailColor : chipFill,
                                        in: RoundedRectangle(cornerRadius: 10, style: .continuous)
                                    )
                            }
                            .buttonStyle(.plain)
                            .disabled(!speech.customTTSConfig.isConfigured)
                        }

                        if let statusText = customTTSTestStatus {
                            Text(statusText)
                                .font(.caption)
                                .foregroundStyle(statusText.hasPrefix("✓") ? settings.theme.detailColor : .red)
                        }

                        Text(L10n.t("支持本机或局域网运行的 Kokoro-FastAPI、VoiceStudio、CosyVoice、Fish Speech、GPT-SoVITS 或任意 OpenAI 兼容服务。", "Compatible with Kokoro-FastAPI, VoiceStudio, CosyVoice, Fish Speech, GPT-SoVITS, or OpenAI."))
                            .font(.caption)
                            .foregroundStyle(settings.theme.textColor.opacity(0.6))
                    }
                    .padding(14)
                    .background(cardFill, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                }
                .padding(16)
            }
        }
        .background(settings.theme.sideColor)
        .fileImporter(
            isPresented: $showVoicePackImporter,
            allowedContentTypes: [.zip],
            allowsMultipleSelection: false
        ) { result in
            if case .success(let urls) = result, let url = urls.first {
                voicePack.importLocalZip(from: url)
            }
        }
        #if os(macOS)
        .frame(minWidth: 420, minHeight: 500)
        #endif
    }

    private var noteEditorBody: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(L10n.t("划线原文", "Highlighted Excerpt"))
                .font(.caption)
                .foregroundStyle(settings.theme.textColor.opacity(0.65))
            Text(editingHighlight?.quote ?? selectedText)
                .font(.subheadline)
                .padding(10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(draftHighlightColor.swiftUIColor.opacity(0.24), in: RoundedRectangle(cornerRadius: 8))

            HStack(spacing: 12) {
                Text(L10n.t("划线样式", "Style")).font(.caption).foregroundStyle(settings.theme.textColor.opacity(0.65))
                Picker("", selection: $draftHighlightStyle) {
                    ForEach(HighlightStyle.allCases) { style in
                        Text(style.displayName).tag(style)
                    }
                }
                .pickerStyle(.segmented)
                .frame(maxWidth: 200)
            }

            HStack(spacing: 12) {
                Text(L10n.t("划线颜色", "Color")).font(.caption).foregroundStyle(settings.theme.textColor.opacity(0.65))
                ForEach(HighlightColor.allCases) { color in
                    Button {
                        draftHighlightColor = color
                    } label: {
                        Circle()
                            .fill(color.swiftUIColor)
                            .frame(width: 24, height: 24)
                            .overlay(
                                Circle().stroke(draftHighlightColor == color ? settings.theme.textColor : .clear, lineWidth: 2)
                            )
                    }
                    .buttonStyle(.plain)
                }
            }

            Text(L10n.t("批注与评论", "Note & Comment")).font(.caption).foregroundStyle(settings.theme.textColor.opacity(0.65))
            TextEditor(text: $draftNoteText)
                .scrollContentBackground(.hidden)
                .scrollIndicators(.hidden)
                .foregroundStyle(settings.theme.textColor)
                .frame(minHeight: 120)
                .padding(8)
                .background(settings.theme.backgroundColor.opacity(0.65), in: RoundedRectangle(cornerRadius: 8))
                .overlay(RoundedRectangle(cornerRadius: 8).stroke(settings.theme.textColor.opacity(0.16)))

            Spacer(minLength: 0)
        }
        .padding()
        .foregroundStyle(settings.theme.textColor)
        .background(settings.theme.popupColor)
    }

    private func saveDraftNoteAndDismiss(inNotesSheet: Bool = false) {
        settings.highlightStyle = draftHighlightStyle
        if let existing = editingHighlight {
            existing.note = draftNoteText
            existing.color = HighlightColor.encode(color: draftHighlightColor, style: draftHighlightStyle)
            try? modelContext.save()
            refreshAnnotations()
            if inNotesSheet {
                showInSheetToast(L10n.t("已保存笔记修改", "Note saved"))
            } else {
                showToast(L10n.t("已保存笔记修改", "Note saved"))
            }
        } else {
            addHighlight(quote: selectedText, note: draftNoteText, color: draftHighlightColor, style: draftHighlightStyle)
            selectedText = ""
            webBridge.clearSelection()
        }
        showEditorDeleteConfirm = false
        if inNotesSheet {
            editingHighlight = nil
            inSheetEditMode = false
        } else {
            dismissModal()
        }
    }

    private var noteEditorSheet: some View {
        noteEditorContent(inNotesSheet: false)
    }

    @ViewBuilder
    private func noteEditorContent(inNotesSheet: Bool) -> some View {
        Group {
            #if os(macOS)
            VStack(spacing: 0) {
                HStack(spacing: 10) {
                    if inNotesSheet {
                        Button {
                            showEditorDeleteConfirm = false
                            editingHighlight = nil
                            inSheetEditMode = false
                        } label: {
                            Label(L10n.t("返回笔记", "Notes"), systemImage: "chevron.left")
                                .font(.system(size: 13, weight: .medium))
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                    }
                    Text(editingHighlight == nil ? L10n.t("添加划线与批注", "Add Highlight & Note") : L10n.t("编辑批注与评论", "Edit Note & Comment"))
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(settings.theme.textColor)
                    Spacer()
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
                .background(settings.theme.popupColor)

                Rectangle()
                    .fill(settings.theme.textColor.opacity(0.1))
                    .frame(height: 1)

                noteEditorBody

                Rectangle()
                    .fill(settings.theme.textColor.opacity(0.1))
                    .frame(height: 1)

                HStack(spacing: 10) {
                    if showEditorDeleteConfirm, let existing = editingHighlight {
                        Text(L10n.t("确定删除这条划线与笔记？", "Delete this note?"))
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.red)
                        Spacer()
                        Button(L10n.t("取消", "Cancel")) {
                            showEditorDeleteConfirm = false
                        }
                        .buttonStyle(.bordered)
                        .fixedSize()
                        Button(L10n.t("确认删除", "Delete"), role: .destructive) {
                            modelContext.delete(existing)
                            try? modelContext.save()
                            selectedHighlightIDs.remove(existing.id)
                            refreshAnnotations()
                            editingHighlight = nil
                            showEditorDeleteConfirm = false
                            if inNotesSheet {
                                inSheetEditMode = false
                                showInSheetToast(L10n.t("已删除划线", "Highlight deleted"))
                            } else {
                                dismissModal()
                                showToast(L10n.t("已删除划线", "Highlight deleted"))
                            }
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(.red)
                        .fixedSize()
                    } else {
                        Spacer()
                        Button(L10n.t("取消", "Cancel")) {
                            showEditorDeleteConfirm = false
                            if inNotesSheet {
                                editingHighlight = nil
                                inSheetEditMode = false
                            } else {
                                dismissModal()
                            }
                        }
                        .buttonStyle(.bordered)
                        .fixedSize()
                        if editingHighlight != nil {
                            Button(L10n.t("删除", "Delete"), role: .destructive) {
                                showEditorDeleteConfirm = true
                            }
                            .buttonStyle(.bordered)
                            .fixedSize()
                        }
                        Button(L10n.t("保存", "Save")) {
                            saveDraftNoteAndDismiss(inNotesSheet: inNotesSheet)
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(settings.theme.detailColor)
                        .fixedSize()
                    }
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
                .background(settings.theme.popupColor)
            }
            .background(settings.theme.popupColor)
            #else
            NavigationStack {
                noteEditorBody
                    .navigationTitle(editingHighlight == nil ? L10n.t("添加划线与批注", "Add Highlight & Note") : L10n.t("编辑批注与评论", "Edit Note & Comment"))
                    .toolbarBackground(settings.theme.popupColor, for: .navigationBar)
                    .toolbarBackground(.visible, for: .navigationBar)
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) {
                            HStack(spacing: 8) {
                                Button(L10n.t("取消", "Cancel")) { dismissModal() }
                                    .fixedSize()
                                if editingHighlight != nil {
                                    Button(L10n.t("删除", "Delete"), role: .destructive) {
                                        showEditorDeleteConfirm = true
                                    }
                                    .fixedSize()
                                }
                            }
                        }
                        ToolbarItem(placement: .confirmationAction) {
                            Button(L10n.t("保存", "Save")) {
                                saveDraftNoteAndDismiss(inNotesSheet: false)
                            }
                        }
                    }
            }
            .confirmationDialog(
                L10n.t("确定删除这条划线与笔记吗？", "Delete this highlight and note?"),
                isPresented: $showEditorDeleteConfirm,
                titleVisibility: .visible
            ) {
                Button(L10n.t("删除", "Delete"), role: .destructive) {
                    if let existing = editingHighlight {
                        modelContext.delete(existing)
                        try? modelContext.save()
                        refreshAnnotations()
                        editingHighlight = nil
                        dismissModal()
                        showToast(L10n.t("已删除划线", "Highlight deleted"))
                    }
                }
                Button(L10n.t("取消", "Cancel"), role: .cancel) {}
            }
            #endif
        }
        .onAppear {
            if let existing = editingHighlight, draftNoteText.isEmpty, !existing.note.isEmpty {
                draftNoteText = existing.note
            }
        }
    }

    private var keyboardShortcutsLayer: some View {
        Group {
            Button("") { activeModal = .panel(.search) }.keyboardShortcut("f", modifiers: .command)
            Button("") { toggleBookmark() }.keyboardShortcut("b", modifiers: .command)
            Button("") {
                if book.bookFormat == .pdf { pdfPageIndex = max(0, pdfPageIndex - 1) }
                else { goToChapter(chapterIndex - 1) }
            }.keyboardShortcut(.leftArrow, modifiers: .command)
            Button("") {
                if let pdf { pdfPageIndex = min(pdf.pageCount - 1, pdfPageIndex + 1) }
                else { goToChapter(chapterIndex + 1) }
            }.keyboardShortcut(.rightArrow, modifiers: .command)
            if activeModal == nil {
                Button("") {
                    toggleSpeechWithResume()
                }.keyboardShortcut(.space, modifiers: [])
            }
        }
        .frame(width: 0, height: 0)
        .opacity(0)
        .accessibilityHidden(true)
    }

    private func toggleSpeechWithResume() {
        EchoHaptics.light()
        speech.nowPlayingBookTitle = book.title
        speech.nowPlayingChapterTitle = currentChapterTitle
        switch speech.state {
        case .playing, .preparing:
            speech.pause()
        case .paused:
            speech.resume()
        default:
            if let pdf {
                spokenChapterIndex = pdfPageIndex
                let resumeIdx = (book.lastSpokenChapterIndex == pdfPageIndex && book.lastSpokenSentenceIndex > 0) ? book.lastSpokenSentenceIndex : nil
                startPDFSpeech(pdf: pdf, pageIndex: pdfPageIndex, resumeIndex: resumeIdx, allowSkipBlank: false)
            } else {
                spokenChapterIndex = chapterIndex
                let resumeIdx = (book.lastSpokenChapterIndex == chapterIndex && book.lastSpokenSentenceIndex > 0) ? book.lastSpokenSentenceIndex : nil
                speech.start(text: currentReadableText(), startingAtIndex: resumeIdx)
            }
        }
    }

    private func startPDFSpeech(pdf: PDFDocument, pageIndex: Int, resumeIndex: Int?, allowSkipBlank: Bool) {
        guard pageIndex >= 0, pageIndex < pdf.pageCount, let page = pdf.page(at: pageIndex) else { return }
        let embedded = (page.string ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        if embedded.filter({ !$0.isWhitespace && !$0.isNewline }).count >= 12 {
            pdfOCRLines = []
            speech.start(text: embedded, startingAtIndex: resumeIndex)
            prefetchNextPDFPageOCR(pdf: pdf, currentPage: pageIndex)
            return
        }

        // Scanned / image-only PDF page → 100% offline Apple Vision OCR
        showToast(L10n.t("正在离线识别第 \(pageIndex + 1) 页文字…", "Recognizing page \(pageIndex + 1) offline…"))
        let bookHash = book.contentHash
        Task {
            let maxAttempts = allowSkipBlank ? min(5, pdf.pageCount - pageIndex) : 1
            for offset in 0..<maxAttempts {
                let targetIdx = pageIndex + offset
                guard let targetPage = pdf.page(at: targetIdx) else { break }
                let cacheKey = "\(bookHash):\(targetIdx)"
                let text = await PDFOCRService.shared.extractReadableText(
                    from: targetPage,
                    cacheKey: cacheKey
                )
                if !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    let lines = await PDFOCRService.shared.lines(forKey: cacheKey) ?? []
                    await MainActor.run {
                        spokenChapterIndex = targetIdx
                        pdfOCRLines = lines
                        if pdfPageIndex != targetIdx {
                            pdfPageIndex = targetIdx
                        }
                        speech.nowPlayingChapterTitle = L10n.t("第 \(targetIdx + 1) 页", "Page \(targetIdx + 1)")
                        speech.start(text: text, startingAtIndex: offset == 0 ? resumeIndex : nil)
                        prefetchNextPDFPageOCR(pdf: pdf, currentPage: targetIdx)
                    }
                    return
                }
            }
            await MainActor.run {
                pdfOCRLines = []
                speech.start(text: "")
            }
        }
    }

    private func prefetchNextPDFPageOCR(pdf: PDFDocument, currentPage: Int) {
        let nextIdx = currentPage + 1
        guard nextIdx < pdf.pageCount, let nextPage = pdf.page(at: nextIdx) else { return }
        let key = "\(book.contentHash):\(nextIdx)"
        Task {
            await PDFOCRService.shared.prefetch(page: nextPage, cacheKey: key)
        }
    }

    private func jumpToSpokenLocation() {
        if book.bookFormat == .pdf {
            if pdfPageIndex != spokenChapterIndex {
                pdfPageIndex = spokenChapterIndex
            }
            showToast(L10n.t("已回到朗读位置", "Jumped to spoken location"))
            return
        }
        if chapterIndex != spokenChapterIndex {
            goToChapter(spokenChapterIndex, scroll: 0)
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) {
                webBridge.scrollToSpokenSentence()
            }
        } else {
            webBridge.scrollToSpokenSentence()
        }
        showToast(L10n.t("已回到朗读处", "Jumped to spoken location"))
    }

    private func recomputeChapterEstimate() {
        let count = currentReadableText().count
        estimatedChapterMinutes = max(1, Int((Double(count) / 380.0).rounded()))
    }

    // MARK: - Actions & Persistence

    private func loadBook() {
        book.lastOpenedAt = Date()
        do {
            if book.bookFormat == .epub {
                let pub = try BookStore.openEPUB(for: book)
                epub = pub
                let detectedComics = Self.detectComicImageURLs(in: pub)
                comicImageURLs = detectedComics
                #if os(macOS)
                if !detectedComics.isEmpty {
                    comicTwoUp = (settings.pageLayout == .double)
                }
                #endif
                let target = initialChapterIndex ?? book.currentChapterIndex
                chapterIndex = min(max(target, 0), max(pub.chapters.count - 1, 0))
                scrollRatio = initialChapterIndex != nil ? 0 : min(max(book.currentScrollOffset, 0), 1)
                book.totalChapters = pub.chapters.count
            } else {
                let doc = try BookStore.openPDF(for: book)
                pdf = doc
                let target = initialChapterIndex ?? book.currentPDFPage
                pdfPageIndex = min(max(target, 0), max(doc.pageCount - 1, 0))
                book.totalChapters = doc.pageCount
            }
            try? modelContext.save()
        } catch {
            loadError = error.localizedDescription
        }
    }

    /// 识别 CBZ 或纯图漫画 EPUB（每章仅含单张图片且无正文），自动启用原生漫画沉浸画布
    private static func detectComicImageURLs(in pub: EPUBPublication) -> [URL] {
        guard pub.chapters.count >= 2 else { return [] }
        let imgRe = try? NSRegularExpression(pattern: #"<img[^>]+src\s*=\s*["']([^"']+)["']"#, options: [.caseInsensitive])
        let tagRe = try? NSRegularExpression(pattern: #"<[^>]+>"#, options: [])
        var urls: [URL] = []
        urls.reserveCapacity(pub.chapters.count)
        for ch in pub.chapters {
            let xhtmlURL = pub.root.appendingPathComponent(ch.resource)
            guard let html = try? String(contentsOf: xhtmlURL, encoding: .utf8) else { return [] }
            let ns = html as NSString
            guard let m = imgRe?.firstMatch(in: html, range: NSRange(location: 0, length: ns.length)),
                  m.numberOfRanges >= 2 else { return [] }
            let src = ns.substring(with: m.range(at: 1))
            let imgURL = xhtmlURL.deletingLastPathComponent().appendingPathComponent(src).standardizedFileURL
            guard FileManager.default.fileExists(atPath: imgURL.path) else { return [] }
            // 确保章节没有长段正文（排除带插图的普通小说）
            let stripped = tagRe?.stringByReplacingMatches(in: html, range: NSRange(location: 0, length: ns.length), withTemplate: "") ?? ""
            let cleanText = stripped
                .replacingOccurrences(of: ch.title, with: "")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            if cleanText.count > 40 { return [] }
            urls.append(imgURL)
        }
        return urls
    }

    private func goToChapter(_ index: Int, scroll: Double = 0) {
        guard let epub, epub.chapters.indices.contains(index) else { return }
        chapterIndex = index
        scrollRatio = scroll
        selectedText = ""
        recomputeChapterEstimate()
        persistProgress()
    }

    private func advanceChapterForSpeech() {
        let wasViewingSpokenChapter = (book.bookFormat == .pdf)
            ? (pdfPageIndex == spokenChapterIndex)
            : (chapterIndex == spokenChapterIndex)
        if let epub, spokenChapterIndex + 1 < epub.chapters.count {
            spokenChapterIndex += 1
            if wasViewingSpokenChapter {
                goToChapter(spokenChapterIndex, scroll: 0)
            }
            let nextURL = epub.root.appendingPathComponent(epub.chapters[spokenChapterIndex].resource)
            speech.nowPlayingChapterTitle = epub.chapters[spokenChapterIndex].title
            speech.start(text: EPUBProbe.plainText(fromXHTMLAt: nextURL))
        } else if let pdf, spokenChapterIndex + 1 < pdf.pageCount {
            spokenChapterIndex += 1
            if wasViewingSpokenChapter {
                pdfPageIndex = spokenChapterIndex
            }
            speech.nowPlayingChapterTitle = L10n.t("第 \(spokenChapterIndex + 1) 页", "Page \(spokenChapterIndex + 1)")
            startPDFSpeech(pdf: pdf, pageIndex: spokenChapterIndex, resumeIndex: nil, allowSkipBlank: true)
        }
    }

    private func currentReadableText() -> String {
        if let epub, epub.chapters.indices.contains(chapterIndex) {
            let url = epub.root.appendingPathComponent(epub.chapters[chapterIndex].resource)
            return EPUBProbe.plainText(fromXHTMLAt: url)
        }
        if let pdf, let page = pdf.page(at: pdfPageIndex) {
            return page.string ?? ""
        }
        return ""
    }

    private func handlePDFContextAction(_ action: PDFContextAction, in pdf: PDFDocument) {
        switch action {
        case .speakSelection(let snippet, let pageIdx):
            pdfPageIndex = pageIdx
            spokenChapterIndex = pageIdx
            speech.nowPlayingBookTitle = book.title
            speech.nowPlayingChapterTitle = L10n.t("第 \(pageIdx + 1) 页", "Page \(pageIdx + 1)")
            let pageText = pdf.page(at: pageIdx)?.string ?? ""
            if pageText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                speech.start(text: snippet)
            } else {
                speech.start(text: pageText, startingAtSnippet: snippet)
            }
        case .speakPage(let pageIdx):
            pdfPageIndex = pageIdx
            spokenChapterIndex = pageIdx
            speech.nowPlayingBookTitle = book.title
            speech.nowPlayingChapterTitle = L10n.t("第 \(pageIdx + 1) 页", "Page \(pageIdx + 1)")
            startPDFSpeech(pdf: pdf, pageIndex: pageIdx, resumeIndex: nil, allowSkipBlank: false)
        case .addNote(let quote, let pageIdx):
            pdfPageIndex = pageIdx
            selectedText = quote
            editingHighlight = nil
            draftNoteText = ""
            draftHighlightColor = .yellow
            draftHighlightStyle = settings.highlightStyle
            activeModal = .noteEditor
        case .shareQuoteCard(let quote):
            openQuoteCard(forQuote: quote)
        case .lookupDictionary(let term):
            openDictionaryLookup(for: term)
        case .savePageImage(let pageIdx):
            savePDFPageAsImage(pdf: pdf, pageIndex: pageIdx)
        case .copyPageImage(let pageIdx):
            copyPDFPageAsImage(pdf: pdf, pageIndex: pageIdx)
        case .toggleChrome:
            withAnimation(EchoMotion.snappy) {
                showChrome.toggle()
            }
        }
    }

    private func savePDFPageAsImage(pdf: PDFDocument, pageIndex: Int) {
        #if os(macOS)
        guard let page = pdf.page(at: pageIndex),
              let pngData = renderHighResPDFPagePNG(page: page) else {
            showToast(L10n.t("无法导出当前页图片", "Failed to render page image"))
            return
        }
        let panel = NSSavePanel()
        panel.title = L10n.t("保存当前页为高清图片", "Save Page as PNG")
        panel.nameFieldStringValue = "\(book.title)-第\(pageIndex + 1)页.png"
        panel.allowedContentTypes = [.png]
        if panel.runModal() == .OK, let url = panel.url {
            do {
                try pngData.write(to: url, options: .atomic)
                showToast(L10n.t("已保存第 \(pageIndex + 1) 页图片", "Saved page \(pageIndex + 1) image"))
            } catch {
                showToast(L10n.t("保存失败：\(error.localizedDescription)", "Save failed"))
            }
        }
        #endif
    }

    private func copyPDFPageAsImage(pdf: PDFDocument, pageIndex: Int) {
        #if os(macOS)
        guard let page = pdf.page(at: pageIndex),
              let pngData = renderHighResPDFPagePNG(page: page),
              let image = NSImage(data: pngData) else {
            showToast(L10n.t("无法复制当前页图片", "Failed to copy page image"))
            return
        }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.writeObjects([image])
        showToast(L10n.t("已复制第 \(pageIndex + 1) 页高清图片", "Copied page \(pageIndex + 1) image"))
        #endif
    }

    #if os(macOS)
    private func renderHighResPDFPagePNG(page: PDFPage) -> Data? {
        let bounds = page.bounds(for: .mediaBox)
        guard bounds.width > 0, bounds.height > 0 else { return nil }
        let scale: CGFloat = min(2400 / max(bounds.width, bounds.height), 3.0)
        let size = NSSize(width: bounds.width * scale, height: bounds.height * scale)
        let image = page.thumbnail(of: size, for: .mediaBox)
        guard let tiff = image.tiffRepresentation,
              let rep = NSBitmapImageRep(data: tiff) else { return nil }
        return rep.representation(using: .png, properties: [:])
    }
    #endif

    private func computeProgressFraction() -> Double {
        if let epub, !epub.chapters.isEmpty {
            let total = Double(epub.chapters.count)
            return min(max((Double(chapterIndex) + scrollRatio) / total, 0), 1)
        }
        if let pdf, pdf.pageCount > 0 {
            return min(max(Double(pdfPageIndex + 1) / Double(pdf.pageCount), 0), 1)
        }
        return book.progressFraction
    }

    private func persistProgress() {
        book.lastOpenedAt = Date()
        book.currentChapterIndex = chapterIndex
        book.currentScrollOffset = scrollRatio
        book.currentPDFPage = pdfPageIndex
        book.progressFraction = computeProgressFraction()
        try? modelContext.save()
    }

    private func refreshAnnotations() {
        let bookID = book.id
        let hDesc = FetchDescriptor<HighlightRecord>(
            predicate: #Predicate { $0.bookID == bookID },
            sortBy: [SortDescriptor(\.createdAt, order: .reverse)]
        )
        highlights = (try? modelContext.fetch(hDesc)) ?? []

        let bDesc = FetchDescriptor<BookmarkRecord>(
            predicate: #Predicate { $0.bookID == bookID },
            sortBy: [SortDescriptor(\.createdAt, order: .reverse)]
        )
        bookmarks = (try? modelContext.fetch(bDesc)) ?? []
    }

    private func findMatchingHighlight(forQuote quote: String) -> HighlightRecord? {
        let trimmed = quote.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let normTarget = trimmed.filter { !$0.isWhitespace }
        let inChapter = highlights.filter { $0.chapterIndex == chapterIndex }

        let exactMatches = inChapter.filter { $0.quote.filter { !$0.isWhitespace } == normTarget }
        if let withNote = exactMatches.first(where: { !$0.note.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }) {
            return withNote
        }
        if let firstExact = exactMatches.first {
            return firstExact
        }

        let fuzzyMatches = inChapter.filter {
            let normExisting = $0.quote.filter { !$0.isWhitespace }
            return normExisting.contains(normTarget) || normTarget.contains(normExisting)
        }
        if let withNote = fuzzyMatches.first(where: { !$0.note.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }) {
            return withNote
        }
        return fuzzyMatches.first
    }

    private func extractQuoteContext(forQuote quote: String, inChapter targetChapter: Int) -> (before: String, after: String) {
        let fullText: String
        if let epub, epub.chapters.indices.contains(targetChapter) {
            let url = epub.root.appendingPathComponent(epub.chapters[targetChapter].resource)
            fullText = EPUBProbe.plainText(fromXHTMLAt: url)
        } else if let pdf, let page = pdf.page(at: pdfPageIndex) {
            fullText = page.string ?? ""
        } else {
            return ("", "")
        }

        let normNeedle = quote.filter { !$0.isWhitespace }
        guard normNeedle.count >= 2 else { return ("", "") }

        var normChars: [Character] = []
        var origIndices: [String.Index] = []
        normChars.reserveCapacity(fullText.count)
        origIndices.reserveCapacity(fullText.count)

        var idx = fullText.startIndex
        while idx < fullText.endIndex {
            let ch = fullText[idx]
            if !ch.isWhitespace {
                normChars.append(ch)
                origIndices.append(idx)
            }
            idx = fullText.index(after: idx)
        }

        let haystack = String(normChars)
        guard let range = haystack.range(of: normNeedle) else { return ("", "") }
        let startPos = haystack.distance(from: haystack.startIndex, to: range.lowerBound)
        let endPos = haystack.distance(from: haystack.startIndex, to: range.upperBound) - 1
        guard startPos < origIndices.count, endPos >= 0, endPos < origIndices.count else { return ("", "") }

        let matchStart = origIndices[startPos]
        let matchEnd = fullText.index(after: origIndices[endPos])

        let beforeRaw = String(fullText[..<matchStart])
            .replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let afterRaw = String(fullText[matchEnd...])
            .replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)

        let beforeSnippet = beforeRaw.count > 72 ? String(beforeRaw.suffix(72)) : beforeRaw
        let afterSnippet = afterRaw.count > 72 ? String(afterRaw.prefix(72)) : afterRaw
        return (beforeSnippet, afterSnippet)
    }

    private func openDictionaryLookup(for text: String) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        let term = trimmed.count > 40 ? String(trimmed.prefix(40)) : trimmed
        activeModal = .dictionary(DictionaryLookupItem(term: term))
        selectedText = ""
        webBridge.clearSelection()
    }

    private func openQuoteCard(forQuote quote: String, note: String? = nil) {
        let trimmed = quote.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        let resolvedNote = note ?? (findMatchingHighlight(forQuote: trimmed)?.note ?? "")
        let ctx = extractQuoteContext(forQuote: trimmed, inChapter: chapterIndex)
        activeModal = .quoteCard(QuoteCardPayload(
            quote: trimmed,
            contextBefore: ctx.before,
            contextAfter: ctx.after,
            note: resolvedNote,
            bookTitle: book.title,
            author: book.author,
            chapterTitle: currentChapterTitle
        ))
        selectedText = ""
        webBridge.clearSelection()
    }

    private func openNoteEditor(forQuote quote: String) {
        if let match = findMatchingHighlight(forQuote: quote) {
            editingHighlight = match
            draftNoteText = match.note
            let decoded = HighlightColor.decode(match.color)
            draftHighlightColor = decoded.color
            draftHighlightStyle = decoded.style
        } else {
            editingHighlight = nil
            draftNoteText = ""
            draftHighlightColor = .yellow
            draftHighlightStyle = settings.highlightStyle
        }
        activeModal = .noteEditor
    }

    private func addHighlight(quote: String, note: String, color: HighlightColor, style: HighlightStyle = .marker) {
        let trimmed = quote.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        EchoHaptics.light()
        let normNew = trimmed.filter { !$0.isWhitespace }
        let encodedColor = HighlightColor.encode(color: color, style: style)
        if let existing = highlights.first(where: {
            $0.chapterIndex == chapterIndex && $0.quote.filter { !$0.isWhitespace } == normNew
        }) {
            existing.color = encodedColor
            if !note.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                existing.note = note
            }
            try? modelContext.save()
            refreshAnnotations()
            showToast(note.isEmpty ? L10n.t("已更新划线样式", "Highlight style updated") : L10n.t("已保存划线与想法", "Highlight & note saved"))
            return
        }
        let record = HighlightRecord(
            bookID: book.id,
            chapterIndex: chapterIndex,
            chapterTitle: currentChapterTitle,
            quote: trimmed,
            note: note,
            color: encodedColor
        )
        modelContext.insert(record)
        try? modelContext.save()
        refreshAnnotations()
        showToast(note.isEmpty ? L10n.t("已添加划线", "Highlight added") : L10n.t("已保存划线与想法", "Highlight & note saved"))
    }

    private func toggleBookmark() {
        EchoHaptics.light()
        if book.bookFormat == .pdf {
            if let existing = bookmarks.first(where: { $0.pdfPage == pdfPageIndex }) {
                modelContext.delete(existing)
                try? modelContext.save()
                refreshAnnotations()
                showToast(L10n.t("已取消书签", "Bookmark removed"))
                return
            }
            let excerpt = String((pdf?.page(at: pdfPageIndex)?.string ?? "").prefix(60))
            let bm = BookmarkRecord(
                bookID: book.id,
                chapterIndex: 0,
                chapterTitle: currentChapterTitle,
                excerpt: excerpt,
                scrollOffset: 0,
                pdfPage: pdfPageIndex
            )
            modelContext.insert(bm)
        } else {
            if let existing = currentPageBookmark() {
                modelContext.delete(existing)
                try? modelContext.save()
                refreshAnnotations()
                showToast(L10n.t("已取消当前页书签", "Bookmark removed"))
                return
            }
            let fullText = currentReadableText()
            let snippet: String
            if fullText.count > 60 {
                let startOffset = min(max(0, Int(Double(fullText.count) * scrollRatio)), max(0, fullText.count - 60))
                let startIdx = fullText.index(fullText.startIndex, offsetBy: startOffset)
                let endIdx = fullText.index(startIdx, offsetBy: min(56, fullText.count - startOffset))
                snippet = String(fullText[startIdx..<endIdx]).trimmingCharacters(in: .whitespacesAndNewlines)
            } else {
                snippet = fullText
            }
            let pagePrefix = totalPagesInChapter > 1
                ? L10n.t("第 \(currentPageInChapter)/\(totalPagesInChapter) 页 · ", "Page \(currentPageInChapter)/\(totalPagesInChapter) · ")
                : "\(Int((scrollRatio * 100).rounded()))% · "
            let bm = BookmarkRecord(
                bookID: book.id,
                chapterIndex: chapterIndex,
                chapterTitle: currentChapterTitle,
                excerpt: pagePrefix + snippet,
                scrollOffset: scrollRatio,
                pdfPage: 0
            )
            modelContext.insert(bm)
        }
        try? modelContext.save()
        refreshAnnotations()
        showToast(L10n.t("已添加当前页书签", "Page bookmarked"))
    }

    private func performFullTextSearch() {
        let q = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { searchHits = []; return }
        isSearching = true
        var results: [SearchHit] = []
        if let epub {
            for (idx, chapter) in epub.chapters.enumerated() {
                let url = epub.root.appendingPathComponent(chapter.resource)
                let text = EPUBProbe.plainText(fromXHTMLAt: url)
                guard !text.isEmpty else { continue }
                let paragraphs = text.components(separatedBy: .newlines).filter { !$0.isEmpty }
                if let index = try? SearchIndex() {
                    for p in paragraphs { try? index.insert(p) }
                    if let matched = try? index.search(q) {
                        for snippet in matched.prefix(3) {
                            results.append(SearchHit(chapterIndex: idx, chapterTitle: chapter.title, snippet: snippet))
                        }
                    }
                }
            }
        } else if let pdf {
            for idx in 0..<pdf.pageCount {
                let text = pdf.page(at: idx)?.string ?? ""
                guard !text.isEmpty else { continue }
                if let index = try? SearchIndex() {
                    try? index.insert(text)
                    if let matched = try? index.search(q), let first = matched.first {
                        results.append(SearchHit(chapterIndex: idx, chapterTitle: "第 \(idx + 1) 页", snippet: String(first.prefix(120))))
                    }
                }
            }
        }
        searchHits = results
        isSearching = false
    }

    private func copyToClipboard(_ string: String) {
        #if os(macOS)
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(string, forType: .string)
        #else
        UIPasteboard.general.string = string
        #endif
    }

    private func saveBookImage(from src: String) {
        var imageData: Data?
        var suggestedName = "echoread-image.png"

        if src.hasPrefix("data:"), let comma = src.firstIndex(of: ",") {
            let header = String(src[..<comma]).lowercased()
            let base64Str = String(src[src.index(after: comma)...])
            imageData = Data(base64Encoded: base64Str, options: .ignoreUnknownCharacters)
            if header.contains("jpeg") || header.contains("jpg") { suggestedName = "echoread-image.jpg" }
            else if header.contains("webp") { suggestedName = "echoread-image.webp" }
            else if header.contains("gif") { suggestedName = "echoread-image.gif" }
        } else {
            var candidateURL: URL? = URL(string: src)
            if candidateURL == nil, let encoded = src.addingPercentEncoding(withAllowedCharacters: .urlFragmentAllowed) {
                candidateURL = URL(string: encoded)
            }
            if let url = candidateURL, !url.isFileURL, let epub, epub.chapters.indices.contains(chapterIndex) {
                let chapterURL = epub.root.appendingPathComponent(epub.chapters[chapterIndex].resource)
                candidateURL = URL(string: src, relativeTo: chapterURL)?.absoluteURL
            }
            if let fileURL = candidateURL, fileURL.isFileURL {
                let resolved = fileURL.resolvingSymlinksInPath().standardizedFileURL
                let resolvedNorm = resolved.path.precomposedStringWithCanonicalMapping
                var allowed = false
                if let root = epub?.root.resolvingSymlinksInPath().standardizedFileURL {
                    let rootNorm = root.path.precomposedStringWithCanonicalMapping
                    if resolvedNorm.hasPrefix(rootNorm) {
                        allowed = true
                    }
                }
                if allowed, FileManager.default.fileExists(atPath: resolved.path) {
                    imageData = try? Data(contentsOf: resolved)
                    if !resolved.lastPathComponent.isEmpty {
                        suggestedName = resolved.lastPathComponent
                    }
                }
            }
        }

        guard let data = imageData, !data.isEmpty else {
            showToast(L10n.t("无法读取该图片数据", "Unable to read image data"))
            return
        }

        #if os(macOS)
        DispatchQueue.main.async {
            let panel = NSSavePanel()
            panel.nameFieldStringValue = suggestedName
            panel.canCreateDirectories = true
            panel.title = L10n.t("保存图片", "Save Image")
            let finishSave: (NSApplication.ModalResponse) -> Void = { response in
                guard response == .OK, let dest = panel.url else { return }
                let accessed = dest.startAccessingSecurityScopedResource()
                defer { if accessed { dest.stopAccessingSecurityScopedResource() } }
                do {
                    try data.write(to: dest, options: .atomic)
                    showToast(L10n.t("已保存图片", "Image saved"))
                } catch {
                    showToast(L10n.t("保存失败：\(error.localizedDescription)", "Save failed: \(error.localizedDescription)"))
                }
            }
            if let window = NSApp.keyWindow ?? NSApp.mainWindow {
                panel.beginSheetModal(for: window, completionHandler: finishSave)
            } else {
                panel.begin(completionHandler: finishSave)
            }
        }
        #else
        var items: [Any] = []
        if let uiImage = UIImage(data: data) {
            items.append(uiImage)
        } else {
            let tmpURL = FileManager.default.temporaryDirectory.appendingPathComponent(suggestedName)
            try? data.write(to: tmpURL, options: .atomic)
            items.append(tmpURL)
        }
        let activity = UIActivityViewController(activityItems: items, applicationActivities: nil)
        if let scene = UIApplication.shared.connectedScenes.first as? UIWindowScene,
           let rootVC = scene.windows.first(where: { $0.isKeyWindow })?.rootViewController {
            var topVC = rootVC
            while let presented = topVC.presentedViewController {
                topVC = presented
            }
            if let pop = activity.popoverPresentationController {
                pop.sourceView = topVC.view
                pop.sourceRect = CGRect(x: topVC.view.bounds.midX, y: topVC.view.bounds.midY, width: 1, height: 1)
            }
            topVC.present(activity, animated: true)
        }
        #endif
    }

    private func showToast(_ message: String) {
        withAnimation(EchoMotion.toast) { toastMessage = message }
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.0) {
            withAnimation(EchoMotion.micro) {
                if toastMessage == message { toastMessage = nil }
            }
        }
    }
}

// MARK: - Interactive PDF View

private enum PDFContextAction {
    case speakSelection(snippet: String, pageIndex: Int)
    case speakPage(pageIndex: Int)
    case addNote(quote: String, pageIndex: Int)
    case shareQuoteCard(quote: String)
    case lookupDictionary(term: String)
    case savePageImage(pageIndex: Int)
    case copyPageImage(pageIndex: Int)
    case toggleChrome
}

// MARK: - PDF Spotlight Geometry & Overlay

private struct PDFSpotlightModel: Equatable {
    var isActive: Bool = false
    var spokenPageIndex: Int = -1
    var spotlightEnabled: Bool = true
    /// Raw PDF page-space rects for the spoken sentence on `spokenPageIndex`.
    var pageRects: [CGRect] = []
    var accentHex: String = "#934E2C"
    var isDark: Bool = false
}

private enum PDFSpotlightGeometry {
    static func pageLineRects(
        for sentence: String,
        on page: PDFPage,
        progressRatio: Double,
        ocrLines: [PDFOCRService.OCRLine]
    ) -> [CGRect] {
        let trimmed = sentence.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return [] }

        var rawRects = embeddedSelectionLineRects(for: trimmed, on: page, progressRatio: progressRatio)
        if rawRects.isEmpty && !ocrLines.isEmpty {
            let mediaBounds = page.bounds(for: .mediaBox)
            rawRects = PDFOCRService.matchingLineRects(
                for: trimmed,
                in: ocrLines,
                pageBounds: mediaBounds,
                progressRatio: progressRatio
            )
        }
        return rawRects.filter { $0.width > 0.5 && $0.height > 0.5 }
    }

    private static func embeddedSelectionLineRects(
        for sentence: String,
        on page: PDFPage,
        progressRatio: Double
    ) -> [CGRect] {
        guard let pageString = page.string, !pageString.isEmpty else { return [] }

        // Map each non-whitespace character (NFKC-normalized, lowercased) to its UTF-16 range in page.string.
        var normChars: [Character] = []
        var utf16Starts: [Int] = []
        var utf16Ends: [Int] = []
        normChars.reserveCapacity(pageString.count)
        utf16Starts.reserveCapacity(pageString.count)
        utf16Ends.reserveCapacity(pageString.count)

        var utf16Offset = 0
        for ch in pageString {
            let chUTF16Len = String(ch).utf16.count
            if !ch.isWhitespace && !ch.isNewline {
                let folded = String(ch).precomposedStringWithCompatibilityMapping.lowercased()
                for fch in folded where !fch.isWhitespace && !fch.isNewline {
                    normChars.append(fch)
                    utf16Starts.append(utf16Offset)
                    utf16Ends.append(utf16Offset + chUTF16Len)
                }
            }
            utf16Offset += chUTF16Len
        }
        guard !normChars.isEmpty else { return [] }

        let needle = sentence
            .precomposedStringWithCompatibilityMapping
            .lowercased()
            .filter { !$0.isWhitespace && !$0.isNewline }
        guard needle.count >= 2 else { return [] }

        let haystack = String(normChars)
        var startPos: Int?
        var endPos: Int?

        // 1. Exact full-sentence match (disambiguated by progressRatio if repeated)
        var candidates: [Range<String.Index>] = []
        var cursor = haystack.startIndex
        while cursor < haystack.endIndex,
              let r = haystack.range(of: needle, range: cursor..<haystack.endIndex) {
            candidates.append(r)
            cursor = r.upperBound
        }
        if let best = candidates.min(by: { a, b in
            let total = Double(max(normChars.count, 1))
            let pa = Double(haystack.distance(from: haystack.startIndex, to: a.lowerBound)) / total
            let pb = Double(haystack.distance(from: haystack.startIndex, to: b.lowerBound)) / total
            return abs(pa - progressRatio) < abs(pb - progressRatio)
        }) {
            startPos = haystack.distance(from: haystack.startIndex, to: best.lowerBound)
            endPos = max(startPos!, haystack.distance(from: haystack.startIndex, to: best.upperBound) - 1)
        }

        // 2. Fallback: prefix + suffix span (handles minor ligature / punctuation drift)
        if startPos == nil, needle.count >= 10 {
            let prefix = String(needle.prefix(min(14, needle.count)))
            if let pr = haystack.range(of: prefix) {
                let pStart = haystack.distance(from: haystack.startIndex, to: pr.lowerBound)
                var pEnd = max(pStart, haystack.distance(from: haystack.startIndex, to: pr.upperBound) - 1)
                let suffix = String(needle.suffix(min(10, needle.count)))
                if let sr = haystack.range(of: suffix, range: pr.lowerBound..<haystack.endIndex) {
                    let candidateEnd = haystack.distance(from: haystack.startIndex, to: sr.upperBound) - 1
                    if candidateEnd - pStart <= needle.count + 40 {
                        pEnd = candidateEnd
                    }
                }
                startPos = pStart
                endPos = pEnd
            }
        }

        guard let s = startPos, let e = endPos,
              s >= 0, e >= s, e < utf16Starts.count, e < utf16Ends.count else {
            return []
        }

        let loc = utf16Starts[s]
        let len = max(1, utf16Ends[e] - loc)
        guard let selection = page.selection(for: NSRange(location: loc, length: len)) else {
            return []
        }
        let lineRects = selection.selectionsByLine()
            .map { $0.bounds(for: page) }
            .filter { $0.width > 1 && $0.height > 1 }
        if !lineRects.isEmpty {
            return lineRects
        }
        let single = selection.bounds(for: page)
        return (single.width > 1 && single.height > 1) ? [single] : []
    }

    static func cgColor(fromHex hex: String, alpha: CGFloat) -> CGColor {
        let cleaned = hex.trimmingCharacters(in: CharacterSet.alphanumerics.inverted)
        var rgb: UInt64 = 0
        Scanner(string: cleaned).scanHexInt64(&rgb)
        let r = CGFloat((rgb >> 16) & 0xFF) / 255.0
        let g = CGFloat((rgb >> 8) & 0xFF) / 255.0
        let b = CGFloat(rgb & 0xFF) / 255.0
        return CGColor(colorSpace: CGColorSpaceCreateDeviceRGB(), components: [r, g, b, alpha])
            ?? CGColor(gray: 0.5, alpha: alpha)
    }

    static func drawSpotlightInPageSpace(
        in ctx: CGContext,
        pageBounds: CGRect,
        rects: [CGRect],
        isActive: Bool,
        isSpokenPage: Bool,
        spotlightEnabled: Bool,
        accentHex: String,
        isDark: Bool,
        flipY: Bool
    ) {
        guard isActive, pageBounds.width > 1, pageBounds.height > 1 else { return }
        ctx.saveGState()
        defer { ctx.restoreGState() }

        let veilAlpha: CGFloat = isDark ? 0.40 : 0.22
        let siblingVeilAlpha: CGFloat = isDark ? 0.32 : 0.14

        if isSpokenPage && !rects.isEmpty {
            let paddedRects = rects.map { $0.insetBy(dx: -3, dy: -1.5).intersection(pageBounds) }
                .filter { $0.width > 1 && $0.height > 1 }
            guard !paddedRects.isEmpty else { return }

            if spotlightEnabled {
                let veilPath = CGMutablePath()
                veilPath.addRect(pageBounds)
                for rect in paddedRects {
                    let radius = min(3.5, min(rect.width, rect.height) * 0.3)
                    veilPath.addRoundedRect(in: rect, cornerWidth: radius, cornerHeight: radius)
                }
                ctx.addPath(veilPath)
                ctx.setFillColor(CGColor(gray: 0, alpha: veilAlpha))
                ctx.fillPath(using: .evenOdd)
            }

            let tintColor = cgColor(fromHex: accentHex, alpha: isDark ? 0.24 : 0.16)
            let lineColor = cgColor(fromHex: accentHex, alpha: isDark ? 0.65 : 0.55)
            for rect in paddedRects {
                let radius = min(3.5, min(rect.width, rect.height) * 0.3)
                let boxPath = CGPath(roundedRect: rect, cornerWidth: radius, cornerHeight: radius, transform: nil)
                ctx.addPath(boxPath)
                ctx.setFillColor(tintColor)
                ctx.fillPath()

                let underlineY = flipY ? rect.maxY - 0.75 : rect.minY + 0.75
                ctx.setStrokeColor(lineColor)
                ctx.setLineWidth(1.2)
                ctx.move(to: CGPoint(x: rect.minX + 2, y: underlineY))
                ctx.addLine(to: CGPoint(x: rect.maxX - 2, y: underlineY))
                ctx.strokePath()
            }
        } else if !isSpokenPage && spotlightEnabled {
            ctx.setFillColor(CGColor(gray: 0, alpha: siblingVeilAlpha))
            ctx.fill(pageBounds)
        }
    }
}

#if os(macOS)
private final class EchoPDFView: PDFView {
    var onContextAction: ((PDFContextAction) -> Void)?
    var spotlightModel = PDFSpotlightModel() {
        didSet {
            if spotlightModel != oldValue {
                needsDisplay = true
                documentView?.needsDisplay = true
            }
        }
    }
    private var contextMenuPageIndex: Int = 0
    private var contextMenuSelection: String = ""

    override func draw(_ page: PDFPage, to context: CGContext) {
        super.draw(page, to: context)
        guard spotlightModel.isActive, let doc = document else { return }
        let idx = doc.index(for: page)
        let pageBounds = page.bounds(for: displayBox)
        PDFSpotlightGeometry.drawSpotlightInPageSpace(
            in: context,
            pageBounds: pageBounds,
            rects: idx == spotlightModel.spokenPageIndex ? spotlightModel.pageRects : [],
            isActive: true,
            isSpokenPage: idx == spotlightModel.spokenPageIndex,
            spotlightEnabled: spotlightModel.spotlightEnabled,
            accentHex: spotlightModel.accentHex,
            isDark: spotlightModel.isDark,
            flipY: false
        )
    }

    override func menu(for event: NSEvent) -> NSMenu? {
        let menu = NSMenu()
        let pt = convert(event.locationInWindow, from: nil)
        let clickedPage = page(for: pt, nearest: true) ?? currentPage
        let pageIdx = (clickedPage != nil && document != nil) ? document!.index(for: clickedPage!) : 0
        contextMenuPageIndex = max(0, pageIdx)

        let sel = (currentSelection?.string ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        contextMenuSelection = sel

        if !sel.isEmpty {
            let speakItem = NSMenuItem(title: L10n.t("从这里朗读", "Speak from Here"), action: #selector(handleSpeakSelection), keyEquivalent: "")
            speakItem.target = self
            menu.addItem(speakItem)

            let dictItem = NSMenuItem(title: L10n.t("离线查词…", "Look Up Offline…"), action: #selector(handleLookup), keyEquivalent: "")
            dictItem.target = self
            menu.addItem(dictItem)

            let noteItem = NSMenuItem(title: L10n.t("写想法…", "Add Note…"), action: #selector(handleAddNote), keyEquivalent: "")
            noteItem.target = self
            menu.addItem(noteItem)

            let cardItem = NSMenuItem(title: L10n.t("分享金句卡片…", "Share Quote Card…"), action: #selector(handleShareCard), keyEquivalent: "")
            cardItem.target = self
            menu.addItem(cardItem)

            let copyTextItem = NSMenuItem(title: L10n.t("复制文字", "Copy Text"), action: #selector(handleCopyText), keyEquivalent: "")
            copyTextItem.target = self
            menu.addItem(copyTextItem)

            menu.addItem(.separator())
        }

        let speakPageItem = NSMenuItem(title: L10n.t("朗读第 \(contextMenuPageIndex + 1) 页", "Speak Page \(contextMenuPageIndex + 1)"), action: #selector(handleSpeakPage), keyEquivalent: "")
        speakPageItem.target = self
        menu.addItem(speakPageItem)

        let saveImgItem = NSMenuItem(title: L10n.t("保存当前页为高清图片…", "Save Page as PNG…"), action: #selector(handleSavePageImage), keyEquivalent: "")
        saveImgItem.target = self
        menu.addItem(saveImgItem)

        let copyImgItem = NSMenuItem(title: L10n.t("复制当前页图片", "Copy Page Image"), action: #selector(handleCopyPageImage), keyEquivalent: "")
        copyImgItem.target = self
        menu.addItem(copyImgItem)

        menu.addItem(.separator())

        let zoomInItem = NSMenuItem(title: L10n.t("放大", "Zoom In"), action: #selector(PDFView.zoomIn(_:)), keyEquivalent: "")
        zoomInItem.target = self
        menu.addItem(zoomInItem)

        let zoomOutItem = NSMenuItem(title: L10n.t("缩小", "Zoom Out"), action: #selector(PDFView.zoomOut(_:)), keyEquivalent: "")
        zoomOutItem.target = self
        menu.addItem(zoomOutItem)

        let fitItem = NSMenuItem(title: L10n.t("自动适应窗口", "Auto Fit"), action: #selector(handleAutoFit), keyEquivalent: "")
        fitItem.target = self
        menu.addItem(fitItem)

        return menu
    }

    @objc private func handleSpeakSelection() {
        guard !contextMenuSelection.isEmpty else { return }
        onContextAction?(.speakSelection(snippet: contextMenuSelection, pageIndex: contextMenuPageIndex))
    }

    @objc private func handleLookup() {
        guard !contextMenuSelection.isEmpty else { return }
        onContextAction?(.lookupDictionary(term: contextMenuSelection))
    }

    @objc private func handleAddNote() {
        guard !contextMenuSelection.isEmpty else { return }
        onContextAction?(.addNote(quote: contextMenuSelection, pageIndex: contextMenuPageIndex))
    }

    @objc private func handleShareCard() {
        guard !contextMenuSelection.isEmpty else { return }
        onContextAction?(.shareQuoteCard(quote: contextMenuSelection))
    }

    @objc private func handleCopyText() {
        guard !contextMenuSelection.isEmpty else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(contextMenuSelection, forType: .string)
    }

    @objc private func handleSpeakPage() {
        onContextAction?(.speakPage(pageIndex: contextMenuPageIndex))
    }

    @objc private func handleSavePageImage() {
        onContextAction?(.savePageImage(pageIndex: contextMenuPageIndex))
    }

    @objc private func handleCopyPageImage() {
        onContextAction?(.copyPageImage(pageIndex: contextMenuPageIndex))
    }

    @objc private func handleAutoFit() {
        autoScales = true
    }
}

private struct InteractivePDFView: NSViewRepresentable {
    let document: PDFDocument
    @Binding var pageIndex: Int
    let twoUp: Bool
    let paginated: Bool
    let spokenSentence: String
    let spokenPageIndex: Int
    let sentenceProgressRatio: Double
    let spotlightEnabled: Bool
    let theme: ReaderTheme
    let ocrLines: [PDFOCRService.OCRLine]
    let onAction: (PDFContextAction) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(pageIndex: $pageIndex) }

    private var desiredDisplayMode: PDFDisplayMode {
        if twoUp { return paginated ? .twoUp : .twoUpContinuous }
        return paginated ? .singlePage : .singlePageContinuous
    }

    func makeNSView(context: Context) -> PDFView {
        let view = EchoPDFView()
        view.autoScales = true
        view.displayMode = desiredDisplayMode
        view.document = document
        view.onContextAction = onAction
        if let page = document.page(at: pageIndex) { view.go(to: page) }
        context.coordinator.updateSpotlight(
            in: view,
            document: document,
            spokenSentence: spokenSentence,
            spokenPageIndex: spokenPageIndex,
            progressRatio: sentenceProgressRatio,
            spotlightEnabled: spotlightEnabled,
            theme: theme,
            ocrLines: ocrLines
        )
        NotificationCenter.default.addObserver(context.coordinator, selector: #selector(Coordinator.pageChanged(_:)), name: .PDFViewPageChanged, object: view)
        return view
    }

    func updateNSView(_ view: PDFView, context: Context) {
        if let echoView = view as? EchoPDFView {
            echoView.onContextAction = onAction
            context.coordinator.updateSpotlight(
                in: echoView,
                document: document,
                spokenSentence: spokenSentence,
                spokenPageIndex: spokenPageIndex,
                progressRatio: sentenceProgressRatio,
                spotlightEnabled: spotlightEnabled,
                theme: theme,
                ocrLines: ocrLines
            )
        }
        if view.document !== document { view.document = document }
        if view.displayMode != desiredDisplayMode { view.displayMode = desiredDisplayMode }
        if let current = view.currentPage, document.index(for: current) != pageIndex, let target = document.page(at: pageIndex) {
            view.go(to: target)
        }
    }

    final class Coordinator: NSObject {
        var pageIndex: Binding<Int>
        private var lastKey: String = ""

        init(pageIndex: Binding<Int>) { self.pageIndex = pageIndex }

        func updateSpotlight(
            in view: EchoPDFView,
            document: PDFDocument,
            spokenSentence: String,
            spokenPageIndex: Int,
            progressRatio: Double,
            spotlightEnabled: Bool,
            theme: ReaderTheme,
            ocrLines: [PDFOCRService.OCRLine]
        ) {
            let trimmed = spokenSentence.trimmingCharacters(in: .whitespacesAndNewlines)
            let key = "\(spokenPageIndex)|\(trimmed)|\(spotlightEnabled)|\(theme.rawValue)|\(ocrLines.count)"
            guard key != lastKey else { return }
            lastKey = key

            let isActive = !trimmed.isEmpty
            let rects: [CGRect]
            if isActive, let page = document.page(at: spokenPageIndex) {
                rects = PDFSpotlightGeometry.pageLineRects(
                    for: trimmed,
                    on: page,
                    progressRatio: progressRatio,
                    ocrLines: ocrLines
                )
            } else {
                rects = []
            }
            view.spotlightModel = PDFSpotlightModel(
                isActive: isActive,
                spokenPageIndex: spokenPageIndex,
                spotlightEnabled: spotlightEnabled,
                pageRects: rects,
                accentHex: theme.detailHex,
                isDark: theme.isDark
            )
        }

        @objc func pageChanged(_ note: Notification) {
            guard let view = note.object as? PDFView, let doc = view.document, let page = view.currentPage else { return }
            let idx = doc.index(for: page)
            DispatchQueue.main.async {
                if self.pageIndex.wrappedValue != idx { self.pageIndex.wrappedValue = idx }
            }
        }
    }
}
#else
private final class PDFSpotlightHostView: UIView {
    weak var pdfView: PDFView?
    var model = PDFSpotlightModel() {
        didSet {
            if model != oldValue {
                setNeedsDisplay()
            }
        }
    }

    override init(frame: CGRect) {
        super.init(frame: frame)
        isUserInteractionEnabled = false
        backgroundColor = .clear
        isOpaque = false
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
        isUserInteractionEnabled = false
        backgroundColor = .clear
        isOpaque = false
    }

    override func draw(_ rect: CGRect) {
        guard model.isActive,
              let pdfView,
              let doc = pdfView.document,
              let ctx = UIGraphicsGetCurrentContext() else { return }

        for page in pdfView.visiblePages {
            let idx = doc.index(for: page)
            let pageFrame = pdfView.convert(page.bounds(for: pdfView.displayBox), from: page)
            let viewRects: [CGRect] = (idx == model.spokenPageIndex)
                ? model.pageRects.map { pdfView.convert($0, from: page) }
                : []
            PDFSpotlightGeometry.drawSpotlightInPageSpace(
                in: ctx,
                pageBounds: pageFrame,
                rects: viewRects,
                isActive: true,
                isSpokenPage: idx == model.spokenPageIndex,
                spotlightEnabled: model.spotlightEnabled,
                accentHex: model.accentHex,
                isDark: model.isDark,
                flipY: true
            )
        }
    }
}

private final class PDFContainerUIView: UIView {
    let pdfView = PDFView()
    let spotlightView = PDFSpotlightHostView()

    override init(frame: CGRect) {
        super.init(frame: frame)
        pdfView.translatesAutoresizingMaskIntoConstraints = false
        spotlightView.translatesAutoresizingMaskIntoConstraints = false
        spotlightView.pdfView = pdfView
        addSubview(pdfView)
        addSubview(spotlightView)
        NSLayoutConstraint.activate([
            pdfView.leadingAnchor.constraint(equalTo: leadingAnchor),
            pdfView.trailingAnchor.constraint(equalTo: trailingAnchor),
            pdfView.topAnchor.constraint(equalTo: topAnchor),
            pdfView.bottomAnchor.constraint(equalTo: bottomAnchor),
            spotlightView.leadingAnchor.constraint(equalTo: leadingAnchor),
            spotlightView.trailingAnchor.constraint(equalTo: trailingAnchor),
            spotlightView.topAnchor.constraint(equalTo: topAnchor),
            spotlightView.bottomAnchor.constraint(equalTo: bottomAnchor)
        ])
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
}

private struct InteractivePDFView: UIViewRepresentable {
    let document: PDFDocument
    @Binding var pageIndex: Int
    let twoUp: Bool
    let paginated: Bool
    let spokenSentence: String
    let spokenPageIndex: Int
    let sentenceProgressRatio: Double
    let spotlightEnabled: Bool
    let theme: ReaderTheme
    let ocrLines: [PDFOCRService.OCRLine]
    let onAction: (PDFContextAction) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(pageIndex: $pageIndex) }

    private var desiredDisplayMode: PDFDisplayMode {
        if twoUp { return paginated ? .twoUp : .twoUpContinuous }
        return paginated ? .singlePage : .singlePageContinuous
    }

    func makeUIView(context: Context) -> PDFContainerUIView {
        let container = PDFContainerUIView()
        let view = container.pdfView
        view.autoScales = true
        view.displayMode = desiredDisplayMode
        view.document = document
        if let page = document.page(at: pageIndex) { view.go(to: page) }
        context.coordinator.spotlightView = container.spotlightView
        context.coordinator.onAction = onAction
        let tap = UITapGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.handleSingleTap(_:)))
        tap.numberOfTapsRequired = 1
        tap.cancelsTouchesInView = false
        tap.delegate = context.coordinator
        view.addGestureRecognizer(tap)
        context.coordinator.updateSpotlight(
            document: document,
            spokenSentence: spokenSentence,
            spokenPageIndex: spokenPageIndex,
            progressRatio: sentenceProgressRatio,
            spotlightEnabled: spotlightEnabled,
            theme: theme,
            ocrLines: ocrLines
        )
        NotificationCenter.default.addObserver(context.coordinator, selector: #selector(Coordinator.pageChanged(_:)), name: .PDFViewPageChanged, object: view)
        NotificationCenter.default.addObserver(context.coordinator, selector: #selector(Coordinator.viewportChanged(_:)), name: .PDFViewScaleChanged, object: view)
        NotificationCenter.default.addObserver(context.coordinator, selector: #selector(Coordinator.viewportChanged(_:)), name: .PDFViewVisiblePagesChanged, object: view)
        return container
    }

    func updateUIView(_ container: PDFContainerUIView, context: Context) {
        let view = container.pdfView
        context.coordinator.spotlightView = container.spotlightView
        context.coordinator.onAction = onAction
        if view.document !== document { view.document = document }
        if view.displayMode != desiredDisplayMode { view.displayMode = desiredDisplayMode }
        if let current = view.currentPage, document.index(for: current) != pageIndex, let target = document.page(at: pageIndex) {
            view.go(to: target)
        }
        context.coordinator.updateSpotlight(
            document: document,
            spokenSentence: spokenSentence,
            spokenPageIndex: spokenPageIndex,
            progressRatio: sentenceProgressRatio,
            spotlightEnabled: spotlightEnabled,
            theme: theme,
            ocrLines: ocrLines
        )
    }

    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        var pageIndex: Binding<Int>
        weak var spotlightView: PDFSpotlightHostView?
        var onAction: ((PDFContextAction) -> Void)?
        private var lastKey: String = ""

        init(pageIndex: Binding<Int>) { self.pageIndex = pageIndex }

        func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer) -> Bool {
            true
        }

        @objc func handleSingleTap(_ gesture: UITapGestureRecognizer) {
            guard gesture.state == .ended, let pdfView = gesture.view as? PDFView else { return }
            if let sel = pdfView.currentSelection?.string, !sel.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                return
            }
            onAction?(.toggleChrome)
        }

        func updateSpotlight(
            document: PDFDocument,
            spokenSentence: String,
            spokenPageIndex: Int,
            progressRatio: Double,
            spotlightEnabled: Bool,
            theme: ReaderTheme,
            ocrLines: [PDFOCRService.OCRLine]
        ) {
            let trimmed = spokenSentence.trimmingCharacters(in: .whitespacesAndNewlines)
            let key = "\(spokenPageIndex)|\(trimmed)|\(spotlightEnabled)|\(theme.rawValue)|\(ocrLines.count)"
            guard key != lastKey else { return }
            lastKey = key

            let isActive = !trimmed.isEmpty
            let rects: [CGRect]
            if isActive, let page = document.page(at: spokenPageIndex) {
                rects = PDFSpotlightGeometry.pageLineRects(
                    for: trimmed,
                    on: page,
                    progressRatio: progressRatio,
                    ocrLines: ocrLines
                )
            } else {
                rects = []
            }
            spotlightView?.model = PDFSpotlightModel(
                isActive: isActive,
                spokenPageIndex: spokenPageIndex,
                spotlightEnabled: spotlightEnabled,
                pageRects: rects,
                accentHex: theme.detailHex,
                isDark: theme.isDark
            )
        }

        @objc func pageChanged(_ note: Notification) {
            guard let view = note.object as? PDFView, let doc = view.document, let page = view.currentPage else { return }
            let idx = doc.index(for: page)
            DispatchQueue.main.async {
                if self.pageIndex.wrappedValue != idx { self.pageIndex.wrappedValue = idx }
                self.spotlightView?.setNeedsDisplay()
            }
        }

        @objc func viewportChanged(_ note: Notification) {
            DispatchQueue.main.async {
                self.spotlightView?.setNeedsDisplay()
            }
        }
    }
}
#endif
