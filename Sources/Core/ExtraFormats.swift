import Foundation
import ZIPFoundation

public enum ExtraFormatError: LocalizedError {
    case drmProtected
    case unsupportedCompression
    case invalidFormat

    public var errorDescription: String? {
        switch self {
        case .drmProtected: return "该电子书带有 DRM 加密保护，无法直接导入（请先转为无 DRM 的 EPUB）。"
        case .unsupportedCompression: return "该 Kindle/MOBI 文件使用了暂不支持的压缩方式（如 HUFF/CDIC），建议用 Calibre 转为 EPUB 后导入。"
        case .invalidFormat: return "文件格式无效或已损坏。"
        }
    }
}

public struct ParsedBookContent: Sendable {
    public let title: String
    public let author: String
    public let chapters: [(title: String, paragraphs: [String])]
}

// MARK: - FB2 (FictionBook 2) Parser

public enum FB2Parser {
    public static func parse(data: Data, fallbackTitle: String) throws -> ParsedBookContent {
        let delegate = Delegate()
        let parser = XMLParser(data: data)
        parser.shouldResolveExternalEntities = false
        parser.delegate = delegate
        guard parser.parse() else { throw ExtraFormatError.invalidFormat }
        let title = delegate.bookTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        let author = delegate.authorParts.joined(separator: " ").trimmingCharacters(in: .whitespacesAndNewlines)
        let chapters = delegate.chapters.isEmpty
            ? [(title.isEmpty ? fallbackTitle : title, delegate.looseParagraphs)]
            : delegate.chapters
        guard chapters.contains(where: { !$0.paragraphs.isEmpty }) else {
            throw ExtraFormatError.invalidFormat
        }
        return ParsedBookContent(
            title: title.isEmpty ? fallbackTitle : title,
            author: author,
            chapters: chapters
        )
    }

    private final class Delegate: NSObject, XMLParserDelegate {
        var bookTitle = ""
        var authorParts: [String] = []
        var chapters: [(title: String, paragraphs: [String])] = []
        var looseParagraphs: [String] = []

        private var inTitleInfo = false
        private var inAuthor = false
        private var inBody = false
        private var inSection = false
        private var inSectionTitle = false
        private var captureTag: String?
        private var buffer = ""
        private var currentTitle = ""
        private var currentParagraphs: [String] = []

        func parser(_ parser: XMLParser, didStartElement elementName: String, namespaceURI: String?, qualifiedName: String?, attributes: [String: String]) {
            let name = elementName.split(separator: ":").last.map(String.init) ?? elementName
            switch name {
            case "title-info": inTitleInfo = true
            case "author" where inTitleInfo: inAuthor = true
            case "book-title" where inTitleInfo: captureTag = "book-title"; buffer = ""
            case "first-name", "last-name" where inAuthor: captureTag = name; buffer = ""
            case "body": inBody = true
            case "section" where inBody:
                if inSection && !currentParagraphs.isEmpty {
                    chapters.append((currentTitle.isEmpty ? "第 \(chapters.count + 1) 节" : currentTitle, currentParagraphs))
                    currentParagraphs = []
                    currentTitle = ""
                }
                inSection = true
            case "title" where inSection: inSectionTitle = true
            case "p" where inBody: captureTag = "p"; buffer = ""
            default: break
            }
        }

        func parser(_ parser: XMLParser, foundCharacters string: String) {
            if captureTag != nil { buffer += string }
        }

        func parser(_ parser: XMLParser, didEndElement elementName: String, namespaceURI: String?, qualifiedName: String?) {
            let name = elementName.split(separator: ":").last.map(String.init) ?? elementName
            let text = buffer.split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
            switch name {
            case "title-info": inTitleInfo = false
            case "author": inAuthor = false
            case "book-title" where captureTag == "book-title":
                if bookTitle.isEmpty { bookTitle = text }
                captureTag = nil
            case "first-name", "last-name" where captureTag == name:
                if !text.isEmpty && !authorParts.contains(text) { authorParts.append(text) }
                captureTag = nil
            case "title" where inSection: inSectionTitle = false
            case "p" where captureTag == "p":
                if !text.isEmpty {
                    if inSectionTitle {
                        currentTitle = currentTitle.isEmpty ? text : "\(currentTitle) \(text)"
                    } else if inSection {
                        currentParagraphs.append(text)
                    } else {
                        looseParagraphs.append(text)
                    }
                }
                captureTag = nil
            case "section" where inSection:
                if !currentParagraphs.isEmpty {
                    chapters.append((currentTitle.isEmpty ? "第 \(chapters.count + 1) 节" : currentTitle, currentParagraphs))
                    currentParagraphs = []
                    currentTitle = ""
                }
                inSection = false
            case "body": inBody = false
            default: break
            }
        }
    }
}

// MARK: - Unencrypted MOBI / PRC / AZW / AZW3 (PalmDOC) Parser

public enum MOBIParser {
    public static func extractHTMLAndTitle(from data: Data, fallbackTitle: String) throws -> (title: String, html: String) {
        guard data.count >= 86 else { throw ExtraFormatError.invalidFormat }
        let numRecords = Int(readUInt16(data, at: 76))
        guard numRecords >= 2, 78 + numRecords * 8 <= data.count else { throw ExtraFormatError.invalidFormat }

        var offsets: [Int] = []
        offsets.reserveCapacity(numRecords + 1)
        for i in 0..<numRecords {
            offsets.append(Int(readUInt32(data, at: 78 + i * 8)))
        }
        offsets.append(data.count)

        let rec0Start = offsets[0]
        let rec0End = offsets[1]
        guard rec0Start >= 0, rec0End > rec0Start + 16, rec0End <= data.count else {
            throw ExtraFormatError.invalidFormat
        }
        let rec0 = data.subdata(in: rec0Start..<rec0End)

        let compression = readUInt16(rec0, at: 0)
        let textRecordCount = Int(readUInt16(rec0, at: 8))
        let encryption = readUInt16(rec0, at: 12)
        if encryption != 0 {
            throw ExtraFormatError.drmProtected
        }
        guard compression == 1 || compression == 2 else {
            throw ExtraFormatError.unsupportedCompression
        }

        // Optional MOBI header title & encoding
        var encoding: String.Encoding = .utf8
        var title = fallbackTitle
        if rec0.count >= 100, String(data: rec0.subdata(in: 16..<20), encoding: .ascii) == "MOBI" {
            let textEnc = readUInt32(rec0, at: 28)
            if textEnc == 1252 { encoding = .windowsCP1252 }
            let fullNameOffset = Int(readUInt32(rec0, at: 84))
            let fullNameLen = Int(readUInt32(rec0, at: 88))
            if fullNameLen > 0, fullNameOffset >= 0, fullNameOffset + fullNameLen <= rec0.count {
                let nameData = rec0.subdata(in: fullNameOffset..<(fullNameOffset + fullNameLen))
                if let parsedName = String(data: nameData, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines), !parsedName.isEmpty {
                    title = parsedName
                }
            }
        } else {
            let rawName = data.subdata(in: 0..<32)
            let trimmed = rawName.prefix { $0 != 0 }
            if let pdbName = String(data: Data(trimmed), encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines), !pdbName.isEmpty {
                title = pdbName
            }
        }

        let maxRecord = min(textRecordCount, numRecords - 1)
        guard maxRecord >= 1 else { throw ExtraFormatError.invalidFormat }
        var rawText = Data()
        for idx in 1...maxRecord {
            let start = offsets[idx]
            let end = offsets[idx + 1]
            guard start >= 0, end > start, end <= data.count else { continue }
            let slice = data.subdata(in: start..<end)
            if compression == 1 {
                rawText.append(slice)
            } else {
                rawText.append(decompressPalmDOC(slice))
            }
        }

        guard !rawText.isEmpty else { throw ExtraFormatError.invalidFormat }
        let decoded: String
        if let utf8 = String(data: rawText, encoding: .utf8) {
            decoded = utf8
        } else if let primary = String(data: rawText, encoding: encoding) {
            decoded = primary
        } else {
            let gb18030 = CFStringConvertEncodingToNSStringEncoding(CFStringEncoding(CFStringEncodings.GB_18030_2000.rawValue))
            decoded = String(data: rawText, encoding: String.Encoding(rawValue: gb18030)) ?? String(decoding: rawText, as: UTF8.self)
        }
        return (title, decoded)
    }

    private static func decompressPalmDOC(_ input: Data) -> Data {
        var out = Data()
        out.reserveCapacity(input.count * 2)
        let bytes = [UInt8](input)
        var i = 0
        while i < bytes.count {
            let b = bytes[i]
            i += 1
            if b == 0 {
                out.append(0)
            } else if b >= 1 && b <= 8 {
                let count = Int(b)
                let end = min(i + count, bytes.count)
                out.append(contentsOf: bytes[i..<end])
                i = end
            } else if b >= 0x09 && b <= 0x7F {
                out.append(b)
            } else if b >= 0x80 && b <= 0xBF {
                guard i < bytes.count else { break }
                let next = bytes[i]
                i += 1
                let pair = (UInt16(b) << 8) | UInt16(next)
                let distance = Int((pair >> 3) & 0x07FF)
                let length = Int(pair & 0x0007) + 3
                if distance > 0 && distance <= out.count {
                    for _ in 0..<length {
                        out.append(out[out.count - distance])
                    }
                }
            } else {
                out.append(0x20)
                out.append(b ^ 0x80)
            }
        }
        return out
    }

    private static func readUInt16(_ data: Data, at offset: Int) -> UInt16 {
        (UInt16(data[offset]) << 8) | UInt16(data[offset + 1])
    }

    private static func readUInt32(_ data: Data, at offset: Int) -> UInt32 {
        (UInt32(data[offset]) << 24) | (UInt32(data[offset + 1]) << 16) | (UInt32(data[offset + 2]) << 8) | UInt32(data[offset + 3])
    }
}

// MARK: - CBZ Comic / Image Archive Extractor

public enum CBZExtractor {
    public static func extractImages(from cbzURL: URL, into destinationDir: URL) throws -> [URL] {
        try BackupArchiver.unzipArchive(at: cbzURL, to: destinationDir)
        let allowed: Set<String> = ["jpg", "jpeg", "png", "webp", "gif"]
        var images: [URL] = []
        if let enumerator = FileManager.default.enumerator(at: destinationDir, includingPropertiesForKeys: nil) {
            for case let fileURL as URL in enumerator {
                if fileURL.lastPathComponent.hasPrefix(".") || fileURL.path.contains("__MACOSX") { continue }
                if allowed.contains(fileURL.pathExtension.lowercased()) {
                    images.append(fileURL)
                }
            }
        }
        images.sort { $0.path.localizedStandardCompare($1.path) == .orderedAscending }
        guard !images.isEmpty else { throw ExtraFormatError.invalidFormat }
        return images
    }
}
