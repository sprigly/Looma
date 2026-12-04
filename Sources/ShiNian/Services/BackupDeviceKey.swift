import CryptoKit
import Darwin
import Foundation

/// The key identifier travels with encrypted backups while the recovery secret stays strictly local
/// in a user-private `0o600` vault under `~/Library/Application Support/Looma/` (outside the workspace
/// and synced backup folders). Avoids macOS Keychain ACL prompts across ad-hoc/open-source rebuilds.
enum BackupDeviceKey {
    static let service = "com.looma.backup.recovery.v1"

    private static let lock = NSLock()

    static var vaultFileURL: URL {
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support", isDirectory: true)
        return appSupport
            .appendingPathComponent("Looma", isDirectory: true)
            .appendingPathComponent("backup-recovery-keys.json")
    }

    static func identifier(for secret: String) -> String? {
        guard secret.hasPrefix("LK1-"), let bytes = Data(base64Encoded: String(secret.dropFirst(4))),
              bytes.count == 32 else { return nil }
        return SHA256.hash(data: bytes).map { String(format: "%02x", $0) }.joined()
    }

    static func hasKey(_ id: String) -> Bool {
        (try? load(id)) != nil
    }

    static func create() throws -> String {
        let key = SymmetricKey(size: .bits256)
        let secret = "LK1-" + key.withUnsafeBytes { Data($0).base64EncodedString() }
        return try remember(secret)
    }

    static func remember(_ secret: String) throws -> String {
        guard let id = identifier(for: secret) else { throw CocoaError(.fileReadCorruptFile) }
        try lock.withLock {
            var map = readMapUnlocked()
            map[id] = secret
            try writeMapUnlocked(map)
        }
        guard try load(id) == secret else { throw BackupCryptoError.decryptionFailed }
        return id
    }

    static func load(_ id: String) throws -> String {
        let secret: String? = lock.withLock {
            readMapUnlocked()[id]
        }
        guard let secret, identifier(for: secret) == id else {
            throw NSError(domain: "LoomaBackup", code: 404, userInfo: [
                NSLocalizedDescriptionKey: "本机未找到该备份恢复密钥。若已在其他设备导出，请先导入恢复密钥。"
            ])
        }
        return secret
    }

    static func discardUnused(_ id: String) {
        lock.withLock {
            var map = readMapUnlocked()
            guard map.removeValue(forKey: id) != nil else { return }
            try? writeMapUnlocked(map)
        }
    }

    static func export(_ secret: String, to url: URL) throws {
        let tmp = url.deletingLastPathComponent().appendingPathComponent(".looma-key-" + UUID().uuidString)
        let fm = FileManager.default
        guard fm.createFile(atPath: tmp.path, contents: nil, attributes: [.posixPermissions: 0o600]) else {
            throw CocoaError(.fileWriteNoPermission)
        }
        defer { try? fm.removeItem(at: tmp) }
        let data = Data((secret + "\n").utf8)
        let output = try FileHandle(forWritingTo: tmp)
        defer { try? output.close() }
        try output.write(contentsOf: data)
        try output.synchronize()
        guard try Data(contentsOf: tmp) == data, rename(tmp.path, url.path) == 0 else { throw CocoaError(.fileWriteUnknown) }
    }

    // MARK: - Private 0o600 Atomic Local Vault

    private static func readMapUnlocked() -> [String: String] {
        let url = vaultFileURL
        guard let data = try? Data(contentsOf: url),
              let decoded = try? JSONDecoder().decode([String: String].self, from: data) else {
            return [:]
        }
        return decoded
    }

    private static func writeMapUnlocked(_ map: [String: String]) throws {
        let url = vaultFileURL
        let dir = url.deletingLastPathComponent()
        let fm = FileManager.default
        try fm.createDirectory(at: dir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let tmp = dir.appendingPathComponent(".looma-keys-" + UUID().uuidString)
        guard fm.createFile(atPath: tmp.path, contents: nil, attributes: [.posixPermissions: 0o600]) else {
            throw CocoaError(.fileWriteNoPermission)
        }
        defer { try? fm.removeItem(at: tmp) }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        let data = try encoder.encode(map)
        let handle = try FileHandle(forWritingTo: tmp)
        defer { try? handle.close() }
        try handle.write(contentsOf: data)
        try handle.synchronize()
        guard try Data(contentsOf: tmp) == data, rename(tmp.path, url.path) == 0 else {
            throw CocoaError(.fileWriteUnknown)
        }
        try? fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
    }
}
