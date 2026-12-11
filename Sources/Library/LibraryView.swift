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
    case collection(String)
}

private enum LibrarySort: String, CaseIterable, Identifiable {
    case recent = "最近阅读"
    case added = "最近添加"
    case title = "书名排序"
    var id: String { rawValue }
}

public struct LibraryView: View {
    @Environment(\.modelContext) private var modelContext
    @Query(sort: \BookRecord.addedAt, order: .reverse) private var books: [BookRecord]
    @Query(sort: \CollectionRecord.createdAt, order: .forward) private var collections: [CollectionRecord]

    @State private var selectedFilter: LibraryFilter = .all
    @State private var sortOrder: LibrarySort = .recent
    @State private var searchText = ""
    @State private var activeBook: BookRecord?
    @State private var showImporter = false
    @State private var showProbe = false
    @State private var showNewCollection = false
    @State private var newCollectionName = ""
    @State private var statusBanner: String?
    @State private var preferredCompactColumn: NavigationSplitViewColumn = .detail

    public init() {}

    private var filteredBooks: [BookRecord] {
        var list = books
        switch selectedFilter {
        case .all:
            break
        case .recent:
            list = list.filter { $0.lastOpenedAt != nil }
        case .collection(let name):
            list = list.filter { $0.collectionName == name }
        }
        let q = searchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if !q.isEmpty {
            list = list.filter {
                $0.title.lowercased().contains(q) || $0.author.lowercased().contains(q)
            }
        }
        switch sortOrder {
        case .recent:
            return list.sorted { ($0.lastOpenedAt ?? $0.addedAt) > ($1.lastOpenedAt ?? $1.addedAt) }
        case .added:
            return list.sorted { $0.addedAt > $1.addedAt }
        case .title:
            return list.sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
        }
    }

    private var navigationTitleText: String {
        switch selectedFilter {
        case .all: return "书架"
        case .recent: return "最近阅读"
        case .collection(let name): return name
        }
    }

    public var body: some View {
        Group {
            if let book = activeBook {
                BookReaderView(book: book) {
                    activeBook = nil
                }
            } else {
                bookshelfSplitView
            }
        }
        .tint(.echoBlue)
        .sheet(isPresented: $showProbe) { ProbeView() }
        .fileImporter(
            isPresented: $showImporter,
            allowedContentTypes: [.pdf, UTType(filenameExtension: "epub") ?? .data],
            allowsMultipleSelection: true
        ) { result in
            switch result {
            case .success(let urls):
                importURLs(urls)
            case .failure(let error):
                showStatus("导入失败：\(error.localizedDescription)")
            }
        }
        .alert("新建分组", isPresented: $showNewCollection) {
            TextField("分组名称", text: $newCollectionName)
            Button("取消", role: .cancel) { newCollectionName = "" }
            Button("创建") {
                let name = newCollectionName.trimmingCharacters(in: .whitespacesAndNewlines)
                if !name.isEmpty, !collections.contains(where: { $0.name == name }) {
                    modelContext.insert(CollectionRecord(name: name))
                    try? modelContext.save()
                }
                newCollectionName = ""
            }
        }
    }

    private var bookshelfSplitView: some View {
        NavigationSplitView(preferredCompactColumn: $preferredCompactColumn) {
            List {
                Section("书库") {
                    sidebarRow(title: "全部书籍", icon: "books.vertical", count: books.count, active: selectedFilter == .all) {
                        selectedFilter = .all
                        preferredCompactColumn = .detail
                    }
                    sidebarRow(title: "最近阅读", icon: "clock", count: books.filter { $0.lastOpenedAt != nil }.count, active: selectedFilter == .recent) {
                        selectedFilter = .recent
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
                            preferredCompactColumn = .detail
                        }
                        .contextMenu {
                            Button("删除分组", role: .destructive) {
                                for b in books where b.collectionName == col.name {
                                    b.collectionName = ""
                                }
                                if selectedFilter == .collection(col.name) { selectedFilter = .all }
                                modelContext.delete(col)
                                try? modelContext.save()
                            }
                        }
                    }
                    Button {
                        showNewCollection = true
                    } label: {
                        Label("新建分组", systemImage: "folder.badge.plus")
                            .foregroundStyle(Color.echoBlue)
                    }
                    .buttonStyle(.plain)
                } header: {
                    Text("我的分组")
                }

                Section("工具") {
                    Button { showProbe = true } label: {
                        Label("技术验证", systemImage: "wrench.and.screwdriver")
                    }
                    .accessibilityIdentifier("openProbeSidebar")
                }
            }
            .navigationTitle("阅声")
        } detail: {
            ZStack(alignment: .bottom) {
                Group {
                    if filteredBooks.isEmpty {
                        emptyStateView
                    } else {
                        ScrollView {
                            VStack(spacing: 16) {
                                HStack(spacing: 8) {
                                    Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                                    TextField("搜索书名或作者", text: $searchText)
                                        .textFieldStyle(.plain)
                                    if !searchText.isEmpty {
                                        Button { searchText = "" } label: {
                                            Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
                                        }
                                        .buttonStyle(.plain)
                                    }
                                }
                                .padding(.horizontal, 12)
                                .padding(.vertical, 8)
                                .background(.secondary.opacity(0.1), in: RoundedRectangle(cornerRadius: 10, style: .continuous))

                                LazyVGrid(columns: [GridItem(.adaptive(minimum: 150, maximum: 190), spacing: 24)], spacing: 26) {
                                    ForEach(filteredBooks) { book in
                                        BookCardView(book: book)
                                            .onTapGesture { activeBook = book }
                                            .contextMenu {
                                                Button { activeBook = book } label: { Label("打开阅读", systemImage: "book.pages") }
                                                Menu("移入分组") {
                                                    Button("未分组") {
                                                        book.collectionName = ""
                                                        try? modelContext.save()
                                                    }
                                                    ForEach(collections) { col in
                                                        Button(col.name) {
                                                            book.collectionName = col.name
                                                            try? modelContext.save()
                                                        }
                                                    }
                                                }
                                                Divider()
                                                Button(role: .destructive) {
                                                    BookStore.deleteBook(book, context: modelContext)
                                                } label: {
                                                    Label("删除书籍", systemImage: "trash")
                                                }
                                            }
                                    }
                                }
                            }
                            .padding(24)
                        }
                    }
                }
                .onDrop(of: [.fileURL], isTargeted: nil) { providers in
                    handleDrop(providers)
                }

                if let banner = statusBanner {
                    Text(banner)
                        .font(.caption.weight(.medium))
                        .padding(.horizontal, 16)
                        .padding(.vertical, 9)
                        .background(.regularMaterial, in: Capsule())
                        .shadow(radius: 6)
                        .padding(.bottom, 16)
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                }
            }
            .navigationTitle(navigationTitleText)
            .toolbar {
                ToolbarItemGroup {
                    Menu {
                        Picker("排序方式", selection: $sortOrder) {
                            ForEach(LibrarySort.allCases) { s in
                                Text(s.rawValue).tag(s)
                            }
                        }
                    } label: {
                        Label("排序", systemImage: "arrow.up.arrow.down")
                    }

                    Button {
                        showImporter = true
                    } label: {
                        Label("导入书籍", systemImage: "plus")
                    }
                    .accessibilityIdentifier("importBooksButton")
                }
            }
        }
    }

    private var emptyStateView: some View {
        ContentUnavailableView {
            Label("书架空空，阅读待续", systemImage: "books.vertical")
        } description: {
            Text("点击下方按钮或直接拖入本地 EPUB / PDF 文件开始阅读。\n支持目录、主题排版、划线笔记、全文搜索与连续听书。")
        } actions: {
            HStack(spacing: 12) {
                Button {
                    showImporter = true
                } label: {
                    Label("导入 EPUB / PDF", systemImage: "square.and.arrow.down")
                }
                .buttonStyle(.borderedProminent)
                .tint(.echoBlue)
                .accessibilityIdentifier("importEmptyButton")

                Button("打开技术验证") {
                    showProbe = true
                }
                .buttonStyle(.bordered)
                .accessibilityIdentifier("openProbe")
            }
        }
    }

    private func sidebarRow(title: String, icon: String, count: Int, active: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack {
                Label(title, systemImage: icon)
                    .foregroundStyle(active ? Color.echoBlue : .primary)
                    .fontWeight(active ? .semibold : .regular)
                Spacer()
                if count > 0 {
                    Text("\(count)")
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
            }
        }
        .buttonStyle(.plain)
    }

    private func importURLs(_ urls: [URL]) {
        var importedCount = 0
        var existingCount = 0
        var lastError: String?
        var lastBook: BookRecord?

        for url in urls {
            do {
                let res = try BookStore.importFile(from: url, context: modelContext)
                lastBook = res.record
                if res.alreadyExisted { existingCount += 1 } else { importedCount += 1 }
            } catch {
                lastError = error.localizedDescription
            }
        }

        if let lastError, importedCount == 0 && existingCount == 0 {
            showStatus("导入失败：\(lastError)")
        } else if importedCount == 1 && existingCount == 0, let single = lastBook {
            showStatus("已导入《\(single.title)》")
        } else {
            var parts: [String] = []
            if importedCount > 0 { parts.append("新增 \(importedCount) 本") }
            if existingCount > 0 { parts.append("已存在 \(existingCount) 本") }
            showStatus(parts.joined(separator: "，"))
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
        withAnimation { statusBanner = message }
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.6) {
            withAnimation {
                if statusBanner == message { statusBanner = nil }
            }
        }
    }
}

// MARK: - Book Card

private struct BookCardView: View {
    let book: BookRecord

    private var coverImage: Image? {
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
                    coverImage
                        .resizable()
                        .scaledToFill()
                        .frame(height: 210)
                        .clipped()
                } else {
                    placeholderCover
                }

                Text(book.format.uppercased())
                    .font(.caption2.weight(.bold))
                    .padding(.horizontal, 7)
                    .padding(.vertical, 3)
                    .background(.black.opacity(0.6), in: Capsule())
                    .foregroundStyle(.white)
                    .padding(8)
            }
            .frame(maxWidth: .infinity)
            .frame(height: 210)
            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            .shadow(color: .black.opacity(0.14), radius: 6, y: 3)

            Text(book.title)
                .font(.subheadline.weight(.semibold))
                .lineLimit(2)
                .frame(height: 36, alignment: .topLeading)

            HStack {
                Text(book.author.isEmpty ? "本地书籍" : book.author)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                Spacer()
                Text(book.progressFraction > 0 ? "\(Int((book.progressFraction * 100).rounded()))%" : "未读")
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(book.progressFraction > 0 ? Color.echoBlue : .secondary)
            }

            ProgressView(value: book.progressFraction)
                .tint(.echoBlue)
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
