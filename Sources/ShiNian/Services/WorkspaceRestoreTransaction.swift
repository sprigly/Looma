import Darwin
import Foundation

/// A pending directory is a write-ahead record. Moving it away after verification
/// commits the restore. Until then, restarting the app rolls back to the old files.
enum WorkspaceRestoreTransaction {
    private struct Entry: Codable {
        let path: String
        let originalDigest: String?
        let incomingDigest: String?
        let newDirectoryCount: Int
    }

    private static let fm = FileManager.default
    private static let pendingName = ".looma-restore-pending"
    private static let journal = ".journal.json"

    static func hasPendingRecovery(in root: URL) -> Bool {
        fm.fileExists(atPath: root.appendingPathComponent(pendingName).path)
    }

    static func recoverIfNeeded(in root: URL) throws {
        guard hasPendingRecovery(in: root) else { return }
        try VersionedBackup.withLock(root: root) {
            guard hasPendingRecovery(in: root) else { return }
            let pending = root.appendingPathComponent(pendingName, isDirectory: true)
            try validateLocation(pending, in: root)
            let file = pending.appendingPathComponent(journal)
            try validateLocation(file, in: pending)
            let entries = try JSONDecoder().decode([Entry].self, from: Data(contentsOf: file))
            try rollback(entries, in: root, pending: pending)
        }
    }

    static func commit(in root: URL, stage: URL, installing: [String], removing: [String],
                       verify: () throws -> Void) throws {
        try VersionedBackup.withLock(root: root) {
            guard !hasPendingRecovery(in: root) else {
                throw VersionedBackup.invalid("存在未完成的恢复，请重新加载资料库。")
            }
            let pending = root.appendingPathComponent(pendingName, isDirectory: true)
            let paths = installing + removing
            guard Set(paths).count == paths.count else { throw VersionedBackup.invalid("恢复目标中存在重复路径。") }
            let entries = try paths.enumerated().map { index, path in
                let live = try managedFile(path, in: root)
                var parent = live.deletingLastPathComponent()
                var newDirectories = 0
                while parent.path != root.path && !fm.fileExists(atPath: parent.path) {
                    newDirectories += 1
                    parent.deleteLastPathComponent()
                }
                let digest = index < installing.count ? try fingerprint(managedFile(path, in: stage)) : nil
                let original = fm.fileExists(atPath: live.path) ? try fingerprint(live) : nil
                return Entry(path: path, originalDigest: original,
                             incomingDigest: digest, newDirectoryCount: newDirectories)
            }
            let plan = stage.appendingPathComponent(journal)
            try JSONEncoder().encode(entries).write(to: plan, options: .atomic)
            try moveExclusively(stage, to: pending)
            do {
                for (index, entry) in entries.enumerated() {
                    let live = root.appendingPathComponent(entry.path)
                    if entry.originalDigest != nil {
                        try moveExclusively(live, to: pending.appendingPathComponent(".old-\(index)"))
                    }
                    if entry.incomingDigest != nil {
                        try fm.createDirectory(at: live.deletingLastPathComponent(), withIntermediateDirectories: true)
                        try moveExclusively(pending.appendingPathComponent(entry.path), to: live)
                    }
                }
                try verify()
                try finish(pending)
            } catch {
                try rollback(entries, in: root, pending: pending)
                throw error
            }
        }
    }

    /// Each rename is also its own progress marker. Replaying a partially completed
    /// rollback never deletes a file that was already restored.
    private static func rollback(_ entries: [Entry], in root: URL, pending: URL) throws {
        for (index, entry) in entries.enumerated().reversed() {
            let live = try managedFile(entry.path, in: root)
            let old = pending.appendingPathComponent(".old-\(index)")
            if let digest = entry.originalDigest {
                let hasSavedCopy = fm.fileExists(atPath: old.path)
                if hasSavedCopy {
                    try validateLocation(old, in: pending)
                    _ = try LocalFileExchange.regularFile(old)
                }
                // A missing saved copy is only safe if the live file is already the original.
                guard try fingerprint(hasSavedCopy ? old : live) == digest else {
                    throw VersionedBackup.invalid("恢复所需的原文件校验失败，已保留现场：\(entry.path)")
                }
                if !hasSavedCopy { continue }
            }
            if let digest = entry.incomingDigest {
                let staged = try managedFile(entry.path, in: pending)
                if !fm.fileExists(atPath: staged.path), fm.fileExists(atPath: live.path) {
                    // Never discard a file that changed outside Looma while the app was stopped.
                    guard try fingerprint(live) == digest else {
                        throw VersionedBackup.invalid("文件在恢复期间发生变化，已保留两个版本：\(entry.path)")
                    }
                    try moveExclusively(live, to: staged)
                }
            }
            if entry.originalDigest != nil {
                try moveExclusively(old, to: live)
            } else {
                var parent = live.deletingLastPathComponent()
                for _ in 0..<max(0, entry.newDirectoryCount) {
                    guard parent.path != root.path, rmdir(parent.path) == 0 else { break }
                    parent.deleteLastPathComponent()
                }
            }
        }
        try finish(pending)
    }

    private static func fingerprint(_ url: URL) throws -> String {
        try VersionedBackup.fingerprint(Data(contentsOf: url, options: .mappedIfSafe), secret: nil)
    }

    private static func finish(_ pending: URL) throws {
        let retired = pending.deletingLastPathComponent().appendingPathComponent(".looma-restore-retired-\(UUID())")
        try moveExclusively(pending, to: retired)
        try? fm.removeItem(at: retired)
    }

    private static func moveExclusively(_ source: URL, to target: URL) throws {
        guard renamex_np(source.path, target.path, UInt32(RENAME_EXCL)) == 0 else {
            throw NSError(domain: NSPOSIXErrorDomain, code: Int(errno))
        }
    }

    // A journal can survive across launches. Recheck its paths before touching the workspace.
    private static func managedFile(_ path: String, in root: URL) throws -> URL {
        let url = root.appendingPathComponent(path)
        let stem = url.deletingPathExtension().lastPathComponent
        let fixed = ["workspace.json", "documents/index.json", "ai_sessions/index.json", "ai_sessions/drafts.json"]
        let shard = UUID(uuidString: stem) != nil && (path == "documents/\(stem).md" || path == "ai_sessions/\(stem).json")
        guard fixed.contains(path) || shard || BackupService.validatedAttachmentRelativePath(path) == path else {
            throw VersionedBackup.invalid("恢复记录包含无效文件路径。")
        }
        try validateLocation(url, in: root)
        if fm.fileExists(atPath: url.path) { _ = try LocalFileExchange.regularFile(url) }
        return url
    }

    private static func validateLocation(_ url: URL, in root: URL) throws {
        let relative = String(url.path.dropFirst(root.path.count))
        let expected = try LocalFileExchange.canonicalPath(root) + relative
        guard try LocalFileExchange.canonicalPath(url) == expected else {
            throw VersionedBackup.invalid("恢复路径包含符号链接，已取消写入。")
        }
    }
}
