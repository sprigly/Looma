import Foundation
import Testing
@testable import LoomaCore

@Suite(.serialized)
@MainActor
struct AIScopeAndContextTests {
    private func withStore(_ body: (AppStore, AIEngine) async throws -> Void) async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let store = AppStore(customStorageURL: dir.appendingPathComponent("database.json"))
        defer {
            store.flushPendingWritesSync()
            try? FileManager.default.removeItem(at: dir)
        }
        try await body(store, AIEngine(apiKeyForStore: { _ in "" }))
    }

    @Test("Weekly review, offline commands and runtime descriptions respect the selected scope")
    func weeklyScope() async throws {
        try await withStore { store, engine in
            let visible = store.createProject(name: "VISIBLE")
            let other = store.createProject(name: "HIDDEN_PROJECT", category: "HIDDEN_CATEGORY")
            let doc = store.createDocument(title: "HIDDEN_DOC")
            _ = store.addTask(projectId: visible.id, title: "DONE_VISIBLE", column: .done)
            let hidden = try #require(store.addTask(
                projectId: other.id, title: "HIDDEN_TASK", column: .inProgress,
                isWaiting: true, followUpDate: Date(), waitingReason: "HIDDEN_REASON"
            ))
            _ = store.addQuickIdea("HIDDEN_IDEA")

            for fullControl in [false, true] {
                store.settings.aiFullAccessEnabled = fullControl
                store.settings.aiReadScope = .explicitMountOnly
                engine.mountedProjectIds = []
                store.selectedDestination = .project(other.id)
                #expect(!engine.buildSystemPrompt(store: store).contains("HIDDEN_"))
                #expect(!engine.buildWeeklyReviewPrompt(store: store).contains("DONE_VISIBLE"))
                #expect(!engine.buildWeeklyReviewPrompt(store: store).contains("HIDDEN_"))
                store.selectedDestination = .documents
                store.selectedDocumentId = doc.id
                #expect(!engine.buildSystemPrompt(store: store).contains(doc.title))
                engine.mountedProjectIds = [visible.id]
                let manual = engine.buildWeeklyReviewPrompt(store: store)
                #expect(manual.contains("DONE_VISIBLE"))
                #expect(!manual.contains("HIDDEN_"))

                store.settings.aiReadScope = .currentProjectOnly
                store.selectedDestination = .project(visible.id)
                engine.mountedProjectIds = []
                let current = engine.buildWeeklyReviewPrompt(store: store)
                #expect(current.contains("DONE_VISIBLE"))
                #expect(!current.contains("HIDDEN_"))
                #expect(!engine.evaluateOfflinePrompt("今天有哪些任务？", store: store).replyMarkdown.contains("HIDDEN_"))
                #expect(engine.evaluateOfflinePrompt("把HIDDEN_TASK标记完成", store: store).transactionId == nil)
                #expect(store.task(for: hidden.id)?.column == .inProgress)

                store.settings.aiReadScope = .fullLibraryIndex
                let all = engine.buildWeeklyReviewPrompt(store: store)
                #expect(all.contains("HIDDEN_REASON"))
                #expect(all.contains("HIDDEN_IDEA"))
            }
        }
    }

    @Test("Action lookup, suggestions and approval use the same project scope")
    func scopedActions() async throws {
        try await withStore { store, engine in
            let a = store.createProject(name: "ALLOWED")
            let b = store.createProject(name: "PRIVATE")
            let hidden = try #require(store.addTask(projectId: b.id, title: "Secret task", column: .todo))
            store.settings.aiReadScope = .explicitMountOnly
            store.selectedDestination = .dashboard
            for fullControl in [false, true] {
                store.settings.aiFullAccessEnabled = fullControl
                engine.mountedProjectIds = []
                for action in [
                    ["type": "add_task", "title": "unspecified"],
                    ["type": "add_task", "title": "wrong", "project_name": "PRIVATE"],
                    ["type": "complete_task", "task_id": hidden.id.uuidString],
                    ["type": "reschedule_task", "task_title": hidden.title],
                    ["type": "soft_delete_project", "project_name": b.name]
                ] {
                    let round = await engine.executeActionRound(
                        [action], messageId: UUID(), sessionId: nil, priorReceipts: [], txId: nil, store: store
                    )
                    #expect(round.txId == nil)
                    #expect(round.confirmations.isEmpty)
                }
                #expect(store.tasks == [hidden])
                #expect(store.project(for: b.id)?.isDeleted == false)
                engine.mountedProjectIds = [a.id]
                let miss = await engine.executeActionRound(
                    [["type": "add_task", "project_name": "absent", "title": "not created"]],
                    messageId: UUID(), sessionId: nil, priorReceipts: [], txId: nil, store: store
                )
                #expect(miss.feedback.joined().contains(a.name))
                #expect(!miss.feedback.joined().contains(b.name))
            }
            #expect(engine.executeSingleAction(["type": "add_task", "title": "valid"], store: store) != nil)
            #expect(store.tasks(for: a.id).map(\.title) == ["valid"])
            engine.mountedProjectIds = [a.id, b.id]
            #expect(engine.executeSingleAction(["type": "add_task", "title": "ambiguous"], store: store) == nil)
            store.settings.aiFullAccessEnabled = false
            store.settings.skipHighRiskConfirmation = false
            let proposal = await engine.executeActionRound(
                [["type": "soft_delete_project", "project_name": b.name]], messageId: UUID(),
                sessionId: nil, priorReceipts: [], txId: nil, store: store
            )
            #expect(proposal.confirmations.count == 1)
            engine.pendingProposal = proposal.confirmations
            engine.mountedProjectIds = [a.id]
            engine.confirmPendingProposal(store: store)
            #expect(store.project(for: b.id)?.isDeleted == false)
        }
    }

    @Test("Only the matching request gets the full selection and same-name files")
    func currentAttachments() async throws {
        try await withStore { store, engine in
            let turn = AIMessage(role: .user, content: "请分析【已上传文件：same.txt】", persistedContextAppendix: "SUMMARY")
            engine.tempMessages = [
                AIMessage(role: .user, content: "previous", persistedContextAppendix: "OLD-SUMMARY"),
                AIMessage(role: .assistant, content: "ok", executedActionsSummary: ["receipt"]),
                turn,
                AIMessage(role: .assistant, content: "", isStreaming: true)
            ]
            let files = ["first-end", "second-end"].map { suffix in
                MountedFileAttachment(
                    fileName: "same.txt", fileExtension: "txt", fileSizeBytes: 3000,
                    relativePath: UUID().uuidString + "/same.txt", summaryBadge: "3KB",
                    extractedText: String(repeating: "a", count: 2990) + suffix
                )
            }
            let current = AIEngine.TurnAttachments(
                messageId: turn.id, files: files,
                selection: String(repeating: "b", count: 2090) + "selection-end", sourceApp: "TextEdit"
            )
            let request = engine.buildConversationHistoryForAPI(in: store, currentTurn: current)
            let text = try #require(request.last?.text)
            #expect(request.first?.text.contains("OLD-SUMMARY") == true)
            #expect(text.contains("receipt"))
            #expect(!text.contains("SUMMARY"))
            for suffix in ["first-end", "second-end", "selection-end"] {
                #expect(text.components(separatedBy: suffix).count == 2)
            }
            let history = try #require(engine.buildConversationHistoryForAPI(in: store).last?.text)
            #expect(history.contains("SUMMARY"))
            #expect(!history.contains("first-end"))
            #expect(!history.contains("selection-end"))
        }
    }
}
