import Foundation
import PDFKit
import EchoReadCore
struct CheckFailure: Error { let message: String }
var passed = 0
func check(_ condition: @autoclosure () throws -> Bool, _ message: String) throws {
    guard try condition() else { throw CheckFailure(message: message) }
    passed += 1; print("PASS: " + message)
}
let fixtures = URL(fileURLWithPath: CommandLine.arguments[1])
let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
defer { try? FileManager.default.removeItem(at: root) }
let publication = try EPUBProbe.open(fixtures.appendingPathComponent("sample.epub"), into: root)
try check(publication.title == "空间与感知", "EPUB title")
try check(publication.chapters.map(\.resource) == ["OEBPS/chapter.xhtml"], "EPUB spine order")
let unsafeRoot = root.appendingPathComponent("unsafe")
var rejected = false
do { _ = try EPUBProbe.open(fixtures.appendingPathComponent("unsafe.epub"), into: unsafeRoot) } catch { rejected = true }
try check(rejected, "ZIP traversal rejected")
for path in ["../secret", "%2e%2e/secret", "/etc/passwd", "https://example.com/a"] {
    var rejected = false
    do { _ = try EPUBProbe.safeURL(path, in: root) } catch { rejected = true }
    try check(rejected, "Path rejected: " + path)
}
let pdf = PDFDocument(url: fixtures.appendingPathComponent("sample.pdf"))
try check(pdf?.pageCount == 1 && pdf?.string?.contains("Architecture and light.") == true, "PDFKit real text extraction")
let locator = ReadingLocator.epub(TextAnchor(resource: "chapter.xhtml", utf16Offset: 8, utf16Length: 3, quote: "建筑学"))
try check(try JSONDecoder().decode(ReadingLocator.self, from: JSONEncoder().encode(locator)) == locator, "Locator Codable round trip")
let text = "建筑🏠与空间。Light shapes space. 下一句。"
let segments = SpeechProbe.segment(text)
try check(!segments.isEmpty && segments.allSatisfy { (text as NSString).substring(with: $0.range) == $0.text }, "Speech UTF-16 ranges with emoji")
let index = try SearchIndex(); try index.insert("建筑空间设计。Architecture and light.")
try check(try index.search("建筑").count == 1, "FTS5 Chinese segmentation")
try check(try index.search("architecture").count == 1, "FTS5 English search")
try check(try index.search("不存在").isEmpty, "FTS5 missing query")
try check(try index.search("\" OR *").isEmpty, "FTS5 literal query escaping")
print("\(passed) checks passed")
