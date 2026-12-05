import Foundation
import UIKit

enum Storage {
    static var importsDir: URL { dir(FileManager.default.temporaryDirectory.appendingPathComponent("Imports", isDirectory: true)) }
    static var workDir: URL { dir(FileManager.default.temporaryDirectory.appendingPathComponent("Work", isDirectory: true)) }

    /// Shows up in the Files app as On My iPhone > PoseGrab.
    static var filesRoot: URL {
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        return dir(docs.appendingPathComponent("PoseGrab", isDirectory: true))
    }

    static func dir(_ u: URL) -> URL {
        try? FileManager.default.createDirectory(at: u, withIntermediateDirectories: true)
        return u
    }

    /// A folder for one video's photos. Never overwrites an earlier one: adds " 2", " 3"...
    static func uniqueFolder(named base: String, inFiles: Bool) -> URL {
        let root = inFiles ? filesRoot : workDir
        var url = root.appendingPathComponent(base, isDirectory: true)
        var n = 2
        while FileManager.default.fileExists(atPath: url.path) {
            url = root.appendingPathComponent("\(base) \(n)", isDirectory: true)
            n += 1
        }
        return dir(url)
    }

    static func importCopy(of src: URL) throws -> URL {
        let folder = dir(importsDir.appendingPathComponent(UUID().uuidString, isDirectory: true))
        let dest = folder.appendingPathComponent(src.lastPathComponent.isEmpty ? "video.mov" : src.lastPathComponent)
        try FileManager.default.copyItem(at: src, to: dest)
        return dest
    }

    static func filesFolderSize() -> Int {
        guard let e = FileManager.default.enumerator(at: filesRoot, includingPropertiesForKeys: [.fileSizeKey]) else { return 0 }
        var total = 0
        for case let u as URL in e { total += (try? u.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0 }
        return total
    }
}
