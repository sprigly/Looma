import Combine
import Foundation
import SwiftUI

/// Thread-safe monotonic generation tracker ensuring stale queued async writes
/// can NEVER overwrite a newer immediate/sync write on `ioQueue`.
final class WriteGenerationTracker: @unchecked Sendable {
    private let lock = NSLock()
    private var workspaceGen: UInt64 = 0
    private var documentsGen: UInt64 = 0
    private var sessionsGen: UInt64 = 0
    private var secretsGen: UInt64 = 0

    func nextWorkspaceGen() -> UInt64 {
        lock.lock(); defer { lock.unlock() }
        workspaceGen &+= 1
        return workspaceGen
    }

    func isLatestWorkspaceGen(_ gen: UInt64) -> Bool {
        lock.lock(); defer { lock.unlock() }
        return workspaceGen == gen
    }

    func nextDocumentsGen() -> UInt64 {
        lock.lock(); defer { lock.unlock() }
        documentsGen &+= 1
        return documentsGen
    }

    func isLatestDocumentsGen(_ gen: UInt64) -> Bool {
        lock.lock(); defer { lock.unlock() }
        return documentsGen == gen
    }

    func nextSessionsGen() -> UInt64 {
        lock.lock(); defer { lock.unlock() }
        sessionsGen &+= 1
        return sessionsGen
    }

    func isLatestSessionsGen(_ gen: UInt64) -> Bool {
        lock.lock(); defer { lock.unlock() }
        return sessionsGen == gen
    }

    func nextSecretsGen() -> UInt64 {
        lock.lock(); defer { lock.unlock() }
        secretsGen &+= 1
        return secretsGen
    }

    func isLatestSecretsGen(_ gen: UInt64) -> Bool {
        lock.lock(); defer { lock.unlock() }
        return secretsGen == gen
    }
}

@MainActor
final class AppStore: ObservableObject {
    static let shared = AppStore()

    @Published var ideas: [Idea] = []
    @Published var projects: [Project] = []
    @Published var tasks: [TaskCard] = []
    @Published var documents: [MarkdownDocument] = []
    @Published var settings: AppSettings = AppSettings()
    @Published var secrets: LocalSecretsVault = LocalSecretsVault()
    @Published var fetchedAIModels: [String] = []

    // Storage Health & Backup State
    @Published var storageLoadError: String? = nil
    @Published var isStorageWriteLocked: Bool = false
    @Published var isBackupRunning: Bool = false

    // Navigation & UI State
    @Published var selectedDestination: SidebarDestination = .dashboard
    @Published var selectedSettingsTab: String = "general"
    @Published var selectedTaskId: UUID? = nil
    @Published var selectedDocumentId: UUID? = nil
    @Published var selectedIdeaId: UUID? = nil
    @Published var waitingPromptTaskId: UUID? = nil // 设为等待且无跟进日期时触发快捷提示

    // Floating Overlays
    @Published var isSpotlightOpen: Bool = false
    @Published var spotlightInitialAIMode: Bool = false
    @Published var isQuickSwitcherOpen: Bool = false
    @Published var isSidebarCollapsed: Bool = false
    @Published var splashPreviewTick: Int = 0

    // Atomic Undo Stack (3-Way Entity-Level Safe Rollback)
    @Published var activeToast: UndoToastState? = nil
    private struct TransactionRecord {
        let id: UUID
        let before: AppSnapshot
        var after: AppSnapshot?
        let createdEpoch: UInt64
        var committedEpoch: UInt64?
    }
    private var undoRecords: [UUID: TransactionRecord] = [:]
    private var lastTransactionId: UUID? = nil
    private var mutationEpoch: UInt64 = 0
    private var toastDismissTask: Task<Void, Never>? = nil

    @Published var dataDirectoryPath: String = ""

    var extensionsDirectoryURL: URL {
        dataDirectoryURL.appendingPathComponent("extensions", isDirectory: true)
    }

    var assetsDirectoryURL: URL {
        dataDirectoryURL.appendingPathComponent("assets", isDirectory: true)
    }

    var mediaSaveRootURL: URL {
        let custom = settings.mediaSaveDirectoryPath.trimmingCharacters(in: .whitespacesAndNewlines)
        if !custom.isEmpty {
            return URL(fileURLWithPath: custom, isDirectory: true)
        }
        return assetsDirectoryURL
    }

    var screenshotsDirectoryURL: URL {
        mediaSaveRootURL.appendingPathComponent("screenshots", isDirectory: true)
    }

    var recordingsDirectoryURL: URL {
        mediaSaveRootURL.appendingPathComponent("recordings", isDirectory: true)
    }

    var abbreviatedMediaSaveDisplay: String {
        let path = mediaSaveRootURL.path
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        return path.hasPrefix(home) ? ("~" + path.dropFirst(home.count)) : path
    }

    @discardableResult
    func syncGlobalHotkeys() -> (aiOK: Bool, captureOK: Bool, failedLabels: [String]) {
        let extMgr = ExtensionManager.shared
        var externalBindings: [(key: String, label: String, handler: () -> Void)] = []
        for ext in extMgr.externalExtensions where extMgr.isEnabled(ext, in: self) {
            for cmd in ext.manifest.commands {
                let key = "\(ext.id)::\(cmd.id)"
                guard settings.externalExtensionShortcuts[key] != nil else { continue }
                externalBindings.append((
                    key: key,
                    label: "\(ext.manifest.name) · \(cmd.title)",
                    handler: { [weak self] in
                        guard let self else { return }
                        Task { @MainActor in
                            _ = await ExtensionManager.shared.runCommand(extensionItem: ext, command: cmd, in: self)
                        }
                    }
                ))
            }
        }
        return GlobalHotkeyManager.shared.registerAll(from: settings, externalCommands: externalBindings)
    }

    private(set) var dataDirectoryURL: URL
    private var workspaceURL: URL
    private var legacyDatabaseURL: URL
    private var documentsDirURL: URL
    private var aiSessionsDirURL: URL
    private var secretsURL: URL
    private let ioQueue = DispatchQueue(label: "com.looma.persistence", qos: .utility)
    private let writeTracker = WriteGenerationTracker()
    private var backupSchedulerTask: Task<Void, Never>? = nil

    // Incremental per-shard dirty tracking & debounce tasks (O(1) saves!)
    private var workspaceSaveTask: Task<Void, Never>? = nil
    private var docSaveTask: Task<Void, Never>? = nil
    private var sessionSaveTask: Task<Void, Never>? = nil
    private var dirtyDocumentIds: Set<UUID> = []
    private var removedDocumentIds: Set<UUID> = []
    private var dirtySessionIds: Set<UUID> = []
    private var removedSessionIds: Set<UUID> = []
    private var draftsDirty: Bool = false

    private enum DiskLoadOutcome {
        case loaded
        case emptyDirectory
        case corrupted(String)
    }

    private static let customDataDirDefaultsKey = "com.looma.customDataDirectoryPath"

    static var defaultDataDirectoryURL: URL {
        let fm = FileManager.default
        if let docs = fm.urls(for: .documentDirectory, in: .userDomainMask).first {
            return docs.appendingPathComponent("Looma", isDirectory: true)
        }
        let appSupport = fm.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
        return appSupport.appendingPathComponent("Looma", isDirectory: true)
    }

    var isUsingDefaultDataDirectory: Bool {
        dataDirectoryURL.standardizedFileURL == Self.defaultDataDirectoryURL.standardizedFileURL
    }

    var storageBreakdownSummary: String {
        if isStorageWriteLocked {
            return "只读保护模式 · 原始数据文件已保留，等待恢复"
        }
        let fm = FileManager.default
        let coreBytes = (try? fm.attributesOfItem(atPath: workspaceURL.path)[.size] as? Int64) ?? 0
        let coreSizeStr = ByteCountFormatter.string(fromByteCount: coreBytes, countStyle: .file)
        let docCount = documents.count
        let sessionCount = settings.savedAISessions.count
        return "分片存储 · 核心索引 \(coreSizeStr) · \(docCount) 篇独立 .md 文档 · \(sessionCount) 个 AI 会话分片"
    }

    init(useSeedIfEmpty: Bool = false, customStorageURL: URL? = nil) {
        if let customStorageURL {
            let dir = customStorageURL.deletingLastPathComponent()
            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            self.dataDirectoryURL = dir
            self.workspaceURL = dir.appendingPathComponent("workspace.json")
            self.legacyDatabaseURL = customStorageURL
            self.documentsDirURL = dir.appendingPathComponent("documents", isDirectory: true)
            self.aiSessionsDirURL = dir.appendingPathComponent("ai_sessions", isDirectory: true)
            self.secretsURL = dir.appendingPathComponent(".secrets_temp.json")
            self.dataDirectoryPath = dir.path
        } else {
            let fm = FileManager.default
            let resolvedDir: URL
            if let savedPath = UserDefaults.standard.string(forKey: Self.customDataDirDefaultsKey),
               !savedPath.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                resolvedDir = URL(fileURLWithPath: savedPath, isDirectory: true)
            } else {
                resolvedDir = Self.defaultDataDirectoryURL
            }

            var activeDir = resolvedDir
            if (try? fm.createDirectory(at: activeDir, withIntermediateDirectories: true)) == nil {
                let appSupport = fm.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
                activeDir = appSupport.appendingPathComponent("Looma", isDirectory: true)
                try? fm.createDirectory(at: activeDir, withIntermediateDirectories: true)
            }

            // Seamless non-destructive migration from legacy ~/Library/Application Support/Looma -> ~/Documents/Looma
            // ONLY runs if `activeDir` is completely empty so existing files in target can NEVER be overwritten.
            let appSupport = fm.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
            let legacyLoomaDir = appSupport.appendingPathComponent("Looma", isDirectory: true)
            let legacyShiNianDir = appSupport.appendingPathComponent("ShiNian", isDirectory: true)

            if Self.directoryIsEffectivelyEmpty(activeDir) {
                let legacyHasData = fm.fileExists(atPath: legacyLoomaDir.appendingPathComponent("workspace.json").path)
                    || fm.fileExists(atPath: legacyLoomaDir.appendingPathComponent("database.json").path)
                if activeDir.standardizedFileURL != legacyLoomaDir.standardizedFileURL && legacyHasData {
                    if Self.copyAndVerifyFolderContents(from: legacyLoomaDir, to: activeDir) {
                        Self.safelyRemoveOldLoomaFolder(legacyLoomaDir)
                    }
                } else if fm.fileExists(atPath: legacyShiNianDir.appendingPathComponent("database.json").path) {
                    try? fm.copyItem(
                        at: legacyShiNianDir.appendingPathComponent("database.json"),
                        to: activeDir.appendingPathComponent("database.json")
                    )
                }
            }

            self.dataDirectoryURL = activeDir
            self.workspaceURL = activeDir.appendingPathComponent("workspace.json")
            self.legacyDatabaseURL = activeDir.appendingPathComponent("database.json")
            self.documentsDirURL = activeDir.appendingPathComponent("documents", isDirectory: true)
            self.aiSessionsDirURL = activeDir.appendingPathComponent("ai_sessions", isDirectory: true)
            self.secretsURL = activeDir.appendingPathComponent(".secrets.json")
            self.dataDirectoryPath = activeDir.path
        }

        loadSecretsFromDisk()
        switch loadFromDisk() {
        case .loaded:
            storageLoadError = nil
            isStorageWriteLocked = false
        case .emptyDirectory:
            storageLoadError = nil
            isStorageWriteLocked = false
            if useSeedIfEmpty {
                seedDemoData()
            }
            writeAllShardsSync(to: dataDirectoryURL)
        case .corrupted(let reason):
            // CRITICAL SAFETY GUARD: NEVER overwrite existing corrupted/unreadable files with empty data!
            storageLoadError = reason
            isStorageWriteLocked = true
        }
    }

    func reloadFromDisk() {
        loadSecretsFromDisk()
        switch loadFromDisk() {
        case .loaded:
            storageLoadError = nil
            isStorageWriteLocked = false
            showToast(message: "已重新加载本地工作区", accent: .success, canUndo: false)
        case .emptyDirectory:
            storageLoadError = nil
            isStorageWriteLocked = false
            writeAllShardsSync(to: dataDirectoryURL)
            showToast(message: "已初始化空白工作区", accent: .neutral, canUndo: false)
        case .corrupted(let reason):
            storageLoadError = reason
            isStorageWriteLocked = true
            showToast(message: "工作区仍无法读取，保持只读保护", detail: reason, accent: .warning, canUndo: false)
        }
    }

    // MARK: - Local Data Folder Selection & Safe Verified Migration

    @discardableResult
    func migrateDataDirectory(to selectedURL: URL) -> Bool {
        guard !isStorageWriteLocked else {
            showToast(message: "当前处于只读保护模式，无法迁移目录", detail: storageLoadError, accent: .warning)
            return false
        }

        let fm = FileManager.default
        let normalizedSelected = selectedURL.standardizedFileURL
        let targetDir: URL
        if normalizedSelected.lastPathComponent.caseInsensitiveCompare("Looma") == .orderedSame {
            targetDir = normalizedSelected
        } else {
            targetDir = normalizedSelected.appendingPathComponent("Looma", isDirectory: true)
        }

        let oldDir = dataDirectoryURL.standardizedFileURL
        let newDir = targetDir.standardizedFileURL

        if oldDir == newDir {
            showToast(message: "当前已经在使用该目录", detail: newDir.path, accent: .neutral)
            return false
        }

        if newDir.path.hasPrefix(oldDir.path + "/") || oldDir.path.hasPrefix(newDir.path + "/") {
            showToast(message: "无法迁移至当前目录的子目录或父目录", detail: "请选择一个独立的文件夹路径", accent: .warning)
            return false
        }

        // CRITICAL SAFETY GUARD: NEVER delete or overwrite an existing non-empty destination folder!
        let targetExistedBefore = fm.fileExists(atPath: newDir.path)
        if targetExistedBefore && !Self.directoryIsEffectivelyEmpty(newDir) {
            showToast(
                message: "目标目录已存在文件或工作区，已取消迁移",
                detail: "为防止覆盖目标目录中的已有文档，请选择一个空白文件夹：\(newDir.path)",
                accent: .warning
            )
            return false
        }

        // 1. Flush ALL shards + secrets synchronously through serialized ioQueue first
        writeAllShardsSync(to: oldDir)
        saveSecretsToDiskSync()

        // 2. Create destination folder & recursively copy + verify EVERY shard file (non-destructively)
        do {
            try fm.createDirectory(at: newDir, withIntermediateDirectories: true)
        } catch {
            showToast(message: "无法创建目标文件夹", detail: error.localizedDescription, accent: .warning)
            return false
        }

        guard Self.copyAndVerifyFolderContents(from: oldDir, to: newDir),
              verifyShardedDirectory(
                at: newDir,
                expectedIdeasCount: ideas.count,
                expectedProjectsCount: projects.count,
                expectedTasksCount: tasks.count,
                expectedDocs: documents,
                expectedSessions: settings.savedAISessions,
                expectedDrafts: settings.tempAIDrafts
              ) else {
            // Roll back freshly created staging folder only if we created it empty
            if !targetExistedBefore {
                Self.safelyRemoveOldLoomaFolder(newDir)
            }
            showToast(message: "迁移校验未通过，已保留原目录数据", detail: "请检查目标文件夹写入权限", accent: .warning)
            return false
        }

        // 3. Switch active sharded paths & persist pointer in UserDefaults
        let wasTempCustomSecrets = secretsURL.lastPathComponent == ".secrets_temp.json"
        dataDirectoryURL = newDir
        workspaceURL = newDir.appendingPathComponent("workspace.json")
        legacyDatabaseURL = newDir.appendingPathComponent("database.json")
        documentsDirURL = newDir.appendingPathComponent("documents", isDirectory: true)
        aiSessionsDirURL = newDir.appendingPathComponent("ai_sessions", isDirectory: true)
        secretsURL = newDir.appendingPathComponent(wasTempCustomSecrets ? ".secrets_temp.json" : ".secrets.json")
        dataDirectoryPath = newDir.path

        if !wasTempCustomSecrets {
            if newDir == Self.defaultDataDirectoryURL.standardizedFileURL {
                UserDefaults.standard.removeObject(forKey: Self.customDataDirDefaultsKey)
            } else {
                UserDefaults.standard.set(newDir.path, forKey: Self.customDataDirDefaultsKey)
            }
        }

        // 4. Safely remove old dedicated folder only after 100% verified migration
        Self.safelyRemoveOldLoomaFolder(oldDir)

        if self === AppStore.shared {
            ExtensionManager.shared.reloadExternalExtensions(from: extensionsDirectoryURL)
        }

        showToast(
            message: "已迁移分片数据并清理旧文件夹",
            detail: newDir.path,
            accent: .success,
            canUndo: false
        )
        return true
    }

    private func saveSecretsToDiskSync() {
        let vault = secrets
        let url = secretsURL
        let gen = writeTracker.nextSecretsGen()
        let tracker = writeTracker
        ioQueue.sync {
            guard tracker.isLatestSecretsGen(gen) else { return }
            try? Self.writeSecretsAtomically(vault: vault, to: url)
        }
    }

    private nonisolated static func writeSecretsAtomically(vault: LocalSecretsVault, to url: URL) throws {
        let data = try JSONEncoder().encode(vault)
        let fm = FileManager.default
        try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let temp = url.deletingLastPathComponent().appendingPathComponent(".looma-secrets-" + UUID().uuidString)
        guard fm.createFile(atPath: temp.path, contents: nil, attributes: [.posixPermissions: 0o600]) else {
            throw CocoaError(.fileWriteNoPermission)
        }
        defer { try? fm.removeItem(at: temp) }
        let handle = try FileHandle(forWritingTo: temp)
        defer { try? handle.close() }
        try handle.write(contentsOf: data)
        try handle.synchronize()
        guard rename(temp.path, url.path) == 0 else { throw NSError(domain: NSPOSIXErrorDomain, code: Int(errno)) }
    }

    private static func directoryIsEffectivelyEmpty(_ dir: URL) -> Bool {
        let fm = FileManager.default
        var isDir: ObjCBool = false
        guard fm.fileExists(atPath: dir.path, isDirectory: &isDir) else { return true }
        guard isDir.boolValue else { return false }
        guard let items = try? fm.contentsOfDirectory(atPath: dir.path) else { return false }
        let significant = items.filter { $0 != ".DS_Store" }
        return significant.isEmpty
    }

    private static func copyAndVerifyFolderContents(from sourceDir: URL, to destDir: URL) -> Bool {
        let fm = FileManager.default
        guard let items = try? fm.contentsOfDirectory(at: sourceDir, includingPropertiesForKeys: nil, options: []) else {
            return false
        }
        do {
            try fm.createDirectory(at: destDir, withIntermediateDirectories: true)
            for item in items {
                let name = item.lastPathComponent
                if name == ".DS_Store" { continue }
                let destItem = destDir.appendingPathComponent(name)
                // NEVER delete existing files in destination!
                if fm.fileExists(atPath: destItem.path) {
                    return false
                }
                try fm.copyItem(at: item, to: destItem)
                if name == ".secrets.json" || name == ".secrets_temp.json" {
                    try? fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: destItem.path)
                }
            }

            let decoder = JSONDecoder()
            decoder.dateDecodingStrategy = .iso8601

            // Verify sharded v2 workspace.json + every copied document & session shard
            let srcWS = sourceDir.appendingPathComponent("workspace.json")
            let dstWS = destDir.appendingPathComponent("workspace.json")
            if fm.fileExists(atPath: srcWS.path) {
                guard let srcData = try? Data(contentsOf: srcWS),
                      let dstData = try? Data(contentsOf: dstWS),
                      !dstData.isEmpty,
                      srcData == dstData,
                      (try? decoder.decode(ShardedWorkspaceFile.self, from: dstData)) != nil else {
                    return false
                }
            }

            // Verify every file under documents/ and ai_sessions/ matches source byte-for-byte
            for sub in ["documents", "ai_sessions"] {
                let srcSub = sourceDir.appendingPathComponent(sub, isDirectory: true)
                let dstSub = destDir.appendingPathComponent(sub, isDirectory: true)
                if fm.fileExists(atPath: srcSub.path) {
                    guard let subFiles = try? fm.contentsOfDirectory(at: srcSub, includingPropertiesForKeys: nil, options: []) else {
                        return false
                    }
                    for sf in subFiles where sf.lastPathComponent != ".DS_Store" {
                        let df = dstSub.appendingPathComponent(sf.lastPathComponent)
                        guard let sBytes = try? Data(contentsOf: sf),
                              let dBytes = try? Data(contentsOf: df),
                              sBytes == dBytes else {
                            return false
                        }
                    }
                }
            }

            let srcDB = sourceDir.appendingPathComponent("database.json")
            let dstDB = destDir.appendingPathComponent("database.json")
            if fm.fileExists(atPath: srcDB.path) {
                guard let data = try? Data(contentsOf: dstDB), !data.isEmpty,
                      (try? decoder.decode(PersistedDatabase.self, from: data)) != nil else {
                    return false
                }
            }
            return true
        } catch {
            return false
        }
    }

    private static func safelyRemoveOldLoomaFolder(_ folder: URL) {
        let fm = FileManager.default
        let std = folder.standardizedFileURL
        let home = fm.homeDirectoryForCurrentUser.standardizedFileURL
        let protectedPaths: Set<String> = [
            "/",
            home.path,
            home.appendingPathComponent("Documents").path,
            home.appendingPathComponent("Desktop").path,
            home.appendingPathComponent("Downloads").path,
            home.appendingPathComponent("Library").path,
            home.appendingPathComponent("Library/Application Support").path
        ]
        guard !protectedPaths.contains(std.path) else { return }
        try? fm.removeItem(at: std)
    }

    // MARK: - Computed Views

    var activeIdeas: [Idea] {
        ideas
            .filter { !$0.isDeleted }
            .sorted { $0.updatedAt > $1.updatedAt }
    }

    var unconvertedIdeas: [Idea] {
        activeIdeas.filter { !$0.isConverted }
    }

    /// Pinned projects stay stably ordered by pin time (never displaced or re-ordered by update/creation time).
    var pinnedActiveProjects: [Project] {
        projects
            .filter { !$0.isDeleted && !$0.isArchived && $0.isPinned }
            .sorted { ($0.pinnedAt ?? $0.createdAt) < ($1.pinnedAt ?? $1.createdAt) }
    }

    /// Unpinned projects are ordered strictly by newest added first (`createdAt` descending).
    var unpinnedRecentProjects: [Project] {
        projects
            .filter { !$0.isDeleted && !$0.isArchived && !$0.isPinned }
            .sorted { $0.createdAt > $1.createdAt }
    }

    var activeProjects: [Project] {
        pinnedActiveProjects + unpinnedRecentProjects
    }

    /// Ordered list of all project categories (user-configured list + any category referenced on live projects).
    var availableProjectCategories: [String] {
        var ordered: [String] = []
        var seen: Set<String> = []
        for raw in settings.projectCategories {
            let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty && seen.insert(trimmed).inserted {
                ordered.append(trimmed)
            }
        }
        for proj in projects where !proj.isDeleted {
            let trimmed = proj.category.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty && seen.insert(trimmed).inserted {
                ordered.append(trimmed)
            }
        }
        return ordered
    }

    var hasCategorizedActiveProjects: Bool {
        activeProjects.contains { !$0.category.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    }

    /// Groups active projects by category (following configured category order, with uncategorized at the end).
    /// Within each group, pinned projects stay on top followed by newest created projects.
    func groupedActiveProjects(matching query: String = "") -> [(category: String, projects: [Project])] {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let filtered = activeProjects.filter { project in
            guard !q.isEmpty else { return true }
            return project.name.lowercased().contains(q)
                || project.category.lowercased().contains(q)
                || project.summary.lowercased().contains(q)
        }

        var buckets: [String: [Project]] = [:]
        for project in filtered {
            let key = project.category.trimmingCharacters(in: .whitespacesAndNewlines)
            buckets[key, default: []].append(project)
        }

        var result: [(category: String, projects: [Project])] = []
        var emitted: Set<String> = []

        for cat in availableProjectCategories {
            if let list = buckets[cat], !list.isEmpty {
                result.append((category: cat, projects: list))
                emitted.insert(cat)
            }
        }
        for (key, list) in buckets where !key.isEmpty && !emitted.contains(key) && !list.isEmpty {
            result.append((category: key, projects: list))
        }
        if let uncategorized = buckets[""], !uncategorized.isEmpty {
            result.append((category: "", projects: uncategorized))
        }
        return result
    }

    func isSidebarCategoryCollapsed(_ category: String) -> Bool {
        settings.collapsedProjectCategories.contains(category)
    }

    func toggleSidebarCategoryCollapsed(_ category: String) {
        withAnimation(DS.springSnappy) {
            if let idx = settings.collapsedProjectCategories.firstIndex(of: category) {
                settings.collapsedProjectCategories.remove(at: idx)
            } else {
                settings.collapsedProjectCategories.append(category)
            }
        }
        markDirtyAndSave()
    }

    func isSidebarExtraPinned(_ item: SidebarExtraItem) -> Bool {
        settings.sidebarPinnedExtras.contains(item)
    }

    func setSidebarExtraPinned(_ item: SidebarExtraItem, pinned: Bool) {
        withAnimation(DS.springSnappy) {
            if pinned {
                if !settings.sidebarPinnedExtras.contains(item) {
                    settings.sidebarPinnedExtras.append(item)
                }
            } else {
                settings.sidebarPinnedExtras.removeAll { $0 == item }
            }
        }
        markDirtyAndSave()
    }

    var pinnedSidebarExtras: [SidebarExtraItem] {
        SidebarExtraItem.allCases.filter { settings.sidebarPinnedExtras.contains($0) }
    }

    var tuckedSidebarExtras: [SidebarExtraItem] {
        SidebarExtraItem.allCases.filter { !settings.sidebarPinnedExtras.contains($0) }
    }

    func toggleSidebarMoreExpanded() {
        withAnimation(DS.springSnappy) {
            settings.isSidebarMoreExpanded.toggle()
        }
        markDirtyAndSave()
    }

    /// Dashboard shows all pinned projects (never filtered by time) + latest added unpinned projects up to the cap.
    func dashboardProjects(showAll: Bool) -> (visible: [Project], hiddenCount: Int) {
        let pinned = pinnedActiveProjects
        let unpinned = unpinnedRecentProjects
        if showAll {
            return (pinned + unpinned, 0)
        }
        let limit = max(2, settings.dashboardProjectLimit)
        let unpinnedCap = max(1, limit - pinned.count)
        let visibleUnpinned = Array(unpinned.prefix(unpinnedCap))
        let hidden = max(0, unpinned.count - visibleUnpinned.count)
        return (pinned + visibleUnpinned, hidden)
    }

    var archivedProjects: [Project] {
        projects
            .filter { !$0.isDeleted && $0.isArchived }
            .sorted { $0.updatedAt > $1.updatedAt }
    }

    var activeDocuments: [MarkdownDocument] {
        documents
            .filter { !$0.isDeleted }
            .sorted { $0.updatedAt > $1.updatedAt }
    }

    var todayFollowUpTasks: [TaskCard] {
        let activeProjectIds = Set(activeProjects.map(\.id))
        return tasks
            .filter { task in
                !task.isDeleted &&
                task.column != .done &&
                activeProjectIds.contains(task.projectId) &&
                task.isDueOrOverdue
            }
            .sorted {
                ($0.followUpDate ?? .distantFuture) < ($1.followUpDate ?? .distantFuture)
            }
    }

    var upcomingFollowUpTasks: [TaskCard] {
        let activeProjectIds = Set(activeProjects.map(\.id))
        return tasks
            .filter { task in
                !task.isDeleted &&
                task.column != .done &&
                activeProjectIds.contains(task.projectId) &&
                task.followUpDate != nil &&
                !task.isDueOrOverdue
            }
            .sorted {
                ($0.followUpDate ?? .distantFuture) < ($1.followUpDate ?? .distantFuture)
            }
    }

    var trashEntries: [TrashEntry] {
        var entries: [TrashEntry] = []
        let days = settings.trashRetentionDays

        for p in projects where p.isDeleted {
            let count = tasks.filter { $0.projectId == p.id && $0.deletedWithParentProject }.count
            entries.append(TrashEntry(
                id: p.id,
                kind: .project,
                title: p.name,
                subtitle: "包含 \(count) 张随项目删除的任务卡 · 关联文档仍安全保留在文档库",
                deletedAt: p.deletedAt ?? p.updatedAt,
                retentionDays: days
            ))
        }
        for t in tasks where t.isDeleted {
            let parentDeleted = projects.first(where: { $0.id == t.projectId })?.isDeleted ?? false
            // Hide ONLY tasks that were cascade-deleted alongside the deleted parent project;
            // tasks deleted individually beforehand remain independently visible and recoverable.
            if !(parentDeleted && t.deletedWithParentProject) {
                let projectName = project(for: t.projectId)?.name ?? "未知项目"
                entries.append(TrashEntry(
                    id: t.id,
                    kind: .task,
                    title: t.title,
                    subtitle: "所属项目：\(projectName) · \(t.timeline.count) 条时间线记录",
                    deletedAt: t.deletedAt ?? t.updatedAt,
                    retentionDays: days
                ))
            }
        }
        for i in ideas where i.isDeleted {
            entries.append(TrashEntry(
                id: i.id,
                kind: .idea,
                title: i.content,
                subtitle: i.tags.isEmpty ? "随手想法" : i.tags.map { "#\($0)" }.joined(separator: " "),
                deletedAt: i.deletedAt ?? i.updatedAt,
                retentionDays: days
            ))
        }
        for d in documents where d.isDeleted {
            entries.append(TrashEntry(
                id: d.id,
                kind: .document,
                title: d.title,
                subtitle: d.excerpt,
                deletedAt: d.deletedAt ?? d.updatedAt,
                retentionDays: days
            ))
        }

        return entries.sorted { $0.deletedAt > $1.deletedAt }
    }

    // MARK: - Lookups

    func project(for id: UUID) -> Project? {
        projects.first(where: { $0.id == id })
    }

    func task(for id: UUID) -> TaskCard? {
        tasks.first(where: { $0.id == id })
    }

    func document(for id: UUID) -> MarkdownDocument? {
        documents.first(where: { $0.id == id && !$0.isDeleted })
    }

    func tasks(for projectId: UUID, column: TaskColumnKind? = nil) -> [TaskCard] {
        tasks
            .filter { !$0.isDeleted && $0.projectId == projectId && (column == nil || $0.column == column) }
            .sorted { $0.updatedAt > $1.updatedAt }
    }

    func taskStats(for projectId: UUID) -> (done: Int, total: Int) {
        var done = 0
        var total = 0
        for t in tasks where !t.isDeleted && t.projectId == projectId {
            total += 1
            if t.column == .done { done += 1 }
        }
        return (done, total)
    }

    /// Single-pass O(T) task progress aggregation across ALL projects (replaces O(P * T log T) loops
    /// in QuickSwitcher / Dashboard so 500 projects / 25,000 tasks completes in ~1-2ms instead of ~400ms).
    func allProjectTaskStats() -> [UUID: (done: Int, total: Int)] {
        var stats: [UUID: (done: Int, total: Int)] = [:]
        stats.reserveCapacity(projects.count)
        for t in tasks where !t.isDeleted {
            var entry = stats[t.projectId] ?? (0, 0)
            entry.total += 1
            if t.column == .done { entry.done += 1 }
            stats[t.projectId] = entry
        }
        return stats
    }

    func documents(for project: Project) -> [MarkdownDocument] {
        project.linkedDocumentIds.compactMap { document(for: $0) }
    }

    func documents(for idea: Idea) -> [MarkdownDocument] {
        idea.linkedDocumentIds.compactMap { document(for: $0) }
    }

    func linkedEntities(for documentId: UUID) -> [(title: String, isProject: Bool, id: UUID)] {
        var result: [(String, Bool, UUID)] = []
        var seenProjectIds: Set<UUID> = []
        if let ownerProjectId = documents.first(where: { $0.id == documentId })?.autoProjectId,
           let owner = projects.first(where: { $0.id == ownerProjectId && !$0.isDeleted }) {
            result.append((owner.name, true, owner.id))
            seenProjectIds.insert(owner.id)
        }
        for p in projects where !p.isDeleted && !seenProjectIds.contains(p.id) && p.linkedDocumentIds.contains(documentId) {
            result.append((p.name, true, p.id))
        }
        for i in ideas where !i.isDeleted && i.linkedDocumentIds.contains(documentId) {
            let short = String(i.content.prefix(16))
            result.append((short, false, i.id))
        }
        return result
    }

    // MARK: - Snapshot & 3-Way Entity-Level Atomic Undo

    func captureSnapshot() -> AppSnapshot {
        AppSnapshot(ideas: ideas, projects: projects, tasks: tasks, documents: documents, settings: settings)
    }

    @discardableResult
    func beginTransaction(before: AppSnapshot? = nil) -> UUID {
        let txId = UUID()
        undoRecords[txId] = TransactionRecord(
            id: txId,
            before: before ?? captureSnapshot(),
            after: nil,
            createdEpoch: mutationEpoch,
            committedEpoch: nil
        )
        lastTransactionId = txId
        return txId
    }

    func commitTransaction(_ txId: UUID) {
        guard var rec = undoRecords[txId] else { return }
        mutationEpoch &+= 1
        rec.after = captureSnapshot()
        rec.committedEpoch = mutationEpoch
        undoRecords[txId] = rec
    }

    func canRollbackTransaction(_ txId: UUID) -> Bool {
        undoRecords[txId] != nil
    }

    private func normalizedSettingsForDiff(_ s: AppSettings) -> AppSettings {
        var copy = s
        copy.savedAISessions = []
        copy.tempAIDrafts = []
        copy.hasPendingChanges = false
        return copy
    }

    private func projectSemanticallyEqual(_ lhs: Project, _ rhs: Project) -> Bool {
        var a = lhs
        var b = rhs
        a.updatedAt = .distantPast
        b.updatedAt = .distantPast
        return a == b
    }

    /// Reverts ONLY the entities actually added/removed/modified by `[before -> after]` while leaving
    /// all subsequent independent edits in `current` completely untouched.
    private func revertEntityList<T: Identifiable & Equatable>(
        current: [T],
        before: [T],
        after: [T],
        isSemanticallyEqual: (T, T) -> Bool = { $0 == $1 }
    ) -> (result: [T], reverted: Int, conflicted: Int) where T.ID == UUID {
        let beforeMap = Dictionary(uniqueKeysWithValues: before.map { ($0.id, $0) })
        let afterMap = Dictionary(uniqueKeysWithValues: after.map { ($0.id, $0) })
        var result = current
        var reverted = 0
        var conflicted = 0

        let allTxIds = Set(beforeMap.keys).union(afterMap.keys)

        for id in allTxIds {
            let b = beforeMap[id]
            let a = afterMap[id]

            switch (b, a) {
            case (nil, let added?):
                // Created by tx -> remove only if still identical to `added`
                if let curIdx = result.firstIndex(where: { $0.id == id }) {
                    if isSemanticallyEqual(result[curIdx], added) {
                        result.remove(at: curIdx)
                        reverted += 1
                    } else {
                        conflicted += 1
                    }
                }

            case (let removed?, nil):
                // Physically removed by tx -> re-insert only if still absent
                if result.contains(where: { $0.id == id }) {
                    conflicted += 1
                } else {
                    result.append(removed)
                    reverted += 1
                }

            case (let oldVal?, let newVal?):
                // Untouched by tx -> NEVER touch current!
                if isSemanticallyEqual(oldVal, newVal) {
                    continue
                }
                // Modified by tx -> revert only if current still matches `newVal`
                if let curIdx = result.firstIndex(where: { $0.id == id }) {
                    if isSemanticallyEqual(result[curIdx], newVal) {
                        result[curIdx] = oldVal
                        reverted += 1
                    } else {
                        conflicted += 1
                    }
                } else {
                    conflicted += 1
                }

            case (nil, nil):
                break
            }
        }

        return (result, reverted, conflicted)
    }

    @discardableResult
    func rollbackTransaction(_ txId: UUID? = nil) -> TransactionRollbackStatus {
        let targetId = txId ?? lastTransactionId
        guard let targetId, let record = undoRecords[targetId] else { return .notFound }

        if let after = record.after {
            let ideaMerge = revertEntityList(current: ideas, before: record.before.ideas, after: after.ideas)
            let projMerge = revertEntityList(
                current: projects,
                before: record.before.projects,
                after: after.projects,
                isSemanticallyEqual: projectSemanticallyEqual
            )
            let taskMerge = revertEntityList(current: tasks, before: record.before.tasks, after: after.tasks)
            let docMerge = revertEntityList(current: documents, before: record.before.documents, after: after.documents)

            var settingsReverted = 0
            var settingsConflicted = 0
            var nextSettings = settings
            if let oldS = record.before.settings, let afterS = after.settings {
                let normOld = normalizedSettingsForDiff(oldS)
                let normAfter = normalizedSettingsForDiff(afterS)
                if normOld != normAfter {
                    let normCurrent = normalizedSettingsForDiff(settings)
                    if normCurrent == normAfter {
                        var restored = oldS
                        restored.savedAISessions = settings.savedAISessions
                        restored.tempAIDrafts = settings.tempAIDrafts
                        nextSettings = restored
                        settingsReverted = 1
                    } else {
                        settingsConflicted = 1
                    }
                }
            }

            let totalReverted = ideaMerge.reverted + projMerge.reverted + taskMerge.reverted + docMerge.reverted + settingsReverted
            let totalConflicted = ideaMerge.conflicted + projMerge.conflicted + taskMerge.conflicted + docMerge.conflicted + settingsConflicted

            // A task edit and the column it needs must be restored together.
            if !taskMerge.result.allSatisfy({ nextSettings.hasTaskColumn($0.column) }) {
                showToast(message: "无法撤销：任务原先所在的看板列已删除", accent: .warning)
                return .blockedByConflict
            }
            if totalReverted == 0 && totalConflicted > 0 {
                showToast(
                    message: "无法撤销：目标内容之后已被手动修改",
                    detail: "为保护你的后续独立编辑，已保留当前最新内容",
                    accent: .warning,
                    canUndo: false
                )
                return .blockedByConflict
            }

            withAnimation(DS.springFluid) {
                ideas = ideaMerge.result
                projects = projMerge.result
                tasks = taskMerge.result
                documents = docMerge.result
                settings = nextSettings
                if let selId = selectedDocumentId, !activeDocuments.contains(where: { $0.id == selId }) {
                    selectedDocumentId = activeDocuments.first?.id
                }
            }

            mutationEpoch &+= 1
            undoRecords.removeValue(forKey: targetId)
            if lastTransactionId == targetId {
                lastTransactionId = nil
            }
            writeAllShardsSync(to: dataDirectoryURL)
            syncFollowUpNotifications()

            if totalConflicted > 0 {
                showToast(
                    message: "已撤销 \(totalReverted) 项，保留 \(totalConflicted) 项后续编辑",
                    detail: "此事务之后的独立修改均未受影响",
                    accent: .warning,
                    canUndo: false
                )
                return .partialConflict(revertedCount: totalReverted, conflictedCount: totalConflicted)
            } else {
                showToast(
                    message: "已精准回滚本次变更",
                    detail: "此操作之后的独立编辑均完好保留",
                    accent: .neutral,
                    canUndo: false
                )
                return .reverted
            }
        }

        // Legacy fallback for an uncommitted transaction: ONLY allow full restore if no subsequent edits occurred!
        guard targetId == lastTransactionId && mutationEpoch == record.createdEpoch else {
            showToast(
                message: "无法撤销：该操作之后已产生新的独立编辑",
                detail: "为防止覆盖后续更改，已取消整库回滚",
                accent: .warning,
                canUndo: false
            )
            return .blockedByConflict
        }

        withAnimation(DS.springFluid) {
            ideas = record.before.ideas
            projects = record.before.projects
            tasks = record.before.tasks
            documents = record.before.documents
            if var oldSettings = record.before.settings {
                oldSettings.savedAISessions = settings.savedAISessions
                oldSettings.tempAIDrafts = settings.tempAIDrafts
                settings = oldSettings
            }
        }
        mutationEpoch &+= 1
        undoRecords.removeValue(forKey: targetId)
        if lastTransactionId == targetId {
            lastTransactionId = nil
        }
        writeAllShardsSync(to: dataDirectoryURL)
        syncFollowUpNotifications()
        showToast(message: "已原子回滚本次变更", detail: "数据与配置已恢复到变更前状态", accent: .neutral, canUndo: false)
        return .reverted
    }

    /// When true (during AI batch action execution), suppresses per-action main-window toasts
    /// so `AIEngine` delivers a single consolidated completion notice with zero duplication.
    var suppressStoreToasts: Bool = false

    /// Debounced observer driving automatic rule-based project document sync (see `AppStore+ProjectDocs.swift`).
    var projectDocSyncCancellable: AnyCancellable? = nil

    func showToast(
        message: String,
        detail: String? = nil,
        accent: UndoToastState.ToastAccent = .neutral,
        canUndo: Bool = false
    ) {
        guard !suppressStoreToasts else { return }
        toastDismissTask?.cancel()
        withAnimation(DS.springGentle) {
            activeToast = UndoToastState(message: message, detail: detail, accent: accent, canUndo: canUndo)
        }
        let duration: UInt64 = canUndo ? 6_500_000_000 : 3_200_000_000
        toastDismissTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: duration)
            guard !Task.isCancelled else { return }
            await MainActor.run {
                withAnimation(DS.springSnappy) {
                    self?.activeToast = nil
                }
            }
        }
    }

    func dismissToast() {
        toastDismissTask?.cancel()
        withAnimation(DS.springSnappy) {
            activeToast = nil
        }
    }

    // MARK: - Idea Actions

    @discardableResult
    func addQuickIdea(_ text: String, tags: [String] = [], recordUndo: Bool = true) -> Idea? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let idea = Idea(content: trimmed, tags: tags)
        withAnimation(DS.springFluid) {
            ideas.insert(idea, at: 0)
        }
        mutationEpoch &+= 1
        markDirtyAndSave()
        if recordUndo {
            showToast(message: "已零延迟保存想法", detail: trimmed, accent: .success, canUndo: false)
        }
        if self === AppStore.shared {
            ExtensionManager.shared.dispatchHook(
                .ideaCreated,
                payload: ["id": idea.id.uuidString, "content": idea.content, "tags": idea.tags],
                in: self
            )
        }
        return idea
    }

    func updateIdea(_ idea: Idea) {
        guard let idx = ideas.firstIndex(where: { $0.id == idea.id }) else { return }
        var updated = idea
        updated.updatedAt = Date()
        ideas[idx] = updated
        mutationEpoch &+= 1
        markDirtyAndSave()
    }

    func updateIdea(
        _ ideaId: UUID,
        content: String? = nil,
        notes: String? = nil,
        tags: [String]? = nil,
        links: [String]? = nil
    ) {
        guard let idx = ideas.firstIndex(where: { $0.id == ideaId }) else { return }
        if let content {
            let trimmed = content.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty { ideas[idx].content = trimmed }
        }
        if let notes { ideas[idx].notes = notes }
        if let tags { ideas[idx].tags = tags }
        if let links { ideas[idx].links = links }
        ideas[idx].updatedAt = Date()
        mutationEpoch &+= 1
        markDirtyAndSave()
    }

    @discardableResult
    func convertIdeaToProject(_ ideaId: UUID, firstStepTitle: String? = nil, recordUndo: Bool = true) -> Project? {
        guard let idx = ideas.firstIndex(where: { $0.id == ideaId && !$0.isDeleted }) else { return nil }
        let txId = recordUndo ? beginTransaction() : nil
        let idea = ideas[idx]

        let projectName = idea.content.count > 26
            ? String(idea.content.prefix(26)) + "…"
            : idea.content

        let palette = ProjectColor.allCases
        let nextColor = palette[projects.count % palette.count]

        let newProject = Project(
            name: projectName,
            summary: idea.notes.isEmpty ? idea.content : idea.notes,
            resumeNote: "刚刚从想法启动项目，先拆出第一步并开始推进。",
            color: nextColor,
            icon: "sparkles.rectangle.stack",
            isPinned: false,
            originIdeaId: idea.id,
            linkedDocumentIds: idea.linkedDocumentIds
        )

        withAnimation(DS.springFluid) {
            projects.insert(newProject, at: 0)
            ideas[idx].convertedProjectId = newProject.id
            ideas[idx].updatedAt = Date()

            let firstTitle = (firstStepTitle?.trimmingCharacters(in: .whitespacesAndNewlines)).flatMap { $0.isEmpty ? nil : $0 } ?? "明确第一步落地动作"
            let starterTask = TaskCard(
                projectId: newProject.id,
                title: firstTitle,
                column: settings.defaultTaskColumn,
                timeline: [
                    TimelineEntry(kind: .created, content: "由想法「\(projectName)」启动创建")
                ]
            )
            tasks.insert(starterTask, at: 0)
            selectedDestination = .project(newProject.id)
        }

        if let txId { commitTransaction(txId) } else { mutationEpoch &+= 1 }
        markDirtyAndSave()
        if recordUndo {
            showToast(message: "已将想法启动为项目", detail: "保留了原有记录与 \(idea.linkedDocumentIds.count) 篇关联文档", accent: .success, canUndo: true)
        }
        return newProject
    }

    func softDeleteIdea(_ ideaId: UUID, recordUndo: Bool = true) {
        guard let idx = ideas.firstIndex(where: { $0.id == ideaId }) else { return }
        let txId = recordUndo ? beginTransaction() : nil
        let title = ideas[idx].content
        withAnimation(DS.springFluid) {
            ideas[idx].isDeleted = true
            ideas[idx].deletedAt = Date()
            if selectedIdeaId == ideaId { selectedIdeaId = nil }
        }
        if let txId { commitTransaction(txId) } else { mutationEpoch &+= 1 }
        markDirtyAndSave()
        if recordUndo {
            showToast(message: "已移入「最近删除」", detail: title, accent: .neutral, canUndo: true)
        }
    }

    // MARK: - Project Actions

    @discardableResult
    func createProject(
        name: String,
        resumeNote: String = "",
        category: String = "",
        color: ProjectColor = .indigo,
        icon: String = "folder.fill",
        recordUndo: Bool = true
    ) -> Project {
        let txId = recordUndo ? beginTransaction() : nil
        let cleanCategory = category.trimmingCharacters(in: .whitespacesAndNewlines)
        if !cleanCategory.isEmpty && !settings.projectCategories.contains(cleanCategory) {
            settings.projectCategories.append(cleanCategory)
        }
        let project = Project(
            name: name.trimmingCharacters(in: .whitespacesAndNewlines),
            resumeNote: resumeNote,
            category: cleanCategory,
            color: color,
            icon: icon
        )
        withAnimation(DS.springFluid) {
            projects.insert(project, at: 0)
            if !cleanCategory.isEmpty {
                settings.collapsedProjectCategories.removeAll { $0 == cleanCategory }
            }
            selectedDestination = .project(project.id)
        }
        if let txId { commitTransaction(txId) } else { mutationEpoch &+= 1 }
        markDirtyAndSave()
        if recordUndo {
            showToast(message: "已创建项目「\(project.name)」", accent: .success, canUndo: true)
        }
        if self === AppStore.shared {
            ExtensionManager.shared.dispatchHook(
                .projectCreated,
                payload: ["id": project.id.uuidString, "name": project.name, "category": project.category],
                in: self
            )
        }
        return project
    }

    func togglePinProject(_ projectId: UUID) {
        guard let idx = projects.firstIndex(where: { $0.id == projectId }) else { return }
        withAnimation(DS.springSnappy) {
            projects[idx].isPinned.toggle()
            projects[idx].pinnedAt = projects[idx].isPinned ? Date() : nil
        }
        mutationEpoch &+= 1
        markDirtyAndSave()
    }

    func updateProjectResumeNote(_ projectId: UUID, note: String) {
        guard let idx = projects.firstIndex(where: { $0.id == projectId }) else { return }
        projects[idx].resumeNote = note
        projects[idx].updatedAt = Date()
        mutationEpoch &+= 1
        markDirtyAndSave()
    }

    func updateProject(
        _ projectId: UUID,
        name: String? = nil,
        summary: String? = nil,
        resumeNote: String? = nil,
        category: String? = nil,
        color: ProjectColor? = nil
    ) {
        guard let idx = projects.firstIndex(where: { $0.id == projectId }) else { return }
        if let name {
            let t = name.trimmingCharacters(in: .whitespacesAndNewlines)
            if !t.isEmpty { projects[idx].name = t }
        }
        if let summary { projects[idx].summary = summary }
        if let resumeNote { projects[idx].resumeNote = resumeNote }
        if let category {
            let clean = category.trimmingCharacters(in: .whitespacesAndNewlines)
            projects[idx].category = clean
            if !clean.isEmpty && !settings.projectCategories.contains(clean) {
                settings.projectCategories.append(clean)
            }
        }
        if let color { projects[idx].color = color }
        projects[idx].updatedAt = Date()
        mutationEpoch &+= 1
        markDirtyAndSave()
    }

    func setProjectCategory(_ projectId: UUID, category: String, recordUndo: Bool = true) {
        guard let idx = projects.firstIndex(where: { $0.id == projectId }) else { return }
        let clean = category.trimmingCharacters(in: .whitespacesAndNewlines)
        guard projects[idx].category != clean else { return }

        let txId = recordUndo ? beginTransaction() : nil
        let projName = projects[idx].name
        withAnimation(DS.springSnappy) {
            projects[idx].category = clean
            projects[idx].updatedAt = Date()
            if !clean.isEmpty {
                if !settings.projectCategories.contains(clean) {
                    settings.projectCategories.append(clean)
                }
                settings.collapsedProjectCategories.removeAll { $0 == clean }
            }
        }
        if let txId { commitTransaction(txId) } else { mutationEpoch &+= 1 }
        markDirtyAndSave()
        if recordUndo {
            let label = clean.isEmpty ? "未分类" : "「\(clean)」"
            showToast(message: "已将「\(projName)」移至 \(label)", accent: .neutral, canUndo: true)
        }
    }

    func addProjectCategory(_ rawName: String) {
        let name = rawName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, !settings.projectCategories.contains(name) else { return }
        withAnimation(DS.springSnappy) {
            settings.projectCategories.append(name)
        }
        markDirtyAndSave()
    }

    func renameProjectCategory(from oldName: String, to rawNewName: String) {
        let oldTrimmed = oldName.trimmingCharacters(in: .whitespacesAndNewlines)
        let newTrimmed = rawNewName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !oldTrimmed.isEmpty, !newTrimmed.isEmpty, oldTrimmed != newTrimmed else { return }

        let txId = beginTransaction()
        withAnimation(DS.springSnappy) {
            if let idx = settings.projectCategories.firstIndex(of: oldTrimmed) {
                if settings.projectCategories.contains(newTrimmed) {
                    settings.projectCategories.remove(at: idx)
                } else {
                    settings.projectCategories[idx] = newTrimmed
                }
            } else if !settings.projectCategories.contains(newTrimmed) {
                settings.projectCategories.append(newTrimmed)
            }
            for i in settings.collapsedProjectCategories.indices where settings.collapsedProjectCategories[i] == oldTrimmed {
                settings.collapsedProjectCategories[i] = newTrimmed
            }
            for i in projects.indices where projects[i].category == oldTrimmed {
                projects[i].category = newTrimmed
                projects[i].updatedAt = Date()
            }
        }
        commitTransaction(txId)
        markDirtyAndSave()
        showToast(message: "分类已重命名为「\(newTrimmed)」", accent: .success, canUndo: true)
    }

    func removeProjectCategory(_ name: String) {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        let txId = beginTransaction()
        withAnimation(DS.springSnappy) {
            settings.projectCategories.removeAll { $0 == trimmed }
            settings.collapsedProjectCategories.removeAll { $0 == trimmed }
            for i in projects.indices where projects[i].category == trimmed {
                projects[i].category = ""
                projects[i].updatedAt = Date()
            }
        }
        commitTransaction(txId)
        markDirtyAndSave()
        showToast(message: "已移除分类「\(trimmed)」", detail: "原有项目保留在「未分类」中", accent: .neutral, canUndo: true)
    }

    func archiveProject(_ projectId: UUID, recordUndo: Bool = true) {
        guard let idx = projects.firstIndex(where: { $0.id == projectId }) else { return }
        let txId = recordUndo ? beginTransaction() : nil
        let name = projects[idx].name
        withAnimation(DS.springFluid) {
            projects[idx].isArchived.toggle()
            projects[idx].updatedAt = Date()
            if projects[idx].isArchived && selectedDestination == .project(projectId) {
                selectedDestination = .dashboard
            }
        }
        if let txId { commitTransaction(txId) } else { mutationEpoch &+= 1 }
        markDirtyAndSave()
        syncFollowUpNotifications()
        if recordUndo {
            showToast(
                message: projects[idx].isArchived ? "已归档项目「\(name)」" : "已恢复活跃项目「\(name)」",
                detail: "任务时间线与关联文档均完整保留",
                accent: .neutral,
                canUndo: true
            )
        }
        if projects[idx].isArchived && self === AppStore.shared {
            ExtensionManager.shared.dispatchHook(
                .projectArchived,
                payload: ["id": projectId.uuidString, "name": name],
                in: self
            )
        }
    }

    func softDeleteProject(_ projectId: UUID, recordUndo: Bool = true) {
        guard let idx = projects.firstIndex(where: { $0.id == projectId }) else { return }
        let txId = recordUndo ? beginTransaction() : nil
        let name = projects[idx].name
        let now = Date()
        withAnimation(DS.springFluid) {
            projects[idx].isDeleted = true
            projects[idx].deletedAt = now
            // 仅标记当前仍活跃的任务为“随项目删除”，保留此前已单独删除任务的独立删除标记
            for i in tasks.indices where tasks[i].projectId == projectId && !tasks[i].isDeleted {
                tasks[i].isDeleted = true
                tasks[i].deletedAt = now
                tasks[i].deletedWithParentProject = true
            }
            if selectedDestination == .project(projectId) {
                selectedDestination = .dashboard
            }
        }
        if let txId { commitTransaction(txId) } else { mutationEpoch &+= 1 }
        markDirtyAndSave()
        syncFollowUpNotifications()
        if recordUndo {
            showToast(
                message: "已将「\(name)」移入最近删除",
                detail: "关联的 Markdown 文档仍安全保留在文档库中",
                accent: .warning,
                canUndo: true
            )
        }
    }

    // MARK: - Task & Follow-up Actions

    @discardableResult
    func removeKanbanColumn(_ kind: TaskColumnKind, movingTasksTo destination: TaskColumnKind, recordUndo: Bool = true) -> Bool {
        guard !isStorageWriteLocked, kind != destination,
              settings.hasTaskColumn(kind), settings.hasTaskColumn(destination) else { return false }

        let title = settings.columnTitle(for: kind)
        let destinationTitle = settings.columnTitle(for: destination)
        let txId = recordUndo ? beginTransaction() : nil
        let now = Date()
        var migratedTasks = tasks
        var moved = 0
        for index in migratedTasks.indices where migratedTasks[index].column == kind {
            migratedTasks[index].move(to: destination, settings: settings, at: now)
            moved += 1
        }
        if moved > 0 { tasks = migratedTasks }
        if kind == .inProgress { waitingPromptTaskId = nil }
        settings.kanbanColumns.removeAll { $0.kind == kind }
        if let txId { commitTransaction(txId) } else { mutationEpoch &+= 1 }
        markDirtyAndSave()
        syncFollowUpNotifications()
        if recordUndo {
            showToast(message: "已删除「\(title)」列",
                  detail: moved > 0 ? "\(moved) 张任务卡已移至「\(destinationTitle)」" : nil,
                  accent: .neutral, canUndo: true)
        }
        return true
    }

    @discardableResult
    func addTask(projectId: UUID, title: String, column requestedColumn: TaskColumnKind? = nil, isWaiting: Bool = false, followUpDate: Date? = nil, waitingReason: String = "") -> TaskCard? {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let column = requestedColumn ?? settings.defaultTaskColumn
        guard !trimmed.isEmpty, settings.hasTaskColumn(column) else { return nil }
        let task = TaskCard(
            projectId: projectId,
            title: trimmed,
            column: column,
            isWaiting: isWaiting,
            followUpDate: followUpDate,
            waitingReason: waitingReason,
            timeline: [
                TimelineEntry(kind: .created, content: "创建任务并放入「\(settings.columnTitle(for: column))」")
            ]
        )
        withAnimation(DS.springFluid) {
            tasks.insert(task, at: 0)
            if let pIdx = projects.firstIndex(where: { $0.id == projectId }) {
                projects[pIdx].updatedAt = Date()
            }
            if task.isWaiting && followUpDate == nil {
                waitingPromptTaskId = task.id
            }
        }
        mutationEpoch &+= 1
        markDirtyAndSave()
        syncFollowUpNotifications()
        return task
    }

    func moveTask(_ taskId: UUID, to column: TaskColumnKind, isWaiting: Bool? = nil, note: String? = nil, recordUndo: Bool = true) {
        guard !isStorageWriteLocked, settings.hasTaskColumn(column),
              let idx = tasks.firstIndex(where: { $0.id == taskId && !$0.isDeleted }) else { return }
        let oldColumn = tasks[idx].column
        let changeWaiting = column == .inProgress && isWaiting.map { $0 != tasks[idx].isWaiting } == true
        guard oldColumn != column || changeWaiting || note != nil else { return }

        let txId = recordUndo ? beginTransaction() : nil

        let now = Date()

        withAnimation(DS.springFluid) {
            tasks[idx].move(to: column, settings: settings, at: now)
            if changeWaiting, let isWaiting {
                tasks[idx].isWaiting = isWaiting
                tasks[idx].timeline.insert(TimelineEntry(timestamp: now, kind: .statusChange,
                    content: isWaiting ? "设为等待中" : "恢复正常推进"), at: 0)
                if isWaiting && tasks[idx].followUpDate == nil { waitingPromptTaskId = taskId }
            }

            if let note, !note.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                tasks[idx].timeline.insert(
                    TimelineEntry(timestamp: now, kind: .note, content: note.trimmingCharacters(in: .whitespacesAndNewlines)),
                    at: 0
                )
            }

            if waitingPromptTaskId == taskId && !tasks[idx].isWaiting {
                waitingPromptTaskId = nil
            }
        }

        if let txId { commitTransaction(txId) } else { mutationEpoch &+= 1 }
        markDirtyAndSave()
        syncFollowUpNotifications()
        if column == .done && recordUndo {
            showToast(message: "已完成「\(tasks[idx].title)」", detail: "已清除后续提醒，历史记录完整保留", accent: .success, canUndo: true)
        }
        if column == .done && oldColumn != .done && self === AppStore.shared {
            ExtensionManager.shared.dispatchHook(
                .taskCompleted,
                payload: [
                    "id": taskId.uuidString,
                    "title": tasks[idx].title,
                    "projectName": project(for: tasks[idx].projectId)?.name ?? ""
                ],
                in: self
            )
        }
    }

    func setTaskWaiting(_ taskId: UUID, _ waiting: Bool, recordUndo: Bool = true) {
        guard task(for: taskId)?.column == .inProgress else { return }
        moveTask(taskId, to: .inProgress, isWaiting: waiting, recordUndo: recordUndo)
    }

    func updateTaskTitle(_ taskId: UUID, title: String) {
        guard let idx = tasks.firstIndex(where: { $0.id == taskId }) else { return }
        tasks[idx].title = title
        tasks[idx].updatedAt = Date()
        mutationEpoch &+= 1
        markDirtyAndSave()
        syncFollowUpNotifications()
    }

    func updateTaskWaitingReason(_ taskId: UUID, reason: String) {
        guard let idx = tasks.firstIndex(where: { $0.id == taskId }) else { return }
        tasks[idx].waitingReason = reason
        tasks[idx].updatedAt = Date()
        mutationEpoch &+= 1
        markDirtyAndSave()
        syncFollowUpNotifications()
    }

    func setTaskFollowUp(_ taskId: UUID, date: Date?, note: String? = nil, fromAI: Bool = false, recordUndo: Bool = true) {
        guard let idx = tasks.firstIndex(where: { $0.id == taskId }) else { return }
        let txId = recordUndo ? beginTransaction() : nil
        let now = Date()

        withAnimation(DS.springFluid) {
            tasks[idx].followUpDate = date
            tasks[idx].updatedAt = now
            if waitingPromptTaskId == taskId {
                waitingPromptTaskId = nil
            }

            if let date {
                let dateText = DateHelper.fullDateWithWeekday(date)
                let content = note?.isEmpty == false ? note! : "约定下次跟进：\(dateText)"
                tasks[idx].timeline.insert(
                    TimelineEntry(
                        timestamp: now,
                        kind: fromAI ? .aiAction : .followUpChange,
                        content: content,
                        detail: "跟进日期 → \(dateText)"
                    ),
                    at: 0
                )
            } else {
                tasks[idx].timeline.insert(
                    TimelineEntry(
                        timestamp: now,
                        kind: .followUpChange,
                        content: "已清空跟进提醒日期"
                    ),
                    at: 0
                )
            }
        }

        if let txId { commitTransaction(txId) } else { mutationEpoch &+= 1 }
        markDirtyAndSave()
        syncFollowUpNotifications()
        if let date, recordUndo {
            showToast(
                message: "已更新跟进日期：\(DateHelper.fullDateWithWeekday(date))",
                detail: tasks[idx].title,
                accent: fromAI ? .ai : .success,
                canUndo: true
            )
        }
    }

    func appendTaskNote(_ taskId: UUID, note: String, kind: TimelineEntryKind = .note) {
        let trimmed = note.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, let idx = tasks.firstIndex(where: { $0.id == taskId }) else { return }
        withAnimation(DS.springFluid) {
            tasks[idx].timeline.insert(TimelineEntry(kind: kind, content: trimmed), at: 0)
            tasks[idx].updatedAt = Date()
        }
        mutationEpoch &+= 1
        markDirtyAndSave()
    }

    func softDeleteTask(_ taskId: UUID, recordUndo: Bool = true) {
        guard let idx = tasks.firstIndex(where: { $0.id == taskId }) else { return }
        let txId = recordUndo ? beginTransaction() : nil
        let title = tasks[idx].title
        withAnimation(DS.springFluid) {
            tasks[idx].isDeleted = true
            tasks[idx].deletedAt = Date()
            tasks[idx].deletedWithParentProject = false
            if selectedTaskId == taskId { selectedTaskId = nil }
        }
        if let txId { commitTransaction(txId) } else { mutationEpoch &+= 1 }
        markDirtyAndSave()
        syncFollowUpNotifications()
        if recordUndo {
            showToast(message: "任务已移入最近删除", detail: title, accent: .neutral, canUndo: true)
        }
    }

    // MARK: - Document Actions (Single Source of Truth)

    @discardableResult
    func createDocument(
        title: String,
        content: String = "",
        linkToProjectId: UUID? = nil,
        linkToIdeaId: UUID? = nil,
        recordUndo: Bool = false
    ) -> MarkdownDocument {
        let txId = recordUndo ? beginTransaction() : nil
        let doc = MarkdownDocument(
            title: title.isEmpty ? "未命名文档" : title,
            content: content.isEmpty ? "# \(title.isEmpty ? "未命名文档" : title)\n\n" : content
        )
        withAnimation(DS.springFluid) {
            documents.insert(doc, at: 0)
            if let pid = linkToProjectId, let pIdx = projects.firstIndex(where: { $0.id == pid }) {
                projects[pIdx].linkedDocumentIds.append(doc.id)
                projects[pIdx].updatedAt = Date()
            }
            if let iid = linkToIdeaId, let iIdx = ideas.firstIndex(where: { $0.id == iid }) {
                ideas[iIdx].linkedDocumentIds.append(doc.id)
                ideas[iIdx].updatedAt = Date()
            }
            selectedDocumentId = doc.id
        }
        if let txId { commitTransaction(txId) } else { mutationEpoch &+= 1 }
        saveDocumentShard(doc.id)
        if linkToProjectId != nil || linkToIdeaId != nil {
            markDirtyAndSave()
        } else if !settings.hasPendingChanges {
            settings.hasPendingChanges = true
        }
        return doc
    }

    func exportMarkdown(_ document: MarkdownDocument, to url: URL, replacing: Bool) throws {
        try LocalFileExchange.publish(to: url, replacing: replacing) {
            try document.content.write(to: $0, atomically: true, encoding: .utf8)
        }
    }

    /// Atomic batch Markdown file import (single undo transaction for both picker and multi-file drag-and-drop).
    @discardableResult
    func importMarkdownFiles(from urls: [URL]) -> [MarkdownDocument] {
        let validURLs = urls.filter { url in
            let ext = url.pathExtension.lowercased()
            return ["md", "markdown", "mdown", "mkd", "txt"].contains(ext)
        }
        guard !validURLs.isEmpty else {
            showToast(message: "未检测到可导入的 Markdown 文件", detail: "支持 .md / .markdown / .txt 格式", accent: .warning)
            return []
        }

        let txId = beginTransaction()
        var importedDocs: [MarkdownDocument] = []

        for url in validURLs {
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }

            guard let data = try? Data(contentsOf: url) else { continue }
            let rawText = String(data: data, encoding: .utf8)
                ?? String(data: data, encoding: .utf16)
                ?? String(data: data, encoding: .isoLatin1)
            guard let content = rawText else { continue }

            let baseName = url.deletingPathExtension().lastPathComponent.trimmingCharacters(in: .whitespacesAndNewlines)
            let title = baseName.isEmpty ? "导入文档" : baseName
            let doc = createDocument(title: title, content: content)
            importedDocs.append(doc)
        }

        guard let lastImported = importedDocs.last else {
            undoRecords.removeValue(forKey: txId)
            showToast(message: "读取文件内容失败", detail: "请确认文件编码为 UTF-8 且可读", accent: .warning)
            return []
        }

        commitTransaction(txId)
        selectedDocumentId = lastImported.id
        if importedDocs.count == 1 {
            showToast(message: "已导入文档《\(lastImported.title)》", accent: .success, canUndo: true)
        } else {
            showToast(message: "已批量导入 \(importedDocs.count) 篇 Markdown 文档", detail: "整批支持一键原子撤销", accent: .success, canUndo: true)
        }
        return importedDocs
    }

    func updateDocument(_ docId: UUID, title: String? = nil, content: String? = nil) {
        guard let idx = documents.firstIndex(where: { $0.id == docId }) else { return }
        if let title { documents[idx].title = title }
        if let content { documents[idx].content = content }
        documents[idx].updatedAt = Date()
        mutationEpoch &+= 1
        if !settings.hasPendingChanges { settings.hasPendingChanges = true }
        // O(1) incremental write: ONLY writes documents/<docId>.md + documents/index.json!
        saveDocumentShard(docId)
    }

    func toggleDocumentLink(docId: UUID, projectId: UUID) {
        guard let pIdx = projects.firstIndex(where: { $0.id == projectId }) else { return }
        withAnimation(DS.springSnappy) {
            if let existing = projects[pIdx].linkedDocumentIds.firstIndex(of: docId) {
                projects[pIdx].linkedDocumentIds.remove(at: existing)
            } else {
                projects[pIdx].linkedDocumentIds.append(docId)
            }
            projects[pIdx].updatedAt = Date()
        }
        mutationEpoch &+= 1
        markDirtyAndSave()
    }

    func softDeleteDocument(_ docId: UUID, recordUndo: Bool = true) {
        guard let idx = documents.firstIndex(where: { $0.id == docId }) else { return }
        let txId = recordUndo ? beginTransaction() : nil
        let title = documents[idx].title
        withAnimation(DS.springFluid) {
            documents[idx].isDeleted = true
            documents[idx].deletedAt = Date()
            if selectedDocumentId == docId {
                selectedDocumentId = activeDocuments.first?.id
            }
        }
        if let txId { commitTransaction(txId) } else { mutationEpoch &+= 1 }
        saveDocumentShard(docId)
        if recordUndo {
            showToast(message: "文档已移入最近删除", detail: title, accent: .neutral, canUndo: true)
        }
    }

    // MARK: - Trash Recovery (Lossless Layer 1)

    func restoreTrashEntry(_ entry: TrashEntry) {
        withAnimation(DS.springFluid) {
            switch entry.kind {
            case .project:
                if let idx = projects.firstIndex(where: { $0.id == entry.id }) {
                    projects[idx].isDeleted = false
                    projects[idx].deletedAt = nil
                    // ONLY restore tasks that were cascade-deleted with this project,
                    // NEVER resurrect tasks the user had independently deleted beforehand!
                    for i in tasks.indices where tasks[i].projectId == entry.id && tasks[i].isDeleted && tasks[i].deletedWithParentProject {
                        tasks[i].isDeleted = false
                        tasks[i].deletedAt = nil
                        tasks[i].deletedWithParentProject = false
                    }
                }
            case .task:
                if let idx = tasks.firstIndex(where: { $0.id == entry.id }) {
                    tasks[idx].isDeleted = false
                    tasks[idx].deletedAt = nil
                    tasks[idx].deletedWithParentProject = false
                }
            case .idea:
                if let idx = ideas.firstIndex(where: { $0.id == entry.id }) {
                    ideas[idx].isDeleted = false
                    ideas[idx].deletedAt = nil
                }
            case .document:
                if let idx = documents.firstIndex(where: { $0.id == entry.id }) {
                    documents[idx].isDeleted = false
                    documents[idx].deletedAt = nil
                    saveDocumentShard(entry.id)
                }
            }
        }
        mutationEpoch &+= 1
        markDirtyAndSave()
        syncFollowUpNotifications()
        showToast(message: "已无损恢复「\(entry.title)」", detail: "期间新增的其他内容均不受影响", accent: .success, canUndo: false)
    }

    func permanentlyDeleteTrashEntry(_ entry: TrashEntry) {
        withAnimation(DS.springFluid) {
            switch entry.kind {
            case .project:
                projects.removeAll { $0.id == entry.id }
                tasks.removeAll { $0.projectId == entry.id }
            case .task:
                tasks.removeAll { $0.id == entry.id }
            case .idea:
                ideas.removeAll { $0.id == entry.id }
            case .document:
                documents.removeAll { $0.id == entry.id }
                deleteDocumentShard(entry.id)
                for i in projects.indices {
                    projects[i].linkedDocumentIds.removeAll { $0 == entry.id }
                }
                for i in ideas.indices {
                    ideas[i].linkedDocumentIds.removeAll { $0 == entry.id }
                }
            }
        }
        mutationEpoch &+= 1
        markDirtyAndSave()
        syncFollowUpNotifications()
        showToast(message: "已彻底清除「\(entry.title)」", accent: .neutral, canUndo: false)
    }

    func emptyTrash() {
        let entries = trashEntries
        for entry in entries {
            permanentlyDeleteTrashEntry(entry)
        }
    }

    func syncFollowUpNotifications() {
        FollowUpNotificationManager.shared.syncNotifications(for: self)
    }

    /// Persist GitHub update checker preferences quietly without marking user data dirty for cloud backup.
    func updateUpdatePreferences(
        autoCheckOnLaunch: Bool? = nil,
        skippedVersion: String? = nil,
        lastCheckedAt: Date? = nil
    ) {
        if let autoCheckOnLaunch {
            settings.autoCheckUpdatesOnLaunch = autoCheckOnLaunch
        }
        if let skippedVersion {
            settings.skippedUpdateVersion = skippedVersion
        }
        if let lastCheckedAt {
            settings.lastUpdateCheckAt = lastCheckedAt
        }
        saveToDisk(immediate: false)
    }

    // MARK: - Persistence, Real Verified Backup & Scheduler

    func markDirtyAndSave() {
        if !settings.hasPendingChanges {
            settings.hasPendingChanges = true
        }
        saveToDisk(immediate: false)
    }

    func saveSecretsToDisk(immediate: Bool = false) {
        guard !isStorageWriteLocked else { return }
        let vault = secrets
        let url = secretsURL
        let gen = writeTracker.nextSecretsGen()
        let tracker = writeTracker
        if immediate {
            ioQueue.sync {
                guard tracker.isLatestSecretsGen(gen) else { return }
                try? Self.writeSecretsAtomically(vault: vault, to: url)
            }
        } else {
            ioQueue.async {
                guard tracker.isLatestSecretsGen(gen) else { return }
                try? Self.writeSecretsAtomically(vault: vault, to: url)
            }
        }
    }

    private func loadSecretsFromDisk() {
        guard let data = try? Data(contentsOf: secretsURL),
              let vault = try? JSONDecoder().decode(LocalSecretsVault.self, from: data) else { return }
        secrets = vault
    }

    /// Publish settings only after their changed files have been written on the same queue as normal saves.
    func persistBackupPreferences(settings next: AppSettings?, secrets vault: LocalSecretsVault?) throws {
        let previousSecrets = secrets
        let vaultURL = secretsURL
        let coreURL = workspaceURL
        let workspace = next.map { value -> ShardedWorkspaceFile in
            var core = value
            core.savedAISessions = []
            core.tempAIDrafts = []
            return ShardedWorkspaceFile(ideas: ideas, projects: projects, tasks: tasks, settings: core)
        }
        try ioQueue.sync {
            let hadVault = FileManager.default.fileExists(atPath: vaultURL.path)
            if let vault { try Self.writeSecretsAtomically(vault: vault, to: vaultURL) }
            do {
                if let workspace { try Self.writeWorkspaceAtomically(workspace, to: coreURL) }
            } catch {
                if vault != nil {
                    if hadVault { try Self.writeSecretsAtomically(vault: previousSecrets, to: vaultURL) }
                    else { try FileManager.default.removeItem(at: vaultURL) }
                }
                throw error
            }
            // The actor has not yielded. Invalidate pending debounced snapshots before releasing the queue.
            if workspace != nil { _ = writeTracker.nextWorkspaceGen() }
            if vault != nil { _ = writeTracker.nextSecretsGen() }
        }
        if let vault { secrets = vault }
        if let next {
            workspaceSaveTask?.cancel()
            mutationEpoch &+= 1
            settings = next
        }
    }

    func openBackupSettings() {
        selectedSettingsTab = "backup"
        selectedDestination = .settings
    }

    func applyAIProviderPreset(_ preset: AIProviderPreset) {
        settings.aiProvider = preset
        settings.aiProtocol = preset.defaultProtocol
        settings.aiCustomBaseURL = preset.defaultBaseURL
        settings.aiModelName = preset.recommendedModels.first ?? ""
        settings.cachedFetchedModels = []
        fetchedAIModels = []
        saveToDisk(immediate: true)
    }

    func fetchAvailableModels() async -> (ok: Bool, models: [String], message: String) {
        let baseStr = settings.effectiveAIBaseURL
        guard let baseURL = URL(string: baseStr), baseURL.scheme == "http" || baseURL.scheme == "https" else {
            return (false, [], "API 地址格式无效，请先填写以 https:// 或 http:// 开头的 Base URL")
        }
        let key = secrets.aiAPIKey.trimmingCharacters(in: .whitespacesAndNewlines)
        if settings.aiProvider.requiresAPIKey && key.isEmpty {
            return (false, [], "请先填写 API Key 后再获取模型列表")
        }

        guard let url = URL(string: "\(baseStr)/models") else {
            return (false, [], "无法拼接模型列表地址：\(baseStr)/models")
        }

        var req = URLRequest(url: url)
        req.httpMethod = "GET"
        req.timeoutInterval = TimeInterval(max(8, min(25, settings.aiTimeoutSeconds)))
        req.setValue("application/json", forHTTPHeaderField: "Accept")

        if !key.isEmpty {
            switch settings.aiProtocol {
            case .openAICompatible:
                req.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
            case .anthropicMessages:
                req.setValue(key, forHTTPHeaderField: "x-api-key")
                req.setValue("2023-06-01", forHTTPHeaderField: "anthropic-version")
            case .geminiNative:
                req.setValue(key, forHTTPHeaderField: "x-goog-api-key")
            }
        }
        for header in settings.aiCustomHeaders where !header.key.trimmingCharacters(in: .whitespaces).isEmpty {
            req.setValue(header.value, forHTTPHeaderField: header.key.trimmingCharacters(in: .whitespaces))
        }

        do {
            let (data, response) = try await URLSession.shared.data(for: req)
            if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
                let snippet = String(data: data.prefix(160), encoding: .utf8) ?? ""
                return (false, [], "获取模型失败（HTTP \(http.statusCode)）：\(snippet.isEmpty ? "请检查 API Key 与 Base URL" : snippet)")
            }

            guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
                return (false, [], "接口返回格式无法解析（非 JSON 对象）")
            }

            var extracted: [String] = []
            // OpenAI / DeepSeek / Anthropic / OneAPI / OpenRouter format: { "data": [ { "id": "..." } ] }
            if let dataArr = json["data"] as? [[String: Any]] {
                extracted = dataArr.compactMap { $0["id"] as? String }
            }
            // Gemini / Ollama format: { "models": [ { "name": "models/gemini-..." } ] }
            if extracted.isEmpty, let modelsArr = json["models"] as? [[String: Any]] {
                extracted = modelsArr.compactMap { item -> String? in
                    if let name = item["name"] as? String {
                        return name.hasPrefix("models/") ? String(name.dropFirst(7)) : name
                    }
                    return item["id"] as? String
                }
            }

            let uniqueSorted = Array(Set(extracted.filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty })).sorted()
            if uniqueSorted.isEmpty {
                return (false, [], "接口已连通，但未返回任何模型条目，请手动输入模型 ID")
            }

            fetchedAIModels = uniqueSorted
            settings.cachedFetchedModels = uniqueSorted
            if !uniqueSorted.contains(settings.aiModelName), let first = uniqueSorted.first {
                settings.aiModelName = first
            }
            saveToDisk(immediate: true)
            return (true, uniqueSorted, "已获取 \(uniqueSorted.count) 个可用模型")
        } catch {
            return (false, [], "获取模型失败：\(error.localizedDescription)")
        }
    }

    func testAIConnection() async -> (ok: Bool, message: String) {
        let baseStr = settings.effectiveAIBaseURL
        guard let baseURL = URL(string: baseStr), baseURL.scheme == "http" || baseURL.scheme == "https" else {
            return (false, "API 地址格式无效，请以 https:// 或 http:// 开头")
        }
        if settings.aiProvider.requiresAPIKey && secrets.aiAPIKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return (false, "请先填写 API Key（本地 Ollama 除外）")
        }
        if settings.aiModelName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return (false, "请填写或选择一个模型名称")
        }

        // Probe /models (standard OpenAI / DeepSeek / OpenRouter / Ollama check) or base endpoint
        let probeURLStr = settings.aiProtocol == .openAICompatible ? "\(baseStr)/models" : settings.effectiveAIEndpointPreview
        guard let probeURL = URL(string: probeURLStr) else {
            return (false, "无法拼接请求地址：\(probeURLStr)")
        }

        var req = URLRequest(url: probeURL)
        req.httpMethod = settings.aiProtocol == .openAICompatible ? "GET" : "HEAD"
        req.timeoutInterval = TimeInterval(max(5, min(20, settings.aiTimeoutSeconds)))
        let key = secrets.aiAPIKey.trimmingCharacters(in: .whitespacesAndNewlines)
        if !key.isEmpty {
            switch settings.aiProtocol {
            case .openAICompatible:
                req.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
            case .anthropicMessages:
                req.setValue(key, forHTTPHeaderField: "x-api-key")
                req.setValue("2023-06-01", forHTTPHeaderField: "anthropic-version")
            case .geminiNative:
                req.setValue(key, forHTTPHeaderField: "x-goog-api-key")
            }
        }
        for header in settings.aiCustomHeaders where !header.key.trimmingCharacters(in: .whitespaces).isEmpty {
            req.setValue(header.value, forHTTPHeaderField: header.key.trimmingCharacters(in: .whitespaces))
        }

        let start = Date()
        do {
            let (_, response) = try await URLSession.shared.data(for: req)
            let ms = Int(Date().timeIntervalSince(start) * 1000)
            if let http = response as? HTTPURLResponse {
                if (200...299).contains(http.statusCode) {
                    return (true, "连接成功 · HTTP \(http.statusCode) · 延迟 \(ms)ms（模型：\(settings.aiModelName)）")
                } else if http.statusCode == 401 || http.statusCode == 403 {
                    return (false, "接口可达（\(ms)ms），但密钥鉴权失败（HTTP \(http.statusCode)），请检查 API Key")
                } else if http.statusCode == 404 || http.statusCode == 405 {
                    return (true, "网关已连通（\(ms)ms，HTTP \(http.statusCode)）：部分第三方中转站未开放 /models 列表，不影响实际对话调用")
                } else {
                    return (false, "服务返回 HTTP \(http.statusCode)（\(ms)ms），请检查 Base URL 与协议类型")
                }
            }
            return (true, "连接可达（\(ms)ms）")
        } catch {
            return (false, "连接失败：\(error.localizedDescription)")
        }
    }

    func testBackupConnection() async -> (ok: Bool, message: String) {
        await testBackupConnection(settings: settings, secrets: secrets)
    }

    func testBackupConnection(settings: AppSettings, secrets: LocalSecretsVault) async -> (ok: Bool, message: String) {
        switch settings.backupProvider {
        case .localFolder:
            let path = settings.localBackupFolderPath.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !path.isEmpty else {
                return (false, "请先点击「选择文件夹」指定一个同步目录（如 iCloud Drive 或移动硬盘）")
            }
            var isDir: ObjCBool = false
            guard FileManager.default.fileExists(atPath: path, isDirectory: &isDir), isDir.boolValue else {
                return (false, "所选文件夹不存在或已断开，请重新选择")
            }
            if FileManager.default.isWritableFile(atPath: path) {
                return (true, "目录可读写，随时可以生成多版本备份快照")
            } else {
                return (false, "没有该目录的写入权限，请重新通过系统弹窗选择文件夹")
            }

        case .cloudflareR2:
            guard !settings.r2AccountId.trimmingCharacters(in: .whitespaces).isEmpty else {
                return (false, "请填写 Cloudflare Account ID（32 位字符）")
            }
            guard !settings.backupBucket.trimmingCharacters(in: .whitespaces).isEmpty else {
                return (false, "请填写 R2 存储桶名称（Bucket）")
            }
            guard !secrets.backupAccessKeyId.isEmpty, !secrets.backupSecretKey.isEmpty else {
                return (false, "请填写 R2 API 令牌的 Access Key ID 与 Secret Access Key")
            }
            return await BackupService.testS3BucketAccess(
                endpointStr: settings.effectiveR2Endpoint,
                bucket: settings.backupBucket,
                region: "auto",
                usePathStyle: true,
                accessKeyId: secrets.backupAccessKeyId,
                secretKey: secrets.backupSecretKey,
                label: "Cloudflare R2"
            )

        case .webDAV:
            let ep = settings.backupEndpoint.trimmingCharacters(in: .whitespacesAndNewlines)
            guard let url = URL(string: ep), url.scheme == "http" || url.scheme == "https" else {
                return (false, "请填写完整的 WebDAV 地址（如坚果云 https://dav.jianguoyun.com/dav/）")
            }
            guard !settings.webdavUsername.trimmingCharacters(in: .whitespaces).isEmpty, !secrets.webdavPassword.isEmpty else {
                return (false, "请填写 WebDAV 账号与第三方应用专用密码")
            }
            var req = URLRequest(url: url)
            req.httpMethod = "OPTIONS"
            req.timeoutInterval = 12
            let cred = "\(settings.webdavUsername):\(secrets.webdavPassword)"
            if let data = cred.data(using: .utf8) {
                req.setValue("Basic \(data.base64EncodedString())", forHTTPHeaderField: "Authorization")
            }
            let start = Date()
            do {
                let (_, resp) = try await URLSession.shared.data(for: req)
                let ms = Int(Date().timeIntervalSince(start) * 1000)
                if let http = resp as? HTTPURLResponse {
                    if (200...299).contains(http.statusCode) || http.statusCode == 207 {
                        return (true, "WebDAV 鉴权通过 · 延迟 \(ms)ms")
                    } else if http.statusCode == 401 {
                        return (false, "账号或应用专用密码错误（HTTP 401），坚果云请勿使用登录密码")
                    } else {
                        return (false, "WebDAV 返回 HTTP \(http.statusCode)，请检查远程路径")
                    }
                }
                return (true, "WebDAV 服务已连通（\(ms)ms）")
            } catch {
                return (false, "WebDAV 连接失败：\(error.localizedDescription)")
            }

        case .s3Compatible:
            let ep = settings.backupEndpoint.trimmingCharacters(in: .whitespacesAndNewlines)
            guard let url = URL(string: ep), url.scheme == "http" || url.scheme == "https" else {
                return (false, "请填写 S3 Endpoint 地址（以 https:// 开头）")
            }
            guard !settings.backupBucket.trimmingCharacters(in: .whitespaces).isEmpty else {
                return (false, "请填写 Bucket 名称")
            }
            guard !secrets.backupAccessKeyId.isEmpty, !secrets.backupSecretKey.isEmpty else {
                return (false, "请填写 Access Key ID 与 Secret Access Key")
            }
            return await BackupService.testS3BucketAccess(
                endpointStr: url.absoluteString,
                bucket: settings.backupBucket,
                region: settings.s3Region.isEmpty ? "us-east-1" : settings.s3Region,
                usePathStyle: settings.s3UsePathStyle,
                accessKeyId: secrets.backupAccessKeyId,
                secretKey: secrets.backupSecretKey,
                label: "S3 存储"
            )
        }
    }

    // MARK: - Real Verified Backup Execution & Automatic Scheduler

    func isScheduledBackupDue(now: Date = Date()) -> Bool {
        guard settings.backupEnabled,
              settings.backupFrequencyHours > 0,
              !isStorageWriteLocked,
              !isBackupRunning,
              settings.hasPendingChanges else { return false }

        guard let last = settings.lastBackupDate else {
            return true
        }
        let interval = TimeInterval(settings.backupFrequencyHours) * 3600.0
        return now.timeIntervalSince(last) >= interval
    }

    func startBackupScheduler(pollIntervalSeconds: Double = 60.0) {
        backupSchedulerTask?.cancel()
        guard settings.backupEnabled && settings.backupFrequencyHours > 0 else { return }
        let sleepNs = UInt64(max(1.0, pollIntervalSeconds) * 1_000_000_000)
        backupSchedulerTask = Task { [weak self] in
            while !Task.isCancelled {
                if let self {
                    _ = await self.runScheduledBackupIfDue()
                }
                try? await Task.sleep(nanoseconds: sleepNs)
            }
        }
    }

    func stopBackupScheduler() {
        backupSchedulerTask?.cancel()
        backupSchedulerTask = nil
    }

    func rescheduleBackupTimer() {
        if settings.backupEnabled && settings.backupFrequencyHours > 0 {
            startBackupScheduler()
        } else {
            stopBackupScheduler()
        }
    }

    @discardableResult
    func runScheduledBackupIfDue(now: Date = Date(), session: URLSession = .shared) async -> BackupExecutionResult? {
        guard isScheduledBackupDue(now: now) else { return nil }
        return await performBackupSnapshot(isAutomatic: true, now: now, session: session)
    }

    func setBackupEncryption(_ enabled: Bool, password: String?) throws {
        guard !isStorageWriteLocked, !isBackupRunning else { throw VersionedBackup.invalid("当前无法更改备份加密设置") }
        var next = settings
        var vault = secrets
        var createdKey: String?
        if enabled {
            if let password {
                guard password.trimmingCharacters(in: .whitespacesAndNewlines).count >= BackupCrypto.minimumPassphraseLength else {
                    throw BackupCryptoError.passphraseTooShort
                }
                next.backupDeviceKeyID = nil
                vault.backupEncryptionPassphrase = password
            } else if let id = settings.backupDeviceKeyID, BackupDeviceKey.hasKey(id) {
                _ = try BackupDeviceKey.load(id)
            } else {
                createdKey = try BackupDeviceKey.create()
                next.backupDeviceKeyID = createdKey
            }
        }
        next.backupEncryptionEnabled = enabled
        guard next != settings || vault != secrets else { return }
        next.hasPendingChanges = true
        do {
            try persistBackupPreferences(settings: next != settings ? next : nil, secrets: vault != secrets ? vault : nil)
        } catch {
            if let createdKey { BackupDeviceKey.discardUnused(createdKey) }
            throw error
        }
    }

    func createManualBackupSnapshot() {
        Task { @MainActor [weak self] in
            guard let self else { return }
            _ = await self.performBackupSnapshot(isAutomatic: false)
        }
    }

    @discardableResult
    func performBackupSnapshot(
        isAutomatic: Bool = false,
        now: Date = Date(),
        session: URLSession = .shared
    ) async -> BackupExecutionResult {
        guard !isStorageWriteLocked else {
            let err = BackupExecutionResult(
                ok: false,
                message: "工作区处于只读保护模式，无法备份",
                detail: storageLoadError ?? "请先修复本地数据目录",
                filePath: nil,
                byteCount: 0,
                isEncrypted: settings.backupEncryptionEnabled
            )
            if !isAutomatic {
                showToast(message: err.message, detail: err.detail, accent: .warning, canUndo: false)
            }
            return err
        }

        guard !isBackupRunning else { return .init(ok: false, message: "备份正在进行", detail: "", filePath: nil, byteCount: 0, isEncrypted: settings.backupEncryptionEnabled) }
        let startingEpoch = mutationEpoch
        isBackupRunning = true
        defer { isBackupRunning = false }

        let summary = "\(activeProjects.count) 项目 · \(tasks.filter { !$0.isDeleted }.count) 任务 · \(activeDocuments.count) 文档"
        let snapshotDB = PersistedDatabase(
            ideas: ideas,
            projects: projects,
            tasks: tasks,
            documents: documents,
            settings: settings
        )

        let result = await BackupService.executeBackup(
            database: snapshotDB,
            settings: settings,
            secrets: secrets,
            dataDirectoryURL: dataDirectoryURL,
            now: now,
            isAutomatic: isAutomatic,
            session: session
        )

        // STRICT INTEGRITY RULE: NEVER report success, clear hasPendingChanges, or record history unless real backup succeeded!
        guard result.ok else {
            if !isAutomatic {
                showToast(message: result.message, detail: result.detail, accent: .warning, canUndo: false)
            }
            return result
        }

        let record = BackupSnapshotRecord(
            timestamp: now,
            providerName: settings.backupProvider.rawValue,
            summary: result.isEncrypted ? "🔒 \(summary)" : summary,
            filePath: result.filePath,
            byteCount: result.byteCount,
            isEncrypted: result.isEncrypted
        )

        withAnimation(DS.springSnappy) {
            settings.backupEnabled = true
            settings.lastBackupDate = now
            settings.hasPendingChanges = mutationEpoch != startingEpoch || result.historyMigrationIncomplete
            if !result.skippedUnchanged { settings.backupHistory.insert(record, at: 0) }
            let historyCap = settings.backupRetentionCount > 0 ? settings.backupRetentionCount : 120
            if settings.backupHistory.count > historyCap {
                settings.backupHistory = Array(settings.backupHistory.prefix(historyCap))
            }
        }
        saveToDisk(immediate: true)
        rescheduleBackupTimer()

        if !isAutomatic {
            showToast(
                message: result.message,
                detail: result.detail,
                accent: result.historyMigrationIncomplete ? .warning : .success,
                canUndo: false
            )
        }
        return result
    }

    var isBackupDestinationConfigured: Bool {
        switch settings.backupProvider {
        case .localFolder:
            let path = settings.localBackupFolderPath.trimmingCharacters(in: .whitespacesAndNewlines)
            return !path.isEmpty && FileManager.default.isWritableFile(atPath: path)
        case .cloudflareR2:
            return !settings.r2AccountId.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                && !settings.backupBucket.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        case .webDAV, .s3Compatible:
            return !settings.backupEndpoint.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }
    }

    var shouldPerformQuitBackup: Bool {
        !isStorageWriteLocked
            && settings.backupEnabled
            && settings.backupOnQuitEnabled
            && settings.hasPendingChanges
            && isBackupDestinationConfigured
    }

    /// Invoked during graceful macOS app quit (`applicationShouldTerminate`) when pending changes exist.
    @discardableResult
    func performBackupBeforeQuitIfNeeded(now: Date = Date(), session: URLSession = .shared) async -> BackupExecutionResult? {
        guard shouldPerformQuitBackup, !isBackupRunning else { return nil }
        return await performBackupSnapshot(isAutomatic: true, now: now, session: session)
    }

    /// Invoked by global or in-app shortcut (default `⌥ ⌘ B`) for instant one-keystroke cloud backup.
    func triggerQuickBackupFromShortcut() {
        guard !isBackupRunning else { return }
        guard isBackupDestinationConfigured else {
            showToast(
                message: "尚未配置云备份目标",
                detail: "请先在「设置 → 云备份」中设置阿里云盘/同步文件夹或云存储",
                accent: .warning,
                canUndo: false
            )
            return
        }
        createManualBackupSnapshot()
    }

    var preRestoreSnapshotsDirectoryURL: URL {
        dataDirectoryURL.appendingPathComponent("pre_restore_snapshots", isDirectory: true)
    }

    func blobSearchDirectories(for snapshotURL: URL) -> [URL] {
        var dirs: [URL] = [
            VersionedBackup.repository(for: snapshotURL).appendingPathComponent("blobs", isDirectory: true)
        ]
        let syncPath = settings.localBackupFolderPath.trimmingCharacters(in: .whitespacesAndNewlines)
        if !syncPath.isEmpty {
            let syncBlobs = URL(fileURLWithPath: syncPath, isDirectory: true).appendingPathComponent("blobs", isDirectory: true)
            if !dirs.contains(where: { $0.standardizedFileURL == syncBlobs.standardizedFileURL }) {
                dirs.append(syncBlobs)
            }
        }
        let safetyBlobs = preRestoreSnapshotsDirectoryURL.appendingPathComponent("blobs", isDirectory: true)
        if !dirs.contains(where: { $0.standardizedFileURL == safetyBlobs.standardizedFileURL }) {
            dirs.append(safetyBlobs)
        }
        return dirs
    }

    func currentPersistedDatabaseSnapshot() -> PersistedDatabase {
        PersistedDatabase(
            ideas: ideas,
            projects: projects,
            tasks: tasks,
            documents: documents,
            settings: settings
        )
    }

    /// Lists all discoverable local & pre-restore backup snapshots sorted newest-first.
    func discoverLocalBackupSnapshots() -> [BackupSnapshotItem] {
        BackupService.listLocalSnapshots(
            in: settings.localBackupFolderPath,
            preRestoreDirectoryURL: preRestoreSnapshotsDirectoryURL,
            passphrase: secrets.backupEncryptionPassphrase
        )
    }

    /// Extracts deduplicated cloud-synced versions for a single document directly from full workspace snapshots.
    func discoverDocumentCloudVersions(
        for documentId: UUID,
        passphrase: String? = nil
    ) -> DocumentCloudVersionScanResult {
        let doc = document(for: documentId)
        return BackupService.listDocumentCloudVersions(
            for: documentId,
            currentTitle: doc?.title ?? "",
            currentContent: doc?.content ?? "",
            in: settings.localBackupFolderPath,
            preRestoreDirectoryURL: preRestoreSnapshotsDirectoryURL,
            passphrase: passphrase ?? secrets.backupEncryptionPassphrase
        )
    }

    func inspectBackupBlobPoolStats(passphrase: String? = nil) -> BackupBlobPoolStats {
        let syncPath = settings.localBackupFolderPath.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !syncPath.isEmpty else {
            return BackupBlobPoolStats(totalBlobCount: 0, totalBytes: 0, orphanBlobCount: 0, orphanBytes: 0, unreadableEncryptedSnapshots: 0)
        }
        return BackupService.inspectBlobPoolStats(
            in: URL(fileURLWithPath: syncPath, isDirectory: true),
            preRestoreDirectoryURL: preRestoreSnapshotsDirectoryURL,
            passphrase: passphrase ?? secrets.backupEncryptionPassphrase,
            minOrphanAgeSeconds: 0
        )
    }

    @discardableResult
    func cleanOrphanedBackupBlobs(passphrase: String? = nil) -> (removedCount: Int, freedBytes: Int64, skippedDueToLockedSnapshots: Bool) {
        let syncPath = settings.localBackupFolderPath.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !syncPath.isEmpty else { return (0, 0, false) }
        let root = URL(fileURLWithPath: syncPath, isDirectory: true)
        return (try? VersionedBackup.withLock(root: root) {
            BackupService.collectOrphanedBlobs(in: root, preRestoreDirectoryURL: preRestoreSnapshotsDirectoryURL,
                                               passphrase: passphrase ?? secrets.backupEncryptionPassphrase, minOrphanAgeSeconds: 0)
        }) ?? (0, 0, true)
    }

    /// Selectively restores a single Project (with its child tasks), Document, Task, Idea, or Saved AI Session
    /// from a cloud backup snapshot without overwriting unrelated current workspace data.
    /// Wraps the mutation in an atomic undo transaction so the user can always `⌘Z` / Undo immediately.
    @discardableResult
    func restoreSingleEntityFromSnapshot(
        kind: BackupDiffEntityKind,
        entityId: UUID,
        from snapshotDB: PersistedDatabase,
        snapshotURL: URL,
        passphrase: String? = nil
    ) throws -> String {
        guard !isStorageWriteLocked else {
            throw NSError(domain: "LoomaBackup", code: 423, userInfo: [NSLocalizedDescriptionKey: "工作区处于只读保护模式，无法恢复"])
        }
        let effectivePass = passphrase ?? secrets.backupEncryptionPassphrase
        let blobDirs = blobSearchDirectories(for: snapshotURL)

        // A snapshot can predate column removal. Keep the live task's destination if available.
        func restoreTask(_ snapshotTask: TaskCard) {
            let index = tasks.firstIndex { $0.id == snapshotTask.id }
            var task = snapshotTask
            task.isDeleted = false
            task.deletedAt = nil
            task.deletedWithParentProject = false
            if !settings.hasTaskColumn(task.column) {
                let destination = index.map { tasks[$0].column } ?? settings.defaultTaskColumn
                task.move(to: destination, settings: settings, at: Date())
            }
            if let index {
                tasks[index] = task
            } else {
                tasks.append(task)
            }
        }

        func collectReferencedRelPaths(in texts: [String]) -> Set<String> {
            let allKeys = Set((snapshotDB.bundledAttachments?.keys.map { $0 } ?? []) + (snapshotDB.blobAttachmentRefs?.keys.map { $0 } ?? []))
            guard !allKeys.isEmpty else { return [] }
            let joined = texts.joined(separator: "\n")
            var matched: Set<String> = []
            for key in allKeys where joined.contains(key) {
                matched.insert(key)
            }
            return matched
        }

        let summaryMessage: String
        switch kind {
        case .project:
            guard var sp = snapshotDB.projects.first(where: { $0.id == entityId }) else {
                throw NSError(domain: "LoomaBackup", code: 404, userInfo: [NSLocalizedDescriptionKey: "快照中未找到该项目"])
            }
            sp.isDeleted = false
            sp.deletedAt = nil
            let snapTasks = snapshotDB.tasks.filter { $0.projectId == entityId && !$0.isDeleted }
            let tx = beginTransaction()
            if let idx = projects.firstIndex(where: { $0.id == entityId }) {
                projects[idx] = sp
            } else {
                projects.insert(sp, at: 0)
            }
            for task in snapTasks { restoreTask(task) }
            commitTransaction(tx)
            summaryMessage = snapTasks.isEmpty
                ? "已单独恢复项目「\(sp.name)」"
                : "已单独恢复项目「\(sp.name)」（含 \(snapTasks.count) 条关联任务）"

        case .document:
            guard var sd = snapshotDB.documents.first(where: { $0.id == entityId }) else {
                throw NSError(domain: "LoomaBackup", code: 404, userInfo: [NSLocalizedDescriptionKey: "快照中未找到该文档"])
            }
            sd.isDeleted = false
            sd.deletedAt = nil
            let rels = collectReferencedRelPaths(in: [sd.content])
            if !rels.isEmpty {
                try BackupService.materializeAttachments(
                    from: snapshotDB,
                    onlyRelativePaths: rels,
                    into: dataDirectoryURL,
                    blobSearchDirectories: blobDirs,
                    passphrase: effectivePass
                )
            }
            let tx = beginTransaction()
            if let idx = documents.firstIndex(where: { $0.id == entityId }) {
                documents[idx] = sd
            } else {
                documents.insert(sd, at: 0)
            }
            saveDocumentShard(entityId)
            commitTransaction(tx)
            summaryMessage = "已仅将文档「\(sd.title)」恢复到所选云端版本"

        case .task:
            guard let st = snapshotDB.tasks.first(where: { $0.id == entityId }) else {
                throw NSError(domain: "LoomaBackup", code: 404, userInfo: [NSLocalizedDescriptionKey: "快照中未找到该任务"])
            }
            let tx = beginTransaction()
            // Ensure parent project exists and isn't deleted if present in snapshot
            if let pIdx = projects.firstIndex(where: { $0.id == st.projectId }) {
                if projects[pIdx].isDeleted {
                    projects[pIdx].isDeleted = false
                    projects[pIdx].deletedAt = nil
                }
            } else if var parentProj = snapshotDB.projects.first(where: { $0.id == st.projectId }) {
                parentProj.isDeleted = false
                parentProj.deletedAt = nil
                projects.insert(parentProj, at: 0)
            }
            restoreTask(st)
            commitTransaction(tx)
            summaryMessage = "已单独恢复任务「\(st.title)」"

        case .idea:
            guard var si = snapshotDB.ideas.first(where: { $0.id == entityId }) else {
                throw NSError(domain: "LoomaBackup", code: 404, userInfo: [NSLocalizedDescriptionKey: "快照中未找到该想法"])
            }
            si.isDeleted = false
            si.deletedAt = nil
            let rels = collectReferencedRelPaths(in: [si.content, si.notes] + si.links)
            if !rels.isEmpty {
                try BackupService.materializeAttachments(
                    from: snapshotDB,
                    onlyRelativePaths: rels,
                    into: dataDirectoryURL,
                    blobSearchDirectories: blobDirs,
                    passphrase: effectivePass
                )
            }
            let tx = beginTransaction()
            if let idx = ideas.firstIndex(where: { $0.id == entityId }) {
                ideas[idx] = si
            } else {
                ideas.insert(si, at: 0)
            }
            commitTransaction(tx)
            summaryMessage = "已单独恢复想法「\(String(si.content.prefix(20)))」"

        case .session:
            guard let ss = snapshotDB.settings.savedAISessions.first(where: { $0.id == entityId }) else {
                throw NSError(domain: "LoomaBackup", code: 404, userInfo: [NSLocalizedDescriptionKey: "快照中未找到该 AI 会话"])
            }
            let prefix = "ai_sessions/attachments/\(entityId.uuidString)/"
            let allKeys = Set((snapshotDB.bundledAttachments?.keys.map { $0 } ?? []) + (snapshotDB.blobAttachmentRefs?.keys.map { $0 } ?? []))
            let rels = Set(allKeys.filter { $0.hasPrefix(prefix) })
            if !rels.isEmpty {
                try BackupService.materializeAttachments(
                    from: snapshotDB,
                    onlyRelativePaths: rels,
                    into: dataDirectoryURL,
                    blobSearchDirectories: blobDirs,
                    passphrase: effectivePass
                )
            }
            let tx = beginTransaction()
            if let idx = settings.savedAISessions.firstIndex(where: { $0.id == entityId }) {
                settings.savedAISessions[idx] = ss
            } else {
                settings.savedAISessions.insert(ss, at: 0)
            }
            saveAISessionShard(entityId)
            commitTransaction(tx)
            summaryMessage = "已单独恢复 AI 会话「\(ss.title)」"
        }

        settings.hasPendingChanges = true
        mutationEpoch &+= 1
        saveToDisk(immediate: true)
        showToast(message: summaryMessage, detail: "其他项目、任务与文档保持不变（支持随时撤销）", accent: .success, canUndo: true)
        return summaryMessage
    }

    /// Restores a plaintext or AES-256-GCM encrypted backup snapshot file into this workspace directory,
    /// materializing any registered bundled or deduplicated blob attachments and persisting + verifying all sharded files
    /// BEFORE mutating live in-memory state.
    ///
    /// Security & integrity guarantees:
    /// - `preserveLocalAuthority` defaults to `true` across BOTH manual UI restore and AI restore so restoring
    ///   an external/older snapshot can NEVER redirect local API keys or cloud credentials to another endpoint.
    /// - All shards and attachments are staged, written with strict error propagation (no silent `try?`), and
    ///   read-back verified via `verifyShardedDirectory` BEFORE updating live memory or reporting success.
    @discardableResult
    func restoreFromBackupSnapshot(
        at snapshotURL: URL,
        passphrase: String? = nil,
        createSafetySnapshot: Bool = true,
        preserveLocalAuthority: Bool = true,
        expectedDigest: Data? = nil
    ) throws -> URL? {
        guard !isStorageWriteLocked else { throw VersionedBackup.invalid("资料库为只读") }
        let effectivePass = passphrase ?? secrets.backupEncryptionPassphrase

        // 1. Validate & decrypt target snapshot + validate all registered attachments BEFORE touching workspace
        let snapshot = try BackupService.inspectSnapshot(at: snapshotURL, passphrase: effectivePass, expectedDigest: expectedDigest)
        let db = try BackupService.portable(snapshot, directories: blobSearchDirectories(for: snapshotURL), passphrase: effectivePass)

        // 2. Automatically write a pre-restore safety snapshot before overwriting current workspace!
        var safetyURL: URL? = nil
        if createSafetySnapshot {
            let currentDB = currentPersistedDatabaseSnapshot()
            safetyURL = try BackupService.createPreRestoreSafetySnapshot(
                database: currentDB,
                settings: settings,
                secrets: secrets,
                dataDirectoryURL: dataDirectoryURL
            )
        }

        // Preserve live backup destination config + non-redacted local MCP credentials across rollback
        let preservedBackupProvider = settings.backupProvider
        let preservedBackupFolder = settings.localBackupFolderPath
        let preservedBackupEndpoint = settings.backupEndpoint
        let preservedBackupBucket = settings.backupBucket
        let preservedBackupPrefix = settings.backupPathPrefix
        let preservedBackupFreq = settings.backupFrequencyHours
        let preservedBackupOnQuit = settings.backupOnQuitEnabled
        let preservedBackupShortcut = settings.backupGlobalShortcut
        let preservedBackupRetention = settings.backupRetentionCount
        let preservedBackupEnc = settings.backupEncryptionEnabled
        var preservedHistory = settings.backupHistory
        let liveMCPById = Dictionary(uniqueKeysWithValues: settings.mcpServers.map { ($0.id, $0) })

        var mergedSettings = db.settings
        if !preservedBackupFolder.isEmpty {
            mergedSettings.localBackupFolderPath = preservedBackupFolder
            mergedSettings.backupProvider = preservedBackupProvider
        }
        if !preservedBackupEndpoint.isEmpty { mergedSettings.backupEndpoint = preservedBackupEndpoint }
        if !preservedBackupBucket.isEmpty { mergedSettings.backupBucket = preservedBackupBucket }
        if !preservedBackupPrefix.isEmpty { mergedSettings.backupPathPrefix = preservedBackupPrefix }
        mergedSettings.backupFrequencyHours = preservedBackupFreq
        mergedSettings.backupOnQuitEnabled = preservedBackupOnQuit
        mergedSettings.backupGlobalShortcut = preservedBackupShortcut
        mergedSettings.hasConfiguredBackupShortcut = true
        mergedSettings.backupRetentionCount = preservedBackupRetention
        mergedSettings.backupDeviceKeyID = settings.backupDeviceKeyID
        mergedSettings.backupEncryptionEnabled = preservedBackupEnc

        // Restore live non-redacted MCP credentials for matching servers so rollback never breaks local MCPs
        for idx in mergedSettings.mcpServers.indices {
            if let live = liveMCPById[mergedSettings.mcpServers[idx].id] {
                mergedSettings.mcpServers[idx].headers = live.headers
                mergedSettings.mcpServers[idx].env = live.env
            }
        }

        if preserveLocalAuthority {
            // A data restore (whether manual or AI-initiated) MUST NEVER grant new permissions
            // or reroute locally stored AI / MCP / cloud-backup credentials to another endpoint.
            mergedSettings.aiFullAccessEnabled = settings.aiFullAccessEnabled
            mergedSettings.aiReadScope = settings.aiReadScope
            mergedSettings.skipHighRiskConfirmation = settings.skipHighRiskConfirmation
            mergedSettings.aiProvider = settings.aiProvider
            mergedSettings.aiCustomBaseURL = settings.aiCustomBaseURL
            mergedSettings.aiProtocol = settings.aiProtocol
            mergedSettings.aiModelName = settings.aiModelName
            mergedSettings.aiCustomHeaders = settings.aiCustomHeaders
            mergedSettings.aiSystemPromptExtra = settings.aiSystemPromptExtra
            mergedSettings.mcpServers = settings.mcpServers
            mergedSettings.disabledExtensionIds = settings.disabledExtensionIds
            mergedSettings.backupProvider = settings.backupProvider
            mergedSettings.backupEndpoint = settings.backupEndpoint
            mergedSettings.backupBucket = settings.backupBucket
            mergedSettings.backupPathPrefix = settings.backupPathPrefix
            mergedSettings.r2AccountId = settings.r2AccountId
            mergedSettings.localBackupFolderPath = settings.localBackupFolderPath
            mergedSettings.webdavUsername = settings.webdavUsername
            mergedSettings.s3Region = settings.s3Region
            mergedSettings.s3UsePathStyle = settings.s3UsePathStyle
            mergedSettings.backupEnabled = settings.backupEnabled
        }

        if let safetyURL {
            let safetyBytes = (try? FileManager.default.attributesOfItem(atPath: safetyURL.path)[.size] as? NSNumber)?.intValue ?? 0
            let safetySummary = "\(activeProjects.count) 项目 · \(tasks.filter { !$0.isDeleted }.count) 任务 · \(activeDocuments.count) 文档"
            let safetyRec = BackupSnapshotRecord(
                timestamp: Date(),
                providerName: "恢复前安全快照",
                summary: safetySummary,
                filePath: safetyURL.path,
                byteCount: safetyBytes,
                isEncrypted: safetyURL.lastPathComponent.hasSuffix(".looma.enc")
            )
            preservedHistory.insert(safetyRec, at: 0)
        }
        mergedSettings.backupHistory = preservedHistory

        // 3. Prepare target shard payload BEFORE mutating any live in-memory state
        var targetCoreSettings = mergedSettings
        targetCoreSettings.savedAISessions = []
        targetCoreSettings.tempAIDrafts = []
        let targetWorkspace = ShardedWorkspaceFile(
            ideas: db.ideas,
            projects: db.projects,
            tasks: db.tasks,
            settings: targetCoreSettings
        )
        let targetDocs = db.documents
        let targetSessions = mergedSettings.savedAISessions
        let targetDrafts = mergedSettings.tempAIDrafts
        let expectedAttachments = db.bundledAttachments ?? [:]

        // 4. Stage & verify ALL shards + attachments inside a sibling staging folder on the same volume
        //    so read-only directories, disk-full conditions, or corrupt writes fail BEFORE touching live data!
        let fm = FileManager.default
        try fm.createDirectory(at: dataDirectoryURL, withIntermediateDirectories: true)
        let stagingDir = dataDirectoryURL.appendingPathComponent(".looma-restore-staging-\(UUID().uuidString)", isDirectory: true)
        defer { try? fm.removeItem(at: stagingDir) }
        try fm.createDirectory(at: stagingDir, withIntermediateDirectories: true)

        try Self.writeAllShardsStrict(
            to: stagingDir,
            workspace: targetWorkspace,
            docs: targetDocs,
            sessions: targetSessions,
            drafts: targetDrafts
        )
        try BackupService.materializeAttachments(from: db, into: stagingDir)
        guard verifyShardedDirectory(
            at: stagingDir,
            expectedIdeasCount: db.ideas.count,
            expectedProjectsCount: db.projects.count,
            expectedTasksCount: db.tasks.count,
            expectedDocs: targetDocs,
            expectedSessions: targetSessions,
            expectedDrafts: targetDrafts
        ), Self.verifyMaterializedAttachments(expectedAttachments, in: stagingDir) else {
            throw VersionedBackup.invalid("恢复暂存区校验失败，原工作区未改动，请检查磁盘空间与写权限。")
        }

        // 5. Commit verified attachments & shards to live workspace synchronously on ioQueue with strict error propagation
        workspaceSaveTask?.cancel()
        docSaveTask?.cancel()
        sessionSaveTask?.cancel()
        _ = writeTracker.nextWorkspaceGen()
        _ = writeTracker.nextDocumentsGen()
        _ = writeTracker.nextSessionsGen()

        let liveDir = dataDirectoryURL
        try ioQueue.sync {
            try BackupService.materializeAttachments(from: db, into: liveDir)
            try Self.writeAllShardsStrict(
                to: liveDir,
                workspace: targetWorkspace,
                docs: targetDocs,
                sessions: targetSessions,
                drafts: targetDrafts
            )
        }

        // 6. Mandatory post-commit read-back verification BEFORE mutating in-memory state or reporting success!
        guard verifyShardedDirectory(
            at: liveDir,
            expectedIdeasCount: db.ideas.count,
            expectedProjectsCount: db.projects.count,
            expectedTasksCount: db.tasks.count,
            expectedDocs: targetDocs,
            expectedSessions: targetSessions,
            expectedDrafts: targetDrafts
        ), Self.verifyMaterializedAttachments(expectedAttachments, in: liveDir) else {
            throw VersionedBackup.invalid("整库恢复写盘后校验未通过，请检查磁盘空间与目录权限，必要时可通过恢复前安全快照回滚。")
        }

        // 7. Disk state is 100% written and verified — now commit live in-memory state cleanly!
        dirtyDocumentIds.removeAll()
        removedDocumentIds.removeAll()
        dirtySessionIds.removeAll()
        removedSessionIds.removeAll()
        draftsDirty = false

        ideas = db.ideas
        projects = db.projects
        tasks = db.tasks
        documents = targetDocs
        settings = mergedSettings
        storageLoadError = nil
        isStorageWriteLocked = false
        mutationEpoch &+= 1
        return safetyURL
    }

    // MARK: - Sharded O(1) Serialized Persistence (workspace.json + documents/*.md + ai_sessions/*.json)

    private func strippedCoreSettings() -> AppSettings {
        var core = settings
        core.savedAISessions = []
        core.tempAIDrafts = []
        return core
    }

    func saveToDisk(immediate: Bool = false) {
        guard !isStorageWriteLocked else { return }
        workspaceSaveTask?.cancel()
        let workspace = ShardedWorkspaceFile(
            ideas: ideas,
            projects: projects,
            tasks: tasks,
            settings: strippedCoreSettings()
        )
        let wsURL = workspaceURL
        let gen = writeTracker.nextWorkspaceGen()
        let tracker = writeTracker

        if immediate {
            // Execute synchronously on the SAME serial ioQueue so NO stale async write can overtake it!
            ioQueue.sync {
                guard tracker.isLatestWorkspaceGen(gen) else { return }
                try? Self.writeWorkspaceAtomically(workspace, to: wsURL)
            }
            flushDirtyDocumentsSync()
            flushDirtySessionsSync()
            return
        }

        workspaceSaveTask = Task { [ioQueue, tracker] in
            try? await Task.sleep(nanoseconds: 320_000_000)
            guard !Task.isCancelled, tracker.isLatestWorkspaceGen(gen) else { return }
            ioQueue.async {
                guard tracker.isLatestWorkspaceGen(gen) else { return }
                try? Self.writeWorkspaceAtomically(workspace, to: wsURL)
            }
        }
    }

    /// Drains all pending debounced writes synchronously on the serial `ioQueue` (safe for shutdown & tests).
    func flushPendingWritesSync() {
        guard !isStorageWriteLocked else { return }
        saveToDisk(immediate: true)
        saveSecretsToDisk(immediate: true)
    }

    private nonisolated static func writeWorkspaceAtomically(_ workspace: ShardedWorkspaceFile, to wsURL: URL) throws {
        try FileManager.default.createDirectory(at: wsURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        try encoder.encode(workspace).write(to: wsURL, options: .atomic)
    }

    func saveDocumentShard(_ docId: UUID) {
        guard !isStorageWriteLocked else { return }
        removedDocumentIds.remove(docId)
        dirtyDocumentIds.insert(docId)
        scheduleDocumentFlush()
    }

    func deleteDocumentShard(_ docId: UUID) {
        guard !isStorageWriteLocked else { return }
        dirtyDocumentIds.remove(docId)
        removedDocumentIds.insert(docId)
        scheduleDocumentFlush()
    }

    private func scheduleDocumentFlush() {
        docSaveTask?.cancel()
        docSaveTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 280_000_000)
            guard !Task.isCancelled else { return }
            await MainActor.run { [weak self] in
                self?.flushDirtyDocumentsAsync()
            }
        }
    }

    private func flushDirtyDocumentsAsync() {
        guard !isStorageWriteLocked else { return }
        guard !dirtyDocumentIds.isEmpty || !removedDocumentIds.isEmpty else { return }
        let dir = documentsDirURL
        let dirtyDocs = documents.filter { dirtyDocumentIds.contains($0.id) }
        let removedIds = removedDocumentIds
        let indexEntries = documents.map { DocumentIndexEntry($0) }
        dirtyDocumentIds.removeAll()
        removedDocumentIds.removeAll()
        let gen = writeTracker.nextDocumentsGen()
        let tracker = writeTracker

        ioQueue.async {
            guard tracker.isLatestDocumentsGen(gen) else { return }
            Self.writeDocumentBatch(dir: dir, docs: dirtyDocs, removedIds: removedIds, indexEntries: indexEntries)
        }
    }

    private func flushDirtyDocumentsSync() {
        guard !isStorageWriteLocked else { return }
        docSaveTask?.cancel()
        guard !dirtyDocumentIds.isEmpty || !removedDocumentIds.isEmpty else { return }
        let dir = documentsDirURL
        let dirtyDocs = documents.filter { dirtyDocumentIds.contains($0.id) }
        let removedIds = removedDocumentIds
        let indexEntries = documents.map { DocumentIndexEntry($0) }
        dirtyDocumentIds.removeAll()
        removedDocumentIds.removeAll()
        let gen = writeTracker.nextDocumentsGen()
        let tracker = writeTracker

        ioQueue.sync {
            guard tracker.isLatestDocumentsGen(gen) else { return }
            Self.writeDocumentBatch(dir: dir, docs: dirtyDocs, removedIds: removedIds, indexEntries: indexEntries)
        }
    }

    private nonisolated static func writeDocumentBatch(
        dir: URL,
        docs: [MarkdownDocument],
        removedIds: Set<UUID>,
        indexEntries: [DocumentIndexEntry]
    ) {
        let fm = FileManager.default
        try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
        for doc in docs {
            let fileURL = dir.appendingPathComponent("\(doc.id.uuidString).md")
            try? doc.content.write(to: fileURL, atomically: true, encoding: .utf8)
        }
        for rid in removedIds {
            let fileURL = dir.appendingPathComponent("\(rid.uuidString).md")
            try? fm.removeItem(at: fileURL)
        }
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        if let idxData = try? encoder.encode(indexEntries) {
            try? idxData.write(to: dir.appendingPathComponent("index.json"), options: [.atomic])
        }
    }

    func saveAISessionShard(_ sessionId: UUID) {
        guard !isStorageWriteLocked else { return }
        removedSessionIds.remove(sessionId)
        dirtySessionIds.insert(sessionId)
        scheduleSessionFlush()
    }

    func deleteAISessionShard(_ sessionId: UUID) {
        guard !isStorageWriteLocked else { return }
        dirtySessionIds.remove(sessionId)
        removedSessionIds.insert(sessionId)
        scheduleSessionFlush()
    }

    func saveTempDraftsShard() {
        guard !isStorageWriteLocked else { return }
        draftsDirty = true
        scheduleSessionFlush()
    }

    private func scheduleSessionFlush() {
        sessionSaveTask?.cancel()
        sessionSaveTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 280_000_000)
            guard !Task.isCancelled else { return }
            await MainActor.run { [weak self] in
                self?.flushDirtySessionsAsync()
            }
        }
    }

    private func flushDirtySessionsAsync() {
        guard !isStorageWriteLocked else { return }
        guard !dirtySessionIds.isEmpty || !removedSessionIds.isEmpty || draftsDirty else { return }
        let dir = aiSessionsDirURL
        let dirtySessions = settings.savedAISessions.filter { dirtySessionIds.contains($0.id) }
        let removedIds = removedSessionIds
        let writeDrafts = draftsDirty
        let drafts = settings.tempAIDrafts
        let indexEntries = settings.savedAISessions.map {
            AISessionIndexEntry(
                id: $0.id,
                title: $0.title,
                category: $0.category,
                updatedAt: $0.updatedAt,
                messageCount: $0.messages.count
            )
        }
        dirtySessionIds.removeAll()
        removedSessionIds.removeAll()
        draftsDirty = false
        let gen = writeTracker.nextSessionsGen()
        let tracker = writeTracker

        ioQueue.async {
            guard tracker.isLatestSessionsGen(gen) else { return }
            Self.writeSessionBatch(
                dir: dir,
                sessions: dirtySessions,
                removedIds: removedIds,
                indexEntries: indexEntries,
                drafts: writeDrafts ? drafts : nil
            )
        }
    }

    private func flushDirtySessionsSync() {
        guard !isStorageWriteLocked else { return }
        sessionSaveTask?.cancel()
        guard !dirtySessionIds.isEmpty || !removedSessionIds.isEmpty || draftsDirty else { return }
        let dir = aiSessionsDirURL
        let dirtySessions = settings.savedAISessions.filter { dirtySessionIds.contains($0.id) }
        let removedIds = removedSessionIds
        let writeDrafts = draftsDirty
        let drafts = settings.tempAIDrafts
        let indexEntries = settings.savedAISessions.map {
            AISessionIndexEntry(
                id: $0.id,
                title: $0.title,
                category: $0.category,
                updatedAt: $0.updatedAt,
                messageCount: $0.messages.count
            )
        }
        dirtySessionIds.removeAll()
        removedSessionIds.removeAll()
        draftsDirty = false
        let gen = writeTracker.nextSessionsGen()
        let tracker = writeTracker

        ioQueue.sync {
            guard tracker.isLatestSessionsGen(gen) else { return }
            Self.writeSessionBatch(
                dir: dir,
                sessions: dirtySessions,
                removedIds: removedIds,
                indexEntries: indexEntries,
                drafts: writeDrafts ? drafts : nil
            )
        }
    }

    private nonisolated static func writeSessionBatch(
        dir: URL,
        sessions: [SavedAISession],
        removedIds: Set<UUID>,
        indexEntries: [AISessionIndexEntry],
        drafts: [TempAIDraft]?
    ) {
        let fm = FileManager.default
        try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        for session in sessions {
            let fileURL = dir.appendingPathComponent("\(session.id.uuidString).json")
            if let data = try? encoder.encode(session) {
                try? data.write(to: fileURL, options: [.atomic])
            }
        }
        for rid in removedIds {
            let fileURL = dir.appendingPathComponent("\(rid.uuidString).json")
            try? fm.removeItem(at: fileURL)
        }
        if let idxData = try? encoder.encode(indexEntries) {
            try? idxData.write(to: dir.appendingPathComponent("index.json"), options: [.atomic])
        }
        if let drafts, let dData = try? encoder.encode(drafts) {
            try? dData.write(to: dir.appendingPathComponent("drafts.json"), options: [.atomic])
        }
    }

    /// Strictly throwing shard writer for atomic, verified restores (zero swallowed `try?`).
    /// Writes `documents/` and `ai_sessions/` BEFORE `workspace.json` so a read-only sub-directory
    /// aborts before replacing the root workspace manifest.
    private nonisolated static func writeAllShardsStrict(
        to dir: URL,
        workspace: ShardedWorkspaceFile,
        docs: [MarkdownDocument],
        sessions: [SavedAISession],
        drafts: [TempAIDraft]
    ) throws {
        let fm = FileManager.default
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601

        try fm.createDirectory(at: dir, withIntermediateDirectories: true)

        // 1. Write documents/ shards + index.json + prune stale .md shards
        let docsDir = dir.appendingPathComponent("documents", isDirectory: true)
        try fm.createDirectory(at: docsDir, withIntermediateDirectories: true)
        for doc in docs {
            let fileURL = docsDir.appendingPathComponent("\(doc.id.uuidString).md")
            try doc.content.write(to: fileURL, atomically: true, encoding: .utf8)
        }
        let docEntries = docs.map { DocumentIndexEntry($0) }
        let docIdxData = try encoder.encode(docEntries)
        try docIdxData.write(to: docsDir.appendingPathComponent("index.json"), options: [.atomic])
        let validDocFiles = Set(docs.map { "\($0.id.uuidString).md" })
        for f in try fm.contentsOfDirectory(at: docsDir, includingPropertiesForKeys: nil) where f.pathExtension == "md" && !validDocFiles.contains(f.lastPathComponent) {
            try fm.removeItem(at: f)
        }

        // 2. Write ai_sessions/ shards + index.json + drafts.json + prune stale session shards
        let sessDir = dir.appendingPathComponent("ai_sessions", isDirectory: true)
        try fm.createDirectory(at: sessDir, withIntermediateDirectories: true)
        for session in sessions {
            let sData = try encoder.encode(session)
            try sData.write(to: sessDir.appendingPathComponent("\(session.id.uuidString).json"), options: [.atomic])
        }
        let sessionEntries = sessions.map {
            AISessionIndexEntry(
                id: $0.id,
                title: $0.title,
                category: $0.category,
                updatedAt: $0.updatedAt,
                messageCount: $0.messages.count
            )
        }
        let sessIdxData = try encoder.encode(sessionEntries)
        try sessIdxData.write(to: sessDir.appendingPathComponent("index.json"), options: [.atomic])
        let draftsData = try encoder.encode(drafts)
        try draftsData.write(to: sessDir.appendingPathComponent("drafts.json"), options: [.atomic])
        let validSessionFiles = Set(sessions.map { "\($0.id.uuidString).json" } + ["index.json", "drafts.json"])
        for f in try fm.contentsOfDirectory(at: sessDir, includingPropertiesForKeys: nil) where f.pathExtension == "json" && !validSessionFiles.contains(f.lastPathComponent) {
            try fm.removeItem(at: f)
        }

        // 3. Write workspace.json LAST once all child shards succeeded
        let wsData = try encoder.encode(workspace)
        try wsData.write(to: dir.appendingPathComponent("workspace.json"), options: [.atomic])
    }

    private nonisolated static func verifyMaterializedAttachments(_ expected: [String: Data], in dir: URL) -> Bool {
        for (relPath, bytes) in expected {
            guard let safeRel = BackupService.validatedAttachmentRelativePath(relPath) else { return false }
            let url = dir.appendingPathComponent(safeRel).standardizedFileURL
            guard let diskBytes = try? Data(contentsOf: url), diskBytes == bytes else { return false }
        }
        return true
    }

    private func writeAllShardsSync(to dir: URL) {
        guard !isStorageWriteLocked else { return }
        workspaceSaveTask?.cancel()
        docSaveTask?.cancel()
        sessionSaveTask?.cancel()
        dirtyDocumentIds.removeAll()
        removedDocumentIds.removeAll()
        dirtySessionIds.removeAll()
        removedSessionIds.removeAll()
        draftsDirty = false

        let workspace = ShardedWorkspaceFile(
            ideas: ideas,
            projects: projects,
            tasks: tasks,
            settings: strippedCoreSettings()
        )
        let docsCopy = documents
        let docEntries = docsCopy.map { DocumentIndexEntry($0) }
        let sessionsCopy = settings.savedAISessions
        let sessionEntries = sessionsCopy.map {
            AISessionIndexEntry(
                id: $0.id,
                title: $0.title,
                category: $0.category,
                updatedAt: $0.updatedAt,
                messageCount: $0.messages.count
            )
        }
        let draftsCopy = settings.tempAIDrafts

        // Bump all shard generations so any earlier queued async write on ioQueue is invalidated!
        let wsGen = writeTracker.nextWorkspaceGen()
        let docGen = writeTracker.nextDocumentsGen()
        let sessGen = writeTracker.nextSessionsGen()
        let tracker = writeTracker

        ioQueue.sync {
            let fm = FileManager.default
            try? fm.createDirectory(at: dir, withIntermediateDirectories: true)

            if tracker.isLatestWorkspaceGen(wsGen) {
                try? Self.writeWorkspaceAtomically(workspace, to: dir.appendingPathComponent("workspace.json"))
            }

            if tracker.isLatestDocumentsGen(docGen) {
                let docsDir = dir.appendingPathComponent("documents", isDirectory: true)
                Self.writeDocumentBatch(dir: docsDir, docs: docsCopy, removedIds: [], indexEntries: docEntries)
                // Clean up orphan .md shards whose doc IDs no longer exist (e.g. after rollback/permanent delete)
                let validDocFiles = Set(docsCopy.map { "\($0.id.uuidString).md" })
                if let existing = try? fm.contentsOfDirectory(at: docsDir, includingPropertiesForKeys: nil) {
                    for f in existing where f.pathExtension == "md" && !validDocFiles.contains(f.lastPathComponent) {
                        try? fm.removeItem(at: f)
                    }
                }
            }

            if tracker.isLatestSessionsGen(sessGen) {
                let sessDir = dir.appendingPathComponent("ai_sessions", isDirectory: true)
                Self.writeSessionBatch(dir: sessDir, sessions: sessionsCopy, removedIds: [], indexEntries: sessionEntries, drafts: draftsCopy)
            }
        }
    }

    /// Strict full-shard verification checking workspace.json + EVERY document .md body + EVERY AI session + drafts.
    private func verifyShardedDirectory(
        at dir: URL,
        expectedIdeasCount: Int,
        expectedProjectsCount: Int,
        expectedTasksCount: Int,
        expectedDocs: [MarkdownDocument],
        expectedSessions: [SavedAISession],
        expectedDrafts: [TempAIDraft]
    ) -> Bool {
        let fm = FileManager.default
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601

        // 1. Verify workspace.json
        let wsURL = dir.appendingPathComponent("workspace.json")
        guard let wsData = try? Data(contentsOf: wsURL),
              let ws = try? decoder.decode(ShardedWorkspaceFile.self, from: wsData),
              ws.ideas.count == expectedIdeasCount,
              ws.projects.count == expectedProjectsCount,
              ws.tasks.count == expectedTasksCount else {
            return false
        }

        // 2. Verify documents/index.json AND every single documents/<id>.md body
        let docsDir = dir.appendingPathComponent("documents", isDirectory: true)
        let docIdxURL = docsDir.appendingPathComponent("index.json")
        guard let docIdxData = try? Data(contentsOf: docIdxURL),
              let docEntries = try? decoder.decode([DocumentIndexEntry].self, from: docIdxData),
              docEntries.count == expectedDocs.count else {
            return false
        }
        for doc in expectedDocs {
            let mdURL = docsDir.appendingPathComponent("\(doc.id.uuidString).md")
            guard fm.fileExists(atPath: mdURL.path),
                  let diskContent = try? String(contentsOf: mdURL, encoding: .utf8),
                  diskContent == doc.content else {
                return false
            }
        }

        // 3. Verify ai_sessions/index.json AND every single ai_sessions/<id>.json + drafts.json
        let sessDir = dir.appendingPathComponent("ai_sessions", isDirectory: true)
        let sessIdxURL = sessDir.appendingPathComponent("index.json")
        guard let sessIdxData = try? Data(contentsOf: sessIdxURL),
              let sessEntries = try? decoder.decode([AISessionIndexEntry].self, from: sessIdxData),
              sessEntries.count == expectedSessions.count else {
            return false
        }
        for session in expectedSessions {
            let sURL = sessDir.appendingPathComponent("\(session.id.uuidString).json")
            guard let sData = try? Data(contentsOf: sURL),
                  let diskSession = try? decoder.decode(SavedAISession.self, from: sData),
                  diskSession.id == session.id,
                  diskSession.messages.count == session.messages.count else {
                return false
            }
        }
        let draftsURL = sessDir.appendingPathComponent("drafts.json")
        guard let draftsData = try? Data(contentsOf: draftsURL),
              let diskDrafts = try? decoder.decode([TempAIDraft].self, from: draftsData),
              diskDrafts.count == expectedDrafts.count else {
            return false
        }

        return true
    }

    private func preserveCorruptedCopy(of fileURL: URL) {
        let fm = FileManager.default
        guard fm.fileExists(atPath: fileURL.path) else { return }
        let df = DateFormatter()
        df.locale = Locale(identifier: "en_US_POSIX")
        df.dateFormat = "yyyyMMdd-HHmmss"
        let base = fileURL.deletingPathExtension().lastPathComponent
        let ext = fileURL.pathExtension
        let backupName = "\(base).corrupted-\(df.string(from: Date())).\(ext.isEmpty ? "bak" : ext)"
        let backupURL = fileURL.deletingLastPathComponent().appendingPathComponent(backupName)
        if !fm.fileExists(atPath: backupURL.path) {
            try? fm.copyItem(at: fileURL, to: backupURL)
        }
    }

    private func loadFromDisk() -> DiskLoadOutcome {
        let fm = FileManager.default
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601

        // 1. Primary Sharded v2 Load (`workspace.json` + `documents/*.md` + `ai_sessions/*.json`)
        if fm.fileExists(atPath: workspaceURL.path) {
            guard let wsData = try? Data(contentsOf: workspaceURL),
                  let ws = try? decoder.decode(ShardedWorkspaceFile.self, from: wsData) else {
                preserveCorruptedCopy(of: workspaceURL)
                return .corrupted("workspace.json 读取或解析失败，已保留原文件与损坏副本，拒绝以空数据覆盖。")
            }

            // Hydrate standalone .md documents strictly (NEVER wipe documents if index or shard fails to read)
            let docIdxURL = documentsDirURL.appendingPathComponent("index.json")
            var loadedDocs: [MarkdownDocument] = []
            if fm.fileExists(atPath: docIdxURL.path) {
                guard let idxData = try? Data(contentsOf: docIdxURL),
                      let entries = try? decoder.decode([DocumentIndexEntry].self, from: idxData) else {
                    preserveCorruptedCopy(of: docIdxURL)
                    return .corrupted("documents/index.json 解析失败，已进入只读保护模式以避免覆盖文档库。")
                }
                for entry in entries {
                    let mdURL = documentsDirURL.appendingPathComponent("\(entry.id.uuidString).md")
                    guard fm.fileExists(atPath: mdURL.path),
                          let content = try? String(contentsOf: mdURL, encoding: .utf8) else {
                        return .corrupted("文档分片 documents/\(entry.id.uuidString).md 缺失或无法读取（《\(entry.title)》），已进入只读保护模式。")
                    }
                    loadedDocs.append(
                        MarkdownDocument(
                            id: entry.id,
                            title: entry.title,
                            content: content,
                            createdAt: entry.createdAt,
                            updatedAt: entry.updatedAt,
                            isDeleted: entry.isDeleted,
                            deletedAt: entry.deletedAt,
                            autoProjectId: entry.autoProjectId
                        )
                    )
                }
            } else if let existingMds = try? fm.contentsOfDirectory(at: documentsDirURL, includingPropertiesForKeys: nil),
                      existingMds.contains(where: { $0.pathExtension.lowercased() == "md" }) {
                return .corrupted("检测到 documents/ 目录下存在 .md 文档分片但缺少 index.json，已进入只读保护模式。")
            }

            // Hydrate AI sessions strictly
            var loadedSettings = ws.settings
            let sessIdxURL = aiSessionsDirURL.appendingPathComponent("index.json")
            if fm.fileExists(atPath: sessIdxURL.path) {
                guard let idxData = try? Data(contentsOf: sessIdxURL),
                      let entries = try? decoder.decode([AISessionIndexEntry].self, from: idxData) else {
                    preserveCorruptedCopy(of: sessIdxURL)
                    return .corrupted("ai_sessions/index.json 解析失败，已进入只读保护模式以避免丢失历史会话。")
                }
                var sessions: [SavedAISession] = []
                for entry in entries {
                    let sURL = aiSessionsDirURL.appendingPathComponent("\(entry.id.uuidString).json")
                    guard let sData = try? Data(contentsOf: sURL),
                          let full = try? decoder.decode(SavedAISession.self, from: sData) else {
                        return .corrupted("AI 会话分片 ai_sessions/\(entry.id.uuidString).json 缺失或解析失败，已进入只读保护模式。")
                    }
                    sessions.append(full)
                }
                loadedSettings.savedAISessions = sessions
            }

            let draftsURL = aiSessionsDirURL.appendingPathComponent("drafts.json")
            if fm.fileExists(atPath: draftsURL.path) {
                guard let dData = try? Data(contentsOf: draftsURL),
                      let rawDrafts = try? decoder.decode([TempAIDraft].self, from: dData) else {
                    preserveCorruptedCopy(of: draftsURL)
                    return .corrupted("ai_sessions/drafts.json 解析失败，已进入只读保护模式。")
                }
                let cutoff = Date().addingTimeInterval(-86400)
                loadedSettings.tempAIDrafts = rawDrafts.filter { $0.createdAt >= cutoff }
            }

            ideas = ws.ideas
            projects = ws.projects
            tasks = ws.tasks
            documents = loadedDocs
            settings = loadedSettings
            fetchedAIModels = loadedSettings.cachedFetchedModels
            selectedDocumentId = activeDocuments.first?.id
            return .loaded
        }

        // 2. Seamless One-Time Auto-Upgrade from Legacy Single-File `database.json` -> Sharded v2
        //    STRICT RULE: Verify EVERY shard (workspace + every .md doc body + every AI session + drafts)
        //    before retiring database.json into legacy_backup/!
        if fm.fileExists(atPath: legacyDatabaseURL.path) {
            guard let data = try? Data(contentsOf: legacyDatabaseURL),
                  let db = try? decoder.decode(PersistedDatabase.self, from: data) else {
                preserveCorruptedCopy(of: legacyDatabaseURL)
                return .corrupted("旧版数据库 database.json 读取或解析失败，已保留原文件并进入只读保护模式。")
            }

            ideas = db.ideas
            projects = db.projects
            tasks = db.tasks
            documents = db.documents
            settings = db.settings
            fetchedAIModels = db.settings.cachedFetchedModels
            selectedDocumentId = activeDocuments.first?.id

            writeAllShardsSync(to: dataDirectoryURL)

            let fullVerified = verifyShardedDirectory(
                at: dataDirectoryURL,
                expectedIdeasCount: ideas.count,
                expectedProjectsCount: projects.count,
                expectedTasksCount: tasks.count,
                expectedDocs: documents,
                expectedSessions: settings.savedAISessions,
                expectedDrafts: settings.tempAIDrafts
            )
            if fullVerified {
                // Move legacy database.json into legacy_backup/ instead of hard-deleting immediately
                let backupDir = dataDirectoryURL.appendingPathComponent("legacy_backup", isDirectory: true)
                try? fm.createDirectory(at: backupDir, withIntermediateDirectories: true)
                let df = DateFormatter()
                df.locale = Locale(identifier: "en_US_POSIX")
                df.dateFormat = "yyyyMMdd-HHmmss"
                let archivedURL = backupDir.appendingPathComponent("database.v1.\(df.string(from: Date())).json")
                if (try? fm.moveItem(at: legacyDatabaseURL, to: archivedURL)) == nil {
                    // Fallback copy + verify before removing legacy path
                    if (try? fm.copyItem(at: legacyDatabaseURL, to: archivedURL)) != nil {
                        try? fm.removeItem(at: legacyDatabaseURL)
                    }
                }
                return .loaded
            } else {
                return .corrupted("旧库升级分片校验未通过，已完整保留原 database.json 并进入只读保护模式。")
            }
        }

        // 3. Detect orphaned shards when workspace.json & database.json are missing
        let hasOrphanDocs = ((try? fm.contentsOfDirectory(at: documentsDirURL, includingPropertiesForKeys: nil)) ?? [])
            .contains { $0.pathExtension.lowercased() == "md" || $0.lastPathComponent == "index.json" }
        let hasOrphanSessions = ((try? fm.contentsOfDirectory(at: aiSessionsDirURL, includingPropertiesForKeys: nil)) ?? [])
            .contains { $0.pathExtension.lowercased() == "json" }
        if hasOrphanDocs || hasOrphanSessions {
            return .corrupted("目录中存在已有文档或会话分片，但缺少 workspace.json，已进入只读保护模式以避免数据被覆盖。")
        }

        return .emptyDirectory
    }

    func seedDemoData() {
        let now = Date()
        let cal = Calendar.current
        func hoursAgo(_ h: Double) -> Date { now.addingTimeInterval(-h * 3600) }
        func daysAgo(_ d: Int) -> Date { cal.date(byAdding: .day, value: -d, to: now) ?? now }

        // 1. Markdown Documents (Single Source of Truth)
        let docMiniGame = MarkdownDocument(
            title: "小游戏玩法草案",
            content: """
            # 微信小游戏 · 核心玩法草案

            > 目标：打造一款单局 90 秒、手感清脆、适合碎片时间随手玩两局的轻策略合成消除小游戏。

            ## 1. 核心循环（Core Loop）
            - **落子与连击**：点击或滑动合并同色元素，触发连锁震动与清脆音效反馈
            - **轻肉鸽增益**：每 3 波弹出 3 选 1 道具卡，降低后期重复感
            - **每日挑战榜**：依托微信好友链展示简洁比分卡片，不强迫分享

            ## 2. 上线前关键清单
            - [x] 完成核心消除手感原型
            - [ ] 微信主体认证与小游戏类目审核
            - [ ] 接入首屏渐进加载（首包控制在 4MB 以内）
            - [ ] 补齐 8 组高辨识度拟音素材

            ## 3. 审核注意事项
            1. 隐私保护指引需在进入游戏前明示
            2. 昵称与头像获取改用官方 `chooseAvatar` 能力
            3. 适龄提示图标置于登录页左下角
            """,
            createdAt: daysAgo(6),
            updatedAt: hoursAgo(3)
        )

        let docBlogDesign = MarkdownDocument(
            title: "极简排版与色彩规范",
            content: """
            # 个人独立博客 · 视觉与排版规范

            ## 色彩体系
            - **纸感画布**：`#F6F5F0`（减少长时间阅读的刺眼感）
            - **正文墨色**：`#1C1917`，行高 `1.75`，中文段间距 `1.1em`
            - **强调色**：克制使用钴蓝 `#3B5BDB` 作为链接与聚焦态

            ## 页面结构
            - 顶部保持单行极简导航：文章 / 项目 / 随记 / RSS
            - 文章页支持自动目录悬浮与代码块一键复制
            - 移动端与桌面端统一使用系统无衬线 + 等宽数字字体
            """,
            createdAt: daysAgo(9),
            updatedAt: daysAgo(1)
        )

        let docNASPlan = MarkdownDocument(
            title: "NAS + R2 异地冷备架构笔记",
            content: """
            # 家庭 NAS 自动化备份方案

            ## 3-2-1 备份原则落地
            - **本地主存储**：Mac 个人资料库 + 家庭 NAS RAID1
            - **云端多版本冷备**：Cloudflare R2（无出口流量费，支持对象版本）
            - **加密策略**：采用 Restic 端到端加密，密钥仅存入 macOS 钥匙串与纸质应急卡片

            ## 定时任务
            ```bash
            restic -r s3:https://r2.example.com/shinian-backup backup ~/Documents --keep-daily 14 --keep-weekly 8
            ```
            """,
            createdAt: daysAgo(12),
            updatedAt: daysAgo(2)
        )

        documents = [docMiniGame, docBlogDesign, docNASPlan]

        // 2. Projects
        let projMiniGame = Project(
            name: "制作微信小游戏",
            summary: "轻量解压向微信小游戏，从玩法原型到上线全流程跟进。",
            resumeNote: "微信主体资料已上传，今天查看小程序审核状态；同时把核心消除第 3 关的连锁音效调顺。",
            category: "独立开发",
            color: .indigo,
            icon: "gamecontroller.fill",
            isPinned: true,
            linkedDocumentIds: [docMiniGame.id],
            createdAt: daysAgo(6),
            updatedAt: hoursAgo(1)
        )

        let projBlog = Project(
            name: "个人独立博客改版",
            summary: "重构个人博客排版、深色模式与静态 RSS 输出。",
            resumeNote: "深色模式字体对比度已调好，下次把 RSS 订阅源与年份归档页接上。",
            category: "独立开发",
            color: .teal,
            icon: "text.book.closed.fill",
            isPinned: true,
            linkedDocumentIds: [docBlogDesign.id],
            createdAt: daysAgo(10),
            updatedAt: hoursAgo(5)
        )

        let projNAS = Project(
            name: "家庭 NAS 自动化备份",
            summary: "搭建 R2 异地多版本加密增量备份，保障本地资料库灾备安全。",
            resumeNote: "R2 Bucket 权限已验证通过，下次测试大附件排除规则与恢复演练。",
            category: "生活",
            color: .amber,
            icon: "externaldrive.badge.icloud",
            isPinned: false,
            linkedDocumentIds: [docNASPlan.id],
            createdAt: daysAgo(14),
            updatedAt: daysAgo(1)
        )

        let deletedOldProj = Project(
            name: "旧版周报生成脚本",
            summary: "早期实验性脚本，已由新工作流替代。",
            resumeNote: "",
            color: .coral,
            icon: "terminal.fill",
            isPinned: false,
            createdAt: daysAgo(25),
            updatedAt: daysAgo(2),
            isDeleted: true,
            deletedAt: daysAgo(2)
        )

        projects = [projMiniGame, projBlog, projNAS, deletedOldProj]

        // 3. Tasks (Including PRD's concrete WeChat Mini Game flow!)
        let todayNine = cal.date(bySettingHour: 9, minute: 30, second: 0, of: now) ?? now
        let todayTwo = cal.date(bySettingHour: 14, minute: 0, second: 0, of: now) ?? now

        let t1 = TaskCard(
            projectId: projMiniGame.id,
            title: "注册小程序",
            column: .inProgress,
            isWaiting: true,
            followUpDate: todayNine,
            waitingReason: "已提交营业执照与小游戏类目资料，等待微信官方审核",
            createdAt: daysAgo(5),
            updatedAt: hoursAgo(4),
            timeline: [
                TimelineEntry(timestamp: daysAgo(2), kind: .followUpChange, content: "已提交，等待微信审核，约今天再查一次进度", detail: "跟进日期 → 今天"),
                TimelineEntry(timestamp: daysAgo(2), kind: .statusChange, content: "状态变更为「等待中」", detail: "从「进行中」移入"),
                TimelineEntry(timestamp: daysAgo(4), kind: .note, content: "补齐个人开发者主体实名与隐私协议说明"),
                TimelineEntry(timestamp: daysAgo(5), kind: .created, content: "把「制作微信小游戏」转为项目，新建「注册小程序」")
            ]
        )

        let t2 = TaskCard(
            projectId: projMiniGame.id,
            title: "调优核心消除手感与连锁音效",
            column: .inProgress,
            followUpDate: DateHelper.daysFromNow(2, hour: 10),
            createdAt: daysAgo(4),
            updatedAt: hoursAgo(2),
            timeline: [
                TimelineEntry(timestamp: hoursAgo(2), kind: .note, content: "连击缓动曲线改为 spring(0.28, 0.72)，手感明显利落很多"),
                TimelineEntry(timestamp: daysAgo(3), kind: .statusChange, content: "状态变更为「进行中」", detail: "从「待做」移入")
            ]
        )

        let t3 = TaskCard(
            projectId: projMiniGame.id,
            title: "绘制主界面像素风图标与启动图",
            column: .inProgress,
            createdAt: daysAgo(3),
            updatedAt: hoursAgo(6),
            timeline: [
                TimelineEntry(timestamp: hoursAgo(6), kind: .note, content: "完成 3 套配色初稿，偏暖象牙底色对比度最舒服")
            ]
        )

        let t4 = TaskCard(
            projectId: projMiniGame.id,
            title: "接入微信好友排行与轻分享卡片",
            column: .todo,
            createdAt: daysAgo(3),
            updatedAt: daysAgo(2),
            timeline: [
                TimelineEntry(timestamp: daysAgo(3), kind: .created, content: "创建任务并放入「待做」")
            ]
        )

        let t5 = TaskCard(
            projectId: projMiniGame.id,
            title: "首包体积瘦身至 4MB 以内",
            column: .todo,
            createdAt: daysAgo(2),
            updatedAt: daysAgo(2),
            timeline: [
                TimelineEntry(timestamp: daysAgo(2), kind: .created, content: "音频改用分包按需下载，贴图压缩为 WebP")
            ]
        )

        let t6 = TaskCard(
            projectId: projMiniGame.id,
            title: "完成立项与 3 款头部竞品拆解",
            column: .done,
            createdAt: daysAgo(6),
            updatedAt: daysAgo(4),
            timeline: [
                TimelineEntry(timestamp: daysAgo(4), kind: .statusChange, content: "状态变更为「已完成」", detail: "核心结论已沉淀至《小游戏玩法草案》")
            ]
        )

        // Blog project tasks
        let t7 = TaskCard(
            projectId: projBlog.id,
            title: "确认自定义域名 DNS 与 HTTPS 证书生效",
            column: .inProgress,
            isWaiting: true,
            followUpDate: todayTwo,
            waitingReason: "已切至 Cloudflare 解析，等待全球传播与证书签发",
            createdAt: daysAgo(3),
            updatedAt: hoursAgo(8),
            timeline: [
                TimelineEntry(timestamp: daysAgo(1), kind: .followUpChange, content: "已更新 NS 记录，约今天下午复查证书状态", detail: "跟进日期 → 今天"),
                TimelineEntry(timestamp: daysAgo(1), kind: .statusChange, content: "状态变更为「等待中」", detail: "从「进行中」移入")
            ]
        )

        let t8 = TaskCard(
            projectId: projBlog.id,
            title: "补齐 RSS 全文订阅与年份归档页",
            column: .inProgress,
            followUpDate: DateHelper.daysFromNow(3, hour: 10),
            createdAt: daysAgo(4),
            updatedAt: hoursAgo(5),
            timeline: [
                TimelineEntry(timestamp: hoursAgo(5), kind: .note, content: "Atom feed XML 模板已跑通，待验证中文摘要转义")
            ]
        )

        let t9 = TaskCard(
            projectId: projBlog.id,
            title: "重构浅色/深色模式阅读排版",
            column: .done,
            createdAt: daysAgo(8),
            updatedAt: daysAgo(2),
            timeline: [
                TimelineEntry(timestamp: daysAgo(2), kind: .statusChange, content: "状态变更为「已完成」")
            ]
        )

        // NAS project tasks
        let t10 = TaskCard(
            projectId: projNAS.id,
            title: "验证 Restic 增量快照单文件恢复流程",
            column: .todo,
            followUpDate: DateHelper.daysFromNow(1, hour: 10),
            createdAt: daysAgo(3),
            updatedAt: daysAgo(1),
            timeline: [
                TimelineEntry(timestamp: daysAgo(1), kind: .note, content: "准备先模拟损坏一篇测试 Markdown，验证历史恢复")
            ]
        )

        let t11 = TaskCard(
            projectId: projNAS.id,
            title: "配置 Cloudflare R2 Bucket 与独立只写 Token",
            column: .done,
            createdAt: daysAgo(7),
            updatedAt: daysAgo(3),
            timeline: [
                TimelineEntry(timestamp: daysAgo(3), kind: .statusChange, content: "状态变更为「已完成」")
            ]
        )

        tasks = [t1, t2, t3, t4, t5, t6, t7, t8, t9, t10, t11]

        // 4. Ideas
        let idea1 = Idea(
            content: "做一个常驻菜单栏的极简番茄钟，结束时自动渐弱环境白噪音",
            notes: "不需要复杂统计报表，只要轻轻一点就开始 25 分钟专注，结束后用很柔和的木鱼/雨声淡出提示。",
            tags: ["Mac小工具", "专注"],
            createdAt: hoursAgo(5),
            updatedAt: hoursAgo(5)
        )

        let idea2 = Idea(
            content: "整理一套按季节和出行天数自动筛选的轻量化旅行打包清单",
            notes: "每次出门都在重复检查充电头、转接头、证件和常用药，希望做成可勾选并复用的清单模板。",
            tags: ["生活效率"],
            createdAt: daysAgo(2),
            updatedAt: daysAgo(2)
        )

        let idea3 = Idea(
            content: "把喜欢的播客片段离线转文字，自动沉淀成带时间戳的 Markdown 卡片",
            notes: "优先考虑本地 Whisper 模型，零云端成本，长途飞行也能整理灵感。",
            tags: ["知识管理", "AI"],
            createdAt: daysAgo(5),
            updatedAt: daysAgo(4)
        )

        let idea4 = Idea(
            content: "制作一款碎片时间 90 秒一局的解压微信小游戏",
            notes: "已转为正式项目推进，保留原始灵感与《小游戏玩法草案》关联。",
            tags: ["独立开发", "游戏"],
            linkedDocumentIds: [docMiniGame.id],
            convertedProjectId: projMiniGame.id,
            createdAt: daysAgo(7),
            updatedAt: daysAgo(6)
        )

        ideas = [idea1, idea2, idea3, idea4]
        selectedDocumentId = docMiniGame.id
    }
}
