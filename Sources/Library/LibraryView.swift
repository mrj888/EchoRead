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

private enum LibraryFilter: Hashable {
    case all
    case recent
    case ungrouped
    case allNotes
    case collection(String)
}

private enum LibrarySort: String, CaseIterable, Identifiable {
    case recent = "recent"
    case added = "added"
    case title = "title"
    case progress = "progress"
    case readingTime = "readingTime"
    var id: String { rawValue }
    var displayName: String {
        switch self {
        case .recent: return L10n.t("最近阅读", "Recently Read")
        case .added: return L10n.t("最近导入", "Recently Added")
        case .title: return L10n.t("书名排序", "Title")
        case .progress: return L10n.t("阅读进度", "Progress")
        case .readingTime: return L10n.t("阅读时长", "Reading Time")
        }
    }
}

private enum LibraryStatusFilter: String, CaseIterable, Identifiable {
    case all = "all"
    case reading = "reading"
    case unread = "unread"
    case finished = "finished"
    case epub = "epub"
    case pdf = "pdf"
    case other = "other"
    var id: String { rawValue }
    var displayName: String {
        switch self {
        case .all: return L10n.t("全部状态", "All")
        case .reading: return L10n.t("在读", "Reading")
        case .unread: return L10n.t("未读", "Unread")
        case .finished: return L10n.t("已读", "Finished")
        case .epub: return "EPUB"
        case .pdf: return "PDF"
        case .other: return L10n.t("其他格式", "Other Formats")
        }
    }
}

public struct LibraryView: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(\.openURL) private var openURL
    @Environment(\.scenePhase) private var scenePhase
    @ObservedObject private var settings = ReaderSettingsStore.shared
    @ObservedObject private var updater = UpdateChecker.shared
    @Query(sort: \BookRecord.addedAt, order: .reverse) private var books: [BookRecord]
    @Query(sort: \CollectionRecord.createdAt, order: .forward) private var collections: [CollectionRecord]
    @Query(sort: \HighlightRecord.createdAt, order: .reverse) private var allHighlights: [HighlightRecord]

    @State private var selectedFilter: LibraryFilter = .all
    @State private var sortOrder: LibrarySort = .recent
    @State private var statusFilter: LibraryStatusFilter = .all
    @State private var isListView = false
    @State private var isSelectionMode = false
    @State private var selectedBookIDs: Set<UUID> = []
    @State private var showBatchDeleteConfirm = false
    @State private var editingBook: BookRecord? = nil
    @State private var editBookTitle = ""
    @State private var editBookAuthor = ""
    @State private var coverRefreshToken = UUID()
    @State private var dropTargetCollection: String? = nil
    @State private var searchText = ""
    @State private var notesSearchText = ""
    private enum ActiveFileImporter {
        case books
        case backup
        case cover
    }

    @State private var activeBook: BookRecord?
    @State private var activeInitialChapter: Int? = nil
    @State private var showFileImporter = false
    @State private var activeImporterMode: ActiveFileImporter = .books
    @State private var showBackupExporter = false
    @State private var backupDocument = BackupExportDocument(data: Data())
    @State private var detectedBackup: DetectedBackupInfo? = nil
    @State private var showProbe = false
    @State private var showHelp = false
    @State private var showNewCollection = false
    @State private var newCollectionName = ""
    @State private var renamingCollection: CollectionRecord?
    @State private var renameCollectionText = ""
    @State private var statusBanner: String?
    @State private var preferredCompactColumn: NavigationSplitViewColumn = .detail

    private static var supportedImportTypes: [UTType] {
        var types: [UTType] = [.epub, .pdf, .plainText, .html, .rtf, .webArchive]
        for ext in ["epub", "mobi", "prc", "azw", "azw3", "fb2", "cbz", "cbr", "chm", "md", "markdown", "doc", "docx", "odt"] {
            if let t = UTType(filenameExtension: ext), !types.contains(t) {
                types.append(t)
            }
        }
        return types
    }

    public init() {}

    private var filteredBooks: [BookRecord] {
        var list = books
        switch selectedFilter {
        case .all:
            break
        case .recent:
            list = list.filter { $0.lastOpenedAt != nil }
        case .ungrouped:
            list = list.filter { $0.collectionName.isEmpty || $0.collectionName == "默认分组" }
        case .allNotes:
            break
        case .collection(let name):
            list = list.filter { $0.collectionName == name }
        }
        switch statusFilter {
        case .all: break
        case .reading: list = list.filter { $0.progressFraction > 0.005 && $0.progressFraction < 0.99 }
        case .unread: list = list.filter { $0.progressFraction <= 0.005 }
        case .finished: list = list.filter { $0.progressFraction >= 0.99 }
        case .epub: list = list.filter { $0.format.lowercased() == "epub" }
        case .pdf: list = list.filter { $0.format.lowercased() == "pdf" }
        case .other: list = list.filter { $0.format.lowercased() != "epub" && $0.format.lowercased() != "pdf" }
        }
        let q = searchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if !q.isEmpty {
            list = list.filter {
                $0.title.lowercased().contains(q) || $0.author.lowercased().contains(q)
            }
        }
        return list.sorted { lhs, rhs in
            if lhs.isPinned != rhs.isPinned { return lhs.isPinned && !rhs.isPinned }
            switch sortOrder {
            case .recent:
                return (lhs.lastOpenedAt ?? lhs.addedAt) > (rhs.lastOpenedAt ?? rhs.addedAt)
            case .added:
                return lhs.addedAt > rhs.addedAt
            case .title:
                return lhs.title.localizedStandardCompare(rhs.title) == .orderedAscending
            case .progress:
                if lhs.progressFraction != rhs.progressFraction { return lhs.progressFraction > rhs.progressFraction }
                return (lhs.lastOpenedAt ?? lhs.addedAt) > (rhs.lastOpenedAt ?? rhs.addedAt)
            case .readingTime:
                if lhs.readingSeconds != rhs.readingSeconds { return lhs.readingSeconds > rhs.readingSeconds }
                return (lhs.lastOpenedAt ?? lhs.addedAt) > (rhs.lastOpenedAt ?? rhs.addedAt)
            }
        }
    }

    private var navigationTitleText: String {
        switch selectedFilter {
        case .all: return L10n.t("书架", "Library")
        case .recent: return L10n.t("最近阅读", "Recent")
        case .ungrouped: return L10n.t("未分组", "Ungrouped")
        case .allNotes: return L10n.t("全部笔记", "All Notes")
        case .collection(let name): return name
        }
    }

    public var body: some View {
        Group {
            if let book = activeBook {
                BookReaderView(book: book, initialChapterIndex: activeInitialChapter) {
                    activeBook = nil
                    activeInitialChapter = nil
                }
            } else {
                bookshelfSplitView
            }
        }
        .preferredColorScheme(settings.theme == .dark ? .dark : .light)
        .tint(settings.theme.detailColor)
        .sheet(isPresented: $showProbe) { ProbeView() }
        .sheet(isPresented: $showHelp) { HelpGuideView() }
        .onReceive(NotificationCenter.default.publisher(for: .echoReadOpenHelp)) { _ in
            showHelp = true
        }
        .onAppear {
            checkForPendingBackup()
            let added = BookStore.scanLibraryFolder(context: modelContext)
            if added > 0 {
                showStatus(L10n.t("自动扫描上架了 \(added) 本新书", "Auto-imported \(added) new books"))
            } else if !books.isEmpty {
                BookStore.syncLibraryManifestNow(context: modelContext)
            }
        }
        .onChange(of: scenePhase) { _, newPhase in
            switch newPhase {
            case .active:
                checkForPendingBackup()
                let added = BookStore.scanLibraryFolder(context: modelContext)
                if added > 0 {
                    showStatus(L10n.t("自动扫描上架了 \(added) 本新书", "Auto-imported \(added) new books"))
                }
            case .inactive, .background:
                BookStore.syncLibraryManifestNow(context: modelContext)
            @unknown default:
                break
            }
        }
        .onChange(of: activeBook?.id) { oldID, newID in
            if oldID != nil && newID == nil {
                BookStore.syncLibraryManifestNow(context: modelContext)
            }
        }
        .onOpenURL { url in
            if let backup = BookStore.inspectBackup(at: url) {
                detectedBackup = backup
            } else {
                importURLs([url])
            }
        }
        .alert(
            L10n.t("发现本地书库数据", "Local Library Data Detected"),
            isPresented: Binding(
                get: { detectedBackup != nil },
                set: { if !$0 { detectedBackup = nil } }
            ),
            presenting: detectedBackup
        ) { info in
            Button(L10n.t("暂不恢复", "Later"), role: .cancel) {
                BookStore.markBackupHandled(info, restored: false)
                detectedBackup = nil
            }
            Button(L10n.t("一键恢复", "Restore Now")) {
                do {
                    let summary = try BookStore.restoreDetectedBackup(info, context: modelContext)
                    showStatus(summary)
                } catch {
                    showStatus(L10n.t("恢复失败：\(error.localizedDescription)", "Restore failed: \(error.localizedDescription)"))
                }
                detectedBackup = nil
            }
        } message: { info in
            let settingsPart = info.hasSettings ? L10n.t("及阅读设置", " and settings") : ""
            Text(L10n.t(
                "检测到「\(info.filename)」（含 \(info.bookCount) 本书、\(info.highlightCount) 条笔记、\(info.bookmarkCount) 个书签\(settingsPart)），是否一键恢复到当前设备？",
                "Found \"\(info.filename)\" (\(info.bookCount) books, \(info.highlightCount) notes, \(info.bookmarkCount) bookmarks\(settingsPart)). Restore to this device?"
            ))
        }
        .background {
            // iOS 17.0 SwiftUI bug: chaining two .fileImporter modifiers on the same view causes
            // the second one to shadow the first. Use a single unified .fileImporter and isolate
            // .fileExporter on a separate sibling view.
            Color.clear
                .fileImporter(
                    isPresented: $showFileImporter,
                    allowedContentTypes: activeImporterMode == .backup ? [.zip] : (activeImporterMode == .cover ? [.image] : Self.supportedImportTypes),
                    allowsMultipleSelection: activeImporterMode == .books
                ) { result in
                    switch activeImporterMode {
                    case .books:
                        switch result {
                        case .success(let urls):
                            importURLs(urls)
                        case .failure(let error):
                            showStatus(L10n.t("导入失败：\(error.localizedDescription)", "Import failed: \(error.localizedDescription)"))
                        }
                    case .backup:
                        switch result {
                        case .success(let urls):
                            if let url = urls.first {
                                do {
                                    let summary = try BookStore.restoreBackup(from: url, context: modelContext)
                                    showStatus(summary)
                                } catch {
                                    showStatus(L10n.t("恢复失败：\(error.localizedDescription)", "Restore failed: \(error.localizedDescription)"))
                                }
                            }
                        case .failure(let err):
                            showStatus(L10n.t("恢复失败：\(err.localizedDescription)", "Restore failed: \(err.localizedDescription)"))
                        }
                    case .cover:
                        if case .success(let urls) = result, let url = urls.first, let target = editingBook {
                            let accessed = url.startAccessingSecurityScopedResource()
                            defer { if accessed { url.stopAccessingSecurityScopedResource() } }
                            if let data = try? Data(contentsOf: url) {
                                do {
                                    _ = try BookStore.replaceCover(for: target, imageData: data)
                                    try? modelContext.save()
                                    BookStore.syncLibraryManifestNow(context: modelContext)
                                    coverRefreshToken = UUID()
                                    showStatus(L10n.t("已更新《\(target.title)》封面", "Updated cover for \"\(target.title)\""))
                                } catch {
                                    showStatus(L10n.t("换封面失败：\(error.localizedDescription)", "Failed to update cover: \(error.localizedDescription)"))
                                }
                            }
                        }
                    }
                }
            Color.clear
                .fileExporter(
                    isPresented: $showBackupExporter,
                    document: backupDocument,
                    contentType: .zip,
                    defaultFilename: backupDefaultFilename()
                ) { result in
                    switch result {
                    case .success: showStatus(L10n.t("本地书库与笔记备份已导出", "Library & notes backup exported"))
                    case .failure(let err): showStatus(L10n.t("备份导出失败：\(err.localizedDescription)", "Backup export failed: \(err.localizedDescription)"))
                    }
                }
        }
        .alert(L10n.t("新建分组", "New Collection"), isPresented: $showNewCollection) {
            TextField(L10n.t("分组名称", "Collection Name"), text: $newCollectionName)
            Button(L10n.t("取消", "Cancel"), role: .cancel) { newCollectionName = "" }
            Button(L10n.t("创建", "Create")) {
                let name = newCollectionName.trimmingCharacters(in: .whitespacesAndNewlines)
                if !name.isEmpty, !collections.contains(where: { $0.name == name }) {
                    modelContext.insert(CollectionRecord(name: name))
                    try? modelContext.save()
                    selectedFilter = .collection(name)
                    BookStore.syncLibraryManifestNow(context: modelContext)
                }
                newCollectionName = ""
            }
        }
        .alert(
            L10n.t("重命名分组", "Rename Collection"),
            isPresented: Binding(
                get: { renamingCollection != nil },
                set: { if !$0 { renamingCollection = nil } }
            )
        ) {
            TextField(L10n.t("新分组名称", "New Name"), text: $renameCollectionText)
            Button(L10n.t("取消", "Cancel"), role: .cancel) {
                renamingCollection = nil
                renameCollectionText = ""
            }
            Button(L10n.t("保存", "Save")) {
                if let target = renamingCollection {
                    let oldName = target.name
                    let nextName = renameCollectionText.trimmingCharacters(in: .whitespacesAndNewlines)
                    if !nextName.isEmpty && nextName != oldName && !collections.contains(where: { $0.name == nextName }) {
                        target.name = nextName
                        for b in books where b.collectionName == oldName {
                            b.collectionName = nextName
                        }
                        if selectedFilter == .collection(oldName) {
                            selectedFilter = .collection(nextName)
                        }
                        try? modelContext.save()
                        BookStore.syncLibraryManifestNow(context: modelContext)
                    }
                }
                editingBook = nil
            }
        }
        .sheet(item: $editingBook) { book in
            VStack(spacing: 0) {
                EchoSheetHeader(L10n.t("编辑书籍信息", "Edit Book"), theme: settings.theme) {
                    Button(L10n.t("取消", "Cancel")) { editingBook = nil }
                        .buttonStyle(EchoPillButtonStyle(theme: settings.theme, role: .secondary, size: .compact))
                    Button(L10n.t("保存", "Save")) {
                        let t = editBookTitle.trimmingCharacters(in: .whitespacesAndNewlines)
                        if !t.isEmpty { book.title = t }
                        book.author = editBookAuthor.trimmingCharacters(in: .whitespacesAndNewlines)
                        try? modelContext.save()
                        BookStore.syncLibraryManifestNow(context: modelContext)
                        editingBook = nil
                        showStatus(L10n.t("已保存书籍信息", "Saved book metadata"))
                    }
                    .buttonStyle(EchoPillButtonStyle(theme: settings.theme, role: .primary, size: .compact))
                }

                ScrollView {
                    VStack(alignment: .leading, spacing: EchoSpace.sm) {
                        VStack(alignment: .leading, spacing: EchoSpace.xs) {
                            Text(L10n.t("自定义封面", "Cover Image"))
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(settings.theme.textColor.opacity(0.62))
                            HStack(spacing: EchoSpace.sm) {
                                BookCoverThumbnailSmall(book: book, refreshToken: coverRefreshToken)
                                    .frame(width: 48, height: 64)
                                    .clipShape(RoundedRectangle(cornerRadius: EchoRadius.xs, style: .continuous))
                                    .shadow(color: .black.opacity(0.14), radius: 4, y: 2)
                                VStack(alignment: .leading, spacing: EchoSpace.xs) {
                                    Text(book.title)
                                        .font(.subheadline.weight(.semibold))
                                        .foregroundStyle(settings.theme.textColor)
                                        .lineLimit(2)
                                    Button {
                                        activeImporterMode = .cover
                                        showFileImporter = true
                                    } label: {
                                        Label(L10n.t("从本地选择新封面…", "Choose New Cover…"), systemImage: "photo.on.rectangle")
                                    }
                                    .buttonStyle(EchoPillButtonStyle(theme: settings.theme, role: .secondary, size: .compact))
                                }
                                Spacer(minLength: 0)
                            }
                        }
                        .echoSectionCard(theme: settings.theme)

                        VStack(alignment: .leading, spacing: EchoSpace.sm) {
                            VStack(alignment: .leading, spacing: EchoSpace.xxs) {
                                Text(L10n.t("书名", "Title"))
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(settings.theme.textColor.opacity(0.62))
                                TextField(L10n.t("输入书名", "Book Title"), text: $editBookTitle)
                                    .echoThemedInputField(theme: settings.theme)
                            }
                            VStack(alignment: .leading, spacing: EchoSpace.xxs) {
                                Text(L10n.t("作者", "Author"))
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(settings.theme.textColor.opacity(0.62))
                                TextField(L10n.t("输入作者", "Author Name"), text: $editBookAuthor)
                                    .echoThemedInputField(theme: settings.theme)
                            }
                        }
                        .echoSectionCard(theme: settings.theme)
                    }
                    .padding(EchoSpace.md)
                }
            }
            .background(settings.theme.sideColor)
            .foregroundStyle(settings.theme.textColor)
            .tint(settings.theme.detailColor)
            .preferredColorScheme(settings.theme.isDark ? .dark : .light)
            .presentationBackground(settings.theme.sideColor)
            #if os(macOS)
            .frame(minWidth: 420, idealWidth: 450, minHeight: 320)
            #endif
        }
        .confirmationDialog(
            L10n.t("确认删除选中的 \(selectedBookIDs.count) 本书？", "Delete \(selectedBookIDs.count) selected books?"),
            isPresented: $showBatchDeleteConfirm,
            titleVisibility: .visible
        ) {
            Button(L10n.t("仅移出书架（保留本地原文件）", "Remove from Shelf (Keep Files)"), role: .destructive) {
                performBatchDelete(deleteLocalFiles: false)
            }
            Button(L10n.t("移出书架并删除本地原文件", "Delete Books & Local Files"), role: .destructive) {
                performBatchDelete(deleteLocalFiles: true)
            }
            Button(L10n.t("取消", "Cancel"), role: .cancel) {}
        }
    }

    private var bookshelfSplitView: some View {
        NavigationSplitView(preferredCompactColumn: $preferredCompactColumn) {
            List {
                Section(L10n.t("书库", "Library")) {
                    sidebarRow(title: L10n.t("全部书籍", "All Books"), icon: "books.vertical", count: books.count, active: selectedFilter == .all) {
                        selectedFilter = .all
                        statusFilter = .all
                        searchText = ""
                        preferredCompactColumn = .detail
                    }
                    sidebarRow(title: L10n.t("最近阅读", "Recent"), icon: "clock", count: books.filter { $0.lastOpenedAt != nil }.count, active: selectedFilter == .recent) {
                        selectedFilter = .recent
                        statusFilter = .all
                        preferredCompactColumn = .detail
                    }
                    sidebarRow(
                        title: L10n.t("未分组", "Ungrouped"),
                        icon: "tray",
                        count: books.filter { $0.collectionName.isEmpty || $0.collectionName == "默认分组" }.count,
                        active: selectedFilter == .ungrouped
                    ) {
                        selectedFilter = .ungrouped
                        statusFilter = .all
                        preferredCompactColumn = .detail
                    }
                    .background(dropTargetCollection == "" ? settings.theme.accent.opacity(0.18) : Color.clear, in: RoundedRectangle(cornerRadius: 6))
                    .dropDestination(for: String.self) { items, _ in
                        moveDraggedBooks(items, toCollection: "")
                    } isTargeted: { targeted in
                        dropTargetCollection = targeted ? "" : (dropTargetCollection == "" ? nil : dropTargetCollection)
                    }
                    sidebarRow(title: L10n.t("全部笔记", "All Notes"), icon: "highlighter", count: allHighlights.count, active: selectedFilter == .allNotes) {
                        selectedFilter = .allNotes
                        preferredCompactColumn = .detail
                    }
                }

                Section {
                    ForEach(collections) { col in
                        sidebarRow(
                            title: col.name,
                            icon: "folder",
                            count: books.filter { $0.collectionName == col.name }.count,
                            active: selectedFilter == .collection(col.name)
                        ) {
                            selectedFilter = .collection(col.name)
                            statusFilter = .all
                            preferredCompactColumn = .detail
                        }
                        .background(dropTargetCollection == col.name ? settings.theme.accent.opacity(0.18) : Color.clear, in: RoundedRectangle(cornerRadius: 6))
                        .dropDestination(for: String.self) { items, _ in
                            moveDraggedBooks(items, toCollection: col.name)
                        } isTargeted: { targeted in
                            dropTargetCollection = targeted ? col.name : (dropTargetCollection == col.name ? nil : dropTargetCollection)
                        }
                        .contextMenu {
                            Button {
                                renamingCollection = col
                                renameCollectionText = col.name
                            } label: {
                                Label(L10n.t("重命名分组…", "Rename Collection…"), systemImage: "pencil")
                            }
                            Button(role: .destructive) {
                                for b in books where b.collectionName == col.name {
                                    b.collectionName = ""
                                }
                                if selectedFilter == .collection(col.name) { selectedFilter = .all }
                                modelContext.delete(col)
                                try? modelContext.save()
                                BookStore.syncLibraryManifestNow(context: modelContext)
                                showStatus(L10n.t("已删除分组「\(col.name)」，原书籍已保留在全部书籍", "Deleted collection \"\(col.name)\" (books preserved)"))
                            } label: {
                                Label(L10n.t("删除分组（保留书籍）", "Delete Collection (Keep Books)"), systemImage: "trash")
                            }
                        }
                    }
                    Button {
                        showNewCollection = true
                    } label: {
                        Label(L10n.t("新建分组", "New Collection"), systemImage: "folder.badge.plus")
                            .foregroundStyle(settings.theme.accent)
                    }
                    .buttonStyle(.plain)
                } header: {
                    Text(L10n.t("我的分组", "Collections"))
                }

                if ProcessInfo.processInfo.arguments.contains("-EchoReadShowProbe") {
                    Section {
                        Button { showProbe = true } label: {
                            Label(L10n.t("开发诊断", "Diagnostics"), systemImage: "wrench.and.screwdriver")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("openProbeSidebar")
                    }
                }
            }
            .scrollContentBackground(.hidden)
            .background(settings.theme.sideColor)
            .navigationTitle(L10n.t("阅声", "EchoRead"))
        } detail: {
            ZStack(alignment: .bottom) {
                VStack(spacing: 0) {
                    #if !os(macOS)
                    if let release = updater.availableRelease {
                        HStack(spacing: 10) {
                            Image(systemName: "arrow.down.circle.fill")
                                .foregroundStyle(settings.theme.accent)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(L10n.t("发现新版本 v\(release.version)", "Update Available: v\(release.version)"))
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundStyle(.primary)
                                Text(
                                    updater.externalUpdateCheck != nil
                                        ? L10n.t("点击立即在应用内自动更新", "Click to update in-app automatically")
                                        : L10n.t("点击立即前往下载最新安装包", "Tap to download the latest release")
                                )
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                            Button(L10n.t("立即更新", "Update")) {
                                if let external = updater.externalUpdateCheck {
                                    external()
                                } else {
                                    openURL(release.downloadURL)
                                }
                            }
                            .buttonStyle(EchoPillButtonStyle(theme: settings.theme, role: .primary, size: .compact))

                            Button {
                                updater.availableRelease = nil
                            } label: {
                                Image(systemName: "xmark")
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(settings.theme.textColor.opacity(0.62))
                                    .frame(width: 28, height: 28)
                                    .contentShape(Circle())
                            }
                            .buttonStyle(.plain)
                        }
                        .padding(.horizontal, EchoSpace.md)
                        .padding(.vertical, EchoSpace.sm)
                        .background(settings.theme.popupColor)
                        Divider().opacity(0.25)
                    }
                    #endif

                    Group {
                        if selectedFilter == .allNotes {
                            globalNotesView
                        } else if books.isEmpty {
                            emptyStateView
                        } else {
                            ScrollView {
                                VStack(spacing: 14) {
                                    // Liquid Glass 搜索栏 + 排序 + 筛选 + 网格/列表切换 + 多选模式
                                    let isDarkTheme = (settings.theme == .dark)
                                    HStack(spacing: 8) {
                                        HStack(spacing: 8) {
                                            Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                                            TextField(L10n.t("搜索书名或作者", "Search title or author"), text: $searchText)
                                                .textFieldStyle(.plain)
                                                .foregroundStyle(.primary)
                                            if !searchText.isEmpty {
                                                Button { searchText = "" } label: {
                                                    Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
                                                }
                                                .buttonStyle(.plain)
                                            }
                                        }
                                        .padding(.horizontal, 14)
                                        .padding(.vertical, 8)
                                        .echoLiquidGlassCapsule(tint: settings.theme.sideColor, isDark: isDarkTheme, shadowRadius: 8)

                                        Menu {
                                            Picker(L10n.t("排序", "Sort"), selection: $sortOrder) {
                                                ForEach(LibrarySort.allCases) { s in
                                                    Text(s.displayName).tag(s)
                                                }
                                            }
                                        } label: {
                                            HStack(spacing: 4) {
                                                Image(systemName: "arrow.up.arrow.down")
                                                Text(sortOrder.displayName).lineLimit(1)
                                            }
                                            .font(.caption.weight(.medium))
                                            .foregroundStyle(.primary)
                                            .padding(.horizontal, 12)
                                            .padding(.vertical, 8)
                                            .echoLiquidGlassCapsule(tint: settings.theme.sideColor, isDark: isDarkTheme, shadowRadius: 8)
                                        }
                                        .buttonStyle(EchoGlassPressButtonStyle())

                                        Menu {
                                            Picker(L10n.t("筛选", "Filter"), selection: $statusFilter) {
                                                ForEach(LibraryStatusFilter.allCases) { f in
                                                    Text(f.displayName).tag(f)
                                                }
                                            }
                                        } label: {
                                            HStack(spacing: 4) {
                                                Image(systemName: "line.3.horizontal.decrease.circle")
                                                Text(statusFilter == .all ? L10n.t("筛选", "Filter") : statusFilter.displayName).lineLimit(1)
                                            }
                                            .font(.caption.weight(.medium))
                                            .foregroundStyle(statusFilter == .all ? .primary : settings.theme.accent)
                                            .padding(.horizontal, 12)
                                            .padding(.vertical, 8)
                                            .echoLiquidGlassCapsule(
                                                tint: statusFilter == .all ? settings.theme.sideColor : settings.theme.accent,
                                                isDark: isDarkTheme,
                                                prominent: statusFilter != .all,
                                                shadowRadius: 8
                                            )
                                        }
                                        .buttonStyle(EchoGlassPressButtonStyle())

                                        Button {
                                            EchoHaptics.selection()
                                            withAnimation(EchoMotion.snappy) { isListView.toggle() }
                                        } label: {
                                            Image(systemName: isListView ? "square.grid.2x2" : "list.bullet")
                                                .font(.system(size: 13, weight: .medium))
                                                .foregroundStyle(.primary)
                                                .padding(.horizontal, 11)
                                                .padding(.vertical, 8)
                                                .echoLiquidGlassCapsule(tint: settings.theme.sideColor, isDark: isDarkTheme, shadowRadius: 8)
                                        }
                                        .buttonStyle(EchoGlassPressButtonStyle())
                                        .help(isListView ? L10n.t("切换网格视图", "Grid View") : L10n.t("切换列表视图", "List View"))

                                        Button {
                                            EchoHaptics.selection()
                                            withAnimation(EchoMotion.snappy) {
                                                isSelectionMode.toggle()
                                                if !isSelectionMode { selectedBookIDs.removeAll() }
                                            }
                                        } label: {
                                            Text(isSelectionMode ? L10n.t("完成", "Done") : L10n.t("选择", "Select"))
                                                .font(.caption.weight(.semibold))
                                                .foregroundStyle(isSelectionMode ? settings.theme.accent : .primary)
                                                .padding(.horizontal, 12)
                                                .padding(.vertical, 8)
                                                .echoLiquidGlassCapsule(
                                                    tint: isSelectionMode ? settings.theme.accent : settings.theme.sideColor,
                                                    isDark: isDarkTheme,
                                                    prominent: isSelectionMode,
                                                    shadowRadius: 8
                                                )
                                        }
                                        .buttonStyle(EchoGlassPressButtonStyle())
                                    }

                                    if filteredBooks.isEmpty {
                                        VStack(spacing: EchoSpace.md) {
                                            Image(systemName: statusFilter != .all || !searchText.isEmpty ? "line.3.horizontal.decrease.circle" : "folder")
                                                .font(.system(size: 40, weight: .light))
                                                .foregroundStyle(settings.theme.textColor.opacity(0.35))
                                            Text(
                                                !searchText.isEmpty
                                                    ? L10n.t("未找到包含「\(searchText)」的书籍", "No books match \"\(searchText)\"")
                                                    : (statusFilter != .all
                                                        ? L10n.t("当前「\(statusFilter.displayName)」筛选下暂无书籍", "No books in \"\(statusFilter.displayName)\"")
                                                        : L10n.t("当前分组暂无书籍", "No books in this collection"))
                                            )
                                            .font(.headline)
                                            .foregroundStyle(settings.theme.textColor.opacity(0.84))
                                            HStack(spacing: EchoSpace.sm) {
                                                if statusFilter != .all || !searchText.isEmpty {
                                                    Button {
                                                        statusFilter = .all
                                                        searchText = ""
                                                    } label: {
                                                        Label(L10n.t("清除筛选，查看全部", "Clear Filter"), systemImage: "arrow.counterclockwise")
                                                    }
                                                    .buttonStyle(EchoPillButtonStyle(theme: settings.theme, role: .primary, size: .regular))
                                                }
                                                if selectedFilter != .all {
                                                    Button {
                                                        selectedFilter = .all
                                                        statusFilter = .all
                                                        searchText = ""
                                                    } label: {
                                                        Label(L10n.t("回到全部书籍", "All Books"), systemImage: "books.vertical")
                                                    }
                                                    .buttonStyle(EchoPillButtonStyle(theme: settings.theme, role: .secondary, size: .regular))
                                                }
                                            }
                                        }
                                        .frame(maxWidth: .infinity)
                                        .padding(.vertical, 72)
                                    } else if isListView {
                                        LazyVStack(spacing: EchoSpace.sm) {
                                            ForEach(filteredBooks) { book in
                                                BookListRowView(
                                                    book: book,
                                                    accent: settings.theme.accent,
                                                    isSelectionMode: isSelectionMode,
                                                    isSelected: selectedBookIDs.contains(book.id),
                                                    refreshToken: coverRefreshToken
                                                )
                                                .onTapGesture {
                                                    if isSelectionMode {
                                                        toggleSelection(book.id)
                                                    } else {
                                                        activeBook = book
                                                    }
                                                }
                                                .draggable(book.id.uuidString)
                                                .contextMenu { bookContextMenu(for: book) }
                                            }
                                        }
                                    } else {
                                        LazyVGrid(columns: [GridItem(.adaptive(minimum: 152, maximum: 192), spacing: EchoSpace.xl)], spacing: EchoSpace.xl) {
                                            ForEach(filteredBooks) { book in
                                                BookCardView(
                                                    book: book,
                                                    accent: settings.theme.accent,
                                                    isSelectionMode: isSelectionMode,
                                                    isSelected: selectedBookIDs.contains(book.id),
                                                    refreshToken: coverRefreshToken
                                                )
                                                .onTapGesture {
                                                    if isSelectionMode {
                                                        toggleSelection(book.id)
                                                    } else {
                                                        activeBook = book
                                                    }
                                                }
                                                .draggable(book.id.uuidString)
                                                .contextMenu { bookContextMenu(for: book) }
                                            }
                                        }
                                    }
                                }
                                .padding(EchoSpace.xl)
                                .padding(.bottom, isSelectionMode ? 68 : 0)
                            }
                        }
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(settings.theme.backgroundColor)
                }
                .onDrop(of: [.fileURL], isTargeted: nil) { providers in
                    handleDrop(providers)
                }

                VStack(spacing: EchoSpace.xs) {
                    if let banner = statusBanner {
                        HStack(spacing: EchoSpace.xs) {
                            Image(systemName: "checkmark.circle.fill")
                                .font(.system(size: 13, weight: .semibold))
                                .foregroundStyle(settings.theme.accent)
                            Text(banner)
                                .font(.caption.weight(.medium))
                                .foregroundStyle(settings.theme.textColor)
                        }
                        .padding(.horizontal, EchoSpace.md)
                        .padding(.vertical, EchoSpace.xs + 1)
                        .echoLiquidGlassCapsule(tint: settings.theme.sideColor, isDark: settings.theme.isDark, shadowRadius: 12)
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                    }

                    // 底部悬浮多选批量操作胶囊（不挤占顶部书架空间）
                    if isSelectionMode && selectedFilter != .allNotes && !books.isEmpty {
                        HStack(spacing: EchoSpace.sm) {
                            Text(L10n.t("已选 \(selectedBookIDs.count) 本", "\(selectedBookIDs.count) selected"))
                                .font(.caption.weight(.semibold).monospacedDigit())
                                .foregroundStyle(settings.theme.detailColor)

                            Button(selectedBookIDs.count == filteredBooks.count ? L10n.t("取消全选", "Deselect All") : L10n.t("全选", "Select All")) {
                                if selectedBookIDs.count == filteredBooks.count {
                                    selectedBookIDs.removeAll()
                                } else {
                                    selectedBookIDs = Set(filteredBooks.map(\.id))
                                }
                            }
                            .buttonStyle(EchoPillButtonStyle(theme: settings.theme, role: .secondary, size: .mini))

                            Spacer(minLength: EchoSpace.xs)

                            Menu {
                                Button(L10n.t("移出分组（未分组）", "Ungrouped")) {
                                    batchMoveSelectedBooks(to: "")
                                }
                                ForEach(collections) { col in
                                    Button(col.name) {
                                        batchMoveSelectedBooks(to: col.name)
                                    }
                                }
                            } label: {
                                Label(L10n.t("移入分组", "Move"), systemImage: "folder")
                                    .font(.system(size: 12.5, weight: .semibold))
                                    .foregroundStyle(settings.theme.isDark ? Color(red: 0.11, green: 0.10, blue: 0.09) : Color(red: 0.99, green: 0.98, blue: 0.96))
                                    .padding(.horizontal, EchoSpace.sm)
                                    .padding(.vertical, 6)
                                    .background(settings.theme.detailColor, in: Capsule())
                                    .opacity(selectedBookIDs.isEmpty ? 0.42 : 1.0)
                            }
                            .buttonStyle(EchoGlassPressButtonStyle())
                            .disabled(selectedBookIDs.isEmpty)

                            Button(role: .destructive) {
                                showBatchDeleteConfirm = true
                            } label: {
                                Label(L10n.t("删除", "Delete"), systemImage: "trash")
                            }
                            .buttonStyle(EchoPillButtonStyle(theme: settings.theme, role: .destructive, size: .compact))
                            .disabled(selectedBookIDs.isEmpty)

                            Button(L10n.t("完成", "Done")) {
                                withAnimation(EchoMotion.snappy) {
                                    isSelectionMode = false
                                    selectedBookIDs.removeAll()
                                }
                            }
                            .buttonStyle(EchoPillButtonStyle(theme: settings.theme, role: .secondary, size: .compact))
                        }
                        .padding(.horizontal, EchoSpace.md)
                        .padding(.vertical, EchoSpace.xs + 2)
                        .echoLiquidGlassCapsule(tint: settings.theme.popupColor, isDark: settings.theme.isDark, prominent: true, shadowRadius: 16)
                        .padding(.horizontal, EchoSpace.md)
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                    }
                }
                .padding(.bottom, EchoSpace.md)
            }
            .navigationTitle(navigationTitleText)
            .toolbar {
                ToolbarItemGroup {
                    Menu {
                        Picker(L10n.t("界面配色", "Color Theme"), selection: $settings.theme) {
                            ForEach(ReaderTheme.allCases) { theme in
                                Label {
                                    Text(theme.displayName)
                                } icon: {
                                    Image(systemName: "circle.fill")
                                        .renderingMode(.original)
                                        .foregroundStyle(theme.accent)
                                }
                                .tag(theme)
                            }
                        }
                        .pickerStyle(.inline)
                    } label: {
                        Label(L10n.t("界面配色", "Color Theme"), systemImage: "paintpalette")
                    }
                    .help(L10n.t("切换书架与阅读配色", "Change library and reader colors"))

                    Menu {
                        ForEach(AppLanguage.allCases) { lang in
                            Button {
                                settings.appLanguage = lang
                                showStatus(L10n.t("已切换界面语言（菜单栏重开后完全同步）", "Language updated (relaunch for system menu bar)"))
                            } label: {
                                HStack {
                                    Text(lang.displayName)
                                    if settings.appLanguage == lang { Image(systemName: "checkmark") }
                                }
                            }
                        }
                    } label: {
                        Label(L10n.isEnglish ? "EN" : "中文", systemImage: "globe")
                    }
                    .help(L10n.t("切换界面语言", "Switch Language"))

                    Button {
                        showHelp = true
                    } label: {
                        Label(L10n.t("使用帮助", "Help"), systemImage: "questionmark.circle")
                    }
                    .help(L10n.t("使用帮助", "Help Guide"))

                    Menu {
                        Picker(L10n.t("排序方式", "Sort By"), selection: $sortOrder) {
                            ForEach(LibrarySort.allCases) { s in
                                Text(s.displayName).tag(s)
                            }
                        }
                    } label: {
                        Label(L10n.t("排序", "Sort"), systemImage: "arrow.up.arrow.down")
                    }

                    Menu {
                        #if os(macOS)
                        Button {
                            chooseCustomLibraryFolder()
                        } label: {
                            let labelText = BookStore.customLibraryDisplayName.map {
                                L10n.t("更换书库文件夹（当前：\($0)）…", "Change Library Folder (\($0))…")
                            } ?? L10n.t("指定本地书库文件夹…", "Choose Library Folder…")
                            Label(labelText, systemImage: "folder.badge.gearshape")
                        }
                        if BookStore.hasCustomLibraryFolder {
                            Button {
                                resetToDefaultLibraryFolder()
                            } label: {
                                Label(L10n.t("恢复默认书库目录", "Reset to Default Folder"), systemImage: "arrow.uturn.backward")
                            }
                        }
                        Button {
                            BookStore.syncLibraryManifestNow(context: modelContext)
                            NSWorkspace.shared.open(BookStore.libraryFolderURL())
                        } label: {
                            Label(L10n.t("在访达中打开书库文件夹", "Open Library Folder in Finder"), systemImage: "folder")
                        }
                        #endif
                        Button {
                            let added = BookStore.scanLibraryFolder(context: modelContext)
                            if added > 0 {
                                showStatus(L10n.t("扫描完成，新增 \(added) 本书籍", "Found \(added) new books"))
                            } else {
                                showStatus(L10n.t("扫描完成，书库已是最新", "Library is up to date"))
                            }
                        } label: {
                            Label(L10n.t("重新扫描书库文件夹", "Rescan Library Folder"), systemImage: "arrow.clockwise")
                        }
                        Divider()
                        Button {
                            do {
                                let data = try BookStore.createBackupData(context: modelContext)
                                backupDocument = BackupExportDocument(data: data)
                                showBackupExporter = true
                            } catch {
                                showStatus(L10n.t("生成备份失败：\(error.localizedDescription)", "Backup failed: \(error.localizedDescription)"))
                            }
                        } label: {
                            Label(L10n.t("打包导出 .zip 备份…", "Export .zip Backup…"), systemImage: "arrow.up.doc")
                        }
                        Button {
                            activeImporterMode = .backup
                            showFileImporter = true
                        } label: {
                            Label(L10n.t("从本地备份恢复…", "Restore From Backup…"), systemImage: "arrow.down.doc")
                        }
                        Divider()
                        Menu(L10n.t("界面语言 / Language", "Language / 界面语言")) {
                            ForEach(AppLanguage.allCases) { lang in
                                Button {
                                    settings.appLanguage = lang
                                } label: {
                                    HStack {
                                        Text(lang.displayName)
                                        if settings.appLanguage == lang { Image(systemName: "checkmark") }
                                    }
                                }
                            }
                        }
                        Button {
                            #if os(macOS)
                            updater.externalUpdateCheck?()
                            #else
                            Task {
                                await updater.checkForUpdates(manual: true)
                                if let msg = updater.lastCheckMessage {
                                    showStatus(msg)
                                }
                            }
                            #endif
                        } label: {
                            Label(L10n.t("检查更新 (v\(UpdateChecker.currentVersion))", "Check for Updates (v\(UpdateChecker.currentVersion))"), systemImage: "arrow.triangle.2.circlepath")
                        }
                    } label: {
                        Label(L10n.t("备份与设置", "Backup & More"), systemImage: "externaldrive")
                    }

                    Button {
                        activeImporterMode = .books
                        showFileImporter = true
                    } label: {
                        Label(L10n.t("导入书籍", "Import"), systemImage: "plus")
                    }
                    .accessibilityIdentifier("importBooksButton")
                }
            }
            .onAppear {
                updater.checkOnLaunchIfNeeded()
            }
        }
    }

    private var globalNotesView: some View {
        let booksByID = Dictionary(uniqueKeysWithValues: books.map { ($0.id, $0) })
        let q = notesSearchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let matched = allHighlights.filter { item in
            guard !q.isEmpty else { return true }
            let bookTitle = booksByID[item.bookID]?.title.lowercased() ?? ""
            return item.quote.lowercased().contains(q)
                || item.note.lowercased().contains(q)
                || item.chapterTitle.lowercased().contains(q)
                || bookTitle.contains(q)
        }

        return VStack(spacing: 0) {
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                TextField(L10n.t("搜索全部书的划线、批注与书名", "Search highlights, notes, or titles"), text: $notesSearchText)
                    .textFieldStyle(.plain)
                if !notesSearchText.isEmpty {
                    Button { notesSearchText = "" } label: {
                        Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .background(.secondary.opacity(0.1), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .padding([.horizontal, .top], 20)
            .padding(.bottom, 10)

            if matched.isEmpty {
                ContentUnavailableView(
                    L10n.t("暂无划线与批注", "No Highlights or Notes"),
                    systemImage: "highlighter",
                    description: Text(L10n.t("在阅读正文时选中文字，右键或点浮动条即可划线与写评论。", "Select text while reading to highlight or add notes."))
                )
            } else {
                List(matched) { item in
                    let ownerBook = booksByID[item.bookID]
                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            Circle()
                                .fill(HighlightColor.decode(item.color).color.swiftUIColor)
                                .frame(width: 10, height: 10)
                            Text(ownerBook?.title ?? L10n.t("已删除书籍", "Deleted Book"))
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(settings.theme.accent)
                            if !item.chapterTitle.isEmpty {
                                Text("· \(item.chapterTitle)")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                            }
                            Spacer()
                            if let ownerBook {
                                Button(L10n.t("跳转原文", "Jump to Passage")) {
                                    activeInitialChapter = item.chapterIndex
                                    activeBook = ownerBook
                                }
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
                                .background(.secondary.opacity(0.08), in: RoundedRectangle(cornerRadius: 8))
                        }
                    }
                    .padding(.vertical, 4)
                    .listRowBackground(settings.theme.backgroundColor)
                }
                .scrollContentBackground(.hidden)
            }
        }
    }

    private func backupDefaultFilename() -> String {
        let fmt = DateFormatter()
        fmt.dateFormat = "yyyyMMdd"
        return "\(L10n.t("阅声备份", "EchoRead-Backup"))-\(fmt.string(from: Date())).zip"
    }

    private var emptyStateView: some View {
        ContentUnavailableView {
            Label(L10n.t("书架空空，阅读待续", "Your Bookshelf Is Empty"), systemImage: "books.vertical")
        } description: {
            Text(L10n.t(
                "点击下方按钮或直接拖入本地电子书开始阅读。\n支持 EPUB、PDF、MOBI/AZW3、FB2、CBZ、TXT、Markdown、HTML、RTF、DOC/DOCX、ODT。",
                "Tap below or drag local e-books here to start reading.\nSupports EPUB, PDF, MOBI/AZW3, FB2, CBZ, TXT, Markdown, HTML, RTF, DOC/DOCX & ODT."
            ))
        } actions: {
            HStack(spacing: EchoSpace.sm) {
                Button {
                    activeImporterMode = .books
                    showFileImporter = true
                } label: {
                    Label(L10n.t("导入本地书籍", "Import Books"), systemImage: "square.and.arrow.down")
                }
                .buttonStyle(EchoPillButtonStyle(theme: settings.theme, role: .primary, size: .regular))
                .accessibilityIdentifier("importEmptyButton")

                #if os(macOS)
                Button {
                    chooseCustomLibraryFolder()
                } label: {
                    Label(L10n.t("指定已有电子书文件夹…", "Choose Book Folder…"), systemImage: "folder.badge.gearshape")
                }
                .buttonStyle(EchoPillButtonStyle(theme: settings.theme, role: .secondary, size: .regular))
                #endif
            }
        }
    }

    private func sidebarRow(title: String, icon: String, count: Int, active: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: EchoSpace.xs) {
                Label(title, systemImage: icon)
                    .foregroundStyle(active ? settings.theme.detailColor : settings.theme.textColor)
                    .fontWeight(active ? .semibold : .regular)
                Spacer()
                if count > 0 {
                    Text("\(count)")
                        .font(.caption2.weight(.medium).monospacedDigit())
                        .foregroundStyle(active ? settings.theme.detailColor : settings.theme.textColor.opacity(0.55))
                        .padding(.horizontal, 7)
                        .padding(.vertical, 2)
                        .background(
                            active ? settings.theme.detailColor.opacity(0.14) : settings.theme.textColor.opacity(0.07),
                            in: Capsule()
                        )
                }
            }
            .padding(.horizontal, EchoSpace.xs)
            .padding(.vertical, 5)
            .background(
                active ? settings.theme.selectedColor.opacity(settings.theme.isDark ? 0.9 : 0.75) : Color.clear,
                in: RoundedRectangle(cornerRadius: EchoRadius.sm, style: .continuous)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .listRowBackground(Color.clear)
    }

    private func confirmDeleteBook(_ book: BookRecord) {
        #if os(macOS)
        let alert = NSAlert()
        alert.messageText = L10n.t("确定移除《\(book.title)》吗？", "Remove \"\(book.title)\"?")
        alert.informativeText = L10n.t(
            "默认仅从阅声书架中移除，不删除你的本地原书文件；勾选下方选项可同时删除本地文件。",
            "By default, only the library entry is removed and your local book file is kept."
        )
        alert.alertStyle = .warning
        alert.showsSuppressionButton = true
        alert.suppressionButton?.title = L10n.t("同时删除本地原书文件", "Also delete local book file")
        alert.suppressionButton?.state = .off
        alert.addButton(withTitle: L10n.t("移除", "Remove"))
        alert.addButton(withTitle: L10n.t("取消", "Cancel"))
        if alert.runModal() == .alertFirstButtonReturn {
            let deleteFile = alert.suppressionButton?.state == .on
            BookStore.deleteBook(book, context: modelContext, deleteLocalFile: deleteFile)
            showStatus(deleteFile ? L10n.t("已移除书籍并删除本地文件", "Removed book and local file") : L10n.t("已从书架移除（保留本地原文件）", "Removed from library (file kept)"))
        }
        #else
        BookStore.deleteBook(book, context: modelContext)
        #endif
    }

    private func checkForPendingBackup() {
        guard detectedBackup == nil else { return }
        if let found = BookStore.detectPendingBackup(context: modelContext) {
            detectedBackup = found
        }
    }

    #if os(macOS)
    private func chooseCustomLibraryFolder() {
        let panel = NSOpenPanel()
        panel.title = L10n.t("选择本地电子书文件夹", "Choose Local Book Folder")
        panel.message = L10n.t("阅声会直接扫描并阅读该文件夹里的书籍，无需手动整理或拷贝原文件。", "EchoRead reads books directly in place without duplicating your files.")
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.canCreateDirectories = true
        guard panel.runModal() == .OK, let url = panel.url else { return }

        let oldBase = try? BookStore.baseDirectory()
        let isSameDir = oldBase?.resolvingSymlinksInPath().standardizedFileURL == url.resolvingSymlinksInPath().standardizedFileURL
        var shouldMigrate = false

        if !books.isEmpty, let oldBase, !isSameDir {
            let alert = NSAlert()
            alert.messageText = L10n.t("将原书库数据迁移到「\(url.lastPathComponent)」吗？", "Move existing library to \"\(url.lastPathComponent)\"?")
            alert.informativeText = L10n.t(
                "阅声会自动把原来的书籍、封面、笔记与阅读设置一并移动到新文件夹，同时扫描新目录里已有的电子书，你无需手动挑选文件。",
                "EchoRead will automatically move your books, covers, notes, and settings to the new folder and scan any existing books there."
            )
            alert.addButton(withTitle: L10n.t("迁移全部数据到新目录（推荐）", "Move Library Here (Recommended)"))
            alert.addButton(withTitle: L10n.t("仅切换目录（不迁移原文件）", "Switch Folder Only"))
            alert.addButton(withTitle: L10n.t("取消", "Cancel"))
            let resp = alert.runModal()
            if resp == .alertThirdButtonReturn { return }
            shouldMigrate = (resp == .alertFirstButtonReturn)
        }

        do {
            if shouldMigrate, let oldBase {
                BookStore.syncLibraryManifestNow(context: modelContext)
                _ = BookStore.migrateLibraryContents(from: oldBase, to: url)
            }
            try BookStore.setCustomLibraryFolder(url)
            if shouldMigrate {
                BookStore.syncLibraryManifestNow(context: modelContext)
            }
            checkForPendingBackup()
            let added = BookStore.scanLibraryFolder(context: modelContext)
            if shouldMigrate {
                showStatus(L10n.t(
                    "已迁移原书库到「\(url.lastPathComponent)」\(added > 0 ? "，并新增扫描 \(added) 本书" : "")",
                    "Migrated library to \"\(url.lastPathComponent)\""
                ))
            } else if added > 0 {
                showStatus(L10n.t("已关联「\(url.lastPathComponent)」，扫描上架 \(added) 本书籍", "Linked \"\(url.lastPathComponent)\" (\(added) books)"))
            } else {
                showStatus(L10n.t("已关联本地书库「\(url.lastPathComponent)」", "Linked library folder \"\(url.lastPathComponent)\""))
            }
        } catch {
            showStatus(L10n.t("关联文件夹失败：\(error.localizedDescription)", "Failed to link folder: \(error.localizedDescription)"))
        }
    }

    private func resetToDefaultLibraryFolder() {
        let oldBase = try? BookStore.baseDirectory()
        let defaultBase = try? BookStore.defaultDocumentsDirectoryURL()
        var shouldMigrate = false
        if !books.isEmpty, let oldBase, let defaultBase,
           oldBase.resolvingSymlinksInPath().standardizedFileURL != defaultBase.resolvingSymlinksInPath().standardizedFileURL {
            let alert = NSAlert()
            alert.messageText = L10n.t("恢复默认书库目录", "Reset to Default Library Folder")
            alert.informativeText = L10n.t("是否把当前书库里的书籍和笔记也一并迁回默认目录？", "Move your current books and notes back to the default folder?")
            alert.addButton(withTitle: L10n.t("仅切换回默认目录", "Switch Back Only"))
            alert.addButton(withTitle: L10n.t("迁回默认目录", "Move Data Back"))
            alert.addButton(withTitle: L10n.t("取消", "Cancel"))
            let resp = alert.runModal()
            if resp == .alertThirdButtonReturn { return }
            shouldMigrate = (resp == .alertSecondButtonReturn)
        }
        if shouldMigrate, let oldBase, let defaultBase {
            BookStore.syncLibraryManifestNow(context: modelContext)
            _ = BookStore.migrateLibraryContents(from: oldBase, to: defaultBase)
        }
        BookStore.clearCustomLibraryFolder()
        let added = BookStore.scanLibraryFolder(context: modelContext)
        showStatus(L10n.t(
            "已恢复默认书库目录\(added > 0 ? "（扫描到 \(added) 本书）" : "")",
            "Restored default library folder"
        ))
    }
    #endif

    private func importURLs(_ urls: [URL]) {
        var importedCount = 0
        var existingCount = 0
        var lastError: String?
        var lastBook: BookRecord?

        for url in urls {
            let ext = url.pathExtension.lowercased()
            if (ext == "zip" || ext == "json"),
               let backup = BookStore.inspectBackup(at: url) {
                detectedBackup = backup
                continue
            }
            do {
                let res = try BookStore.importFile(from: url, context: modelContext)
                if case .collection(let targetCol) = selectedFilter, res.record.collectionName != targetCol {
                    res.record.collectionName = targetCol
                    try? modelContext.save()
                }
                lastBook = res.record
                if res.alreadyExisted { existingCount += 1 } else { importedCount += 1 }
            } catch {
                lastError = error.localizedDescription
            }
        }

        if importedCount > 0 || (existingCount > 0 && { if case .collection = selectedFilter { return true }; return false }()) {
            BookStore.syncLibraryManifestNow(context: modelContext)
        }
        if detectedBackup != nil && importedCount == 0 && existingCount == 0 && lastError == nil {
            return
        }

        if let lastError, importedCount == 0 && existingCount == 0 {
            showStatus(L10n.t("导入失败：\(lastError)", "Import failed: \(lastError)"))
        } else if importedCount == 1 && existingCount == 0, let single = lastBook {
            showStatus(L10n.t("已导入《\(single.title)》", "Imported \"\(single.title)\""))
        } else {
            var parts: [String] = []
            if importedCount > 0 { parts.append(L10n.t("新增 \(importedCount) 本", "Added \(importedCount)")) }
            if existingCount > 0 { parts.append(L10n.t("已存在 \(existingCount) 本", "\(existingCount) already in library")) }
            showStatus(parts.joined(separator: L10n.t("，", ", ")))
        }
    }

    private func handleDrop(_ providers: [NSItemProvider]) -> Bool {
        var handled = false
        for provider in providers {
            if provider.canLoadObject(ofClass: URL.self) {
                handled = true
                _ = provider.loadObject(ofClass: URL.self) { url, _ in
                    guard let url else { return }
                    Task { @MainActor in
                        importURLs([url])
                    }
                }
            }
        }
        return handled
    }

    private func showStatus(_ message: String) {
        withAnimation(EchoMotion.toast) { statusBanner = message }
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.6) {
            withAnimation(EchoMotion.micro) {
                if statusBanner == message { statusBanner = nil }
            }
        }
    }

    // MARK: - Bookshelf Management Helpers

    @ViewBuilder
    private func bookContextMenu(for book: BookRecord) -> some View {
        Button { activeBook = book } label: { Label(L10n.t("打开阅读", "Open"), systemImage: "book.pages") }

        Button {
            EchoHaptics.light()
            book.isPinned.toggle()
            try? modelContext.save()
            BookStore.syncLibraryManifestNow(context: modelContext)
            showStatus(book.isPinned ? L10n.t("已置顶《\(book.title)》", "Pinned \"\(book.title)\"") : L10n.t("已取消置顶", "Unpinned"))
        } label: {
            Label(
                book.isPinned ? L10n.t("取消置顶", "Unpin") : L10n.t("置顶书籍", "Pin to Top"),
                systemImage: book.isPinned ? "pin.slash" : "pin"
            )
        }

        Button {
            editBookTitle = book.title
            editBookAuthor = book.author
            editingBook = book
        } label: {
            Label(L10n.t("编辑书名 / 作者 / 换封面…", "Edit Info & Cover…"), systemImage: "pencil")
        }

        Menu(L10n.t("移入分组", "Move to Collection")) {
            Button(L10n.t("未分组", "Ungrouped")) {
                book.collectionName = ""
                try? modelContext.save()
                BookStore.syncLibraryManifestNow(context: modelContext)
            }
            ForEach(collections) { col in
                Button {
                    book.collectionName = col.name
                    try? modelContext.save()
                    BookStore.syncLibraryManifestNow(context: modelContext)
                    showStatus(L10n.t("已移入「\(col.name)」", "Moved to \"\(col.name)\""))
                } label: {
                    HStack {
                        Text(col.name)
                        if book.collectionName == col.name { Image(systemName: "checkmark") }
                    }
                }
            }
        }

        if !book.collectionName.isEmpty && book.collectionName != "默认分组" {
            Button {
                let prev = book.collectionName
                book.collectionName = ""
                try? modelContext.save()
                BookStore.syncLibraryManifestNow(context: modelContext)
                showStatus(L10n.t("已从「\(prev)」移出", "Removed from \"\(prev)\""))
            } label: {
                Label(L10n.t("移出当前分组", "Remove from Collection"), systemImage: "folder.badge.minus")
            }
        }

        #if os(macOS)
        if let fileURL = BookStore.fileURL(for: book.relativeFilePath),
           FileManager.default.fileExists(atPath: fileURL.path) {
            Button {
                NSWorkspace.shared.activateFileViewerSelecting([fileURL])
            } label: {
                Label(L10n.t("在访达中显示原文件", "Reveal in Finder"), systemImage: "folder")
            }
        }
        #endif

        Divider()
        Button(role: .destructive) {
            confirmDeleteBook(book)
        } label: {
            Label(L10n.t("删除书籍", "Delete"), systemImage: "trash")
        }
    }

    private func toggleSelection(_ id: UUID) {
        if selectedBookIDs.contains(id) {
            selectedBookIDs.remove(id)
        } else {
            selectedBookIDs.insert(id)
        }
    }

    private func batchMoveSelectedBooks(to collectionName: String) {
        let targets = books.filter { selectedBookIDs.contains($0.id) }
        guard !targets.isEmpty else { return }
        for b in targets {
            b.collectionName = collectionName
        }
        try? modelContext.save()
        BookStore.syncLibraryManifestNow(context: modelContext)
        let label = collectionName.isEmpty ? L10n.t("未分组", "Ungrouped") : collectionName
        showStatus(L10n.t("已将 \(targets.count) 本书移入「\(label)」", "Moved \(targets.count) books to \"\(label)\""))
        selectedBookIDs.removeAll()
        isSelectionMode = false
    }

    private func performBatchDelete(deleteLocalFiles: Bool) {
        let targets = books.filter { selectedBookIDs.contains($0.id) }
        guard !targets.isEmpty else { return }
        for b in targets {
            BookStore.deleteBook(b, context: modelContext, deleteLocalFile: deleteLocalFiles)
        }
        BookStore.syncLibraryManifestNow(context: modelContext)
        showStatus(L10n.t("已删除 \(targets.count) 本书籍", "Deleted \(targets.count) books"))
        selectedBookIDs.removeAll()
        isSelectionMode = false
    }

    private func moveDraggedBooks(_ idStrings: [String], toCollection collectionName: String) -> Bool {
        var moved = 0
        for raw in idStrings {
            guard let uuid = UUID(uuidString: raw),
                  let book = books.first(where: { $0.id == uuid }) else { continue }
            if book.collectionName != collectionName {
                book.collectionName = collectionName
                moved += 1
            }
        }
        if moved > 0 {
            try? modelContext.save()
            BookStore.syncLibraryManifestNow(context: modelContext)
            let label = collectionName.isEmpty ? L10n.t("未分组", "Ungrouped") : collectionName
            showStatus(L10n.t("已将 \(moved) 本书拖入「\(label)」", "Moved \(moved) book(s) to \"\(label)\""))
            return true
        }
        return false
    }
}

// MARK: - Book Card

private struct BookCardView: View {
    let book: BookRecord
    let accent: Color
    var isSelectionMode: Bool = false
    var isSelected: Bool = false
    var refreshToken: UUID = UUID()

    private var coverImage: Image? {
        _ = refreshToken
        guard let rel = book.coverRelativePath,
              let url = BookStore.fileURL(for: rel),
              let data = try? Data(contentsOf: url) else { return nil }
        #if os(macOS)
        guard let nsImage = NSImage(data: data) else { return nil }
        return Image(nsImage: nsImage)
        #else
        guard let uiImage = UIImage(data: data) else { return nil }
        return Image(uiImage: uiImage)
        #endif
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            ZStack(alignment: .topTrailing) {
                if let coverImage {
                    Color.clear
                        .frame(height: 210)
                        .overlay {
                            coverImage
                                .resizable()
                                .scaledToFill()
                        }
                        .clipped()
                } else {
                    placeholderCover
                }

                HStack(spacing: 4) {
                    if book.isPinned {
                        Image(systemName: "pin.fill")
                            .font(.system(size: 10, weight: .bold))
                            .padding(5)
                            .background(accent, in: Circle())
                            .foregroundStyle(.white)
                    }
                    Text(book.format.uppercased())
                        .font(.caption2.weight(.bold))
                        .padding(.horizontal, 7)
                        .padding(.vertical, 3)
                        .background(.black.opacity(0.6), in: Capsule())
                        .foregroundStyle(.white)
                }
                .padding(8)

                if isSelectionMode {
                    VStack {
                        HStack {
                            Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                                .font(.system(size: 20, weight: .semibold))
                                .foregroundStyle(isSelected ? accent : .white)
                                .shadow(color: .black.opacity(0.4), radius: 2)
                                .padding(8)
                            Spacer()
                        }
                        Spacer()
                    }
                }
            }
            .frame(maxWidth: .infinity)
            .frame(height: 212)
            .clipShape(RoundedRectangle(cornerRadius: EchoRadius.md, style: .continuous))
            .overlay(alignment: .leading) {
                // 书脊微光细节
                LinearGradient(
                    colors: [Color.white.opacity(0.24), Color.clear],
                    startPoint: .leading,
                    endPoint: .trailing
                )
                .frame(width: 4)
                .clipShape(RoundedRectangle(cornerRadius: EchoRadius.md, style: .continuous))
            }
            .overlay(
                RoundedRectangle(cornerRadius: EchoRadius.md, style: .continuous)
                    .strokeBorder(isSelected ? accent : Color.black.opacity(0.08), lineWidth: isSelected ? 2.5 : 0.75)
            )
            .shadow(color: .black.opacity(0.14), radius: 8, y: 4)

            Text(book.title)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.primary)
                .lineLimit(2)
                .frame(height: 36, alignment: .topLeading)

            HStack {
                Text(book.author.isEmpty ? L10n.t("本地书籍", "Local Book") : book.author)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                Spacer()
                if book.readingSeconds >= 60 {
                    Text(L10n.t("读 \(book.readingSeconds / 60) 分", "\(book.readingSeconds / 60)m"))
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
                Text(book.progressFraction > 0 ? "\(Int((book.progressFraction * 100).rounded()))%" : L10n.t("未读", "New"))
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(book.progressFraction > 0 ? accent : .secondary)
            }

            ProgressView(value: book.progressFraction)
                .tint(accent)
        }
        .contentShape(Rectangle())
    }

    private var placeholderCover: some View {
        let palette: [(Color, Color)] = [
            (Color(hex: "3984ED"), Color(hex: "1E4E8C")),
            (Color(hex: "2F7D6D"), Color(hex: "1B4D43")),
            (Color(hex: "8A5A44"), Color(hex: "4F3224")),
            (Color(hex: "5B5EA6"), Color(hex: "323466")),
            (Color(hex: "B56576"), Color(hex: "6D3B47"))
        ]
        let idx = abs(book.title.hashValue) % palette.count
        let colors = palette[idx]
        return ZStack(alignment: .bottomLeading) {
            LinearGradient(colors: [colors.0, colors.1], startPoint: .topLeading, endPoint: .bottomTrailing)
            VStack(alignment: .leading, spacing: 6) {
                Spacer()
                Text(book.title)
                    .font(.headline.weight(.bold))
                    .foregroundStyle(.white)
                    .lineLimit(4)
                if !book.author.isEmpty {
                    Text(book.author)
                        .font(.caption)
                        .foregroundStyle(.white.opacity(0.8))
                        .lineLimit(1)
                }
            }
            .padding(14)
        }
    }
}

// MARK: - Book List Row (列表视图)

private struct BookListRowView: View {
    let book: BookRecord
    let accent: Color
    var isSelectionMode: Bool = false
    var isSelected: Bool = false
    var refreshToken: UUID = UUID()

    private var coverImage: Image? {
        _ = refreshToken
        guard let rel = book.coverRelativePath,
              let url = BookStore.fileURL(for: rel),
              let data = try? Data(contentsOf: url) else { return nil }
        #if os(macOS)
        guard let nsImage = NSImage(data: data) else { return nil }
        return Image(nsImage: nsImage)
        #else
        guard let uiImage = UIImage(data: data) else { return nil }
        return Image(uiImage: uiImage)
        #endif
    }

    var body: some View {
        HStack(spacing: 12) {
            if isSelectionMode {
                Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundStyle(isSelected ? accent : .secondary)
            }

            Group {
                if let coverImage {
                    Color.clear
                        .frame(width: 48, height: 66)
                        .overlay { coverImage.resizable().scaledToFill() }
                        .clipped()
                } else {
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(accent.opacity(0.22))
                        .frame(width: 48, height: 66)
                        .overlay {
                            Text(book.format.uppercased())
                                .font(.caption2.weight(.bold))
                                .foregroundStyle(accent)
                        }
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))

            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    if book.isPinned {
                        Image(systemName: "pin.fill")
                            .font(.caption2)
                            .foregroundStyle(accent)
                    }
                    Text(book.title)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                    Spacer()
                    Text(book.format.uppercased())
                        .font(.caption2.weight(.semibold))
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(.secondary.opacity(0.16), in: Capsule())
                        .foregroundStyle(.secondary)
                }

                HStack(spacing: 8) {
                    Text(book.author.isEmpty ? L10n.t("本地书籍", "Local Book") : book.author)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                    if !book.collectionName.isEmpty && book.collectionName != "默认分组" {
                        Text("· \(book.collectionName)")
                            .font(.caption)
                            .foregroundStyle(accent)
                            .lineLimit(1)
                    }
                    Spacer()
                    if book.readingSeconds >= 60 {
                        Text(L10n.t("读 \(book.readingSeconds / 60) 分", "\(book.readingSeconds / 60)m"))
                            .font(.caption2.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                    Text(book.progressFraction > 0 ? "\(Int((book.progressFraction * 100).rounded()))%" : L10n.t("未读", "New"))
                        .font(.caption2.weight(.medium).monospacedDigit())
                        .foregroundStyle(book.progressFraction > 0 ? accent : .secondary)
                }

                ProgressView(value: book.progressFraction)
                    .tint(accent)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .background(.secondary.opacity(isSelected ? 0.16 : 0.08), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .stroke(isSelected ? accent : Color.clear, lineWidth: 1.5)
        )
        .contentShape(Rectangle())
    }
}

// MARK: - M0 Technical Probe (Preserved for Verification & UITests)

struct ProbeView: View {
    @Environment(\.dismiss) private var dismiss
    @StateObject private var speech = SpeechProbe()
    @State private var importing = false
    @State private var epub: EPUBPublication?
    @State private var pdf: PDFDocument?
    @State private var chapter = 0
    @State private var message = "验证文件仅临时打开，不会加入书库。"
    @State private var text = "建筑是人类感知世界的媒介。光线、材料与尺度，共同塑造空间的性格。"
    @State private var query = "建筑"
    @State private var busy = false
    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    Text("M0 技术验证").font(.title2.bold()).accessibilityIdentifier("probeTitle")
                    Button("打开 EPUB / PDF") { importing = true }.disabled(busy)
                    HStack {
                        Button("EPUB 示例") { openSample("epub") }.accessibilityIdentifier("sampleEPUB")
                        Button("PDF 示例") { openSample("pdf") }.accessibilityIdentifier("samplePDF")
                    }
                    if busy { ProgressView() }
                    Text(message).font(.caption).textSelection(.enabled).accessibilityIdentifier("documentStatus")
                    if let epub {
                        Picker("章节", selection: $chapter) { ForEach(epub.chapters.indices, id: \.self) { Text(epub.chapters[$0].title).tag($0) } }
                        EPUBView(url: epub.root.appendingPathComponent(epub.chapters[chapter].resource), root: epub.root).frame(height: 300)
                    }
                    if let pdf { PDFReaderView(document: pdf).frame(height: 300) }
                    Divider()
                    Text("语音与 UTF-16 回调").font(.headline)
                    TextEditor(text: $text).accessibilityIdentifier("speechText").frame(height: 100).border(.secondary.opacity(0.3))
                    HStack {
                        Button("朗读") { speech.play(text) }
                        Button(speech.state == .paused ? "继续" : "暂停") { speech.state == .paused ? speech.resume() : speech.pause() }
                        Button("停止") { speech.stop() }
                    }
                    Text("状态：\(speech.state.rawValue)；范围：\(speech.spokenRange.map { String(describing: $0) } ?? "—")").font(.caption)
                    Divider()
                    Text("SQLite FTS5 + 中文分词").font(.headline)
                    TextField("搜索上方文本", text: $query).textFieldStyle(.roundedBorder)
                    Button("验证全文搜索") {
                        do { let index = try SearchIndex(); try index.insert(text); let hits = try index.search(query); message = "检索命中 \(hits.count) 条：" + hits.joined(separator: "\n") }
                        catch { message = "搜索失败：\(error)" }
                    }
                }.padding()
            }.toolbar { Button("完成") { dismiss() } }
        }
        #if os(macOS)
        .frame(minWidth: 620, minHeight: 660)
        #endif
        .fileImporter(isPresented: $importing, allowedContentTypes: [.pdf, UTType(filenameExtension: "epub") ?? .data]) { result in
            switch result { case .success(let url): open(url); case .failure(let error): message = error.localizedDescription }
        }.onDisappear { speech.stop(); cleanup() }
    }
    private func openSample(_ ext: String) {
        guard let url = Bundle.module.url(forResource: "sample", withExtension: ext, subdirectory: "Samples") else {
            message = "示例资源缺失，请重新下载应用。"; return
        }
        open(url)
    }
    private func cleanup() { if let epub { try? FileManager.default.removeItem(at: epub.root) }; epub = nil }
    private func open(_ url: URL) {
        cleanup(); pdf = nil; chapter = 0
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        do {
            if url.pathExtension.lowercased() == "pdf" {
                guard let document = PDFDocument(data: try Data(contentsOf: url)), !document.isLocked else { throw EPUBError.unsupported }
                pdf = document; text = document.page(at: 0)?.string ?? ""; message = "PDF：\(document.pageCount) 页；已提取首页文字。扫描件 OCR 不属于 M0。"
            } else {
                let root = FileManager.default.temporaryDirectory.appendingPathComponent("EchoRead-" + UUID().uuidString)
                epub = try EPUBProbe.open(url, into: root)
                let book = epub!
                let who = book.creator.isEmpty ? "" : " · \(book.creator)"
                message = "EPUB：\(book.title)\(who)，\(book.chapters.count) 个 spine 文档，目录来源：\(book.navigationSource.label)。临时打开，未写入书库。"
            }
        } catch { message = "打开失败：\(error)" }
    }
}

private struct BookCoverThumbnailSmall: View {
    let book: BookRecord
    var refreshToken: UUID = UUID()

    private var coverImage: Image? {
        _ = refreshToken
        guard let rel = book.coverRelativePath,
              let url = BookStore.fileURL(for: rel),
              let data = try? Data(contentsOf: url) else { return nil }
        #if os(macOS)
        guard let nsImage = NSImage(data: data) else { return nil }
        return Image(nsImage: nsImage)
        #else
        guard let uiImage = UIImage(data: data) else { return nil }
        return Image(uiImage: uiImage)
        #endif
    }

    var body: some View {
        if let coverImage {
            coverImage
                .resizable()
                .scaledToFill()
        } else {
            ZStack(alignment: .bottomLeading) {
                LinearGradient(
                    colors: [Color(hex: "3984ED"), Color(hex: "1E4E8C")],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
                Text(book.title)
                    .font(.system(size: 9, weight: .bold))
                    .foregroundStyle(.white)
                    .lineLimit(3)
                    .padding(5)
            }
        }
    }
}
