import XCTest
import SwiftData
@testable import EchoReadKit
final class PersistenceTests: XCTestCase {
    @MainActor func testPersistenceRoundTrip() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let config = ModelConfiguration(url: directory.appendingPathComponent("library.store"), cloudKitDatabase: .none)
        do {
            let container = try ModelContainer(for: BookRecord.self, configurations: config)
            let context = ModelContext(container)
            context.insert(BookRecord(title: "测试", author: "作者", format: .epub, contentHash: "sha256", relativeFilePath: "Books/test.epub")); try context.save()
        }
        let reopened = try ModelContainer(for: BookRecord.self, configurations: config)
        XCTAssertEqual(try ModelContext(reopened).fetch(FetchDescriptor<BookRecord>()).first?.title, "测试")
    }
}
