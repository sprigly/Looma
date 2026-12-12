import Foundation
import Testing
@testable import LoomaCore

@Suite("Saved session undo", .serialized)
@MainActor
struct SessionUndoTests {
    private func withWorkspace(_ body: (AppStore, URL) throws -> Void) throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("looma-session-undo-\(UUID())")
        let database = root.appendingPathComponent("database.json")
        let store = AppStore(customStorageURL: database)
        defer {
            store.flushPendingWritesSync()
            try? FileManager.default.removeItem(at: root)
        }
        try body(store, database)
    }

    @Test("Undo one restored session and its attachments without touching later independent edits")
    func restoredSession() throws {
        try withWorkspace { store, database in
            let live = SavedAISession(title: "Live", messages: [AIMessage(role: .user, content: "new")])
            let other = SavedAISession(title: "Other")
            store.settings.savedAISessions = [live, other]
            store.saveAISessionShard(live.id)
            store.saveAISessionShard(other.id)
            store.flushPendingWritesSync()
            let prefix = "ai_sessions/attachments/\(live.id)/"
            let bucket = store.dataDirectoryURL.appendingPathComponent(prefix)
            try FileManager.default.createDirectory(at: bucket, withIntermediateDirectories: true)
            let existing = bucket.appendingPathComponent("user.txt")
            let inserted = bucket.appendingPathComponent("snapshot.txt")
            try Data("current".utf8).write(to: existing)
            var snapshot = store.currentPersistedDatabaseSnapshot()
            snapshot.settings.savedAISessions[0].messages[0].content = "old"
            snapshot.bundledAttachments = [prefix + "user.txt": Data([1]), prefix + "snapshot.txt": Data([2])]
            try store.restoreSingleEntityFromSnapshot(kind: .session, entityId: live.id, from: snapshot, snapshotURL: database)
            #expect(try Data(contentsOf: existing) == Data([1]))
            #expect(try Data(contentsOf: inserted) == Data([2]))
            store.settings.savedAISessions[1].title = "Later"
            store.saveAISessionShard(other.id)
            store.settings.hasPendingChanges = false
            #expect(store.rollbackTransaction() == .reverted)
            #expect(store.settings.hasPendingChanges)
            #expect(store.settings.savedAISessions[0] == live)
            #expect(try Data(contentsOf: existing) == Data("current".utf8))
            #expect(!FileManager.default.fileExists(atPath: inserted.path))
            let reopened = AppStore(customStorageURL: database)
            #expect(reopened.settings.savedAISessions.map(\.title) == ["Live", "Later"])
            #expect(reopened.settings.savedAISessions[0].messages.first?.content == "new")
        }
    }

    @Test("A newly restored session can be removed, but later message and attachment edits win")
    func insertedSessionAndConflicts() throws {
        try withWorkspace { store, database in
            let restored = SavedAISession(title: "Restored")
            var snapshot = store.currentPersistedDatabaseSnapshot()
            snapshot.settings.savedAISessions = [restored]
            let path = "ai_sessions/attachments/\(restored.id)/test.bin"
            let file = store.dataDirectoryURL.appendingPathComponent(path)
            snapshot.bundledAttachments = [path: Data([1])]
            try store.restoreSingleEntityFromSnapshot(kind: .session, entityId: restored.id, from: snapshot, snapshotURL: database)
            store.settings.savedAISessions[0].title = "Changed"
            #expect(store.rollbackTransaction() == .blockedByConflict)
            #expect(store.settings.savedAISessions.first?.title == "Changed")
            #expect(try Data(contentsOf: file) == Data([1]))
            store.settings.savedAISessions[0] = restored
            try Data([3]).write(to: file)
            #expect(store.rollbackTransaction() == .blockedByConflict)
            #expect(try Data(contentsOf: file) == Data([3]))
            #expect(store.settings.savedAISessions.first == restored)
            try Data([1]).write(to: file)
            #expect(store.rollbackTransaction() == .reverted)
            #expect(!FileManager.default.fileExists(atPath: file.path))
            #expect(AppStore(customStorageURL: database).settings.savedAISessions.isEmpty)
        }
    }

    @Test("Deleting and undoing a saved session keeps the original file until deletion is final")
    func deletedSession() throws {
        try withWorkspace { store, database in
            let engine = AIEngine()
            let session = SavedAISession(title: "Example")
            store.settings.savedAISessions = [session]
            store.saveAISessionShard(session.id)
            store.flushPendingWritesSync()
            let bucket = AIFileAttachmentService.bucketDirectoryURL(in: store.dataDirectoryPath, sessionId: session.id)
            try FileManager.default.createDirectory(at: bucket, withIntermediateDirectories: true)
            let file = bucket.appendingPathComponent("sample.txt")
            try Data([4, 5, 6]).write(to: file)
            engine.deleteSavedSession(session.id, store: store)
            #expect(store.settings.savedAISessions.isEmpty)
            engine.performDockUndo(store: store)
            engine.dismissDockNotice()
            store.flushPendingWritesSync()
            #expect(try Data(contentsOf: file) == Data([4, 5, 6]))
            #expect(AppStore(customStorageURL: database).settings.savedAISessions.first?.id == session.id)
            engine.deleteSavedSession(session.id, store: store)
            engine.dismissDockNotice()
            #expect(!FileManager.default.fileExists(atPath: bucket.path))
            #expect(AppStore(customStorageURL: database).settings.savedAISessions.isEmpty)
        }
    }
}
