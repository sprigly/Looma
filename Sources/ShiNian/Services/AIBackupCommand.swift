import CryptoKit
import Foundation

/// Paths refer to local files. Passwords and recovery keys stay in the app process.
struct AIBackupRestore: Equatable {
    let workspace: URL
    let snapshot: URL
    let digest: Data
    let passwordFile: URL?

    @MainActor func apply(in store: AppStore) throws -> String {
        try AIBackupCommand.checkAccess(store)
        guard store.dataDirectoryURL.standardizedFileURL == workspace, !store.isBackupRunning, !store.isStorageWriteLocked else {
            throw VersionedBackup.invalid("工作区已变化或正在执行备份，请重新检查快照。")
        }
        let password = try AIBackupCommand.readPassword(passwordFile, in: store)
        let safety = try store.restoreFromBackupSnapshot(at: snapshot, passphrase: password, preserveLocalAuthority: true, expectedDigest: digest)
        return "已恢复「\(snapshot.lastPathComponent)」，恢复前安全快照：\(safety?.path ?? "")"
    }
}

struct AIBackupCommand: Decodable {
    enum Operation: String, Decodable {
        case settings, configure, test, list, create, inspect, export, restore
        case restoreItem = "restore_item", encryption, importKey = "import_key", exportKey = "export_key"
    }
    enum Result {
        case receipt(String)
        case confirmation(AIBackupRestore)
    }
    let operation: Operation
    var provider, folder, endpoint, bucket, prefix, accountId, username, region, credentialsFile: String?
    var enabled, onQuit, pathStyle: Bool?
    var frequencyHours, retentionCount: Int?
    var offset, limit: Int?
    var source, destination, passwordFile, entityKind, entityId: String?

    static func splitLegacySettings(_ action: [String: Any]) -> [[String: Any]] {
        guard action["type"] as? String == "update_settings" else { return [action] }
        var general = action
        var config: [String: Any] = ["type": "manage_backup", "operation": "configure"]
        for (old, new) in [("backup_enabled","enabled"), ("backup_on_quit_enabled","on_quit"),
                           ("backup_frequency_hours","frequency_hours"), ("backup_retention_count","retention_count")] {
            config[new] = general.removeValue(forKey: old)
        }
        let encryption = general.removeValue(forKey: "backup_encryption_enabled")
        var actions: [[String: Any]] = general.count > 1 ? [general] : []
        if config.count > 2 { actions.append(config) }
        if let encryption { actions.append(["type":"manage_backup", "operation":"encryption", "enabled":encryption]) }
        return actions.isEmpty ? [action] : actions
    }

    static let usage = """
    manage_backup 直接调用备份服务。参数放在顶层。operation 可选：
    settings / list 查询配置或快照；configure 保存或 test 只测试草稿，可传 provider(local/webdav/s3/r2)、folder、endpoint、bucket、prefix、account_id、username、region、path_style、enabled、frequency_hours(0=仅手动)、on_quit、retention_count(0=不限)。
    create 立即备份并等待结果；inspect / restore / export 使用 source（快照绝对路径、已列出的文件名或 latest），export 另传 destination（新文件路径）。list 和 inspect 支持 offset 和 limit（每页最多 100）。restore_item 另传 inspect 返回的 entity_kind、entity_id。
    encryption 用 enabled 开关加密，默认使用钥匙串，可用 password_file 指定本地口令文件。import_key 用 source，export_key 用 destination。inspect/export/restore 可选 password_file。远端凭据可用 credentials_file 指定本地 JSON 文件（webdav_password 或 access_key_id、secret_access_key）。凭据只在本机读取，勿要求用户在聊天中粘贴。路径支持 ~/。只有需要修改时才调用写操作。
    """
    static func parse(_ args: [String: Any]) throws -> Self {
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        let cmd: Self
        do { cmd = try decoder.decode(Self.self, from: JSONSerialization.data(withJSONObject: args)) }
        catch { throw VersionedBackup.invalid("备份操作或字段类型无效，请查询 capabilities。") }
        let fields: Set<String>
        switch cmd.operation {
        case .settings, .create: fields = []
        case .list: fields = ["offset","limit"]
        case .configure, .test:
            fields = ["provider","folder","endpoint","bucket","prefix","account_id","username","region","credentials_file","path_style","enabled","on_quit","frequency_hours","retention_count"]
        case .inspect: fields = ["source","password_file","offset","limit"]
        case .restore: fields = ["source","password_file"]
        case .restoreItem: fields = ["source","password_file","entity_kind","entity_id"]
        case .export: fields = ["source","destination","password_file"]
        case .encryption: fields = ["enabled","password_file"]
        case .importKey: fields = ["source"]
        case .exportKey: fields = ["destination"]
        }
        guard Set(args.keys).subtracting(["type","operation"]).isSubset(of: fields) else {
            throw VersionedBackup.invalid("该备份操作包含未知参数，请查询 capabilities。")
        }
        guard (cmd.offset ?? 0) >= 0, (1...100).contains(cmd.limit ?? 40) else {
            throw VersionedBackup.invalid("offset 须为非负数，limit 为 1 到 100。")
        }
        return cmd
    }

    @MainActor static func checkAccess(_ store: AppStore) throws {
        guard store.settings.aiEnabled, store.settings.aiFullAccessEnabled, store.settings.aiReadScope == .fullLibraryIndex else {
            throw VersionedBackup.invalid("资料库备份操作需要完整程序控制权限和全库读取范围。")
        }
    }

    @MainActor static func readPassword(_ file: URL?, in store: AppStore) throws -> String {
        guard let file else { return store.secrets.backupEncryptionPassphrase }
        return try String(contentsOf: LocalFileExchange.regularFile(file), encoding: .utf8).trimmingCharacters(in: .newlines)
    }
    @MainActor private func snapshotURL(_ store: AppStore) throws -> URL {
        guard let source, !source.isEmpty else { throw VersionedBackup.invalid("请指定快照 source。") }
        if source.hasPrefix("/") || source.hasPrefix("~/") { return try LocalFileExchange.regularFile(LocalFileExchange.localURL(source)) }
        let snapshots = store.discoverLocalBackupSnapshots()
        if source == "latest", let first = snapshots.first { return first.fileURL }
        let match = snapshots.filter { $0.fileName == source }
        guard match.count == 1 else { throw VersionedBackup.invalid("未唯一定位快照，请先列出快照或提供完整路径。") }
        return match[0].fileURL
    }

    @MainActor private func draft(in store: AppStore) throws -> BackupPreferencesDraft {
        var draft = BackupPreferencesDraft(settings: store.settings, secrets: store.secrets)
        if let provider {
            switch provider {
            case "local": draft.settings.backupProvider = .localFolder
            case "webdav": draft.settings.backupProvider = .webDAV
            case "s3": draft.settings.backupProvider = .s3Compatible
            case "r2": draft.settings.backupProvider = .cloudflareR2
            default: throw VersionedBackup.invalid("未知存储服务，可选 local、webdav、s3 或 r2。")
            }
        }
        if let folder {
            let url = try LocalFileExchange.localURL(folder)
            if provider == nil { draft.settings.backupProvider = .localFolder }
            draft.settings.localBackupFolderPath = url.path
            if !FileManager.default.fileExists(atPath: url.path) { draft.directoryToCreate = url }
            else if try url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory != true {
                throw VersionedBackup.invalid("备份目标必须是目录。")
            }
        }
        if let endpoint {
            guard let u = URLComponents(string: endpoint), ["https","http"].contains(u.scheme?.lowercased() ?? ""),
                  u.host?.isEmpty == false, u.user == nil, u.password == nil, u.query == nil, u.fragment == nil else {
                throw VersionedBackup.invalid("请输入不含内嵌凭据的 HTTP(S) 服务地址。")
            }
            draft.settings.backupEndpoint = endpoint
        }
        if let bucket { draft.settings.backupBucket = bucket }
        if let prefix { draft.settings.backupPathPrefix = prefix }
        if let accountId {
            guard accountId.count == 32 && accountId.utf8.allSatisfy({ (48...57).contains($0) || (65...70).contains($0) || (97...102).contains($0) }) else {
                throw VersionedBackup.invalid("R2 Account ID 须为 32 位十六进制字符。")
            }
            draft.settings.r2AccountId = accountId
        }
        if let username { draft.settings.webdavUsername = username }
        if let region { draft.settings.s3Region = region }
        if let pathStyle { draft.settings.s3UsePathStyle = pathStyle }
        if let enabled { draft.settings.backupEnabled = enabled }
        if let onQuit { draft.settings.backupOnQuitEnabled = onQuit }
        if let frequencyHours {
            guard frequencyHours >= 0, frequencyHours <= 168 else { throw VersionedBackup.invalid("备份间隔须为 0 到 168 小时。") }
            draft.settings.backupFrequencyHours = frequencyHours
        }
        if let retentionCount {
            guard retentionCount >= 0 else { throw VersionedBackup.invalid("保留份数不能为负数。") }
            draft.settings.backupRetentionCount = retentionCount
        }
        let credentials: [String: String]
        if let credentialsFile {
            let url = try LocalFileExchange.regularFile(LocalFileExchange.localURL(credentialsFile))
            guard let fields = try? JSONDecoder().decode([String: String].self, from: Data(contentsOf: url)),
                  !fields.isEmpty, Set(fields.keys).isSubset(of: ["webdav_password","access_key_id","secret_access_key"]) else {
                throw VersionedBackup.invalid("凭据文件格式错误，仅接受指定的备份凭据字段。")
            }
            credentials = fields
        } else { credentials = [:] }

        // A stored credential belongs to its server, even when editing an inactive provider.
        func origin(_ endpoint: String) -> String? {
            guard let url = URLComponents(string: endpoint), let scheme = url.scheme?.lowercased(), let host = url.host?.lowercased() else { return nil }
            return "\(scheme)://\(host):\(url.port ?? (scheme == "https" ? 443 : 80))"
        }
        let hostChanged = origin(draft.settings.backupEndpoint) != origin(store.settings.backupEndpoint)
        let accountChanged = draft.settings.r2AccountId != store.settings.r2AccountId
        let selectingObjectStorage = [.s3Compatible, .cloudflareR2].contains(draft.settings.backupProvider)
            && draft.settings.backupProvider != store.settings.backupProvider
        if hostChanged && !store.secrets.webdavPassword.isEmpty && credentials["webdav_password"] == nil {
            throw VersionedBackup.invalid("更改服务地址时请为新地址提供本地 WebDAV 凭据，原配置已保留。")
        }
        if (hostChanged || accountChanged || selectingObjectStorage) && !store.secrets.backupSecretKey.isEmpty &&
            (credentials["access_key_id"] == nil || credentials["secret_access_key"] == nil) {
            throw VersionedBackup.invalid("更改存储服务地址或账号时请为新目标提供本地 S3/R2 凭据，原配置已保留。")
        }
        if let value = credentials["webdav_password"] { draft.secrets.webdavPassword = value }
        if let value = credentials["access_key_id"] { draft.secrets.backupAccessKeyId = value }
        if let value = credentials["secret_access_key"] { draft.secrets.backupSecretKey = value }
        return draft
    }

    @MainActor func execute(in store: AppStore) async throws -> Result {
        try Self.checkAccess(store)
        switch operation {
        case .settings, .test, .list, .inspect: break
        default:
            guard !store.isStorageWriteLocked, !store.isBackupRunning else { throw VersionedBackup.invalid("工作区只读或正在备份，未执行写操作。") }
        }
        switch operation {
        case .settings:
            let s = store.settings
            let target: String
            switch s.backupProvider {
            case .localFolder: target = s.localBackupFolderPath
            case .cloudflareR2: target = s.effectiveR2Endpoint + "/" + s.backupBucket
            case .s3Compatible, .webDAV: target = (URLComponents(string: s.backupEndpoint)?.host ?? "未配置地址") + (s.backupProvider == .s3Compatible ? "/" + s.backupBucket : "")
            }
            return .receipt("服务=\(s.backupProvider.rawValue)，目标=\(target)，计划=\(s.backupEnabled)，间隔=\(s.backupFrequencyHours)小时，保留=\(s.backupRetentionCount)份（0=不限），退出时备份=\(s.backupOnQuitEnabled)，加密=\(s.backupEncryptionEnabled)")
        case .configure:
            let changed = try store.commitBackupPreferences(draft(in: store))
            return .receipt(changed ? "已保存备份配置。" : "配置已经一致，无需写入。")
        case .test:
            let draft = try draft(in: store)
            let res = await store.testBackupConnection(settings: draft.settings, secrets: draft.secrets)
            guard res.ok else { throw VersionedBackup.invalid(res.message) }
            return .receipt(res.message)
        case .list:
            let items = store.discoverLocalBackupSnapshots()
            let rows = items.dropFirst(offset ?? 0).prefix(limit ?? 40).map { "\($0.fileURL.path) · \($0.isEncrypted ? "加密" : "明文")" }
            return .receipt((["共有 \(items.count) 个本地快照。"] + rows).joined(separator: "\n"))
        case .create:
            return .receipt(try await backup(store))
        case .encryption:
            guard let enabled else { throw VersionedBackup.invalid("需要指定 enabled。") }
            guard enabled != store.settings.backupEncryptionEnabled else {
                if passwordFile != nil { throw VersionedBackup.invalid("加密状态已一致；更换口令需要单独配置。") }
                return .receipt("加密开关已经一致，无需写入。")
            }
            let password = try passwordFile.map { try Self.readPassword(LocalFileExchange.localURL($0), in: store) }
            try store.setBackupEncryption(enabled, password: password)
            if enabled && store.isBackupDestinationConfigured {
                do { return .receipt("已启用备份加密。"+(try await backup(store))) }
                catch { throw VersionedBackup.invalid("已启用加密；本次备份未完成。"+error.localizedDescription) }
            }
            return .receipt(enabled ? "已启用备份加密。" : "之后新建的备份使用明文。")
        case .importKey:
            try store.importBackupKey(from: LocalFileExchange.regularFile(LocalFileExchange.localURL(source)))
            return .receipt("恢复密钥已导入。")
        case .exportKey:
            let target = try LocalFileExchange.localURL(destination)
            try store.exportBackupKey(to: target, replacing: false)
            return .receipt("已将恢复密钥导出到 \(target.path)。")
        case .inspect, .export, .restore, .restoreItem:
            let url = try snapshotURL(store)
            let passwordURL = try passwordFile.map(LocalFileExchange.localURL)
            let password = try Self.readPassword(passwordURL, in: store)
            if operation == .export {
                let target = try LocalFileExchange.localURL(destination)
                try store.exportBackupSnapshot(url, to: target, passphrase: password, replacing: false)
                return .receipt("已导出完整快照到 \(target.path)。")
            }
            if operation == .restore {
                let fingerprint = Data(SHA256.hash(data: try Data(contentsOf: url)))
                let restore = AIBackupRestore(workspace: store.dataDirectoryURL.standardizedFileURL, snapshot: url,
                                              digest: fingerprint, passwordFile: passwordURL)
                if store.settings.skipHighRiskConfirmation { return .receipt(try restore.apply(in: store)) }
                _ = try BackupService.inspectSnapshot(at: url, passphrase: password, expectedDigest: fingerprint)
                return .confirmation(restore)
            }
            let db = try BackupService.inspectSnapshot(at: url, passphrase: password)
            if operation == .inspect {
                let report = BackupService.computeDiff(current: store.currentPersistedDatabaseSnapshot(), snapshot: db)
                let rows = (report.willRecover + report.willRevert).dropFirst(offset ?? 0).prefix(limit ?? 40).compactMap { entry -> String? in
                    guard let kind = entry.kind, let id = entry.entityUUID else { return nil }
                    return "\(kind.rawValue) \(id) \(entry.title.prefix(160))"
                }
                return .receipt((["\(url.lastPathComponent)：找回 \(report.willRecover.count)，回退 \(report.willRevert.count)，移除 \(report.willRemove.count)，一致 \(report.unchangedCount)"] + rows).joined(separator: "\n"))
            }
            guard let kind = entityKind.flatMap(BackupDiffEntityKind.init(rawValue:)), let id = entityId.flatMap(UUID.init(uuidString:)) else {
                throw VersionedBackup.invalid("需要 inspect 返回的条目类型和 UUID。")
            }
            return .receipt(try store.restoreSingleEntityFromSnapshot(kind: kind, entityId: id, from: db, snapshotURL: url, passphrase: password))
        }
    }

    @MainActor private func backup(_ store: AppStore) async throws -> String {
        let isLocal = store.settings.backupProvider == .localFolder
        let r = await store.performBackupSnapshot()
        // A remote server may echo headers or arbitrary text in its HTTP error body.
        guard r.ok else { throw VersionedBackup.invalid(isLocal ? r.message + " · " + r.detail : r.message) }
        return r.message + " · " + (r.filePath ?? r.detail) + (r.historyMigrationIncomplete && r.filePath != nil ? " · "+r.detail : "")
    }
}
