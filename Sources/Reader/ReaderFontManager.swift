import CoreText
import Foundation
import WebKit
#if canImport(UIKit)
import UIKit
#elseif canImport(AppKit)
import AppKit
#endif

public enum ReaderFontManager {
    public static let scheme = "echoread-font"

    private static var hasRegistered = false
    private static let lock = NSLock()
    private static var requestedSystemFonts: Set<String> = []

    /// Checks whether a font (PostScript or family name) is currently installed and loadable on this OS.
    public static func isFontAvailable(_ name: String) -> Bool {
        #if canImport(UIKit)
        return UIFont(name: name, size: 16) != nil
        #elseif canImport(AppKit)
        return NSFont(name: name, size: 16) != nil
        #else
        return false
        #endif
    }

    /// Returns the first installed font name from a prioritized candidate list.
    public static func resolveFirstAvailableFont(_ candidates: [String]) -> String? {
        for name in candidates where isFontAvailable(name) {
            return name
        }
        return nil
    }

    /// On iOS, triggers CoreText on-demand download for Apple's official Chinese system fonts
    /// (e.g. STSongti-SC-Light, STKaitiSC-Regular, STFangsong) and invokes `completion` on MainActor once ready.
    public static func requestSystemFontDownloadIfNeeded(_ postScriptName: String, completion: @escaping @MainActor @Sendable () -> Void) {
        #if os(iOS)
        if isFontAvailable(postScriptName) { return }
        lock.lock()
        let alreadyRequested = requestedSystemFonts.contains(postScriptName)
        if !alreadyRequested { requestedSystemFonts.insert(postScriptName) }
        lock.unlock()
        if alreadyRequested { return }

        let attrs: [CFString: Any] = [kCTFontNameAttribute: postScriptName]
        let desc = CTFontDescriptorCreateWithAttributes(attrs as CFDictionary)
        let descs = [desc] as CFArray
        CTFontDescriptorMatchFontDescriptorsWithProgressHandler(descs, nil) { state, _ in
            if state == .didFinish {
                Task { @MainActor in
                    completion()
                }
            }
            return true
        }
        #endif
    }

    public static let bundledFontFiles: [String] = [
        "LXGWWenKaiLite-Regular.ttf",
        "FandolKai-Regular.otf",
        "FandolSong-Regular.otf",
        "Inter-Light.ttf",
        "Inter-Regular.ttf"
    ]

    /// Registers bundled open-source reading fonts (LXGW WenKai Lite, FandolKai & Inter) for SwiftUI / CoreText.
    public static func registerBundledFontsIfNeeded() {
        lock.lock()
        defer { lock.unlock() }
        guard !hasRegistered else { return }
        hasRegistered = true

        for filename in bundledFontFiles {
            guard let url = fontURL(named: filename) else { continue }
            CTFontManagerRegisterFontsForURL(url as CFURL, .process, nil)
        }
    }

    public static func fontURL(named filename: String) -> URL? {
        let fm = FileManager.default
        let stem = (filename as NSString).deletingPathExtension
        let ext = (filename as NSString).pathExtension

        var candidateBundles: [Bundle] = [Bundle.module, Bundle.main]
        if let kitBundleURL = Bundle.main.url(forResource: "EchoRead_EchoReadKit", withExtension: "bundle"),
           let kitBundle = Bundle(url: kitBundleURL) {
            candidateBundles.insert(kitBundle, at: 0)
        }

        for bundle in candidateBundles {
            if let dir = bundle.url(forResource: "Fonts", withExtension: nil) {
                let candidate = dir.appendingPathComponent(filename)
                if fm.fileExists(atPath: candidate.path) {
                    return candidate
                }
            }
            if let direct = bundle.url(forResource: stem, withExtension: ext) {
                return direct
            }
            let directInResources = bundle.bundleURL.appendingPathComponent("Fonts").appendingPathComponent(filename)
            if fm.fileExists(atPath: directInResources.path) {
                return directInResources
            }
        }
        return nil
    }

    /// Stages bundled fonts into a shared `_EchoReadFonts` directory adjacent to `bookRoot` so iOS WKWebView
    /// can load `@font-face` over `file://` within `allowingReadAccessTo` (bypassing custom-scheme CORS limits).
    public static func prepareWebFonts(forBookRoot bookRoot: URL) -> (accessRoot: URL, fontsDir: URL?) {
        let fm = FileManager.default
        let stdRoot = bookRoot.standardizedFileURL
        let parent = stdRoot.deletingLastPathComponent()

        let candidateTargets: [(accessRoot: URL, fontsDir: URL)] = [
            (parent, parent.appendingPathComponent("_EchoReadFonts", isDirectory: true)),
            (stdRoot, stdRoot.appendingPathComponent("_EchoReadFonts", isDirectory: true))
        ]

        for target in candidateTargets {
            do {
                if !fm.fileExists(atPath: target.fontsDir.path) {
                    try fm.createDirectory(at: target.fontsDir, withIntermediateDirectories: true)
                }
                var stagedAny = false
                for filename in bundledFontFiles {
                    guard let src = fontURL(named: filename) else { continue }
                    let dst = target.fontsDir.appendingPathComponent(filename)
                    if !fm.fileExists(atPath: dst.path) {
                        try fm.copyItem(at: src, to: dst)
                    }
                    stagedAny = true
                }
                if stagedAny {
                    return (target.accessRoot, target.fontsDir)
                }
            } catch {
                continue
            }
        }
        return (stdRoot, nil)
    }

    public static func webFontFaceCSS(fontsDir: URL? = nil) -> String {
        func srcList(filename: String, format: String) -> String {
            var sources: [String] = []
            if let fontsDir {
                let fileURL = fontsDir.appendingPathComponent(filename)
                if FileManager.default.fileExists(atPath: fileURL.path) {
                    sources.append("url('\(fileURL.absoluteString)') format('\(format)')")
                }
            }
            sources.append("url('\(scheme)://fonts/\(filename)') format('\(format)')")
            return sources.joined(separator: ", ")
        }

        return """
        @font-face {
          font-family: 'LXGW WenKai Lite';
          src: \(srcList(filename: "LXGWWenKaiLite-Regular.ttf", format: "truetype"));
          font-weight: 100 900;
          font-style: normal;
          font-display: swap;
        }
        @font-face {
          font-family: 'FandolKai';
          src: \(srcList(filename: "FandolKai-Regular.otf", format: "opentype"));
          font-weight: 100 900;
          font-style: normal;
          font-display: swap;
        }
        @font-face {
          font-family: 'FandolSong';
          src: \(srcList(filename: "FandolSong-Regular.otf", format: "opentype"));
          font-weight: 100 900;
          font-style: normal;
          font-display: swap;
        }
        @font-face {
          font-family: 'Inter';
          src: \(srcList(filename: "Inter-Light.ttf", format: "truetype"));
          font-weight: 300;
          font-style: normal;
          font-display: swap;
        }
        @font-face {
          font-family: 'Inter';
          src: \(srcList(filename: "Inter-Regular.ttf", format: "truetype"));
          font-weight: 400;
          font-style: normal;
          font-display: swap;
        }
        """
    }

    public static var webFontFaceCSS: String {
        webFontFaceCSS(fontsDir: nil)
    }
}

public final class EchoReadFontSchemeHandler: NSObject, WKURLSchemeHandler {
    private var cache: [String: Data] = [:]

    public func webView(_ webView: WKWebView, start urlSchemeTask: any WKURLSchemeTask) {
        guard let url = urlSchemeTask.request.url else {
            urlSchemeTask.didFailWithError(URLError(.badURL))
            return
        }
        let filename = url.lastPathComponent
        guard ReaderFontManager.bundledFontFiles.contains(filename) else {
            urlSchemeTask.didFailWithError(URLError(.fileDoesNotExist))
            return
        }

        let data: Data
        if let cached = cache[filename] {
            data = cached
        } else if let fileURL = ReaderFontManager.fontURL(named: filename),
                  let loaded = try? Data(contentsOf: fileURL) {
            cache[filename] = loaded
            data = loaded
        } else {
            urlSchemeTask.didFailWithError(URLError(.fileDoesNotExist))
            return
        }

        let mime = filename.lowercased().hasSuffix(".otf") ? "font/otf" : "font/ttf"
        let response = HTTPURLResponse(
            url: url,
            statusCode: 200,
            httpVersion: "HTTP/1.1",
            headerFields: [
                "Content-Type": mime,
                "Content-Length": "\(data.count)",
                "Access-Control-Allow-Origin": "*",
                "Cache-Control": "public, max-age=31536000"
            ]
        )!
        urlSchemeTask.didReceive(response)
        urlSchemeTask.didReceive(data)
        urlSchemeTask.didFinish()
    }

    public func webView(_ webView: WKWebView, stop urlSchemeTask: any WKURLSchemeTask) {}
}
