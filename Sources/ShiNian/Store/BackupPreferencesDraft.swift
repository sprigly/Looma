import Foundation

struct BackupPreferencesDraft {
    private let initialSettings: AppSettings
    private let initialSecrets: LocalSecretsVault
    var settings: AppSettings
    var secrets: LocalSecretsVault
    var directoryToCreate: URL?

    init(settings: AppSettings = .init(), secrets: LocalSecretsVault = .init()) {
        initialSettings = settings
        initialSecrets = secrets
        self.settings = settings
        self.secrets = secrets
    }

    var pendingDirectory: URL? {
        guard settings.backupProvider == .localFolder,
              directoryToCreate?.path == settings.localBackupFolderPath else { return nil }
        return directoryToCreate
    }

    // Background backups can update the store while the sheet is open.
    // Merge only fields the user changed during this editing session.
    func merging(settings liveSettings: AppSettings, secrets liveSecrets: LocalSecretsVault)
        -> (settings: AppSettings, secrets: LocalSecretsVault) {
        var mergedSettings = liveSettings
        var mergedSecrets = liveSecrets
        func apply<T: Equatable>(_ field: WritableKeyPath<AppSettings, T>) {
            if settings[keyPath: field] != initialSettings[keyPath: field] {
                mergedSettings[keyPath: field] = settings[keyPath: field]
            }
        }

        apply(\.backupProvider)
        apply(\.localBackupFolderPath)
        apply(\.backupEnabled)
        apply(\.backupFrequencyHours)
        apply(\.backupRetentionCount)
        apply(\.backupOnQuitEnabled)
        apply(\.backupGlobalShortcut)
        apply(\.backupEndpoint)
        apply(\.backupBucket)
        apply(\.backupPathPrefix)
        apply(\.r2AccountId)
        apply(\.webdavUsername)
        apply(\.s3Region)
        apply(\.s3UsePathStyle)

        for field: WritableKeyPath<LocalSecretsVault, String> in [\.backupAccessKeyId, \.backupSecretKey, \.webdavPassword] {
            if secrets[keyPath: field] != initialSecrets[keyPath: field] {
                mergedSecrets[keyPath: field] = secrets[keyPath: field]
            }
        }
        return (mergedSettings, mergedSecrets)
    }
}
