import Foundation
import ZIPFoundation

public struct EPUBPublication {
    public let root: URL
    public let title: String
    public let creator: String
    /// Spine order is unchanged. Titles come from the navigation document when one matches a spine resource.
    public let navigationSource: EPUBNavigationSource
    public let chapters: [Chapter]
    public let coverResource: String?

    public init(root: URL, title: String, creator: String, navigationSource: EPUBNavigationSource, chapters: [Chapter], coverResource: String? = nil) {
        self.root = root
        self.title = title
        self.creator = creator
        self.navigationSource = navigationSource
        self.chapters = chapters
        self.coverResource = coverResource
    }
}

public enum EPUBNavigationSource: String, Equatable, Sendable {
    case nav
    case ncx
    case spine

    public var label: String {
        switch self {
        case .nav: return "EPUB 导航"
        case .ncx: return "NCX"
        case .spine: return "无目录"
        }
    }
}

public enum EPUBError: Error, LocalizedError, Equatable, CustomStringConvertible {
    case unsafePath
    case invalidContainer
    case invalidPackage
    case tooLarge
    case unsupported
    case destinationExists
    case encrypted

    public var errorDescription: String? { description }

    public var description: String {
        switch self {
        case .unsafePath: return "路径越界"
        case .invalidContainer: return "不是有效的 EPUB 容器"
        case .invalidPackage: return "EPUB 包无效"
        case .tooLarge: return "EPUB 超过探针大小限制"
        case .unsupported: return "EPUB 含有探针尚未支持的文档"
        case .destinationExists: return "目标目录已存在"
        case .encrypted: return "EPUB 内容已加密，探针不打开 DRM"
        }
    }
}

public enum EPUBProbe {
    /// OPF/container references are URI paths. Decode once; ZIP entry names remain literal.
    public static func safeURL(_ path: String, in root: URL) throws -> URL {
        guard let decoded = path.removingPercentEncoding else { throw EPUBError.unsafePath }
        return try localURL(decoded, in: root)
    }

    public static func open(_ url: URL, into destination: URL) throws -> EPUBPublication {
        // Own a freshly created directory only. Never remove caller-owned files on failure.
        let root = destination.standardizedFileURL
        guard !FileManager.default.fileExists(atPath: root.path),
              (try? FileManager.default.destinationOfSymbolicLink(atPath: root.path)) == nil else {
            throw EPUBError.destinationExists
        }
        let archive = try Archive(url: url, accessMode: .read)
        var total: UInt64 = 0
        var count = 0
        var paths = Set<String>()
        for entry in archive {
            count += 1
            guard count <= 10000 else { throw EPUBError.tooLarge }
            let entryURL = try localURL(entry.path, in: root)
            let key = entryURL.path.precomposedStringWithCanonicalMapping.lowercased()
            guard paths.insert(key).inserted else { throw EPUBError.unsafePath }
            guard entry.type != .symlink else { throw EPUBError.unsafePath }
            total += UInt64(entry.uncompressedSize)
            guard total <= 128 * 1024 * 1024 else { throw EPUBError.tooLarge }
        }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
        do {
            for entry in archive { _ = try archive.extract(entry, to: localURL(entry.path, in: root)) }
            return try readPublication(at: root)
        } catch {
            try? FileManager.default.removeItem(at: root)
            throw error
        }
    }

    private static func readPublication(at root: URL) throws -> EPUBPublication {
        try rejectUnsupportedEncryption(at: root)
        let mimeURL = root.appendingPathComponent("mimetype")
        if FileManager.default.fileExists(atPath: mimeURL.path) {
            let mime = (try? String(contentsOf: mimeURL, encoding: .utf8))?
                .replacingOccurrences(of: "\u{FEFF}", with: "")
                .trimmingCharacters(in: .whitespacesAndNewlines)
                .lowercased() ?? ""
            guard mime.isEmpty || mime.hasPrefix("application/epub+zip") else {
                throw EPUBError.invalidContainer
            }
        }
        guard let containerURL = findContainerXML(in: root) else {
            throw EPUBError.invalidContainer
        }
        let container = try xml(ContainerParser(), url: containerURL)
        guard let fullPath = container.rootfile else { throw EPUBError.invalidContainer }
        let opfRelative = try joinRelative(fullPath, base: "")
        let opfBase = parentPath(opfRelative)
        let package = try xml(PackageParser(), url: try localURL(opfRelative, in: root))
        let documents = try spineDocuments(package, opfBase: opfBase, root: root)
        guard !documents.isEmpty else { throw EPUBError.invalidPackage }
        let navigation = try loadNavigation(package, opfBase: opfBase, root: root, spine: Set(documents.map(\.resource)))
        let chapters = documents.enumerated().map { index, document in
            if let match = navigation.links[document.resource] {
                return Chapter(id: document.id, title: match.title, resource: document.resource, depth: match.depth)
            }
            return Chapter(id: document.id, title: "第 \(index + 1) 节", resource: document.resource, depth: 0)
        }
        let coverResource = findCoverResource(package, opfBase: opfBase, root: root)
        return EPUBPublication(
            root: root,
            title: collapse(package.title),
            creator: collapse(package.creator),
            navigationSource: navigation.source,
            chapters: chapters,
            coverResource: coverResource
        )
    }

    private static func findContainerXML(in root: URL) -> URL? {
        let standard = root.appendingPathComponent("META-INF/container.xml")
        if FileManager.default.fileExists(atPath: standard.path) { return standard }
        if let items = try? FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil) {
            for dir in items where dir.lastPathComponent.lowercased() == "meta-inf" {
                if let sub = try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil),
                   let match = sub.first(where: { $0.lastPathComponent.lowercased() == "container.xml" }) {
                    return match
                }
            }
        }
        return nil
    }

    private static func findCoverResource(_ package: PackageParser, opfBase: String, root: URL) -> String? {
        let candidates: [PackageParser.ManifestItem] = [
            package.manifestOrder.first(where: { tokens($0.properties).contains("cover-image") }),
            package.coverMetaID.flatMap { package.manifest[$0] },
            package.manifestOrder.first(where: {
                $0.mediaType.lowercased().hasPrefix("image/") &&
                ($0.href.lowercased().contains("cover") || $0.id.lowercased().contains("cover"))
            })
        ].compactMap { $0 }
        for item in candidates {
            if let rel = try? joinRelative(item.href, base: opfBase),
               let file = try? localURL(rel, in: root),
               FileManager.default.fileExists(atPath: file.path) {
                return resourcePath(file, root: root)
            }
        }
        return nil
    }

    /// Extracts readable plain text from an EPUB XHTML/HTML chapter for search indexing and TTS.
    public static func plainText(fromXHTMLAt url: URL) -> String {
        guard let raw = try? String(contentsOf: url, encoding: .utf8) else { return "" }
        return plainText(fromXHTMLString: raw)
    }

    /// Extracts clean body text for TTS & search, stripping EPUB footnotes, endnotes,
    /// running headers/footers, `<aside>` notes, and inline `<sup>` / `noteref` markers.
    public static func plainText(fromXHTMLString raw: String) -> String {
        var text = raw
        // 1. Strip script, style, head, semantic header/footer, and footnote/endnote asides
        text = text.replacingOccurrences(of: #"(?is)<(script|style|head|header|footer)[^>]*>.*?</\1>"#, with: " ", options: .regularExpression)
        text = text.replacingOccurrences(of: #"(?is)<aside[^>]*>.*?</aside>"#, with: " ", options: .regularExpression)
        // 2. Strip paragraphs / list items explicitly marked as footnote / endnote / rearnote / header / footer
        text = text.replacingOccurrences(
            of: #"(?is)<(p|li)[^>]*(?:epub:type\s*=\s*["'][^"']*(?:footnote|endnote|rearnote|note|pagebreak)[^"']*["']|role\s*=\s*["'][^"']*(?:doc-footnote|doc-endnote|doc-pagebreak)[^"']*["']|class\s*=\s*["'][^"']*\b(?:foot|footnote|footnotes|endnote|endnotes|rearnote|page-header|page-footer|running-header|running-footer)\b[^"']*["'])[^>]*>.*?</\1>"#,
            with: "\n",
            options: .regularExpression
        )
        // 3. Strip inline footnote reference superscripts & epub:type="noteref" anchors (e.g. <sup>1</sup>, <a epub:type="noteref">[2]</a>)
        text = text.replacingOccurrences(
            of: #"(?is)<a[^>]*epub:type\s*=\s*["'][^"']*noteref[^"']*["'][^>]*>.*?</a>"#,
            with: "",
            options: .regularExpression
        )
        text = text.replacingOccurrences(
            of: #"(?is)<sup[^>]*>(?:\s|<[^>]+>|[\d\[\]\(\)〔〕（）①-⑳†‡※*＊.,-])*</sup>"#,
            with: "",
            options: .regularExpression
        )
        // 4. Strip <div/section/ol class="foot|footnotes|endnotes"> blocks that contain no nested same-tag wrappers
        text = text.replacingOccurrences(
            of: #"(?is)<(div|section|ol|ul)[^>]*(?:epub:type\s*=\s*["'][^"']*(?:footnotes|endnotes|rearnotes|footnote|endnote)[^"']*["']|role\s*=\s*["'][^"']*(?:doc-endnotes|doc-footnotes)[^"']*["']|class\s*=\s*["'][^"']*\b(?:foot|footnote|footnotes|endnote|endnotes|rearnotes|page-header|page-footer)\b[^"']*["'])[^>]*>(?:(?!</?\1\b).)*</\1>"#,
            with: "\n",
            options: .regularExpression
        )
        text = text.replacingOccurrences(of: #"(?i)</(p|div|h[1-6]|li|blockquote|tr|section|article)>"#, with: "\n", options: .regularExpression)
        text = text.replacingOccurrences(of: #"(?i)<br\s*/?>"#, with: "\n", options: .regularExpression)
        text = text.replacingOccurrences(of: #"<[^>]+>"#, with: "", options: .regularExpression)
        let entities: [(String, String)] = [
            ("&nbsp;", " "), ("&amp;", "&"), ("&lt;", "<"), ("&gt;", ">"),
            ("&quot;", "\""), ("&#39;", "'"), ("&apos;", "'"), ("&mdash;", "—"), ("&hellip;", "…")
        ]
        for (entity, replacement) in entities {
            text = text.replacingOccurrences(of: entity, with: replacement)
        }
        let lines = text.components(separatedBy: .newlines)
            .map { $0.split(whereSeparator: { $0.isWhitespace }).joined(separator: " ") }
            .filter { !$0.isEmpty }
        return lines.joined(separator: "\n")
    }

    private struct SpineDocument {
        var id: String
        var resource: String
    }

    private static func spineDocuments(_ package: PackageParser, opfBase: String, root: URL) throws -> [SpineDocument] {
        try package.spine.map { id in
            guard let item = package.manifest[id] else { throw EPUBError.unsupported }
            guard isSpineDocument(mediaType: item.mediaType, href: item.href) else { throw EPUBError.unsupported }
            let relative = try joinRelative(item.href, base: opfBase)
            let file = try localURL(relative, in: root)
            guard FileManager.default.fileExists(atPath: file.path) else { throw EPUBError.invalidPackage }
            return SpineDocument(id: id, resource: resourcePath(file, root: root))
        }
    }

    private struct Navigation {
        var source: EPUBNavigationSource
        var links: [String: TOCLink]
    }

    private struct TOCLink {
        var title: String
        var depth: Int
    }

    private static func loadNavigation(_ package: PackageParser, opfBase: String, root: URL, spine: Set<String>) throws -> Navigation {
        if let item = package.manifestOrder.first(where: { tokens($0.properties).contains("nav") }) {
            let path = try joinRelative(item.href, base: opfBase)
            let parser = try xml(NavParser(), url: try localURL(path, in: root))
            let links = try links(from: parser.selectedEntries(), base: parentPath(path), root: root)
            if links.keys.contains(where: { spine.contains($0) }) {
                return Navigation(source: .nav, links: links)
            }
        }
        if let item = ncxItem(package) {
            let path = try joinRelative(item.href, base: opfBase)
            let parser = try xml(NCXParser(), url: try localURL(path, in: root))
            let links = try links(from: parser.entries, base: parentPath(path), root: root)
            if links.keys.contains(where: { spine.contains($0) }) {
                return Navigation(source: .ncx, links: links)
            }
        }
        return Navigation(source: .spine, links: [:])
    }

    private static func ncxItem(_ package: PackageParser) -> PackageParser.ManifestItem? {
        if let id = package.tocID, let item = package.manifest[id] { return item }
        return package.manifestOrder.first { $0.mediaType == "application/x-dtbncx+xml" }
    }

    private static func links(from entries: [(title: String, href: String, depth: Int)], base: String, root: URL) throws -> [String: TOCLink] {
        var links: [String: TOCLink] = [:]
        for entry in entries {
            let title = collapse(entry.title)
            guard !title.isEmpty else { continue }
            let relative = try joinRelative(entry.href, base: base)
            let resource = resourcePath(try localURL(relative, in: root), root: root)
            if links[resource] == nil {
                links[resource] = TOCLink(title: title, depth: entry.depth)
            }
        }
        return links
    }

    /// IDPF font obfuscation may use encryption.xml. Any other encrypted resource is DRM for this probe.
    private static func rejectUnsupportedEncryption(at root: URL) throws {
        let url = root.appendingPathComponent("META-INF/encryption.xml")
        guard FileManager.default.fileExists(atPath: url.path) else { return }
        let collector = EncryptionParser()
        let parser = XMLParser(data: try Data(contentsOf: url))
        parser.shouldResolveExternalEntities = false
        parser.delegate = collector
        guard parser.parse(), !collector.blocksContent else { throw EPUBError.encrypted }
    }

    private static func isSpineDocument(mediaType: String, href: String) -> Bool {
        let type = mediaType.split(separator: ";").first.map { $0.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() } ?? ""
        if type == "application/xhtml+xml" || type == "text/html" { return true }
        let ext = (href as NSString).pathExtension.lowercased()
        if (type.isEmpty || type == "application/octet-stream" || type == "text/xml") && (ext == "xhtml" || ext == "html" || ext == "htm") {
            return true
        }
        return false
    }

    /// Join a package URI onto a directory inside the unzipped publication. Fragments stay out of the file path.
    static func joinRelative(_ reference: String, base: String) throws -> String {
        let withoutFragment = reference.split(separator: "#", maxSplits: 1, omittingEmptySubsequences: false).first.map(String.init) ?? reference
        let pathPart = withoutFragment.split(separator: "?", maxSplits: 1, omittingEmptySubsequences: false).first.map(String.init) ?? withoutFragment
        guard let decoded = pathPart.removingPercentEncoding else { throw EPUBError.unsafePath }
        guard !decoded.isEmpty, !decoded.hasPrefix("/"), !decoded.contains("\\"), !decoded.contains("\0"), !decoded.contains(":") else {
            throw EPUBError.unsafePath
        }
        let combined = base.isEmpty || base == "." ? decoded : base + "/" + decoded
        var parts: [String] = []
        for part in combined.split(separator: "/", omittingEmptySubsequences: false) {
            if part.isEmpty || part == "." { continue }
            if part == ".." {
                guard !parts.isEmpty else { throw EPUBError.unsafePath }
                parts.removeLast()
                continue
            }
            parts.append(String(part))
        }
        guard !parts.isEmpty else { throw EPUBError.unsafePath }
        return parts.joined(separator: "/")
    }

    private static func localURL(_ path: String, in root: URL) throws -> URL {
        guard !path.isEmpty, !path.hasPrefix("/"), !path.contains("\\"),
              !path.contains(":"), !path.contains("\0") else { throw EPUBError.unsafePath }
        let url = root.appendingPathComponent(path).standardizedFileURL
        guard url.path.hasPrefix(root.standardizedFileURL.path + "/") else { throw EPUBError.unsafePath }
        return url
    }

    private static func parentPath(_ path: String) -> String {
        let parent = (path as NSString).deletingLastPathComponent
        return parent == "." ? "" : parent
    }

    private static func resourcePath(_ file: URL, root: URL) -> String {
        String(file.path.dropFirst(root.path.count + 1))
    }

    private static func tokens(_ value: String) -> [String] {
        value.split(whereSeparator: { $0.isWhitespace }).map(String.init)
    }

    private static func collapse(_ raw: String) -> String {
        raw.split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
    }

    private static func xml<T: XMLParserDelegate>(_ delegate: T, url: URL) throws -> T {
        let parser = XMLParser(data: try Data(contentsOf: url))
        parser.shouldResolveExternalEntities = false
        parser.delegate = delegate
        guard parser.parse() else { throw EPUBError.invalidPackage }
        return delegate
    }
}

private func xmlLocalName(_ elementName: String) -> String {
    String(elementName.split(separator: ":").last ?? Substring(elementName))
}

private func xmlAttribute(_ attributes: [String: String], _ local: String) -> String? {
    if let value = attributes[local] { return value }
    return attributes.first { xmlLocalName($0.key) == local }?.value
}

private final class ContainerParser: NSObject, XMLParserDelegate {
    var rootfile: String?
    func parser(_ parser: XMLParser, didStartElement elementName: String, namespaceURI: String?, qualifiedName: String?, attributes: [String: String]) {
        if xmlLocalName(elementName) == "rootfile", rootfile == nil { rootfile = attributes["full-path"] }
    }
}

private final class PackageParser: NSObject, XMLParserDelegate {
    struct ManifestItem {
        var id: String
        var href: String
        var mediaType: String
        var properties: String
    }

    var title = ""
    var creator = ""
    var manifest: [String: ManifestItem] = [:]
    var manifestOrder: [ManifestItem] = []
    var spine: [String] = []
    var tocID: String?
    var coverMetaID: String?
    private var capture: String?
    private var titleDone = false
    private var creatorDone = false
    private var inSpine = false

    func parser(_ parser: XMLParser, didStartElement elementName: String, namespaceURI: String?, qualifiedName: String?, attributes: [String: String]) {
        let name = xmlLocalName(elementName)
        if name == "title", !titleDone { capture = "title" }
        else if name == "creator", !creatorDone { capture = "creator" }
        else if name == "meta", attributes["name"] == "cover", let content = attributes["content"] {
            coverMetaID = content
        } else if name == "item", let id = attributes["id"] {
            let item = ManifestItem(id: id, href: attributes["href"] ?? "", mediaType: attributes["media-type"] ?? "", properties: attributes["properties"] ?? "")
            manifest[id] = item
            manifestOrder.append(item)
        } else if name == "spine" {
            inSpine = true
            tocID = attributes["toc"]
        } else if name == "itemref", inSpine, let id = attributes["idref"] {
            spine.append(id)
        }
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        if capture == "title" { title += string }
        if capture == "creator" { creator += string }
    }

    func parser(_ parser: XMLParser, didEndElement elementName: String, namespaceURI: String?, qualifiedName: String?) {
        let name = xmlLocalName(elementName)
        if name == "title", capture == "title" { capture = nil; titleDone = true }
        if name == "creator", capture == "creator" { capture = nil; creatorDone = true }
        if name == "spine" { inSpine = false }
    }
}

private final class NavParser: NSObject, XMLParserDelegate {
    struct RawNav {
        var tokens: [String]
        var entries: [(title: String, href: String, depth: Int)] = []
        var listDepth = 0
        var inAnchor = false
        var href = ""
        var text = ""
        var suppress = 0
    }

    private var stack: [RawNav] = []
    private var completed: [RawNav] = []

    func selectedEntries() -> [(title: String, href: String, depth: Int)] {
        let typed = completed.filter { $0.tokens.contains("toc") }
        let chosen = typed.isEmpty ? completed.filter { $0.tokens.isEmpty } : typed
        return chosen.flatMap { $0.entries }
    }

    func parser(_ parser: XMLParser, didStartElement elementName: String, namespaceURI: String?, qualifiedName: String?, attributes: [String: String]) {
        let name = xmlLocalName(elementName)
        if name == "nav" {
            let type = xmlAttribute(attributes, "type") ?? ""
            stack.append(RawNav(tokens: type.split(whereSeparator: { $0.isWhitespace }).map(String.init)))
            return
        }
        guard !stack.isEmpty else { return }
        if name == "script" || name == "style" { stack[stack.count - 1].suppress += 1 }
        if name == "ol" || name == "ul" { stack[stack.count - 1].listDepth += 1 }
        if name == "a", stack[stack.count - 1].suppress == 0, let href = attributes["href"] {
            stack[stack.count - 1].inAnchor = true
            stack[stack.count - 1].href = href
            stack[stack.count - 1].text = ""
        }
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        guard let index = stack.indices.last, stack[index].inAnchor, stack[index].suppress == 0 else { return }
        stack[index].text += string
    }

    func parser(_ parser: XMLParser, didEndElement elementName: String, namespaceURI: String?, qualifiedName: String?) {
        let name = xmlLocalName(elementName)
        if name == "nav" {
            if let nav = stack.popLast() { completed.append(nav) }
            return
        }
        guard !stack.isEmpty else { return }
        if name == "a", stack[stack.count - 1].inAnchor {
            let depth = max(0, stack[stack.count - 1].listDepth - 1)
            stack[stack.count - 1].entries.append((stack[stack.count - 1].text, stack[stack.count - 1].href, depth))
            stack[stack.count - 1].inAnchor = false
        }
        if name == "ol" || name == "ul" { stack[stack.count - 1].listDepth = max(0, stack[stack.count - 1].listDepth - 1) }
        if name == "script" || name == "style" { stack[stack.count - 1].suppress = max(0, stack[stack.count - 1].suppress - 1) }
    }
}

private final class NCXParser: NSObject, XMLParserDelegate {
    var entries: [(title: String, href: String, depth: Int)] = []
    private var inMap = false
    private var pointDepth = -1
    private var inLabel = false
    private var inText = false
    private var text = ""

    func parser(_ parser: XMLParser, didStartElement elementName: String, namespaceURI: String?, qualifiedName: String?, attributes: [String: String]) {
        switch xmlLocalName(elementName) {
        case "navMap": inMap = true
        case "navPoint" where inMap:
            pointDepth += 1
            text = ""
        case "navLabel" where inMap: inLabel = true
        case "text" where inLabel:
            inText = true
            text = ""
        case "content" where inMap && pointDepth >= 0:
            if let src = attributes["src"] { entries.append((text, src, pointDepth)) }
        default: break
        }
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        if inText { text += string }
    }

    func parser(_ parser: XMLParser, didEndElement elementName: String, namespaceURI: String?, qualifiedName: String?) {
        switch xmlLocalName(elementName) {
        case "navMap": inMap = false
        case "navPoint" where inMap: pointDepth -= 1
        case "navLabel": inLabel = false
        case "text": inText = false
        default: break
        }
    }
}

private final class EncryptionParser: NSObject, XMLParserDelegate {
    var blocksContent = false
    private var algorithm = ""

    func parser(_ parser: XMLParser, didStartElement elementName: String, namespaceURI: String?, qualifiedName: String?, attributes: [String: String]) {
        switch xmlLocalName(elementName) {
        case "EncryptedData": algorithm = ""
        case "EncryptionMethod": algorithm = attributes["Algorithm"] ?? ""
        case "CipherReference":
            let uri = attributes["URI"] ?? ""
            let path = (try? EPUBProbe.joinRelative(uri, base: "")) ?? uri
            let ext = (path as NSString).pathExtension.lowercased()
            let font = ["ttf", "otf", "woff", "woff2"].contains(ext)
            let idpfFont = algorithm == "http://www.idpf.org/2008/embedding"
            if !(font && idpfFont) { blocksContent = true }
        default: break
        }
    }
}
