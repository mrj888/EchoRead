import XCTest
import EchoReadCore
import EchoReadKit
import SwiftData

final class AllFormatsTests: XCTestCase {

    // MARK: - Core ExtraFormat Parsers

    func testFB2ParserExtractsTitleAuthorAndChapters() throws {
        let xml = """
        <?xml version="1.0" encoding="UTF-8"?>
        <FictionBook>
          <description><title-info>
            <book-title>星河漫步</book-title>
            <author><first-name>林</first-name><last-name>澈</last-name></author>
          </title-info></description>
          <body>
            <section><title><p>第一章 启航</p></title><p>夜晚的星光洒在甲板上。</p></section>
            <section><title><p>第二章 远航</p></title><p>海风吹过白色的帆。</p></section>
          </body>
        </FictionBook>
        """
        let parsed = try FB2Parser.parse(data: Data(xml.utf8), fallbackTitle: "Fallback")
        XCTAssertEqual(parsed.title, "星河漫步")
        XCTAssertEqual(parsed.author, "林 澈")
        XCTAssertEqual(parsed.chapters.count, 2)
        XCTAssertEqual(parsed.chapters[0].title, "第一章 启航")
        XCTAssertTrue(parsed.chapters[0].paragraphs.joined().contains("夜晚的星光"))
    }

    func testMOBIParserUnencryptedAndDRMRejection() throws {
        let mobiData = buildMinimalMOBI(
            title: "无加密Kindle书",
            html: "<html><body><p>第一章 启程</p><p>这是无加密的 MOBI 与 AZW3 测试正文。</p></body></html>",
            encryption: 0
        )
        let (title, html) = try MOBIParser.extractHTMLAndTitle(from: mobiData, fallbackTitle: "Fallback")
        XCTAssertEqual(title, "无加密Kindle书")
        XCTAssertTrue(html.contains("无加密的 MOBI 与 AZW3 测试正文"))

        let drmData = buildMinimalMOBI(title: "加密书", html: "<p>secret</p>", encryption: 2)
        XCTAssertThrowsError(try MOBIParser.extractHTMLAndTitle(from: drmData, fallbackTitle: "Fallback")) { err in
            guard case ExtraFormatError.drmProtected = err else {
                return XCTFail("Expected drmProtected, got \(err)")
            }
        }

        // Corrupt 0-record MOBI must throw invalidFormat cleanly, never crash
        let zeroRecData = buildMinimalMOBI(title: "坏文件", html: "<p>x</p>", encryption: 0, textRecordCount: 0)
        XCTAssertThrowsError(try MOBIParser.extractHTMLAndTitle(from: zeroRecData, fallbackTitle: "Fallback"))
    }

    func testCBZExtractorExtractsSortedImages() throws {
        let tmpDir = FileManager.default.temporaryDirectory.appendingPathComponent("CBZTest-\(UUID().uuidString)", isDirectory: true)
        let srcDir = tmpDir.appendingPathComponent("src", isDirectory: true)
        let outDir = tmpDir.appendingPathComponent("out", isDirectory: true)
        let cbzURL = tmpDir.appendingPathComponent("comic.cbz")
        try FileManager.default.createDirectory(at: srcDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmpDir) }

        let tinyPng = Data(base64Encoded: "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII=")!
        try tinyPng.write(to: srcDir.appendingPathComponent("02.png"))
        try tinyPng.write(to: srcDir.appendingPathComponent("01.png"))
        try BackupArchiver.zipDirectory(at: srcDir, to: cbzURL)

        let images = try CBZExtractor.extractImages(from: cbzURL, into: outDir)
        XCTAssertEqual(images.count, 2)
        XCTAssertEqual(images[0].lastPathComponent, "01.png")
        XCTAssertEqual(images[1].lastPathComponent, "02.png")
    }

    // MARK: - End-to-End BookStore Import for Convertible Formats

    @MainActor
    func testBookStoreImportsAllConvertibleFormatsEndToEnd() throws {
        let config = ModelConfiguration(isStoredInMemoryOnly: true)
        let container = try ModelContainer(for: BookRecord.self, HighlightRecord.self, BookmarkRecord.self, CollectionRecord.self, configurations: config)
        let context = container.mainContext

        let tmpDir = FileManager.default.temporaryDirectory.appendingPathComponent("ImportAllFormats-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tmpDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmpDir) }

        var importedRecords: [BookRecord] = []
        defer {
            for rec in importedRecords {
                BookStore.deleteBook(rec, context: context, deleteLocalFile: true)
            }
        }

        // 1. TXT (UTF-8)
        let txtURL = tmpDir.appendingPathComponent("novel.txt")
        try "第一章 开始\n这是 UTF-8 文本电子书测试。\n\n第二章 继续\n第二章正文内容。".write(to: txtURL, atomically: true, encoding: .utf8)
        let txtRes = try BookStore.importFile(from: txtURL, context: context)
        importedRecords.append(txtRes.record)
        XCTAssertGreaterThanOrEqual(txtRes.record.totalChapters, 2)

        // 2. Markdown (.md)
        let mdURL = tmpDir.appendingPathComponent("guide.md")
        try "# 阅声指南\n\n这是 **Markdown** 格式的测试正文。".write(to: mdURL, atomically: true, encoding: .utf8)
        let mdRes = try BookStore.importFile(from: mdURL, context: context)
        importedRecords.append(mdRes.record)
        XCTAssertGreaterThanOrEqual(mdRes.record.totalChapters, 1)

        // 3. HTML (.html)
        let htmlURL = tmpDir.appendingPathComponent("essay.html")
        try "<html><body><h1>光与建筑</h1><p>这是一篇本地 HTML 离线阅读测试文章。</p></body></html>".write(to: htmlURL, atomically: true, encoding: .utf8)
        let htmlRes = try BookStore.importFile(from: htmlURL, context: context)
        importedRecords.append(htmlRes.record)
        XCTAssertGreaterThanOrEqual(htmlRes.record.totalChapters, 1)

        // 4. RTF (.rtf)
        let rtfURL = tmpDir.appendingPathComponent("memo.rtf")
        try #"{\rtf1\ansi{\fonttbl\f0 Helvetica;}Hello RTF offline book content.}"#.write(to: rtfURL, atomically: true, encoding: .ascii)
        let rtfRes = try BookStore.importFile(from: rtfURL, context: context)
        importedRecords.append(rtfRes.record)
        XCTAssertGreaterThanOrEqual(rtfRes.record.totalChapters, 1)

        // 5. FB2 (.fb2)
        let fb2URL = tmpDir.appendingPathComponent("fiction.fb2")
        try """
        <?xml version="1.0" encoding="UTF-8"?>
        <FictionBook><description><title-info><book-title>云端漫记</book-title></title-info></description>
        <body><section><title><p>序章</p></title><p>清晨的雾气漫过石阶。</p></section></body></FictionBook>
        """.write(to: fb2URL, atomically: true, encoding: .utf8)
        let fb2Res = try BookStore.importFile(from: fb2URL, context: context)
        importedRecords.append(fb2Res.record)
        XCTAssertEqual(fb2Res.record.title, "云端漫记")

        // 6. MOBI & AZW3
        for ext in ["mobi", "azw3"] {
            let url = tmpDir.appendingPathComponent("kindle-\(ext).\(ext)")
            try buildMinimalMOBI(
                title: "测试-\(ext)",
                html: "<html><body><p>第一章 测试</p><p>内容来自 \(ext) 格式文件。</p></body></html>",
                encryption: 0
            ).write(to: url)
            let res = try BookStore.importFile(from: url, context: context)
            importedRecords.append(res.record)
            XCTAssertEqual(res.record.title, "测试-\(ext)")
            XCTAssertGreaterThanOrEqual(res.record.totalChapters, 1)
        }

        // 7. CBZ (.cbz)
        let cbzSrc = tmpDir.appendingPathComponent("cbz_src", isDirectory: true)
        let cbzURL = tmpDir.appendingPathComponent("album.cbz")
        try FileManager.default.createDirectory(at: cbzSrc, withIntermediateDirectories: true)
        let tinyPng = Data(base64Encoded: "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII=")!
        try tinyPng.write(to: cbzSrc.appendingPathComponent("page1.png"))
        try BackupArchiver.zipDirectory(at: cbzSrc, to: cbzURL)
        let cbzRes = try BookStore.importFile(from: cbzURL, context: context)
        importedRecords.append(cbzRes.record)
        XCTAssertEqual(cbzRes.record.totalChapters, 1)
    }

    // MARK: - Helper

    private func buildMinimalMOBI(title: String, html: String, encryption: UInt16, textRecordCount: UInt16 = 1) -> Data {
        let titleData = Data(title.utf8)
        let textData = Data(html.utf8)
        let fullNameOffset: UInt32 = 132
        var rec0 = Data(count: Int(fullNameOffset) + titleData.count)
        writeUInt16(&rec0, value: 1, at: 0) // uncompressed
        writeUInt32(&rec0, value: UInt32(textData.count), at: 4)
        writeUInt16(&rec0, value: textRecordCount, at: 8)
        writeUInt16(&rec0, value: 4096, at: 10)
        writeUInt16(&rec0, value: encryption, at: 12)
        rec0.replaceSubrange(16..<20, with: Data("MOBI".utf8))
        writeUInt32(&rec0, value: 116, at: 20)
        writeUInt32(&rec0, value: 2, at: 24)
        writeUInt32(&rec0, value: 65001, at: 28) // UTF-8
        writeUInt32(&rec0, value: fullNameOffset, at: 84)
        writeUInt32(&rec0, value: UInt32(titleData.count), at: 88)
        rec0.replaceSubrange(Int(fullNameOffset)..<(Int(fullNameOffset) + titleData.count), with: titleData)

        let numRecords: UInt16 = 2
        let headerSize = 78 + Int(numRecords) * 8 + 2
        let rec0Offset = UInt32(headerSize)
        let rec1Offset = rec0Offset + UInt32(rec0.count)
        var header = Data(count: headerSize)
        let shortName = Data(title.utf8.prefix(31))
        header.replaceSubrange(0..<shortName.count, with: shortName)
        header.replaceSubrange(60..<68, with: Data("BOOKMOBI".utf8))
        writeUInt16(&header, value: numRecords, at: 76)
        writeUInt32(&header, value: rec0Offset, at: 78)
        writeUInt32(&header, value: rec1Offset, at: 86)

        var full = Data()
        full.append(header)
        full.append(rec0)
        full.append(textData)
        return full
    }

    private func writeUInt16(_ data: inout Data, value: UInt16, at offset: Int) {
        data[offset] = UInt8((value >> 8) & 0xFF)
        data[offset + 1] = UInt8(value & 0xFF)
    }

    private func writeUInt32(_ data: inout Data, value: UInt32, at offset: Int) {
        data[offset] = UInt8((value >> 24) & 0xFF)
        data[offset + 1] = UInt8((value >> 16) & 0xFF)
        data[offset + 2] = UInt8((value >> 8) & 0xFF)
        data[offset + 3] = UInt8(value & 0xFF)
    }
}
