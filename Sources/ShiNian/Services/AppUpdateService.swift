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
    case downloaded(fileURL: URL)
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
        }
    }
}

enum AppUpdateService {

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
            // No published "latest" release yet; fall back to listing recent releases once.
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
        // Strip build metadata (+...)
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

    var availableRelease: GitHubReleaseInfo? {
        if case .available(let release) = status {
            return release
        }
        return nil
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
        guard store.settings.autoCheckUpdatesOnLaunch else { return }

        Task { [weak self, weak store] in
            try? await Task.sleep(nanoseconds: 3_000_000_000)
            guard let self, let store, store.settings.autoCheckUpdatesOnLaunch else { return }
            await self.checkForUpdates(store: store, manual: false)
        }
    }

    func checkForUpdates(store: AppStore, manual: Bool) async {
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
                    self.status = .available(release)
                    if manual || !self.isSkipped(release, in: store.settings) {
                        self.downloadState = .idle
                        self.presentedRelease = release
                    }
                } else {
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
        cancelDownload()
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
        cancelDownload()
        presentedRelease = nil
    }

    func openReleasePage(_ release: GitHubReleaseInfo) {
        NSWorkspace.shared.open(release.htmlURL)
    }

    func startDownloadAndOpen(_ release: GitHubReleaseInfo) {
        guard let asset = release.dmgAsset else {
            openReleasePage(release)
            return
        }
        guard AppUpdateService.isTrustedGitHubDownloadURL(asset.downloadURL) else {
            downloadState = .failed(AppUpdateError.unsafeDownloadURL.localizedDescription)
            return
        }

        cancelDownload()
        downloadState = .downloading(progress: 0, downloadedBytes: 0, totalBytes: asset.size)

        let safeName = sanitizeDMGFileName(asset.name, fallbackVersion: release.normalizedVersion)
        let downloadsDir = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        let destinationURL = downloadsDir.appendingPathComponent(safeName)

        let delegate = UpdateDownloadDelegate(
            destinationURL: destinationURL,
            expectedSize: asset.size,
            onProgress: { [weak self] downloaded, total in
                Task { @MainActor in
                    guard let self else { return }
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
                    guard let self else { return }
                    self.activeDownloadTask = nil
                    self.downloadSession?.finishTasksAndInvalidate()
                    self.downloadSession = nil
                    self.downloadDelegate = nil
                    switch result {
                    case .success(let fileURL):
                        self.downloadState = .downloaded(fileURL: fileURL)
                        NSWorkspace.shared.open(fileURL)
                    case .failure(let err):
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

    func cancelDownload() {
        activeDownloadTask?.cancel()
        activeDownloadTask = nil
        downloadSession?.invalidateAndCancel()
        downloadSession = nil
        downloadDelegate = nil
        if case .downloading = downloadState {
            downloadState = .idle
        }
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
