import EchoReadCore
import Foundation
import SwiftData

@Model public final class BookRecord {
    public var id: UUID = UUID()
    public var title: String = ""
    public var author: String = ""
    public var format: String = "epub"
    public var contentHash: String = ""
    public var relativeFilePath: String = ""
    public var coverRelativePath: String? = nil
    public var collectionName: String = ""
    public var isPinned: Bool = false
    public var addedAt: Date = Date()
    public var lastOpenedAt: Date? = nil
    public var progressFraction: Double = 0
    public var currentChapterIndex: Int = 0
    public var currentScrollOffset: Double = 0
    public var currentPDFPage: Int = 0
    public var totalChapters: Int = 0
    public var readingSeconds: Int = 0
    public var lastSpokenChapterIndex: Int = 0
    public var lastSpokenSentenceIndex: Int = 0

    public init(
        title: String,
        author: String,
        format: BookFormat,
        contentHash: String,
        relativeFilePath: String,
        coverRelativePath: String? = nil,
        totalChapters: Int = 0
    ) {
        self.title = title
        self.author = author
        self.format = format.rawValue
        self.contentHash = contentHash
        self.relativeFilePath = relativeFilePath
        self.coverRelativePath = coverRelativePath
        self.totalChapters = totalChapters
    }

    public var bookFormat: BookFormat {
        BookFormat(rawValue: format) ?? .epub
    }
}

@Model public final class HighlightRecord {
    public var id: UUID = UUID()
    public var bookID: UUID = UUID()
    public var chapterIndex: Int = 0
    public var chapterTitle: String = ""
    public var quote: String = ""
    public var note: String = ""
    public var color: String = "yellow"
    public var createdAt: Date = Date()

    public init(
        bookID: UUID,
        chapterIndex: Int,
        chapterTitle: String,
        quote: String,
        note: String = "",
        color: String = "yellow"
    ) {
        self.bookID = bookID
        self.chapterIndex = chapterIndex
        self.chapterTitle = chapterTitle
        self.quote = quote
        self.note = note
        self.color = color
    }
}

@Model public final class BookmarkRecord {
    public var id: UUID = UUID()
    public var bookID: UUID = UUID()
    public var chapterIndex: Int = 0
    public var chapterTitle: String = ""
    public var excerpt: String = ""
    public var scrollOffset: Double = 0
    public var pdfPage: Int = 0
    public var createdAt: Date = Date()

    public init(
        bookID: UUID,
        chapterIndex: Int,
        chapterTitle: String,
        excerpt: String,
        scrollOffset: Double = 0,
        pdfPage: Int = 0
    ) {
        self.bookID = bookID
        self.chapterIndex = chapterIndex
        self.chapterTitle = chapterTitle
        self.excerpt = excerpt
        self.scrollOffset = scrollOffset
        self.pdfPage = pdfPage
    }
}

@Model public final class CollectionRecord {
    public var id: UUID = UUID()
    public var name: String = ""
    public var createdAt: Date = Date()

    public init(name: String) {
        self.name = name
    }
}
