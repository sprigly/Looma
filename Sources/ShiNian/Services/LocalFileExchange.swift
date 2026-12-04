import Darwin
import Foundation

enum LocalFileExchange {
    static func localURL(_ value: String?) throws -> URL {
        let path = ((value ?? "") as NSString).expandingTildeInPath
        guard path.hasPrefix("/"), !path.contains("\u{0}") else { throw VersionedBackup.invalid("请提供本机绝对路径或 ~/ 路径。") }
        return URL(fileURLWithPath: path).standardizedFileURL
    }

    /// Resolve the existing prefix even if the export or its parent directories have yet to be created.
    static func canonicalPath(_ url: URL) throws -> String {
        var current = url
        var missing: [String] = []
        while true {
            if let resolved = realpath(current.path, nil) {
                defer { free(resolved) }
                return missing.reversed().reduce(URL(fileURLWithPath: String(cString: resolved))) {
                    $0.appendingPathComponent($1)
                }.path
            }
            let code = errno
            var info = stat()
            guard code == ENOENT, lstat(current.path, &info) != 0, errno == ENOENT else {
                throw NSError(domain: NSPOSIXErrorDomain, code: Int(code))
            }
            let parent = current.deletingLastPathComponent()
            guard parent.path != current.path else { throw CocoaError(.fileNoSuchFile) }
            missing.append(current.lastPathComponent)
            current = parent
        }
    }

    static func regularFile(_ url: URL) throws -> URL {
        guard try url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile == true else {
            throw VersionedBackup.invalid("路径未指向普通文件。")
        }
        return url
    }

    /// NSSavePanel confirms replacing an existing file. Path-based exports publish exclusively.
    static func publish(to url: URL, replacing: Bool, write: (URL) throws -> Void) throws {
        if replacing { try write(url); return }
        let temporary = url.deletingLastPathComponent().appendingPathComponent(".looma-export-" + UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: temporary) }
        try write(temporary)
        guard renamex_np(temporary.path, url.path, UInt32(RENAME_EXCL)) == 0 else {
            let code = errno
            if code == EEXIST { throw VersionedBackup.invalid("目标文件已存在，请指定新的文件名。") }
            throw NSError(domain: NSPOSIXErrorDomain, code: Int(code))
        }
    }
}
