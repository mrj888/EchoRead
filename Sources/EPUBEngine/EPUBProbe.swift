import Foundation
import ZIPFoundation
public struct EPUBPublication {
    public let root: URL
    public let title: String
    public let chapters: [Chapter]
}
public enum EPUBError: Error { case unsafePath, invalidContainer, invalidPackage, tooLarge, unsupported, destinationExists }
private final class XMLCollector: NSObject, XMLParserDelegate {
    var rootfile: String?; var manifest: [String: String] = [:]; var spine: [String] = []; var title = ""
    private var inTitle = false
    func parser(_ parser: XMLParser, didStartElement elementName: String, namespaceURI: String?, qualifiedName: String?, attributes a: [String: String]) {
        let name = elementName.split(separator: ":").last.map(String.init) ?? elementName
        if name == "rootfile" { rootfile = a["full-path"] }
        if name == "item", let id = a["id"], let href = a["href"], a["media-type"] == "application/xhtml+xml" { manifest[id] = href }
        if name == "itemref", let id = a["idref"] { spine.append(id) }
        if name == "title" { inTitle = true }
    }
    func parser(_ parser: XMLParser, foundCharacters string: String) { if inTitle { title += string } }
    func parser(_ parser: XMLParser, didEndElement elementName: String, namespaceURI: String?, qualifiedName: String?) { if elementName.split(separator: ":").last == "title" { inTitle = false } }
}
public enum EPUBProbe {
    /// OPF/container references are URI paths. Decode once; ZIP entry names remain literal.
    public static func safeURL(_ path: String, in root: URL) throws -> URL {
        guard let decoded = path.removingPercentEncoding else { throw EPUBError.unsafePath }
        return try localURL(decoded, in: root)
    }
    private static func localURL(_ path: String, in root: URL) throws -> URL {
        guard !path.isEmpty, !path.hasPrefix("/"), !path.contains("\\"),
              !path.contains(":"), !path.contains("\0") else { throw EPUBError.unsafePath }
        let url = root.appendingPathComponent(path).standardizedFileURL
        guard url.path.hasPrefix(root.standardizedFileURL.path + "/") else { throw EPUBError.unsafePath }
        return url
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
            func parse(_ file: URL) throws -> XMLCollector {
                let collector = XMLCollector(); let parser = XMLParser(data: try Data(contentsOf: file))
                parser.shouldResolveExternalEntities = false; parser.delegate = collector
                guard parser.parse() else { throw EPUBError.invalidPackage }; return collector
            }
            guard try String(contentsOf: root.appendingPathComponent("mimetype"), encoding: .utf8) == "application/epub+zip" else { throw EPUBError.invalidContainer }
            let container = try parse(root.appendingPathComponent("META-INF/container.xml"))
            guard let path = container.rootfile else { throw EPUBError.invalidContainer }
            let opf = try safeURL(path, in: root); let package = try parse(opf)
            let chapters = try package.spine.enumerated().map { index, id -> Chapter in
                guard let href = package.manifest[id] else { throw EPUBError.unsupported }
                let base = String(opf.deletingLastPathComponent().path.dropFirst(root.path.count)).trimmingCharacters(in: CharacterSet(charactersIn: "/"))
                guard let decodedHref = href.removingPercentEncoding, !decodedHref.hasPrefix("/") else { throw EPUBError.unsafePath }
                let file = try localURL(base.isEmpty ? decodedHref : base + "/" + decodedHref, in: root)
                guard FileManager.default.fileExists(atPath: file.path) else { throw EPUBError.invalidPackage }
                let resource = String(file.path.dropFirst(root.path.count + 1))
                return Chapter(id: id, title: "第 \(index + 1) 节", resource: resource, depth: 0)
            }
            guard !chapters.isEmpty else { throw EPUBError.invalidPackage }
            return EPUBPublication(root: root, title: package.title.trimmingCharacters(in: .whitespacesAndNewlines), chapters: chapters)
        } catch { try? FileManager.default.removeItem(at: root); throw error }
    }
}
