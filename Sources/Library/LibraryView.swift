import EchoReadCore
import SwiftUI
import SwiftData
import UniformTypeIdentifiers
import PDFKit
public struct LibraryView: View {
    @Query(sort: \BookRecord.addedAt, order: .reverse) private var books: [BookRecord]
    @State private var showProbe = false
    @State private var preferredCompactColumn: NavigationSplitViewColumn = .detail
    public init() {}
    public var body: some View {
        NavigationSplitView(preferredCompactColumn: $preferredCompactColumn) {
            List {
                Button { preferredCompactColumn = .detail } label: { Label("全部书籍", systemImage: "books.vertical") }
                Button { showProbe = true } label: { Label("技术验证", systemImage: "wrench.and.screwdriver") }.accessibilityIdentifier("openProbeSidebar")
                Text("本地书库 · M0").foregroundStyle(.secondary)
            }.navigationTitle("阅声")
        } detail: {
            Group {
                if books.isEmpty {
                    ContentUnavailableView { Label("书架空空，阅读待续", systemImage: "books.vertical") } description: {
                        Text("EPUB 与 PDF 导入将在 M1 开放。\n当前可打开本地文件进行技术验证。")
                    } actions: { Button("打开技术验证", action: { showProbe = true }).accessibilityIdentifier("openProbe") }
                } else {
                    ScrollView { LazyVGrid(columns: [GridItem(.adaptive(minimum: 130))], spacing: 24) {
                        ForEach(books) { book in VStack { Image(systemName: "book.closed").font(.system(size: 60)); Text(book.title) } }
                    }.padding() }
                }
            }.navigationTitle("书架").toolbar { Button("技术验证", systemImage: "wrench.and.screwdriver") { showProbe = true } }
        }.tint(Color(red: 57/255, green: 132/255, blue: 237/255))
        .sheet(isPresented: $showProbe) { ProbeView() }
    }
}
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
