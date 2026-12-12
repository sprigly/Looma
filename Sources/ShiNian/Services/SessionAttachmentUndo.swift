import Foundation

/// Keep only the files touched by a single-session restore. Save both versions outside
/// the workspace so they never enter subsequent backups or keep large payloads in RAM.
final class SessionAttachmentUndo {
    private struct Change {
        let path: String
        let before: URL?
        let after: URL
    }

    private let directory: URL
    private let changes: [Change]

    init?(
        restoring sessionID: UUID,
        from snapshot: PersistedDatabase,
        in workspace: URL,
        blobDirectories: [URL],
        passphrase: String
    ) throws {
        let prefix = "ai_sessions/attachments/\(sessionID)/"
        let paths = Set(snapshot.bundledAttachments?.keys.filter { $0.hasPrefix(prefix) } ?? [])
            .union(snapshot.blobAttachmentRefs?.keys.filter { $0.hasPrefix(prefix) } ?? [])
        guard !paths.isEmpty else { return nil }

        let fm = FileManager.default
        let directory = fm.temporaryDirectory.appendingPathComponent("looma-undo-\(UUID())", isDirectory: true)
        try fm.createDirectory(at: directory, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        do {
            try BackupService.materializeAttachments(
                from: snapshot, onlyRelativePaths: paths, into: directory,
                blobSearchDirectories: blobDirectories, passphrase: passphrase
            )
            var changes: [Change] = []
            for path in paths.sorted() {
                let file = try Self.target(path, in: workspace)
                let incoming = directory.appendingPathComponent(path)
                var previous: URL?
                if fm.fileExists(atPath: file.path) {
                    if fm.contentsEqual(atPath: file.path, andPath: incoming.path) { continue }
                    let copy = directory.appendingPathComponent(UUID().uuidString)
                    try fm.copyItem(at: file, to: copy)
                    previous = copy
                }
                changes.append(Change(path: path, before: previous, after: incoming))
            }
            guard !changes.isEmpty else {
                try fm.removeItem(at: directory)
                return nil
            }
            self.directory = directory
            self.changes = changes
        } catch {
            try? fm.removeItem(at: directory)
            throw error
        }
    }

    deinit {
        try? FileManager.default.removeItem(at: directory)
    }

    private static func target(_ path: String, in workspace: URL) throws -> URL {
        let file = workspace.appendingPathComponent(path)
        let root = try LocalFileExchange.canonicalPath(workspace)
        guard BackupService.validatedAttachmentRelativePath(path) == path,
              try LocalFileExchange.canonicalPath(file) == root + "/" + path else {
            throw VersionedBackup.invalid("会话附件路径无效。")
        }
        if FileManager.default.fileExists(atPath: file.path) {
            _ = try LocalFileExchange.regularFile(file)
        }
        return file
    }

    /// Check every target first, including files newly introduced by this restore.
    /// Refuse to overwrite later edits even if the session metadata is unchanged.
    func apply(in workspace: URL, undo: Bool) throws {
        let fm = FileManager.default
        let operations = try changes.map { change -> (target: URL, from: URL?, to: URL?) in
            let target = try Self.target(change.path, in: workspace)
            let from = undo ? change.after : change.before
            let to = undo ? change.before : change.after
            let matches = from.map { fm.contentsEqual(atPath: target.path, andPath: $0.path) }
                ?? !fm.fileExists(atPath: target.path)
            guard matches, to.map({ fm.isReadableFile(atPath: $0.path) }) ?? true else {
                throw VersionedBackup.invalid("会话附件已变化或无法读取，未覆盖当前内容。")
            }
            return (target, from, to)
        }
        func write(_ source: URL?, to target: URL) throws {
            if let source {
                try fm.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
                try Data(contentsOf: source).write(to: target, options: .atomic)
            } else {
                try fm.removeItem(at: target)
            }
        }
        var applied = 0
        do {
            for op in operations {
                try write(op.to, to: op.target)
                applied += 1
            }
        } catch {
            for op in operations.prefix(applied).reversed() {
                try write(op.from, to: op.target)
            }
            throw error
        }
    }
}
