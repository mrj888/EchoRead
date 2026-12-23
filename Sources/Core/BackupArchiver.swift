import Foundation
import ZIPFoundation

public enum BackupArchiver {
    public static func zipDirectory(at sourceDir: URL, to destinationZip: URL) throws {
        if FileManager.default.fileExists(atPath: destinationZip.path) {
            try FileManager.default.removeItem(at: destinationZip)
        }
        try FileManager.default.zipItem(at: sourceDir, to: destinationZip, shouldKeepParent: false)
    }

    public static func unzipArchive(at zipURL: URL, to destinationDir: URL) throws {
        if FileManager.default.fileExists(atPath: destinationDir.path) {
            try FileManager.default.removeItem(at: destinationDir)
        }
        try FileManager.default.createDirectory(at: destinationDir, withIntermediateDirectories: true)
        try FileManager.default.unzipItem(at: zipURL, to: destinationDir)
    }

    /// Reads a single small entry (e.g. `backup.json`) from a zip archive without unpacking the entire archive.
    public static func readEntryData(_ entryPath: String, from zipURL: URL) -> Data? {
        guard let archive = Archive(url: zipURL, accessMode: .read),
              let entry = archive[entryPath] else {
            return nil
        }
        var data = Data()
        do {
            _ = try archive.extract(entry) { chunk in
                data.append(chunk)
            }
            return data.isEmpty ? nil : data
        } catch {
            return nil
        }
    }
}
