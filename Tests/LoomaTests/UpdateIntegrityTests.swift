import Foundation
import Testing
@testable import LoomaCore

@MainActor
struct UpdateIntegrityTests {
    @Test("The v2.0.5 timeline includes the twelve fixes and retains the previous release")
    func patchReleaseHistory() throws {
        let history = AppVersionInfo.releaseHistory
        let patch = try #require(history.firstIndex { $0.version == "v2.0.5" })
        let previous = try #require(history.firstIndex { $0.version == "v2.0.4" })
        #expect(patch < previous)
        #expect(history.first?.version == "v" + AppVersionInfo.fallbackSemanticVersion)
        let notes = history[patch].highlights
        #expect(notes.count == 12)
        #expect(Set(notes).count == notes.count)
        #expect(notes.allSatisfy { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty })
    }

    private func release(_ version: String) -> GitHubReleaseInfo {
        GitHubReleaseInfo(
            tagName: "v" + version, normalizedVersion: version, title: version, releaseNotes: "",
            publishedAt: nil, htmlURL: URL(string: "https://github.com")!, isPrerelease: false, dmgAsset: nil
        )
    }

    @Test("Manual recheck keeps a matching staged app but retires a previous version")
    func stagedReleaseIdentity() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = AppStore(customStorageURL: root.appendingPathComponent("database.json"))
        let stage = root.appendingPathComponent("stage")
        try FileManager.default.createDirectory(at: stage, withIntermediateDirectories: false)
        let manager = AppUpdateManager()
        manager.currentVersionProvider = { "2.0.4" }
        let same = release("2.0.5")
        manager.releaseFetcher = { same }
        manager.downloadState = .readyToRestart(
            stagedAppURL: stage.appendingPathComponent("Looma.app"), targetAppURL: root.appendingPathComponent("Looma.app"),
            stagingDirURL: stage, displayVersion: same.displayVersion
        )
        manager.remindLater()
        await manager.checkForUpdates(store: store, manual: true)
        #expect(manager.isReadyToRestart)
        manager.remindLater()
        let newer = release("2.0.6")
        manager.releaseFetcher = { newer }
        await manager.checkForUpdates(store: store, manual: true)
        #expect(manager.presentedRelease == newer)
        #expect(manager.downloadState == .idle)
        #expect(!FileManager.default.fileExists(atPath: stage.path))
        store.flushPendingWritesSync()
    }

    @Test("A deferred restart rejects a staged application that no longer matches the displayed version")
    func changedBeforeRestart() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = AppStore(customStorageURL: root.appendingPathComponent("database.json"))
        let stage = root.appendingPathComponent("stage")
        let app = stage.appendingPathComponent("Looma.app")
        let contents = app.appendingPathComponent("Contents")
        try FileManager.default.createDirectory(at: contents, withIntermediateDirectories: true)
        let manager = AppUpdateManager()
        manager.downloadState = .readyToRestart(
            stagedAppURL: app, targetAppURL: root.appendingPathComponent("Looma.app"),
            stagingDirURL: stage, displayVersion: "v2.0.6"
        )
        let info = [
            "CFBundleIdentifier": AppUpdateService.expectedBundleIdentifier,
            "CFBundleExecutable": "Looma", "CFBundleShortVersionString": "2.0.5"
        ]
        try PropertyListEncoder().encode(info).write(to: contents.appendingPathComponent("Info.plist"))
        manager.restartAndApplyUpdate(store: store)
        #expect(!manager.isApplyingUpdateRestart)
        guard case .failed(let message) = manager.downloadState else {
            Issue.record("Changed staged version did not abort the update")
            return
        }
        #expect(message.contains("2.0.6"))
        #expect(!FileManager.default.fileExists(atPath: stage.path))
    }

    @Test("The bundle version must agree with the selected release")
    func verifyStagedVersion() throws {
        let app = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID()).app")
        defer { try? FileManager.default.removeItem(at: app) }
        let exec = app.appendingPathComponent("Contents/MacOS/Looma")
        let fm = FileManager.default
        try fm.createDirectory(at: exec.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("fixture".utf8).write(to: exec)
        try fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: exec.path)
        let info = [
            "CFBundleIdentifier": AppUpdateService.expectedBundleIdentifier,
            "CFBundleExecutable": "Looma", "CFBundleShortVersionString": "2.0.5"
        ]
        try PropertyListEncoder().encode(info).write(to: app.appendingPathComponent("Contents/Info.plist"))
        try AppUpdateService.validateAppBundle(at: app, verifyCodeSign: false, expectedVersion: "2.0.5")
        #expect(throws: AppUpdateError.self) {
            try AppUpdateService.validateAppBundle(at: app, verifyCodeSign: false, expectedVersion: "2.0.6")
        }
    }
}
