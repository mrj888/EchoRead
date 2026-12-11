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
}
