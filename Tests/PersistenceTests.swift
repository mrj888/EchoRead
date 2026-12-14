import XCTest
import SwiftData
@testable import EchoReadKit
final class PersistenceTests: XCTestCase {
    func testThemeChoicesAndMigration() {
        XCTAssertEqual(ReaderTheme.allCases, [.fog, .malt, .olive, .slate, .dark])
        for theme in ReaderTheme.allCases {
            XCTAssertEqual(ReaderTheme.restored(from: theme.rawValue), theme)
        }
        XCTAssertEqual(ReaderTheme.restored(from: "pine"), .olive)
        XCTAssertEqual(ReaderTheme.restored(from: "green"), .olive)
        XCTAssertEqual(ReaderTheme.restored(from: "black"), .dark)
        XCTAssertEqual(ReaderTheme.restored(from: "gray"), .dark)
        XCTAssertEqual(ReaderTheme.restored(from: "oat"), .malt)
        XCTAssertEqual(ReaderTheme.restored(from: "brown"), .malt)
        XCTAssertEqual(ReaderTheme.restored(from: "warm"), .malt)
        XCTAssertEqual(ReaderTheme.restored(from: "white"), .fog)
        XCTAssertEqual(ReaderTheme.restored(from: "mist"), .fog)
        XCTAssertEqual(ReaderTheme.restored(from: "slate"), .slate)
        XCTAssertEqual(ReaderTheme.restored(from: "unknown"), .malt)
    }

    @MainActor func testThemePersistenceAndReaderColors() {
        let settings = ReaderSettingsStore.shared
        let before = settings.theme
        let key = "echoread.theme"
        let stored = UserDefaults.standard.string(forKey: key)
        defer {
            settings.theme = before
            UserDefaults.standard.set(stored, forKey: key)
        }
        for theme in ReaderTheme.allCases {
            settings.theme = theme
            XCTAssertEqual(UserDefaults.standard.string(forKey: key), theme.rawValue)
            let snapshot = ReaderStyleSnapshot(settings: settings)
            XCTAssertEqual(snapshot.backgroundHex, theme.backgroundHex)
            XCTAssertEqual(snapshot.textHex, theme.textHex)
            XCTAssertEqual(snapshot.accentHex, theme.accentHex)
        }
    }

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
