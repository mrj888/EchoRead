import CoreGraphics
import Foundation
import PDFKit
import Vision

/// 100% offline Apple Vision OCR service for scanned / image-only PDF pages (macOS 14+ & iOS 17+).
/// Uses an in-memory cache per `(bookHash, pageIndex)` and supports background prefetching of the next page.
public actor PDFOCRService {
    public static let shared = PDFOCRService()

    private var cache: [String: String] = [:]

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
        let recognized = await Task.detached(priority: .userInitiated) {
            Self.recognizeText(in: cgImage)
        }.value
        cache[cacheKey] = recognized
        return recognized
    }

    public func prefetch(page: PDFPage, cacheKey: String) {
        if cache[cacheKey] != nil { return }
        if let embedded = page.string?.trimmingCharacters(in: .whitespacesAndNewlines),
           embedded.filter({ !$0.isWhitespace && !$0.isNewline }).count >= 12 {
            return
        }
        guard let cgImage = Self.renderPageToCGImage(page, maxDimension: 1600) else { return }
        Task.detached(priority: .utility) { [weak self] in
            let recognized = Self.recognizeText(in: cgImage)
            await self?.store(recognized, forKey: cacheKey)
        }
    }

    private func store(_ text: String, forKey key: String) {
        if cache.count > 80 {
            cache.removeAll()
        }
        cache[key] = text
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

    private static func recognizeText(in image: CGImage) -> String {
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.usesLanguageCorrection = true
        request.recognitionLanguages = ["zh-Hans", "zh-Hant", "en-US"]
        let handler = VNImageRequestHandler(cgImage: image, options: [:])
        do {
            try handler.perform([request])
        } catch {
            return ""
        }
        guard let observations = request.results, !observations.isEmpty else {
            return ""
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
        let lines = sorted.compactMap { $0.topCandidates(1).first?.string.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        return lines.joined(separator: "\n")
    }
}
