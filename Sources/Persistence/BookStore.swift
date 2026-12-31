import CryptoKit
import EchoReadCore
import Foundation
import PDFKit
import SwiftData
import SwiftUI
import UniformTypeIdentifiers
#if os(macOS)
import AppKit
#else
import UIKit
#endif

public struct MarkdownExportDocument: FileDocument {
    public static var readableContentTypes: [UTType] { [.plainText] }
    public var text: String

    public init(text: String) {
        self.text = text
    }

    public init(configuration: ReadConfiguration) throws {
        if let data = configuration.file.regularFileContents, let str = String(data: data, encoding: .utf8) {
            self.text = str
        } else {
            self.text = ""
        }
    }

    public func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: Data(text.utf8))
    }
}

public struct BackupExportDocument: FileDocument {
    public static var readableContentTypes: [UTType] { [.zip] }
    public var data: Data

    public init(data: Data) {
        self.data = data
    }

    public init(configuration: ReadConfiguration) throws {
        self.data = configuration.file.regularFileContents ?? Data()
    }

    public func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: data)
    }
}

public extension Notification.Name {
    static let echoReadSettingsDidRestore = Notification.Name("app.echoread.settingsDidRestore")
}

public struct DetectedBackupInfo: Identifiable, Sendable, Equatable {
    public let id: String
    public let url: URL
    public let filename: String
    public let bookCount: Int
    public let highlightCount: Int
    public let bookmarkCount: Int
    public let hasSettings: Bool
    public let exportedAt: Date
    public let fileSignature: String
}

private struct BackupPayload: Codable {
    struct SettingsDTO: Codable {
        var theme: String?
        var fontSize: Double?
        var lineHeight: Double?
        var fontFamily: String?
        var fontWeight: String?
        var horizontalPadding: Double?
        var paragraphSpacing: Double?
        var firstLineIndent: Bool?
        var pageLayout: String?
        var turnMode: String?
        var highlightStyle: String?
        var speechSpotlightMode: Bool?
        var appLanguage: String?
        var speechSpeed: Double?
        var speechVoice: String?
        var quoteSignature: String?

        static func captureFromDefaults() -> SettingsDTO {
            let d = UserDefaults.standard
            return SettingsDTO(
                theme: d.string(forKey: "echoread.theme"),
                fontSize: d.object(forKey: "echoread.fontSize") != nil ? d.double(forKey: "echoread.fontSize") : nil,
                lineHeight: d.object(forKey: "echoread.lineHeight") != nil ? d.double(forKey: "echoread.lineHeight") : nil,
                fontFamily: d.string(forKey: "echoread.fontFamily"),
                fontWeight: d.string(forKey: "echoread.fontWeight"),
                horizontalPadding: d.object(forKey: "echoread.padding") != nil ? d.double(forKey: "echoread.padding") : nil,
                paragraphSpacing: d.object(forKey: "echoread.paragraphSpacing") != nil ? d.double(forKey: "echoread.paragraphSpacing") : nil,
                firstLineIndent: d.object(forKey: "echoread.firstLineIndent") != nil ? d.bool(forKey: "echoread.firstLineIndent") : nil,
                pageLayout: d.string(forKey: "echoread.pageLayout"),
                turnMode: d.string(forKey: "echoread.turnMode"),
                highlightStyle: d.string(forKey: "echoread.highlightStyle"),
                speechSpotlightMode: d.object(forKey: "echoread.speechSpotlightMode") != nil ? d.bool(forKey: "echoread.speechSpotlightMode") : nil,
                appLanguage: d.string(forKey: "echoread.language"),
                speechSpeed: d.object(forKey: "echoread.speechSpeed") != nil ? d.double(forKey: "echoread.speechSpeed") : nil,
                speechVoice: d.string(forKey: "echoread.speechVoice"),
                quoteSignature: d.string(forKey: "echoread.quoteCardSignature")
            )
        }

        func applyToDefaults() {
            let d = UserDefaults.standard
            if let theme { d.set(theme, forKey: "echoread.theme") }
            if let fontSize { d.set(fontSize, forKey: "echoread.fontSize") }
            if let lineHeight { d.set(lineHeight, forKey: "echoread.lineHeight") }
            if let fontFamily { d.set(fontFamily, forKey: "echoread.fontFamily") }
            if let fontWeight { d.set(fontWeight, forKey: "echoread.fontWeight") }
            if let horizontalPadding { d.set(horizontalPadding, forKey: "echoread.padding") }
            if let paragraphSpacing { d.set(paragraphSpacing, forKey: "echoread.paragraphSpacing") }
            if let firstLineIndent { d.set(firstLineIndent, forKey: "echoread.firstLineIndent") }
            if let pageLayout { d.set(pageLayout, forKey: "echoread.pageLayout") }
            if let turnMode { d.set(turnMode, forKey: "echoread.turnMode") }
            if let highlightStyle { d.set(highlightStyle, forKey: "echoread.highlightStyle") }
            if let speechSpotlightMode { d.set(speechSpotlightMode, forKey: "echoread.speechSpotlightMode") }
            if let appLanguage { d.set(appLanguage, forKey: "echoread.language") }
            if let speechSpeed { d.set(speechSpeed, forKey: "echoread.speechSpeed") }
            if let speechVoice { d.set(speechVoice, forKey: "echoread.speechVoice") }
            if let quoteSignature { d.set(quoteSignature, forKey: "echoread.quoteCardSignature") }
        }
    }
    struct BookDTO: Codable {
        var id: UUID
        var title: String
        var author: String
        var format: String
        var contentHash: String
        var relativeFilePath: String
        var coverRelativePath: String?
        var collectionName: String
        var addedAt: Date
        var lastOpenedAt: Date?
        var progressFraction: Double
        var currentChapterIndex: Int
        var currentScrollOffset: Double
        var currentPDFPage: Int
        var totalChapters: Int
        var readingSeconds: Int
        var lastSpokenChapterIndex: Int
        var lastSpokenSentenceIndex: Int
        var isPinned: Bool? = nil
    }
    struct HighlightDTO: Codable {
        var id: UUID
        var bookID: UUID
        var chapterIndex: Int
        var chapterTitle: String
        var quote: String
        var note: String
        var color: String
        var createdAt: Date
    }
    struct BookmarkDTO: Codable {
        var id: UUID
        var bookID: UUID
        var chapterIndex: Int
        var chapterTitle: String
        var excerpt: String
        var scrollOffset: Double
        var pdfPage: Int
        var createdAt: Date
    }
    struct CollectionDTO: Codable {
        var id: UUID
        var name: String
        var createdAt: Date
    }
    var version: Int = 2
    var exportedAt: Date = Date()
    var books: [BookDTO]
    var highlights: [HighlightDTO]
    var bookmarks: [BookmarkDTO]
    var collections: [CollectionDTO]
    var settings: SettingsDTO? = nil
    var ignoredHashes: [String]? = nil
}

public enum BookImportError: LocalizedError {
    case unsupportedFormat
    case lockedPDF
    case unreadableFile

    public var errorDescription: String? {
        switch self {
        case .unsupportedFormat: return "支持导入 EPUB、PDF、MOBI/AZW/AZW3/PRC、FB2、CBZ、TXT、Markdown、HTML、WebArchive、RTF、DOC/DOCX、ODT 格式。"
        case .lockedPDF: return "该 PDF 已加密锁定，无法打开。"
        case .unreadableFile: return "无法读取所选文件。"
        }
    }
}

public struct ImportedBookResult {
    public let record: BookRecord
    public let alreadyExisted: Bool
}

@MainActor
public enum BookStore {
    private static var didMigrateLegacyStorage = false
    #if os(macOS)
    private static let customFolderBookmarkKey = "echoread.customLibraryBookmark"
    private static let customFolderPathKey = "echoread.customLibraryPath"
    private static var activeCustomFolderURL: URL?
    #endif
    private static let ignoredHashesKey = "echoread.ignoredExternalBookHashes"

    public static var hasCustomLibraryFolder: Bool {
        #if os(macOS)
        return resolveCustomLibraryFolder() != nil
        #else
        return false
        #endif
    }

    public static var customLibraryDisplayName: String? {
        #if os(macOS)
        return resolveCustomLibraryFolder()?.lastPathComponent
        #else
        return nil
        #endif
    }

    #if os(macOS)
    private static func resolveCustomLibraryFolder() -> URL? {
        if let active = activeCustomFolderURL, FileManager.default.fileExists(atPath: active.path) {
            return active
        }
        guard let data = UserDefaults.standard.data(forKey: customFolderBookmarkKey) else { return nil }
        var isStale = false
        guard let url = try? URL(
            resolvingBookmarkData: data,
            options: [.withSecurityScope],
            relativeTo: nil,
            bookmarkDataIsStale: &isStale
        ) else {
            return nil
        }
        if isStale, let refreshed = try? url.bookmarkData(options: [.withSecurityScope], includingResourceValuesForKeys: nil, relativeTo: nil) {
            UserDefaults.standard.set(refreshed, forKey: customFolderBookmarkKey)
        }
        _ = url.startAccessingSecurityScopedResource()
        guard FileManager.default.fileExists(atPath: url.path) else { return nil }
        activeCustomFolderURL = url
        return url
    }

    public static func setCustomLibraryFolder(_ url: URL) throws {
        let scoped = url.startAccessingSecurityScopedResource()
        let bookmark = try url.bookmarkData(
            options: [.withSecurityScope],
            includingResourceValuesForKeys: nil,
            relativeTo: nil
        )
        if let previous = activeCustomFolderURL, previous != url {
            previous.stopAccessingSecurityScopedResource()
        }
        if !scoped {
            _ = url.startAccessingSecurityScopedResource()
        }
        let previousPath = UserDefaults.standard.string(forKey: customFolderPathKey)
        activeCustomFolderURL = url
        UserDefaults.standard.set(bookmark, forKey: customFolderBookmarkKey)
        UserDefaults.standard.set(url.path, forKey: customFolderPathKey)
        if previousPath != url.path {
            UserDefaults.standard.removeObject(forKey: ignoredHashesKey)
        }
    }

    public static func clearCustomLibraryFolder() {
        if let previous = activeCustomFolderURL {
            previous.stopAccessingSecurityScopedResource()
            activeCustomFolderURL = nil
        }
        UserDefaults.standard.removeObject(forKey: customFolderBookmarkKey)
        UserDefaults.standard.removeObject(forKey: customFolderPathKey)
    }
    #endif

    public static func defaultDocumentsDirectoryURL() throws -> URL {
        let docs = try FileManager.default.url(
            for: .documentDirectory,
            in: .userDomainMask,
            appropriateFor: nil,
            create: true
        )
        try FileManager.default.createDirectory(at: docs, withIntermediateDirectories: true)
        return docs
    }

    /// Migrates `Books/`, `Covers/`, and `library-data.json` from `oldBase` into `newBase`
    /// so users never have to manually guess which files to move when switching library folders.
    @discardableResult
    public static func migrateLibraryContents(from oldBase: URL, to newBase: URL) -> Int {
        let fm = FileManager.default
        let oldStd = oldBase.resolvingSymlinksInPath().standardizedFileURL
        let newStd = newBase.resolvingSymlinksInPath().standardizedFileURL
        guard oldStd != newStd else { return 0 }

        let oldScoped = oldBase.startAccessingSecurityScopedResource()
        let newScoped = newBase.startAccessingSecurityScopedResource()
        defer {
            if oldScoped { oldBase.stopAccessingSecurityScopedResource() }
            if newScoped { newBase.stopAccessingSecurityScopedResource() }
        }

        var movedFiles = 0
        try? fm.createDirectory(at: newBase, withIntermediateDirectories: true)

        for folder in ["Books", "Covers"] {
            let srcDir = oldBase.appendingPathComponent(folder, isDirectory: true)
            let dstDir = newBase.appendingPathComponent(folder, isDirectory: true)
            guard fm.fileExists(atPath: srcDir.path) else { continue }
            try? fm.createDirectory(at: dstDir, withIntermediateDirectories: true)
            if let items = try? fm.contentsOfDirectory(at: srcDir, includingPropertiesForKeys: nil) {
                for item in items {
                    let target = dstDir.appendingPathComponent(item.lastPathComponent)
                    if !fm.fileExists(atPath: target.path) {
                        do {
                            try fm.moveItem(at: item, to: target)
                            movedFiles += 1
                        } catch {
                            // Cross-volume fallback: copy then remove
                            if (try? fm.copyItem(at: item, to: target)) != nil {
                                try? fm.removeItem(at: item)
                                movedFiles += 1
                            }
                        }
                    }
                }
            }
        }

        let oldManifest = oldBase.appendingPathComponent(manifestFilename)
        let newManifest = newBase.appendingPathComponent(manifestFilename)
        if fm.fileExists(atPath: oldManifest.path) && !fm.fileExists(atPath: newManifest.path) {
            if (try? fm.copyItem(at: oldManifest, to: newManifest)) != nil {
                movedFiles += 1
            }
        }
        return movedFiles
    }

    /// Single visible library folder (zero book duplication, zero background zipping):
    /// - iOS / iPadOS (方案 A): `Documents/` (`文件 → 我的 iPhone / iPad → 阅声`)
    /// - macOS (方案 B + A): user-selected external folder if configured, otherwise App `Documents/`
    public static func baseDirectory() throws -> URL {
        #if os(macOS)
        if let custom = resolveCustomLibraryFolder() {
            return custom
        }
        #endif
        let docs = try FileManager.default.url(
            for: .documentDirectory,
            in: .userDomainMask,
            appropriateFor: nil,
            create: true
        )
        try FileManager.default.createDirectory(at: docs, withIntermediateDirectories: true)
        if !didMigrateLegacyStorage {
            didMigrateLegacyStorage = true
            migrateLegacyAppSupportIfNeeded(into: docs)
        }
        return docs
    }

    private static func migrateLegacyAppSupportIfNeeded(into docsDir: URL) {
        let fm = FileManager.default
        guard let appSupport = try? fm.url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: false) else {
            return
        }
        let legacyDir = appSupport.appendingPathComponent("EchoRead", isDirectory: true)
        guard fm.fileExists(atPath: legacyDir.path) else { return }

        for folder in ["Books", "Covers"] {
            let srcDir = legacyDir.appendingPathComponent(folder, isDirectory: true)
            let dstDir = docsDir.appendingPathComponent(folder, isDirectory: true)
            guard fm.fileExists(atPath: srcDir.path) else { continue }
            try? fm.createDirectory(at: dstDir, withIntermediateDirectories: true)
            if let items = try? fm.contentsOfDirectory(at: srcDir, includingPropertiesForKeys: nil) {
                for item in items {
                    let target = dstDir.appendingPathComponent(item.lastPathComponent)
                    if !fm.fileExists(atPath: target.path) {
                        // Instant atomic APFS rename — zero extra disk space
                        try? fm.moveItem(at: item, to: target)
                    }
                }
            }
        }
    }

    public static func fileURL(for relativePath: String) -> URL? {
        if relativePath.hasPrefix(".converted/") {
            if let caches = try? FileManager.default.url(for: .cachesDirectory, in: .userDomainMask, appropriateFor: nil, create: true) {
                return caches.appendingPathComponent("EchoRead/\(relativePath)")
            }
        }
        guard let base = try? baseDirectory() else { return nil }
        return base.appendingPathComponent(relativePath)
    }

    public static func importFile(from sourceURL: URL, context: ModelContext) throws -> ImportedBookResult {
        let scoped = sourceURL.startAccessingSecurityScopedResource()
        defer { if scoped { sourceURL.stopAccessingSecurityScopedResource() } }

        let ext = sourceURL.pathExtension.lowercased()
        let convertibleExts: Set<String> = [
            "txt", "md", "markdown", "html", "htm", "webarchive",
            "rtf", "doc", "docx", "odt",
            "fb2", "mobi", "prc", "azw", "azw3", "cbz"
        ]
        guard ext == "epub" || ext == "pdf" || convertibleExts.contains(ext) else {
            throw BookImportError.unsupportedFormat
        }

        guard let rawData = try? Data(contentsOf: sourceURL), !rawData.isEmpty else {
            throw BookImportError.unreadableFile
        }
        let hash = SHA256.hash(data: rawData).map { String(format: "%02x", $0) }.joined()

        let existingDescriptor = FetchDescriptor<BookRecord>(predicate: #Predicate { $0.contentHash == hash })
        if let existing = try context.fetch(existingDescriptor).first {
            existing.lastOpenedAt = Date()
            try? context.save()
            return ImportedBookResult(record: existing, alreadyExisted: true)
        }

        let fallbackTitle = sourceURL.deletingPathExtension().lastPathComponent
        let storedExt: String
        let storedData: Data
        if convertibleExts.contains(ext) {
            storedExt = "epub"
            if ext == "cbz" {
                storedData = try convertCBZToEPUB(sourceURL: sourceURL, title: fallbackTitle)
            } else {
                storedData = try convertDocumentToEPUB(data: rawData, ext: ext, title: fallbackTitle)
            }
        } else {
            storedExt = ext
            storedData = rawData
        }

        let base = try baseDirectory()
        let booksDir = base.appendingPathComponent("Books", isDirectory: true)
        let coversDir = base.appendingPathComponent("Covers", isDirectory: true)
        try FileManager.default.createDirectory(at: booksDir, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: coversDir, withIntermediateDirectories: true)

        let relativeFilePath = "Books/\(hash).\(storedExt)"
        let targetURL = base.appendingPathComponent(relativeFilePath)
        let stagingURL = booksDir.appendingPathComponent(".\(UUID().uuidString).tmp")
        try storedData.write(to: stagingURL, options: .atomic)
        do {
            if FileManager.default.fileExists(atPath: targetURL.path) {
                try FileManager.default.removeItem(at: targetURL)
            }
            try FileManager.default.moveItem(at: stagingURL, to: targetURL)
        } catch {
            try? FileManager.default.removeItem(at: stagingURL)
            throw error
        }

        var title = fallbackTitle
        var author = ""
        var totalChapters = 0
        var coverRelativePath: String? = nil

        do {
            if storedExt == "epub" {
                let cacheDir = try unpackedEPUBDirectory(for: hash)
                if FileManager.default.fileExists(atPath: cacheDir.path) {
                    try FileManager.default.removeItem(at: cacheDir)
                }
                let pub = try EPUBProbe.open(targetURL, into: cacheDir)
                if !pub.title.isEmpty { title = pub.title }
                author = pub.creator
                totalChapters = pub.chapters.count
                if let coverRes = pub.coverResource {
                    let coverSource = pub.root.appendingPathComponent(coverRes)
                    if let coverData = try? Data(contentsOf: coverSource) {
                        let coverExt = coverSource.pathExtension.isEmpty ? "img" : coverSource.pathExtension.lowercased()
                        let rel = "Covers/\(hash).\(coverExt)"
                        try? coverData.write(to: base.appendingPathComponent(rel), options: .atomic)
                        coverRelativePath = rel
                    }
                }
            } else {
                guard let pdf = PDFDocument(url: targetURL), !pdf.isLocked else {
                    throw BookImportError.lockedPDF
                }
                if let attrs = pdf.documentAttributes {
                    if let t = attrs[PDFDocumentAttribute.titleAttribute] as? String, !t.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        title = t.trimmingCharacters(in: .whitespacesAndNewlines)
                    }
                    if let a = attrs[PDFDocumentAttribute.authorAttribute] as? String {
                        author = a.trimmingCharacters(in: .whitespacesAndNewlines)
                    }
                }
                totalChapters = pdf.pageCount
                if let page = pdf.page(at: 0), let pngData = renderPDFCoverPNG(page: page) {
                    let rel = "Covers/\(hash).png"
                    try? pngData.write(to: base.appendingPathComponent(rel), options: .atomic)
                    coverRelativePath = rel
                }
            }
        } catch {
            try? FileManager.default.removeItem(at: targetURL)
            throw error
        }

        let record = BookRecord(
            title: title,
            author: author,
            format: storedExt == "epub" ? .epub : .pdf,
            contentHash: hash,
            relativeFilePath: relativeFilePath,
            coverRelativePath: coverRelativePath,
            totalChapters: totalChapters
        )
        context.insert(record)
        try context.save()
        return ImportedBookResult(record: record, alreadyExisted: false)
    }

    public static func unpackedEPUBDirectory(for hash: String) throws -> URL {
        let caches = try FileManager.default.url(
            for: .cachesDirectory,
            in: .userDomainMask,
            appropriateFor: nil,
            create: true
        )
        let cacheRoot = caches.appendingPathComponent("EchoRead/Unpacked", isDirectory: true)
        try FileManager.default.createDirectory(at: cacheRoot, withIntermediateDirectories: true)
        return cacheRoot.appendingPathComponent(hash, isDirectory: true)
    }

    public static func openEPUB(for record: BookRecord) throws -> EPUBPublication {
        guard let archiveURL = fileURL(for: record.relativeFilePath),
              FileManager.default.fileExists(atPath: archiveURL.path) else {
            throw BookImportError.unreadableFile
        }
        let cacheDir = try unpackedEPUBDirectory(for: record.contentHash)
        if FileManager.default.fileExists(atPath: cacheDir.path) {
            try? FileManager.default.removeItem(at: cacheDir)
        }
        return try EPUBProbe.open(archiveURL, into: cacheDir)
    }

    public static func openPDF(for record: BookRecord) throws -> PDFDocument {
        guard let pdfURL = fileURL(for: record.relativeFilePath),
              let doc = PDFDocument(url: pdfURL), !doc.isLocked else {
            throw BookImportError.unreadableFile
        }
        return doc
    }

    private static func loadMergedIgnoredHashes() -> Set<String> {
        var merged = Set(UserDefaults.standard.stringArray(forKey: ignoredHashesKey) ?? [])
        let manifestURL = manifestFileURL()
        if let data = try? Data(contentsOf: manifestURL) {
            let dec = JSONDecoder()
            dec.dateDecodingStrategy = .iso8601
            if let payload = try? dec.decode(BackupPayload.self, from: data),
               let persisted = payload.ignoredHashes {
                merged.formUnion(persisted)
            }
        }
        return merged
    }

    private static func isInternalHashCopy(_ relativePath: String) -> Bool {
        if relativePath.hasPrefix(".converted/") { return true }
        guard relativePath.hasPrefix("Books/") else { return false }
        let stem = (relativePath as NSString).lastPathComponent.split(separator: ".").first.map(String.init) ?? ""
        return stem.count == 64 && stem.allSatisfy { $0.isHexDigit }
    }

    public static func deleteBook(_ record: BookRecord, context: ModelContext, deleteLocalFile: Bool? = nil) {
        let bookID = record.id
        let shouldDeleteFile = (deleteLocalFile ?? !hasCustomLibraryFolder) || isInternalHashCopy(record.relativeFilePath)
        if shouldDeleteFile {
            if let file = fileURL(for: record.relativeFilePath) {
                try? FileManager.default.removeItem(at: file)
            }
        }
        // Always record contentHash in ignoredHashes (persisted in both UserDefaults and library-data.json)
        // so removed books never resurrect on auto-scan or across reinstalls/devices.
        var ignored = loadMergedIgnoredHashes()
        ignored.insert(record.contentHash)
        UserDefaults.standard.set(Array(ignored), forKey: ignoredHashesKey)
        if let cover = record.coverRelativePath, let coverURL = fileURL(for: cover) {
            try? FileManager.default.removeItem(at: coverURL)
        }
        if let cache = try? unpackedEPUBDirectory(for: record.contentHash) {
            try? FileManager.default.removeItem(at: cache)
        }
        let hDesc = FetchDescriptor<HighlightRecord>(predicate: #Predicate { $0.bookID == bookID })
        if let highlights = try? context.fetch(hDesc) {
            highlights.forEach { context.delete($0) }
        }
        let bDesc = FetchDescriptor<BookmarkRecord>(predicate: #Predicate { $0.bookID == bookID })
        if let bookmarks = try? context.fetch(bDesc) {
            bookmarks.forEach { context.delete($0) }
        }
        context.delete(record)
        try? context.save()
        syncLibraryManifestNow(context: context)
    }

    // MARK: - Zero-Copy Auto-Scan Library Folder (方案 A on iOS & 方案 B+A on macOS)

    private static let supportedScanExts: Set<String> = [
        "epub", "pdf", "txt", "md", "markdown", "html", "htm", "webarchive",
        "rtf", "doc", "docx", "odt", "fb2", "mobi", "prc", "azw", "azw3", "cbz"
    ]
    private static let convertibleScanExts: Set<String> = [
        "txt", "md", "markdown", "html", "htm", "webarchive",
        "rtf", "doc", "docx", "odt", "fb2", "mobi", "prc", "azw", "azw3", "cbz"
    ]

    /// Recursively scans `baseDirectory()` for newly placed books (zero duplication!).
    /// - Native `.epub` / `.pdf` are indexed in place without copying.
    /// - Subfolder names (other than `Books/`) automatically become book collections.
    @discardableResult
    public static func scanLibraryFolder(context: ModelContext) -> Int {
        guard let base = try? baseDirectory() else { return 0 }
        let fm = FileManager.default
        let basePath = base.resolvingSymlinksInPath().standardizedFileURL.path

        let existingBooks = (try? context.fetch(FetchDescriptor<BookRecord>())) ?? []
        var knownPaths = Set(existingBooks.map(\.relativeFilePath))
        var knownHashes = Set(existingBooks.map(\.contentHash))
        let ignoredHashes = loadMergedIgnoredHashes()
        var existingCols = Set(((try? context.fetch(FetchDescriptor<CollectionRecord>())) ?? []).map(\.name))

        guard let enumerator = fm.enumerator(
            at: base,
            includingPropertiesForKeys: [.isRegularFileKey, .isDirectoryKey],
            options: [.skipsHiddenFiles, .skipsPackageDescendants]
        ) else {
            return 0
        }

        let coversDir = base.appendingPathComponent("Covers", isDirectory: true)
        var addedCount = 0

        for case let fileURL as URL in enumerator {
            let name = fileURL.lastPathComponent
            if name == "Covers" || name == "Cache" || name.hasPrefix(".") {
                enumerator.skipDescendants()
                continue
            }
            guard (try? fileURL.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true else {
                continue
            }
            let ext = fileURL.pathExtension.lowercased()
            guard supportedScanExts.contains(ext) else { continue }

            let resolvedPath = fileURL.resolvingSymlinksInPath().standardizedFileURL.path
            guard resolvedPath.hasPrefix(basePath + "/") else { continue }
            let relativePath = String(resolvedPath.dropFirst(basePath.count + 1))

            // Fast O(1) skip for already-indexed files
            if knownPaths.contains(relativePath) { continue }

            guard let rawData = try? Data(contentsOf: fileURL), !rawData.isEmpty else { continue }
            let hash = SHA256.hash(data: rawData).map { String(format: "%02x", $0) }.joined()
            if knownHashes.contains(hash) || ignoredHashes.contains(hash) { continue }

            let fallbackTitle = fileURL.deletingPathExtension().lastPathComponent
            let storedExt: String
            let finalRelativePath: String
            let openTargetURL: URL

            if convertibleScanExts.contains(ext) {
                storedExt = "epub"
                let convertedData: Data
                do {
                    if ext == "cbz" {
                        convertedData = try convertCBZToEPUB(sourceURL: fileURL, title: fallbackTitle)
                    } else {
                        convertedData = try convertDocumentToEPUB(data: rawData, ext: ext, title: fallbackTitle)
                    }
                } catch {
                    continue
                }
                guard let caches = try? fm.url(for: .cachesDirectory, in: .userDomainMask, appropriateFor: nil, create: true) else {
                    continue
                }
                let convDir = caches.appendingPathComponent("EchoRead/.converted", isDirectory: true)
                try? fm.createDirectory(at: convDir, withIntermediateDirectories: true)
                let dest = convDir.appendingPathComponent("\(hash).epub")
                do {
                    try convertedData.write(to: dest, options: .atomic)
                } catch {
                    continue
                }
                finalRelativePath = ".converted/\(hash).epub"
                openTargetURL = dest
            } else {
                // Zero-copy in-place registration!
                storedExt = ext
                finalRelativePath = relativePath
                openTargetURL = fileURL
            }

            try? fm.createDirectory(at: coversDir, withIntermediateDirectories: true)
            var title = fallbackTitle
            var author = ""
            var totalChapters = 0
            var coverRelativePath: String? = nil

            do {
                if storedExt == "epub" {
                    let cacheDir = try unpackedEPUBDirectory(for: hash)
                    if fm.fileExists(atPath: cacheDir.path) {
                        try? fm.removeItem(at: cacheDir)
                    }
                    let pub = try EPUBProbe.open(openTargetURL, into: cacheDir)
                    if !pub.title.isEmpty { title = pub.title }
                    author = pub.creator
                    totalChapters = pub.chapters.count
                    if let coverRes = pub.coverResource {
                        let coverSource = pub.root.appendingPathComponent(coverRes)
                        if let coverData = try? Data(contentsOf: coverSource) {
                            let coverExt = coverSource.pathExtension.isEmpty ? "img" : coverSource.pathExtension.lowercased()
                            let rel = "Covers/\(hash).\(coverExt)"
                            try? coverData.write(to: base.appendingPathComponent(rel), options: .atomic)
                            coverRelativePath = rel
                        }
                    }
                } else {
                    guard let pdf = PDFDocument(url: openTargetURL), !pdf.isLocked else { continue }
                    if let attrs = pdf.documentAttributes {
                        if let t = attrs[PDFDocumentAttribute.titleAttribute] as? String, !t.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                            title = t.trimmingCharacters(in: .whitespacesAndNewlines)
                        }
                        if let a = attrs[PDFDocumentAttribute.authorAttribute] as? String {
                            author = a.trimmingCharacters(in: .whitespacesAndNewlines)
                        }
                    }
                    totalChapters = pdf.pageCount
                    if let page = pdf.page(at: 0), let pngData = renderPDFCoverPNG(page: page) {
                        let rel = "Covers/\(hash).png"
                        try? pngData.write(to: base.appendingPathComponent(rel), options: .atomic)
                        coverRelativePath = rel
                    }
                }
            } catch {
                continue
            }

            // Subfolder auto-mapping → Collection name (skip `Books/`)
            let pathComponents = relativePath.split(separator: "/").map(String.init)
            var inferredCollection = ""
            if pathComponents.count >= 2 {
                let topFolder = pathComponents[0]
                if topFolder.lowercased() != "books" && !topFolder.hasPrefix(".") {
                    inferredCollection = topFolder
                    if !existingCols.contains(topFolder) {
                        context.insert(CollectionRecord(name: topFolder))
                        existingCols.insert(topFolder)
                    }
                }
            }

            let record = BookRecord(
                title: title,
                author: author,
                format: storedExt == "epub" ? .epub : .pdf,
                contentHash: hash,
                relativeFilePath: finalRelativePath,
                coverRelativePath: coverRelativePath,
                totalChapters: totalChapters
            )
            record.collectionName = inferredCollection
            context.insert(record)
            knownPaths.insert(relativePath)
            knownPaths.insert(finalRelativePath)
            knownHashes.insert(hash)
            addedCount += 1
        }

        if addedCount > 0 {
            try? context.save()
            syncLibraryManifestNow(context: context)
        }
        return addedCount
    }

    public static func exportMarkdown(for book: BookRecord, highlights: [HighlightRecord], bookmarks: [BookmarkRecord]) -> String {
        var lines: [String] = []
        lines.append("# \(book.title)")
        if !book.author.isEmpty { lines.append("作者：\(book.author)") }
        lines.append("阅读进度：\(Int((book.progressFraction * 100).rounded()))%")
        lines.append("")
        if !highlights.isEmpty {
            lines.append("## 划线与想法（\(highlights.count)）")
            lines.append("")
            for item in highlights {
                if !item.chapterTitle.isEmpty { lines.append("### \(item.chapterTitle)") }
                lines.append("> \(item.quote)")
                if !item.note.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    lines.append("")
                    lines.append("想法：\(item.note)")
                }
                lines.append("")
            }
        }
        if !bookmarks.isEmpty {
            lines.append("## 书签（\(bookmarks.count)）")
            lines.append("")
            for bm in bookmarks {
                lines.append("- **\(bm.chapterTitle)**：\(bm.excerpt)")
            }
            lines.append("")
        }
        return lines.joined(separator: "\n")
    }

    public static func createBackupData(context: ModelContext) throws -> Data {
        let base = try baseDirectory()
        let staging = FileManager.default.temporaryDirectory.appendingPathComponent("EchoReadBackup-\(UUID().uuidString)", isDirectory: true)
        let zipURL = FileManager.default.temporaryDirectory.appendingPathComponent("EchoReadBackup-\(UUID().uuidString).zip")
        try FileManager.default.createDirectory(at: staging, withIntermediateDirectories: true)
        defer {
            try? FileManager.default.removeItem(at: staging)
            try? FileManager.default.removeItem(at: zipURL)
        }

        let books = (try? context.fetch(FetchDescriptor<BookRecord>())) ?? []
        let highlights = (try? context.fetch(FetchDescriptor<HighlightRecord>())) ?? []
        let bookmarks = (try? context.fetch(FetchDescriptor<BookmarkRecord>())) ?? []
        let collections = (try? context.fetch(FetchDescriptor<CollectionRecord>())) ?? []

        let payload = BackupPayload(
            books: books.map {
                BackupPayload.BookDTO(
                    id: $0.id, title: $0.title, author: $0.author, format: $0.format,
                    contentHash: $0.contentHash, relativeFilePath: $0.relativeFilePath,
                    coverRelativePath: $0.coverRelativePath, collectionName: $0.collectionName,
                    addedAt: $0.addedAt, lastOpenedAt: $0.lastOpenedAt,
                    progressFraction: $0.progressFraction, currentChapterIndex: $0.currentChapterIndex,
                    currentScrollOffset: $0.currentScrollOffset, currentPDFPage: $0.currentPDFPage,
                    totalChapters: $0.totalChapters, readingSeconds: $0.readingSeconds,
                    lastSpokenChapterIndex: $0.lastSpokenChapterIndex, lastSpokenSentenceIndex: $0.lastSpokenSentenceIndex,
                    isPinned: $0.isPinned
                )
            },
            highlights: highlights.map {
                BackupPayload.HighlightDTO(
                    id: $0.id, bookID: $0.bookID, chapterIndex: $0.chapterIndex,
                    chapterTitle: $0.chapterTitle, quote: $0.quote, note: $0.note,
                    color: $0.color, createdAt: $0.createdAt
                )
            },
            bookmarks: bookmarks.map {
                BackupPayload.BookmarkDTO(
                    id: $0.id, bookID: $0.bookID, chapterIndex: $0.chapterIndex,
                    chapterTitle: $0.chapterTitle, excerpt: $0.excerpt,
                    scrollOffset: $0.scrollOffset, pdfPage: $0.pdfPage, createdAt: $0.createdAt
                )
            },
            collections: collections.map {
                BackupPayload.CollectionDTO(id: $0.id, name: $0.name, createdAt: $0.createdAt)
            },
            settings: BackupPayload.SettingsDTO.captureFromDefaults(),
            ignoredHashes: Array(loadMergedIgnoredHashes()).sorted()
        )

        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        let jsonData = try encoder.encode(payload)
        try jsonData.write(to: staging.appendingPathComponent("backup.json"), options: .atomic)

        for folder in ["Books", "Covers"] {
            let src = base.appendingPathComponent(folder)
            if FileManager.default.fileExists(atPath: src.path) {
                try FileManager.default.copyItem(at: src, to: staging.appendingPathComponent(folder))
            }
        }

        try BackupArchiver.zipDirectory(at: staging, to: zipURL)
        return try Data(contentsOf: zipURL)
    }

    public static func restoreBackup(from zipURL: URL, context: ModelContext) throws -> String {
        let scoped = zipURL.startAccessingSecurityScopedResource()
        defer { if scoped { zipURL.stopAccessingSecurityScopedResource() } }

        let base = try baseDirectory()
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent("EchoReadRestore-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        try BackupArchiver.unzipArchive(at: zipURL, to: tempDir)
        let jsonURL = tempDir.appendingPathComponent("backup.json")
        guard FileManager.default.fileExists(atPath: jsonURL.path) else {
            throw BookImportError.unreadableFile
        }

        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let payload = try decoder.decode(BackupPayload.self, from: try Data(contentsOf: jsonURL))

        for folder in ["Books", "Covers"] {
            let srcDir = tempDir.appendingPathComponent(folder)
            let dstDir = base.appendingPathComponent(folder)
            try FileManager.default.createDirectory(at: dstDir, withIntermediateDirectories: true)
            if let files = try? FileManager.default.contentsOfDirectory(at: srcDir, includingPropertiesForKeys: nil) {
                for file in files {
                    let target = dstDir.appendingPathComponent(file.lastPathComponent)
                    if !FileManager.default.fileExists(atPath: target.path) {
                        try? FileManager.default.copyItem(at: file, to: target)
                    }
                }
            }
        }

        let summary = try applyPayload(payload, context: context)
        syncLibraryManifestNow(context: context)
        return summary
    }

    private static func applyPayload(_ payload: BackupPayload, context: ModelContext) throws -> String {
        let existingBooks = (try? context.fetch(FetchDescriptor<BookRecord>())) ?? []
        var existingByHash = Dictionary(uniqueKeysWithValues: existingBooks.map { ($0.contentHash, $0) })
        var idMap: [UUID: UUID] = [:]
        var restoredBooks = 0

        for dto in payload.books {
            if let existing = existingByHash[dto.contentHash] {
                idMap[dto.id] = existing.id
            } else {
                let record = BookRecord(
                    title: dto.title,
                    author: dto.author,
                    format: BookFormat(rawValue: dto.format) ?? .epub,
                    contentHash: dto.contentHash,
                    relativeFilePath: dto.relativeFilePath,
                    coverRelativePath: dto.coverRelativePath,
                    totalChapters: dto.totalChapters
                )
                record.id = dto.id
                record.collectionName = dto.collectionName
                record.addedAt = dto.addedAt
                record.lastOpenedAt = dto.lastOpenedAt
                record.progressFraction = dto.progressFraction
                record.currentChapterIndex = dto.currentChapterIndex
                record.currentScrollOffset = dto.currentScrollOffset
                record.currentPDFPage = dto.currentPDFPage
                record.readingSeconds = dto.readingSeconds
                record.lastSpokenChapterIndex = dto.lastSpokenChapterIndex
                record.lastSpokenSentenceIndex = dto.lastSpokenSentenceIndex
                record.isPinned = dto.isPinned ?? false
                context.insert(record)
                existingByHash[dto.contentHash] = record
                idMap[dto.id] = record.id
                restoredBooks += 1
            }
        }

        let existingCols = Set(((try? context.fetch(FetchDescriptor<CollectionRecord>())) ?? []).map(\.name))
        for dto in payload.collections where !existingCols.contains(dto.name) {
            context.insert(CollectionRecord(name: dto.name))
        }

        let existingHighlightIDs = Set(((try? context.fetch(FetchDescriptor<HighlightRecord>())) ?? []).map(\.id))
        var restoredNotes = 0
        for dto in payload.highlights where !existingHighlightIDs.contains(dto.id) {
            let mappedBookID = idMap[dto.bookID] ?? dto.bookID
            let item = HighlightRecord(
                bookID: mappedBookID,
                chapterIndex: dto.chapterIndex,
                chapterTitle: dto.chapterTitle,
                quote: dto.quote,
                note: dto.note,
                color: dto.color
            )
            item.id = dto.id
            item.createdAt = dto.createdAt
            context.insert(item)
            restoredNotes += 1
        }

        let existingBookmarkIDs = Set(((try? context.fetch(FetchDescriptor<BookmarkRecord>())) ?? []).map(\.id))
        for dto in payload.bookmarks where !existingBookmarkIDs.contains(dto.id) {
            let mappedBookID = idMap[dto.bookID] ?? dto.bookID
            let bm = BookmarkRecord(
                bookID: mappedBookID,
                chapterIndex: dto.chapterIndex,
                chapterTitle: dto.chapterTitle,
                excerpt: dto.excerpt,
                scrollOffset: dto.scrollOffset,
                pdfPage: dto.pdfPage
            )
            bm.id = dto.id
            bm.createdAt = dto.createdAt
            context.insert(bm)
        }

        try context.save()
        var restoredSettings = false
        if let settings = payload.settings {
            settings.applyToDefaults()
            restoredSettings = true
            NotificationCenter.default.post(name: .echoReadSettingsDidRestore, object: nil)
        }
        let settingsSuffix = restoredSettings ? "与阅读设置" : ""
        return "已恢复 \(restoredBooks) 本书籍、\(restoredNotes) 条划线/批注\(settingsSuffix)"
    }

    // MARK: - Zero-Overhead Single-Folder Manifest (`library-data.json`) & Auto-Detect Restore

    public static let manifestFilename = "library-data.json"
    private static let lastManifestSigKey = "echoread.lastManifestSignature"
    private static let dismissedBackupSigKey = "echoread.dismissedBackupSignature"

    public static func libraryFolderURL() -> URL {
        (try? baseDirectory()) ?? FileManager.default.temporaryDirectory
    }

    public static func manifestFileURL() -> URL {
        libraryFolderURL().appendingPathComponent(manifestFilename)
    }

    private static func fileSignature(for url: URL) -> String? {
        guard let attrs = try? FileManager.default.attributesOfItem(atPath: url.path) else { return nil }
        let size = (attrs[.size] as? NSNumber)?.int64Value ?? 0
        let mtime = (attrs[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0
        return "\(url.lastPathComponent)|\(size)|\(Int64(mtime))"
    }

    /// Writes lightweight `library-data.json` (~20 KB, < 2ms, zero book copying/zipping) directly inside the single library folder.
    /// Never overwrites an existing manifest when local library has 0 books (protects data copied into a fresh install).
    /// 替换指定书籍的本地封面图片，返回新的相对路径并同步更新 `book.coverRelativePath`
    @discardableResult
    public static func replaceCover(for book: BookRecord, imageData: Data) throws -> String {
        let base = try baseDirectory()
        let coversDir = base.appendingPathComponent("Covers", isDirectory: true)
        try FileManager.default.createDirectory(at: coversDir, withIntermediateDirectories: true)
        let stamp = Int(Date().timeIntervalSince1970)
        let safeHash = book.contentHash.isEmpty ? book.id.uuidString : String(book.contentHash.prefix(16))
        let rel = "Covers/\(safeHash)-\(stamp).jpg"
        let dest = base.appendingPathComponent(rel)
        try imageData.write(to: dest, options: .atomic)
        if let oldRel = book.coverRelativePath, oldRel != rel, let oldURL = fileURL(for: oldRel) {
            try? FileManager.default.removeItem(at: oldURL)
        }
        book.coverRelativePath = rel
        return rel
    }

    public static func syncLibraryManifestNow(context: ModelContext) {
        let books = (try? context.fetch(FetchDescriptor<BookRecord>())) ?? []
        guard !books.isEmpty else { return }
        guard let jsonData = try? encodeCurrentPayload(context: context) else { return }
        let targetURL = manifestFileURL()
        do {
            try jsonData.write(to: targetURL, options: .atomic)
            if let sig = fileSignature(for: targetURL) {
                UserDefaults.standard.set(sig, forKey: lastManifestSigKey)
            }
        } catch {
            // Non-fatal: SwiftData remains source of truth
        }
    }

    private static func encodeCurrentPayload(context: ModelContext) throws -> Data {
        let books = (try? context.fetch(FetchDescriptor<BookRecord>())) ?? []
        let highlights = (try? context.fetch(FetchDescriptor<HighlightRecord>())) ?? []
        let bookmarks = (try? context.fetch(FetchDescriptor<BookmarkRecord>())) ?? []
        let collections = (try? context.fetch(FetchDescriptor<CollectionRecord>())) ?? []

        let payload = BackupPayload(
            books: books.map {
                BackupPayload.BookDTO(
                    id: $0.id, title: $0.title, author: $0.author, format: $0.format,
                    contentHash: $0.contentHash, relativeFilePath: $0.relativeFilePath,
                    coverRelativePath: $0.coverRelativePath, collectionName: $0.collectionName,
                    addedAt: $0.addedAt, lastOpenedAt: $0.lastOpenedAt,
                    progressFraction: $0.progressFraction, currentChapterIndex: $0.currentChapterIndex,
                    currentScrollOffset: $0.currentScrollOffset, currentPDFPage: $0.currentPDFPage,
                    totalChapters: $0.totalChapters, readingSeconds: $0.readingSeconds,
                    lastSpokenChapterIndex: $0.lastSpokenChapterIndex, lastSpokenSentenceIndex: $0.lastSpokenSentenceIndex,
                    isPinned: $0.isPinned
                )
            },
            highlights: highlights.map {
                BackupPayload.HighlightDTO(
                    id: $0.id, bookID: $0.bookID, chapterIndex: $0.chapterIndex,
                    chapterTitle: $0.chapterTitle, quote: $0.quote, note: $0.note,
                    color: $0.color, createdAt: $0.createdAt
                )
            },
            bookmarks: bookmarks.map {
                BackupPayload.BookmarkDTO(
                    id: $0.id, bookID: $0.bookID, chapterIndex: $0.chapterIndex,
                    chapterTitle: $0.chapterTitle, excerpt: $0.excerpt,
                    scrollOffset: $0.scrollOffset, pdfPage: $0.pdfPage, createdAt: $0.createdAt
                )
            },
            collections: collections.map {
                BackupPayload.CollectionDTO(id: $0.id, name: $0.name, createdAt: $0.createdAt)
            },
            settings: BackupPayload.SettingsDTO.captureFromDefaults(),
            ignoredHashes: Array(loadMergedIgnoredHashes()).sorted()
        )

        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        return try encoder.encode(payload)
    }

    /// Restores directly from an in-place `library-data.json` (zero file copying — books are already in `Books/`!)
    /// OR from a `.zip` backup file.
    public static func restoreDetectedBackup(_ info: DetectedBackupInfo, context: ModelContext) throws -> String {
        if info.url.pathExtension.lowercased() == "json" {
            let scoped = info.url.startAccessingSecurityScopedResource()
            defer { if scoped { info.url.stopAccessingSecurityScopedResource() } }
            let decoder = JSONDecoder()
            decoder.dateDecodingStrategy = .iso8601
            let payload = try decoder.decode(BackupPayload.self, from: try Data(contentsOf: info.url))
            let summary = try applyPayload(payload, context: context)
            markBackupHandled(info, restored: true)
            return summary
        } else {
            let summary = try restoreBackup(from: info.url, context: context)
            markBackupHandled(info, restored: true)
            return summary
        }
    }

    /// Peeks `library-data.json` or `backup.json` inside a `.zip` in < 2ms.
    public static func inspectBackup(at url: URL) -> DetectedBackupInfo? {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }

        let ext = url.pathExtension.lowercased()
        let jsonData: Data?
        if ext == "json" {
            jsonData = try? Data(contentsOf: url)
        } else if ext == "zip" {
            jsonData = BackupArchiver.readEntryData("backup.json", from: url)
        } else {
            return nil
        }

        guard let data = jsonData, let sig = fileSignature(for: url) else { return nil }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        guard let payload = try? decoder.decode(BackupPayload.self, from: data) else { return nil }

        return DetectedBackupInfo(
            id: sig,
            url: url,
            filename: url.lastPathComponent,
            bookCount: payload.books.count,
            highlightCount: payload.highlights.count,
            bookmarkCount: payload.bookmarks.count,
            hasSettings: payload.settings != nil,
            exportedAt: payload.exportedAt,
            fileSignature: sig
        )
    }

    /// Automatically detects:
    /// 1) `library-data.json` copied into the single library folder (`文件 → 我的 iPhone → 阅声` or Mac 书库文件夹)
    /// 2) Any EchoRead backup `.zip` copied into the folder.
    public static func detectPendingBackup(context: ModelContext) -> DetectedBackupInfo? {
        let folder = libraryFolderURL()
        let localBookCount = (try? context.fetchCount(FetchDescriptor<BookRecord>())) ?? 0
        let localHighlightCount = (try? context.fetchCount(FetchDescriptor<HighlightRecord>())) ?? 0
        let localBookmarkCount = (try? context.fetchCount(FetchDescriptor<BookmarkRecord>())) ?? 0
        let lastOwnSig = UserDefaults.standard.string(forKey: lastManifestSigKey)
        let dismissedSig = UserDefaults.standard.string(forKey: dismissedBackupSigKey)

        func hasMeaningfulChange(_ info: DetectedBackupInfo) -> Bool {
            if localBookCount == 0 { return info.bookCount > 0 }
            // 如果当前设备的书籍数、笔记数、书签数与清单完全一致，说明没有实际变动，静默记住签名不再打扰
            if info.bookCount == localBookCount
                && info.highlightCount == localHighlightCount
                && info.bookmarkCount == localBookmarkCount {
                UserDefaults.standard.set(info.fileSignature, forKey: lastManifestSigKey)
                return false
            }
            return true
        }

        // 1. Check in-place `library-data.json` first (zero-copy single-folder restore!)
        let manifestURL = manifestFileURL()
        if FileManager.default.fileExists(atPath: manifestURL.path),
           let info = inspectBackup(at: manifestURL),
           info.bookCount > 0,
           info.fileSignature != dismissedSig,
           !(info.fileSignature == lastOwnSig && localBookCount > 0),
           hasMeaningfulChange(info) {
            return info
        }

        // 2. Also detect any `.zip` backup copied into the folder
        if let files = try? FileManager.default.contentsOfDirectory(
            at: folder,
            includingPropertiesForKeys: [.contentModificationDateKey],
            options: [.skipsHiddenFiles]
        ) {
            let zips = files.filter { $0.pathExtension.lowercased() == "zip" }
            for url in zips {
                guard let info = inspectBackup(at: url),
                      info.bookCount > 0,
                      info.fileSignature != dismissedSig,
                      !(info.fileSignature == lastOwnSig && localBookCount > 0),
                      hasMeaningfulChange(info) else { continue }
                return info
            }
        }
        return nil
    }

    public static func markBackupHandled(_ info: DetectedBackupInfo, restored: Bool) {
        if restored {
            UserDefaults.standard.set(info.fileSignature, forKey: lastManifestSigKey)
            UserDefaults.standard.removeObject(forKey: dismissedBackupSigKey)
        } else {
            UserDefaults.standard.set(info.fileSignature, forKey: dismissedBackupSigKey)
        }
    }

    private static func convertDocumentToEPUB(data: Data, ext: String, title: String) throws -> Data {
        if ext == "fb2" {
            let parsed = try FB2Parser.parse(data: data, fallbackTitle: title)
            return try buildEPUBData(title: parsed.title, author: parsed.author, chapters: parsed.chapters)
        }
        if ["mobi", "prc", "azw", "azw3"].contains(ext) {
            let (parsedTitle, rawHTML) = try MOBIParser.extractHTMLAndTitle(from: data, fallbackTitle: title)
            let plain = stripHTMLToParagraphs(rawHTML)
            let chapters = splitIntoChapters(text: plain, isMarkdown: false, defaultTitle: parsedTitle)
            return try buildEPUBData(title: parsedTitle, author: "", chapters: chapters)
        }

        let plainText: String
        switch ext {
        case "html", "htm":
            let raw = decodeTextData(data)
            plainText = stripHTMLToParagraphs(raw)
        case "rtf":
            if let attr = try? NSAttributedString(data: data, options: [.documentType: NSAttributedString.DocumentType.rtf], documentAttributes: nil) {
                plainText = attr.string
            } else {
                plainText = decodeTextData(data)
            }
        case "docx":
            #if os(macOS)
            if let attr = try? NSAttributedString(data: data, options: [.documentType: NSAttributedString.DocumentType.officeOpenXML], documentAttributes: nil) {
                plainText = attr.string
            } else {
                throw BookImportError.unreadableFile
            }
            #else
            throw BookImportError.unsupportedFormat
            #endif
        case "doc":
            #if os(macOS)
            if let attr = try? NSAttributedString(data: data, options: [.documentType: NSAttributedString.DocumentType.docFormat], documentAttributes: nil) {
                plainText = attr.string
            } else {
                throw BookImportError.unreadableFile
            }
            #else
            throw BookImportError.unsupportedFormat
            #endif
        case "odt":
            #if os(macOS)
            if let attr = try? NSAttributedString(data: data, options: [.documentType: NSAttributedString.DocumentType.openDocument], documentAttributes: nil) {
                plainText = attr.string
            } else {
                throw BookImportError.unreadableFile
            }
            #else
            throw BookImportError.unsupportedFormat
            #endif
        case "webarchive":
            #if os(macOS)
            if let attr = try? NSAttributedString(data: data, options: [.documentType: NSAttributedString.DocumentType.webArchive], documentAttributes: nil) {
                plainText = attr.string
            } else {
                throw BookImportError.unreadableFile
            }
            #else
            throw BookImportError.unsupportedFormat
            #endif
        default:
            plainText = decodeTextData(data)
        }

        let chapters = splitIntoChapters(text: plainText, isMarkdown: ext == "md" || ext == "markdown", defaultTitle: title)
        return try buildEPUBData(title: title, author: "", chapters: chapters)
    }

    private static func convertCBZToEPUB(sourceURL: URL, title: String) throws -> Data {
        let extractDir = FileManager.default.temporaryDirectory.appendingPathComponent("EchoReadCBZ-\(UUID().uuidString)", isDirectory: true)
        let staging = FileManager.default.temporaryDirectory.appendingPathComponent("EchoReadCBZEPUB-\(UUID().uuidString)", isDirectory: true)
        let zipURL = FileManager.default.temporaryDirectory.appendingPathComponent("EchoReadCBZEPUB-\(UUID().uuidString).epub")
        let metaInf = staging.appendingPathComponent("META-INF", isDirectory: true)
        let oebps = staging.appendingPathComponent("OEBPS", isDirectory: true)
        let imgDir = oebps.appendingPathComponent("images", isDirectory: true)
        try FileManager.default.createDirectory(at: metaInf, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: imgDir, withIntermediateDirectories: true)
        defer {
            try? FileManager.default.removeItem(at: extractDir)
            try? FileManager.default.removeItem(at: staging)
            try? FileManager.default.removeItem(at: zipURL)
        }

        let images = try CBZExtractor.extractImages(from: sourceURL, into: extractDir)
        try "application/epub+zip".write(to: staging.appendingPathComponent("mimetype"), atomically: true, encoding: .utf8)

        let containerXML = """
        <?xml version="1.0" encoding="UTF-8"?>
        <container version="1.0" xmlns="urn:oasis:names:tc:opendocument:xmlns:container">
          <rootfiles>
            <rootfile full-path="OEBPS/content.opf" media-type="application/oebps-package+xml"/>
          </rootfiles>
        </container>
        """
        try containerXML.write(to: metaInf.appendingPathComponent("container.xml"), atomically: true, encoding: .utf8)

        var manifestItems = "<item id=\"nav\" href=\"nav.xhtml\" media-type=\"application/xhtml+xml\" properties=\"nav\"/>\n"
        var spineItems = ""
        var navLinks = ""

        for (index, imgURL) in images.enumerated() {
            let ext = imgURL.pathExtension.lowercased()
            let imgName = "page-\(index + 1).\(ext)"
            try FileManager.default.copyItem(at: imgURL, to: imgDir.appendingPathComponent(imgName))
            let mime: String
            switch ext {
            case "png": mime = "image/png"
            case "webp": mime = "image/webp"
            case "gif": mime = "image/gif"
            default: mime = "image/jpeg"
            }
            let coverProp = index == 0 ? " properties=\"cover-image\"" : ""
            manifestItems += "    <item id=\"img\(index + 1)\" href=\"images/\(imgName)\" media-type=\"\(mime)\"\(coverProp)/>\n"

            let pageFile = "page-\(index + 1).xhtml"
            let xhtml = """
            <?xml version="1.0" encoding="UTF-8"?>
            <html xmlns="http://www.w3.org/1999/xhtml" xml:lang="zh-CN">
            <head><title>第 \(index + 1) 页</title></head>
            <body><p><img src="images/\(imgName)" alt="第 \(index + 1) 页"/></p></body>
            </html>
            """
            try xhtml.write(to: oebps.appendingPathComponent(pageFile), atomically: true, encoding: .utf8)
            manifestItems += "    <item id=\"p\(index + 1)\" href=\"\(pageFile)\" media-type=\"application/xhtml+xml\"/>\n"
            spineItems += "    <itemref idref=\"p\(index + 1)\"/>\n"
            navLinks += "      <li><a href=\"\(pageFile)\">第 \(index + 1) 页</a></li>\n"
        }

        let navXHTML = """
        <?xml version="1.0" encoding="UTF-8"?>
        <html xmlns="http://www.w3.org/1999/xhtml" xmlns:epub="http://www.idpf.org/2007/ops" xml:lang="zh-CN">
        <head><title>目录</title></head>
        <body><nav epub:type="toc"><ol>\n\(navLinks)    </ol></nav></body>
        </html>
        """
        try navXHTML.write(to: oebps.appendingPathComponent("nav.xhtml"), atomically: true, encoding: .utf8)

        let opf = """
        <?xml version="1.0" encoding="UTF-8"?>
        <package xmlns="http://www.idpf.org/2007/opf" version="3.0" unique-identifier="uid">
          <metadata xmlns:dc="http://purl.org/dc/elements/1.1/">
            <dc:identifier id="uid">echoread-cbz-\(UUID().uuidString)</dc:identifier>
            <dc:title>\(escapeXML(title))</dc:title>
            <dc:language>zh-CN</dc:language>
          </metadata>
          <manifest>\n\(manifestItems)  </manifest>
          <spine>\n\(spineItems)  </spine>
        </package>
        """
        try opf.write(to: oebps.appendingPathComponent("content.opf"), atomically: true, encoding: .utf8)

        try BackupArchiver.zipDirectory(at: staging, to: zipURL)
        return try Data(contentsOf: zipURL)
    }

    private static func decodeTextData(_ data: Data) -> String {
        if let utf8 = String(data: data, encoding: .utf8) { return utf8 }
        let gb18030 = CFStringConvertEncodingToNSStringEncoding(CFStringEncoding(CFStringEncodings.GB_18030_2000.rawValue))
        if let gbk = String(data: data, encoding: String.Encoding(rawValue: gb18030)) { return gbk }
        if let utf16 = String(data: data, encoding: .utf16) { return utf16 }
        return String(decoding: data, as: UTF8.self)
    }

    private static func stripHTMLToParagraphs(_ raw: String) -> String {
        var text = raw
        text = text.replacingOccurrences(of: #"(?is)<(script|style|head)[^>]*>.*?</\1>"#, with: " ", options: .regularExpression)
        text = text.replacingOccurrences(of: #"(?i)</(p|div|h[1-6]|li|blockquote|tr|section|article)>"#, with: "\n", options: .regularExpression)
        text = text.replacingOccurrences(of: #"(?i)<br\s*/?>"#, with: "\n", options: .regularExpression)
        text = text.replacingOccurrences(of: #"<[^>]+>"#, with: "", options: .regularExpression)
        return text
    }

    private static func splitIntoChapters(text: String, isMarkdown: Bool, defaultTitle: String) -> [(title: String, paragraphs: [String])] {
        let lines = text.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n").components(separatedBy: "\n")
        let chapterPattern = isMarkdown
            ? #"^#{1,2}\s+(.+)$"#
            : #"^\s*(第[零一二三四五六七八九十百千万0-9]+[章节回卷集部篇](?:$|\s+.*|[：:、—\-].*)|Chapter\s+[0-9IVXLC]+.*|CHAPTER\s+[0-9IVXLC]+.*)\s*$"#
        let regex = try? NSRegularExpression(pattern: chapterPattern)

        var chapters: [(title: String, paragraphs: [String])] = []
        var currentTitle = defaultTitle
        var currentParagraphs: [String] = []

        for rawLine in lines {
            let line = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !line.isEmpty else { continue }
            let range = NSRange(line.startIndex..., in: line)
            if let match = regex?.firstMatch(in: line, range: range), line.count <= 60 {
                if !currentParagraphs.isEmpty {
                    chapters.append((currentTitle, currentParagraphs))
                    currentParagraphs = []
                }
                if match.numberOfRanges > 1, let r = Range(match.range(at: 1), in: line) {
                    currentTitle = String(line[r]).trimmingCharacters(in: .whitespacesAndNewlines)
                } else {
                    currentTitle = line
                }
            } else {
                let cleaned = isMarkdown ? line.replacingOccurrences(of: #"^#{3,6}\s+"#, with: "", options: .regularExpression) : line
                currentParagraphs.append(cleaned)
            }
        }
        if !currentParagraphs.isEmpty {
            chapters.append((currentTitle, currentParagraphs))
        }
        if chapters.isEmpty {
            return [(defaultTitle, [text.trimmingCharacters(in: .whitespacesAndNewlines)])]
        }

        // If a single chapter is very long (e.g. a TXT without chapter headings), split into readable chunks
        if chapters.count == 1 && chapters[0].paragraphs.count > 80 {
            let all = chapters[0].paragraphs
            var chunked: [(title: String, paragraphs: [String])] = []
            var idx = 0
            var part = 1
            while idx < all.count {
                let end = min(idx + 60, all.count)
                chunked.append(("第 \(part) 节", Array(all[idx..<end])))
                idx = end
                part += 1
            }
            return chunked
        }
        return chapters
    }

    private static func buildEPUBData(title: String, author: String = "", chapters: [(title: String, paragraphs: [String])]) throws -> Data {
        let staging = FileManager.default.temporaryDirectory.appendingPathComponent("EchoReadGenEPUB-\(UUID().uuidString)", isDirectory: true)
        let zipURL = FileManager.default.temporaryDirectory.appendingPathComponent("EchoReadGenEPUB-\(UUID().uuidString).epub")
        let metaInf = staging.appendingPathComponent("META-INF", isDirectory: true)
        let oebps = staging.appendingPathComponent("OEBPS", isDirectory: true)
        try FileManager.default.createDirectory(at: metaInf, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: oebps, withIntermediateDirectories: true)
        defer {
            try? FileManager.default.removeItem(at: staging)
            try? FileManager.default.removeItem(at: zipURL)
        }

        try "application/epub+zip".write(to: staging.appendingPathComponent("mimetype"), atomically: true, encoding: .utf8)

        let containerXML = """
        <?xml version="1.0" encoding="UTF-8"?>
        <container version="1.0" xmlns="urn:oasis:names:tc:opendocument:xmlns:container">
          <rootfiles>
            <rootfile full-path="OEBPS/content.opf" media-type="application/oebps-package+xml"/>
          </rootfiles>
        </container>
        """
        try containerXML.write(to: metaInf.appendingPathComponent("container.xml"), atomically: true, encoding: .utf8)

        var manifestItems = "<item id=\"nav\" href=\"nav.xhtml\" media-type=\"application/xhtml+xml\" properties=\"nav\"/>\n"
        var spineItems = ""
        var navLinks = ""

        for (index, chapter) in chapters.enumerated() {
            let fileName = "chapter-\(index + 1).xhtml"
            let escapedTitle = escapeXML(chapter.title)
            let bodyHTML = chapter.paragraphs.map { "<p>\(escapeXML($0))</p>" }.joined(separator: "\n")
            let xhtml = """
            <?xml version="1.0" encoding="UTF-8"?>
            <html xmlns="http://www.w3.org/1999/xhtml" xml:lang="zh-CN">
            <head><title>\(escapedTitle)</title></head>
            <body>
            <h2>\(escapedTitle)</h2>
            \(bodyHTML)
            </body>
            </html>
            """
            try xhtml.write(to: oebps.appendingPathComponent(fileName), atomically: true, encoding: .utf8)
            manifestItems += "    <item id=\"c\(index + 1)\" href=\"\(fileName)\" media-type=\"application/xhtml+xml\"/>\n"
            spineItems += "    <itemref idref=\"c\(index + 1)\"/>\n"
            navLinks += "      <li><a href=\"\(fileName)\">\(escapedTitle)</a></li>\n"
        }

        let navXHTML = """
        <?xml version="1.0" encoding="UTF-8"?>
        <html xmlns="http://www.w3.org/1999/xhtml" xmlns:epub="http://www.idpf.org/2007/ops" xml:lang="zh-CN">
        <head><title>目录</title></head>
        <body>
          <nav epub:type="toc">
            <ol>
        \(navLinks)    </ol>
          </nav>
        </body>
        </html>
        """
        try navXHTML.write(to: oebps.appendingPathComponent("nav.xhtml"), atomically: true, encoding: .utf8)

        let opf = """
        <?xml version="1.0" encoding="UTF-8"?>
        <package xmlns="http://www.idpf.org/2007/opf" version="3.0" unique-identifier="uid">
          <metadata xmlns:dc="http://purl.org/dc/elements/1.1/">
            <dc:identifier id="uid">echoread-\(UUID().uuidString)</dc:identifier>
            <dc:title>\(escapeXML(title))</dc:title>
            <dc:language>zh-CN</dc:language>
          </metadata>
          <manifest>
            \(manifestItems)  </manifest>
          <spine>
        \(spineItems)  </spine>
        </package>
        """
        try opf.write(to: oebps.appendingPathComponent("content.opf"), atomically: true, encoding: .utf8)

        try BackupArchiver.zipDirectory(at: staging, to: zipURL)
        return try Data(contentsOf: zipURL)
    }

    private static func escapeXML(_ text: String) -> String {
        text
            .replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
            .replacingOccurrences(of: "\"", with: "&quot;")
    }

    private static func renderPDFCoverPNG(page: PDFPage) -> Data? {
        let size = CGSize(width: 320, height: 440)
        #if os(macOS)
        let image = page.thumbnail(of: size, for: .cropBox)
        guard let tiff = image.tiffRepresentation,
              let rep = NSBitmapImageRep(data: tiff) else { return nil }
        return rep.representation(using: .png, properties: [:])
        #else
        let image = page.thumbnail(of: size, for: .cropBox)
        return image.pngData()
        #endif
    }
}
