import Foundation
import CryptoKit
import Darwin

/// Each published manifest names all objects needed for that restore point.
struct BackupManifest: Codable, Equatable {
    struct Document: Codable, Equatable {
        var metadata: DocumentIndexEntry
        var body: String
    }
    var format = "looma-snapshot-v2"
    var settings: String
    var ideas: [String]
    var projects: [String]
    var tasks: [String]
    var documents: [Document]
    var sessions: [String]
    var drafts: [String]
    var attachments: [String: String]
}

struct VersionedBackup {
    let root: URL
    let secret: String
    let encrypted: Bool
    static let snapshots = "快照"
    static let objects = "内容库"
    enum Kind: String, CaseIterable {
        case settings = "设置", ideas = "想法", projects = "项目", tasks = "任务"
        case documents = "文档", sessions = "AI会话", drafts = "会话草稿"
        var suffix: String { self == .documents ? ".md" : ".json" }
    }
    static func encoder() -> JSONEncoder {
        let e = JSONEncoder()
        e.dateEncodingStrategy = .iso8601
        e.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        return e
    }
    static func decoder() -> JSONDecoder {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .iso8601
        return d
    }
    static func fingerprint(_ data: Data, secret: String?) throws -> String {
        if let secret { return String(try BackupCrypto.encryptedBlobFileName(for: data, passphrase: secret).prefix(64)) }
        return SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }
    static func invalid(_ message: String) -> NSError {
        NSError(domain: "LoomaBackup", code: 422, userInfo: [NSLocalizedDescriptionKey: message])
    }
    static func withLock<T>(root: URL, _ body: () throws -> T) throws -> T {
        let fd = open(root.path, O_RDONLY)
        guard fd >= 0 else { throw invalid("无法打开备份目录") }
        defer { close(fd) }
        guard flock(fd, LOCK_EX) == 0 else { throw invalid("无法锁定备份目录") }
        defer { flock(fd, LOCK_UN) }
        return try body()
    }
    static func repository(for manifest: URL) -> URL {
        let parent = manifest.deletingLastPathComponent()
        return parent.lastPathComponent == snapshots ? parent.deletingLastPathComponent() : parent
    }
    static func validateFile(_ url: URL, within root: URL) throws {
        let directory = try LocalFileExchange.canonicalPath(root)
        let child = try LocalFileExchange.canonicalPath(url)
        guard child != directory, child.hasPrefix(directory == "/" ? "/" : directory + "/") else {
            throw invalid("备份路径超出所选目录")
        }
    }
    private func objectURL(_ name: String, _ kind: Kind) throws -> URL {
        let suffix = kind.suffix + (encrypted ? ".enc" : "")
        guard name.count == 64 + suffix.count, name.hasSuffix(suffix),
              name.prefix(64).allSatisfy({ "0123456789abcdef".contains($0) }) else { throw Self.invalid("内容引用格式无效") }
        let url = root.appendingPathComponent(Self.objects).appendingPathComponent(kind.rawValue).appendingPathComponent(name)
        try Self.validateFile(url, within: root)
        return url
    }
    private func load(_ ref: String, _ kind: Kind) throws -> Data {
        let raw = try Data(contentsOf: objectURL(ref, kind))
        let plain = encrypted ? try BackupCrypto.decrypt(envelopeData: raw, passphrase: secret) : raw
        guard try Self.fingerprint(plain, secret: encrypted ? secret : nil) == String(ref.prefix(64)) else {
            throw Self.invalid("备份内容校验失败：\(kind.rawValue)")
        }
        return plain
    }
    private func put(_ data: Data, _ kind: Kind) throws -> String {
        let name = try Self.fingerprint(data, secret: encrypted ? secret : nil) + kind.suffix + (encrypted ? ".enc" : "")
        let url = try objectURL(name, kind)
        if !FileManager.default.fileExists(atPath: url.path) {
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            let bytes = encrypted ? try BackupCrypto.encrypt(plaintext: data, passphrase: secret) : data
            try bytes.write(to: url, options: .atomic)
        }
        guard try load(name, kind) == data else { throw Self.invalid("写入内容未通过校验") }
        return name
    }
    func manifest(for db: PersistedDatabase) throws -> BackupManifest {
        let encoder = Self.encoder()
        func refs<T: Encodable>(_ items: [T], _ kind: Kind) throws -> [String] {
            try items.map { try put(encoder.encode($0), kind) }
        }
        var settings = BackupService.sanitizedSettingsForBackup(db.settings)
        let sessions = settings.savedAISessions
        let drafts = settings.tempAIDrafts
        settings.savedAISessions = []
        settings.tempAIDrafts = []
        // These fields describe the live backup job, not the recoverable user content.
        settings.backupEnabled = true
        settings.backupHistory = []
        settings.lastBackupDate = nil
        settings.hasPendingChanges = false
        return try BackupManifest(settings: put(encoder.encode(settings), .settings),
            ideas: refs(db.ideas, .ideas), projects: refs(db.projects, .projects), tasks: refs(db.tasks, .tasks),
            documents: db.documents.map { try .init(metadata: DocumentIndexEntry($0), body: put(Data($0.content.utf8), .documents)) },
            sessions: refs(sessions, .sessions), drafts: refs(drafts, .drafts), attachments: db.blobAttachmentRefs ?? [:])
    }
    func hydrate(_ manifest: BackupManifest) throws -> PersistedDatabase {
        guard manifest.format == "looma-snapshot-v2" else { throw Self.invalid("未知的快照版本") }
        let decoder = Self.decoder()
        func entries<T: Decodable>(_ type: T.Type, _ refs: [String], _ kind: Kind) throws -> [T] {
            try refs.map { try decoder.decode(type, from: load($0, kind)) }
        }
        var settings = try decoder.decode(AppSettings.self, from: load(manifest.settings, .settings))
        settings.savedAISessions = try entries(SavedAISession.self, manifest.sessions, .sessions)
        settings.tempAIDrafts = try entries(TempAIDraft.self, manifest.drafts, .drafts)
        let docs = try manifest.documents.map { doc -> MarkdownDocument in
            let m = doc.metadata
            guard let content = try String(data: load(doc.body, .documents), encoding: .utf8) else { throw Self.invalid("文档编码无效") }
            return MarkdownDocument(id: m.id, title: m.title, content: content, createdAt: m.createdAt, updatedAt: m.updatedAt,
                                    isDeleted: m.isDeleted, deletedAt: m.deletedAt, autoProjectId: m.autoProjectId)
        }
        return try PersistedDatabase(ideas: entries(Idea.self, manifest.ideas, .ideas),
                                     projects: entries(Project.self, manifest.projects, .projects),
                                     tasks: entries(TaskCard.self, manifest.tasks, .tasks), documents: docs,
                                     settings: settings, blobAttachmentRefs: manifest.attachments)
    }
    func publish(_ manifest: BackupManifest, to url: URL) throws {
        let encoded = try Self.encoder().encode(manifest)
        let bytes = encrypted ? try BackupCrypto.encrypt(plaintext: encoded, passphrase: secret) : encoded
        try Self.validateFile(url, within: root)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try bytes.write(to: url, options: [.atomic])
        guard try Data(contentsOf: url) == bytes else { throw Self.invalid("快照清单写入校验失败") }
    }
    func encryptManifest(_ old: BackupManifest, blobs: URL) throws -> BackupManifest {
        let source = VersionedBackup(root: root, secret: "", encrypted: false)
        func convert(_ ref: String, _ kind: Kind) throws -> String {
            try put(source.load(ref, kind), kind)
        }
        var next = old
        next.settings = try convert(old.settings, .settings)
        next.ideas = try old.ideas.map { try convert($0, .ideas) }
        next.tasks = try old.tasks.map { try convert($0, .tasks) }
        next.projects = try old.projects.map { try convert($0, .projects) }
        next.sessions = try old.sessions.map { try convert($0, .sessions) }
        next.drafts = try old.drafts.map { try convert($0, .drafts) }
        next.documents = try old.documents.map { try .init(metadata: $0.metadata, body: convert($0.body, .documents)) }
        var db = PersistedDatabase(ideas: [], projects: [], tasks: [], documents: [], settings: AppSettings())
        db.bundledAttachments = try old.attachments.mapValues { try BackupService.readAttachment($0, in: [blobs], passphrase: "") }
        _ = try BackupService.externalizeAttachmentsToBlobPool(database: &db, blobDirectoryURL: blobs, encrypt: true, passphrase: secret)
        next.attachments = db.blobAttachmentRefs ?? [:]
        return next
    }
    func collectObjects(referencedBy manifests: [BackupManifest]) throws {
        let fm = FileManager.default
        var names = Set<String>()
        for m in manifests {
            names.insert(m.settings)
            for group in [m.ideas, m.projects, m.tasks, m.sessions, m.drafts, m.documents.map(\.body)] { names.formUnion(group) }
        }
        for kind in Kind.allCases {
            let dir = root.appendingPathComponent(Self.objects).appendingPathComponent(kind.rawValue)
            try Self.validateFile(dir, within: root)
            guard fm.fileExists(atPath: dir.path) else { continue }
            for url in try fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: [.isRegularFileKey]) {
                let name = url.lastPathComponent
                let suffix = String(name.dropFirst(64))
                guard name.count > 64, name.prefix(64).allSatisfy({ "0123456789abcdef".contains($0) }),
                      [kind.suffix, kind.suffix + ".enc"].contains(suffix), !names.contains(name) else { continue }
                try fm.removeItem(at: url)
            }
        }
    }
}

extension BackupService {
    /// Strict enumeration for retention and migration. An unreadable directory must never
    /// look like an empty set of references during garbage collection.
    static func managedSnapshots(root: URL, safety: URL?) throws -> [URL] {
        let fm = FileManager.default
        var result: [URL] = []
        for dir in Set([root, root.appendingPathComponent(VersionedBackup.snapshots)] + [safety].compactMap { $0 }) {
            guard fm.fileExists(atPath: dir.path) else { continue }
            for url in try fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: [.isRegularFileKey]) {
                let n = url.lastPathComponent
                if (n.hasPrefix("looma-snapshot-") || n.hasPrefix("looma-pre-restore-")) &&
                    (n.hasSuffix(".json") || n.hasSuffix(".looma.enc")) {
                    try VersionedBackup.validateFile(url, within: dir)
                    result.append(url)
                }
            }
        }
        return result.sorted {
            let a = (try? $0.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
            let b = (try? $1.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
            return a == b ? $0.path > $1.path : a > b
        }
    }

    private static func migratePlainHistory(_ urls: [URL], repo: VersionedBackup, blobs: URL) throws {
        let fm = FileManager.default
        for url in urls {
            let raw = try Data(contentsOf: url)
            if (try? JSONDecoder().decode(EncryptedBackupEnvelope.self, from: raw))?.format == "looma-e2ee-v1" { continue }
            let date = try url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate
            let data: Data
            if let manifest = try? VersionedBackup.decoder().decode(BackupManifest.self, from: raw), manifest.format == "looma-snapshot-v2" {
                data = try VersionedBackup.encoder().encode(repo.encryptManifest(manifest, blobs: blobs))
            } else {
                let db = try VersionedBackup.decoder().decode(PersistedDatabase.self, from: raw)
                if let refs = db.blobAttachmentRefs, !refs.isEmpty {
                    let dirs = [blobs, url.deletingLastPathComponent().appendingPathComponent("blobs")]
                    var fields = try JSONSerialization.jsonObject(with: raw) as? [String: Any] ?? [:]
                    var bundled = fields["bundledAttachments"] as? [String: String] ?? [:]
                    for (path, name) in refs {
                        bundled[path] = try readAttachment(name, in: dirs, passphrase: "").base64EncodedString()
                    }
                    fields["bundledAttachments"] = bundled
                    fields.removeValue(forKey: "blobAttachmentRefs")
                    data = try JSONSerialization.data(withJSONObject: fields, options: [.sortedKeys])
                } else { data = raw }
            }
            let sealed = try BackupCrypto.encrypt(plaintext: data, passphrase: repo.secret)
            guard try BackupCrypto.decrypt(envelopeData: sealed, passphrase: repo.secret) == data else { throw BackupCryptoError.decryptionFailed }
            // Preserve history links and timestamps, including legacy .json filenames.
            try sealed.write(to: url, options: .atomic)
            guard try Data(contentsOf: url) == sealed else { throw VersionedBackup.invalid("历史快照写入校验失败") }
            if let date { try fm.setAttributes([.modificationDate: date], ofItemAtPath: url.path) }
        }
    }

    static func writeLocalVersion(database: PersistedDatabase, settings: AppSettings, root: URL, secret: String,
                                  dataDirectory: URL?, now: Date, automatic: Bool) throws -> BackupExecutionResult {
        let encrypted = settings.backupEncryptionEnabled
        let repo = VersionedBackup(root: root, secret: secret, encrypted: encrypted)
        let blobs = root.appendingPathComponent("blobs", isDirectory: true)
        try VersionedBackup.validateFile(blobs, within: root)
        let safety = dataDirectory?.appendingPathComponent("pre_restore_snapshots", isDirectory: true)
        let previous = try managedSnapshots(root: root, safety: safety)
        var migrationWarning: String?
        if encrypted {
            do { try migratePlainHistory(previous, repo: repo, blobs: blobs) }
            catch { migrationWarning = error.localizedDescription }
        }

        var db = database
        bundleReferencedAttachments(into: &db, dataDirectoryURL: dataDirectory, includeAttachments: settings.includeAttachments)
        let stats = try externalizeAttachmentsToBlobPool(database: &db, blobDirectoryURL: blobs, encrypt: encrypted, passphrase: secret)
        let manifest = try repo.manifest(for: db)
        let regular = previous.filter { $0.lastPathComponent.hasPrefix("looma-snapshot-") }
        var url: URL?
        if automatic, let latest = regular.first, let raw = try? Data(contentsOf: latest),
           let plain = try? plaintext(raw, passphrase: secret), encrypted == (plain != raw),
           plain == (try VersionedBackup.encoder().encode(manifest)) {
            url = latest
        }
        let skipped = url != nil
        let df = DateFormatter()
        df.locale = Locale(identifier: "en_US_POSIX")
        df.dateFormat = "yyyyMMdd-HHmmss-SSS"
        let target = url ?? root.appendingPathComponent(VersionedBackup.snapshots).appendingPathComponent(
            "looma-snapshot-\(df.string(from: now))-\(UUID().uuidString).\(encrypted ? "looma.enc" : "json")")
        if !skipped {
            try repo.publish(manifest, to: target)
            _ = try inspectSnapshot(at: target, passphrase: secret)
            try FileManager.default.setAttributes([.modificationDate: now], ofItemAtPath: target.path)
        }
        if migrationWarning == nil && settings.backupRetentionCount > 0 {
            let retained = [target] + regular.filter { $0 != target }
            for expired in retained.dropFirst(settings.backupRetentionCount) { try FileManager.default.removeItem(at: expired) }
        }
        // Read every surviving manifest before removing any unreferenced content. Old encrypted
        // snapshots with an unavailable passphrase still coexist and remain restorable.
        let remaining = try managedSnapshots(root: root, safety: safety)
        var refs: [BackupManifest] = []
        var canCollect = true
        for snap in remaining {
            let data = try Data(contentsOf: snap)
            guard let plain = try? plaintext(data, passphrase: secret) else { canCollect = false; break }
            if let m = try? VersionedBackup.decoder().decode(BackupManifest.self, from: plain), m.format == "looma-snapshot-v2" {
                refs.append(m)
            } else if (try? VersionedBackup.decoder().decode(PersistedDatabase.self, from: plain)) == nil {
                canCollect = false
                break
            }
        }
        if migrationWarning == nil && canCollect && (settings.backupRetentionCount > 0 || encrypted) {
            try repo.collectObjects(referencedBy: refs)
            _ = collectOrphanedBlobs(in: root, preRestoreDirectoryURL: safety, passphrase: secret,
                                     minOrphanAgeSeconds: encrypted ? 0 : 3600)
        }
        let bytes = try target.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
        let warning = migrationWarning.map { " · 历史转换未完成：\($0)" } ?? ""
        return BackupExecutionResult(ok: true, message: skipped ? "没有数据变化" : "已保存版本快照",
            detail: (skipped ? "沿用上一个恢复时间点" : target.lastPathComponent) + warning, filePath: target.path,
            byteCount: bytes, isEncrypted: encrypted, historyMigrationIncomplete: migrationWarning != nil, skippedUnchanged: skipped,
            newBlobsWritten: stats.newBlobsWritten, deduplicatedBlobsSkipped: stats.deduplicatedBlobsSkipped)
    }

    static func exportPortable(_ snapshot: URL, to destination: URL, directories: [URL],
                               readSecret: String, writeSecret: String?) throws {
        let db = try portable(inspectSnapshot(at: snapshot, passphrase: readSecret),
                              directories: directories, passphrase: readSecret)
        let plain = try VersionedBackup.encoder().encode(db)
        let output = try writeSecret.map { try BackupCrypto.encrypt(plaintext: plain, passphrase: $0) } ?? plain
        _ = try inspectSnapshotPayload(output, passphrase: writeSecret ?? "")
        try output.write(to: destination, options: .atomic)
    }
}
