import XCTest
import PDFKit
@testable import EchoReadCore
final class CoreTests: XCTestCase {
    func testEPUBSpineAndTitle() throws {
        let file = Bundle.module.url(forResource: "sample", withExtension: "epub", subdirectory: "Fixtures")!
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let book = try EPUBProbe.open(file, into: root)
        XCTAssertEqual(book.title, "空间与感知")
        XCTAssertEqual(book.creator, "")
        XCTAssertEqual(book.navigationSource, .spine)
        XCTAssertEqual(book.chapters.map(\.title), ["第 1 节"])
        XCTAssertEqual(book.chapters.map(\.resource), ["OEBPS/chapter.xhtml"])
    }
    func testNavigationDocumentPrefersNavOverNCX() throws {
        let file = Bundle.module.url(forResource: "nav", withExtension: "epub", subdirectory: "Fixtures")!
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let book = try EPUBProbe.open(file, into: root)
        XCTAssertEqual(book.title, "光的尺度")
        XCTAssertEqual(book.creator, "阅声样本")
        XCTAssertEqual(book.navigationSource, .nav)
        XCTAssertEqual(book.chapters.map(\.title), ["第一章 光线", "第二章 材料"])
        XCTAssertEqual(book.chapters.map(\.resource), ["OEBPS/Text/one.xhtml", "OEBPS/Text/two.xhtml"])
        XCTAssertEqual(book.chapters.map(\.depth), [0, 0])
    }
    func testNCXSuppliesNestedTitles() throws {
        let file = Bundle.module.url(forResource: "ncx", withExtension: "epub", subdirectory: "Fixtures")!
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let book = try EPUBProbe.open(file, into: root)
        XCTAssertEqual(book.navigationSource, .ncx)
        XCTAssertEqual(book.chapters.map(\.title), ["序言", "正文", "注释"])
        XCTAssertEqual(book.chapters.map(\.depth), [0, 0, 1])
        XCTAssertEqual(book.chapters.map(\.resource), ["OEBPS/Text/intro.html", "OEBPS/Text/body.html", "OEBPS/Text/notes.html"])
    }
    func testContentEncryptionRejected() throws {
        let file = Bundle.module.url(forResource: "encrypted", withExtension: "epub", subdirectory: "Fixtures")!
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        XCTAssertThrowsError(try EPUBProbe.open(file, into: root)) { XCTAssertEqual($0 as? EPUBError, .encrypted) }
        XCTAssertFalse(FileManager.default.fileExists(atPath: root.path))
    }
    func testFontObfuscationStillOpens() throws {
        let file = Bundle.module.url(forResource: "fontenc", withExtension: "epub", subdirectory: "Fixtures")!
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let book = try EPUBProbe.open(file, into: root)
        XCTAssertEqual(book.title, "字体混淆")
        XCTAssertEqual(book.chapters.count, 1)
        XCTAssertTrue(FileManager.default.fileExists(atPath: root.appendingPathComponent(book.chapters[0].resource).path))
    }
    func testNavigationEscapeRejected() throws {
        let file = Bundle.module.url(forResource: "badnav", withExtension: "epub", subdirectory: "Fixtures")!
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        XCTAssertThrowsError(try EPUBProbe.open(file, into: root)) { XCTAssertEqual($0 as? EPUBError, .unsafePath) }
        XCTAssertFalse(FileManager.default.fileExists(atPath: root.path))
    }
    func testMaliciousArchiveRejected() throws {
        let file = Bundle.module.url(forResource: "unsafe", withExtension: "epub", subdirectory: "Fixtures")!
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        XCTAssertThrowsError(try EPUBProbe.open(file, into: root))
        XCTAssertFalse(FileManager.default.fileExists(atPath: root.path))
    }
    func testExistingDestinationIsNeverDeleted() throws {
        let file = Bundle.module.url(forResource: "sample", withExtension: "epub", subdirectory: "Fixtures")!
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: root) }
        let sentinel = root.appendingPathComponent("keep.txt")
        try Data("preserve".utf8).write(to: sentinel)
        XCTAssertThrowsError(try EPUBProbe.open(file, into: root))
        XCTAssertEqual(try String(contentsOf: sentinel), "preserve")
    }
    func testEncodedResourceMatchesLiteralZIPName() throws {
        let file = Bundle.module.url(forResource: "encoded", withExtension: "epub", subdirectory: "Fixtures")!
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let book = try EPUBProbe.open(file, into: root)
        XCTAssertEqual(book.chapters.first?.resource, "OEBPS/100% package/Text/100% space.xhtml")
        XCTAssertTrue(FileManager.default.fileExists(atPath: root.appendingPathComponent(book.chapters[0].resource).path))
    }
    func testMalformedPackageCleansOwnedDirectory() throws {
        let file = Bundle.module.url(forResource: "malformed", withExtension: "epub", subdirectory: "Fixtures")!
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        XCTAssertThrowsError(try EPUBProbe.open(file, into: root))
        XCTAssertFalse(FileManager.default.fileExists(atPath: root.path))
    }
    func testPDFExtraction() throws {
        let file = Bundle.module.url(forResource: "sample", withExtension: "pdf", subdirectory: "Fixtures")!
        let pdf = try XCTUnwrap(PDFDocument(url: file))
        XCTAssertEqual(pdf.pageCount, 1)
        XCTAssertTrue(pdf.string?.contains("Architecture and light.") == true)
    }
    func testLocatorRoundTrip() throws {
        let value = ReadingLocator.epub(TextAnchor(resource: "text/ch1.xhtml", utf16Offset: 8, utf16Length: 3, quote: "建筑学"))
        XCTAssertEqual(try JSONDecoder().decode(ReadingLocator.self, from: JSONEncoder().encode(value)), value)
    }
    func testTraversalRejected() {
        for path in ["../secret", "%2e%2e/secret", "/etc/passwd", "https://example.com/a", "%2Fetc/passwd", "%5Cescape", "bad%00name"] {
            XCTAssertThrowsError(try EPUBProbe.safeURL(path, in: URL(fileURLWithPath: "/tmp/book")))
        }
    }
    func testSentenceRangesPreserveEmoji() {
        let text = "建筑🏠与空间。Light shapes space. 下一句。"
        let sentences = SpeechProbe.segment(text)
        XCTAssertFalse(sentences.isEmpty)
        for s in sentences { XCTAssertEqual((text as NSString).substring(with: s.range), s.text) }
    }
    func testSearchChineseAndEnglish() throws {
        let index = try SearchIndex(); try index.insert("建筑空间设计。Architecture and light.")
        XCTAssertEqual(try index.search("建筑").count, 1)
        XCTAssertEqual(try index.search("architecture").count, 1)
        XCTAssertEqual(try index.search("不存在").count, 0)
        XCTAssertEqual(try index.search("\" OR *").count, 0)
    }
}
