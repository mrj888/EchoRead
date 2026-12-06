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
    public var addedAt: Date = Date()
    public init(title: String, author: String, format: BookFormat, contentHash: String, relativeFilePath: String) {
        self.title = title; self.author = author; self.format = format.rawValue
        self.contentHash = contentHash; self.relativeFilePath = relativeFilePath
    }
}
