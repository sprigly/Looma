import Foundation

extension AppStore {
    /// Both the settings sheet and the assistant commit a validated draft here.
    @discardableResult
    func commitBackupPreferences(_ draft: BackupPreferencesDraft) throws -> Bool {
        guard !isStorageWriteLocked else { throw VersionedBackup.invalid("工作区只读") }
        let merged = draft.merging(settings: settings, secrets: secrets)
        let settingsChanged = merged.settings != settings
        let secretsChanged = merged.secrets != secrets
        if isBackupRunning && (settingsChanged || secretsChanged) { throw VersionedBackup.invalid("正在执行备份，请在结束后保存配置。") }
        if let directory = draft.pendingDirectory {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        }
        guard settingsChanged || secretsChanged else { return false }
        let shortcutChanged = settings.backupGlobalShortcut != merged.settings.backupGlobalShortcut
        let scheduleChanged = settings.backupEnabled != merged.settings.backupEnabled ||
            settings.backupFrequencyHours != merged.settings.backupFrequencyHours
        var next = merged.settings
        next.hasPendingChanges = true
        try persistBackupPreferences(settings: settingsChanged ? next : nil, secrets: secretsChanged ? merged.secrets : nil)
        if scheduleChanged { rescheduleBackupTimer() }
        if shortcutChanged { _ = syncGlobalHotkeys() }
        return true
    }

    func importBackupKey(from file: URL) throws {
        guard !isStorageWriteLocked, !isBackupRunning else { throw VersionedBackup.invalid("当前无法更改恢复密钥") }
        let key = try String(contentsOf: file, encoding: .utf8).trimmingCharacters(in: .whitespacesAndNewlines)
        let id = try BackupDeviceKey.remember(key)
        guard settings.backupDeviceKeyID != id else { return }
        var next = settings
        next.backupDeviceKeyID = id
        try persistBackupPreferences(settings: next, secrets: nil)
    }

    func exportBackupKey(to file: URL, replacing: Bool) throws {
        guard let id = settings.backupDeviceKeyID else { throw VersionedBackup.invalid("尚未配置本机恢复密钥") }
        let path = try LocalFileExchange.canonicalPath(file)
        let folder = settings.localBackupFolderPath
        if !folder.isEmpty {
            let root = try LocalFileExchange.canonicalPath(URL(fileURLWithPath: folder))
            guard path != root && !path.hasPrefix(root == "/" ? "/" : root + "/") else {
                throw VersionedBackup.invalid("请将恢复密钥保存到备份目录以外的位置。")
            }
        }
        let key = try BackupDeviceKey.load(id)
        try LocalFileExchange.publish(to: file, replacing: replacing) { try BackupDeviceKey.export(key, to: $0) }
    }

    func exportBackupSnapshot(_ source: URL, to destination: URL, passphrase: String, replacing: Bool) throws {
        guard source.resolvingSymlinksInPath().standardizedFileURL != destination.resolvingSymlinksInPath().standardizedFileURL else {
            throw VersionedBackup.invalid("请选择另一个文件作为导出目标。")
        }
        let outputKey: String?
        if settings.backupEncryptionEnabled {
            outputKey = try BackupService.writeSecret(settings: settings, secrets: secrets)
        } else if BackupService.isEncryptedSnapshot(at: source) {
            outputKey = try BackupService.effectiveSecret(for: Data(contentsOf: source), provided: passphrase)
        } else {
            outputKey = nil
        }
        try LocalFileExchange.publish(to: destination, replacing: replacing) { target in
            try BackupService.exportPortable(source, to: target, directories: blobSearchDirectories(for: source),
                                             readSecret: passphrase, writeSecret: outputKey)
        }
    }
}
