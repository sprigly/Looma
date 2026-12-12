import Foundation
import CryptoKit
import Security
import CommonCrypto

// MARK: - Snapshot Discovery, Diff, Blob Pool & Cloud Document Version Models

enum BackupDiffEntityKind: String, Codable, Equatable {
    case project
    case document
    case task
    case idea
    case session

    var label: String {
        switch self {
        case .project: return "项目"
        case .document: return "文档"
        case .task: return "任务"
        case .idea: return "想法"
        case .session: return "AI 会话"
        }
    }
}

struct BackupSnapshotItem: Identifiable, Equatable {
    let id: String
    let fileURL: URL
    let fileName: String
    let timestamp: Date
    let byteCount: Int
    let isEncrypted: Bool
    let isPreRestoreSafety: Bool
    let summary: String?
    let sourceLabel: String
}

struct BackupDiffEntry: Identifiable, Equatable {
    let id: String
    let entityKind: String
    let title: String
    let detail: String?
    var kind: BackupDiffEntityKind? = nil
    var entityUUID: UUID? = nil
}

struct BackupEntityCounts: Equatable {
    let projects: Int
    let tasks: Int
    let documents: Int
    let ideas: Int
    let sessions: Int
    let attachments: Int
}

struct BackupDiffReport: Equatable {
    let currentCounts: BackupEntityCounts
    let snapshotCounts: BackupEntityCounts
    /// Items present in the snapshot (active) that are currently missing or deleted.
    let willRecover: [BackupDiffEntry]
    /// Items present in both whose title, content, or state changed since the snapshot.
    let willRevert: [BackupDiffEntry]
    /// Items created after the snapshot (present now, absent in snapshot).
    let willRemove: [BackupDiffEntry]
    let unchangedCount: Int

    var hasAnyDifference: Bool {
        !willRecover.isEmpty || !willRevert.isEmpty || !willRemove.isEmpty
    }
}

struct BackupBlobPoolStats: Equatable {
    let totalBlobCount: Int
    let totalBytes: Int64
    let orphanBlobCount: Int
    let orphanBytes: Int64
    let unreadableEncryptedSnapshots: Int
}

struct DocumentCloudVersion: Identifiable, Equatable {
    let id: String
    let snapshot: BackupSnapshotItem
    let title: String
    let content: String
    let updatedAt: Date
    let charDeltaFromPrevious: Int?
    let matchesCurrent: Bool
}

struct DocumentCloudVersionScanResult: Equatable {
    let versions: [DocumentCloudVersion]
    let lockedEncryptedSnapshotCount: Int
    let scannedSnapshotCount: Int
}

struct MarkdownDiffLine: Identifiable, Equatable {
    enum Kind: Equatable { case same, added, removed }
    let id: Int
    let kind: Kind
    let text: String
}

enum MarkdownLineDiff {
    /// Computes line-level diff showing what changes if `current` is replaced with `target`
    /// (`removed` = lines in current that will be reverted; `added` = lines in target that will be restored).
    static func compute(current: String, target: String) -> [MarkdownDiffLine] {
        let a = current.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n")
        let b = target.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n")

        // Guard against quadratic DP explosion on very large files (> 600 lines)
        if a.count * b.count > 360_000 {
            return computeFastLinearFallback(currentLines: a, targetLines: b)
        }

        let m = a.count
        let n = b.count
        var dp = Array(repeating: Array(repeating: 0, count: n + 1), count: m + 1)
        if m > 0 && n > 0 {
            for i in stride(from: m - 1, through: 0, by: -1) {
                for j in stride(from: n - 1, through: 0, by: -1) {
                    if a[i] == b[j] {
                        dp[i][j] = dp[i + 1][j + 1] + 1
                    } else {
                        dp[i][j] = max(dp[i + 1][j], dp[i][j + 1])
                    }
                }
            }
        }

        var result: [MarkdownDiffLine] = []
        result.reserveCapacity(max(m, n))
        var i = 0, j = 0, idx = 0
        while i < m && j < n {
            if a[i] == b[j] {
                result.append(MarkdownDiffLine(id: idx, kind: .same, text: a[i]))
                i += 1; j += 1
            } else if dp[i + 1][j] >= dp[i][j + 1] {
                result.append(MarkdownDiffLine(id: idx, kind: .removed, text: a[i]))
                i += 1
            } else {
                result.append(MarkdownDiffLine(id: idx, kind: .added, text: b[j]))
                j += 1
            }
            idx += 1
        }
        while i < m {
            result.append(MarkdownDiffLine(id: idx, kind: .removed, text: a[i]))
            i += 1; idx += 1
        }
        while j < n {
            result.append(MarkdownDiffLine(id: idx, kind: .added, text: b[j]))
            j += 1; idx += 1
        }
        return result
    }

    private static func computeFastLinearFallback(currentLines a: [String], targetLines b: [String]) -> [MarkdownDiffLine] {
        var prefix = 0
        while prefix < a.count && prefix < b.count && a[prefix] == b[prefix] { prefix += 1 }
        var suffix = 0
        while suffix < (a.count - prefix) && suffix < (b.count - prefix)
                && a[a.count - 1 - suffix] == b[b.count - 1 - suffix] {
            suffix += 1
        }
        var out: [MarkdownDiffLine] = []
        var idx = 0
        for k in 0..<prefix {
            out.append(MarkdownDiffLine(id: idx, kind: .same, text: a[k])); idx += 1
        }
        for k in prefix..<(a.count - suffix) {
            out.append(MarkdownDiffLine(id: idx, kind: .removed, text: a[k])); idx += 1
        }
        for k in prefix..<(b.count - suffix) {
            out.append(MarkdownDiffLine(id: idx, kind: .added, text: b[k])); idx += 1
        }
        for k in (a.count - suffix)..<a.count {
            out.append(MarkdownDiffLine(id: idx, kind: .same, text: a[k])); idx += 1
        }
        return out
    }
}

// MARK: - Encrypted Backup Envelope (PBKDF2-HMAC-SHA256 + AES-256-GCM)

struct EncryptedBackupEnvelope: Codable, Equatable {
    var format: String = "looma-e2ee-v1"
    var deviceKeyID: String? = nil
    var algorithm: String = "AES-256-GCM"
    var kdf: String = "PBKDF2-HMAC-SHA256"
    var iterations: Int = 100_000
    var saltBase64: String
    var nonceBase64: String
    var ciphertextBase64: String
    var tagBase64: String
}

enum BackupCryptoError: LocalizedError {
    case passphraseTooShort
    case randomGenerationFailed
    case keyDerivationFailed
    case invalidEnvelope
    case decryptionFailed

    var errorDescription: String? {
        switch self {
        case .passphraseTooShort:
            return "已启用端到端备份加密，但未设置至少 8 位加密口令（已拒绝写入明文快照）"
        case .randomGenerationFailed:
            return "系统安全随机数生成失败，无法加密快照"
        case .keyDerivationFailed:
            return "加密密钥派生（PBKDF2）失败"
        case .invalidEnvelope:
            return "加密快照格式无效或已损坏"
        case .decryptionFailed:
            return "加密快照解密校验失败（口令错误或密文损坏）"
        }
    }
}

enum BackupCrypto {
    static let minimumPassphraseLength = 8
    static let defaultIterations = 100_000
    private static let dedupSubkeySalt = Data("looma-blob-dedup-v1".utf8)
    private static let cacheLock = NSLock()
    private static var derivedKeyCache: [String: SymmetricKey] = [:]

    /// Computes a deterministic, passphrase-keyed HMAC-SHA256 fingerprint (`<hex>.blob.enc`) for encrypted
    /// content-addressed blob deduplication: identical plaintext maps to the same blob filename under the
    /// same passphrase (0 bytes re-uploaded across snapshots), while remote cloud storage cannot probe
    /// known plaintext SHA-256 hashes.
    static func encryptedBlobFileName(for plaintext: Data, passphrase: String) throws -> String {
        let trimmed = passphrase.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count >= minimumPassphraseLength else {
            throw BackupCryptoError.passphraseTooShort
        }
        let dedupKey = try deriveKey(passphrase: trimmed, salt: dedupSubkeySalt, iterations: defaultIterations)
        let mac = HMAC<SHA256>.authenticationCode(for: plaintext, using: dedupKey)
        let hex = mac.map { String(format: "%02x", $0) }.joined()
        return "\(hex).blob.enc"
    }

    static func encrypt(plaintext: Data, passphrase: String) throws -> Data {
        let trimmed = passphrase.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count >= minimumPassphraseLength else {
            throw BackupCryptoError.passphraseTooShort
        }

        let salt = try secureRandomBytes(count: 16)
        let key = try deriveKey(passphrase: trimmed, salt: salt, iterations: defaultIterations)
        let nonce = AES.GCM.Nonce()
        let sealed = try AES.GCM.seal(plaintext, using: key, nonce: nonce)

        let envelope = EncryptedBackupEnvelope(
            deviceKeyID: BackupDeviceKey.identifier(for: trimmed),
            iterations: defaultIterations,
            saltBase64: salt.base64EncodedString(),
            nonceBase64: Data(nonce).base64EncodedString(),
            ciphertextBase64: sealed.ciphertext.base64EncodedString(),
            tagBase64: sealed.tag.base64EncodedString()
        )

        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        return try encoder.encode(envelope)
    }

    static func decrypt(envelopeData: Data, passphrase: String) throws -> Data {
        guard let envelope = try? JSONDecoder().decode(EncryptedBackupEnvelope.self, from: envelopeData),
              envelope.format == "looma-e2ee-v1",
              let salt = Data(base64Encoded: envelope.saltBase64),
              let nonceData = Data(base64Encoded: envelope.nonceBase64),
              let ciphertext = Data(base64Encoded: envelope.ciphertextBase64),
              let tag = Data(base64Encoded: envelope.tagBase64),
              let nonce = try? AES.GCM.Nonce(data: nonceData) else {
            throw BackupCryptoError.invalidEnvelope
        }

        let trimmed = try unlockSecret(for: envelope, provided: passphrase)
        guard !trimmed.isEmpty else { throw BackupCryptoError.passphraseTooShort }
        guard envelope.iterations == defaultIterations else { throw BackupCryptoError.invalidEnvelope }
        let key = try deriveKey(passphrase: trimmed, salt: salt, iterations: envelope.iterations)
        do {
            let box = try AES.GCM.SealedBox(nonce: nonce, ciphertext: ciphertext, tag: tag)
            return try AES.GCM.open(box, using: key)
        } catch {
            throw BackupCryptoError.decryptionFailed
        }
    }

    static func unlockSecret(for envelope: EncryptedBackupEnvelope, provided: String) throws -> String {
        let supplied = provided.trimmingCharacters(in: .whitespacesAndNewlines)
        if let id = envelope.deviceKeyID, BackupDeviceKey.identifier(for: supplied) != id {
            guard let key = try? BackupDeviceKey.load(id) else { throw BackupCryptoError.decryptionFailed }
            return key
        }
        return supplied
    }

    private static func secureRandomBytes(count: Int) throws -> Data {
        var bytes = [UInt8](repeating: 0, count: count)
        let status = SecRandomCopyBytes(kSecRandomDefault, count, &bytes)
        guard status == errSecSuccess else {
            throw BackupCryptoError.randomGenerationFailed
        }
        return Data(bytes)
    }

    /// Standard RFC 2898 PBKDF2-HMAC-SHA256 (dkLen = 32 bytes / 1 block) using CommonCrypto.
    /// Uses an in-memory session cache keyed by SHA-256(passphrase) + salt + iterations so scanning 30 encrypted
    /// snapshots for cloud version timelines is instantaneous after the first pass.
    private static func deriveKey(passphrase: String, salt: Data, iterations: Int) throws -> SymmetricKey {
        let rounds = max(10_000, iterations)
        let passHash = SHA256.hash(data: Data(passphrase.utf8)).map { String(format: "%02x", $0) }.joined()
        let cacheKey = "\(passHash)|\(salt.base64EncodedString())|\(rounds)"

        cacheLock.lock()
        if let cached = derivedKeyCache[cacheKey] {
            cacheLock.unlock()
            return cached
        }
        cacheLock.unlock()

        var derived = [UInt8](repeating: 0, count: 32)
        let status = salt.withUnsafeBytes { saltBytes in
            passphrase.withCString { password in
                CCKeyDerivationPBKDF(CCPBKDFAlgorithm(kCCPBKDF2), password, passphrase.utf8.count,
                                      saltBytes.bindMemory(to: UInt8.self).baseAddress, salt.count,
                                      CCPseudoRandomAlgorithm(kCCPRFHmacAlgSHA256), UInt32(rounds), &derived, 32)
            }
        }
        guard status == kCCSuccess else { throw BackupCryptoError.keyDerivationFailed }
        let key = SymmetricKey(data: derived)
        cacheLock.lock()
        if derivedKeyCache.count >= 256 {
            derivedKeyCache.removeAll(keepingCapacity: true)
        }
        derivedKeyCache[cacheKey] = key
        cacheLock.unlock()
        return key
    }
}

// MARK: - Backup Snapshot Result & Real Multi-Provider Transport

struct BackupExecutionResult: Equatable {
    let ok: Bool
    let message: String
    var detail: String
    let filePath: String?
    let byteCount: Int
    let isEncrypted: Bool
    var historyMigrationIncomplete = false
    var skippedUnchanged = false
    var newBlobsWritten: Int = 0
    var deduplicatedBlobsSkipped: Int = 0
}

enum BackupService {
    /// Sanitize `AppSettings` before exporting a backup snapshot so secret custom HTTP auth headers
    /// AND all MCP server credential headers / environment secrets never leak into plaintext snapshots.
    /// Keeps server definitions, header keys, and env key names as credential references.
    static func sanitizedSettingsForBackup(_ settings: AppSettings) -> AppSettings {
        var clean = settings
        let sensitiveMarkers = ["auth", "key", "token", "secret", "cookie", "pass", "bearer"]
        clean.aiCustomHeaders = settings.aiCustomHeaders.map { header in
            let lower = header.key.lowercased()
            if sensitiveMarkers.contains(where: { lower.contains($0) }) {
                return CustomHTTPHeader(id: header.id, key: header.key, value: "[REDACTED]")
            }
            return header
        }
        clean.mcpServers = settings.mcpServers.map { server in
            var copy = server
            copy.headers = server.headers.map { header in
                CustomHTTPHeader(
                    id: header.id,
                    key: header.key,
                    value: header.value.isEmpty ? "" : "[REDACTED]"
                )
            }
            copy.env = Dictionary(uniqueKeysWithValues: server.env.map { (k, v) in
                (k, v.isEmpty ? "" : "[REDACTED]")
            })
            return copy
        }
        return clean
    }

    /// Strict allowlist for workspace-managed attachment relative paths:
    /// - `assets/<non-hidden relative path>`
    /// - `ai_sessions/attachments/<UUID>/<non-hidden relative path>`
    /// Rejects everything else (`extensions/...`, `documents/...`, `secrets.json`, `workspace.json`,
    /// `ai_sessions/attachments/temp/...`, dotfiles, backslashes, traversal, absolute paths).
    static func validatedAttachmentRelativePath(_ raw: String) -> String? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              !trimmed.hasPrefix("/"),
              !trimmed.hasSuffix("/"),
              !trimmed.contains("\u{0}"),
              !trimmed.contains("\\") else { return nil }
        let rawComps = trimmed.split(separator: "/", omittingEmptySubsequences: false).map(String.init)
        guard !rawComps.isEmpty else { return nil }
        for comp in rawComps {
            if comp.isEmpty || comp == "." || comp == ".." || comp.hasPrefix(".") {
                return nil
            }
        }
        if rawComps.count >= 2 && rawComps[0] == "assets" {
            return rawComps.joined(separator: "/")
        }
        if rawComps.count >= 4 &&
            rawComps[0] == "ai_sessions" &&
            rawComps[1] == "attachments" &&
            UUID(uuidString: rawComps[2]) != nil {
            return rawComps.joined(separator: "/")
        }
        return nil
    }

    /// Checks whether a validated attachment relative path is explicitly registered in `db`
    /// (either an `assets/...` path referenced by a document/idea/session, or an attachment belonging to a saved AI session).
    static func isRegisteredAttachment(_ relPath: String, in db: PersistedDatabase) -> Bool {
        guard let safeRel = validatedAttachmentRelativePath(relPath) else { return false }
        if safeRel.hasPrefix("ai_sessions/attachments/") {
            let comps = safeRel.split(separator: "/").map(String.init)
            guard comps.count >= 4, let sid = UUID(uuidString: comps[2]) else { return false }
            return db.settings.savedAISessions.contains { $0.id == sid }
        }
        // `assets/...` must be explicitly referenced in snapshot documents, ideas, or saved AI sessions
        let encodedRel = safeRel.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? safeRel
        func matches(_ text: String) -> Bool {
            text.contains(safeRel) || (encodedRel != safeRel && text.contains(encodedRel))
        }
        for doc in db.documents where matches(doc.content) { return true }
        for idea in db.ideas {
            if matches(idea.content) || matches(idea.notes) || idea.links.contains(where: matches) {
                return true
            }
        }
        for session in db.settings.savedAISessions {
            for msg in session.messages {
                if matches(msg.content) || (msg.persistedContextAppendix.map(matches) ?? false) {
                    return true
                }
            }
        }
        return false
    }

    /// Scans ideas & Markdown documents for referenced workspace-managed attachments (`<dataDir>/assets/...`)
    /// plus saved AI session attachments (`<dataDir>/ai_sessions/attachments/<sessionId>/...`), bundling ONLY
    /// verified regular files inside those explicitly registered workspace attachment directories.
    /// Files outside `<dataDir>/assets/` (or symlinks escaping it) are NEVER read or uploaded.
    static func bundleReferencedAttachments(
        into database: inout PersistedDatabase,
        dataDirectoryURL: URL?,
        includeAttachments: Bool
    ) {
        guard includeAttachments else {
            database.bundledAttachments = nil
            return
        }
        guard let baseDir = dataDirectoryURL else {
            database.bundledAttachments = nil
            return
        }

        let fm = FileManager.default
        let assetsRoot = baseDir.appendingPathComponent("assets", isDirectory: true)
        let canonicalAssetsRoot = try? LocalFileExchange.canonicalPath(assetsRoot)
        var bundled: [String: Data] = [:]

        let maxSingleAttachmentBytes = 32 * 1024 * 1024 // 32 MiB safety cap per file

        func resolveAndBundle(path rawRef: String) -> String? {
            let cleaned = rawRef
                .trimmingCharacters(in: .whitespacesAndNewlines)
                .removingPercentEncoding ?? rawRef.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !cleaned.isEmpty else { return nil }

            // Strip optional file:// scheme; ignore remote http/https/data URLs
            let pathCandidate: String
            if cleaned.lowercased().hasPrefix("file://"), let url = URL(string: cleaned) {
                pathCandidate = url.path
            } else if cleaned.contains("://") {
                return nil
            } else {
                pathCandidate = cleaned
            }

            let relKey: String
            let fileURL: URL

            if !pathCandidate.hasPrefix("/") {
                // Case 1: Portable relative asset reference — strictly allow ONLY `assets/...`
                guard let safeRel = validatedAttachmentRelativePath(pathCandidate),
                      safeRel.hasPrefix("assets/") else { return nil }
                relKey = safeRel
                fileURL = baseDir.appendingPathComponent(safeRel).standardizedFileURL
            } else {
                // Case 2: Absolute path — ONLY permit if canonical path stays strictly inside `<dataDir>/assets/`!
                guard let canonicalAssetsRoot,
                      let canonicalTarget = try? LocalFileExchange.canonicalPath(URL(fileURLWithPath: pathCandidate)),
                      canonicalTarget.hasPrefix(canonicalAssetsRoot + "/") else {
                    return nil // Refuse to read ANY file outside `<dataDir>/assets/`!
                }
                let suffix = String(canonicalTarget.dropFirst(canonicalAssetsRoot.count + 1))
                guard let safeRel = validatedAttachmentRelativePath("assets/" + suffix),
                      safeRel.hasPrefix("assets/") else { return nil }
                relKey = safeRel
                fileURL = URL(fileURLWithPath: canonicalTarget)
            }

            // Symlink-safe containment + regular-file verification inside `<dataDir>/assets/`
            guard (try? VersionedBackup.validateFile(fileURL, within: assetsRoot)) != nil else { return nil }
            let rv = try? fileURL.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .isDirectoryKey])
            guard rv?.isRegularFile == true, rv?.isSymbolicLink != true, rv?.isDirectory != true else { return nil }

            if bundled[relKey] == nil {
                guard let data = try? Data(contentsOf: fileURL),
                      data.count <= maxSingleAttachmentBytes else { return nil }
                bundled[relKey] = data
            }
            return relKey
        }

        // Match Markdown links/images `](path)`, HTML `<img src="path">`, and backtick paths `` `assets/...` ``
        let patterns = [
            #"(?<=\]\()([^)\r\n]+)(?=\))"#,
            #"(?<=`)((?:assets/|/|file://)[^`\r\n]+)(?=`)"#
        ]

        func rewriteAndCollect(_ text: String) -> String {
            guard !text.isEmpty else { return text }
            var working = text
            for pattern in patterns {
                guard let regex = try? NSRegularExpression(pattern: pattern) else { continue }
                let ns = working as NSString
                let matches = regex.matches(in: working, range: NSRange(location: 0, length: ns.length))
                for match in matches.reversed() {
                    guard match.numberOfRanges >= 2 else { continue }
                    let r = match.range(at: 1)
                    let rawRef = ns.substring(with: r)
                    if let portableRel = resolveAndBundle(path: rawRef), portableRel != rawRef {
                        working = (working as NSString).replacingCharacters(in: r, with: portableRel)
                    }
                }
            }
            return working
        }

        for i in database.ideas.indices {
            database.ideas[i].notes = rewriteAndCollect(database.ideas[i].notes)
            database.ideas[i].content = rewriteAndCollect(database.ideas[i].content)
            for j in database.ideas[i].links.indices {
                if let portableRel = resolveAndBundle(path: database.ideas[i].links[j]) {
                    database.ideas[i].links[j] = portableRel
                }
            }
        }
        for i in database.documents.indices {
            database.documents[i].content = rewriteAndCollect(database.documents[i].content)
        }

        // Also bundle saved AI session attachments strictly inside `<dataDir>/ai_sessions/attachments/<savedSessionId>/`
        let aiAttachRoot = baseDir
            .appendingPathComponent("ai_sessions", isDirectory: true)
            .appendingPathComponent("attachments", isDirectory: true)
        let savedIds = Set(database.settings.savedAISessions.map { $0.id.uuidString })
        for sid in savedIds {
            let sessionDir = aiAttachRoot.appendingPathComponent(sid, isDirectory: true)
            guard (try? VersionedBackup.validateFile(sessionDir, within: aiAttachRoot)) != nil,
                  let files = try? fm.contentsOfDirectory(at: sessionDir, includingPropertiesForKeys: [.isRegularFileKey, .isSymbolicLinkKey]) else {
                continue
            }
            for fileURL in files {
                let rv = try? fileURL.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey])
                guard rv?.isRegularFile == true,
                      rv?.isSymbolicLink != true,
                      (try? VersionedBackup.validateFile(fileURL, within: sessionDir)) != nil else { continue }
                let relKey = "ai_sessions/attachments/\(sid)/\(fileURL.lastPathComponent)"
                guard let safeRel = validatedAttachmentRelativePath(relKey),
                      let data = try? Data(contentsOf: fileURL),
                      data.count <= maxSingleAttachmentBytes else { continue }
                if bundled[safeRel] == nil {
                    bundled[safeRel] = data
                }
            }
        }

        database.bundledAttachments = bundled.isEmpty ? nil : bundled
    }

    /// Externalizes collected attachments into `<blobDirectoryURL>/` with content-addressed deduplication:
    /// - Plaintext mode: `<sha256>.blob` (written once; subsequent snapshots skip 0 bytes!)
    /// - Encrypted mode: `<hmac-sha256(subkey, plaintext)>.blob.enc` encrypted with fresh AES-256-GCM nonce
    ///   (written once; identical files under same passphrase skip 0 bytes while hiding plaintext hashes from cloud).
    static func externalizeAttachmentsToBlobPool(
        database: inout PersistedDatabase,
        blobDirectoryURL: URL,
        encrypt: Bool,
        passphrase: String
    ) throws -> (newBlobsWritten: Int, deduplicatedBlobsSkipped: Int) {
        guard let bundled = database.bundledAttachments, !bundled.isEmpty else {
            return (0, 0)
        }
        let fm = FileManager.default
        try fm.createDirectory(at: blobDirectoryURL, withIntermediateDirectories: true)

        var refs: [String: String] = [:]
        var written = 0
        var skipped = 0

        for (relPath, rawBytes) in bundled {
            let blobName: String
            if encrypt {
                blobName = try BackupCrypto.encryptedBlobFileName(for: rawBytes, passphrase: passphrase)
            } else {
                blobName = "\(sha256Hex(rawBytes)).blob"
            }

            let blobURL = blobDirectoryURL.appendingPathComponent(blobName)
            var isDir: ObjCBool = false
            let existsAndNonEmpty: Bool = {
                guard fm.fileExists(atPath: blobURL.path, isDirectory: &isDir), !isDir.boolValue else { return false }
                let size = (try? fm.attributesOfItem(atPath: blobURL.path)[.size] as? NSNumber)?.intValue ?? 0
                return size > 0
            }()

            if existsAndNonEmpty {
                guard try readAttachment(blobName, in: [blobDirectoryURL], passphrase: passphrase) == rawBytes else { throw BackupCryptoError.invalidEnvelope }
                skipped += 1
            } else {
                let bytesToWrite: Data
                if encrypt {
                    bytesToWrite = try BackupCrypto.encrypt(plaintext: rawBytes, passphrase: passphrase)
                } else {
                    bytesToWrite = rawBytes
                }
                try bytesToWrite.write(to: blobURL, options: [.atomic])
                try? fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: blobURL.path)
                written += 1
            }
            refs[relPath] = blobName
        }

        database.blobAttachmentRefs = refs
        database.bundledAttachments = nil
        return (written, skipped)
    }

    /// Materializes attachments (supporting BOTH legacy `bundledAttachments` and v1.9.0 deduplicated `blobAttachmentRefs`)
    /// into `destinationDirectoryURL`, enforcing a strict allowlist of registered attachment roots
    /// (`assets/...` referenced by snapshot content, and `ai_sessions/attachments/<savedSessionId>/...`).
    /// Rejects any attempt to write into `extensions/`, `documents/`, `secrets.json`, or unreferenced paths.
    static func materializeAttachments(
        from db: PersistedDatabase,
        onlyRelativePaths: Set<String>? = nil,
        into destinationDirectoryURL: URL,
        blobSearchDirectories: [URL] = [],
        passphrase: String = ""
    ) throws {
        let fm = FileManager.default
        let destRoot = destinationDirectoryURL.standardizedFileURL
        try fm.createDirectory(at: destRoot, withIntermediateDirectories: true)
        let assetsRoot = destRoot.appendingPathComponent("assets", isDirectory: true)
        let aiAttachRoot = destRoot
            .appendingPathComponent("ai_sessions", isDirectory: true)
            .appendingPathComponent("attachments", isDirectory: true)

        func writeSafe(_ relPath: String, bytes: Data) throws {
            if let filter = onlyRelativePaths, !filter.contains(relPath) { return }
            guard let safeRel = validatedAttachmentRelativePath(relPath) else {
                throw VersionedBackup.invalid("附件路径超出允许范围：\(relPath)")
            }
            guard isRegisteredAttachment(safeRel, in: db) else {
                throw VersionedBackup.invalid("快照包含未登记的附件路径，已拒绝写入：\(safeRel)")
            }
            let targetURL = destRoot.appendingPathComponent(safeRel).standardizedFileURL
            try VersionedBackup.validateFile(targetURL, within: destRoot)
            let allowedSubRoot = safeRel.hasPrefix("assets/") ? assetsRoot : aiAttachRoot
            try VersionedBackup.validateFile(targetURL, within: allowedSubRoot)
            try fm.createDirectory(at: targetURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            try bytes.write(to: targetURL, options: [.atomic])
        }

        if let bundled = db.bundledAttachments, !bundled.isEmpty {
            for (relPath, bytes) in bundled {
                try writeSafe(relPath, bytes: bytes)
            }
        }

        if let refs = db.blobAttachmentRefs, !refs.isEmpty {
            for (relPath, blobName) in refs {
                if let filter = onlyRelativePaths, !filter.contains(relPath) { continue }
                guard let safeRel = validatedAttachmentRelativePath(relPath),
                      isRegisteredAttachment(safeRel, in: db) else {
                    throw VersionedBackup.invalid("快照包含未登记或越界的附件路径：\(relPath)")
                }
                let plainBytes = try readAttachment(blobName, in: blobSearchDirectories, passphrase: passphrase)
                try writeSafe(safeRel, bytes: plainBytes)
            }
        }
    }

    static func readAttachment(_ name: String, in directories: [URL], passphrase: String) throws -> Data {
        let encrypted = name.hasSuffix(".blob.enc")
        let suffix = encrypted ? ".blob.enc" : ".blob"
        guard name.count == 64 + suffix.count, name.hasSuffix(suffix),
              name.prefix(64).allSatisfy({ "0123456789abcdef".contains($0) }) else {
            throw VersionedBackup.invalid("附件引用格式无效")
        }
        for dir in directories {
            let url = dir.appendingPathComponent(name)
            try VersionedBackup.validateFile(url, within: dir)
            guard FileManager.default.fileExists(atPath: url.path) else { continue }
            let raw = try Data(contentsOf: url)
            let pass = encrypted ? try effectiveSecret(for: raw, provided: passphrase) : ""
            let plain = encrypted ? try BackupCrypto.decrypt(envelopeData: raw, passphrase: pass) : raw
            guard try VersionedBackup.fingerprint(plain, secret: encrypted ? pass : nil) == String(name.prefix(64)) else {
                throw VersionedBackup.invalid("附件内容校验失败")
            }
            return plain
        }
        throw VersionedBackup.invalid("快照引用的附件缺失，请同步完整备份目录后重试。")
    }

    static func effectiveSecret(for data: Data, provided: String) throws -> String {
        if let envelope = try? JSONDecoder().decode(EncryptedBackupEnvelope.self, from: data) {
            return try BackupCrypto.unlockSecret(for: envelope, provided: provided)
        }
        return provided
    }

    static func portable(_ snapshot: PersistedDatabase, directories: [URL], passphrase: String) throws -> PersistedDatabase {
        var db = snapshot
        var bundled: [String: Data] = [:]
        for (path, bytes) in db.bundledAttachments ?? [:] {
            guard let safeRel = validatedAttachmentRelativePath(path),
                  isRegisteredAttachment(safeRel, in: snapshot) else {
                throw VersionedBackup.invalid("快照包含未登记或越界的附件路径：\(path)")
            }
            bundled[safeRel] = bytes
        }
        for (path, name) in db.blobAttachmentRefs ?? [:] {
            guard let safeRel = validatedAttachmentRelativePath(path),
                  isRegisteredAttachment(safeRel, in: snapshot) else {
                throw VersionedBackup.invalid("快照包含未登记或越界的附件路径：\(path)")
            }
            bundled[safeRel] = try readAttachment(name, in: directories, passphrase: passphrase)
        }
        db.blobAttachmentRefs = nil
        db.bundledAttachments = bundled.isEmpty ? nil : bundled
        return db
    }

    /// Restores a plaintext or AES-256-GCM encrypted backup payload and materializes any bundled or
    /// deduplicated blob attachments into `destinationDirectoryURL` (rejecting any path traversal).
    static func restoreSnapshotPayload(
        _ payloadData: Data,
        passphrase: String = "",
        into destinationDirectoryURL: URL,
        blobSearchDirectories: [URL] = []
    ) throws -> PersistedDatabase {
        let jsonData: Data
        if let envelope = try? JSONDecoder().decode(EncryptedBackupEnvelope.self, from: payloadData),
           envelope.format == "looma-e2ee-v1" {
            jsonData = try BackupCrypto.decrypt(envelopeData: payloadData, passphrase: passphrase)
        } else {
            jsonData = payloadData
        }

        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let db = try decoder.decode(PersistedDatabase.self, from: jsonData)

        try materializeAttachments(
            from: db,
            onlyRelativePaths: nil,
            into: destinationDirectoryURL,
            blobSearchDirectories: blobSearchDirectories,
            passphrase: passphrase
        )

        return db
    }

    // MARK: - Layer 1 / 2 / 3: Snapshot Discovery, Read-Only Diff Preview & Pre-Restore Safety Snapshot

    /// Scans the configured backup folder (e.g. Aliyun Drive / iCloud sync folder) and optional
    private struct DeletedFlagProbe: Decodable {
        var isDeleted: Bool?
    }

    /// Ultra-lightweight Decodable probe that reads ONLY entity counts & blob references from v1 snapshots,
    /// skipping megabytes of embedded attachments, AI sessions, and document bodies.
    private struct LightweightPersistedProbe: Decodable {
        var projects: [DeletedFlagProbe]?
        var tasks: [DeletedFlagProbe]?
        var documents: [DeletedFlagProbe]?
        var ideas: [DeletedFlagProbe]?
        var blobAttachmentRefs: [String: String]?
    }

    private struct CachedSnapshotProbe: Sendable {
        let summary: String?
        let blobRefs: Set<String>
        let readable: Bool
    }

    /// Thread-safe in-memory metadata cache keyed by `(path, byteSize, mtime, passphraseDigest)`.
    /// Eliminates redundant disk reads, PBKDF2 derivations, and JSON decodes across tab visits & passes.
    private final class SnapshotProbeCache: @unchecked Sendable {
        static let shared = SnapshotProbeCache()
        private let lock = NSLock()
        private var entries: [String: CachedSnapshotProbe] = [:]

        func get(_ key: String) -> CachedSnapshotProbe? {
            lock.lock(); defer { lock.unlock() }
            return entries[key]
        }

        func set(_ key: String, value: CachedSnapshotProbe) {
            lock.lock(); defer { lock.unlock() }
            if entries.count > 256 {
                entries.removeAll(keepingCapacity: true)
            }
            entries[key] = value
        }
    }

    private static func passphraseCacheTag(_ passphrase: String) -> String {
        let trimmed = passphrase.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "empty" }
        let digest = SHA256.hash(data: Data(trimmed.utf8))
        return digest.prefix(8).map { String(format: "%02x", $0) }.joined()
    }

    /// Probes a single snapshot file once (using cache when unchanged), returning summary & blob refs.
    private static func probeSnapshotFile(
        url: URL,
        bytes: Int,
        mtime: Date,
        passphrase: String
    ) -> CachedSnapshotProbe {
        let key = "\(url.standardizedFileURL.path)|\(bytes)|\(Int64(mtime.timeIntervalSince1970 * 1000))|\(passphraseCacheTag(passphrase))"
        if let hit = SnapshotProbeCache.shared.get(key) {
            return hit
        }
        guard bytes > 0 && bytes <= 48 * 1024 * 1024,
              let raw = try? Data(contentsOf: url),
              let data = try? plaintext(raw, passphrase: passphrase) else {
            // Do NOT cache unreadable failures so importing a Keychain recovery key unlocks immediately.
            return CachedSnapshotProbe(summary: nil, blobRefs: [], readable: false)
        }

        let decoder = VersionedBackup.decoder()
        if let m = try? decoder.decode(BackupManifest.self, from: data), m.format == "looma-snapshot-v2" {
            let summary = "\(m.projects.count) 项目 · \(m.tasks.count) 任务 · \(m.documents.count) 文档 · \(m.ideas.count) 想法"
            let res = CachedSnapshotProbe(summary: summary, blobRefs: Set(m.attachments.values), readable: true)
            SnapshotProbeCache.shared.set(key, value: res)
            return res
        }
        if let probe = try? decoder.decode(LightweightPersistedProbe.self, from: data),
           (probe.projects != nil || probe.tasks != nil || probe.documents != nil || probe.ideas != nil) {
            let pCount = (probe.projects ?? []).filter { $0.isDeleted != true }.count
            let tCount = (probe.tasks ?? []).filter { $0.isDeleted != true }.count
            let dCount = (probe.documents ?? []).filter { $0.isDeleted != true }.count
            let iCount = (probe.ideas ?? []).filter { $0.isDeleted != true }.count
            let summary = "\(pCount) 项目 · \(tCount) 任务 · \(dCount) 文档 · \(iCount) 想法"
            let refs = Set(probe.blobAttachmentRefs?.values.map { $0 } ?? [])
            let res = CachedSnapshotProbe(summary: summary, blobRefs: refs, readable: true)
            SnapshotProbeCache.shared.set(key, value: res)
            return res
        }
        return CachedSnapshotProbe(summary: nil, blobRefs: [], readable: false)
    }

    /// Single-pass off-main-thread-safe overview scan returning both snapshots and blob pool stats
    /// without reading/decrypting snapshot files twice.
    static func scanLocalBackupOverview(
        in folderPath: String,
        preRestoreDirectoryURL: URL? = nil,
        passphrase: String = ""
    ) -> (snapshots: [BackupSnapshotItem], blobPool: BackupBlobPoolStats) {
        let snapshots = listLocalSnapshots(
            in: folderPath,
            preRestoreDirectoryURL: preRestoreDirectoryURL,
            passphrase: passphrase
        )
        let trimmed = folderPath.trimmingCharacters(in: .whitespacesAndNewlines)
        let pool: BackupBlobPoolStats
        if trimmed.isEmpty {
            pool = BackupBlobPoolStats(totalBlobCount: 0, totalBytes: 0, orphanBlobCount: 0, orphanBytes: 0, unreadableEncryptedSnapshots: 0)
        } else {
            // Hits SnapshotProbeCache immediately for every snapshot just scanned above!
            pool = inspectBlobPoolStats(
                in: URL(fileURLWithPath: trimmed, isDirectory: true),
                preRestoreDirectoryURL: preRestoreDirectoryURL,
                passphrase: passphrase,
                minOrphanAgeSeconds: 0
            )
        }
        return (snapshots, pool)
    }

    /// local pre-restore safety directory, returning snapshots sorted newest-first.
    static func listLocalSnapshots(
        in folderPath: String,
        preRestoreDirectoryURL: URL? = nil,
        passphrase: String = ""
    ) -> [BackupSnapshotItem] {
        let fm = FileManager.default
        var roots: [(url: URL, label: String)] = []
        let trimmed = folderPath.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty {
            let root = URL(fileURLWithPath: trimmed, isDirectory: true)
            roots.append((root, "备份目录"))
            roots.append((root.appendingPathComponent(VersionedBackup.snapshots), "备份目录"))
        }
        if let safetyDir = preRestoreDirectoryURL {
            roots.append((safetyDir, "本地恢复保护"))
        }

        var seenPaths: Set<String> = []
        var items: [BackupSnapshotItem] = []

        for (root, label) in roots {
            guard let files = try? fm.contentsOfDirectory(
                at: root,
                includingPropertiesForKeys: [.contentModificationDateKey, .creationDateKey, .fileSizeKey, .isRegularFileKey],
                options: [.skipsHiddenFiles]
            ) else { continue }

            for url in files {
                let stdPath = url.standardizedFileURL.path
                guard !seenPaths.contains(stdPath) else { continue }
                let name = url.lastPathComponent
                let isRegularSnapshot = name.hasPrefix("looma-snapshot-")
                let isSafetySnapshot = name.hasPrefix("looma-pre-restore-")
                guard (isRegularSnapshot || isSafetySnapshot),
                      (name.hasSuffix(".json") || name.hasSuffix(".looma.enc")) else { continue }
                let rv = try? url.resourceValues(forKeys: [.contentModificationDateKey, .creationDateKey, .fileSizeKey, .isRegularFileKey])
                guard rv?.isRegularFile != false else { continue }
                seenPaths.insert(stdPath)

                let ts = rv?.contentModificationDate ?? rv?.creationDate ?? Date.distantPast
                let bytes = rv?.fileSize ?? 0
                let isEnc = name.hasSuffix(".looma.enc") || isEncryptedSnapshot(at: url)

                // Cached lightweight probe (skips base64 attachments & repeated PBKDF2!)
                let probe = probeSnapshotFile(url: url, bytes: bytes, mtime: ts, passphrase: passphrase)

                items.append(BackupSnapshotItem(
                    id: stdPath,
                    fileURL: url,
                    fileName: name,
                    timestamp: ts,
                    byteCount: bytes,
                    isEncrypted: isEnc,
                    isPreRestoreSafety: isSafetySnapshot,
                    summary: probe.summary,
                    sourceLabel: isSafetySnapshot ? "恢复前自动备份" : label
                ))
            }
        }

        return items.sorted { $0.timestamp > $1.timestamp }
    }

    /// Read-only inspection of a plaintext or encrypted backup snapshot (writes ZERO files to disk).
    static func isEncryptedSnapshot(at url: URL) -> Bool {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return false }
        defer { try? handle.close() }
        // ciphertextBase64 can be the largest field, so use the envelope's leading algorithm field.
        let prefix = (try? handle.read(upToCount: 128)) ?? Data()
        let text = String(decoding: prefix, as: UTF8.self).filter { !$0.isWhitespace }
        return text.hasPrefix("{\"algorithm\":\"AES-256-GCM\"")
    }

    static func inspectSnapshot(at url: URL, passphrase: String = "", expectedDigest: Data? = nil) throws -> PersistedDatabase {
        let payloadData = try Data(contentsOf: url)
        if let expectedDigest, Data(SHA256.hash(data: payloadData)) != expectedDigest {
            throw VersionedBackup.invalid("待恢复的文件已改变，请重新检查。")
        }
        let plain = try plaintext(payloadData, passphrase: passphrase)
        if let manifest = try? VersionedBackup.decoder().decode(BackupManifest.self, from: plain) {
            let repo = VersionedBackup(root: VersionedBackup.repository(for: url),
                                       secret: try effectiveSecret(for: payloadData, provided: passphrase), encrypted: plain != payloadData)
            return try repo.hydrate(manifest)
        }
        return try VersionedBackup.decoder().decode(PersistedDatabase.self, from: plain)
    }

    static func plaintext(_ data: Data, passphrase: String) throws -> Data {
        if let envelope = try? JSONDecoder().decode(EncryptedBackupEnvelope.self, from: data), envelope.format == "looma-e2ee-v1" {
            return try BackupCrypto.decrypt(envelopeData: data, passphrase: passphrase)
        }
        return data
    }

    static func inspectSnapshotPayload(_ data: Data, passphrase: String = "") throws -> PersistedDatabase {
        try VersionedBackup.decoder().decode(PersistedDatabase.self, from: plaintext(data, passphrase: passphrase))
    }

    static func entityCounts(for db: PersistedDatabase) -> BackupEntityCounts {
        let attCount = (db.bundledAttachments?.count ?? 0) + (db.blobAttachmentRefs?.count ?? 0)
        return BackupEntityCounts(
            projects: db.projects.filter { !$0.isDeleted }.count,
            tasks: db.tasks.filter { !$0.isDeleted }.count,
            documents: db.documents.filter { !$0.isDeleted }.count,
            ideas: db.ideas.filter { !$0.isDeleted }.count,
            sessions: db.settings.savedAISessions.count,
            attachments: attCount
        )
    }

    /// Computes a human-readable entity diff comparing `current` workspace against `snapshot`.
    static func computeDiff(current: PersistedDatabase, snapshot: PersistedDatabase) -> BackupDiffReport {
        var willRecover: [BackupDiffEntry] = []
        var willRevert: [BackupDiffEntry] = []
        var willRemove: [BackupDiffEntry] = []
        var unchanged = 0

        // 1. Projects
        let curProjects = Dictionary(uniqueKeysWithValues: current.projects.filter { !$0.isDeleted }.map { ($0.id, $0) })
        let snapProjects = Dictionary(uniqueKeysWithValues: snapshot.projects.filter { !$0.isDeleted }.map { ($0.id, $0) })
        for (id, sp) in snapProjects {
            if let cp = curProjects[id] {
                if cp.name != sp.name || cp.summary != sp.summary || cp.isArchived != sp.isArchived || cp.resumeNote != sp.resumeNote {
                    willRevert.append(BackupDiffEntry(id: "proj-\(id)", entityKind: "项目", title: sp.name, detail: cp.name != sp.name ? "当前标题：\(cp.name)" : "内容/归档状态有改动", kind: .project, entityUUID: id))
                } else {
                    unchanged += 1
                }
            } else {
                let childCount = snapshot.tasks.filter { !$0.isDeleted && $0.projectId == id }.count
                let detail = childCount > 0 ? "当前已删除或缺失（含 \(childCount) 条关联任务）" : "当前已删除或缺失，恢复后找回"
                willRecover.append(BackupDiffEntry(id: "proj-\(id)", entityKind: "项目", title: sp.name, detail: detail, kind: .project, entityUUID: id))
            }
        }
        for (id, cp) in curProjects where snapProjects[id] == nil {
            willRemove.append(BackupDiffEntry(id: "proj-\(id)", entityKind: "项目", title: cp.name, detail: "此快照之后新建", kind: .project, entityUUID: id))
        }

        // 2. Documents
        let curDocs = Dictionary(uniqueKeysWithValues: current.documents.filter { !$0.isDeleted }.map { ($0.id, $0) })
        let snapDocs = Dictionary(uniqueKeysWithValues: snapshot.documents.filter { !$0.isDeleted }.map { ($0.id, $0) })
        for (id, sd) in snapDocs {
            if let cd = curDocs[id] {
                if cd.title != sd.title || cd.content != sd.content {
                    let delta = cd.content.count - sd.content.count
                    let detail = delta == 0 ? "标题或正文已修改" : (delta > 0 ? "当前比快照多 \(delta) 字" : "快照比当前多 \(-delta) 字")
                    willRevert.append(BackupDiffEntry(id: "doc-\(id)", entityKind: "文档", title: sd.title, detail: detail, kind: .document, entityUUID: id))
                } else {
                    unchanged += 1
                }
            } else {
                willRecover.append(BackupDiffEntry(id: "doc-\(id)", entityKind: "文档", title: sd.title, detail: "\(sd.content.count) 字 · 恢复后找回", kind: .document, entityUUID: id))
            }
        }
        for (id, cd) in curDocs where snapDocs[id] == nil {
            willRemove.append(BackupDiffEntry(id: "doc-\(id)", entityKind: "文档", title: cd.title, detail: "此快照之后新建（\(cd.content.count) 字）", kind: .document, entityUUID: id))
        }

        // 3. Tasks
        let curTasks = Dictionary(uniqueKeysWithValues: current.tasks.filter { !$0.isDeleted }.map { ($0.id, $0) })
        let snapTasks = Dictionary(uniqueKeysWithValues: snapshot.tasks.filter { !$0.isDeleted }.map { ($0.id, $0) })
        for (id, st) in snapTasks {
            if let ct = curTasks[id] {
                if ct.title != st.title || ct.column != st.column || ct.waitingReason != st.waitingReason || ct.timeline.count != st.timeline.count || ct.followUpDate != st.followUpDate {
                    let detail = ct.column != st.column ? "状态将由「\(ct.column.defaultTitle)」回退为「\(st.column.defaultTitle)」" : "任务详情或进展记录已修改"
                    willRevert.append(BackupDiffEntry(id: "task-\(id)", entityKind: "任务", title: st.title, detail: detail, kind: .task, entityUUID: id))
                } else {
                    unchanged += 1
                }
            } else {
                willRecover.append(BackupDiffEntry(id: "task-\(id)", entityKind: "任务", title: st.title, detail: "状态：\(st.column.defaultTitle)", kind: .task, entityUUID: id))
            }
        }
        for (id, ct) in curTasks where snapTasks[id] == nil {
            willRemove.append(BackupDiffEntry(id: "task-\(id)", entityKind: "任务", title: ct.title, detail: "此快照之后新建", kind: .task, entityUUID: id))
        }

        // 4. Ideas
        let curIdeas = Dictionary(uniqueKeysWithValues: current.ideas.filter { !$0.isDeleted }.map { ($0.id, $0) })
        let snapIdeas = Dictionary(uniqueKeysWithValues: snapshot.ideas.filter { !$0.isDeleted }.map { ($0.id, $0) })
        for (id, si) in snapIdeas {
            if let ci = curIdeas[id] {
                if ci.content != si.content || ci.notes != si.notes {
                    willRevert.append(BackupDiffEntry(id: "idea-\(id)", entityKind: "想法", title: String(si.content.prefix(34)), detail: "内容或备注有改动", kind: .idea, entityUUID: id))
                } else {
                    unchanged += 1
                }
            } else {
                willRecover.append(BackupDiffEntry(id: "idea-\(id)", entityKind: "想法", title: String(si.content.prefix(34)), detail: "恢复后找回", kind: .idea, entityUUID: id))
            }
        }
        for (id, ci) in curIdeas where snapIdeas[id] == nil {
            willRemove.append(BackupDiffEntry(id: "idea-\(id)", entityKind: "想法", title: String(ci.content.prefix(34)), detail: "此快照之后新建", kind: .idea, entityUUID: id))
        }

        // 5. Saved AI Sessions
        let curSess = Dictionary(uniqueKeysWithValues: current.settings.savedAISessions.map { ($0.id, $0) })
        let snapSess = Dictionary(uniqueKeysWithValues: snapshot.settings.savedAISessions.map { ($0.id, $0) })
        for (id, ss) in snapSess {
            if let cs = curSess[id] {
                if cs.messages.count != ss.messages.count || cs.title != ss.title {
                    willRevert.append(BackupDiffEntry(id: "sess-\(id)", entityKind: "AI 会话", title: ss.title, detail: "消息数 \(cs.messages.count) → \(ss.messages.count)", kind: .session, entityUUID: id))
                } else {
                    unchanged += 1
                }
            } else {
                willRecover.append(BackupDiffEntry(id: "sess-\(id)", entityKind: "AI 会话", title: ss.title, detail: "含 \(ss.messages.count) 条消息", kind: .session, entityUUID: id))
            }
        }
        for (id, cs) in curSess where snapSess[id] == nil {
            willRemove.append(BackupDiffEntry(id: "sess-\(id)", entityKind: "AI 会话", title: cs.title, detail: "此快照之后新建", kind: .session, entityUUID: id))
        }

        return BackupDiffReport(
            currentCounts: entityCounts(for: current),
            snapshotCounts: entityCounts(for: snapshot),
            willRecover: willRecover,
            willRevert: willRevert,
            willRemove: willRemove,
            unchangedCount: unchanged
        )
    }

    // MARK: - Single-Document Cloud Version Extraction (Zero Duplicate Local Copies)

    /// Extracts all distinct cloud-synced historical versions of a single document directly from existing
    /// full workspace backup snapshots, deduplicating consecutive snapshots where this document did not change.
    static func listDocumentCloudVersions(
        for documentId: UUID,
        currentTitle: String,
        currentContent: String,
        in folderPath: String,
        preRestoreDirectoryURL: URL? = nil,
        passphrase: String = ""
    ) -> DocumentCloudVersionScanResult {
        let snapshots = listLocalSnapshots(
            in: folderPath,
            preRestoreDirectoryURL: preRestoreDirectoryURL,
            passphrase: passphrase
        )
        var lockedCount = 0
        var rawMatches: [(snap: BackupSnapshotItem, doc: MarkdownDocument)] = []

        for snap in snapshots {
            do {
                let db = try inspectSnapshot(at: snap.fileURL, passphrase: passphrase)
                if let doc = db.documents.first(where: { $0.id == documentId && !$0.isDeleted }) {
                    rawMatches.append((snap, doc))
                }
            } catch {
                if snap.isEncrypted {
                    lockedCount += 1
                }
            }
        }

        // Deduplicate consecutive snapshots where this document had identical title & content
        var deduped: [(snap: BackupSnapshotItem, doc: MarkdownDocument)] = []
        for entry in rawMatches {
            if let last = deduped.last,
               last.doc.title == entry.doc.title && last.doc.content == entry.doc.content {
                continue
            }
            deduped.append(entry)
        }

        var versions: [DocumentCloudVersion] = []
        for idx in deduped.indices {
            let item = deduped[idx]
            let prevContentCount: Int? = (idx + 1 < deduped.count) ? deduped[idx + 1].doc.content.count : nil
            let delta = prevContentCount.map { item.doc.content.count - $0 }
            let matchesCurrent = (item.doc.title == currentTitle && item.doc.content == currentContent)
            versions.append(DocumentCloudVersion(
                id: item.snap.id,
                snapshot: item.snap,
                title: item.doc.title,
                content: item.doc.content,
                updatedAt: item.doc.updatedAt,
                charDeltaFromPrevious: delta,
                matchesCurrent: matchesCurrent
            ))
        }

        return DocumentCloudVersionScanResult(
            versions: versions,
            lockedEncryptedSnapshotCount: lockedCount,
            scannedSnapshotCount: snapshots.count
        )
    }

    // MARK: - Blob Pool Inspection & Mark-and-Sweep Garbage Collection (Fail-Safe Circuit Breaker)

    /// Inspects `<folderURL>/blobs/` pool size and orphan count across all retained snapshots.
    static func inspectBlobPoolStats(
        in folderURL: URL,
        preRestoreDirectoryURL: URL? = nil,
        passphrase: String = "",
        minOrphanAgeSeconds: TimeInterval = 0
    ) -> BackupBlobPoolStats {
        let scan = scanBlobReferences(
            in: folderURL,
            preRestoreDirectoryURL: preRestoreDirectoryURL,
            passphrase: passphrase,
            minOrphanAgeSeconds: minOrphanAgeSeconds
        )
        return BackupBlobPoolStats(
            totalBlobCount: scan.totalBlobCount,
            totalBytes: scan.totalBytes,
            orphanBlobCount: scan.unreadableEncryptedSnapshots > 0 ? 0 : scan.orphanURLs.count,
            orphanBytes: scan.unreadableEncryptedSnapshots > 0 ? 0 : scan.orphanBytes,
            unreadableEncryptedSnapshots: scan.unreadableEncryptedSnapshots
        )
    }

    /// Safely deletes unreferenced blobs in `<folderURL>/blobs/`.
    /// FAIL-SAFE CIRCUIT BREAKER: If ANY snapshot in the backup or pre-restore directory cannot be decrypted/parsed,
    /// aborts immediately with zero deletions so encrypted snapshot attachments are NEVER harmed.
    @discardableResult
    static func collectOrphanedBlobs(
        in folderURL: URL,
        preRestoreDirectoryURL: URL? = nil,
        passphrase: String = "",
        minOrphanAgeSeconds: TimeInterval = 3600
    ) -> (removedCount: Int, freedBytes: Int64, skippedDueToLockedSnapshots: Bool) {
        let scan = scanBlobReferences(
            in: folderURL,
            preRestoreDirectoryURL: preRestoreDirectoryURL,
            passphrase: passphrase,
            minOrphanAgeSeconds: minOrphanAgeSeconds
        )
        if scan.unreadableEncryptedSnapshots > 0 {
            return (0, 0, true)
        }
        let fm = FileManager.default
        var removed = 0
        var freed: Int64 = 0
        for (url, bytes) in scan.orphanURLs {
            if (try? fm.removeItem(at: url)) != nil {
                removed += 1
                freed += bytes
            }
        }
        return (removed, freed, false)
    }

    private struct BlobRefScan {
        let totalBlobCount: Int
        let totalBytes: Int64
        let orphanURLs: [(URL, Int64)]
        let orphanBytes: Int64
        let unreadableEncryptedSnapshots: Int
    }

    private static func scanBlobReferences(
        in folderURL: URL,
        preRestoreDirectoryURL: URL?,
        passphrase: String,
        minOrphanAgeSeconds: TimeInterval
    ) -> BlobRefScan {
        let fm = FileManager.default
        let blobsDir = folderURL.appendingPathComponent("blobs", isDirectory: true)
        guard let blobFiles = try? fm.contentsOfDirectory(
            at: blobsDir,
            includingPropertiesForKeys: [.fileSizeKey, .contentModificationDateKey, .isRegularFileKey],
            options: [.skipsHiddenFiles]
        ) else {
            return BlobRefScan(totalBlobCount: 0, totalBytes: 0, orphanURLs: [], orphanBytes: 0, unreadableEncryptedSnapshots: 0)
        }

        let validBlobs = blobFiles.filter { url in
            let n = url.lastPathComponent
            return n.prefix(64).count == 64 && n.prefix(64).allSatisfy({ "0123456789abcdef".contains($0) }) && [".blob", ".blob.enc"].contains(String(n.dropFirst(64)))
        }
        var totalBytes: Int64 = 0
        for u in validBlobs {
            totalBytes += Int64((try? u.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)
        }

        var referenced: Set<String> = []
        var unreadableEncrypted = 0
        do {
            for snap in try managedSnapshots(root: folderURL, safety: preRestoreDirectoryURL) {
                let rv = try? snap.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey, .creationDateKey])
                let bytes = rv?.fileSize ?? 0
                let mtime = rv?.contentModificationDate ?? rv?.creationDate ?? Date.distantPast
                let probe = probeSnapshotFile(url: snap, bytes: bytes, mtime: mtime, passphrase: passphrase)
                if probe.readable {
                    referenced.formUnion(probe.blobRefs)
                } else {
                    unreadableEncrypted += 1
                }
            }
        } catch { unreadableEncrypted += 1 }

        let now = Date()
        var orphans: [(URL, Int64)] = []
        var orphanBytes: Int64 = 0
        if unreadableEncrypted == 0 {
            for u in validBlobs {
                guard !referenced.contains(u.lastPathComponent) else { continue }
                let rv = try? u.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey])
                let mtime = rv?.contentModificationDate ?? Date.distantPast
                if minOrphanAgeSeconds > 0 && now.timeIntervalSince(mtime) < minOrphanAgeSeconds {
                    continue
                }
                let size = Int64(rv?.fileSize ?? 0)
                orphans.append((u, size))
                orphanBytes += size
            }
        }

        return BlobRefScan(
            totalBlobCount: validBlobs.count,
            totalBytes: totalBytes,
            orphanURLs: orphans,
            orphanBytes: orphanBytes,
            unreadableEncryptedSnapshots: unreadableEncrypted
        )
    }

    /// Writes an atomic, integrity-verified pre-restore safety snapshot before overwriting the workspace.
    /// Always saves in the workspace. Only an enabled local backup target may receive a mirror.
    static func createPreRestoreSafetySnapshot(
        database: PersistedDatabase,
        settings: AppSettings,
        secrets: LocalSecretsVault,
        dataDirectoryURL: URL,
        now: Date = Date()
    ) throws -> URL {
        let fm = FileManager.default
        let syncPath = settings.localBackupFolderPath.trimmingCharacters(in: .whitespacesAndNewlines)

        let shouldEncrypt = settings.backupEncryptionEnabled
        let built = try buildSnapshotPayload(
            database: database,
            encrypt: shouldEncrypt,
            passphrase: try writeSecret(settings: settings, secrets: secrets),
            dataDirectoryURL: dataDirectoryURL,
            blobDirectoryURL: nil
        )

        let fmt = DateFormatter()
        fmt.dateFormat = "yyyyMMdd-HHmmss"
        let fileName = "looma-pre-restore-\(fmt.string(from: now))-\(UUID().uuidString).\(built.fileExtension)"

        let safetyDir = dataDirectoryURL.appendingPathComponent("pre_restore_snapshots", isDirectory: true)
        try fm.createDirectory(at: safetyDir, withIntermediateDirectories: true)
        let primaryURL = safetyDir.appendingPathComponent(fileName)
        try built.payload.write(to: primaryURL, options: [.atomic])
        try? fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: primaryURL.path)

        // Verify written bytes match byte-for-byte before proceeding with any destructive restore!
        let verified = try Data(contentsOf: primaryURL)
        guard verified == built.payload else {
            try? fm.removeItem(at: primaryURL)
            throw NSError(domain: "LoomaBackup", code: 500, userInfo: [NSLocalizedDescriptionKey: "恢复前安全快照校验失败，已中止覆盖"])
        }

        // Other providers may retain a previous folder path in preferences.
        if settings.backupEnabled, settings.backupProvider == .localFolder,
           !syncPath.isEmpty, fm.isWritableFile(atPath: syncPath) {
            let mirrorURL = URL(fileURLWithPath: syncPath, isDirectory: true).appendingPathComponent(fileName)
            if mirrorURL.standardizedFileURL == primaryURL.standardizedFileURL { return primaryURL }
            do {
                try LocalFileExchange.publish(to: mirrorURL, replacing: false) { temporary in
                    try fm.copyItem(at: primaryURL, to: temporary)
                    try fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: temporary.path)
                    guard try Data(contentsOf: temporary) == verified else { throw CocoaError(.fileReadCorruptFile) }
                }
                return mirrorURL
            } catch {
                return primaryURL
            }
        }
        return primaryURL
    }

    static func buildSnapshotPayload(
        database: PersistedDatabase,
        encrypt: Bool,
        passphrase: String,
        dataDirectoryURL: URL? = nil,
        blobDirectoryURL: URL? = nil
    ) throws -> (payload: Data, fileExtension: String, newBlobsWritten: Int, deduplicatedBlobsSkipped: Int) {
        var sanitizedDB = database
        sanitizedDB.settings = sanitizedSettingsForBackup(database.settings)
        bundleReferencedAttachments(
            into: &sanitizedDB,
            dataDirectoryURL: dataDirectoryURL,
            includeAttachments: database.settings.includeAttachments
        )

        var newBlobs = 0
        var dedupBlobs = 0
        if let blobDirectoryURL, database.settings.includeAttachments {
            let stats = try externalizeAttachmentsToBlobPool(
                database: &sanitizedDB,
                blobDirectoryURL: blobDirectoryURL,
                encrypt: encrypt,
                passphrase: passphrase
            )
            newBlobs = stats.newBlobsWritten
            dedupBlobs = stats.deduplicatedBlobsSkipped
        }

        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        let plaintext = try encoder.encode(sanitizedDB)

        if encrypt {
            let encrypted = try BackupCrypto.encrypt(plaintext: plaintext, passphrase: passphrase)
            // Round-trip self-check before writing/uploading anywhere
            let roundTrip = try BackupCrypto.decrypt(envelopeData: encrypted, passphrase: passphrase)
            guard roundTrip == plaintext else {
                throw BackupCryptoError.decryptionFailed
            }
            return (encrypted, "looma.enc", newBlobs, dedupBlobs)
        } else {
            return (plaintext, "json", newBlobs, dedupBlobs)
        }
    }

    static func writeSecret(settings: AppSettings, secrets: LocalSecretsVault) throws -> String {
        guard settings.backupEncryptionEnabled else { return "" }
        if let id = settings.backupDeviceKeyID { return try BackupDeviceKey.load(id) }
        guard secrets.backupEncryptionPassphrase.trimmingCharacters(in: .whitespacesAndNewlines).count >= BackupCrypto.minimumPassphraseLength else {
            throw BackupCryptoError.passphraseTooShort
        }
        return secrets.backupEncryptionPassphrase
    }

    static func executeBackup(
        database: PersistedDatabase,
        settings: AppSettings,
        secrets: LocalSecretsVault,
        dataDirectoryURL: URL? = nil,
        now: Date = Date(),
        isAutomatic: Bool = false,
        session: URLSession = .shared
    ) async -> BackupExecutionResult {
        let encrypted = settings.backupEncryptionEnabled

        // For local/cloud-synced folders (Aliyun Drive / iCloud Drive / local folder), validate folder first
        // and externalize attachments into `<folder>/blobs/` for zero-duplication lightweight snapshots!
        let secret: String
        do { secret = try writeSecret(settings: settings, secrets: secrets) }
        catch { return .init(ok: false, message: "加密配置不可用", detail: error.localizedDescription, filePath: nil, byteCount: 0, isEncrypted: encrypted) }
        if settings.backupProvider == .localFolder {
            let folderPath = settings.localBackupFolderPath.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !folderPath.isEmpty else {
                return BackupExecutionResult(
                    ok: false,
                    message: "未配置本地备份目录",
                    detail: "请先在「设置 → 云备份」中选择一个同步文件夹或 iCloud 目录后再备份",
                    filePath: nil,
                    byteCount: 0,
                    isEncrypted: encrypted
                )
            }
            let fm = FileManager.default
            var isDir: ObjCBool = false
            guard fm.fileExists(atPath: folderPath, isDirectory: &isDir), isDir.boolValue else {
                return BackupExecutionResult(
                    ok: false,
                    message: "备份目录不存在或已断开",
                    detail: folderPath,
                    filePath: nil,
                    byteCount: 0,
                    isEncrypted: encrypted
                )
            }
            guard fm.isWritableFile(atPath: folderPath) else {
                return BackupExecutionResult(
                    ok: false,
                    message: "备份目录无写入权限",
                    detail: folderPath,
                    filePath: nil,
                    byteCount: 0,
                    isEncrypted: encrypted
                )
            }
            let root = URL(fileURLWithPath: folderPath, isDirectory: true)
            do {
                return try VersionedBackup.withLock(root: root) {
                    try writeLocalVersion(database: database, settings: settings, root: root, secret: secret,
                                          dataDirectory: dataDirectoryURL, now: now, automatic: isAutomatic)
                }
            } catch {
                return .init(ok: false, message: "本地备份未完成", detail: error.localizedDescription,
                             filePath: nil, byteCount: 0, isEncrypted: encrypted)
            }
        }

        let payload: Data
        let ext: String
        var migrationWarning: String?
        if encrypted {
            do { try await RemoteBackupHistory(settings: settings, secrets: secrets, session: session, now: now).encryptExisting(with: secret) }
            catch { migrationWarning = error.localizedDescription }
        }
        do {
            let built = try buildSnapshotPayload(
                database: database,
                encrypt: encrypted,
                passphrase: secret,
                dataDirectoryURL: dataDirectoryURL,
                blobDirectoryURL: nil
            )
            payload = built.payload
            ext = built.fileExtension
        } catch {
            return BackupExecutionResult(
                ok: false,
                message: "备份快照构建失败",
                detail: error.localizedDescription,
                filePath: nil,
                byteCount: 0,
                isEncrypted: encrypted
            )
        }

        let df = DateFormatter()
        df.locale = Locale(identifier: "en_US_POSIX")
        df.dateFormat = "yyyyMMdd-HHmmss"
        let fileName = "looma-snapshot-\(df.string(from: now))-\(UUID().uuidString).\(ext)"

        var result: BackupExecutionResult
        switch settings.backupProvider {
        case .localFolder:
            preconditionFailure("Local snapshots are handled before remote transport")
        case .webDAV:
            result = await executeWebDAVBackup(
                payload: payload,
                fileName: fileName,
                settings: settings,
                secrets: secrets,
                encrypted: encrypted,
                session: session
            )

        case .cloudflareR2:
            result = await executeS3Backup(
                payload: payload,
                fileName: fileName,
                endpointStr: settings.effectiveR2Endpoint,
                bucket: settings.backupBucket,
                region: "auto",
                usePathStyle: true,
                prefix: settings.backupPathPrefix,
                accessKeyId: secrets.backupAccessKeyId,
                secretKey: secrets.backupSecretKey,
                providerLabel: "Cloudflare R2",
                encrypted: encrypted,
                now: now,
                session: session
            )

        case .s3Compatible:
            result = await executeS3Backup(
                payload: payload,
                fileName: fileName,
                endpointStr: settings.backupEndpoint,
                bucket: settings.backupBucket,
                region: settings.s3Region.isEmpty ? "us-east-1" : settings.s3Region,
                usePathStyle: settings.s3UsePathStyle,
                prefix: settings.backupPathPrefix,
                accessKeyId: secrets.backupAccessKeyId,
                secretKey: secrets.backupSecretKey,
                providerLabel: "S3 兼容存储",
                encrypted: encrypted,
                now: now,
                session: session
            )
        }
        if let migrationWarning {
            result.historyMigrationIncomplete = true
            result.detail += " · 历史转换未完成：\(migrationWarning)"
        }
        return result
    }

    // MARK: - 2. Real WebDAV HTTP PUT Backup

    private static func executeWebDAVBackup(
        payload: Data,
        fileName: String,
        settings: AppSettings,
        secrets: LocalSecretsVault,
        encrypted: Bool,
        session: URLSession
    ) async -> BackupExecutionResult {
        let endpointRaw = settings.backupEndpoint.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !endpointRaw.isEmpty,
              let baseURL = URL(string: endpointRaw),
              baseURL.scheme == "http" || baseURL.scheme == "https" else {
            return BackupExecutionResult(
                ok: false,
                message: "WebDAV 地址未配置或格式无效",
                detail: "请在「设置 → 云备份」中填写完整的 WebDAV URL",
                filePath: nil,
                byteCount: 0,
                isEncrypted: encrypted
            )
        }

        let username = settings.webdavUsername.trimmingCharacters(in: .whitespacesAndNewlines)
        let password = secrets.webdavPassword
        guard !username.isEmpty, !password.isEmpty else {
            return BackupExecutionResult(
                ok: false,
                message: "WebDAV 账号或应用专用密码为空",
                detail: "请补全凭据后再执行备份",
                filePath: nil,
                byteCount: 0,
                isEncrypted: encrypted
            )
        }

        let trimmedPrefix = settings.backupPathPrefix
            .trimmingCharacters(in: CharacterSet(charactersIn: "/ "))
        let normalizedBase = endpointRaw.hasSuffix("/") ? endpointRaw : endpointRaw + "/"
        let objectPath = trimmedPrefix.isEmpty ? fileName : "\(trimmedPrefix)/\(fileName)"
        guard let targetURL = URL(string: normalizedBase + objectPath) else {
            return BackupExecutionResult(
                ok: false,
                message: "无法拼接 WebDAV 上传地址",
                detail: normalizedBase + objectPath,
                filePath: nil,
                byteCount: 0,
                isEncrypted: encrypted
            )
        }

        let authHeader = "Basic " + Data("\(username):\(password)".utf8).base64EncodedString()

        // Ensure intermediate prefix collection exists if configured (best-effort MKCOL)
        if !trimmedPrefix.isEmpty, let dirURL = URL(string: normalizedBase + trimmedPrefix + "/") {
            var mkcol = URLRequest(url: dirURL)
            mkcol.httpMethod = "MKCOL"
            mkcol.timeoutInterval = 15
            mkcol.setValue(authHeader, forHTTPHeaderField: "Authorization")
            _ = try? await session.data(for: mkcol)
        }

        var req = URLRequest(url: targetURL)
        req.httpMethod = "PUT"
        req.timeoutInterval = 45
        req.setValue(authHeader, forHTTPHeaderField: "Authorization")
        req.setValue(encrypted ? "application/octet-stream" : "application/json", forHTTPHeaderField: "Content-Type")
        req.httpBody = payload

        do {
            let (respData, response) = try await session.data(for: req)
            guard let http = response as? HTTPURLResponse else {
                return BackupExecutionResult(
                    ok: false,
                    message: "WebDAV 响应异常",
                    detail: "未收到有效 HTTP 响应",
                    filePath: nil,
                    byteCount: 0,
                    isEncrypted: encrypted
                )
            }
            guard (200...299).contains(http.statusCode) else {
                let snippet = String(data: respData.prefix(160), encoding: .utf8) ?? ""
                return BackupExecutionResult(
                    ok: false,
                    message: "WebDAV 上传失败（HTTP \(http.statusCode)）",
                    detail: snippet.isEmpty ? "请检查目录权限或应用专用密码" : snippet,
                    filePath: nil,
                    byteCount: 0,
                    isEncrypted: encrypted
                )
            }

            let encLabel = encrypted ? "AES-256-GCM 已加密 · " : ""
            return BackupExecutionResult(
                ok: true,
                message: "已完成 WebDAV 云备份",
                detail: "\(encLabel)\(objectPath)",
                filePath: nil,
                byteCount: payload.count,
                isEncrypted: encrypted
            )
        } catch {
            return BackupExecutionResult(
                ok: false,
                message: "WebDAV 上传失败",
                detail: error.localizedDescription,
                filePath: nil,
                byteCount: 0,
                isEncrypted: encrypted
            )
        }
    }

    // MARK: - 3. Real S3 / Cloudflare R2 AWS Signature v4 PUT & HEAD Verification

    static func signedS3Request(
        method: String,
        endpointStr: String,
        bucket: String,
        objectKey: String?,
        region: String,
        usePathStyle: Bool,
        accessKeyId: String,
        secretKey: String,
        payload: Data,
        contentType: String? = nil,
        now: Date = Date(),
        query: [String: String] = [:]
    ) throws -> URLRequest {
        let epClean = endpointStr.trimmingCharacters(in: .whitespacesAndNewlines).trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        guard let epURL = URL(string: epClean),
              let scheme = epURL.scheme, (scheme == "http" || scheme == "https"),
              let epHost = epURL.host else {
            throw NSError(domain: "LoomaBackup", code: -1, userInfo: [NSLocalizedDescriptionKey: "S3 Endpoint 地址格式无效"])
        }
        let cleanBucket = bucket.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanBucket.isEmpty else {
            throw NSError(domain: "LoomaBackup", code: -2, userInfo: [NSLocalizedDescriptionKey: "Bucket 名称不能为空"])
        }
        guard !accessKeyId.trimmingCharacters(in: .whitespaces).isEmpty,
              !secretKey.trimmingCharacters(in: .whitespaces).isEmpty else {
            throw NSError(domain: "LoomaBackup", code: -3, userInfo: [NSLocalizedDescriptionKey: "Access Key ID 或 Secret Access Key 为空"])
        }

        let portSuffix = epURL.port.map { ":\($0)" } ?? ""
        let host: String
        let canonicalPath: String

        let cleanedKey = objectKey?.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        if usePathStyle {
            host = "\(epHost)\(portSuffix)"
            if let key = cleanedKey, !key.isEmpty {
                canonicalPath = "/\(encodeS3PathSegment(cleanBucket))/\(encodeS3Path(key))"
            } else {
                canonicalPath = "/\(encodeS3PathSegment(cleanBucket))"
            }
        } else {
            host = "\(cleanBucket).\(epHost)\(portSuffix)"
            if let key = cleanedKey, !key.isEmpty {
                canonicalPath = "/\(encodeS3Path(key))"
            } else {
                canonicalPath = "/"
            }
        }

        let queryString = query.map { "\(encodeS3PathSegment($0.key))=\(encodeS3PathSegment($0.value))" }.sorted().joined(separator: "&")
        let querySuffix = queryString.isEmpty ? "" : "?" + queryString
        guard let targetURL = URL(string: "\(scheme)://\(host)\(canonicalPath)\(querySuffix)") else {
            throw NSError(domain: "LoomaBackup", code: -4, userInfo: [NSLocalizedDescriptionKey: "无法拼接对象存储 URL"])
        }

        let amzDateFmt = DateFormatter()
        amzDateFmt.locale = Locale(identifier: "en_US_POSIX")
        amzDateFmt.timeZone = TimeZone(secondsFromGMT: 0)
        amzDateFmt.dateFormat = "yyyyMMdd'T'HHmmss'Z'"
        let amzDate = amzDateFmt.string(from: now)

        let dateStampFmt = DateFormatter()
        dateStampFmt.locale = Locale(identifier: "en_US_POSIX")
        dateStampFmt.timeZone = TimeZone(secondsFromGMT: 0)
        dateStampFmt.dateFormat = "yyyyMMdd"
        let dateStamp = dateStampFmt.string(from: now)

        let payloadHash = sha256Hex(payload)
        let service = "s3"
        let cleanRegion = region.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "auto" : region.trimmingCharacters(in: .whitespacesAndNewlines)

        let canonicalHeaders = "host:\(host)\nx-amz-content-sha256:\(payloadHash)\nx-amz-date:\(amzDate)\n"
        let signedHeaders = "host;x-amz-content-sha256;x-amz-date"
        let canonicalRequest = [
            method,
            canonicalPath,
            queryString,
            canonicalHeaders,
            signedHeaders,
            payloadHash
        ].joined(separator: "\n")

        let credentialScope = "\(dateStamp)/\(cleanRegion)/\(service)/aws4_request"
        let stringToSign = [
            "AWS4-HMAC-SHA256",
            amzDate,
            credentialScope,
            sha256Hex(Data(canonicalRequest.utf8))
        ].joined(separator: "\n")

        let kDate = hmacSHA256(key: Data("AWS4\(secretKey)".utf8), data: Data(dateStamp.utf8))
        let kRegion = hmacSHA256(key: kDate, data: Data(cleanRegion.utf8))
        let kService = hmacSHA256(key: kRegion, data: Data(service.utf8))
        let kSigning = hmacSHA256(key: kService, data: Data("aws4_request".utf8))
        let signature = hmacSHA256(key: kSigning, data: Data(stringToSign.utf8)).map { String(format: "%02x", $0) }.joined()

        let authorization = "AWS4-HMAC-SHA256 Credential=\(accessKeyId)/\(credentialScope), SignedHeaders=\(signedHeaders), Signature=\(signature)"

        var req = URLRequest(url: targetURL)
        req.httpMethod = method
        req.timeoutInterval = 45
        req.setValue(host, forHTTPHeaderField: "Host")
        req.setValue(payloadHash, forHTTPHeaderField: "x-amz-content-sha256")
        req.setValue(amzDate, forHTTPHeaderField: "x-amz-date")
        req.setValue(authorization, forHTTPHeaderField: "Authorization")
        if let contentType {
            req.setValue(contentType, forHTTPHeaderField: "Content-Type")
        }
        if !payload.isEmpty {
            req.httpBody = payload
        }
        return req
    }

    private static func executeS3Backup(
        payload: Data,
        fileName: String,
        endpointStr: String,
        bucket: String,
        region: String,
        usePathStyle: Bool,
        prefix: String,
        accessKeyId: String,
        secretKey: String,
        providerLabel: String,
        encrypted: Bool,
        now: Date,
        session: URLSession
    ) async -> BackupExecutionResult {
        let trimmedPrefix = prefix.trimmingCharacters(in: CharacterSet(charactersIn: "/ "))
        let key = trimmedPrefix.isEmpty ? fileName : "\(trimmedPrefix)/\(fileName)"
        do {
            let req = try signedS3Request(
                method: "PUT",
                endpointStr: endpointStr,
                bucket: bucket,
                objectKey: key,
                region: region,
                usePathStyle: usePathStyle,
                accessKeyId: accessKeyId,
                secretKey: secretKey,
                payload: payload,
                contentType: encrypted ? "application/octet-stream" : "application/json",
                now: now
            )
            let (respData, response) = try await session.data(for: req)
            guard let http = response as? HTTPURLResponse else {
                return BackupExecutionResult(
                    ok: false,
                    message: "\(providerLabel) 响应异常",
                    detail: "未收到有效 HTTP 响应",
                    filePath: nil,
                    byteCount: 0,
                    isEncrypted: encrypted
                )
            }
            guard (200...299).contains(http.statusCode) else {
                let snippet = String(data: respData.prefix(160), encoding: .utf8) ?? ""
                return BackupExecutionResult(
                    ok: false,
                    message: "\(providerLabel) 上传失败（HTTP \(http.statusCode)）",
                    detail: snippet.isEmpty ? "请检查存储桶权限、区域和 AccessKey" : snippet,
                    filePath: nil,
                    byteCount: 0,
                    isEncrypted: encrypted
                )
            }
            let encLabel = encrypted ? "AES-256-GCM 已加密 · " : ""
            return BackupExecutionResult(
                ok: true,
                message: "已完成 \(providerLabel) 云备份",
                detail: "\(encLabel)\(bucket)/\(key)",
                filePath: nil,
                byteCount: payload.count,
                isEncrypted: encrypted
            )
        } catch {
            return BackupExecutionResult(
                ok: false,
                message: "\(providerLabel) 上传失败",
                detail: error.localizedDescription,
                filePath: nil,
                byteCount: 0,
                isEncrypted: encrypted
            )
        }
    }

    static func testS3BucketAccess(
        endpointStr: String,
        bucket: String,
        region: String,
        usePathStyle: Bool,
        accessKeyId: String,
        secretKey: String,
        label: String,
        session: URLSession = .shared
    ) async -> (ok: Bool, message: String) {
        let start = Date()
        do {
            let req = try signedS3Request(
                method: "HEAD",
                endpointStr: endpointStr,
                bucket: bucket,
                objectKey: nil,
                region: region,
                usePathStyle: usePathStyle,
                accessKeyId: accessKeyId,
                secretKey: secretKey,
                payload: Data()
            )
            let (_, response) = try await session.data(for: req)
            let ms = Int(Date().timeIntervalSince(start) * 1000)
            guard let http = response as? HTTPURLResponse else {
                return (false, "\(label) 未返回有效 HTTP 响应")
            }
            if (200...299).contains(http.statusCode) {
                return (true, "\(label) 存储桶鉴权通过（HTTP \(http.statusCode) · \(ms)ms）")
            } else if http.statusCode == 401 || http.statusCode == 403 {
                return (false, "\(label) 鉴权失败（HTTP \(http.statusCode) · \(ms)ms），请检查 Access Key 与存储桶读写权限")
            } else if http.statusCode == 404 {
                return (false, "\(label) 存储桶「\(bucket)」不存在（HTTP 404 · \(ms)ms）")
            } else {
                return (false, "\(label) 返回异常状态 HTTP \(http.statusCode)（\(ms)ms）")
            }
        } catch {
            return (false, "无法连接 \(label)：\(error.localizedDescription)")
        }
    }

    private static func sha256Hex(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    private static func hmacSHA256(key: Data, data: Data) -> Data {
        let symKey = SymmetricKey(data: key)
        let mac = HMAC<SHA256>.authenticationCode(for: data, using: symKey)
        return Data(mac)
    }

    private static func encodeS3Path(_ path: String) -> String {
        path.split(separator: "/").map { encodeS3PathSegment(String($0)) }.joined(separator: "/")
    }

    private static func encodeS3PathSegment(_ segment: String) -> String {
        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: "-_.~")
        return segment.addingPercentEncoding(withAllowedCharacters: allowed) ?? segment
    }
}
