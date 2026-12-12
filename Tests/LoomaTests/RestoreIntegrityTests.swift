import Foundation
import Testing
@testable import LoomaCore

@Suite("Restore transaction and safety snapshot integrity", .serialized)
@MainActor
struct RestoreIntegrityTests {
    private let fm = FileManager.default

    private func withWorkspace(_ body: (URL, AppStore) throws -> Void) throws {
        let root = fm.temporaryDirectory.appendingPathComponent("restore-test-\(UUID())", isDirectory: true)
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: root) }
        let store = AppStore(customStorageURL: root.appendingPathComponent("live/database.json"))
        try body(root, store)
    }

    @Test("Read-only session storage cannot leave restored documents or attachments behind")
    func readOnlySessions() throws {
        try withWorkspace { root, store in
            let live = store.dataDirectoryURL
            let original = store.createDocument(title: "Original", content: "before")
            store.flushPendingWritesSync()
            let asset = live.appendingPathComponent("assets/photo.txt")
            try fm.createDirectory(at: asset.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data("before".utf8).write(to: asset)
            let unrelated = live.appendingPathComponent("documents/notes.md")
            try Data("external".utf8).write(to: unrelated)

            let incoming = MarkdownDocument(title: "Restored", content: "assets/photo.txt")
            let db = PersistedDatabase(ideas: [], projects: [], tasks: [], documents: [incoming],
                                       settings: AppSettings(), bundledAttachments: ["assets/photo.txt": Data("after".utf8)])
            let url = root.appendingPathComponent("snapshot.json")
            try VersionedBackup.encoder().encode(db).write(to: url)
            let sessions = live.appendingPathComponent("ai_sessions")
            try fm.setAttributes([.posixPermissions: 0o555], ofItemAtPath: sessions.path)
            defer { try? fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: sessions.path) }
            #expect(throws: Error.self) { _ = try store.restoreFromBackupSnapshot(at: url) }
            let reopened = AppStore(customStorageURL: live.appendingPathComponent("database.json"))
            #expect(!reopened.isStorageWriteLocked)
            #expect(reopened.document(for: original.id)?.content == "before")
            #expect(reopened.document(for: incoming.id) == nil)
            #expect(try Data(contentsOf: asset) == Data("before".utf8))

            try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: sessions.path)
            _ = try store.restoreFromBackupSnapshot(at: url)
            let restored = AppStore(customStorageURL: live.appendingPathComponent("database.json"))
            #expect(restored.document(for: incoming.id)?.content == "assets/photo.txt")
            #expect(!fm.fileExists(atPath: live.appendingPathComponent("documents/\(original.id).md").path))
            #expect(try Data(contentsOf: asset) == Data("after".utf8))
            #expect(try Data(contentsOf: unrelated) == Data("external".utf8))
        }
    }

    @Test("Post-publication failure rolls back edits, new attachments and removals, including across restart",
          arguments: [false, true])
    func rollbackAfterPublication(interrupt: Bool) throws {
        try withWorkspace { _, store in
            let live = store.dataDirectoryURL
            let doc = store.createDocument(title: "Test", content: "original")
            let deleted = store.createDocument(title: "Removed", content: "restore me")
            store.flushPendingWritesSync()
            let docPath = "documents/\(doc.id).md"
            let removedPath = "documents/\(deleted.id).md"
            let attachment = "assets/new.txt"
            let stage = live.appendingPathComponent("stage")
            for path in [docPath, attachment] {
                let file = stage.appendingPathComponent(path)
                try fm.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
                try Data("incoming".utf8).write(to: file)
            }
            let docs = live.appendingPathComponent("documents")
            defer { try? fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: docs.path) }
            var reachedVerification = false
            do {
                try WorkspaceRestoreTransaction.commit(in: live, stage: stage, installing: [docPath, attachment],
                                                       removing: [removedPath]) {
                    reachedVerification = true
                    #expect(try Data(contentsOf: live.appendingPathComponent(docPath)) == Data("incoming".utf8))
                    #expect(fm.fileExists(atPath: live.appendingPathComponent(attachment).path))
                    if interrupt {
                        try fm.setAttributes([.posixPermissions: 0o555], ofItemAtPath: docs.path)
                    }
                    throw CocoaError(.fileReadCorruptFile)
                }
                Issue.record("Failed verification was ignored")
            } catch {
                #expect(reachedVerification)
            }
            #expect(WorkspaceRestoreTransaction.hasPendingRecovery(in: live) == interrupt)
            try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: docs.path)
            if interrupt {
                // A missing undo file must not be mistaken for a successful rollback.
                let saved = live.appendingPathComponent(".looma-restore-pending/.old-0")
                let displaced = live.appendingPathComponent("displaced")
                try fm.moveItem(at: saved, to: displaced)
                #expect(throws: Error.self) { try WorkspaceRestoreTransaction.recoverIfNeeded(in: live) }
                #expect(WorkspaceRestoreTransaction.hasPendingRecovery(in: live))
                try fm.moveItem(at: displaced, to: saved)
            }
            let reopened = AppStore(customStorageURL: live.appendingPathComponent("database.json"))
            #expect(!reopened.isStorageWriteLocked)
            #expect(!WorkspaceRestoreTransaction.hasPendingRecovery(in: live))
            #expect(reopened.document(for: doc.id)?.content == "original")
            #expect(reopened.document(for: deleted.id)?.content == "restore me")
            #expect(!fm.fileExists(atPath: live.appendingPathComponent(attachment).path))
        }
    }

    @Test("Only the current, enabled local destination receives an optional safety mirror")
    func mirrorPolicy() throws {
        try withWorkspace { root, store in
            let folder = root.appendingPathComponent("old-sync", isDirectory: true)
            try fm.createDirectory(at: folder, withIntermediateDirectories: false)
            store.createDocument(title: "Private", content: "local only")
            store.settings.localBackupFolderPath = folder.path
            store.settings.backupProvider = .localFolder
            store.settings.backupEnabled = true
            var draft = BackupPreferencesDraft(settings: store.settings, secrets: store.secrets)
            draft.settings.backupProvider = .webDAV
            try store.commitBackupPreferences(draft)

            @MainActor func save() throws -> URL {
                try BackupService.createPreRestoreSafetySnapshot(
                    database: store.currentPersistedDatabaseSnapshot(), settings: store.settings,
                    secrets: store.secrets, dataDirectoryURL: store.dataDirectoryURL
                )
            }

            let local = try save()
            #expect(local.deletingLastPathComponent().path == store.preRestoreSnapshotsDirectoryURL.path)
            #expect(try fm.contentsOfDirectory(atPath: folder.path).isEmpty)
            store.settings.backupProvider = .localFolder
            store.settings.backupEnabled = false
            _ = try save()
            #expect(try fm.contentsOfDirectory(atPath: folder.path).isEmpty)
            store.settings.backupEnabled = true
            let mirror = try save()
            #expect(mirror.deletingLastPathComponent().path == folder.path)
            #expect(try BackupService.inspectSnapshot(at: mirror).documents.first?.content == "local only")
            let nonDirectory = root.appendingPathComponent("file")
            try Data().write(to: nonDirectory)
            store.settings.localBackupFolderPath = nonDirectory.path
            let fallback = try save()
            #expect(fallback.deletingLastPathComponent().path == store.preRestoreSnapshotsDirectoryURL.path)
            #expect(fm.fileExists(atPath: fallback.path))
        }
    }
}
