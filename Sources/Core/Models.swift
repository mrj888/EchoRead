import Foundation

public enum BookFormat: String, Codable, Sendable { case epub, pdf }
/// All text offsets use UTF-16, matching WebKit, PDFKit and AVSpeechSynthesizer.
public struct TextAnchor: Codable, Equatable, Sendable {
    public var resource: String
    public var elementID: String?
    public var utf16Offset: Int
    public var utf16Length: Int
    public var quote: String
    public var prefix: String
    public var suffix: String
    public init(resource: String, elementID: String? = nil, utf16Offset: Int, utf16Length: Int, quote: String, prefix: String = "", suffix: String = "") {
        self.resource = resource; self.elementID = elementID; self.utf16Offset = utf16Offset
        self.utf16Length = utf16Length; self.quote = quote; self.prefix = prefix; self.suffix = suffix
    }
}
/// PDF coordinates are normalized to the unrotated crop box; pageIndex is zero-based.
public struct PDFAnchor: Codable, Equatable, Sendable {
    public var pageIndex: Int
    public var utf16Offset: Int?
    public var utf16Length: Int?
    public var rects: [NormalizedRect]
}
public struct NormalizedRect: Codable, Equatable, Sendable { public var x, y, width, height: Double }
public enum ReadingLocator: Codable, Equatable, Sendable { case epub(TextAnchor), pdf(PDFAnchor) }
public struct Book: Identifiable, Codable, Sendable {
    public var id: UUID = UUID()
    public var title: String
    public var author: String
    public var format: BookFormat
    public var contentHash: String
    public var relativeFilePath: String
    public var coverPath: String?
    public var addedAt: Date = Date()
}
public struct BookCollection: Identifiable, Codable { public var id: UUID; public var name: String; public var bookIDs: [UUID] }
public struct Chapter: Identifiable, Codable, Sendable { public var id: String; public var title: String; public var resource: String; public var depth: Int }
public struct ReadingProgress: Codable { public var bookID: UUID; public var locator: ReadingLocator; public var fraction: Double; public var updatedAt: Date }
public struct SpeechSegment: Identifiable, Equatable, Sendable { public var id: Int; public var text: String; public var range: NSRange }
public struct SpeechProgress: Codable { public var bookID: UUID; public var locator: ReadingLocator; public var updatedAt: Date }
public struct Highlight: Identifiable, Codable { public var id: UUID; public var bookID: UUID; public var locator: ReadingLocator; public var color: String }
public struct Note: Identifiable, Codable { public var id: UUID; public var highlightID: UUID?; public var bookID: UUID; public var locator: ReadingLocator; public var text: String }
public struct Bookmark: Identifiable, Codable { public var id: UUID; public var bookID: UUID; public var locator: ReadingLocator; public var createdAt: Date }
public struct ReaderSettings: Codable { public var fontSize: Double = 19; public var lineSpacing: Double = 8; public var theme: String = "warm"; public var fontName: String = "serif" }
public struct SpeechSettings: Codable { public var voiceID: String?; public var rate: Float = 0.5; public var language: String = "zh-CN" }
public struct SyncRecord: Codable { public var entityID: UUID; public var revision: Int; public var modifiedAt: Date; public var deviceID: String; public var deletedAt: Date? }
