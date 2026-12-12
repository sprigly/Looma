import Foundation
import AppKit
import SwiftUI

// MARK: - GitHub Release Models

struct GitHubReleaseAsset: Equatable, Sendable {
    let name: String
    let downloadURL: URL
    let size: Int64
    let contentType: String
}

struct GitHubReleaseInfo: Identifiable, Equatable, Sendable {
    let tagName: String
    let normalizedVersion: String
    let title: String
    let releaseNotes: String
    let publishedAt: Date?
    let htmlURL: URL
    let isPrerelease: Bool
    let dmgAsset: GitHubReleaseAsset?

    var id: String { tagName }

    var displayVersion: String {
        "v\(normalizedVersion)"
    }
}

enum AppUpdateStatus: Equatable {
    case idle
    case checking
    case upToDate(checkedAt: Date)
    case available(GitHubReleaseInfo)
    case failed(String)
}

enum AppUpdateDownloadState: Equatable {
    case idle
    case downloading(progress: Double, downloadedBytes: Int64, totalBytes: Int64)
    case preparing(String)
    case readyToRestart(stagedAppURL: URL, targetAppURL: URL, stagingDirURL: URL, displayVersion: String)
    case downloadedDMG(fileURL: URL)
    case failed(String)
}

// MARK: - Pure GitHub Release Update Service (Zero Third-Party Dependencies)

enum AppUpdateError: LocalizedError, Equatable {
    case invalidRepository
    case networkError(String)
    case rateLimited
    case invalidResponse
    case noReleaseAsset
    case unsafeDownloadURL
    case mountFailed(String)
    case invalidAppBundle(String)
    case installPreparationFailed(String)

    var errorDescription: String? {
        switch self {
        case .invalidRepository:
            return "未配置有效的 GitHub 仓库地址。"
        case .networkError(let msg):
            return "无法连接 GitHub：\(msg)"
        case .rateLimited:
            return "GitHub API 访问达到频率限制，请稍后再试或直接前往 GitHub 查看。"
        case .invalidResponse:
            return "无法解析 GitHub 发布信息，请稍后重试。"
        case .noReleaseAsset:
            return "当前版本未附带安装包，请前往 GitHub 页面下载。"
        case .unsafeDownloadURL:
            return "下载地址校验未通过，已取消下载。"
        case .mountFailed(let detail):
            return "挂载安装包失败：\(detail)"
        case .invalidAppBundle(let detail):
            return "新版应用完整性校验未通过：\(detail)"
        case .installPreparationFailed(let detail):
            return "准备更新失败：\(detail)"
        }
    }
}

enum AppUpdateService {

    static let expectedBundleIdentifier = "com.looma.macos"
    static let expectedExecutableName = "Looma"

    /// Compare two version strings (supports `v1.10.0`, `2.0.0`, `2.0`, `2.0.0-beta.1`).
    /// Stable releases always rank higher than prereleases of the same numeric core.
    static func compareVersions(_ lhs: String, _ rhs: String) -> ComparisonResult {
        let a = parseVersion(lhs)
        let b = parseVersion(rhs)

        let maxCount = max(a.core.count, b.core.count)
        for i in 0..<maxCount {
            let av = i < a.core.count ? a.core[i] : 0
            let bv = i < b.core.count ? b.core[i] : 0
            if av < bv { return .orderedAscending }
            if av > bv { return .orderedDescending }
        }

        switch (a.prerelease, b.prerelease) {
        case (nil, nil):
            return .orderedSame
        case (nil, .some):
            return .orderedDescending
        case (.some, nil):
            return .orderedAscending
        case (.some(let ap), .some(let bp)):
            return comparePrerelease(ap, bp)
        }
    }

    static func isNewerVersion(_ candidate: String, than current: String) -> Bool {
        compareVersions(candidate, current) == .orderedDescending
    }

    static func normalizeVersionTag(_ raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        let withoutPrefix = (trimmed.hasPrefix("v") || trimmed.hasPrefix("V")) ? String(trimmed.dropFirst()) : trimmed
        let parsed = parseVersion(withoutPrefix)
        let core: String
        switch parsed.core.count {
        case 0:
            return withoutPrefix
        case 1:
            core = "\(parsed.core[0]).0.0"
        case 2:
            core = "\(parsed.core[0]).\(parsed.core[1]).0"
        default:
            core = parsed.core.prefix(3).map(String.init).joined(separator: ".")
        }
        if let pre = parsed.prerelease, !pre.isEmpty {
            return "\(core)-\(pre)"
        }
        return core
    }

    static func isTrustedGitHubDownloadURL(_ url: URL) -> Bool {
        guard url.scheme?.lowercased() == "https",
              let host = url.host?.lowercased() else {
            return false
        }
        return host == "github.com"
            || host == "api.github.com"
            || host == "objects.githubusercontent.com"
            || host.hasSuffix(".githubusercontent.com")
    }

    // MARK: - In-Place Self-Update Verification & Staging (Codex-Style Restart-to-Update)

    /// Resolves a writable destination `.app` URL for in-place replacement.
    /// Returns `nil` when neither the running app directory nor `/Applications` is writable (triggers DMG fallback).
    static func resolveWritableInstallTarget(
        currentBundleURL: URL = Bundle.main.bundleURL,
        fileManager: FileManager = .default
    ) -> URL? {
        let standardized = currentBundleURL.standardizedFileURL
        if standardized.pathExtension.lowercased() == "app",
           !standardized.path.hasPrefix("/Volumes/"),
           !standardized.path.contains("/AppTranslocation/") {
            let parentDir = standardized.deletingLastPathComponent()
            if fileManager.isWritableFile(atPath: parentDir.path) {
                return standardized
            }
        }
        let applicationsDir = URL(fileURLWithPath: "/Applications", isDirectory: true)
        if fileManager.isWritableFile(atPath: applicationsDir.path) {
            return applicationsDir.appendingPathComponent("拾光 · Looma.app", isDirectory: true)
        }
        return nil
    }

    /// Validates that a `.app` bundle matches Looma's bundle identifier, executable, and optional strict codesign.
    static func validateAppBundle(at appURL: URL, verifyCodeSign: Bool = true, expectedVersion: String? = nil) throws {
        let fm = FileManager.default
        let infoPlistURL = appURL.appendingPathComponent("Contents/Info.plist")
        guard let plistData = try? Data(contentsOf: infoPlistURL),
              let plist = try? PropertyListSerialization.propertyList(from: plistData, format: nil) as? [String: Any] else {
            throw AppUpdateError.invalidAppBundle("缺少有效的 Info.plist")
        }
        let bundleId = (plist["CFBundleIdentifier"] as? String) ?? ""
        let execName = (plist["CFBundleExecutable"] as? String) ?? ""
        guard bundleId == expectedBundleIdentifier else {
            throw AppUpdateError.invalidAppBundle("Bundle ID 不匹配（\(bundleId)）")
        }
        guard execName == expectedExecutableName else {
            throw AppUpdateError.invalidAppBundle("可执行文件名不匹配（\(execName)）")
        }
        if let expectedVersion, (plist["CFBundleShortVersionString"] as? String) != expectedVersion {
            throw AppUpdateError.invalidAppBundle("安装包版本与所选版本 \(expectedVersion) 不一致")
        }
        let execURL = appURL.appendingPathComponent("Contents/MacOS/\(execName)")
        guard fm.isExecutableFile(atPath: execURL.path) else {
            throw AppUpdateError.invalidAppBundle("缺少可执行主程序")
        }
        if verifyCodeSign {
            let result = runProcess("/usr/bin/codesign", arguments: ["--verify", "--deep", "--strict", appURL.path])
            if result.status != 0 {
                throw AppUpdateError.invalidAppBundle("签名校验未通过：\(result.stderr.isEmpty ? "exit \(result.status)" : result.stderr)")
            }
        }
    }

    /// Silently mounts a downloaded `.dmg` (`-nobrowse`), validates `拾光 · Looma.app`, copies it via `ditto`
    /// into a same-filesystem staging folder next to `targetAppURL`, strips quarantine, and cleanly unmounts the DMG.
    static func stageAppFromDMG(
        dmgURL: URL,
        targetAppURL: URL,
        expectedVersion: String
    ) throws -> (stagedAppURL: URL, stagingDirURL: URL) {
        let fm = FileManager.default
        let mountDir = fm.temporaryDirectory.appendingPathComponent("looma-mount-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: mountDir, withIntermediateDirectories: true)

        defer {
            _ = runProcess("/usr/bin/hdiutil", arguments: ["detach", mountDir.path, "-force", "-quiet"])
            try? fm.removeItem(at: mountDir)
        }

        let attach = runProcess(
            "/usr/bin/hdiutil",
            arguments: ["attach", dmgURL.path, "-mountpoint", mountDir.path, "-nobrowse", "-readonly", "-noverify", "-quiet"]
        )
        guard attach.status == 0 else {
            throw AppUpdateError.mountFailed(attach.stderr.isEmpty ? "hdiutil exit \(attach.status)" : attach.stderr)
        }

        let entries = (try? fm.contentsOfDirectory(at: mountDir, includingPropertiesForKeys: nil)) ?? []
        guard let mountedAppURL = entries.first(where: { $0.pathExtension.lowercased() == "app" }) else {
            throw AppUpdateError.invalidAppBundle("DMG 内未找到 .app 应用包")
        }

        try validateAppBundle(at: mountedAppURL, expectedVersion: expectedVersion)

        let targetParent = targetAppURL.deletingLastPathComponent()
        let stagingDir = targetParent.appendingPathComponent(".looma-update-stage-\(UUID().uuidString)", isDirectory: true)
        let stagedAppURL = stagingDir.appendingPathComponent(targetAppURL.lastPathComponent, isDirectory: true)
        try fm.createDirectory(at: stagingDir, withIntermediateDirectories: true)

        let copy = runProcess("/usr/bin/ditto", arguments: [mountedAppURL.path, stagedAppURL.path])
        guard copy.status == 0 else {
            try? fm.removeItem(at: stagingDir)
            throw AppUpdateError.installPreparationFailed(copy.stderr.isEmpty ? "ditto exit \(copy.status)" : copy.stderr)
        }

        // Remove quarantine attribute on staged bundle so relaunch opens smoothly
        _ = runProcess("/usr/bin/xattr", arguments: ["-dr", "com.apple.quarantine", stagedAppURL.path])

        do {
            try validateAppBundle(at: stagedAppURL, expectedVersion: expectedVersion)
        } catch {
            try? fm.removeItem(at: stagingDir)
            throw error
        }

        return (stagedAppURL, stagingDir)
    }

    /// Generates the detached POSIX shell helper script that waits for the running app PID to exit,
    /// atomically swaps the staged `.app` into place (with automatic rollback on error), and relaunches Looma.
    static let atomicSwapAndRelaunchScript: String = """
    OLD_PID="$1"
    STAGED_APP="$2"
    TARGET_APP="$3"
    STAGING_DIR="$4"
    BACKUP_APP="${TARGET_APP}.looma-updating-backup"

    i=0
    while kill -0 "$OLD_PID" 2>/dev/null && [ "$i" -lt 200 ]; do
      sleep 0.1
      i=$((i + 1))
    done

    rm -rf "$BACKUP_APP"
    if [ -d "$TARGET_APP" ]; then
      if ! mv "$TARGET_APP" "$BACKUP_APP"; then
        exit 1
      fi
    fi

    if mv "$STAGED_APP" "$TARGET_APP"; then
      rm -rf "$BACKUP_APP" "$STAGING_DIR"
      /usr/bin/xattr -dr com.apple.quarantine "$TARGET_APP" 2>/dev/null || true
      /usr/bin/open "$TARGET_APP"
    else
      if [ -d "$BACKUP_APP" ]; then
        mv "$BACKUP_APP" "$TARGET_APP"
      fi
      exit 1
    fi
    """

    static func launchSwapAndRelaunchHelper(
        oldPID: Int32,
        stagedAppURL: URL,
        targetAppURL: URL,
        stagingDirURL: URL
    ) throws {
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/bin/sh")
        proc.arguments = [
            "-c",
            atomicSwapAndRelaunchScript,
            "looma-updater",
            String(oldPID),
            stagedAppURL.path,
            targetAppURL.path,
            stagingDirURL.path
        ]
        proc.standardInput = FileHandle.nullDevice
        proc.standardOutput = FileHandle.nullDevice
        proc.standardError = FileHandle.nullDevice
        try proc.run()
    }

    private static func runProcess(_ path: String, arguments: [String]) -> (status: Int32, stdout: String, stderr: String) {
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: path)
        proc.arguments = arguments
        let outPipe = Pipe()
        let errPipe = Pipe()
        proc.standardOutput = outPipe
        proc.standardError = errPipe
        do {
            try proc.run()
            proc.waitUntilExit()
            let outData = outPipe.fileHandleForReading.readDataToEndOfFile()
            let errData = errPipe.fileHandleForReading.readDataToEndOfFile()
            return (
                proc.terminationStatus,
                String(decoding: outData, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines),
                String(decoding: errData, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
            )
        } catch {
            return (-1, "", error.localizedDescription)
        }
    }

    // MARK: - JSON Parsing

    private struct RawGitHubAsset: Decodable {
        let name: String
        let browser_download_url: String
        let size: Int64?
        let content_type: String?
    }

    private struct RawGitHubRelease: Decodable {
        let tag_name: String
        let name: String?
        let body: String?
        let html_url: String
        let draft: Bool?
        let prerelease: Bool?
        let published_at: String?
        let assets: [RawGitHubAsset]?
    }

    static func parseLatestRelease(from data: Data) throws -> GitHubReleaseInfo? {
        let decoder = JSONDecoder()
        if let single = try? decoder.decode(RawGitHubRelease.self, from: data) {
            guard single.draft != true else { return nil }
            return convert(single)
        }
        if let list = try? decoder.decode([RawGitHubRelease].self, from: data) {
            let candidates = list.filter { $0.draft != true && $0.prerelease != true }
            guard let chosen = candidates.first else { return nil }
            return convert(chosen)
        }
        throw AppUpdateError.invalidResponse
    }

    private static func convert(_ raw: RawGitHubRelease) -> GitHubReleaseInfo? {
        guard let htmlURL = URL(string: raw.html_url),
              isTrustedGitHubDownloadURL(htmlURL) else {
            return nil
        }

        let normalized = normalizeVersionTag(raw.tag_name)
        guard !normalized.isEmpty else { return nil }

        let isoFormatter = ISO8601DateFormatter()
        isoFormatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        let fallbackFormatter = ISO8601DateFormatter()
        let publishedDate: Date? = raw.published_at.flatMap { str in
            isoFormatter.date(from: str) ?? fallbackFormatter.date(from: str)
        }

        let dmgAsset: GitHubReleaseAsset? = (raw.assets ?? [])
            .first(where: { $0.name.lowercased().hasSuffix(".dmg") })
            .flatMap { asset in
                guard let url = URL(string: asset.browser_download_url),
                      isTrustedGitHubDownloadURL(url) else {
                    return nil
                }
                return GitHubReleaseAsset(
                    name: asset.name,
                    downloadURL: url,
                    size: asset.size ?? 0,
                    contentType: asset.content_type ?? "application/octet-stream"
                )
            }

        let cleanTitle = (raw.name ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanNotes = (raw.body ?? "").trimmingCharacters(in: .whitespacesAndNewlines)

        return GitHubReleaseInfo(
            tagName: raw.tag_name,
            normalizedVersion: normalized,
            title: cleanTitle.isEmpty ? "v\(normalized)" : cleanTitle,
            releaseNotes: cleanNotes,
            publishedAt: publishedDate,
            htmlURL: htmlURL,
            isPrerelease: raw.prerelease ?? false,
            dmgAsset: dmgAsset
        )
    }

    // MARK: - Network Fetch

    static func fetchLatestRelease(
        owner: String = AppVersionInfo.githubOwner,
        repo: String = AppVersionInfo.githubRepo,
        session: URLSession = .shared
    ) async throws -> GitHubReleaseInfo? {
        let cleanOwner = owner.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanRepo = repo.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanOwner.isEmpty, !cleanRepo.isEmpty,
              let latestURL = URL(string: "https://api.github.com/repos/\(cleanOwner)/\(cleanRepo)/releases/latest") else {
            throw AppUpdateError.invalidRepository
        }

        let (data, http) = try await performGitHubRequest(url: latestURL, session: session)
        if http.statusCode == 404 {
            guard let listURL = URL(string: "https://api.github.com/repos/\(cleanOwner)/\(cleanRepo)/releases?per_page=10") else {
                return nil
            }
            let (listData, listHTTP) = try await performGitHubRequest(url: listURL, session: session)
            if listHTTP.statusCode == 404 {
                return nil
            }
            guard (200..<300).contains(listHTTP.statusCode) else {
                throw mapHTTPStatus(listHTTP)
            }
            return try parseLatestRelease(from: listData)
        }
        guard (200..<300).contains(http.statusCode) else {
            throw mapHTTPStatus(http)
        }
        return try parseLatestRelease(from: data)
    }

    private static func performGitHubRequest(url: URL, session: URLSession) async throws -> (Data, HTTPURLResponse) {
        var req = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 12)
        req.httpMethod = "GET"
        req.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        req.setValue("2022-11-28", forHTTPHeaderField: "X-GitHub-Api-Version")
        req.setValue("Looma/\(AppVersionInfo.semanticVersion) (macOS)", forHTTPHeaderField: "User-Agent")

        do {
            let (data, response) = try await session.data(for: req)
            guard let http = response as? HTTPURLResponse else {
                throw AppUpdateError.invalidResponse
            }
            return (data, http)
        } catch let err as AppUpdateError {
            throw err
        } catch {
            throw AppUpdateError.networkError(error.localizedDescription)
        }
    }

    private static func mapHTTPStatus(_ http: HTTPURLResponse) -> AppUpdateError {
        if http.statusCode == 403,
           http.value(forHTTPHeaderField: "X-RateLimit-Remaining") == "0" {
            return .rateLimited
        }
        return .networkError("HTTP \(http.statusCode)")
    }

    // MARK: - SemVer Internals

    private struct ParsedVersion {
        let core: [Int]
        let prerelease: String?
    }

    private static func parseVersion(_ input: String) -> ParsedVersion {
        var s = input.trimmingCharacters(in: .whitespacesAndNewlines)
        if s.hasPrefix("v") || s.hasPrefix("V") {
            s = String(s.dropFirst())
        }
        if let plusIdx = s.firstIndex(of: "+") {
            s = String(s[..<plusIdx])
        }
        let parts = s.split(separator: "-", maxSplits: 1, omittingEmptySubsequences: false)
        let corePart = String(parts[0])
        let prePart = parts.count > 1 ? String(parts[1]) : nil
        let coreNums = corePart.split(separator: ".").compactMap { Int($0) }
        return ParsedVersion(core: coreNums, prerelease: prePart?.isEmpty == true ? nil : prePart)
    }

    private static func comparePrerelease(_ lhs: String, _ rhs: String) -> ComparisonResult {
        let a = lhs.split(separator: ".").map(String.init)
        let b = rhs.split(separator: ".").map(String.init)
        let count = max(a.count, b.count)
        for i in 0..<count {
            if i >= a.count { return .orderedAscending }
            if i >= b.count { return .orderedDescending }
            if let ai = Int(a[i]), let bi = Int(b[i]) {
                if ai < bi { return .orderedAscending }
                if ai > bi { return .orderedDescending }
            } else {
                let cmp = a[i].localizedStandardCompare(b[i])
                if cmp != .orderedSame { return cmp }
            }
        }
        return .orderedSame
    }
}

// MARK: - Observable Update Manager

@MainActor
final class AppUpdateManager: ObservableObject {
    static let shared = AppUpdateManager()

    @Published var status: AppUpdateStatus = .idle
    @Published var presentedRelease: GitHubReleaseInfo? = nil
    @Published var downloadState: AppUpdateDownloadState = .idle
    @Published var isApplyingUpdateRestart: Bool = false

    /// Injectable fetcher & current version provider for deterministic unit testing.
    var releaseFetcher: () async throws -> GitHubReleaseInfo? = {
        try await AppUpdateService.fetchLatestRelease()
    }
    var currentVersionProvider: () -> String = {
        AppVersionInfo.semanticVersion
    }

    private var activeCheckTask: Task<Void, Never>?
    private var launchCheckScheduled = false
    private var downloadSession: URLSession?
    private var activeDownloadTask: URLSessionDownloadTask?
    private var downloadDelegate: UpdateDownloadDelegate?
    private var downloadID: UUID?
    private var downloadRelease: GitHubReleaseInfo?

    var availableRelease: GitHubReleaseInfo? {
        if case .available(let release) = status {
            return release
        }
        return nil
    }

    var isReadyToRestart: Bool {
        if case .readyToRestart = downloadState { return true }
        return false
    }

    func isSkipped(_ release: GitHubReleaseInfo, in settings: AppSettings) -> Bool {
        let skipped = settings.skippedUpdateVersion.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !skipped.isEmpty else { return false }
        return AppUpdateService.compareVersions(release.normalizedVersion, skipped) == .orderedSame
    }

    func hasUnignoredUpdate(in settings: AppSettings) -> Bool {
        guard let release = availableRelease else { return false }
        return !isSkipped(release, in: settings)
    }

    func scheduleLaunchCheckIfNeeded(store: AppStore) {
        guard !launchCheckScheduled else { return }
        launchCheckScheduled = true

        Task { [weak self, weak store] in
            // Initial quiet check 3 seconds after launch
            try? await Task.sleep(nanoseconds: 3_000_000_000)
            guard let self, let store else { return }
            if store.settings.autoCheckUpdatesOnLaunch {
                await self.checkForUpdates(store: store, manual: false)
            }

            // Periodic quiet background check every 24 hours for long-running sessions
            let dayNanos: UInt64 = 24 * 60 * 60 * 1_000_000_000
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: dayNanos)
                guard !Task.isCancelled else { break }
                if store.settings.autoCheckUpdatesOnLaunch && !self.isReadyToRestart {
                    await self.checkForUpdates(store: store, manual: false)
                }
            }
        }
    }

    func checkForUpdates(store: AppStore, manual: Bool) async {
        guard !isApplyingUpdateRestart else { return }
        activeCheckTask?.cancel()

        if manual {
            status = .checking
        }

        let fetcher = releaseFetcher
        let currentVersion = currentVersionProvider()

        let task = Task<Void, Never> { [weak self, weak store] in
            guard let self, let store else { return }
            do {
                let latest = try await fetcher()
                guard !Task.isCancelled else { return }

                let now = Date()
                store.updateUpdatePreferences(lastCheckedAt: now)

                if let release = latest,
                   AppUpdateService.isNewerVersion(release.normalizedVersion, than: currentVersion) {
                    if let previous = self.downloadRelease,
                       previous.normalizedVersion != release.normalizedVersion || previous.dmgAsset != release.dmgAsset {
                        self.cancelDownloadAndCleanStage()
                    } else if case .readyToRestart(_, _, _, let version) = self.downloadState,
                              version != release.displayVersion {
                        self.cancelDownloadAndCleanStage()
                    }
                    self.status = .available(release)
                    if manual || !self.isSkipped(release, in: store.settings) {
                        self.presentedRelease = release
                    }
                } else {
                    self.cancelDownloadAndCleanStage()
                    self.presentedRelease = nil
                    self.status = .upToDate(checkedAt: now)
                    if manual {
                        store.showToast(
                            message: "已是最新版本",
                            detail: AppVersionInfo.displayVersion,
                            accent: .success
                        )
                    }
                }
            } catch {
                guard !Task.isCancelled else { return }
                if manual {
                    self.status = .failed(error.localizedDescription)
                }
            }
        }
        activeCheckTask = task
        await task.value
    }

    func skipRelease(_ release: GitHubReleaseInfo, store: AppStore) {
        cancelDownloadAndCleanStage()
        store.updateUpdatePreferences(skippedVersion: release.normalizedVersion)
        presentedRelease = nil
        store.showToast(
            message: "已跳过 \(release.displayVersion)",
            detail: "后续若有更高版本仍会提醒你",
            accent: .neutral
        )
    }

    func clearSkippedVersion(store: AppStore) {
        store.updateUpdatePreferences(skippedVersion: "")
        store.showToast(message: "已恢复版本更新提醒", accent: .neutral)
    }

    func remindLater() {
        // Keep `.readyToRestart` intact so user can restart anytime from sidebar or About!
        if case .downloading = downloadState {
            cancelDownload()
        }
        presentedRelease = nil
    }

    func openReleasePage(_ release: GitHubReleaseInfo) {
        NSWorkspace.shared.open(release.htmlURL)
    }

    /// Downloads the release DMG, verifies & stages the new `.app` silently in the background,
    /// and transitions to `.readyToRestart` for true one-click Codex-style restart-to-update.
    func startDownloadAndPrepareUpdate(_ release: GitHubReleaseInfo) {
        guard let asset = release.dmgAsset else {
            openReleasePage(release)
            return
        }
        guard AppUpdateService.isTrustedGitHubDownloadURL(asset.downloadURL) else {
            downloadState = .failed(AppUpdateError.unsafeDownloadURL.localizedDescription)
            return
        }

        cancelDownloadAndCleanStage()
        let id = UUID()
        downloadID = id
        downloadRelease = release
        downloadState = .downloading(progress: 0, downloadedBytes: 0, totalBytes: asset.size)

        let safeName = sanitizeDMGFileName(asset.name, fallbackVersion: release.normalizedVersion)
        let tempDownloadDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("looma-dmg-\(UUID().uuidString)", isDirectory: true)
        let tempDMGURL = tempDownloadDir.appendingPathComponent(safeName)

        let delegate = UpdateDownloadDelegate(
            destinationURL: tempDMGURL,
            expectedSize: asset.size,
            onProgress: { [weak self] downloaded, total in
                Task { @MainActor in
                    guard let self, self.downloadID == id, case .downloading = self.downloadState else { return }
                    let effectiveTotal = total > 0 ? total : asset.size
                    let ratio = effectiveTotal > 0 ? min(1.0, max(0.0, Double(downloaded) / Double(effectiveTotal))) : 0
                    self.downloadState = .downloading(
                        progress: ratio,
                        downloadedBytes: downloaded,
                        totalBytes: effectiveTotal
                    )
                }
            },
            onCompletion: { [weak self] result in
                Task { @MainActor in
                    guard let self, self.downloadID == id else {
                        try? FileManager.default.removeItem(at: tempDownloadDir)
                        return
                    }
                    self.activeDownloadTask = nil
                    self.downloadSession?.finishTasksAndInvalidate()
                    self.downloadSession = nil
                    self.downloadDelegate = nil

                    switch result {
                    case .success(let downloadedDMGURL):
                        await self.prepareStagedBundle(from: downloadedDMGURL, safeFileName: safeName, release: release, id: id)
                    case .failure(let err):
                        try? FileManager.default.removeItem(at: tempDownloadDir)
                        if (err as NSError).code == NSURLErrorCancelled {
                            self.downloadState = .idle
                        } else {
                            self.downloadState = .failed("下载失败：\(err.localizedDescription)")
                        }
                    }
                }
            }
        )

        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 30
        config.timeoutIntervalForResource = 600
        let session = URLSession(configuration: config, delegate: delegate, delegateQueue: nil)
        let task = session.downloadTask(with: asset.downloadURL)

        self.downloadDelegate = delegate
        self.downloadSession = session
        self.activeDownloadTask = task
        task.resume()
    }

    private func prepareStagedBundle(from tempDMGURL: URL, safeFileName: String, release: GitHubReleaseInfo, id: UUID) async {
        downloadState = .preparing("正在校验签名并解压新版应用…")

        let targetAppURL = AppUpdateService.resolveWritableInstallTarget()

        // If install location isn't writable, fall back cleanly to saving & opening DMG in ~/Downloads
        guard let targetAppURL else {
            let downloadsDir = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first
                ?? FileManager.default.temporaryDirectory
            let fallbackURL = downloadsDir.appendingPathComponent(safeFileName)
            do {
                let fm = FileManager.default
                try fm.createDirectory(at: downloadsDir, withIntermediateDirectories: true)
                if fm.fileExists(atPath: fallbackURL.path) {
                    try fm.removeItem(at: fallbackURL)
                }
                try fm.moveItem(at: tempDMGURL, to: fallbackURL)
                try? fm.removeItem(at: tempDMGURL.deletingLastPathComponent())
                downloadState = .downloadedDMG(fileURL: fallbackURL)
                NSWorkspace.shared.open(fallbackURL)
            } catch {
                downloadState = .failed("保存安装包失败：\(error.localizedDescription)")
            }
            return
        }

        let stagingResult: Result<(stagedAppURL: URL, stagingDirURL: URL), Error> = await Task.detached(priority: .userInitiated) {
            defer {
                try? FileManager.default.removeItem(at: tempDMGURL.deletingLastPathComponent())
            }
            do {
                let staged = try AppUpdateService.stageAppFromDMG(
                    dmgURL: tempDMGURL, targetAppURL: targetAppURL, expectedVersion: release.normalizedVersion
                )
                return .success(staged)
            } catch {
                return .failure(error)
            }
        }.value

        guard downloadID == id else {
            if case .success(let staged) = stagingResult {
                try? FileManager.default.removeItem(at: staged.stagingDirURL)
            }
            return
        }
        switch stagingResult {
        case .success(let staged):
            downloadState = .readyToRestart(
                stagedAppURL: staged.stagedAppURL,
                targetAppURL: targetAppURL,
                stagingDirURL: staged.stagingDirURL,
                displayVersion: release.displayVersion
            )
        case .failure(let error):
            downloadState = .failed(error.localizedDescription)
        }
    }

    /// Saves all workspace data, dismisses any blocking modal sheet, spawns the atomic
    /// swap-and-relaunch helper, and cleanly terminates the current process.
    func restartAndApplyUpdate(store: AppStore) {
        guard !isApplyingUpdateRestart,
              case .readyToRestart(let stagedAppURL, let targetAppURL, let stagingDirURL, let version) = downloadState else {
            return
        }
        guard [availableRelease, presentedRelease, downloadRelease].compactMap({ $0 }).allSatisfy({ $0.displayVersion == version }) else {
            cancelDownloadAndCleanStage()
            downloadState = .failed("暂存版本已变化，请重新下载更新。")
            return
        }
        // Persist all live workspace state strictly before restarting
        store.syncProjectDocuments()
        guard store.flushPendingWritesSync() else {
            presentedRelease = nil
            store.showToast(message: "本地数据尚未保存，已取消重启", detail: store.storageWriteError ?? store.storageLoadError, accent: .warning)
            return
        }
        // A deferred restart may happen long after the original staging checks.
        do {
            let expected = downloadRelease?.normalizedVersion ?? (version.hasPrefix("v") ? String(version.dropFirst()) : version)
            try AppUpdateService.validateAppBundle(at: stagedAppURL, expectedVersion: expected)
        } catch {
            cancelDownloadAndCleanStage()
            downloadState = .failed("暂存的新版本校验失败，请重新下载更新。\(error.localizedDescription)")
            return
        }
        activeCheckTask?.cancel()

        // Dismiss SwiftUI sheet and any attached AppKit modal sheets FIRST,
        // because AppKit blocks NSApp.terminate(nil) while a window has an attachedSheet!
        isApplyingUpdateRestart = true
        presentedRelease = nil
        for window in NSApp.windows {
            if let sheet = window.attachedSheet {
                window.endSheet(sheet)
            }
        }

        Task { @MainActor [weak self] in
            // Give AppKit one short animation beat to finish detaching the sheet
            try? await Task.sleep(nanoseconds: 160_000_000)
            guard let self else { return }
            guard store.flushPendingWritesSync() else {
                self.isApplyingUpdateRestart = false
                store.showToast(message: "保存失败，已取消重启", detail: store.storageWriteError, accent: .warning)
                return
            }
            do {
                try AppUpdateService.launchSwapAndRelaunchHelper(
                    oldPID: ProcessInfo.processInfo.processIdentifier,
                    stagedAppURL: stagedAppURL,
                    targetAppURL: targetAppURL,
                    stagingDirURL: stagingDirURL
                )
                NSApp.terminate(nil)
                // Failsafe: if any responder still delays termination after disk is already flushed,
                // exit cleanly so the swapper script immediately swaps and relaunches the new version.
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.9) {
                    Foundation.exit(0)
                }
            } catch {
                self.isApplyingUpdateRestart = false
                self.downloadState = .failed("启动自动更新替换失败：\(error.localizedDescription)")
            }
        }
    }

    func cancelDownload() {
        downloadID = nil
        activeDownloadTask?.cancel()
        activeDownloadTask = nil
        downloadSession?.invalidateAndCancel()
        downloadSession = nil
        downloadDelegate = nil
        if case .downloading = downloadState {
            downloadState = .idle
        }
    }

    func cancelDownloadAndCleanStage() {
        cancelDownload()
        downloadRelease = nil
        if case .readyToRestart(_, _, let stagingDirURL, _) = downloadState {
            try? FileManager.default.removeItem(at: stagingDirURL)
        }
        downloadState = .idle
    }

    private func sanitizeDMGFileName(_ name: String, fallbackVersion: String) -> String {
        let base = URL(fileURLWithPath: name).lastPathComponent
            .replacingOccurrences(of: "/", with: "-")
            .replacingOccurrences(of: ":", with: "-")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        if base.isEmpty || base == "." || base == ".." || !base.lowercased().hasSuffix(".dmg") {
            return "Looma-v\(fallbackVersion).dmg"
        }
        return base
    }
}

private final class UpdateDownloadDelegate: NSObject, URLSessionDownloadDelegate, @unchecked Sendable {
    private let destinationURL: URL
    private let expectedSize: Int64
    private let onProgress: @Sendable (Int64, Int64) -> Void
    private let onCompletion: @Sendable (Result<URL, Error>) -> Void
    private var didFinish = false

    init(
        destinationURL: URL,
        expectedSize: Int64,
        onProgress: @escaping @Sendable (Int64, Int64) -> Void,
        onCompletion: @escaping @Sendable (Result<URL, Error>) -> Void
    ) {
        self.destinationURL = destinationURL
        self.expectedSize = expectedSize
        self.onProgress = onProgress
        self.onCompletion = onCompletion
    }

    func urlSession(
        _ session: URLSession,
        downloadTask: URLSessionDownloadTask,
        didWriteData bytesWritten: Int64,
        totalBytesWritten: Int64,
        totalBytesExpectedToWrite: Int64
    ) {
        let total = totalBytesExpectedToWrite > 0 ? totalBytesExpectedToWrite : expectedSize
        onProgress(totalBytesWritten, total)
    }

    func urlSession(
        _ session: URLSession,
        downloadTask: URLSessionDownloadTask,
        didFinishDownloadingTo location: URL
    ) {
        guard !didFinish else { return }
        didFinish = true
        do {
            if let http = downloadTask.response as? HTTPURLResponse,
               !(200..<300).contains(http.statusCode) {
                throw AppUpdateError.networkError("HTTP \(http.statusCode)")
            }
            let fm = FileManager.default
            try fm.createDirectory(at: destinationURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            if fm.fileExists(atPath: destinationURL.path) {
                try fm.removeItem(at: destinationURL)
            }
            try fm.moveItem(at: location, to: destinationURL)
            onCompletion(.success(destinationURL))
        } catch {
            onCompletion(.failure(error))
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        guard let error, !didFinish else { return }
        didFinish = true
        onCompletion(.failure(error))
    }
}
