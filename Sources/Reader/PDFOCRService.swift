import CoreGraphics
import Foundation
import PDFKit
import Vision

/// 100% offline Apple Vision OCR service for scanned / image-only PDF pages (macOS 14+ & iOS 17+).
/// Uses an in-memory cache per `(bookHash, pageIndex)` and supports background prefetching of the next page.
public actor PDFOCRService {
    public struct OCRLine: Sendable {
        public let text: String
        /// Normalized Vision bounding box (0...1, origin at bottom-left, matching PDF mediaBox).
        public let boundingBox: CGRect
    }

    public static let shared = PDFOCRService()

    private var cache: [String: String] = [:]
    private var lineCache: [String: [OCRLine]] = [:]

    /// Returns cached OCR lines for a scanned PDF page, if available.
    public func lines(forKey cacheKey: String) -> [OCRLine]? {
        lineCache[cacheKey]
    }

    /// Returns embedded PDF text if present; otherwise renders the page and runs offline Vision OCR.
    public func extractReadableText(from page: PDFPage, cacheKey: String) async -> String {
        if let embedded = page.string?.trimmingCharacters(in: .whitespacesAndNewlines),
           embedded.filter({ !$0.isWhitespace && !$0.isNewline }).count >= 12 {
            return embedded
        }
        if let cached = cache[cacheKey] {
            return cached
        }
        guard let cgImage = Self.renderPageToCGImage(page, maxDimension: 1800) else {
            return ""
        }
        let result = await Task.detached(priority: .userInitiated) {
            Self.recognizeTextWithLines(in: cgImage)
        }.value
        store(result.text, lines: result.lines, forKey: cacheKey)
        return result.text
    }

    public func prefetch(page: PDFPage, cacheKey: String) {
        if cache[cacheKey] != nil { return }
        if let embedded = page.string?.trimmingCharacters(in: .whitespacesAndNewlines),
           embedded.filter({ !$0.isWhitespace && !$0.isNewline }).count >= 12 {
            return
        }
        guard let cgImage = Self.renderPageToCGImage(page, maxDimension: 1600) else { return }
        Task.detached(priority: .utility) { [weak self] in
            let result = Self.recognizeTextWithLines(in: cgImage)
            await self?.store(result.text, lines: result.lines, forKey: cacheKey)
        }
    }

    private func store(_ text: String, lines: [OCRLine], forKey key: String) {
        if cache.count > 80 {
            cache.removeAll()
            lineCache.removeAll()
        }
        cache[key] = text
        lineCache[key] = lines
    }

    /// Maps a spoken sentence back to PDF page rects using cached Vision OCR line bounding boxes.
    public nonisolated static func matchingLineRects(
        for sentence: String,
        in lines: [OCRLine],
        pageBounds: CGRect,
        progressRatio: Double = 0
    ) -> [CGRect] {
        guard !lines.isEmpty else { return [] }
        let needle = sentence.filter { !$0.isWhitespace && !$0.isNewline }.lowercased()
        guard needle.count >= 2 else { return [] }

        var chars: [Character] = []
        var lineMap: [Int] = []
        for (lineIdx, line) in lines.enumerated() {
            for ch in line.text.lowercased() where !ch.isWhitespace && !ch.isNewline {
                chars.append(ch)
                lineMap.append(lineIdx)
            }
        }
        guard !chars.isEmpty else { return [] }
        let haystack = String(chars)

        var matchRange: Range<String.Index>?
        // Find all occurrences and pick the one closest to progressRatio
        var candidates: [Range<String.Index>] = []
        var searchStart = haystack.startIndex
        while searchStart < haystack.endIndex,
              let r = haystack.range(of: needle, range: searchStart..<haystack.endIndex) {
            candidates.append(r)
            searchStart = r.upperBound
        }
        if !candidates.isEmpty {
            let total = Double(max(chars.count, 1))
            matchRange = candidates.min { a, b in
                let pa = Double(haystack.distance(from: haystack.startIndex, to: a.lowerBound)) / total
                let pb = Double(haystack.distance(from: haystack.startIndex, to: b.lowerBound)) / total
                return abs(pa - progressRatio) < abs(pb - progressRatio)
            }
        }
        if matchRange == nil, needle.count > 8 {
            let prefix = String(needle.prefix(min(14, needle.count)))
            matchRange = haystack.range(of: prefix)
        }
        guard let matched = matchRange else { return [] }
        let startIdx = haystack.distance(from: haystack.startIndex, to: matched.lowerBound)
        let endIdx = max(startIdx, haystack.distance(from: haystack.startIndex, to: matched.upperBound) - 1)
        guard startIdx < lineMap.count, endIdx < lineMap.count else { return [] }

        let firstLine = lineMap[startIdx]
        let lastLine = lineMap[endIdx]
        var rects: [CGRect] = []
        for idx in firstLine...lastLine where lines.indices.contains(idx) {
            let box = lines[idx].boundingBox
            rects.append(CGRect(
                x: pageBounds.minX + box.minX * pageBounds.width,
                y: pageBounds.minY + box.minY * pageBounds.height,
                width: box.width * pageBounds.width,
                height: box.height * pageBounds.height
            ))
        }
        return rects
    }

    private static func renderPageToCGImage(_ page: PDFPage, maxDimension: CGFloat) -> CGImage? {
        let bounds = page.bounds(for: .mediaBox)
        guard bounds.width > 0, bounds.height > 0 else { return nil }
        let scale = min(maxDimension / max(bounds.width, bounds.height), 2.5)
        let width = max(1, Int((bounds.width * scale).rounded()))
        let height = max(1, Int((bounds.height * scale).rounded()))

        let colorSpace = CGColorSpaceCreateDeviceRGB()
        guard let ctx = CGContext(
            data: nil,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else {
            return nil
        }
        ctx.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))
        ctx.scaleBy(x: scale, y: scale)
        ctx.translateBy(x: -bounds.origin.x, y: -bounds.origin.y)
        page.draw(with: .mediaBox, to: ctx)
        return ctx.makeImage()
    }

    private static func recognizeTextWithLines(in image: CGImage) -> (text: String, lines: [OCRLine]) {
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.usesLanguageCorrection = true
        request.recognitionLanguages = ["zh-Hans", "zh-Hant", "en-US"]
        let handler = VNImageRequestHandler(cgImage: image, options: [:])
        do {
            try handler.perform([request])
        } catch {
            return ("", [])
        }
        guard let observations = request.results, !observations.isEmpty else {
            return ("", [])
        }
        // Vision coordinates have origin at bottom-left: sort top-to-bottom (higher y first), then left-to-right.
        let sorted = observations.sorted { a, b in
            let ay = a.boundingBox.midY
            let by = b.boundingBox.midY
            if abs(ay - by) > 0.018 {
                return ay > by
            }
            return a.boundingBox.minX < b.boundingBox.minX
        }
        var ocrLines: [OCRLine] = []
        for obs in sorted {
            guard let text = obs.topCandidates(1).first?.string.trimmingCharacters(in: .whitespacesAndNewlines),
                  !text.isEmpty else { continue }
            ocrLines.append(OCRLine(text: text, boundingBox: obs.boundingBox))
        }
        let joined = ocrLines.map(\.text).joined(separator: "\n")
        return (joined, ocrLines)
    }
}
