import CryptoKit
import EchoReadCore
import Foundation
import PDFKit
import SwiftData
#if os(macOS)
import AppKit
#else
import UIKit
#endif

public enum BookImportError: LocalizedError {
    case unsupportedFormat
    case lockedPDF
    case unreadableFile

    public var errorDescription: String? {
        switch self {
        case .unsupportedFormat: return "暂仅支持 EPUB 与 PDF 文件。"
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
    public static func baseDirectory() throws -> URL {
        let appSupport = try FileManager.default.url(
            for: .applicationSupportDirectory,
            in: .userDomainMask,
            appropriateFor: nil,
            create: true
        )
        let dir = appSupport.appendingPathComponent("EchoRead", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    public static func fileURL(for relativePath: String) -> URL? {
        guard let base = try? baseDirectory() else { return nil }
        return base.appendingPathComponent(relativePath)
    }

    public static func importFile(from sourceURL: URL, context: ModelContext) throws -> ImportedBookResult {
        let scoped = sourceURL.startAccessingSecurityScopedResource()
        defer { if scoped { sourceURL.stopAccessingSecurityScopedResource() } }

        let ext = sourceURL.pathExtension.lowercased()
        guard ext == "epub" || ext == "pdf" else { throw BookImportError.unsupportedFormat }

        guard let data = try? Data(contentsOf: sourceURL), !data.isEmpty else {
            throw BookImportError.unreadableFile
        }
        let hash = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()

        let existingDescriptor = FetchDescriptor<BookRecord>(predicate: #Predicate { $0.contentHash == hash })
        if let existing = try context.fetch(existingDescriptor).first {
            existing.lastOpenedAt = Date()
            try? context.save()
            return ImportedBookResult(record: existing, alreadyExisted: true)
        }

        let base = try baseDirectory()
        let booksDir = base.appendingPathComponent("Books", isDirectory: true)
        let coversDir = base.appendingPathComponent("Covers", isDirectory: true)
        try FileManager.default.createDirectory(at: booksDir, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: coversDir, withIntermediateDirectories: true)

        let relativeFilePath = "Books/\(hash).\(ext)"
        let targetURL = base.appendingPathComponent(relativeFilePath)
        let stagingURL = booksDir.appendingPathComponent(".\(UUID().uuidString).tmp")
        try data.write(to: stagingURL, options: .atomic)
        do {
            if FileManager.default.fileExists(atPath: targetURL.path) {
                try FileManager.default.removeItem(at: targetURL)
            }
            try FileManager.default.moveItem(at: stagingURL, to: targetURL)
        } catch {
            try? FileManager.default.removeItem(at: stagingURL)
            throw error
        }

        let fallbackTitle = sourceURL.deletingPathExtension().lastPathComponent
        var title = fallbackTitle
        var author = ""
        var totalChapters = 0
        var coverRelativePath: String? = nil

        do {
            if ext == "epub" {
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
            format: ext == "epub" ? .epub : .pdf,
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
        let base = try baseDirectory()
        let cacheRoot = base.appendingPathComponent("Cache", isDirectory: true)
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

    public static func deleteBook(_ record: BookRecord, context: ModelContext) {
        let bookID = record.id
        if let file = fileURL(for: record.relativeFilePath) {
            try? FileManager.default.removeItem(at: file)
        }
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
