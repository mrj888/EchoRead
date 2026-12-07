import Foundation
import PDFKit
import EchoReadCore
struct CheckFailure: Error { let message: String }
var passed = 0
func check(_ condition: @autoclosure () throws -> Bool, _ message: String) throws {
    guard try condition() else { throw CheckFailure(message: message) }
    passed += 1; print("PASS: " + message)
}
guard CommandLine.arguments.count == 2 else {
    FileHandle.standardError.write(Data("Usage: Verify <fixture-directory>\n".utf8)); exit(2)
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
for path in ["../secret", "%2e%2e/secret", "/etc/passwd", "https://example.com/a", "%2Fetc/passwd", "%5Cescape", "bad%00name"] {
    var rejected = false
    do { _ = try EPUBProbe.safeURL(path, in: root) } catch { rejected = true }
    try check(rejected, "Path rejected: " + path)
}
// A failed open must never remove a pre-existing destination.
let sentinel = root.appendingPathComponent("keep.txt")
try Data("preserve".utf8).write(to: sentinel)
var destinationRejected = false
do { _ = try EPUBProbe.open(fixtures.appendingPathComponent("sample.epub"), into: root) }
catch EPUBError.destinationExists { destinationRejected = true }
try check(destinationRejected && (try String(contentsOf: sentinel)) == "preserve", "Existing directory preserved")
let encodedRoot = root.appendingPathComponent("encoded")
let encoded = try EPUBProbe.open(fixtures.appendingPathComponent("encoded.epub"), into: encodedRoot)
try check(encoded.chapters.first?.resource == "OEBPS/100% package/Text/100% space.xhtml", "ZIP literal percent and OPF URI decoding")
try check(FileManager.default.fileExists(atPath: encodedRoot.appendingPathComponent(encoded.chapters[0].resource).path), "Decoded resource exists")
let malformedRoot = root.appendingPathComponent("malformed")
var malformedRejected = false
do { _ = try EPUBProbe.open(fixtures.appendingPathComponent("malformed.epub"), into: malformedRoot) }
catch { malformedRejected = true }
try check(malformedRejected && !FileManager.default.fileExists(atPath: malformedRoot.path), "Malformed EPUB cleans only owned directory")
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
