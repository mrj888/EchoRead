import Foundation
import ZIPFoundation
public struct EPUBPublication {
    public let root: URL
    public let title: String
    public let chapters: [Chapter]
}
public enum EPUBError: Error { case unsafePath, invalidContainer, invalidPackage, tooLarge, unsupported }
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
    public static func safeURL(_ path: String, in root: URL) throws -> URL {
        guard !path.hasPrefix("/"), !path.contains("\\"), !path.contains(":"), let decoded = path.removingPercentEncoding else { throw EPUBError.unsafePath }
        let url = root.appendingPathComponent(decoded).standardizedFileURL
        guard url.path.hasPrefix(root.standardizedFileURL.path + "/") else { throw EPUBError.unsafePath }
        return url
    }
    public static func open(_ url: URL, into root: URL) throws -> EPUBPublication {
        let archive = try Archive(url: url, accessMode: .read)
        var total: UInt64 = 0
        var count = 0
        for entry in archive {
            count += 1
            guard count <= 10000 else { throw EPUBError.tooLarge }
            _ = try safeURL(entry.path, in: root)
            guard entry.type != .symlink else { throw EPUBError.unsafePath }
            total += UInt64(entry.uncompressedSize)
            guard total <= 128 * 1024 * 1024 else { throw EPUBError.tooLarge }
        }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        do {
            for entry in archive { _ = try archive.extract(entry, to: safeURL(entry.path, in: root)) }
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
                let file = try safeURL(base.isEmpty ? href : base + "/" + href, in: root)
                guard FileManager.default.fileExists(atPath: file.path) else { throw EPUBError.invalidPackage }
                let resource = String(file.path.dropFirst(root.path.count + 1))
                return Chapter(id: id, title: "第 \(index + 1) 节", resource: resource, depth: 0)
            }
            guard !chapters.isEmpty else { throw EPUBError.invalidPackage }
            return EPUBPublication(root: root, title: package.title.trimmingCharacters(in: .whitespacesAndNewlines), chapters: chapters)
        } catch { try? FileManager.default.removeItem(at: root); throw error }
    }
}
