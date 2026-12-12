import Foundation
import Testing
@testable import LoomaCore

@MainActor
@Suite("Workspace durability")
struct PersistenceIntegrityTests {
    private func withWorkspace(_ body: (AppStore, URL) async throws -> Void) async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        let url = root.appendingPathComponent("source/Looma/database.json")
        defer { try? FileManager.default.removeItem(at: root) }
        let store = AppStore(customStorageURL: url)
        defer { store.stopBackupScheduler() }
        try await body(store, root)
    }

    @Test("Two batches queued before the first commit preserve both documents, sessions, and drafts")
    func queuedBatches() async throws {
        try await withWorkspace { _, root in
            let queue = DispatchQueue(label: "test.pending-commits")
            let url = root.appendingPathComponent("slow/database.json")
            let slow = AppStore(customStorageURL: url, ioQueue: queue)
            queue.suspend()
            let first = slow.createDocument(title: "A", content: "first")
            let a = SavedAISession(title: "first")
            slow.settings.savedAISessions = [a]
            slow.saveAISessionShard(a.id)
            slow.settings.tempAIDrafts = [TempAIDraft(title: "draft")]
            slow.saveTempDraftsShard()
            slow.flushDocuments(immediate: false)
            slow.flushSessions(immediate: false)
            let second = slow.createDocument(title: "B", content: "second")
            let b = SavedAISession(title: "second")
            slow.settings.savedAISessions.append(b)
            slow.saveAISessionShard(b.id)
            slow.flushDocuments(immediate: false)
            slow.flushSessions(immediate: false)
            queue.resume()
            queue.sync {}
            let disk = AppStore(customStorageURL: url)
            #expect(!disk.isStorageWriteLocked)
            #expect(disk.document(for: first.id)?.content == "first")
            #expect(disk.document(for: second.id)?.content == "second")
            #expect(disk.settings.savedAISessions.map(\.id) == [a.id, b.id])
            #expect(disk.settings.tempAIDrafts.first?.title == "draft")
            #expect(slow.flushPendingWritesSync())
        }
    }

    @Test("Temporary write failures keep the body pending, preserve the index and block restart")
    func retryAfterFailure() async throws {
        try await withWorkspace { store, root in
            let doc = store.createDocument(title: "old", content: "before")
            #expect(store.flushPendingWritesSync())
            let path = store.dataDirectoryURL.appendingPathComponent("documents")
            let index = path.appendingPathComponent("index.json")
            let baseline = try Data(contentsOf: index)
            let blocked = path.appendingPathComponent("\(doc.id.uuidString).md")
            let fm = FileManager.default
            let original = root.appendingPathComponent("original")
            try fm.moveItem(at: blocked, to: original)
            try fm.createDirectory(at: blocked, withIntermediateDirectories: false)
            store.updateDocument(doc.id, title: "changed", content: "after")
            store.flushDocuments(immediate: false)
            for _ in 0..<100 where store.storageWriteError == nil {
                try await Task.sleep(for: .milliseconds(10))
            }
            #expect(store.storageWriteError != nil)
            #expect(!store.flushPendingWritesSync())
            #expect(try Data(contentsOf: index) == baseline)
            let manager = AppUpdateManager()
            manager.downloadState = .readyToRestart(
                stagedAppURL: original, targetAppURL: root.appendingPathComponent("target.app"),
                stagingDirURL: root.appendingPathComponent("stage"), displayVersion: "v2.1.0"
            )
            manager.restartAndApplyUpdate(store: store)
            #expect(!manager.isApplyingUpdateRestart)
            #expect(manager.isReadyToRestart)
            try fm.removeItem(at: blocked)
            try fm.moveItem(at: original, to: blocked)
            #expect(store.flushPendingWritesSync())
            #expect(store.storageWriteError == nil)
            let disk = AppStore(customStorageURL: store.dataDirectoryURL.appendingPathComponent("database.json"))
            #expect(disk.document(for: doc.id)?.content == "after")
            #expect(disk.document(for: doc.id)?.title == "changed")
        }
    }

    @Test("A directory in place of a removed shard survives cleanup and can be moved aside for retry")
    func nonFileShard() async throws {
        try await withWorkspace { store, root in
            let doc = store.createDocument(title: "delete")
            store.softDeleteDocument(doc.id)
            try #require(store.flushPendingWritesSync())
            let entry = try #require(store.trashEntries.first { $0.id == doc.id })
            let body = store.dataDirectoryURL.appendingPathComponent("documents/\(doc.id).md")
            let fm = FileManager.default
            try fm.moveItem(at: body, to: root.appendingPathComponent("old.md"))
            try fm.createDirectory(at: body, withIntermediateDirectories: false)
            let marker = body.appendingPathComponent("note.txt")
            try Data("external".utf8).write(to: marker)
            store.permanentlyDeleteTrashEntry(entry)
            #expect(!store.flushPendingWritesSync())
            #expect(try Data(contentsOf: marker) == Data("external".utf8))
            try fm.moveItem(at: body, to: root.appendingPathComponent("external"))
            #expect(store.flushPendingWritesSync())
            #expect(store.storageWriteError == nil)
        }
    }

    @Test("Workspace, vault and session failures are independently retried")
    func independentFailures() async throws {
        try await withWorkspace { store, root in
            let fm = FileManager.default
            let dir = store.dataDirectoryURL
            let session = SavedAISession(title: "must survive")
            store.settings.savedAISessions = [session]
            store.saveAISessionShard(session.id)
            store.secrets.aiAPIKey = "test"
            let blockers = ["workspace.json", ".secrets_temp.json", "ai_sessions/\(session.id).json"]
            for name in blockers {
                let url = dir.appendingPathComponent(name)
                if fm.fileExists(atPath: url.path) { try fm.moveItem(at: url, to: root.appendingPathComponent(url.lastPathComponent)) }
                try fm.createDirectory(at: url, withIntermediateDirectories: true)
            }
            #expect(!store.flushPendingWritesSync())
            for (i, name) in blockers.enumerated() {
                try fm.removeItem(at: dir.appendingPathComponent(name))
                #expect(store.flushPendingWritesSync() == (i == blockers.count - 1))
            }
            let disk = AppStore(customStorageURL: dir.appendingPathComponent("database.json"))
            #expect(disk.settings.savedAISessions.first?.id == session.id)
            #expect(disk.secrets.aiAPIKey == "test")
        }
    }

    @Test("Session-only and document-only changes activate backup after a clean snapshot")
    func markPending() async throws {
        try await withWorkspace { store, root in
            let destination = root.appendingPathComponent("sync")
            try FileManager.default.createDirectory(at: destination, withIntermediateDirectories: true)
            store.settings.backupProvider = .localFolder
            store.settings.localBackupFolderPath = destination.path
            store.settings.backupOnQuitEnabled = true
            store.settings.backupFrequencyHours = 24
            let doc = store.createDocument(title: "remove")
            let initial = await store.performBackupSnapshot()
            store.stopBackupScheduler()
            try #require(initial.ok && !store.settings.hasPendingChanges)
            let engine = AIEngine()
            engine.tempMessages = [AIMessage(role: .user, content: "saved")]
            engine.confirmSaveTempAsSession(store: store)
            #expect(store.shouldPerformQuitBackup)
            #expect(store.isScheduledBackupDue(now: Date().addingTimeInterval(25 * 3600)))
            let afterSession = await store.performBackupSnapshot()
            store.stopBackupScheduler()
            try #require(afterSession.ok && !store.settings.hasPendingChanges)
            store.softDeleteDocument(doc.id)
            #expect(store.shouldPerformQuitBackup)
            #expect(store.flushPendingWritesSync())
            let disk = AppStore(customStorageURL: store.dataDirectoryURL.appendingPathComponent("database.json"))
            #expect(disk.settings.hasPendingChanges)
        }
    }

    @Test("Workspace migration compares nested attachments and empty directories")
    func migration() async throws {
        try await withWorkspace { store, root in
            let fm = FileManager.default
            let bucket = "ai_sessions/attachments/\(UUID().uuidString)"
            let external = ["documents/foreign.md", "ai_sessions/foreign.json", "documents/\(UUID()).md"]
            for path in external {
                try Data("external".utf8).write(to: store.dataDirectoryURL.appendingPathComponent(path))
            }
            let dir = store.dataDirectoryURL.appendingPathComponent(bucket)
            try fm.createDirectory(at: dir.appendingPathComponent("empty"), withIntermediateDirectories: true)
            try Data("payload".utf8).write(to: dir.appendingPathComponent("demo.txt"))
            let target = root.appendingPathComponent("destination")
            try #require(store.migrateDataDirectory(to: target))
            for path in external {
                #expect(try Data(contentsOf: store.dataDirectoryURL.appendingPathComponent(path)) == Data("external".utf8))
            }
            let moved = target.appendingPathComponent("Looma/\(bucket)")
            #expect(try Data(contentsOf: moved.appendingPathComponent("demo.txt")) == Data("payload".utf8))
            #expect(fm.fileExists(atPath: moved.appendingPathComponent("empty").path))
        }
    }

    @Test("Whitespace and malformed boundaries never erase hand-written project notes")
    func projectNotes() async throws {
        try await withWorkspace { store, _ in
            let p = store.createProject(name: "Notes")
            store.syncProjectDocuments()
            let doc = try #require(store.autoProjectDocument(for: p.id))
            let head = try #require(ProjectDocGenerator.existingHead(of: doc.content))
            let tail = "\r\n\r\n用户记录\r\n## 我的笔记\r\n内嵌标题下的内容\r\n"
            store.updateDocument(doc.id, content: head.replacingOccurrences(of: "\n", with: "\r\n") + " \t" + tail)
            _ = store.addTask(projectId: p.id, title: "updated data")
            store.syncProjectDocuments()
            let updated = try #require(store.document(for: doc.id))
            #expect(updated.content.hasSuffix(tail))
            #expect(updated.content.contains("updated data"))
            let damaged = head.replacingOccurrences(of: "## 我的笔记", with: "## 已改名") + tail
            store.updateDocument(doc.id, content: damaged)
            store.syncProjectDocuments()
            #expect(store.flushPendingWritesSync())
            let disk = AppStore(customStorageURL: store.dataDirectoryURL.appendingPathComponent("database.json"))
            #expect(disk.document(for: doc.id)?.content == damaged)
        }
    }
}
