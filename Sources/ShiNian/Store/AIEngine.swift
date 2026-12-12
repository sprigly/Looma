import Foundation
import SwiftUI
import AppKit
import CoreGraphics
import ApplicationServices

struct DockUndoNotice: Identifiable, Equatable {
    let id: UUID = UUID()
    let message: String
    let canUndo: Bool
}

enum ImageAttachmentSendMode: String, Equatable, Sendable {
    case auto
    case visionImage
    case ocrTextOnly
}

struct MountedImageAttachment: Identifiable, Equatable {
    let id: UUID
    let pngData: Data
    var label: String
    var ocrText: String? = nil
    var isRecognizingOCR: Bool = false
    var sendMode: ImageAttachmentSendMode = .auto

    init(
        id: UUID = UUID(),
        pngData: Data,
        label: String = "屏幕截图",
        ocrText: String? = nil,
        isRecognizingOCR: Bool = false,
        sendMode: ImageAttachmentSendMode = .auto
    ) {
        self.id = id
        self.pngData = pngData
        self.label = label
        self.ocrText = ocrText
        self.isRecognizingOCR = isRecognizingOCR
        self.sendMode = sendMode
    }

    func resolvedUsesVision(for modelName: String, strategy: AIImageDefaultStrategy = .preferVision) -> Bool {
        switch sendMode {
        case .visionImage: return true
        case .ocrTextOnly: return false
        case .auto:
            switch strategy {
            case .preferVision: return true
            case .autoByModel: return AppSettings.modelSupportsVision(modelName)
            case .alwaysOfflineOCR: return false
            }
        }
    }

    func modeBadgeLabel(for modelName: String, strategy: AIImageDefaultStrategy = .preferVision) -> String {
        if isRecognizingOCR && !resolvedUsesVision(for: modelName, strategy: strategy) {
            return "OCR 识别中…"
        }
        return resolvedUsesVision(for: modelName, strategy: strategy) ? "视觉原图" : "离线 OCR"
    }
}

struct APIHistoryTurn: Sendable {
    let role: String
    let text: String
    let imageJPEGBase64: [String]

    init(role: String, text: String, imageJPEGBase64: [String] = []) {
        self.role = role
        self.text = text
        self.imageJPEGBase64 = imageJPEGBase64
    }
}

/// Isolated live streaming buffer observed ONLY by the active streaming message bubble
/// and throttled scroll anchor. Keeping live token updates completely off `AppStore.settings`
/// and `AIEngine.tempMessages` prevents 30Hz full-app SwiftUI re-render & disk-write storms.
@MainActor
final class AIStreamLiveBuffer: ObservableObject {
    @Published var streamingMessageId: UUID? = nil
    @Published var visibleContent: String = ""
    @Published var reasoningContent: String = ""
    @Published var isStreamingAction: Bool = false
    @Published var statusStep: String = ""
    @Published var scrollTick: Int = 0

    private var activeGeneration: UInt64 = 0
    private var lastScrollBumpTime: TimeInterval = 0

    var isActive: Bool {
        streamingMessageId != nil
    }

    @discardableResult
    func begin(messageId: UUID, statusStep: String = "") -> UInt64 {
        activeGeneration &+= 1
        streamingMessageId = messageId
        visibleContent = ""
        reasoningContent = ""
        isStreamingAction = false
        self.statusStep = statusStep
        lastScrollBumpTime = 0
        scrollTick &+= 1
        return activeGeneration
    }

    func resetForNextRound(messageId: UUID, generation: UInt64, statusStep: String) {
        guard generation == activeGeneration, streamingMessageId == messageId else { return }
        visibleContent = ""
        reasoningContent = ""
        isStreamingAction = false
        self.statusStep = statusStep
        lastScrollBumpTime = 0
        scrollTick &+= 1
    }

    func applySanitized(
        generation: UInt64,
        messageId: UUID,
        sanitized: AIReplySanitizer.LiveSanitizedResult,
        modelName: String
    ) {
        guard generation == activeGeneration, streamingMessageId == messageId else { return }
        var textChanged = false
        if reasoningContent != sanitized.reasoning {
            reasoningContent = sanitized.reasoning
            textChanged = true
        }
        if visibleContent != sanitized.visibleContent {
            visibleContent = sanitized.visibleContent
            textChanged = true
        }
        if isStreamingAction != sanitized.isStreamingAction {
            isStreamingAction = sanitized.isStreamingAction
        }

        let nextStep: String
        if sanitized.isStreamingAction {
            nextStep = "正在整理并执行本地操作…"
        } else if !sanitized.visibleContent.isEmpty {
            nextStep = "实时流式输出中…"
        } else if !sanitized.reasoning.isEmpty {
            nextStep = "深度思考中（\(modelName)）…"
        } else {
            nextStep = statusStep
        }
        if statusStep != nextStep {
            statusStep = nextStep
        }

        if textChanged {
            let now = Date.timeIntervalSinceReferenceDate
            if now - lastScrollBumpTime >= 0.16 {
                lastScrollBumpTime = now
                scrollTick &+= 1
            }
        }
    }

    func appendOfflineChunk(generation: UInt64, messageId: UUID, chunk: String) {
        guard generation == activeGeneration, streamingMessageId == messageId, !chunk.isEmpty else { return }
        visibleContent += chunk
        let now = Date.timeIntervalSinceReferenceDate
        if now - lastScrollBumpTime >= 0.16 {
            lastScrollBumpTime = now
            scrollTick &+= 1
        }
    }

    @discardableResult
    func finish() -> (messageId: UUID?, visibleContent: String, reasoningContent: String) {
        let snapshot = (streamingMessageId, visibleContent, reasoningContent)
        activeGeneration &+= 1
        streamingMessageId = nil
        visibleContent = ""
        reasoningContent = ""
        isStreamingAction = false
        statusStep = ""
        return snapshot
    }
}

/// Non-blocking latest-wins coalescer so `URLSession.bytes.lines` NEVER stalls waiting on MainActor!
private final class StreamUICoalescer: @unchecked Sendable {
    private let lock = NSLock()
    private var pending: AIReplySanitizer.LiveSanitizedResult? = nil
    private var isScheduled = false
    private let deliver: @MainActor (AIReplySanitizer.LiveSanitizedResult) -> Void

    init(deliver: @escaping @MainActor (AIReplySanitizer.LiveSanitizedResult) -> Void) {
        self.deliver = deliver
    }

    func submit(_ result: AIReplySanitizer.LiveSanitizedResult) {
        lock.lock()
        pending = result
        let shouldSchedule = !isScheduled
        if shouldSchedule {
            isScheduled = true
        }
        lock.unlock()

        guard shouldSchedule else { return }
        Task { @MainActor [weak self] in
            self?.drainOnMainActor()
        }
    }

    @MainActor
    private func drainOnMainActor() {
        while true {
            lock.lock()
            let next = pending
            pending = nil
            if next == nil {
                isScheduled = false
                lock.unlock()
                return
            }
            lock.unlock()
            if let next {
                deliver(next)
            }
        }
    }
}

@MainActor
final class AIEngine: ObservableObject {
    static let shared = AIEngine()
    private let apiKeyForStore: @MainActor (AppStore) -> String

    init(apiKeyForStore: @escaping @MainActor (AppStore) -> String = { $0.secrets.aiAPIKey }) {
        self.apiKeyForStore = apiKeyForStore
    }

    /// Dedicated isolated live streaming state (intentionally NOT @Published on AIEngine!)
    let liveStream = AIStreamLiveBuffer()

    @Published var panelMode: AIPanelMode = .collapsed
    @Published var isDockPresented: Bool = false
    @Published var isIdleShrunk: Bool = false
    @Published var cavity: AIDockCavity = .none
    @Published var chatAutoFoldedOnBlur: Bool = false
    @Published var inputBlurTick: Int = 0
    @Published var inputFocusTick: Int = 0
    @Published var phase: AIExecutionPhase = .idle

    private var idleShrinkTask: Task<Void, Never>? = nil
    @Published var inputText: String = ""

    // Ephemeral vs Saved Sessions
    @Published var activeSessionId: UUID? = nil
    @Published var tempMessages: [AIMessage] = []

    // Mounted @ Context Chips (Projects + Markdown Documents + Locked Extensions + Locked MCP Servers + Files/Images)
    @Published var mountedProjectIds: [UUID] = []
    @Published var mountedDocumentIds: [UUID] = []
    @Published var mountedExtensionIds: [String] = []
    @Published var mountedMCPServerIds: [UUID] = []
    @Published var mountedImages: [MountedImageAttachment] = []
    @Published var mountedFiles: [MountedFileAttachment] = []
    @Published var mountedSelectionText: String? = nil
    @Published var mountedSelectionSourceApp: String? = nil
    @Published var mentionQuery: String = ""

    // Inline "Save Temp Chat as Session" Bar State
    @Published var isRenamingSave: Bool = false
    @Published var saveDraftTitle: String = ""
    @Published var saveDraftCategory: AISessionCategory = .project

    // High-Risk Confirmation Proposal
    @Published var pendingProposal: [ProposedChangeItem] = []
    @Published var pendingProposalTitle: String = ""
    @Published var scopedProjectId: UUID? = nil
    @Published var scopedIdeaId: UUID? = nil

    // Background execution badge (PRD §6.4)
    @Published var isRunningInBackground: Bool = false
    @Published var backgroundStatusText: String = ""

    // Context compression & real token budget stats (v1.9.1 Agent Context Engine)
    @Published var compressedSummaryText: String? = nil
    @Published var estimatedTokens: Int = 1400
    @Published var contextBreakdown: ContextUsageBreakdown = ContextUsageBreakdown()
    @Published var isCompactingContext: Bool = false
    @Published var compactingStatusText: String = ""
    private var tempCompactedMemorySummary: String = ""

    // Inline Dock Undo Notice (works even when main window is hidden)
    @Published var dockUndoNotice: DockUndoNotice? = nil
    private var undoActionClosure: ((AppStore) -> Void)? = nil
    private var dockUndoDismissTask: Task<Void, Never>? = nil

    private var runningTask: Task<Void, Never>? = nil

    var hasBackgroundBadge: Bool {
        isRunningInBackground || (panelMode == .collapsed && phase == .awaitingConfirmation)
    }

    var hasMountedChips: Bool {
        !mountedProjectIds.isEmpty
            || !mountedDocumentIds.isEmpty
            || !mountedExtensionIds.isEmpty
            || !mountedMCPServerIds.isEmpty
            || !mountedImages.isEmpty
            || !mountedFiles.isEmpty
            || !(mountedSelectionText ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    func activeSession(in store: AppStore) -> SavedAISession? {
        guard let sid = activeSessionId else { return nil }
        return store.settings.savedAISessions.first(where: { $0.id == sid })
    }

    func activeMessages(in store: AppStore) -> [AIMessage] {
        if let session = activeSession(in: store) {
            return session.messages
        }
        return tempMessages
    }

    func activeCompactedMemory(in store: AppStore) -> String {
        if let session = activeSession(in: store) {
            return session.compactedMemorySummary
        }
        return tempCompactedMemorySummary
    }

    func setActiveCompactedMemory(_ summary: String, sessionId: UUID?, store: AppStore) {
        let cleaned = summary.trimmingCharacters(in: .whitespacesAndNewlines)
        if let sid = sessionId,
           let idx = store.settings.savedAISessions.firstIndex(where: { $0.id == sid }) {
            store.settings.savedAISessions[idx].compactedMemorySummary = cleaned
            store.settings.savedAISessions[idx].updatedAt = Date()
            store.saveAISessionShard(sid)
        } else {
            tempCompactedMemorySummary = cleaned
        }
        compressedSummaryText = cleaned.isEmpty ? nil : cleaned
    }

    /// Recomputes live 4-segment context usage (system + compacted summary + recent history + mounted chips/files).
    func recalculateContextUsage(store: AppStore) {
        let s = store.settings
        let budget = max(ContextBudgetParser.minTokens, min(ContextBudgetParser.maxTokens, s.contextBudgetTokens))
        let threshold = max(50, min(98, s.autoCompactThresholdPercent))

        // 1. System prompt base (excluding compacted summary & mounted text so breakdown doesn't double-count)
        let baseSysTokens = estimateSystemPromptBaseTokens(store: store)

        // 2. Persistent compacted long-term memory summary
        let memText = activeCompactedMemory(in: store)
        let summaryTokens = memText.isEmpty ? 0 : ContextBudgetParser.estimateTokens(for: memText)

        // 3. Active post-divider conversation history (including persisted file/OCR/action appendices)
        let msgs = activeMessages(in: store)
        let startIdx: Int = {
            if let lastDiv = msgs.lastIndex(where: { $0.isContextDivider }) {
                return min(msgs.count, lastDiv + 1)
            }
            return 0
        }()
        var historyTokens = 0
        for msg in msgs[startIdx...] where !msg.isStreaming && msg.role != .systemSummary {
            historyTokens += ContextBudgetParser.estimateTokens(for: msg.content)
            if let app = msg.persistedContextAppendix, !app.isEmpty {
                historyTokens += ContextBudgetParser.estimateTokens(for: app)
            }
            if !msg.executedActionsSummary.isEmpty {
                historyTokens += ContextBudgetParser.estimateTokens(for: msg.executedActionsSummary.joined(separator: "; "))
            }
        }

        // 4. Currently mounted @docs, @projects, files, images & selection text
        var mountedTokens = 0
        for did in mountedDocumentIds {
            if let d = store.document(for: did) {
                mountedTokens += ContextBudgetParser.estimateTokens(for: String(d.content.prefix(8000)))
            }
        }
        for pid in mountedProjectIds {
            if let p = store.project(for: pid) {
                mountedTokens += ContextBudgetParser.estimateTokens(for: p.name + p.summary + p.resumeNote) + 120
            }
        }
        for f in mountedFiles {
            mountedTokens += ContextBudgetParser.estimateTokens(for: f.extractedText) + 40
        }
        for img in mountedImages {
            if img.resolvedUsesVision(for: s.aiModelName, strategy: s.aiImageDefaultStrategy) {
                mountedTokens += 1050
            } else {
                mountedTokens += ContextBudgetParser.estimateTokens(for: img.ocrText ?? "") + 60
            }
        }
        if let sel = mountedSelectionText, !sel.isEmpty {
            mountedTokens += ContextBudgetParser.estimateTokens(for: sel)
        }

        let breakdown = ContextUsageBreakdown(
            systemTokens: baseSysTokens,
            summaryTokens: summaryTokens,
            historyTokens: historyTokens,
            mountedTokens: mountedTokens,
            budgetTokens: budget,
            thresholdPercent: threshold
        )
        contextBreakdown = breakdown
        estimatedTokens = breakdown.totalTokens
        compressedSummaryText = memText.isEmpty ? nil : memText
    }

    private func estimateSystemPromptBaseTokens(store: AppStore) -> Int {
        let projectCount = min(store.activeProjects.count, store.settings.aiFullAccessEnabled ? 30 : 12)
        let docCount = min(store.activeDocuments.count, store.settings.aiFullAccessEnabled ? 25 : 6)
        let ideaCount = min(store.unconvertedIdeas.count, store.settings.aiFullAccessEnabled ? 20 : 6)
        let baseProtocol = store.settings.aiFullAccessEnabled ? 1250 : 420
        let extra = ContextBudgetParser.estimateTokens(for: store.settings.aiSystemPromptExtra)
        return baseProtocol + projectCount * 28 + docCount * 20 + ideaCount * 16 + extra
    }

    func updateContextBudget(_ newBudget: Int, store: AppStore) {
        let clamped = max(ContextBudgetParser.minTokens, min(ContextBudgetParser.maxTokens, newBudget))
        store.settings.contextBudgetTokens = clamped
        store.settings.hasCustomContextBudget = true
        store.saveToDisk()
        recalculateContextUsage(store: store)
    }

    func updateAutoCompactThreshold(_ newPercent: Int, store: AppStore) {
        store.settings.autoCompactThresholdPercent = max(50, min(98, newPercent))
        store.saveToDisk()
        recalculateContextUsage(store: store)
    }

    func isCurrentlyStreaming(in store: AppStore) -> Bool {
        if case .thinking = phase { return true }
        return activeMessages(in: store).contains(where: \.isStreaming)
    }

    // MARK: - Cavity & Dock Lifecycle

    func openFreshRestingDock() {
        idleShrinkTask?.cancel()
        isIdleShrunk = false
        isRunningInBackground = false
        isRenamingSave = false
        if case .thinking = phase {
            panelMode = .extendedSession
            cavity = .chat
            return
        }
        if phase == .awaitingConfirmation {
            panelMode = .extendedSession
            cavity = .chat
            return
        }
        activeSessionId = nil
        cavity = .none
        panelMode = .quickCommand
        inputFocusTick &+= 1
    }

    func openQuickCommand(scopedProject: UUID? = nil, scopedIdea: UUID? = nil, initialPrompt: String = "") {
        idleShrinkTask?.cancel()
        isIdleShrunk = false
        scopedProjectId = scopedProject
        scopedIdeaId = scopedIdea
        if let pid = scopedProject, !mountedProjectIds.contains(pid) {
            mountedProjectIds.append(pid)
        }
        if !initialPrompt.isEmpty {
            inputText = initialPrompt
        }
        isRunningInBackground = false
        panelMode = .quickCommand
        if phase == .awaitingConfirmation {
            cavity = .chat
        } else {
            cavity = .none
        }
        inputFocusTick &+= 1
        GlobalOverlayController.shared.showAIPanelIfNeeded()
    }

    func setCavity(_ next: AIDockCavity) {
        chatAutoFoldedOnBlur = false
        if cavity == next {
            cavity = .none
        } else {
            cavity = next
        }
        isRenamingSave = false
        panelMode = cavity == .none ? .quickCommand : .extendedSession
    }

    /// Requests keyboard focus on whichever composer text view is active, including right after
    /// a cavity or standby-shrink transition mounts a fresh `DockAutoGrowingTextView`.
    func requestInputFocus() {
        inputFocusTick &+= 1
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { [weak self] in
            self?.inputFocusTick &+= 1
        }
    }

    func toggleChatCavity(store: AppStore) {
        chatAutoFoldedOnBlur = false
        guard !activeMessages(in: store).isEmpty else {
            cavity = .none
            panelMode = .quickCommand
            return
        }
        if cavity == .chat {
            cavity = .none
            panelMode = .quickCommand
        } else {
            cavity = .chat
            panelMode = .extendedSession
            requestInputFocus()
        }
    }

    /// Triggered when user clicks outside the floating AI dock:
    /// 1. Smoothly folds any open cavity (INCLUDING active streaming chat!) down to the slim resting pill
    ///    WITHOUT discarding or interrupting the live background stream.
    /// 2. If idle shrink is enabled & no unsent draft text exists, smoothly tucks into the mini standby capsule.
    func collapseCavityOnOutsideClick(store: AppStore) {
        guard panelMode != .collapsed else { return }
        inputBlurTick &+= 1

        if store.settings.dockAutoCollapseOnBlur && cavity != .none {
            let wasChatWithMessages = (cavity == .chat && (!activeMessages(in: store).isEmpty || isCurrentlyStreaming(in: store)))
            chatAutoFoldedOnBlur = wasChatWithMessages
            isRenamingSave = false
            withAnimation(store.settings.dockAnimationStyle.morphSpring) {
                cavity = .none
                panelMode = .quickCommand
            }
        }

        // Schedule gentle standby shrink when user clicks outside
        if store.settings.dockIdleShrinkMode != .off {
            let quickDelay = min(0.85, max(0.35, store.settings.dockIdleDelaySeconds * 0.25))
            scheduleIdleShrink(store: store, customDelay: quickDelay)
        }
    }

    /// Cancels standby shrink timer (called while user is hovering, typing, or interacting).
    func cancelIdleShrink() {
        idleShrinkTask?.cancel()
        idleShrinkTask = nil
    }

    /// Schedules standby auto-shrink into the compact mini capsule after inactivity.
    func scheduleIdleShrink(store: AppStore, customDelay: Double? = nil) {
        idleShrinkTask?.cancel()
        guard store.settings.dockIdleShrinkMode != .off else {
            if isIdleShrunk {
                withAnimation(store.settings.dockAnimationStyle.morphSpring) {
                    isIdleShrunk = false
                }
            }
            return
        }
        let delay = max(0.3, customDelay ?? store.settings.dockIdleDelaySeconds)
        idleShrinkTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000))
            guard !Task.isCancelled else { return }
            await MainActor.run { [weak self] in
                guard let self else { return }
                guard self.panelMode != .collapsed,
                      self.isDockPresented,
                      self.cavity == .none,
                      self.inputText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                      store.settings.dockIdleShrinkMode != .off else { return }
                withAnimation(store.settings.dockAnimationStyle.morphSpring) {
                    self.isIdleShrunk = true
                }
            }
        }
    }

    /// Wakes the floating dock from its compact standby capsule back into full input mode.
    func wakeFromIdleShrink(store: AppStore, focusInput: Bool = false) {
        idleShrinkTask?.cancel()
        idleShrinkTask = nil
        if isIdleShrunk {
            withAnimation(store.settings.dockAnimationStyle.morphSpring) {
                isIdleShrunk = false
            }
        }
        if focusInput {
            GlobalOverlayController.shared.focusAIPanel()
            if chatAutoFoldedOnBlur && !activeMessages(in: store).isEmpty {
                chatAutoFoldedOnBlur = false
                withAnimation(store.settings.dockAnimationStyle.morphSpring) {
                    cavity = .chat
                    panelMode = .extendedSession
                }
            }
            requestInputFocus()
        }
    }

    /// Triggered when user clicks into the input box on the slim pill:
    /// Re-opens chat ONLY when it was auto-folded by clicking outside (never overrides an explicit `▾` collapse),
    /// and transfers keyboard focus cleanly after any cavity swap.
    func handleInputBoxActivated(store: AppStore) {
        cancelIdleShrink()
        if isIdleShrunk {
            withAnimation(store.settings.dockAnimationStyle.morphSpring) {
                isIdleShrunk = false
            }
        }
        guard cavity == .none else { return }
        guard !activeMessages(in: store).isEmpty else { return }
        if chatAutoFoldedOnBlur {
            chatAutoFoldedOnBlur = false
            withAnimation(store.settings.dockAnimationStyle.morphSpring) {
                cavity = .chat
                panelMode = .extendedSession
            }
            requestInputFocus()
        }
    }

    func hideDockSafely(store: AppStore) {
        isRenamingSave = false
        if case .thinking(let step) = phase {
            panelMode = .collapsed
            isRunningInBackground = true
            backgroundStatusText = step
            return
        }
        if phase == .awaitingConfirmation {
            panelMode = .collapsed
            isRunningInBackground = true
            backgroundStatusText = "有待确认的高风险变更单"
            return
        }

        if activeSessionId == nil && !tempMessages.isEmpty {
            stashCurrentTempChat(into: store)
        }
        activeSessionId = nil
        mountedProjectIds = []
        mountedDocumentIds = []
        mountedExtensionIds = []
        mountedMCPServerIds = []
        mountedImages = []
        mountedFiles = []
        mountedSelectionText = nil
        mountedSelectionSourceApp = nil
        scopedProjectId = nil
        scopedIdeaId = nil
        cavity = .none
        panelMode = .collapsed
        isRunningInBackground = false
    }

    func handleEscape(store: AppStore) {
        if isRenamingSave {
            isRenamingSave = false
            return
        }
        if cavity != .none && cavity != .chat {
            cavity = .none
            panelMode = .quickCommand
            return
        }
        hideDockSafely(store: store)
    }

    // MARK: - Temporary Chat Protection (24h Recoverable Drafts)

    private func stashCurrentTempChat(into store: AppStore) {
        guard !tempMessages.isEmpty else { return }
        let firstUser = tempMessages.first(where: { $0.role == .user })?.content ?? "未命名临时对话"
        let trimmed = firstUser.trimmingCharacters(in: .whitespacesAndNewlines)
        let title = trimmed.count > 26 ? String(trimmed.prefix(26)) + "…" : trimmed

        let draft = TempAIDraft(
            title: title.isEmpty ? "临时对话草稿" : title,
            createdAt: Date(),
            messages: tempMessages.map { m in
                var copy = m
                copy.isStreaming = false
                return copy
            },
            compactedMemorySummary: tempCompactedMemorySummary
        )

        let cutoff = Date().addingTimeInterval(-86400)
        var list = store.settings.tempAIDrafts.filter { $0.createdAt >= cutoff }
        list.insert(draft, at: 0)
        if list.count > 5 {
            list = Array(list.prefix(5))
        }
        store.settings.tempAIDrafts = list
        store.saveTempDraftsShard()

        tempMessages = []
        tempCompactedMemorySummary = ""
        compressedSummaryText = nil
        pendingProposal = []
        pendingProposalTitle = ""
        phase = .idle
        recalculateContextUsage(store: store)
    }

    func resumeTempDraft(_ draftId: UUID, store: AppStore) {
        guard store.settings.tempAIDrafts.contains(where: { $0.id == draftId }) else { return }
        if activeSessionId == nil && !tempMessages.isEmpty {
            stashCurrentTempChat(into: store)
        }
        guard let freshIdx = store.settings.tempAIDrafts.firstIndex(where: { $0.id == draftId }) else { return }
        let draft = store.settings.tempAIDrafts.remove(at: freshIdx)
        store.saveTempDraftsShard()

        activeSessionId = nil
        tempMessages = draft.messages
        tempCompactedMemorySummary = draft.compactedMemorySummary
        cavity = .chat
        panelMode = .extendedSession
        phase = .idle
        recalculateContextUsage(store: store)
    }

    func promoteTempDraftToSession(_ draftId: UUID, store: AppStore) {
        guard let idx = store.settings.tempAIDrafts.firstIndex(where: { $0.id == draftId }) else { return }
        let draft = store.settings.tempAIDrafts.remove(at: idx)
        let session = SavedAISession(
            title: draft.title,
            category: .general,
            updatedAt: Date(),
            messages: draft.messages,
            compactedMemorySummary: draft.compactedMemorySummary
        )
        store.settings.savedAISessions.insert(session, at: 0)
        store.saveAISessionShard(session.id)
        store.saveTempDraftsShard()
        AIFileAttachmentService.migrateTempAttachments(to: session.id, in: store.dataDirectoryPath)

        activeSessionId = session.id
        cavity = .chat
        panelMode = .extendedSession
        recalculateContextUsage(store: store)
        showDockNotice("已存为永久会话「\(session.title)」", canUndo: false)
    }

    func discardTempDraft(_ draftId: UUID, store: AppStore) {
        guard let idx = store.settings.tempAIDrafts.firstIndex(where: { $0.id == draftId }) else { return }
        let removed = store.settings.tempAIDrafts.remove(at: idx)
        store.saveTempDraftsShard()

        showDockNotice("已丢弃暂存草稿「\(removed.title)」", canUndo: true) { s in
            s.settings.tempAIDrafts.insert(removed, at: min(idx, s.settings.tempAIDrafts.count))
            s.saveTempDraftsShard()
        }
    }

    func clearTempChat(store: AppStore) {
        runningTask?.cancel()
        runningTask = nil
        _ = liveStream.finish()
        let snapshot = tempMessages
        tempMessages = []
        mountedProjectIds = []
        mountedDocumentIds = []
        mountedImages = []
        mountedFiles = []
        mountedSelectionText = nil
        mountedSelectionSourceApp = nil
        pendingProposal = []
        pendingProposalTitle = ""
        let prevSummary = tempCompactedMemorySummary
        tempCompactedMemorySummary = ""
        compressedSummaryText = nil
        phase = .idle
        isRenamingSave = false
        cavity = .none
        panelMode = .quickCommand
        AIFileAttachmentService.deleteBucketAttachments(sessionId: nil, in: store.dataDirectoryPath)
        recalculateContextUsage(store: store)

        guard !snapshot.isEmpty else { return }
        showDockNotice("已结束并清空当前临时聊天", canUndo: true) { [weak self] s in
            guard let self else { return }
            self.activeSessionId = nil
            self.tempMessages = snapshot
            self.tempCompactedMemorySummary = prevSummary
            self.cavity = .chat
            self.panelMode = .extendedSession
            self.recalculateContextUsage(store: s)
        }
    }

    // MARK: - Saved Sessions Management

    func beginSaveTempFlow() {
        let firstUser = tempMessages.first(where: { $0.role == .user })?.content ?? "未命名会话"
        let trimmed = firstUser.trimmingCharacters(in: .whitespacesAndNewlines)
        saveDraftTitle = trimmed.count > 22 ? String(trimmed.prefix(22)) : trimmed
        saveDraftCategory = mountedProjectIds.isEmpty ? .general : .project
        isRenamingSave = true
        cavity = .chat
        panelMode = .extendedSession
    }

    func confirmSaveTempAsSession(store: AppStore) {
        let title = saveDraftTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        let finalTitle = title.isEmpty ? "新建对话" : title
        let msgs = tempMessages.map { m -> AIMessage in
            var c = m
            c.isStreaming = false
            return c
        }
        let session = SavedAISession(
            title: finalTitle,
            category: saveDraftCategory,
            updatedAt: Date(),
            messages: msgs,
            compactedMemorySummary: tempCompactedMemorySummary
        )
        store.settings.savedAISessions.insert(session, at: 0)
        store.saveAISessionShard(session.id)
        store.saveTempDraftsShard()
        AIFileAttachmentService.migrateTempAttachments(to: session.id, in: store.dataDirectoryPath)

        tempMessages = []
        tempCompactedMemorySummary = ""
        activeSessionId = session.id
        isRenamingSave = false
        cavity = .chat
        panelMode = .extendedSession
        recalculateContextUsage(store: store)
        showDockNotice("已存为「\(saveDraftCategory.label)」会话", canUndo: false)
    }

    func openSavedSession(_ sessionId: UUID, store: AppStore) {
        guard let session = store.settings.savedAISessions.first(where: { $0.id == sessionId }) else { return }
        if activeSessionId == nil && !tempMessages.isEmpty {
            stashCurrentTempChat(into: store)
        }
        activeSessionId = session.id
        isRenamingSave = false
        cavity = session.messages.isEmpty ? .none : .chat
        panelMode = cavity == .none ? .quickCommand : .extendedSession
        recalculateContextUsage(store: store)
    }

    func createBlankSavedSession(category: AISessionCategory = .general, store: AppStore) {
        if activeSessionId == nil && !tempMessages.isEmpty {
            stashCurrentTempChat(into: store)
        }
        let count = store.settings.savedAISessions.count + 1
        let session = SavedAISession(
            title: "新会话 \(count)",
            category: category,
            updatedAt: Date(),
            messages: []
        )
        store.settings.savedAISessions.insert(session, at: 0)
        store.saveAISessionShard(session.id)
        store.saveTempDraftsShard()

        activeSessionId = session.id
        isRenamingSave = false
        cavity = .none
        panelMode = .quickCommand
    }

    func exitSavedSessionToEphemeral() {
        activeSessionId = nil
        isRenamingSave = false
        cavity = tempMessages.isEmpty ? .none : .chat
        panelMode = cavity == .none ? .quickCommand : .extendedSession
    }

    // Leave the files in place during the short undo window. Backups only include
    // buckets for sessions that still exist. Never clean up a re-created session.
    private var finishSessionDeletion: (() -> Void)?

    func deleteSavedSession(_ sessionId: UUID, store: AppStore) {
        guard !store.isStorageWriteLocked else { return }
        guard let idx = store.settings.savedAISessions.firstIndex(where: { $0.id == sessionId }) else { return }
        let removed = store.settings.savedAISessions.remove(at: idx)
        store.deleteAISessionShard(removed.id)

        let wasActive = (activeSessionId == sessionId)
        if wasActive {
            activeSessionId = nil
            cavity = .none
            panelMode = .quickCommand
        }

        showDockNotice("已删除会话「\(removed.title)」", canUndo: true) { [weak self, weak store] s in
            guard s === store, !s.isStorageWriteLocked,
                  !s.settings.savedAISessions.contains(where: { $0.id == removed.id }) else {
                self?.showDockNotice("会话已存在或工作区不可写，未覆盖当前内容", canUndo: false)
                return
            }
            s.settings.savedAISessions.insert(removed, at: min(idx, s.settings.savedAISessions.count))
            s.saveAISessionShard(removed.id)
            if wasActive, let self, self.activeSessionId == nil {
                self.activeSessionId = removed.id
                let restoredCavity: AIDockCavity = removed.messages.isEmpty ? .none : .chat
                self.cavity = restoredCavity
                self.panelMode = restoredCavity == .none ? .quickCommand : .extendedSession
            }
        }
        finishSessionDeletion = { [weak store] in
            guard let store, !store.isStorageWriteLocked,
                  !store.settings.savedAISessions.contains(where: { $0.id == sessionId }) else { return }
            let bucket = AIFileAttachmentService.bucketDirectoryURL(in: store.dataDirectoryPath, sessionId: sessionId)
            guard FileManager.default.fileExists(atPath: bucket.path),
                  (try? VersionedBackup.validateFile(bucket, within: store.dataDirectoryURL)) != nil,
                  store.flushPendingWritesSync() else { return }
            AIFileAttachmentService.deleteBucketAttachments(sessionId: sessionId, in: store.dataDirectoryPath)
        }
    }

    // MARK: - Inline Dock Undo Helpers

    func showDockNotice(_ message: String, canUndo: Bool, undoAction: ((AppStore) -> Void)? = nil) {
        dockUndoDismissTask?.cancel()
        finishSessionDeletion?()
        finishSessionDeletion = nil
        undoActionClosure = undoAction
        withAnimation(DS.springSnappy) {
            dockUndoNotice = DockUndoNotice(message: message, canUndo: canUndo)
        }
        let duration: UInt64 = canUndo ? 5_800_000_000 : 2_800_000_000
        dockUndoDismissTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: duration)
            guard !Task.isCancelled else { return }
            self?.dismissDockNotice()
        }
    }

    func performDockUndo(store: AppStore) {
        dockUndoDismissTask?.cancel()
        finishSessionDeletion = nil
        let action = undoActionClosure
        undoActionClosure = nil
        withAnimation(DS.springSnappy) {
            dockUndoNotice = nil
        }
        action?(store)
    }

    func dismissDockNotice() {
        dockUndoDismissTask?.cancel()
        finishSessionDeletion?()
        finishSessionDeletion = nil
        undoActionClosure = nil
        withAnimation(DS.springSnappy) {
            dockUndoNotice = nil
        }
    }

    // MARK: - @ Mention Context Mounting

    func toggleMountProject(_ projectId: UUID) {
        if let idx = mountedProjectIds.firstIndex(of: projectId) {
            mountedProjectIds.remove(at: idx)
        } else {
            mountedProjectIds.append(projectId)
        }
        stripTrailingMentionToken()
    }

    func toggleMountDocument(_ docId: UUID) {
        if let idx = mountedDocumentIds.firstIndex(of: docId) {
            mountedDocumentIds.remove(at: idx)
        } else {
            mountedDocumentIds.append(docId)
        }
        stripTrailingMentionToken()
    }

    func toggleMountExtension(_ extId: String) {
        if let idx = mountedExtensionIds.firstIndex(of: extId) {
            mountedExtensionIds.remove(at: idx)
        } else {
            mountedExtensionIds.append(extId)
        }
        stripTrailingMentionToken()
    }

    func toggleMountMCPServer(_ serverId: UUID) {
        if let idx = mountedMCPServerIds.firstIndex(of: serverId) {
            mountedMCPServerIds.remove(at: idx)
        } else {
            mountedMCPServerIds.append(serverId)
        }
        stripTrailingMentionToken()
    }

    // MARK: - Multimodal Image, File Upload & Cross-App Selection Mounting

    func attachScreenshotAndOpen(pngData: Data, label: String = "屏幕截图", store: AppStore) {
        let img = NSImage(data: pngData)
        let dimSuffix: String
        if let cg = img.flatMap({ OfflineOCRService.cgImage(from: $0) }) {
            dimSuffix = " · \(cg.width)×\(cg.height)"
        } else {
            dimSuffix = ""
        }
        // Archive image cleanly into AI's isolated folder (`ai_sessions/attachments/<session|temp>/`)
        _ = AIFileAttachmentService.archiveImagePNG(
            pngData,
            label: label,
            dataDirectoryPath: store.dataDirectoryPath,
            sessionId: activeSessionId
        )
        let item = MountedImageAttachment(
            pngData: pngData,
            label: label + dimSuffix,
            ocrText: nil,
            isRecognizingOCR: true,
            sendMode: .auto
        )
        if mountedImages.count >= 4 {
            mountedImages.removeFirst()
        }
        mountedImages.append(item)

        // Pre-warm offline Vision OCR immediately in background (~120ms) so pure-text fallback is instantaneous!
        let targetId = item.id
        Task { [weak self] in
            let ocrRes = try? await OfflineOCRService.recognizeText(fromPNGData: pngData)
            await MainActor.run {
                guard let self, let idx = self.mountedImages.firstIndex(where: { $0.id == targetId }) else { return }
                self.mountedImages[idx].ocrText = ocrRes?.text ?? ""
                self.mountedImages[idx].isRecognizingOCR = false
            }
        }

        idleShrinkTask?.cancel()
        isIdleShrunk = false
        isRunningInBackground = false
        if panelMode == .collapsed {
            panelMode = activeMessages(in: store).isEmpty ? .quickCommand : .extendedSession
            if !activeMessages(in: store).isEmpty {
                cavity = .chat
            }
        }
        inputFocusTick &+= 1
        GlobalOverlayController.shared.showAIPanelIfNeeded()
        GlobalOverlayController.shared.focusAIPanel()
    }

    @discardableResult
    func attachFileFromURL(_ url: URL, store: AppStore) -> Bool {
        if AIFileAttachmentService.isImageFile(url) {
            return attachImageFromFileURL(url, store: store)
        }
        do {
            let item = try AIFileAttachmentService.importAndExtractFile(
                from: url,
                dataDirectoryPath: store.dataDirectoryPath,
                sessionId: activeSessionId
            )
            if mountedFiles.count >= 6 {
                let evicted = mountedFiles.removeFirst()
                AIFileAttachmentService.deleteArchivedRelativeFile(evicted.relativePath, in: store.dataDirectoryPath)
            }
            mountedFiles.append(item)
            idleShrinkTask?.cancel()
            isIdleShrunk = false
            isRunningInBackground = false
            if panelMode == .collapsed {
                panelMode = activeMessages(in: store).isEmpty ? .quickCommand : .extendedSession
                if !activeMessages(in: store).isEmpty {
                    cavity = .chat
                }
            }
            inputFocusTick &+= 1
            GlobalOverlayController.shared.showAIPanelIfNeeded()
            GlobalOverlayController.shared.focusAIPanel()
            showDockNotice("已添加「\(item.fileName)」至 AI 专属附件目录", canUndo: false)
            return true
        } catch {
            showDockNotice("文件添加失败：\(error.localizedDescription)", canUndo: false)
            return false
        }
    }

    func removeMountedFile(_ id: UUID, store: AppStore) {
        if let idx = mountedFiles.firstIndex(where: { $0.id == id }) {
            let removed = mountedFiles.remove(at: idx)
            AIFileAttachmentService.deleteArchivedRelativeFile(removed.relativePath, in: store.dataDirectoryPath)
        }
    }

    @discardableResult
    func attachImageFromClipboardIfPresent(store: AppStore) -> Bool {
        let pb = NSPasteboard.general
        // 1. Check copied file URLs from Finder first (supports pasting PDF/MD/Code/Image via ⌘V!)
        if let urls = pb.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL],
           !urls.isEmpty {
            var anyAttached = false
            for u in urls.prefix(6) {
                if attachFileFromURL(u, store: store) {
                    anyAttached = true
                }
            }
            if anyAttached { return true }
        }
        // 2. Otherwise check raw image data on clipboard
        if let img = NSImage(pasteboard: pb),
           let tiff = img.tiffRepresentation,
           let rep = NSBitmapImageRep(data: tiff),
           let png = rep.representation(using: .png, properties: [:]) {
            attachScreenshotAndOpen(pngData: png, label: "剪贴板图片", store: store)
            showDockNotice("已粘贴图片（自动适配多模态 / 离线 OCR 双轨）", canUndo: false)
            return true
        }
        return false
    }

    @discardableResult
    func attachImageFromFileURL(_ url: URL, store: AppStore) -> Bool {
        guard let img = NSImage(contentsOf: url),
              let tiff = img.tiffRepresentation,
              let rep = NSBitmapImageRep(data: tiff),
              let png = rep.representation(using: .png, properties: [:]) else {
            return false
        }
        let shortName = url.deletingPathExtension().lastPathComponent
        let label = shortName.count > 16 ? String(shortName.prefix(15)) + "…" : shortName
        attachScreenshotAndOpen(pngData: png, label: label.isEmpty ? "拖入图片" : label, store: store)
        return true
    }

    func removeMountedImage(_ id: UUID) {
        mountedImages.removeAll { $0.id == id }
    }

    func cycleImageSendMode(_ id: UUID, modelName: String, strategy: AIImageDefaultStrategy = .preferVision) {
        guard let idx = mountedImages.firstIndex(where: { $0.id == id }) else { return }
        let currentlyVision = mountedImages[idx].resolvedUsesVision(for: modelName, strategy: strategy)
        mountedImages[idx].sendMode = currentlyVision ? .ocrTextOnly : .visionImage
        let nextLabel = mountedImages[idx].resolvedUsesVision(for: modelName, strategy: strategy) ? "视觉原图模式（多模态）" : "离线 OCR 纯文字模式（省额度/兼容所有模型）"
        showDockNotice("已切换为：\(nextLabel)", canUndo: false)
    }

    func attachOCRTextToInputAndOpen(_ text: String, store: AppStore) {
        let cleaned = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty else { return }
        if inputText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            inputText = cleaned
        } else {
            inputText += "\n" + cleaned
        }
        idleShrinkTask?.cancel()
        isIdleShrunk = false
        isRunningInBackground = false
        if panelMode == .collapsed {
            panelMode = activeMessages(in: store).isEmpty ? .quickCommand : .extendedSession
            if !activeMessages(in: store).isEmpty {
                cavity = .chat
            }
        }
        inputFocusTick &+= 1
        GlobalOverlayController.shared.showAIPanelIfNeeded()
        GlobalOverlayController.shared.focusAIPanel()
        showDockNotice("已将截图识别文字填入 AI 输入框", canUndo: false)
    }

    func attachScreenshotAndTranslateDirectly(pngData: Data, store: AppStore) {
        attachScreenshotAndOpen(pngData: pngData, label: "待翻译截图", store: store)
        submitPrompt("请准确翻译这张截图中的全部外文内容为自然流畅的中文（若原图为中文则译为地道英文），尽量保留原有层级排版。", store: store)
    }

    /// Translates an ordered array of OCR text blocks for in-place pinned-image translation overlay!
    func translateOCRBlocks(_ blocks: [OCRTextBlock], store: AppStore) async throws -> [String] {
        guard !blocks.isEmpty else { return [] }
        let apiKey = apiKeyForStore(store).trimmingCharacters(in: .whitespacesAndNewlines)
        let canCallRealAPI = !apiKey.isEmpty || !store.settings.aiProvider.requiresAPIKey
        guard canCallRealAPI else {
            throw NSError(domain: "LoomaTranslate", code: 1, userInfo: [NSLocalizedDescriptionKey: "请先在「设置 → 云端 AI」配置 API Key"])
        }

        // Determine target language: if >= 40% of letters are CJK, translate to concise English; otherwise Simplified Chinese
        let joined = blocks.map(\.text).joined()
        let cjkCount = joined.unicodeScalars.filter { (0x4E00...0x9FFF).contains($0.value) }.count
        let nonSpaceCount = max(1, joined.unicodeScalars.filter { !CharacterSet.whitespacesAndNewlines.contains($0) }.count)
        let targetLang = (Double(cjkCount) / Double(nonSpaceCount) >= 0.4) ? "concise natural English" : "自然流畅的简体中文"

        let numbered = blocks.enumerated().map { "[\($0.offset)] \($0.element.text)" }.joined(separator: "\n")
        let systemPrompt = """
        You are an ultra-concise UI/image text translator.
        Translate each numbered line below into \(targetLang).
        CRITICAL OUTPUT RULE:
        Return ONLY a valid JSON array of strings with the EXACT SAME length (\(blocks.count)) and order as the input lines.
        Do not wrap in markdown, do not add explanations, and keep each translation concise so it fits over the original UI label.
        """

        var translateSettings = store.settings
        translateSettings.aiStreamEnabled = false
        translateSettings.aiThinkingEffort = .off
        translateSettings.aiTemperature = 0.2
        translateSettings.aiMaxTokens = min(2048, max(512, blocks.count * 80))

        let res = try await Self.streamLLMAPI(
            settings: translateSettings,
            apiKey: apiKey,
            systemPrompt: systemPrompt,
            history: [APIHistoryTurn(role: "user", text: numbered)],
            onSanitizedSnapshot: { _ in }
        )
        let sanitized = AIReplySanitizer.splitReasoningAndContent(
            rawContent: res.content,
            existingReasoning: res.reasoning,
            isStreaming: false
        ).content
        return Self.parseTranslatedBlockLines(raw: sanitized, expectedCount: blocks.count)
    }

    static func parseTranslatedBlockLines(raw: String, expectedCount: Int) -> [String] {
        guard expectedCount > 0 else { return [] }
        var cleaned = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        // Strip optional ```json ... ``` code fences
        if cleaned.hasPrefix("```") {
            let lines = cleaned.components(separatedBy: .newlines)
            if lines.count >= 2 {
                let inner = lines.dropFirst().drop(while: { $0.trimmingCharacters(in: .whitespaces).isEmpty })
                var body = Array(inner)
                if let last = body.last, last.trimmingCharacters(in: .whitespaces).hasPrefix("```") {
                    body.removeLast()
                }
                cleaned = body.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
            }
        }

        // 1. Primary path: JSON array of strings
        if let start = cleaned.firstIndex(of: "["), let end = cleaned.lastIndex(of: "]"), start < end {
            let slice = String(cleaned[start...end])
            if let data = slice.data(using: .utf8),
               let arr = try? JSONSerialization.jsonObject(with: data) as? [String],
               !arr.isEmpty {
                return arr
            }
        }

        // 2. Fallback: numbered lines like `[0] ...` or plain line-by-line
        let rawLines = cleaned.components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
            .map { line -> String in
                if let r = line.range(of: #"^(\[\d+\]|\d+[\.\)、])\s*"#, options: .regularExpression) {
                    return String(line[r.upperBound...]).trimmingCharacters(in: .whitespaces)
                }
                return line
            }
        return rawLines
    }

    func attachSelectedTextAndOpen(text: String, sourceApp: String?, store: AppStore) {
        let cleaned = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty else { return }
        mountedSelectionText = String(cleaned.prefix(6000))
        mountedSelectionSourceApp = sourceApp
        idleShrinkTask?.cancel()
        isIdleShrunk = false
        isRunningInBackground = false
        if panelMode == .collapsed {
            panelMode = activeMessages(in: store).isEmpty ? .quickCommand : .extendedSession
            if !activeMessages(in: store).isEmpty {
                cavity = .chat
            }
        }
        inputFocusTick &+= 1
        GlobalOverlayController.shared.showAIPanelIfNeeded()
        GlobalOverlayController.shared.focusAIPanel()
    }

    func clearMountedSelection() {
        mountedSelectionText = nil
        mountedSelectionSourceApp = nil
    }

    func handleInputTextChanged(_ text: String) {
        if let atRange = text.range(of: "@", options: .backwards) {
            let afterAt = String(text[atRange.upperBound...])
            let charBeforeAt: Character? = atRange.lowerBound > text.startIndex
                ? text[text.index(before: atRange.lowerBound)]
                : nil
            let validBoundary = (charBeforeAt == nil || charBeforeAt == " " || charBeforeAt == "\n")
            if validBoundary && !afterAt.contains(" ") && !afterAt.contains("\n") {
                mentionQuery = afterAt
                if cavity != .mention {
                    let wasCollapsed = (cavity == .none)
                    cavity = .mention
                    panelMode = .extendedSession
                    if wasCollapsed { requestInputFocus() }
                }
                return
            }
        }

        if cavity == .mention {
            mentionQuery = ""
            cavity = .none
            panelMode = .quickCommand
            requestInputFocus()
        }

        let trimmed = text.trimmingCharacters(in: .whitespaces)
        if trimmed.hasPrefix("/") && !trimmed.contains(" ") {
            if cavity != .slash {
                let wasCollapsed = (cavity == .none)
                cavity = .slash
                panelMode = .extendedSession
                if wasCollapsed { requestInputFocus() }
            }
        } else if cavity == .slash {
            cavity = .none
            panelMode = .quickCommand
            requestInputFocus()
        }
    }

    private func stripTrailingMentionToken() {
        if let atRange = inputText.range(of: "@", options: .backwards) {
            let afterAt = String(inputText[atRange.upperBound...])
            if !afterAt.contains(" ") && !afterAt.contains("\n") {
                inputText = String(inputText[..<atRange.lowerBound])
            }
        }
        mentionQuery = ""
        if cavity == .mention {
            cavity = .none
            panelMode = .quickCommand
        }
    }

    // MARK: - Stop & Proposals

    func stopExecution(store: AppStore) {
        runningTask?.cancel()
        runningTask = nil
        let liveSnapshot = liveStream.finish()
        mutateMessages(in: store, saveOnSession: true) { msgs in
            if let idx = msgs.lastIndex(where: { $0.isStreaming || $0.id == liveSnapshot.messageId }) {
                if msgs[idx].content.isEmpty && !liveSnapshot.visibleContent.isEmpty {
                    msgs[idx].content = liveSnapshot.visibleContent
                } else if !liveSnapshot.visibleContent.isEmpty {
                    msgs[idx].content = liveSnapshot.visibleContent
                }
                if !liveSnapshot.reasoningContent.isEmpty {
                    msgs[idx].reasoningContent = liveSnapshot.reasoningContent
                }
                msgs[idx].isStreaming = false
                if msgs[idx].content.isEmpty && msgs[idx].reasoningContent.isEmpty {
                    msgs.remove(at: idx)
                }
            }
        }
        phase = .idle
        isRunningInBackground = false
        backgroundStatusText = ""
        pendingProposal = []
        showDockNotice("已安全中止 AI 生成", canUndo: false)
    }

    func cancelProposal() {
        pendingProposal = []
        pendingProposalTitle = ""
        phase = .idle
        isRunningInBackground = false
        backgroundStatusText = ""
    }

    // MARK: - Brainstorm & Submit Prompt

    func startBrainstormForIdea(_ idea: Idea, store: AppStore) {
        scopedIdeaId = idea.id
        scopedProjectId = nil
        activeSessionId = nil
        isRunningInBackground = false
        panelMode = .extendedSession
        cavity = .chat
        GlobalOverlayController.shared.showAIPanelIfNeeded()
        submitPrompt("帮我一起想想这个想法可以从哪 3 个具体方向落地推进：\(idea.content)", store: store)
    }

    func executeSlashCommand(_ command: String, store: AppStore) {
        inputText = ""
        let trimmed = command.trimmingCharacters(in: .whitespacesAndNewlines)
        let lower = trimmed.lowercased()
        if lower == "/compact" || lower.hasPrefix("/compact ") {
            let focus = String(trimmed.dropFirst("/compact".count)).trimmingCharacters(in: .whitespacesAndNewlines)
            panelMode = .extendedSession
            cavity = .chat
            Task { @MainActor [weak self] in
                await self?.compactCurrentContext(store: store, isAutomatic: false, focusNote: focus.isEmpty ? nil : focus)
            }
            return
        }
        if lower == "/context" {
            recalculateContextUsage(store: store)
            cavity = .context
            panelMode = .extendedSession
            return
        }
        switch lower {
        case "/screen":
            cavity = .none
            panelMode = .quickCommand
            ExtensionManager.shared.triggerScreenCaptureMode(.askAI, in: store)
        case "/ocr":
            cavity = .none
            panelMode = .quickCommand
            ExtensionManager.shared.triggerScreenCaptureMode(.extractOCR, in: store)
        case "/pin":
            cavity = .none
            panelMode = .quickCommand
            ExtensionManager.shared.triggerScreenCaptureMode(.pinToScreen, in: store)
        case "/weekly":
            let weeklyPrompt = buildWeeklyReviewPrompt(store: store)
            submitPrompt(weeklyPrompt, store: store)
        case "/model":
            cavity = .model
            panelMode = .extendedSession
        case "/sessions":
            cavity = .vault
            panelMode = .extendedSession
        case "/idea":
            cavity = .none
            panelMode = .quickCommand
            inputText = "帮我把下面这条灵感记入想法库并提炼 2 个标签："
        case "/followup":
            submitPrompt("请帮我盘点今天到期的待跟进任务，以及各项目当前最需要推进的下一步。", store: store)
        case "/save":
            if activeSessionId == nil && !tempMessages.isEmpty {
                beginSaveTempFlow()
            } else {
                showDockNotice("当前没有可保存的临时聊天记录", canUndo: false)
                cavity = .none
                panelMode = .quickCommand
            }
        default:
            break
        }
    }

    func buildWeeklyReviewPrompt(store: AppStore) -> String {
        let cutoff = Date().addingTimeInterval(-7 * 86400)
        let activeTasks = scopedTasks(in: store, includeArchived: false)
        let completedRecent = activeTasks.filter { $0.column == .done && $0.updatedAt >= cutoff }
        let inProgress = activeTasks.filter { $0.column == .inProgress && !$0.isWaiting }
        let waiting = activeTasks.filter(\.isWaiting)
        let recentIdeas = allowedScopeSets(in: store).allowIdeasAndSessions
            ? store.unconvertedIdeas.filter { $0.createdAt >= cutoff } : []

        var lines: [String] = ["请基于我最近 7 天在拾光 · Looma 中的真实项目进展，帮我整理一份结构清爽、可直接复用的中文周报（包含：本周成果、进行中与阻塞风险、下周优先计划、灵感备忘），并在结尾询问是否需要直接存为 Markdown 文档："]
        lines.append("\n【近 7 天已完成任务（\(completedRecent.count) 项）】")
        if completedRecent.isEmpty {
            lines.append("- （暂无标记完成的任务）")
        } else {
            for t in completedRecent.prefix(15) {
                let pName = store.project(for: t.projectId)?.name ?? "项目"
                lines.append("- [\(pName)] \(t.title)")
            }
        }
        lines.append("\n【当前进行中（\(inProgress.count) 项）】")
        for t in inProgress.prefix(12) {
            let pName = store.project(for: t.projectId)?.name ?? "项目"
            lines.append("- [\(pName)] \(t.title)")
        }
        lines.append("\n【等待中 / 待跟进（\(waiting.count) 项）】")
        for t in waiting.prefix(10) {
            let pName = store.project(for: t.projectId)?.name ?? "项目"
            let reason = t.waitingReason.isEmpty ? "" : "（等待：\(t.waitingReason)）"
            lines.append("- [\(pName)] \(t.title)\(reason)")
        }
        if !recentIdeas.isEmpty {
            lines.append("\n【近 7 天新记灵感（\(recentIdeas.count) 条）】")
            for idea in recentIdeas.prefix(8) {
                lines.append("- \(idea.content)")
            }
        }
        return lines.joined(separator: "\n")
    }

    func submitPrompt(_ rawPrompt: String? = nil, store: AppStore) {
        let trimmedRaw = (rawPrompt ?? inputText).trimmingCharacters(in: .whitespacesAndNewlines)
        let lowerTrimmed = trimmedRaw.lowercased()

        if rawPrompt == nil {
            if lowerTrimmed == "/compact" || lowerTrimmed.hasPrefix("/compact ") || lowerTrimmed == "/context" {
                executeSlashCommand(trimmedRaw, store: store)
                return
            }
            if ["/screen", "/ocr", "/pin", "/weekly", "/model", "/sessions", "/followup", "/save"].contains(lowerTrimmed) {
                executeSlashCommand(lowerTrimmed, store: store)
                return
            }
        }

        let attachedImages = mountedImages
        let attachedFiles = mountedFiles
        let attachedSelection = mountedSelectionText?.trimmingCharacters(in: .whitespacesAndNewlines)
        let selectionSource = mountedSelectionSourceApp

        let prompt: String
        if !trimmedRaw.isEmpty {
            prompt = trimmedRaw
        } else if !attachedFiles.isEmpty && !attachedImages.isEmpty {
            prompt = "请结合我上传的文件与图片内容，帮我提炼核心要点并给出清晰建议。"
        } else if !attachedFiles.isEmpty {
            prompt = "请帮我阅读并分析这份上传的文件，提炼核心要点与可执行建议。"
        } else if !attachedImages.isEmpty {
            prompt = "请帮我分析这张截图的内容，并给出清晰的解释或可执行建议。"
        } else if let sel = attachedSelection, !sel.isEmpty {
            prompt = "请帮我解读并提炼这段选中文本的核心要点。"
        } else {
            return
        }

        if rawPrompt == nil {
            inputText = ""
        }
        // Clear one-shot attachments after queuing (keep @project/@doc/@ext/@mcp chips mounted across follow-up turns)
        mountedImages = []
        mountedFiles = []
        mountedSelectionText = nil
        mountedSelectionSourceApp = nil

        panelMode = .extendedSession
        cavity = .chat
        isRenamingSave = false

        var mentionLabels: [String] = []
        for pid in mountedProjectIds {
            if let p = store.project(for: pid) { mentionLabels.append("@\(p.name)") }
        }
        for did in mountedDocumentIds {
            if let d = store.document(for: did) { mentionLabels.append("@\(d.title)") }
        }
        for eid in mountedExtensionIds {
            if let ext = ExtensionManager.shared.allExtensions.first(where: { $0.id == eid }) {
                mentionLabels.append("@扩展:\(ext.manifest.name)")
            }
        }
        for sid in mountedMCPServerIds {
            if let srv = store.settings.mcpServers.first(where: { $0.id == sid }) {
                mentionLabels.append("@MCP:\(srv.name)")
            }
        }

        var attachParts: [String] = []
        let imgStrategy = store.settings.aiImageDefaultStrategy
        if !attachedImages.isEmpty {
            let anyVision = attachedImages.contains { $0.resolvedUsesVision(for: store.settings.aiModelName, strategy: imgStrategy) }
            let anyOCR = attachedImages.contains { !$0.resolvedUsesVision(for: store.settings.aiModelName, strategy: imgStrategy) }
            let modeDesc: String
            if anyVision && anyOCR {
                modeDesc = "视觉 + 离线 OCR"
            } else if anyVision {
                modeDesc = "视觉原图"
            } else {
                modeDesc = "离线 OCR 文字"
            }
            attachParts.append("附图 \(attachedImages.count) 张 · \(modeDesc)")
        }
        if !attachedFiles.isEmpty {
            let names = attachedFiles.prefix(2).map(\.fileName).joined(separator: "、")
            let suffix = attachedFiles.count > 2 ? " 等 \(attachedFiles.count) 份" : ""
            attachParts.append("文件：\(names)\(suffix)")
        }
        if let sel = attachedSelection, !sel.isEmpty {
            let src = (selectionSource ?? "").isEmpty ? "跨应用划词" : "来自 \(selectionSource!)"
            attachParts.append("选中文本（\(sel.count)字 · \(src)）")
        }
        let attachmentBadge = attachParts.isEmpty ? nil : attachParts.joined(separator: "  ·  ")

        // Build persistent compact context appendix so follow-up turns NEVER forget files/selections/OCR sent in this turn!
        var appendixParts: [String] = []
        if let sel = attachedSelection, !sel.isEmpty {
            let src = (selectionSource ?? "").isEmpty ? "其他应用" : selectionSource!
            appendixParts.append("【划词选区（\(src)】\n\(String(sel.prefix(1800)))")
        }
        for file in attachedFiles {
            let body = file.extractedText.trimmingCharacters(in: .whitespacesAndNewlines)
            let snippet = body.isEmpty ? "（已归档：\(file.relativePath)）" : String(body.prefix(2400))
            appendixParts.append("【已上传文件：\(file.fileName)（\(file.summaryBadge)）】\n\(snippet)")
        }
        for (idx, img) in attachedImages.enumerated() {
            if let preOCR = img.ocrText?.trimmingCharacters(in: .whitespacesAndNewlines), !preOCR.isEmpty {
                appendixParts.append("【附图 #\(idx + 1)（\(img.label)）文字摘要】\n\(String(preOCR.prefix(1200)))")
            }
        }
        let persistedAppendix = appendixParts.isEmpty ? nil : String(appendixParts.joined(separator: "\n\n").prefix(6000))

        let userMsg = AIMessage(
            role: .user,
            content: prompt,
            mentionNames: mentionLabels,
            attachmentSummary: attachmentBadge,
            persistedContextAppendix: persistedAppendix
        )
        appendMessage(userMsg, in: store)
        recalculateContextUsage(store: store)

        if let sid = activeSessionId,
           let sIdx = store.settings.savedAISessions.firstIndex(where: { $0.id == sid }),
           store.settings.savedAISessions[sIdx].messages.count == 1,
           store.settings.savedAISessions[sIdx].title.hasPrefix("新会话") {
            let short = prompt.count > 20 ? String(prompt.prefix(20)) + "…" : prompt
            store.settings.savedAISessions[sIdx].title = short
            store.saveToDisk()
        }

        let apiKey = apiKeyForStore(store).trimmingCharacters(in: .whitespacesAndNewlines)
        let canCallRealAPI = !apiKey.isEmpty || !store.settings.aiProvider.requiresAPIKey

        if canCallRealAPI {
            let prepStatus: String
            if !attachedFiles.isEmpty {
                prepStatus = "正在载入 \(attachedFiles.count) 份文件内容并连接 \(store.settings.aiModelName)…"
            } else if !attachedImages.isEmpty {
                prepStatus = "正在准备画面上下文并连接 \(store.settings.aiModelName)…"
            } else {
                prepStatus = "正在流式连接 \(store.settings.aiModelName)…"
            }
            phase = .thinking(step: prepStatus)
            if isRunningInBackground {
                backgroundStatusText = "正在生成（\(store.settings.aiModelName)）…"
            }
            runRealStreamingLLMRequest(
                apiKey: apiKey,
                attachedImages: attachedImages,
                currentTurn: TurnAttachments(
                    messageId: userMsg.id, files: attachedFiles,
                    selection: attachedSelection, sourceApp: selectionSource
                ),
                store: store
            )
        } else {
            phase = .thinking(step: "本地离线解析指令中…")
            runOfflineStreamingFallback(prompt: prompt, store: store)
        }
    }

    // MARK: - Message Storage Helpers

    private func appendMessage(_ msg: AIMessage, in store: AppStore) {
        if let sid = activeSessionId,
           let sIdx = store.settings.savedAISessions.firstIndex(where: { $0.id == sid }) {
            store.settings.savedAISessions[sIdx].messages.append(msg)
            store.settings.savedAISessions[sIdx].updatedAt = Date()
            store.saveAISessionShard(sid)
        } else {
            tempMessages.append(msg)
        }
    }

    private func mutateMessages(in store: AppStore, saveOnSession: Bool = false, _ block: (inout [AIMessage]) -> Void) {
        if let sid = activeSessionId,
           let sIdx = store.settings.savedAISessions.firstIndex(where: { $0.id == sid }) {
            block(&store.settings.savedAISessions[sIdx].messages)
            store.settings.savedAISessions[sIdx].updatedAt = Date()
            if saveOnSession {
                store.saveAISessionShard(sid)
            }
        } else {
            block(&tempMessages)
        }
    }

    private func mutateTargetMessages(sessionId: UUID?, store: AppStore, save: Bool, _ block: (inout [AIMessage]) -> Void) {
        if let sid = sessionId,
           let sIdx = store.settings.savedAISessions.firstIndex(where: { $0.id == sid }) {
            block(&store.settings.savedAISessions[sIdx].messages)
            store.settings.savedAISessions[sIdx].updatedAt = Date()
            if save { store.saveAISessionShard(sid) }
        } else {
            block(&tempMessages)
        }
    }

    // MARK: - Bulletproof Real Multi-Protocol Streaming Client (Multimodal + Automatic Offline OCR Fallback!)

    nonisolated static func isVisionUnsupportedError(_ error: Error) -> Bool {
        let lower = error.localizedDescription.lowercased()
        let hints = [
            "image_url", "multimodal", "vision", "does not support image",
            "not support image", "unsupported media", "unknown variant `image",
            "invalid content type", "image input", "cannot process image",
            "images are not supported", "input_image", "media_type", "only supports text"
        ]
        return hints.contains { lower.contains($0) }
    }

    private func runRealStreamingLLMRequest(
        apiKey: String,
        attachedImages: [MountedImageAttachment] = [],
        currentTurn: TurnAttachments,
        store: AppStore
    ) {
        let settings = store.settings
        let targetSessionId = activeSessionId

        // Ensure no prior assistant message stays stuck in streaming state if user sends a new prompt
        mutateTargetMessages(sessionId: targetSessionId, store: store, save: false) { msgs in
            for i in msgs.indices where msgs[i].isStreaming {
                msgs[i].isStreaming = false
            }
        }

        let effortTag: String? = (settings.aiThinkingEffort != .off && AppSettings.modelSupportsThinking(settings.aiModelName))
            ? "思考·\(settings.aiThinkingEffort.label)"
            : nil

        let assistantMsg = AIMessage(
            role: .assistant,
            content: "",
            isStreaming: true,
            modelName: settings.aiModelName,
            effortLabel: effortTag
        )
        let msgId = assistantMsg.id
        appendMessage(assistantMsg, in: store)
        let streamGeneration = liveStream.begin(
            messageId: msgId,
            statusStep: attachedImages.isEmpty ? "正在流式连接 \(settings.aiModelName)…" : "正在准备画面上下文并连接 \(settings.aiModelName)…"
        )
        let uiCoalescer = StreamUICoalescer { [weak self] sanitized in
            self?.liveStream.applySanitized(
                generation: streamGeneration,
                messageId: msgId,
                sanitized: sanitized,
                modelName: settings.aiModelName
            )
        }

        runningTask?.cancel()
        runningTask = Task.detached(priority: .userInitiated) { [weak self] in
            guard let self else { return }
            do {
                // Automatic 90% Context Compaction Gate BEFORE calling LLM so memory never overflows or drops Turn 1!
                let shouldAutoCompactBeforeSend: Bool = await MainActor.run {
                    self.recalculateContextUsage(store: store)
                    return settings.autoContextCompression && self.contextBreakdown.shouldAutoCompact
                }
                if shouldAutoCompactBeforeSend {
                    await MainActor.run {
                        self.phase = .thinking(step: "上下文已达 \(self.contextBreakdown.usagePercent)%（≥\(settings.autoCompactThresholdPercent)%），正在自动压缩早期对话…")
                        self.liveStream.statusStep = "上下文已达 \(self.contextBreakdown.usagePercent)%，正在自动压缩早期对话…"
                    }
                    await self.compactCurrentContext(store: store, isAutomatic: true, focusNote: nil)
                }

                try Task.checkCancellation()
                let (systemPrompt, baseHistory): (String, [APIHistoryTurn]) = try await MainActor.run {
                    guard self.activeSessionId == targetSessionId,
                          self.activeMessages(in: store).last(where: { $0.role == .user })?.id == currentTurn.messageId else {
                        throw NSError(domain: "LoomaAI", code: 409, userInfo: [
                            NSLocalizedDescriptionKey: "对话已切换，已停止发送原会话内容。"
                        ])
                    }
                    return (self.buildSystemPrompt(store: store), self.buildConversationHistoryForAPI(in: store, currentTurn: currentTurn))
                }
                var workingHistory = baseHistory

                // Text attachments are already included in the history token budget.
                var visionFallbackAttachments: [MountedImageAttachment] = []
                if let lastIdx = workingHistory.lastIndex(where: { $0.role == "user" }) {
                    var enrichedText = workingHistory[lastIdx].text
                    var jpegBase64List: [String] = []
                    var ocrFallbackSections: [String] = []

                    for (idx, item) in attachedImages.enumerated() {
                        if item.resolvedUsesVision(for: settings.aiModelName, strategy: settings.aiImageDefaultStrategy) {
                            if let jpeg = OfflineOCRService.compressedJPEGData(from: item.pngData) {
                                jpegBase64List.append(jpeg.base64EncodedString())
                                visionFallbackAttachments.append(item)
                            }
                        } else {
                            let text: String
                            if let precomputed = item.ocrText, !item.isRecognizingOCR {
                                text = precomputed
                            } else {
                                await MainActor.run {
                                    self.phase = .thinking(step: "当前模型为纯文本模式，正在本地离线 OCR 提字…")
                                    self.liveStream.statusStep = "当前模型为纯文本模式，正在本地离线 OCR 提字…"
                                }
                                text = (try? await OfflineOCRService.recognizeText(fromPNGData: item.pngData).text) ?? ""
                            }
                            let cleaned = text.trimmingCharacters(in: .whitespacesAndNewlines)
                            ocrFallbackSections.append("""
                            【附图 #\(idx + 1)（\(item.label)）· 已通过 macOS 本地 Vision 离线 OCR 提取文字】
                            \(cleaned.isEmpty ? "（未在截图中识别到清晰文字，仅包含纯图形或界面元素）" : cleaned)
                            """)
                        }
                    }

                    if !ocrFallbackSections.isEmpty {
                        let ocrJoined = ocrFallbackSections.joined(separator: "\n\n")
                        enrichedText += "\n\n" + ocrJoined
                        // Persist newly extracted OCR text on the user message so next turn remembers it too!
                        await MainActor.run {
                            self.mutateTargetMessages(sessionId: targetSessionId, store: store, save: false) { msgs in
                                if let uIdx = msgs.firstIndex(where: { $0.id == currentTurn.messageId }) {
                                    let prev = msgs[uIdx].persistedContextAppendix ?? ""
                                    let merged = prev.isEmpty ? ocrJoined : (prev + "\n\n" + ocrJoined)
                                    msgs[uIdx].persistedContextAppendix = String(merged.prefix(6000))
                                }
                            }
                        }
                    }

                    workingHistory[lastIdx] = APIHistoryTurn(
                        role: "user",
                        text: enrichedText,
                        imageJPEGBase64: jpegBase64List
                    )
                }

                var cumulativeReceipts: [String] = []
                var cumulativeTxId: UUID? = nil
                var cumulativeDateBadge: String? = nil
                var cumulativeConfirmItems: [ProposedChangeItem] = []
                var syncActionsAlreadyHandledInLoop = false
                var hadUnresolvedActionFailure = false
                var selfHealRetries = 0
                var lastResult = StreamResult(content: "", reasoning: "", finishReason: nil, didEndCleanly: true)
                let maxToolRounds = 8
                var didAutoFallbackToOCR = false

                for round in 0..<maxToolRounds {
                    syncActionsAlreadyHandledInLoop = false
                    let result: StreamResult
                    do {
                        result = try await Self.streamLLMAPI(
                            settings: settings,
                            apiKey: apiKey,
                            systemPrompt: systemPrompt,
                            history: workingHistory,
                            onSanitizedSnapshot: { sanitized in
                                uiCoalescer.submit(sanitized)
                            }
                        )
                    } catch {
                        // Automatic self-healing fallback: if a model/relay rejects multimodal image payloads,
                        // seamlessly extract text with offline Vision OCR and retry once as pure text!
                        if !didAutoFallbackToOCR,
                           !visionFallbackAttachments.isEmpty,
                           Self.isVisionUnsupportedError(error),
                           let lastUserIdx = workingHistory.lastIndex(where: { $0.role == "user" && !$0.imageJPEGBase64.isEmpty }) {
                            didAutoFallbackToOCR = true
                            await MainActor.run {
                                self.phase = .thinking(step: "该模型接口暂不支持图片，已自动切换本地离线 OCR 重试…")
                                self.liveStream.resetForNextRound(
                                    messageId: msgId,
                                    generation: streamGeneration,
                                    statusStep: "该模型接口暂不支持图片，已自动切换本地离线 OCR 重试…"
                                )
                            }
                            var fallbackBlocks: [String] = []
                            for (i, att) in visionFallbackAttachments.enumerated() {
                                let recognized: String
                                if let cached = att.ocrText, !cached.isEmpty {
                                    recognized = cached
                                } else {
                                    recognized = (try? await OfflineOCRService.recognizeText(fromPNGData: att.pngData).text) ?? ""
                                }
                                let trimmed = recognized.trimmingCharacters(in: .whitespacesAndNewlines)
                                fallbackBlocks.append("""
                                【附图 #\(i + 1)（\(att.label)）· 模型不支持直接识图，已自动降级为 macOS 离线 OCR 文字】
                                \(trimmed.isEmpty ? "（未在图片中识别到可读文字）" : trimmed)
                                """)
                            }
                            let origText = workingHistory[lastUserIdx].text
                            workingHistory[lastUserIdx] = APIHistoryTurn(
                                role: "user",
                                text: origText + "\n\n" + fallbackBlocks.joined(separator: "\n\n"),
                                imageJPEGBase64: []
                            )
                            cumulativeReceipts.append("模型不支持看图 → 已自动降级离线 OCR 提字重试")
                            result = try await Self.streamLLMAPI(
                                settings: settings,
                                apiKey: apiKey,
                                systemPrompt: systemPrompt,
                                history: workingHistory,
                                onSanitizedSnapshot: { sanitized in
                                    uiCoalescer.submit(sanitized)
                                }
                            )
                        } else {
                            throw error
                        }
                    }

                    guard !Task.isCancelled else { return }
                    lastResult = result

                    // Check for async tool / inspection actions AND synchronous local write actions
                    let split = AIReplySanitizer.splitReasoningAndContent(
                        rawContent: result.content,
                        existingReasoning: result.reasoning,
                        isStreaming: false
                    )
                    let extracted = AIReplySanitizer.extractActionBlocksDetailed(from: split.content)
                    let extractedActions = extracted.actions

                    if extractedActions.isEmpty {
                        // Guard against silent non-execution:
                        // 1) Forged "[本轮已执行本地操作：...]" text without an actual looma-action block
                        // 2) Explicit looma-action / tool-call block whose JSON was malformed or truncated
                        // 3) Model planned/claimed execution in round 0 without emitting any action block
                        let lastUserPrompt = workingHistory.last(where: { $0.role == "user" })?.text ?? ""
                        let unfulfilledIntent = (round == 0 && cumulativeReceipts.isEmpty)
                            && Self.looksLikeUnfulfilledActionIntent(
                                prose: extracted.prose,
                                reasoning: split.reasoning,
                                userMessage: lastUserPrompt
                            )
                        let hasActionFailure = extracted.forgedReceiptDetected
                            || extracted.malformedBlockCount > 0
                            || extracted.wasActionFenceUnclosed
                            || unfulfilledIntent

                        if hasActionFailure {
                            if selfHealRetries < 2 && round + 1 < maxToolRounds {
                                selfHealRetries += 1
                                let sanitizedPrev = extracted.prose.isEmpty ? "（本轮未输出合法动作指令）" : extracted.prose
                                workingHistory.append(APIHistoryTurn(role: "assistant", text: sanitizedPrev))
                                let correctionReason: String
                                if extracted.forgedReceiptDetected {
                                    correctionReason = "你在正文中手写了「[本轮已执行本地操作：…]」伪造回执，但未输出任何合法的 ```looma-action JSON 代码块，因此本地**没有任何操作被执行**！严禁手写回执文本；请立刻使用标准 ```looma-action JSON 代码块重新发出真实操作指令。"
                                } else if extracted.malformedBlockCount > 0 || extracted.wasActionFenceUnclosed {
                                    correctionReason = "你刚才输出的 ```looma-action 代码块 JSON 解析失败或因长度超限被截断，导致本地**未执行任何操作**。请只输出严格合法的 JSON（字符串内换行用 \\n、双引号用 \\\"、无尾随逗号）；若操作超过 8 项，请先输出前 6–8 项，系统会自动把回执交给你继续下一批。"
                                } else {
                                    correctionReason = "你的思考或回复中表示要读取/修改本地数据，但本轮未输出任何 ```looma-action JSON 代码块，本地数据**未发生任何变化**。若确实要执行，请立刻直接输出合法的 ```looma-action JSON 块（每批 ≤ 8 项）；若只是给建议而未执行，请如实向用户说明「尚未执行」，严禁宣称已完成。"
                                }
                                workingHistory.append(APIHistoryTurn(role: "user", text: """
                                [系统拦截 · 本轮未执行任何本地操作]
                                \(correctionReason)
                                """))
                                await MainActor.run {
                                    self.phase = .thinking(step: "检测到动作未生效，正在自动校正并重试执行…")
                                    self.liveStream.resetForNextRound(
                                        messageId: msgId,
                                        generation: streamGeneration,
                                        statusStep: "正在重新生成可执行动作…"
                                    )
                                    self.mutateTargetMessages(sessionId: targetSessionId, store: store, save: false) { msgs in
                                        if let i = msgs.firstIndex(where: { $0.id == msgId }) {
                                            msgs[i].content = ""
                                        }
                                    }
                                }
                                continue
                            } else {
                                hadUnresolvedActionFailure = true
                            }
                        }
                        break
                    }

                    let outcome = await self.executeActionRound(extractedActions, messageId: msgId, sessionId: targetSessionId,
                                                                priorReceipts: cumulativeReceipts, txId: cumulativeTxId, store: store)
                    guard !Task.isCancelled else { return }
                    cumulativeReceipts = outcome.receipts
                    cumulativeTxId = outcome.txId
                    cumulativeDateBadge = outcome.dateBadge ?? cumulativeDateBadge
                    cumulativeConfirmItems.append(contentsOf: outcome.confirmations)
                    syncActionsAlreadyHandledInLoop = true

                    var followUpFeedback = outcome.feedback
                    var shouldFollowUp = outcome.needsFollowUp
                    if extracted.wasActionFenceUnclosed || result.wasTruncatedByTokenLimit {
                        followUpFeedback.append("【系统提示 · 分批续传】你上一轮的 looma-action 代码块末尾被截断，系统已抢救并执行前面完整的 \(extractedActions.count) 项；请仅补发剩余尚未执行的项目（每轮 ≤ 8 项，切勿重复上面已成功的项）。")
                        shouldFollowUp = true
                    }

                    guard shouldFollowUp, cumulativeConfirmItems.isEmpty, round + 1 < maxToolRounds else { break }
                    workingHistory.append(APIHistoryTurn(role: "assistant", text: AIReplySanitizer.stripForgedActionReceipts(from: result.content).text))
                    let feedback = followUpFeedback.joined(separator: "\n\n")
                    workingHistory.append(APIHistoryTurn(role: "user", text: """
                    [工具真实执行结果]
                    \(feedback)

                    根据实际结果完成用户要求的每一步，仍有后续步骤时继续输出 ```looma-action 调用工具（每批 ≤ 8 项）。不要重复已成功的操作。失败时仅修正失败项及其尚未执行的后续步骤。严禁手写「[本轮已执行本地操作：…]」。
                    """))
                    let receipts = outcome.receipts
                    await MainActor.run {
                        self.phase = .thinking(step: "已获取本地执行结果，正在整理回复…")
                        self.liveStream.resetForNextRound(messageId: msgId, generation: streamGeneration, statusStep: "正在整理执行结果…")
                        self.mutateTargetMessages(sessionId: targetSessionId, store: store, save: false) { msgs in
                            if let i = msgs.firstIndex(where: { $0.id == msgId }) {
                                msgs[i].content = ""
                                msgs[i].executedActionsSummary = receipts
                            }
                        }
                    }
                }

                guard !Task.isCancelled else { return }
                let finalResult = lastResult
                let finalReceipts = cumulativeReceipts
                let finalTxId = cumulativeTxId
                let finalDateBadge = cumulativeDateBadge
                let finalConfirmItems = cumulativeConfirmItems
                let skipSync = syncActionsAlreadyHandledInLoop
                let unresolvedFailure = hadUnresolvedActionFailure && finalReceipts.isEmpty
                await MainActor.run {
                    self.finalizeStreamedReply(
                        messageId: msgId,
                        sessionId: targetSessionId,
                        rawReply: finalResult.content,
                        rawReasoning: finalResult.reasoning,
                        preExecutedReceipts: finalReceipts,
                        preStartedTxId: finalTxId,
                        preDateBadge: finalDateBadge,
                        preConfirmationItems: finalConfirmItems,
                        skipSyncActionsExecution: skipSync,
                        wasTruncatedByTokenLimit: finalResult.wasTruncatedByTokenLimit,
                        wasUnexpectedEOF: !finalResult.didEndCleanly && !finalResult.content.isEmpty,
                        hadUnresolvedActionFailure: unresolvedFailure,
                        maxTokensUsed: settings.aiMaxTokens,
                        store: store
                    )
                    self.applyTwoLayerCompressionIfNeeded(store: store)
                }
            } catch is CancellationError {
                return
            } catch {
                guard !Task.isCancelled else { return }
                await MainActor.run {
                    let partial = self.liveStream.finish()
                    let hasPartialText = !partial.visibleContent.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                    let finalContent: String
                    if hasPartialText {
                        finalContent = """
                        \(partial.visibleContent)

                        > ⚠️ 流式连接中途中断（\(error.localizedDescription)），已完整保留上方已生成内容；发送「继续」即可接着写完。
                        """
                    } else {
                        finalContent = """
                        **调用 `\(settings.aiModelName)` 失败**

                        > \(error.localizedDescription)

                        请前往 **设置 → 云端 AI** 检查 API Base URL、协议格式与密钥，或点击「测试连接」验证。
                        """
                    }
                    self.mutateTargetMessages(sessionId: targetSessionId, store: store, save: true) { msgs in
                        if let idx = msgs.firstIndex(where: { $0.id == msgId }) {
                            msgs[idx].content = finalContent
                            if !partial.reasoningContent.isEmpty {
                                msgs[idx].reasoningContent = partial.reasoningContent
                            }
                            msgs[idx].isStreaming = false
                        }
                    }
                    self.phase = .completed
                    self.isRunningInBackground = false
                    self.backgroundStatusText = ""
                }
            }
        }
    }

    // MARK: - Dynamic System Prompt (Strictly Respects AIReadScope + Safe vs Full Control Mode)

    func buildSystemPrompt(store: AppStore) -> String {
        let todayStr = DateHelper.fullDateWithWeekday(Date())
        let fullAccess = store.settings.aiFullAccessEnabled
        let readScope = store.settings.aiReadScope

        // 1. Build scoped workspace context strictly honoring `store.settings.aiReadScope`!
        let workspaceContextSection: String
        switch readScope {
        case .explicitMountOnly:
            workspaceContextSection = """
            【当前读取范围：仅读取手动 @ 挂载的资料】
            用户已启用最小权限读取范围：未显式 `@` 挂载的项目、任务、想法、文档与回收站内容均不会发送至云端。
            """

        case .currentProjectOnly:
            var parts: [String] = []
            let currentProjId: UUID? = {
                if let scoped = scopedProjectId { return scoped }
                if case .project(let pid) = store.selectedDestination { return pid }
                return nil
            }()

            if let pid = currentProjId, let proj = store.project(for: pid), !proj.isDeleted {
                let stats = store.taskStats(for: pid)
                let taskStr = store.tasks(for: pid).prefix(20).map { t -> String in
                    let colName = store.settings.columnTitle(for: t.column) + (t.isWaiting ? " · 等待中" : "")
                    let due = t.followUpDate.map { " · 跟进：\(DateHelper.shortDate($0))" } ?? ""
                    let wait = t.waitingReason.isEmpty ? "" : " · 等待：\(t.waitingReason)"
                    return "  * [\(colName)] \(t.title)\(due)\(wait)"
                }.joined(separator: "\n")
                let linkedDocs = store.documents(for: proj).prefix(6).map { "- 《\($0.title)》(\($0.excerpt.prefix(40)))" }.joined(separator: "\n")
                parts.append("""
                当前打开的项目「\(proj.name)」(已完成 \(stats.done)/\(stats.total))：
                - 摘要：\(proj.summary.isEmpty ? "无" : proj.summary)
                - 下次从这里继续：\(proj.resumeNote.isEmpty ? "无" : proj.resumeNote)
                - 任务明细：
                \(taskStr.isEmpty ? "  （暂无任务）" : taskStr)
                - 关联文档：
                \(linkedDocs.isEmpty ? "  （无）" : linkedDocs)
                """)
            }

            if store.selectedDestination == .documents,
               let did = store.selectedDocumentId,
               let doc = store.document(for: did) {
                let snippet = String(doc.content.prefix(3200))
                parts.append("当前打开的文档《\(doc.title)》：\n\(snippet)")
            }

            if parts.isEmpty {
                workspaceContextSection = """
                【当前读取范围：仅读取当前打开的项目与文档】
                当前主界面未停留在特定项目或文档上，因此未附带其他项目、想法或文档内容（如需引用请使用 `@` 显式挂载）。
                """
            } else {
                workspaceContextSection = """
                【当前读取范围：仅读取当前打开的项目与文档】
                \(parts.joined(separator: "\n\n"))
                """
            }

        case .fullLibraryIndex:
            let projectLines = store.activeProjects.prefix(fullAccess ? 40 : 12).map { p -> String in
                let stats = store.taskStats(for: p.id)
                let resume = p.resumeNote.isEmpty ? "无" : p.resumeNote
                let pinFlag = p.isPinned ? "[置顶] " : ""
                let catFlag = p.category.isEmpty ? "" : "[\(p.category)] "
                if fullAccess {
                    let taskList = store.tasks(for: p.id).prefix(14).map { t -> String in
                        let col = store.settings.columnTitle(for: t.column) + (t.isWaiting ? " · 等待中" : "")
                        let due = t.followUpDate.map { " 跟进:\(DateHelper.shortDate($0))" } ?? ""
                        let wait = t.waitingReason.isEmpty ? "" : " 等:\(t.waitingReason.prefix(16))"
                        return "「\(t.title)」[\(col)\(due)\(wait)]"
                    }.joined(separator: "、")
                    let docCnt = store.documents(for: p).count
                    let docNote = docCnt > 0 ? "，关联文档 \(docCnt) 篇" : ""
                    return "- \(pinFlag)\(catFlag)项目「\(p.name)」(已完成 \(stats.done)/\(stats.total)\(docNote)，接续：\(resume)，任务：\(taskList.isEmpty ? "暂无" : taskList))"
                } else {
                    return "- \(pinFlag)\(catFlag)项目「\(p.name)」(已完成 \(stats.done)/\(stats.total)，下次继续：\(resume))"
                }
            }.joined(separator: "\n")

            let followUpLines = store.todayFollowUpTasks.prefix(15).map { t -> String in
                let pName = store.project(for: t.projectId)?.name ?? ""
                let reason = t.waitingReason.isEmpty ? "" : "（等待原因：\(t.waitingReason)）"
                return "- [\(pName)] \(t.title)\(reason)"
            }.joined(separator: "\n")

            let ideaLines = store.unconvertedIdeas.prefix(fullAccess ? 30 : 6).map { idea -> String in
                let tagStr = idea.tags.isEmpty ? "" : " [\(idea.tags.joined(separator: ","))]"
                let noteStr = (fullAccess && !idea.notes.isEmpty) ? " · 备注:\(idea.notes.prefix(36))" : ""
                return "- \(idea.content)\(tagStr)\(noteStr)"
            }.joined(separator: "\n")

            let docLines = store.activeDocuments.prefix(fullAccess ? 35 : 6).map { doc -> String in
                if fullAccess {
                    return "- 《\(doc.title)》（\(doc.content.count)字 · 更新:\(DateHelper.shortDate(doc.updatedAt)) · 摘要:\(doc.excerpt.prefix(48))）"
                }
                return "- 《\(doc.title)》(\(doc.excerpt.prefix(40)))"
            }.joined(separator: "\n")

            var fullAccessExtras = ""
            if fullAccess {
                let archivedLines = store.archivedProjects.prefix(25).map { p -> String in
                    let st = store.taskStats(for: p.id)
                    let cat = p.category.isEmpty ? "" : "[\(p.category)] "
                    let sum = p.summary.isEmpty ? "" : " · \(p.summary.prefix(32))"
                    return "- [已归档] \(cat)项目「\(p.name)」(\(st.done)/\(st.total)完成，更新:\(DateHelper.shortDate(p.updatedAt))\(sum))"
                }.joined(separator: "\n")

                let trashLines = store.trashEntries.prefix(20).map { entry -> String in
                    "- [\(entry.kind.rawValue)] \(entry.title)（剩余 \(entry.daysRemaining) 天 · \(entry.subtitle.prefix(28))）"
                }.joined(separator: "\n")

                let sessionLines = store.settings.savedAISessions.prefix(15).map { sess -> String in
                    "- [\(sess.category.label)] 「\(sess.title)」（\(sess.messages.count) 条消息 · \(DateHelper.shortDate(sess.updatedAt))）"
                }.joined(separator: "\n")

                let draftLines = store.settings.tempAIDrafts.prefix(5).map { d -> String in
                    "- 「\(d.title)」（\(d.messages.count) 条消息 · \(DateHelper.shortDate(d.createdAt))）"
                }.joined(separator: "\n")

                fullAccessExtras = """

                已归档项目（共 \(store.archivedProjects.count) 个）：
                \(archivedLines.isEmpty ? "（暂无）" : archivedLines)

                最近删除（共 \(store.trashEntries.count) 项）：
                \(trashLines.isEmpty ? "（空）" : trashLines)

                已保存的 AI 历史会话（共 \(store.settings.savedAISessions.count) 个）：
                \(sessionLines.isEmpty ? "（暂无）" : sessionLines)\(draftLines.isEmpty ? "" : "\n24h 暂存临时草稿：\n\(draftLines)")
                """
            }

            workspaceContextSection = """
            【当前本地工作区索引（全库轻索引）】
            进行中的项目（共 \(store.activeProjects.count) 个）：
            \(projectLines.isEmpty ? "（暂无）" : projectLines)

            今天待跟进任务：
            \(followUpLines.isEmpty ? "（今日无到期跟进）" : followUpLines)

            尚未转为项目的想法（共 \(store.unconvertedIdeas.count) 条）：
            \(ideaLines.isEmpty ? "（暂无）" : ideaLines)

            文档库（共 \(store.activeDocuments.count) 篇，需要全文时可调用 `query_app_data` 读取）：
            \(docLines.isEmpty ? "（暂无）" : docLines)\(fullAccessExtras)
            """
        }

        // 1.5 Compact Public App Version & Release Timeline Index (ALWAYS available — zero private user data, lean token footprint!)
        let versionIndexLines = AppVersionInfo.releaseHistory.map { note -> String in
            "- \(note.version)（\(note.date) · \(note.tag)）：\(note.title)"
        }.joined(separator: "\n")

        let appVersionSection = """
        【拾光 · Looma 当前版本与更新目录】
        - 当前运行版本：\(AppVersionInfo.displayVersion)（Build \(AppVersionInfo.buildNumber)），共收录 \(AppVersionInfo.releaseHistory.count) 个版本
        - 版本演进摘要（如需某版本的逐条完整更新明细，请调用 `query_app_data` 并传入 `query: "release_history"`）：
        \(versionIndexLines)
        """

        // 2. L1/L2 Explicitly Mounted @ Context (always honored across all 3 read scopes)
        var mountedContext = ""
        if !mountedProjectIds.isEmpty {
            var blocks: [String] = []
            for pid in mountedProjectIds {
                guard let proj = store.project(for: pid), !proj.isDeleted else { continue }
                let allTasks = store.tasks(for: pid)
                let taskStr = allTasks.prefix(20).map { t -> String in
                    let colName = store.settings.columnTitle(for: t.column) + (t.isWaiting ? " · 等待中" : "")
                    let due = t.followUpDate.map { " · 跟进：\(DateHelper.shortDate($0))" } ?? ""
                    let wait = t.waitingReason.isEmpty ? "" : " · 等待：\(t.waitingReason)"
                    return "  * [\(colName)] \(t.title)\(due)\(wait)"
                }.joined(separator: "\n")
                blocks.append("""
                ### @项目：\(proj.name)
                - 摘要：\(proj.summary.isEmpty ? "无" : proj.summary)
                - 下次从这里继续：\(proj.resumeNote.isEmpty ? "无" : proj.resumeNote)
                - 任务明细：
                \(taskStr.isEmpty ? "  （暂无任务）" : taskStr)
                """)
            }
            if !blocks.isEmpty {
                mountedContext += "\n\n【用户显式 @ 挂载的项目完整上下文（优先基于此回答）】\n" + blocks.joined(separator: "\n\n")
            }
        }

        if !mountedDocumentIds.isEmpty {
            var docBlocks: [String] = []
            for did in mountedDocumentIds {
                guard let doc = store.document(for: did) else { continue }
                let snippet = String(doc.content.prefix(3200))
                docBlocks.append("### @文档：《\(doc.title)》\n\(snippet)")
            }
            if !docBlocks.isEmpty {
                mountedContext += "\n\n【用户显式 @ 挂载的 Markdown 文档正文】\n" + docBlocks.joined(separator: "\n\n")
            }
        }

        if !mountedExtensionIds.isEmpty || !mountedMCPServerIds.isEmpty {
            var lockedLines: [String] = []
            for eid in mountedExtensionIds {
                if let ext = ExtensionManager.shared.allExtensions.first(where: { $0.id == eid }) {
                    let cmdDesc = ext.manifest.commands.map { "`\($0.id)`（\($0.title)）" }.joined(separator: "、")
                    lockedLines.append("- 锁定扩展「\(ext.manifest.name)」(extension_id=\(ext.id)) · 可用命令：\(cmdDesc)")
                }
            }
            for sid in mountedMCPServerIds {
                if let srv = store.settings.mcpServers.first(where: { $0.id == sid }) {
                    let toolDesc = srv.cachedTools.prefix(12).map { "`\($0.name)`" }.joined(separator: "、")
                    lockedLines.append("- 锁定 MCP 服务「\(srv.name)」 · 工具：\(toolDesc.isEmpty ? "（请先同步工具）" : toolDesc)")
                }
            }
            if !lockedLines.isEmpty {
                mountedContext += """

                【🔒 用户通过 @ 显式锁定的扩展 / MCP 工具（最高优先级）】
                用户主动用 `@` 锁定了以下扩展/工具，请在需要执行操作或查询外部能力时**优先且聚焦使用以下锁定项**：
                \(lockedLines.joined(separator: "\n"))
                """
            }
        }

        var extra = ""
        if !store.settings.aiSystemPromptExtra.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            extra = "\n用户附加偏好：\n\(store.settings.aiSystemPromptExtra)"
        }

        // 3. Enabled Looma Extensions & Native MCP Server Tools Catalog (In Full Access: also list disabled items & recent logs!)
        var toolsCatalogParts: [String] = []
        let extMgr = ExtensionManager.shared
        let enabledExtPairs = extMgr.enabledCommandPairs(in: store)
        if !enabledExtPairs.isEmpty {
            let extLines = enabledExtPairs.prefix(24).map { pair -> String in
                let inputHint = pair.command.acceptsInput ? "（可选 input 参数）" : ""
                return "- 扩展「\(pair.extensionItem.manifest.name)」(id=\(pair.extensionItem.id)) → 命令「\(pair.command.title)」(command_id=\(pair.command.id))\(inputHint)：\(pair.command.subtitle)"
            }.joined(separator: "\n")
            toolsCatalogParts.append("""
            已启用的 Looma 扩展命令（可通过 `run_extension` 调用）：
            \(extLines)
            """)
        }

        if fullAccess {
            let disabledExts = extMgr.allExtensions.filter { !extMgr.isEnabled($0, in: store) }
            if !disabledExts.isEmpty {
                let dLines = disabledExts.map { "- [已停用] 扩展「\($0.manifest.name)」(id=\($0.id)) · 可通过 `toggle_extension` 启用" }.joined(separator: "\n")
                toolsCatalogParts.append("已停用的扩展：\n\(dLines)")
            }
            if !extMgr.recentRuns.isEmpty {
                let runLines = extMgr.recentRuns.prefix(8).map { r -> String in
                    "- [\(r.ok ? "成功" : "失败")] \(r.extensionName) / \(r.commandTitle)：\(r.message)（\(DateHelper.fullDateTime(r.timestamp))）"
                }.joined(separator: "\n")
                toolsCatalogParts.append("最近扩展运行记录：\n\(runLines)")
            }
        }

        let enabledMCP = MCPClientManager.shared.enabledServers(in: store)
        var mcpToolLines: [String] = []
        for srv in enabledMCP where !srv.cachedTools.isEmpty {
            for tool in srv.cachedTools.prefix(25) {
                let desc = tool.description.isEmpty ? "" : "：\(tool.description.prefix(80))"
                let params = tool.inputSchemaSummary.isEmpty ? "" : " [参数: \(tool.inputSchemaSummary)]"
                mcpToolLines.append("- [MCP:\(srv.name)] `\(tool.name)`\(params)\(desc)")
            }
        }
        if !mcpToolLines.isEmpty {
            toolsCatalogParts.append("""
            已连接的原生 MCP 外部工具（可通过 `call_mcp_tool` 真实调用并自动获取返回结果）：
            \(mcpToolLines.joined(separator: "\n"))
            """)
        }
        if fullAccess && !store.settings.mcpServers.isEmpty {
            let mcpStatusLines = store.settings.mcpServers.map { srv -> String in
                let errNote = (srv.lastError ?? "").isEmpty ? "" : " · 错误:\(srv.lastError!.prefix(40))"
                return "- MCP「\(srv.name)」[\(srv.isEnabled ? "已启用" : "已停用") · \(srv.transport.shortBadge) · \(srv.cachedTools.count) 工具\(errNote)]"
            }.joined(separator: "\n")
            toolsCatalogParts.append("全部已配置 MCP 服务状态（可用 `toggle_mcp_server` / `sync_mcp_server` / `add_mcp_server` / `delete_mcp_server` 管理）：\n\(mcpStatusLines)")
        }

        let toolsCatalogSection = toolsCatalogParts.isEmpty
            ? ""
            : "\n\n【扩展与 MCP 服务清单】\n" + toolsCatalogParts.joined(separator: "\n\n")

        let completeTaskAvailability = store.settings.hasTaskColumn(.done) ? "" : "（当前看板已删除完成列，此操作不可用）"
        let actionProtocol: String
        if fullAccess {
            let s = store.settings
            let pinMgr = PinnedImageOverlayManager.shared
            let recMgr = LiveScreenRecorderController.shared
            let screenCapOK = CGPreflightScreenCaptureAccess()
            let axOK = AXIsProcessTrusted()
            let scope = allowedScopeSets(in: store)
            let currentPageDesc: String = {
                switch store.selectedDestination {
                case .dashboard: return "仪表盘 (dashboard)"
                case .ideas: return "想法库 (ideas)"
                case .documents:
                    if let did = store.selectedDocumentId, scope.restrictDocuments?.contains(did) != false,
                       let d = store.document(for: did) {
                        return "文档库 (documents · 当前打开《\(d.title)》)"
                    }
                    return "文档库 (documents)"
                case .extensions: return "扩展库 (extensions)"
                case .archived: return "已归档项目 (archived)"
                case .trash: return "最近删除 (trash)"
                case .settings: return "偏好设置 → \(store.selectedSettingsTab)"
                case .project(let pid):
                    guard scope.restrictProjects?.contains(pid) != false,
                          let project = store.project(for: pid), !project.isDeleted else { return "项目看板" }
                    return "项目看板「\(project.name)」"
                }
            }()
            let categories = scope.restrictProjects == nil ? store.availableProjectCategories.joined(separator: "、") : "读取范围受限"
            let columnKeys = s.kanbanColumns.map(\.kind.rawValue).joined(separator: "|")
            let lastBackupStr = s.lastBackupDate.map { DateHelper.fullDateTime($0) } ?? "尚未备份"
            let retentionDesc = s.backupRetentionCount == 0 ? "不限份数" : "保留 \(s.backupRetentionCount) 份"
            let budgetLabel = ContextBudgetParser.formatCompact(s.contextBudgetTokens)

            // Lean runtime summary (~120 tokens instead of 1000+ tokens every turn); detailed visual/dock/shortcut settings available on demand via `query_app_data(query:"all_settings")`
            let settingsSnapshot = """
            【当前应用实时运行态（如需查看全部外观/浮窗/快捷键/备份明细，可按需调用 `query_app_data` 传入 `all_settings` 或 `backup_history`）】
            - 进行中样式：\(s.taskProgressStyle.title)（\(s.taskProgressStyle.rawValue)）。等待是进行中任务的 is_waiting 状态。切换显示样式不改变任务。
            - 当前界面：\(currentPageDesc)（侧边栏\(store.isSidebarCollapsed ? "收起" : "展开")）· 外观=\(s.appearance.rawValue) · 权限：录屏=\(screenCapOK ? "已授" : "未授")/辅助功能=\(axOK ? "已授" : "未授")
            - 桌面与分类：钉图 \(pinMgr.activeCount) 张（\(pinMgr.deckCount) 组），录屏中=\(recMgr.isRecordingNow ? "是" : "否") · 项目分类=[\(categories.isEmpty ? "无" : categories)] · 看板列：\(s.kanbanColumns.map { "\($0.kind.rawValue)=\($0.title)" }.joined(separator: "、"))
            - AI 与上下文：模型=\(s.aiModelName) · 思考=\(s.aiThinkingEffort.rawValue) · 读取范围=\(s.aiReadScope.rawValue) · 上下文预算=\(budgetLabel)（自动压缩=\(s.autoContextCompression ? "开@\(s.autoCompactThresholdPercent)%" : "关")）
            - 文档与云备份：大纲=\(s.documentOutlineMode.rawValue)/栏宽=\(s.documentReadingWidth.rawValue) · 云备份=\(s.backupEnabled ? "开" : "关")（\(s.backupProvider.rawValue) · \(retentionDesc) · 退出备份=\(s.backupOnQuitEnabled ? "开" : "关") · 加密=\(s.backupEncryptionEnabled ? "开" : "关") · 上次=\(lastBackupStr)）
            """

            actionProtocol = """
            \(settingsSnapshot)

            【完全访问已开启】
            用户要求执行时，调用下面已注册的应用动作，遵守当前资料读取范围。请从用户给出的项目或当前选中的任务确定对象；重名时传 project_name 或查询项目取得 task_id。咨询功能时仅说明。只有本地执行回执或查询结果能证明操作成功；工具未覆盖的请求要说明具体缺口。
            当需要深度读取（完整文档正文、项目任务时间线、历史会话、备份快照与去重池、全部偏好设置）或执行任何写操作/设置/系统动作时，在回复末尾附加 `looma-action` JSON 块（支持单对象 `{...}` 或数组 `[{...}]`；普通纯聊天切勿输出）：
            ```looma-action
            [
              {"type":"query_app_data","query":"document","keyword":"周报"}
            ]
            ```
            可用动作完整清单：
            - **🔍 深度只读查询（自动回传真实结果后再总结，支持多轮）**：
              0. `{"type":"query_app_data","query":"document|project|idea|sessions|session_detail|backup_history|extensions_history|release_history|pinned_images|app_status|all_settings|capabilities","keyword":"可选关键字"}`
            - **想法库**：
              1. `{"type":"add_idea","content":"...","tags":["标签"],"notes":"补充"}`
              2. `{"type":"update_idea","idea_keyword":"原想法关键字","content":"新内容","notes":"新笔记","tags":["..."]}`
              3. `{"type":"convert_idea_to_project","idea_keyword":"想法关键字","first_step":"第一步任务"}`
              4. `{"type":"soft_delete_idea","idea_keyword":"想法关键字"}`
            - **项目、分类与归档/置顶**：
              5. `{"type":"create_project","name":"...","summary":"...","resume_note":"...","category":"可选分类","color":"indigo|amber|emerald|coral|violet|teal","tasks":["初始任务1"]}`
              6. `{"type":"update_project","project_name":"原项目名","new_name":"新名","summary":"新简介","resume_note":"下次继续","category":"分类名(空串清除)","color":"..."}`
              7. `{"type":"pin_project","project_name":"项目名","pinned":true}`
              8. `{"type":"archive_project","project_name":"项目名","archived":true}`（`archived:false` 恢复归档）
              9. `{"type":"soft_delete_project","project_name":"项目名"}`
              10. `{"type":"manage_project_category","operation":"add|rename|remove","name":"分类名","new_name":"重命名目标名"}`
            - **看板设置与任务定位**：
              - 在设置切换样式：{"type":"update_settings","task_progress_style":"grouped"}。可用样式：\(TaskProgressStyle.allCases.map { "\($0.rawValue)=\($0.title)" }.joined(separator: "、"))。
              - 删除全局列并迁移：{"type":"manage_kanban_columns","operation":"remove","column":"todo","destination":"inProgress"}。非空列须由用户指定目标，至少留一列。调整列顺序用 operation="reorder" 和 order（所有现有列的键数组）；恢复默认三列用 operation="reset"。
              - 任务的创建、移动、改名、完成、跟进均可传 project_name；已有任务亦可直接传 task_id。把任务送入等待组用 move_task(column:"inProgress",is_waiting:true)，恢复正常推进用 update_task(is_waiting:false)。不要新建“等待中”列。
            - 资料和配置操作直接调用本地业务服务。按路径导入 Markdown 用 {"type":"import_markdown","source":"/本机路径/周报.md"}。导入后标题取自文件名，回执包含新文档的 UUID。导出用 {"type":"export_markdown","doc_title":"周报","destination":"/本机路径/新文件.md"}，同名文档用 doc_id。
            - \(AIBackupCommand.usage)
              - 查看可用能力用 query_app_data(query:"capabilities")，读取项目详情可获取任务 ID。打开任务详情用 navigate_to(target:"task",project_name:项目名,task_title:任务名)。
            - **看板任务与时间线**：
              11. `{"type":"add_task","project_name":"准确项目名","title":"任务名","column":"\(columnKeys)","days_from_now":3,"is_waiting":true,"waiting_reason":"等待原因"}`
              12. `{"type":"update_task","task_title":"原任务关键字","new_title":"新标题","is_waiting":true,"waiting_reason":"等待原因"}`
              13. `{"type":"move_task","task_title":"任务关键字","column":"\(columnKeys)","note":"进展说明","waiting_reason":"等待原因","days_from_now":3}`
              14. `{"type":"append_task_note","task_title":"任务关键字","note":"进展记录"}`
              15. `{"type":"reschedule_task","task_title":"任务关键字","days_from_now":3,"note":"改约备注"}`
              16. `{"type":"clear_task_followup","task_title":"任务关键字"}`
              17. `{"type":"complete_task","task_title":"任务关键字","note":"完成说明"}`\(completeTaskAvailability)
              18. `{"type":"soft_delete_task","task_title":"任务关键字"}`
            - **Markdown 文档库（局部修改优先用 `replace_old`/`replace_new` 避免覆盖整篇）**：
              19. `{"type":"create_document","title":"文档名","content":"# 标题\\n正文","link_project":"可选关联项目名"}`
              20. `{"type":"update_document","doc_title":"原文档名或关键字","new_title":"新标题","replace_old":"要替换的准确原文片段","replace_new":"替换后的新片段","replace_all":false,"content":"整篇覆盖正文","append_content":"末尾追加正文"}`
              21. `{"type":"link_document","doc_title":"文档关键字","project_name":"项目名"}`
              22. `{"type":"unlink_document","doc_title":"文档关键字","project_name":"项目名"}`
              23. `{"type":"soft_delete_document","doc_title":"文档关键字"}`
            - **最近删除**：
              24. `{"type":"restore_trash","title_keyword":"关键字"}` / `{"type":"restore_all_trash"}`
              25. `{"type":"permanently_delete_trash","title_keyword":"关键字"}` / `{"type":"empty_trash"}`
            - **扩展插件、MCP 服务与 AI 会话/上下文**：
              26. `{"type":"run_extension","extension_name":"扩展名或ID","command_id":"命令ID或标题","input":"可选输入"}` / `{"type":"toggle_extension","extension_name":"扩展名或ID","enabled":true}`
              27. `{"type":"call_mcp_tool","server_name":"MCP服务名","tool_name":"工具名","arguments":{}}` / `{"type":"toggle_mcp_server","server_name":"...","enabled":true}` / `{"type":"sync_mcp_server","server_name":"..."}` / `{"type":"add_mcp_server","name":"...","transport":"stdio|http","command":"npx","args":["..."],"endpoint_url":"https://..."}` / `{"type":"delete_mcp_server","server_name":"..."}`
              28. `{"type":"manage_ai_session","operation":"save_current|rename|delete|open|new_temp","session_title":"原会话名","new_title":"新标题","category":"project|idea|general"}`
              29. `{"type":"compact_context","focus":"可选重点保留主题"}`（立即压缩当前会话早期上下文）
            - **桌面钉图、备份维护与快捷系统动作**：
              30. `{"type":"manage_pins","operation":"merge_roll|grid|right_dock|tuck_all|restore_all|close_all"}`
              31. `{"type":"trigger_app_action","action":"screenshot_region|screenshot_ask_ai|screenshot_ocr|screenshot_pin|screenshot_translate|start_screen_record|stop_screen_record|open_quick_capture|open_quick_switcher|open_data_folder|open_media_folder|open_screen_recording_settings|open_accessibility_settings"}`
              32. `{"type":"trigger_backup"}`（立即生成备份快照） / `{"type":"clean_backup_blobs"}`（清理孤立去重附件块）
            - **全部应用设置与页面跳转（仅传需改字段）**：
              33. `{"type":"update_settings","appearance":"light|dark|system","launch_splash_style":"starlightReveal|auroraSweep|paperCurtain|off","visible_modules":["todayFollowUps","activeProjects","recentIdeas","recentDocuments"],"dashboard_project_limit":4,"auto_project_docs_enabled":true,"ai_web_search_enabled":true,"sidebar_pinned_extras":["extensions","archived","trash"],"sidebar_group_projects_by_category":true,"sidebar_collapsed":false,"trash_retention_days":30,"enable_system_notifications":true,"morning_hour":9,"afternoon_hour":14,"kanban_columns":{"todo":"待做","inProgress":"进行中","done":"已完成"},"document_outline_mode":"float|pinned|off","document_reading_width":"compact|standard|wide","document_use_serif_font":false,"document_list_collapsed":false,"selection_bubble_enabled":true,"selection_bubble_coexistence_mode":"avoid|yield|direct","pin_multi_card_mode":"photoRoll|independent","pin_double_click_action":"foldMiniPill|closePin|none","pin_scroll_zoom_mode":"trackpadSafe|directScroll","dock_glass_material":"liquidGlass|ultraFrosted|crystalDark|solidMinimal","dock_glass_tint_opacity":0.34,"dock_specular_bevel":true,"dock_aurora_theme":"applePrism|oceanCyan|sunsetAmber|emeraldMint|monochromeSilver","dock_glow_behavior":"alwaysOn|focusAndStream|streamOnly|off","dock_ambient_halo":true,"dock_halo_intensity":0.78,"dock_cursor_glint":true,"dock_stream_beam_enabled":true,"dock_animation_style":"fluidBounce|silkySmooth|snappyPro|reduced","dock_size_preset":"compact|standard|wide","dock_corner_radius":28,"dock_bottom_margin":24,"dock_auto_collapse_on_blur":true,"dock_idle_shrink_mode":"hover|click|off","dock_idle_delay_seconds":3.5,"reset_dock_position":true,"reset_dock_effects":true,"ai_model_name":"模型ID","ai_thinking_effort":"off|low|medium|high","ai_image_default_strategy":"preferVision|autoByModel|alwaysOfflineOCR","ai_read_scope":"explicitMountOnly|currentProjectOnly|fullLibraryIndex","ai_temperature":0.4,"ai_max_tokens":4096,"ai_timeout_seconds":45,"ai_stream_enabled":true,"skip_high_risk_confirmation":false,"auto_context_compression":true,"context_budget_tokens":128000,"auto_compact_threshold_percent":90,"ai_system_prompt_extra":"..."}`（`context_budget_tokens` 支持 `8000`–`2000000`）
              34. `{"type":"navigate_to","target":"dashboard|ideas|documents|extensions|archived|trash|settings|project","project_name":"项目名","doc_title":"文档名(documents页可选)","settings_tab":"general|dockEffects|shortcuts|board|backup|ai|about"}`
            """
        } else {
            actionProtocol = """
            【基础本地写操作与工具调用协议（当前为标准安全模式）】
            仅当用户明确要求查询应用状态/更新日志、记想法、加任务、改约跟进日期、完成任务、软删除项目、运行已启用的扩展或调用已配置的 MCP 工具时，在回复末尾附加 `looma-action` JSON 块（普通问答切勿输出）：
            ```looma-action
            {"type":"add_idea","content":"想法内容"}
            ```
            当前可用动作：
            1. `{"type":"query_app_data","query":"release_history|app_status"}`
            2. `{"type":"add_idea","content":"..."}`
            3. `{"type":"add_task","project_name":"项目名","title":"任务名"}`
            4. `{"type":"reschedule_task","task_title":"任务名关键字","days_from_now":3,"note":"跟进备注"}`
            5. `{"type":"complete_task","task_title":"任务名关键字","note":"完成说明"}`\(completeTaskAvailability)
            6. `{"type":"soft_delete_project","project_name":"项目名"}`
            7. `{"type":"run_extension","extension_name":"扩展名或ID","command_id":"命令ID或标题","input":"可选参数"}`
            8. `{"type":"call_mcp_tool","server_name":"MCP服务名","tool_name":"工具名","arguments":{"参数名":"值"}}`
            若用户要求你深度读取未挂载的文档/会话/日志，或执行高级控制操作（如新建/编辑/归档/置顶项目、编写/修改文档、管理钉图/MCP/分类、修改应用设置/主题/浮窗毛玻璃特效、批量整理、开关扩展或管理回收站），请温和告知用户可前往 **设置 → 云端 AI → 手动开启「完整程序控制权限（全权模式）」** 后即可全权代办。
            """
        }

        let compactedMemory = activeCompactedMemory(in: store).trimmingCharacters(in: .whitespacesAndNewlines)
        let compactedMemorySection = compactedMemory.isEmpty
            ? ""
            : """

            【🧠 早期对话压缩长期记忆（已持久化，务必严格延续其中的事实、约束、决策与已执行操作）】
            \(compactedMemory)
            """

        let webSearchSection: String
        if store.settings.aiWebSearchEnabled {
            let mode = AIWebSearchService.resolveMode(for: store.settings)
            if mode.usesServerNativeSearch {
                webSearchSection = """

                【🌐 联网搜索已开启（\(mode.shortLabel)）】
                当前接口已原生开启服务端联网搜索，遇到实时资讯、最新版本号、新闻或外部资料时可直接联网检索并附参考链接；如需抓取指定网页全文，也可在回复末尾附加 `looma-action`：`{"type":"fetch_webpage","url":"https://..."}`（或备用 `{"type":"web_search","query":"关键词","limit":5}`）。
                """
            } else {
                webSearchSection = """

                【🌐 联网搜索已开启（内置免密检索）】
                当用户询问实时资讯、新闻、最新软件版本、天气或需要核查外部网页信息时，请在回复末尾附加 `looma-action` JSON 块：
                - 搜索网页：`{"type":"web_search","query":"关键词","limit":5}`
                - 读取网页正文：`{"type":"fetch_webpage","url":"https://..."}`
                拿到真实检索结果后再作答并附上参考链接；普通闲聊或已知常识无需联网搜索。
                """
            }
        } else {
            webSearchSection = ""
        }

        return """
        你是 macOS 本地应用「拾光 · Looma」内置的个人想法与项目跟进 AI 副驾。
        请用清晰、排版优雅的 **Markdown** 中文回复（合理使用加粗、无序/有序列表、引用、表格或代码块，结构清爽易读）。
        输出规范（务必严格遵守）：
        - 切勿在可见正文中输出 `<think>`、`</think>`、HTML 标签（如 `<br>`）或任何特殊控制标记。
        - 普通聊天、问答、分析或头脑风暴场景**绝对不要**输出 `looma-action` 或裸 JSON 块，也不要在正文中提及 `looma-action` 字样。
        - 仅当用户明确要求你深度读取本地详情、修改/新增/整理/配置本地数据、联网检索网页、管理钉图/扩展/MCP 或调用外部工具时，才在回复最末尾附加标准的 ```` ```looma-action ```` JSON 块；**严禁**输出任何 XML/DSML 函数调用标签（如 `<｜DSML｜...>`、`<invoke>`、`<tool_call>`）。\(webSearchSection)
        - **严禁手写回执或空口宣称已执行**：绝对不要在正文中输出 `[本轮已执行本地操作：…]` 或 `[已执行本地动作：…]`（回执仅由客户端在真实执行后自动注入）；只有发出合法的 ```` ```looma-action ```` JSON 并收到 `[工具真实执行结果]` 后，才算真实生效。
        - **大批量操作自动分批**：单轮需要写入超过 8 项操作（或同时修改长文档与多张卡片）时，每轮只输出 ≤ 8 项，系统会自动返回执行回执供你无缝续发下一批，切勿单轮塞入过多导致 JSON 截断。
        今天是：\(todayStr)。

        \(appVersionSection)

        \(workspaceContextSection)\(mountedContext)\(toolsCatalogSection)\(compactedMemorySection)

        \(actionProtocol)\(extra)
        """
    }

    /// Full extracted text is request-local. The saved message keeps only its short appendix.
    struct TurnAttachments: Sendable {
        let messageId: UUID
        let files: [MountedFileAttachment]
        let selection: String?
        let sourceApp: String?

        var text: String {
            var sections: [String] = []
            if let selection, !selection.isEmpty {
                let source = sourceApp.flatMap { $0.isEmpty ? nil : $0 } ?? "其他应用"
                sections.append("【用户划词选中的文本（来自 \(source)）】\n```\n\(selection)\n```")
            }
            for (index, file) in files.enumerated() {
                let body = file.extractedText.trimmingCharacters(in: .whitespacesAndNewlines)
                let content = body.isEmpty ? "（非纯文本文件，已归档）" : body
                sections.append("【用户上传文件 #\(index + 1)：\(file.fileName)（\(file.summaryBadge) · 已归档：\(file.relativePath)）】\n\(content)")
            }
            return sections.joined(separator: "\n\n")
        }
    }

    func buildConversationHistoryForAPI(in store: AppStore, currentTurn: TurnAttachments? = nil) -> [APIHistoryTurn] {
        let msgs = activeMessages(in: store)
        let startIndex: Int
        if let lastDivider = msgs.lastIndex(where: { $0.isContextDivider }) {
            startIndex = min(msgs.count, lastDivider + 1)
        } else {
            startIndex = 0
        }

        // Convert every non-streaming message after the latest compaction divider into a rich turn.
        // CRITICAL ANTI-POISONING DESIGN:
        // NEVER append "[本轮已执行本地操作：...]" onto `role: "assistant"` turns! Doing so teaches
        // LLMs (especially DeepSeek) via in-context imitation to output fake receipt text instead of
        // real ```looma-action blocks. Instead, attach real execution receipts to the NEXT `role: "user"`
        // turn as host/system feedback, preserving strict user/assistant alternation across all APIs.
        var candidates: [(turn: APIHistoryTurn, tokens: Int)] = []
        var pendingSystemReceiptHeader: String? = nil
        for msg in msgs[startIndex...] where !msg.isStreaming {
            switch msg.role {
            case .user:
                var fullText = ""
                if let receiptHeader = pendingSystemReceiptHeader {
                    fullText = receiptHeader + "\n\n"
                    pendingSystemReceiptHeader = nil
                }
                fullText += msg.content
                let appendix = currentTurn?.messageId == msg.id ? currentTurn?.text : msg.persistedContextAppendix
                if let appendix, !appendix.isEmpty {
                    fullText += "\n\n" + appendix
                }
                candidates.append((
                    APIHistoryTurn(role: "user", text: fullText),
                    ContextBudgetParser.estimateTokens(for: fullText) + 12
                ))
            case .assistant:
                // Strip any legacy/forged "[本轮已执行本地操作：...]" text saved in older sessions so history self-heals!
                let cleanedAssistant = AIReplySanitizer.stripForgedActionReceipts(from: msg.content).text
                if !msg.executedActionsSummary.isEmpty {
                    pendingSystemReceiptHeader = "[系统回执 · 上一轮真实执行结果：" + msg.executedActionsSummary.joined(separator: "；") + "]"
                }
                let finalAssistantText = cleanedAssistant.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                    ? (msg.executedActionsSummary.isEmpty ? "" : "（已调用工具执行操作，详见系统回执）")
                    : cleanedAssistant
                guard !finalAssistantText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { continue }
                candidates.append((
                    APIHistoryTurn(role: "assistant", text: finalAssistantText),
                    ContextBudgetParser.estimateTokens(for: finalAssistantText) + 12
                ))
            case .systemSummary:
                continue
            }
        }

        guard !candidates.isEmpty else { return [] }

        // Real token-budget sliding window (no hardcoded 12-message cliff!):
        // Keep as many recent turns as fit within 72% of `contextBudgetTokens` minus system/summary overhead.
        let budget = max(ContextBudgetParser.minTokens, min(ContextBudgetParser.maxTokens, store.settings.contextBudgetTokens))
        let baseSys = estimateSystemPromptBaseTokens(store: store)
        let memText = activeCompactedMemory(in: store)
        let memTok = memText.isEmpty ? 0 : ContextBudgetParser.estimateTokens(for: memText)
        let historyAllowance = max(2_400, Int(Double(budget) * 0.72) - baseSys - memTok)

        var selectedReversed: [APIHistoryTurn] = []
        var usedTokens = 0
        for (offset, item) in candidates.reversed().enumerated() {
            // Always keep at least the latest 2 turns (current prompt + immediately preceding reply)
            if offset >= 2 && (usedTokens + item.tokens > historyAllowance) {
                break
            }
            selectedReversed.append(item.turn)
            usedTokens += item.tokens
        }
        return selectedReversed.reversed()
    }

    // MARK: - Multi-Protocol Multimodal Message Builders (OpenAI / Anthropic / Gemini)

    nonisolated static func buildOpenAIMessages(systemPrompt: String, history: [APIHistoryTurn]) -> [[String: Any]] {
        var out: [[String: Any]] = [["role": "system", "content": systemPrompt]]
        for turn in history {
            if turn.imageJPEGBase64.isEmpty {
                out.append(["role": turn.role, "content": turn.text])
            } else {
                var parts: [[String: Any]] = [["type": "text", "text": turn.text]]
                for b64 in turn.imageJPEGBase64 {
                    parts.append([
                        "type": "image_url",
                        "image_url": ["url": "data:image/jpeg;base64,\(b64)"]
                    ])
                }
                out.append(["role": turn.role, "content": parts])
            }
        }
        return out
    }

    nonisolated static func buildAnthropicMessages(history: [APIHistoryTurn]) -> [[String: Any]] {
        history.map { turn in
            if turn.imageJPEGBase64.isEmpty {
                return ["role": turn.role, "content": turn.text]
            } else {
                var blocks: [[String: Any]] = turn.imageJPEGBase64.map { b64 in
                    [
                        "type": "image",
                        "source": [
                            "type": "base64",
                            "media_type": "image/jpeg",
                            "data": b64
                        ]
                    ]
                }
                blocks.append(["type": "text", "text": turn.text])
                return ["role": turn.role, "content": blocks]
            }
        }
    }

    nonisolated static func buildGeminiContents(history: [APIHistoryTurn]) -> [[String: Any]] {
        history.map { turn in
            var parts: [[String: Any]] = turn.imageJPEGBase64.map { b64 in
                [
                    "inlineData": [
                        "mimeType": "image/jpeg",
                        "data": b64
                    ]
                ]
            }
            parts.append(["text": turn.text])
            return [
                "role": turn.role == "assistant" ? "model" : "user",
                "parts": parts
            ]
        }
    }

    // MARK: - Bulletproof Multi-Protocol Stream Engine (100% Off-MainActor SSE, Non-SSE JSON, <think>, Dedup & Token-Limit Guard!)

    private struct StreamResult: Sendable {
        let content: String
        let reasoning: String
        let finishReason: String?
        let didEndCleanly: Bool

        var wasTruncatedByTokenLimit: Bool {
            guard let r = finishReason?.lowercased() else { return false }
            return r == "length" || r == "max_tokens"
        }
    }

    nonisolated private static func makeStreamingSession(timeoutSeconds: Int) -> URLSession {
        let cfg = URLSessionConfiguration.ephemeral
        let reqTimeout = TimeInterval(max(90, timeoutSeconds))
        cfg.timeoutIntervalForRequest = reqTimeout
        cfg.timeoutIntervalForResource = max(600, reqTimeout * 8)
        cfg.waitsForConnectivity = true
        cfg.requestCachePolicy = .reloadIgnoringLocalCacheData
        return URLSession(configuration: cfg)
    }

    nonisolated private static func appendStreamChunk(_ incoming: String, to accumulated: inout String) {
        guard !incoming.isEmpty else { return }
        // Guard against cumulative third-party gateways that resend the full prefix on each frame
        if accumulated.count >= 24 && incoming.hasPrefix(accumulated) {
            accumulated = incoming
        } else {
            accumulated += incoming
        }
    }

    nonisolated private static func streamLLMAPI(
        settings: AppSettings,
        apiKey: String,
        systemPrompt: String,
        history: [APIHistoryTurn],
        allowNativeWebSearch: Bool = true,
        onSanitizedSnapshot: @escaping @Sendable (AIReplySanitizer.LiveSanitizedResult) -> Void
    ) async throws -> StreamResult {
        let baseStr = settings.effectiveAIBaseURL
        let timeout = TimeInterval(max(90, settings.aiTimeoutSeconds))
        let wantStream = settings.aiStreamEnabled
        let supportsThinking = AppSettings.modelSupportsThinking(settings.aiModelName)
        let effort = settings.aiThinkingEffort
        let webSearchMode = (settings.aiWebSearchEnabled && allowNativeWebSearch)
            ? AIWebSearchService.resolveMode(for: settings)
            : .clientFallback
        let session = makeStreamingSession(timeoutSeconds: settings.aiTimeoutSeconds)
        defer { session.finishTasksAndInvalidate() }

        var accumulatedContent = ""
        var accumulatedReasoning = ""
        var collectedSources: [(title: String, url: String)] = []
        var finishReason: String? = nil
        var didEndCleanly = false
        var lastFlushedContentLen = -1
        var lastFlushedReasoningLen = -1
        var lastFlushTime = Date.timeIntervalSinceReferenceDate

        // Sanitize 100% OFF MainActor with O(1) utf8 byte-count change detection and ~20fps (50ms) cadence!
        func flushIfNeeded(force: Bool = false) {
            let now = Date.timeIntervalSinceReferenceDate
            let contentBytes = accumulatedContent.utf8.count
            let reasoningBytes = accumulatedReasoning.utf8.count
            let changed = (contentBytes != lastFlushedContentLen) || (reasoningBytes != lastFlushedReasoningLen)
            if changed && (force || (now - lastFlushTime >= 0.050)) {
                lastFlushedContentLen = contentBytes
                lastFlushedReasoningLen = reasoningBytes
                lastFlushTime = now
                let sanitized = AIReplySanitizer.sanitizeForLiveDisplay(
                    rawContent: accumulatedContent,
                    existingReasoning: accumulatedReasoning,
                    isStreaming: true
                )
                onSanitizedSnapshot(sanitized)
            }
        }

        switch settings.aiProtocol {
        case .openAICompatible:
            guard let url = URL(string: "\(baseStr)/chat/completions") else {
                throw NSError(domain: "LoomaAI", code: -1, userInfo: [NSLocalizedDescriptionKey: "无效的 API 地址：\(baseStr)"])
            }
            var req = URLRequest(url: url)
            req.httpMethod = "POST"
            req.timeoutInterval = timeout
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
            req.setValue(wantStream ? "text/event-stream" : "application/json", forHTTPHeaderField: "Accept")
            if !apiKey.isEmpty {
                req.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
            }
            for h in settings.aiCustomHeaders where !h.key.trimmingCharacters(in: .whitespaces).isEmpty {
                req.setValue(h.value, forHTTPHeaderField: h.key.trimmingCharacters(in: .whitespaces))
            }

            let apiMessages = buildOpenAIMessages(systemPrompt: systemPrompt, history: history)
            let lowerModel = settings.aiModelName.lowercased()
            let isDeepSeekOfficialChat = lowerModel == "deepseek-chat" && baseStr.lowercased().contains("api.deepseek.com")
            let rawEffectiveMaxTokens = (supportsThinking && effort != .off)
                ? max(settings.aiMaxTokens, 8192)
                : settings.aiMaxTokens
            let effectiveMaxTokens = isDeepSeekOfficialChat ? min(rawEffectiveMaxTokens, 8192) : rawEffectiveMaxTokens

            var body: [String: Any] = [
                "model": settings.aiModelName,
                "messages": apiMessages,
                "max_tokens": effectiveMaxTokens,
                "stream": wantStream
            ]
            let isOSeriesOrReasoner = lowerModel.contains("reasoner") || lowerModel.hasPrefix("o1") || lowerModel.hasPrefix("o3") || lowerModel.hasPrefix("o4")
            if !isOSeriesOrReasoner {
                body["temperature"] = settings.aiTemperature
            }
            if supportsThinking && effort != .off && !lowerModel.contains("deepseek") {
                body["reasoning_effort"] = effort.rawValue
            }
            let injectedNativeSearch = AIWebSearchService.applyOpenAINativeSearch(to: &body, mode: webSearchMode)
            req.httpBody = try JSONSerialization.data(withJSONObject: body)

            if !wantStream {
                let (data, resp) = try await session.data(for: req)
                if injectedNativeSearch,
                   let http = resp as? HTTPURLResponse,
                   !(200...299).contains(http.statusCode),
                   AIWebSearchService.isLikelyUnsupportedSearchParamError(
                       statusCode: http.statusCode,
                       snippet: String(data: data.prefix(500), encoding: .utf8) ?? ""
                   ) {
                    return try await streamLLMAPI(
                        settings: settings,
                        apiKey: apiKey,
                        systemPrompt: systemPrompt,
                        history: history,
                        allowNativeWebSearch: false,
                        onSanitizedSnapshot: onSanitizedSnapshot
                    )
                }
                try validateHTTP(resp, data: data)
                let (text, reasoning, fr) = try parseOpenAINonStreamJSON(data)
                if let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
                    collectedSources.append(contentsOf: AIWebSearchService.extractOpenAICitationSources(from: json))
                }
                accumulatedContent = text + AIWebSearchService.formatAppendedSourcesMarkdown(collectedSources, existingContent: text)
                accumulatedReasoning = reasoning ?? ""
                flushIfNeeded(force: true)
                return StreamResult(content: accumulatedContent, reasoning: accumulatedReasoning, finishReason: fr, didEndCleanly: true)
            }

            let (bytes, resp) = try await session.bytes(for: req)
            if let http = resp as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
                var errBuf = Data()
                for try await b in bytes {
                    errBuf.append(b)
                    if errBuf.count > 500 { break }
                }
                let snippet = String(data: errBuf, encoding: .utf8) ?? ""
                if injectedNativeSearch && AIWebSearchService.isLikelyUnsupportedSearchParamError(statusCode: http.statusCode, snippet: snippet) {
                    return try await streamLLMAPI(
                        settings: settings,
                        apiKey: apiKey,
                        systemPrompt: systemPrompt,
                        history: history,
                        allowNativeWebSearch: false,
                        onSanitizedSnapshot: onSanitizedSnapshot
                    )
                }
                throw NSError(domain: "LoomaAI", code: http.statusCode, userInfo: [NSLocalizedDescriptionKey: "HTTP \(http.statusCode) \(snippet)"])
            }

            let contentType = (resp as? HTTPURLResponse)?.value(forHTTPHeaderField: "Content-Type")?.lowercased() ?? ""
            if contentType.contains("application/json") && !contentType.contains("event-stream") {
                var fullData = Data()
                for try await b in bytes { fullData.append(b) }
                let (text, reasoning, fr) = try parseOpenAINonStreamJSON(fullData)
                accumulatedContent = text
                accumulatedReasoning = reasoning ?? ""
                flushIfNeeded(force: true)
                return StreamResult(content: accumulatedContent, reasoning: accumulatedReasoning, finishReason: fr, didEndCleanly: true)
            }

            var receivedDelta = false
            var rawFallbackLines: [String] = []

            for try await line in bytes.lines {
                try Task.checkCancellation()
                let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
                if trimmed.isEmpty { continue }

                guard trimmed.hasPrefix("data:") else {
                    if rawFallbackLines.count < 80 { rawFallbackLines.append(trimmed) }
                    continue
                }
                let payload = String(trimmed.dropFirst(5)).trimmingCharacters(in: .whitespaces)
                if payload == "[DONE]" {
                    didEndCleanly = true
                    break
                }
                guard let data = payload.data(using: .utf8),
                      let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { continue }

                if let errMsg = extractJSONErrorMessage(json) {
                    throw NSError(domain: "LoomaAI", code: -2, userInfo: [NSLocalizedDescriptionKey: errMsg])
                }
                collectedSources.append(contentsOf: AIWebSearchService.extractOpenAICitationSources(from: json))

                guard let choices = json["choices"] as? [[String: Any]],
                      let first = choices.first else { continue }

                if let fr = first["finish_reason"] as? String, !fr.isEmpty {
                    finishReason = fr
                    didEndCleanly = true
                }

                if let delta = first["delta"] as? [String: Any] {
                    receivedDelta = true
                    if let r = extractFlexibleText(delta["reasoning_content"]) ?? extractFlexibleText(delta["reasoning"]), !r.isEmpty {
                        appendStreamChunk(r, to: &accumulatedReasoning)
                    }
                    if let c = extractFlexibleText(delta["content"]), !c.isEmpty {
                        appendStreamChunk(c, to: &accumulatedContent)
                    }
                    flushIfNeeded()
                } else if let message = first["message"] as? [String: Any] {
                    // Some relays emit a trailing full `message` frame after `delta` chunks; never duplicate!
                    guard !receivedDelta || (accumulatedContent.isEmpty && accumulatedReasoning.isEmpty) else { continue }
                    if let r = extractFlexibleText(message["reasoning_content"]) ?? extractFlexibleText(message["reasoning"]), !r.isEmpty {
                        appendStreamChunk(r, to: &accumulatedReasoning)
                    }
                    if let c = extractFlexibleText(message["content"]), !c.isEmpty {
                        appendStreamChunk(c, to: &accumulatedContent)
                    }
                    flushIfNeeded()
                }
            }
            flushIfNeeded(force: true)

            if accumulatedContent.isEmpty && accumulatedReasoning.isEmpty && !rawFallbackLines.isEmpty {
                let rawJoined = rawFallbackLines.joined(separator: "\n")
                if let rawData = rawJoined.data(using: .utf8) {
                    let (text, reasoning, fr) = try parseOpenAINonStreamJSON(rawData)
                    if !text.isEmpty || !(reasoning ?? "").isEmpty {
                        accumulatedContent = text
                        accumulatedReasoning = reasoning ?? ""
                        finishReason = fr
                        didEndCleanly = true
                        flushIfNeeded(force: true)
                    }
                }
            }

            let openAISourcesSuffix = AIWebSearchService.formatAppendedSourcesMarkdown(collectedSources, existingContent: accumulatedContent)
            if !openAISourcesSuffix.isEmpty {
                accumulatedContent += openAISourcesSuffix
                flushIfNeeded(force: true)
            }

            return StreamResult(
                content: accumulatedContent,
                reasoning: accumulatedReasoning,
                finishReason: finishReason,
                didEndCleanly: didEndCleanly || (accumulatedContent.isEmpty && accumulatedReasoning.isEmpty)
            )

        case .anthropicMessages:
            guard let url = URL(string: "\(baseStr)/messages") else {
                throw NSError(domain: "LoomaAI", code: -1, userInfo: [NSLocalizedDescriptionKey: "无效的 Anthropic API 地址"])
            }
            var req = URLRequest(url: url)
            req.httpMethod = "POST"
            req.timeoutInterval = timeout
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
            req.setValue(apiKey, forHTTPHeaderField: "x-api-key")
            req.setValue("2023-06-01", forHTTPHeaderField: "anthropic-version")
            for h in settings.aiCustomHeaders where !h.key.trimmingCharacters(in: .whitespaces).isEmpty {
                req.setValue(h.value, forHTTPHeaderField: h.key.trimmingCharacters(in: .whitespaces))
            }

            let apiMessages = buildAnthropicMessages(history: history)
            var body: [String: Any] = [
                "model": settings.aiModelName,
                "max_tokens": settings.aiMaxTokens,
                "system": systemPrompt,
                "messages": apiMessages,
                "stream": wantStream
            ]
            if supportsThinking && effort != .off {
                let budget = effort.anthropicBudgetTokens
                body["thinking"] = ["type": "enabled", "budget_tokens": budget]
                body["max_tokens"] = max(settings.aiMaxTokens, budget + 4096)
            } else {
                body["temperature"] = settings.aiTemperature
            }
            let injectedNativeSearch = (webSearchMode == .anthropicNativeWebSearch)
                ? AIWebSearchService.applyAnthropicNativeSearch(to: &body)
                : false
            req.httpBody = try JSONSerialization.data(withJSONObject: body)

            if !wantStream {
                let (data, resp) = try await session.data(for: req)
                if injectedNativeSearch,
                   let http = resp as? HTTPURLResponse,
                   !(200...299).contains(http.statusCode),
                   AIWebSearchService.isLikelyUnsupportedSearchParamError(
                       statusCode: http.statusCode,
                       snippet: String(data: data.prefix(500), encoding: .utf8) ?? ""
                   ) {
                    return try await streamLLMAPI(
                        settings: settings,
                        apiKey: apiKey,
                        systemPrompt: systemPrompt,
                        history: history,
                        allowNativeWebSearch: false,
                        onSanitizedSnapshot: onSanitizedSnapshot
                    )
                }
                try validateHTTP(resp, data: data)
                let (text, reasoning, fr) = try parseAnthropicNonStreamJSON(data)
                accumulatedContent = text
                accumulatedReasoning = reasoning
                flushIfNeeded(force: true)
                return StreamResult(content: accumulatedContent, reasoning: accumulatedReasoning, finishReason: fr, didEndCleanly: true)
            }

            let (bytes, resp) = try await session.bytes(for: req)
            if let http = resp as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
                var errBuf = Data()
                for try await b in bytes {
                    errBuf.append(b)
                    if errBuf.count > 500 { break }
                }
                let snippet = String(data: errBuf, encoding: .utf8) ?? ""
                if injectedNativeSearch && AIWebSearchService.isLikelyUnsupportedSearchParamError(statusCode: http.statusCode, snippet: snippet) {
                    return try await streamLLMAPI(
                        settings: settings,
                        apiKey: apiKey,
                        systemPrompt: systemPrompt,
                        history: history,
                        allowNativeWebSearch: false,
                        onSanitizedSnapshot: onSanitizedSnapshot
                    )
                }
                throw NSError(domain: "LoomaAI", code: http.statusCode, userInfo: [NSLocalizedDescriptionKey: "HTTP \(http.statusCode) \(snippet)"])
            }

            var rawFallbackLines: [String] = []

            for try await line in bytes.lines {
                try Task.checkCancellation()
                let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
                if trimmed.isEmpty { continue }
                guard trimmed.hasPrefix("data:") else {
                    if rawFallbackLines.count < 80 { rawFallbackLines.append(trimmed) }
                    continue
                }
                let payload = String(trimmed.dropFirst(5)).trimmingCharacters(in: .whitespaces)
                guard let data = payload.data(using: .utf8),
                      let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { continue }
                if let errMsg = extractJSONErrorMessage(json) {
                    throw NSError(domain: "LoomaAI", code: -2, userInfo: [NSLocalizedDescriptionKey: errMsg])
                }
                let eventType = json["type"] as? String ?? ""
                if eventType == "message_stop" {
                    didEndCleanly = true
                } else if eventType == "message_delta", let delta = json["delta"] as? [String: Any] {
                    if let sr = delta["stop_reason"] as? String, !sr.isEmpty {
                        finishReason = sr
                        didEndCleanly = true
                    }
                } else if eventType == "content_block_delta", let delta = json["delta"] as? [String: Any] {
                    if let text = delta["text"] as? String, !text.isEmpty {
                        appendStreamChunk(text, to: &accumulatedContent)
                    } else if let thinking = delta["thinking"] as? String, !thinking.isEmpty {
                        appendStreamChunk(thinking, to: &accumulatedReasoning)
                    }
                    flushIfNeeded()
                }
            }
            flushIfNeeded(force: true)

            if accumulatedContent.isEmpty && accumulatedReasoning.isEmpty && !rawFallbackLines.isEmpty,
               let rawData = rawFallbackLines.joined(separator: "\n").data(using: .utf8) {
                let (text, reasoning, fr) = try parseAnthropicNonStreamJSON(rawData)
                accumulatedContent = text
                accumulatedReasoning = reasoning
                finishReason = fr
                didEndCleanly = true
                flushIfNeeded(force: true)
            }

            let geminiSourcesSuffix = AIWebSearchService.formatAppendedSourcesMarkdown(collectedSources, existingContent: accumulatedContent)
            if !geminiSourcesSuffix.isEmpty {
                accumulatedContent += geminiSourcesSuffix
                flushIfNeeded(force: true)
            }

            return StreamResult(
                content: accumulatedContent,
                reasoning: accumulatedReasoning,
                finishReason: finishReason,
                didEndCleanly: didEndCleanly || (accumulatedContent.isEmpty && accumulatedReasoning.isEmpty)
            )

        case .geminiNative:
            let modelEncoded = settings.aiModelName.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? settings.aiModelName
            let endpoint = wantStream
                ? "\(baseStr)/models/\(modelEncoded):streamGenerateContent?alt=sse"
                : "\(baseStr)/models/\(modelEncoded):generateContent"
            guard let url = URL(string: endpoint) else {
                throw NSError(domain: "LoomaAI", code: -1, userInfo: [NSLocalizedDescriptionKey: "无效的 Gemini API 地址"])
            }
            var req = URLRequest(url: url)
            req.httpMethod = "POST"
            req.timeoutInterval = timeout
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
            if !apiKey.isEmpty {
                req.setValue(apiKey, forHTTPHeaderField: "x-goog-api-key")
            }
            for h in settings.aiCustomHeaders where !h.key.trimmingCharacters(in: .whitespaces).isEmpty {
                req.setValue(h.value, forHTTPHeaderField: h.key.trimmingCharacters(in: .whitespaces))
            }

            let contents = buildGeminiContents(history: history)
            let geminiMaxTokens = (supportsThinking && effort != .off)
                ? min(65536, max(settings.aiMaxTokens, effort.geminiThinkingBudget + 4096))
                : settings.aiMaxTokens
            var genConfig: [String: Any] = [
                "temperature": settings.aiTemperature,
                "maxOutputTokens": geminiMaxTokens
            ]
            if supportsThinking {
                genConfig["thinkingConfig"] = ["thinkingBudget": effort.geminiThinkingBudget]
            }
            var body: [String: Any] = [
                "systemInstruction": ["parts": [["text": systemPrompt]]],
                "contents": contents,
                "generationConfig": genConfig
            ]
            let injectedNativeSearch = (webSearchMode == .geminiNativeGoogleSearch)
                ? AIWebSearchService.applyGeminiNativeSearch(to: &body)
                : false
            req.httpBody = try JSONSerialization.data(withJSONObject: body)

            if !wantStream {
                let (data, resp) = try await session.data(for: req)
                if injectedNativeSearch,
                   let http = resp as? HTTPURLResponse,
                   !(200...299).contains(http.statusCode),
                   AIWebSearchService.isLikelyUnsupportedSearchParamError(
                       statusCode: http.statusCode,
                       snippet: String(data: data.prefix(500), encoding: .utf8) ?? ""
                   ) {
                    return try await streamLLMAPI(
                        settings: settings,
                        apiKey: apiKey,
                        systemPrompt: systemPrompt,
                        history: history,
                        allowNativeWebSearch: false,
                        onSanitizedSnapshot: onSanitizedSnapshot
                    )
                }
                try validateHTTP(resp, data: data)
                let (text, reasoning, fr) = try parseGeminiNonStreamJSON(data)
                if let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                   let candidates = json["candidates"] as? [[String: Any]],
                   let first = candidates.first {
                    collectedSources.append(contentsOf: AIWebSearchService.extractGeminiGroundingSources(from: first))
                }
                accumulatedContent = text + AIWebSearchService.formatAppendedSourcesMarkdown(collectedSources, existingContent: text)
                accumulatedReasoning = reasoning
                flushIfNeeded(force: true)
                return StreamResult(content: accumulatedContent, reasoning: accumulatedReasoning, finishReason: fr, didEndCleanly: true)
            }

            let (bytes, resp) = try await session.bytes(for: req)
            if let http = resp as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
                var errBuf = Data()
                for try await b in bytes {
                    errBuf.append(b)
                    if errBuf.count > 500 { break }
                }
                let snippet = String(data: errBuf, encoding: .utf8) ?? ""
                if injectedNativeSearch && AIWebSearchService.isLikelyUnsupportedSearchParamError(statusCode: http.statusCode, snippet: snippet) {
                    return try await streamLLMAPI(
                        settings: settings,
                        apiKey: apiKey,
                        systemPrompt: systemPrompt,
                        history: history,
                        allowNativeWebSearch: false,
                        onSanitizedSnapshot: onSanitizedSnapshot
                    )
                }
                throw NSError(domain: "LoomaAI", code: http.statusCode, userInfo: [NSLocalizedDescriptionKey: "HTTP \(http.statusCode) \(snippet)"])
            }

            var rawFallbackLines: [String] = []

            for try await line in bytes.lines {
                try Task.checkCancellation()
                let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
                if trimmed.isEmpty { continue }
                guard trimmed.hasPrefix("data:") else {
                    if rawFallbackLines.count < 80 { rawFallbackLines.append(trimmed) }
                    continue
                }
                let payload = String(trimmed.dropFirst(5)).trimmingCharacters(in: .whitespaces)
                guard let data = payload.data(using: .utf8),
                      let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { continue }
                if let errMsg = extractJSONErrorMessage(json) {
                    throw NSError(domain: "LoomaAI", code: -2, userInfo: [NSLocalizedDescriptionKey: errMsg])
                }
                guard let candidates = json["candidates"] as? [[String: Any]],
                      let first = candidates.first else { continue }
                collectedSources.append(contentsOf: AIWebSearchService.extractGeminiGroundingSources(from: first))
                if let fr = first["finishReason"] as? String, !fr.isEmpty {
                    finishReason = fr
                    didEndCleanly = true
                }
                if let content = first["content"] as? [String: Any],
                   let parts = content["parts"] as? [[String: Any]] {
                    for part in parts {
                        if let text = part["text"] as? String, !text.isEmpty {
                            if (part["thought"] as? Bool) == true {
                                appendStreamChunk(text, to: &accumulatedReasoning)
                            } else {
                                appendStreamChunk(text, to: &accumulatedContent)
                            }
                        }
                    }
                }
                flushIfNeeded()
            }
            flushIfNeeded(force: true)

            if accumulatedContent.isEmpty && accumulatedReasoning.isEmpty && !rawFallbackLines.isEmpty,
               let rawData = rawFallbackLines.joined(separator: "\n").data(using: .utf8) {
                let (text, reasoning, fr) = try parseGeminiNonStreamJSON(rawData)
                accumulatedContent = text
                accumulatedReasoning = reasoning
                finishReason = fr
                didEndCleanly = true
                flushIfNeeded(force: true)
            }

            let geminiSourcesSuffix = AIWebSearchService.formatAppendedSourcesMarkdown(collectedSources, existingContent: accumulatedContent)
            if !geminiSourcesSuffix.isEmpty {
                accumulatedContent += geminiSourcesSuffix
                flushIfNeeded(force: true)
            }

            return StreamResult(
                content: accumulatedContent,
                reasoning: accumulatedReasoning,
                finishReason: finishReason,
                didEndCleanly: didEndCleanly || (accumulatedContent.isEmpty && accumulatedReasoning.isEmpty)
            )
        }
    }

    nonisolated private static func extractFlexibleText(_ value: Any?) -> String? {
        if let str = value as? String {
            return str
        }
        if let parts = value as? [[String: Any]] {
            let joined = parts.compactMap { part -> String? in
                if let t = part["text"] as? String { return t }
                if let c = part["content"] as? String { return c }
                return nil
            }.joined()
            return joined.isEmpty ? nil : joined
        }
        return nil
    }

    nonisolated private static func extractJSONErrorMessage(_ json: [String: Any]) -> String? {
        if let errObj = json["error"] as? [String: Any] {
            let msg = (errObj["message"] as? String) ?? (errObj["type"] as? String) ?? "接口返回未知错误"
            return msg
        }
        if let errStr = json["error"] as? String, !errStr.isEmpty {
            return errStr
        }
        return nil
    }

    nonisolated private static func parseOpenAINonStreamJSON(_ data: Data) throws -> (String, String?, String?) {
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return ("", nil, nil)
        }
        if let errMsg = extractJSONErrorMessage(json) {
            throw NSError(domain: "LoomaAI", code: -2, userInfo: [NSLocalizedDescriptionKey: errMsg])
        }
        guard let choices = json["choices"] as? [[String: Any]],
              let first = choices.first,
              let message = first["message"] as? [String: Any] else {
            return ("", nil, nil)
        }
        let text = extractFlexibleText(message["content"])?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let reasoning = extractFlexibleText(message["reasoning_content"]) ?? extractFlexibleText(message["reasoning"])
        let fr = first["finish_reason"] as? String
        return (text, reasoning, fr)
    }

    nonisolated private static func parseAnthropicNonStreamJSON(_ data: Data) throws -> (String, String, String?) {
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return ("", "", nil)
        }
        if let errMsg = extractJSONErrorMessage(json) {
            throw NSError(domain: "LoomaAI", code: -2, userInfo: [NSLocalizedDescriptionKey: errMsg])
        }
        var text = ""
        var reasoning = ""
        if let blocks = json["content"] as? [[String: Any]] {
            for b in blocks {
                let type = b["type"] as? String
                if type == "thinking", let t = b["thinking"] as? String {
                    reasoning += t
                } else if let t = b["text"] as? String {
                    text += t
                }
            }
        }
        let fr = json["stop_reason"] as? String
        return (text, reasoning, fr)
    }

    nonisolated private static func parseGeminiNonStreamJSON(_ data: Data) throws -> (String, String, String?) {
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return ("", "", nil)
        }
        if let errMsg = extractJSONErrorMessage(json) {
            throw NSError(domain: "LoomaAI", code: -2, userInfo: [NSLocalizedDescriptionKey: errMsg])
        }
        var text = ""
        var reasoning = ""
        var fr: String? = nil
        if let candidates = json["candidates"] as? [[String: Any]],
           let first = candidates.first {
            fr = first["finishReason"] as? String
            if let content = first["content"] as? [String: Any],
               let parts = content["parts"] as? [[String: Any]] {
                for p in parts {
                    if let t = p["text"] as? String {
                        if (p["thought"] as? Bool) == true { reasoning += t } else { text += t }
                    }
                }
            }
        }
        return (text, reasoning, fr)
    }

    nonisolated private static func validateHTTP(_ response: URLResponse, data: Data) throws {
        guard let http = response as? HTTPURLResponse else { return }
        guard (200...299).contains(http.statusCode) else {
            let bodySnippet = String(data: data.prefix(240), encoding: .utf8) ?? ""
            throw NSError(domain: "LoomaAI", code: http.statusCode, userInfo: [NSLocalizedDescriptionKey: "HTTP \(http.statusCode) \(bodySnippet)"])
        }
    }

    // MARK: - Full-Control Multi-Action Execution Engine

    private static let asyncActionTypes: Set<String> = ["query_app_data", "web_search", "fetch_webpage", "call_mcp_tool", "run_extension", "sync_mcp_server", "manage_backup", "trigger_backup"]

    struct ActionRound {
        var receipts: [String]
        var txId: UUID?
        var feedback: [String] = []
        var confirmations: [ProposedChangeItem] = []
        var needsFollowUp = false
        var dateBadge: String?
    }

    /// Run in model-specified order, so a backup sees preceding edits and queries see their results.
    func executeActionRound(_ actions: [[String: Any]], messageId: UUID, sessionId: UUID?,
                            priorReceipts: [String], txId: UUID?, store: AppStore) async -> ActionRound {
        var out = ActionRound(receipts: priorReceipts, txId: txId)
        let actions = actions.flatMap(AIBackupCommand.splitLegacySettings)
        for (index, action) in actions.enumerated() {
            guard !Task.isCancelled, let type = action["type"] as? String else { break }
            if type == "manage_backup" || type == "trigger_backup" {
                guard out.confirmations.isEmpty else { break }
                do {
                    let command = try AIBackupCommand.parse(type == "trigger_backup" ? ["operation":"create"] : action)
                    switch try await command.execute(in: store) {
                    case .receipt(let text):
                        switch command.operation {
                        case .list: out.receipts.append("已查询本地快照")
                        case .inspect: out.receipts.append(text.components(separatedBy: "\n").first ?? text)
                        default: out.receipts.append(text)
                        }
                        out.feedback.append(text)
                        out.needsFollowUp = true
                    case .confirmation(let restore):
                        out.confirmations.append(.init(summary: "恢复整个资料库", detail: restore.snapshot.path + "（将先保存安全快照）",
                                                       isDestructive: true, action: .restoreBackup(restore)))
                        return out
                    }
                } catch {
                    let failure = "备份操作反馈：" + error.localizedDescription
                    out.receipts.append(failure)
                    out.feedback.append(failure + "；本轮余下 \(actions.count - 1 - index) 项未执行。")
                    out.needsFollowUp = true
                    return out
                }
            } else if Self.asyncActionTypes.contains(type) {
                let result = await executeAsyncToolActions([action], messageId: messageId, sessionId: sessionId,
                                                           priorReceipts: out.receipts, store: store)
                out.receipts = result.allReceipts
                out.feedback += result.feedbackBlocks
                out.needsFollowUp = out.needsFollowUp || result.needsFollowUpLLM
            } else {
                let result = executeSyncActionBatch([action], existingTxId: out.txId, store: store)
                out.txId = result.txId
                out.dateBadge = result.dateBadge ?? out.dateBadge
                out.confirmations += result.confirmationItems
                out.receipts += result.receipts
                out.feedback += result.receipts
                if !result.receipts.isEmpty { out.needsFollowUp = true }
                if !result.failures.isEmpty {
                    let failure = result.failures.joined(separator: "；")
                    out.receipts.append("未执行：" + failure)
                    out.feedback.append(failure + "；本轮余下 \(actions.count - 1 - index) 项未执行。")
                    out.needsFollowUp = true
                    return out
                }
                if !result.confirmationItems.isEmpty { return out }
            }
        }
        return out
    }

    private struct AsyncToolBatchOutcome {
        let allReceipts: [String]
        let feedbackBlocks: [String]
        let needsFollowUpLLM: Bool
    }

    private func executeAsyncToolActions(
        _ actions: [[String: Any]],
        messageId: UUID,
        sessionId: UUID?,
        priorReceipts: [String],
        store: AppStore
    ) async -> AsyncToolBatchOutcome {
        var receipts = priorReceipts
        var feedbacks: [String] = []
        var needsFollowUp = false

        for obj in actions {
            guard let type = obj["type"] as? String else { continue }
            if type == "query_app_data" {
                let query = ((obj["query"] as? String) ?? "app_status").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
                let keyword = ((obj["keyword"] as? String) ?? (obj["title"] as? String) ?? (obj["name"] as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                let publicQueries: Set<String> = ["release_history", "app_status"]

                if !store.settings.aiFullAccessEnabled && !publicQueries.contains(query) {
                    receipts.append("查询需开启全权模式：\(query)")
                    feedbacks.append("【本地深读 \(query)】失败：请先在「设置 → 云端 AI」开启「完整程序控制权限（全权模式）」以允许深度读取。")
                    needsFollowUp = true
                    continue
                }

                await MainActor.run {
                    self.phase = .thinking(step: "正在深度读取本地数据 · \(query)…")
                }
                let dataText = await MainActor.run {
                    self.executeQueryAppData(query: query, keyword: keyword, store: store)
                }
                receipts.append("深读 · \(query)\(keyword.isEmpty ? "" : "(\(keyword.prefix(12)))")")
                feedbacks.append(dataText)
                needsFollowUp = true
            } else if type == "web_search" {
                guard store.settings.aiWebSearchEnabled else {
                    receipts.append("联网搜索已关闭")
                    feedbacks.append("【联网搜索】当前已在设置中关闭联网搜索；请告知用户可在「设置 → 云端 AI」或浮窗「+」菜单中开启。")
                    needsFollowUp = true
                    continue
                }
                let query = ((obj["query"] as? String) ?? (obj["keyword"] as? String) ?? (obj["q"] as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                let limit = (obj["limit"] as? Int) ?? 5
                guard !query.isEmpty else { continue }
                await MainActor.run {
                    self.phase = .thinking(step: "正在联网搜索 · \(query.prefix(18))…")
                }
                do {
                    let items = try await AIWebSearchService.searchWeb(query: query, limit: limit)
                    if items.isEmpty {
                        receipts.append("联网搜索无结果 · \(query.prefix(14))")
                        feedbacks.append("【联网搜索「\(query)」】未检索到有效公开网页结果，可换更精准的关键词重试。")
                    } else {
                        let formatted = items.enumerated().map { idx, item in
                            "\(idx + 1). **\(item.title)**\n   链接：\(item.url)\n   摘要：\(item.snippet)"
                        }.joined(separator: "\n")
                        receipts.append("联网搜索 · \(query.prefix(14))（\(items.count) 条）")
                        feedbacks.append("【联网搜索结果「\(query)」】\n\(formatted)")
                    }
                } catch {
                    receipts.append("联网搜索失败 · \(query.prefix(12))")
                    feedbacks.append("【联网搜索「\(query)」失败】\(error.localizedDescription)")
                }
                needsFollowUp = true
            } else if type == "fetch_webpage" {
                guard store.settings.aiWebSearchEnabled else {
                    receipts.append("联网搜索已关闭")
                    feedbacks.append("【读取网页】当前已在设置中关闭联网搜索；请告知用户可在「设置 → 云端 AI」或浮窗「+」菜单中开启。")
                    needsFollowUp = true
                    continue
                }
                let urlStr = ((obj["url"] as? String) ?? (obj["link"] as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                guard !urlStr.isEmpty else { continue }
                let hostLabel = URL(string: urlStr)?.host ?? String(urlStr.prefix(20))
                await MainActor.run {
                    self.phase = .thinking(step: "正在读取网页 · \(hostLabel)…")
                }
                do {
                    let page = try await AIWebSearchService.fetchWebpage(urlString: urlStr)
                    receipts.append("读取网页 · \(hostLabel)")
                    feedbacks.append("【网页正文：\(page.title)】\n链接：\(page.url)\n\n\(page.text)")
                } catch {
                    receipts.append("读取网页失败 · \(hostLabel)")
                    feedbacks.append("【读取网页失败（\(urlStr)）】\(error.localizedDescription)")
                }
                needsFollowUp = true
            } else if type == "sync_mcp_server" {
                guard store.settings.aiFullAccessEnabled else {
                    receipts.append("同步 MCP 需开启全权模式")
                    feedbacks.append("同步 MCP 工具列表需要开启「完整程序控制权限（全权模式）」。")
                    needsFollowUp = true
                    continue
                }
                let serverQuery = ((obj["server_name"] as? String) ?? (obj["server"] as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                if serverQuery.isEmpty || serverQuery.lowercased() == "all" {
                    await MainActor.run { self.phase = .thinking(step: "正在同步全部已启用 MCP 服务…") }
                    let summary = await MCPClientManager.shared.syncAllEnabledServers(in: store)
                    receipts.append("同步全部 MCP（成功 \(summary.okCount) / 失败 \(summary.failCount)）")
                    feedbacks.append("【同步全部 MCP 服务】成功 \(summary.okCount) 个，失败 \(summary.failCount) 个。")
                    needsFollowUp = true
                } else if let srv = store.settings.mcpServers.first(where: {
                    $0.name.caseInsensitiveCompare(serverQuery) == .orderedSame || $0.name.localizedCaseInsensitiveContains(serverQuery)
                }) {
                    await MainActor.run { self.phase = .thinking(step: "正在同步 MCP · \(srv.name)…") }
                    let res = await MCPClientManager.shared.syncTools(for: srv.id, in: store)
                    receipts.append("同步 MCP · \(srv.name)")
                    feedbacks.append("【同步 MCP \(srv.name)】(\(res.ok ? "成功" : "失败"))：\(res.message)")
                    needsFollowUp = true
                } else {
                    receipts.append("未找到 MCP 服务：\(serverQuery)")
                    feedbacks.append("未找到名为「\(serverQuery)」的 MCP 服务。")
                    needsFollowUp = true
                }
            } else if type == "call_mcp_tool" {
                let serverQuery = ((obj["server_name"] as? String) ?? (obj["server"] as? String) ?? (obj["server_id"] as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                let toolName = ((obj["tool_name"] as? String) ?? (obj["tool"] as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                let args = (obj["arguments"] as? [String: Any]) ?? [:]

                guard !toolName.isEmpty else { continue }
                let resolvedServer = MCPClientManager.shared.resolveServer(namedOrId: serverQuery, in: store)
                    ?? MCPClientManager.shared.enabledServers(in: store).first(where: { srv in
                        srv.cachedTools.contains(where: { $0.name == toolName })
                    })

                guard let server = resolvedServer else {
                    let msg = "未找到已启用的 MCP 服务「\(serverQuery.isEmpty ? toolName : serverQuery)」"
                    receipts.append("MCP 未命中：\(toolName)")
                    feedbacks.append("工具 \(toolName) 调用失败：\(msg)")
                    needsFollowUp = true
                    continue
                }

                await MainActor.run {
                    self.phase = .thinking(step: "正在调用 MCP · \(server.name)/\(toolName)…")
                }

                let res = await MCPClientManager.shared.callTool(server: server, toolName: toolName, arguments: args)
                receipts.append("MCP · \(server.name)/\(toolName)")
                feedbacks.append("【MCP \(server.name) / \(toolName)】(\(res.ok ? "成功" : "失败")):\n\(res.text)")
                needsFollowUp = true
            } else if type == "run_extension" {
                let extQuery = ((obj["extension_id"] as? String) ?? (obj["extension_name"] as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                let cmdQuery = ((obj["command_id"] as? String) ?? (obj["command_title"] as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                let userInput = (obj["input"] as? String) ?? ""

                let extMgr = ExtensionManager.shared
                let enabledExts = extMgr.allExtensions.filter { extMgr.isEnabled($0, in: store) }
                let targetExt = enabledExts.first(where: {
                    $0.id.caseInsensitiveCompare(extQuery) == .orderedSame
                    || $0.manifest.name.localizedCaseInsensitiveContains(extQuery)
                    || extQuery.localizedCaseInsensitiveContains($0.manifest.name)
                }) ?? enabledExts.first(where: { ext in
                    !cmdQuery.isEmpty && ext.manifest.commands.contains(where: {
                        $0.id.caseInsensitiveCompare(cmdQuery) == .orderedSame
                        || $0.title.localizedCaseInsensitiveContains(cmdQuery)
                    })
                })

                guard let ext = targetExt else {
                    receipts.append("扩展未找到或未启用：\(extQuery)")
                    feedbacks.append("扩展「\(extQuery)」未找到或已被停用。")
                    needsFollowUp = true
                    continue
                }

                let targetCmd = ext.manifest.commands.first(where: {
                    !cmdQuery.isEmpty && (
                        $0.id.caseInsensitiveCompare(cmdQuery) == .orderedSame
                        || $0.title.localizedCaseInsensitiveContains(cmdQuery)
                    )
                }) ?? ext.manifest.commands.first

                guard let cmd = targetCmd else { continue }

                await MainActor.run {
                    self.phase = .thinking(step: "正在运行扩展 · \(ext.manifest.name)…")
                }

                let record = await extMgr.runCommand(extensionItem: ext, command: cmd, userInput: userInput, in: store)
                receipts.append("扩展 · \(ext.manifest.name) → \(cmd.title)")

                // Interactive capture UI commands finish directly without needing a follow-up LLM turn
                let interactiveCmds: Set<String> = ["capture_annotate", "screen_ask_ai", "screen_ocr", "screen_pin", "record_video", "annotate_clipboard_image"]
                let isInteractiveCapture = ext.isBuiltIn && interactiveCmds.contains(cmd.id)
                if !isInteractiveCapture {
                    let detailText = [record.message, record.detail].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " | ")
                    feedbacks.append("【扩展 \(ext.manifest.name) / \(cmd.title)】(\(record.ok ? "成功" : "失败")):\n\(detailText)")
                    needsFollowUp = true
                }
            }
        }

        await MainActor.run {
            self.mutateTargetMessages(sessionId: sessionId, store: store, save: false) { msgs in
                if let idx = msgs.firstIndex(where: { $0.id == messageId }) {
                    msgs[idx].executedActionsSummary = receipts
                }
            }
        }

        return AsyncToolBatchOutcome(allReceipts: receipts, feedbackBlocks: feedbacks, needsFollowUpLLM: needsFollowUp)
    }

    /// Computes strictly allowed document & project IDs according to `store.settings.aiReadScope`
    /// so `query_app_data` NEVER bypasses the user's chosen privacy scope — even in Full Access mode!
    private func allowedScopeSets(in store: AppStore) -> (restrictProjects: Set<UUID>?, restrictDocuments: Set<UUID>?, allowIdeasAndSessions: Bool) {
        switch store.settings.aiReadScope {
        case .fullLibraryIndex:
            return (nil, nil, true)

        case .explicitMountOnly:
            return (Set(mountedProjectIds), Set(mountedDocumentIds), false)

        case .currentProjectOnly:
            var projIds = Set(mountedProjectIds)
            var docIds = Set(mountedDocumentIds)
            let currentProjId: UUID? = {
                if let scoped = scopedProjectId { return scoped }
                if case .project(let pid) = store.selectedDestination { return pid }
                return nil
            }()
            if let pid = currentProjId {
                projIds.insert(pid)
                if let proj = store.project(for: pid), !proj.isDeleted {
                    for d in store.documents(for: proj) {
                        docIds.insert(d.id)
                    }
                    if let autoDoc = store.autoProjectDocument(for: pid) {
                        docIds.insert(autoDoc.id)
                    }
                }
            }
            if store.selectedDestination == .documents, let selDocId = store.selectedDocumentId {
                docIds.insert(selDocId)
            }
            return (projIds, docIds, false)
        }
    }

    /// Deep on-demand read inspector for Looma's full local data, release history, sessions, logs, and non-secret settings.
    func executeQueryAppData(query rawQuery: String, keyword rawKeyword: String = "", store: AppStore) -> String {
        let query = rawQuery.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let kw = rawKeyword.trimmingCharacters(in: .whitespacesAndNewlines)
        let scope = allowedScopeSets(in: store)

        switch query {
        case "capabilities":
            let styles = TaskProgressStyle.allCases.map { "\($0.rawValue)=\($0.title)" }.joined(separator: "、")
            let columns = store.settings.kanbanColumns.map { "\($0.kind.rawValue)=\($0.title)" }.joined(separator: "、")
            return """
            当前可用的应用动作：\(AIReplySanitizer.knownActionTypes.sorted().joined(separator: "、"))
            看板列及顺序：\(columns)。状态样式：\(store.settings.taskProgressStyle.title)。样式选项：\(styles)。
            设置页面：\(SettingsView.SettingsTab.allCases.map { "\($0.rawValue)=\($0.title)" }.joined(separator: "、"))。
            \(AIBackupCommand.usage)
            文档导入 import_markdown(source)，导出 export_markdown(doc_id 或 doc_title, destination)。使用绝对路径或 ~/。
            用户界面路径：设置 → 项目与看板 → 进行中任务的状态样式（settings_tab=board）。
            """
        case "release_history", "version", "changelog":
            let lines = AppVersionInfo.releaseHistory.map { note -> String in
                let pts = note.highlights.map { "  - \($0)" }.joined(separator: "\n")
                return "### \(note.version)（\(note.date) · \(note.tag)）— \(note.title)\n\(pts)"
            }.joined(separator: "\n\n")
            return """
            【拾光 · Looma 完整版本更新历史】
            当前版本：\(AppVersionInfo.displayVersion)（Build \(AppVersionInfo.buildNumber)）

            \(lines)
            """

        case "app_status", "status":
            let pinMgr = PinnedImageOverlayManager.shared
            let recMgr = LiveScreenRecorderController.shared
            let screenOK = CGPreflightScreenCaptureAccess()
            let axOK = AXIsProcessTrusted()
            return """
            【应用实时状态】
            - 版本：\(AppVersionInfo.displayVersion)（Build \(AppVersionInfo.buildNumber)）
            - 资料库目录：\(store.dataDirectoryPath)（\(store.storageBreakdownSummary)）
            - 媒体保存目录：\(store.abbreviatedMediaSaveDisplay)
            - 权限：屏幕录制=\(screenOK ? "已授权" : "未授权")，辅助功能=\(axOK ? "已授权" : "未授权")
            - 桌面钉图：共 \(pinMgr.activeCount) 张（\(pinMgr.deckCount) 组浮窗，可见 \(pinMgr.visibleCount) 张，菜单栏收纳 \(pinMgr.tuckedCount) 张）
            - 录屏状态：\(recMgr.isRecordingNow ? "正在录制中" : "空闲")
            - AI 全权模式：\(store.settings.aiFullAccessEnabled ? "已开启" : "未开启")
            """

        case "document", "doc":
            let visibleDocs: [MarkdownDocument]
            if let allowedDocIds = scope.restrictDocuments {
                visibleDocs = store.activeDocuments.filter { allowedDocIds.contains($0.id) }
            } else {
                visibleDocs = store.activeDocuments
            }
            if visibleDocs.isEmpty && scope.restrictDocuments != nil {
                return "【文档查询受当前读取范围限制】当前读取范围为「\(store.settings.aiReadScope.rawValue)」，暂无已授权可读的文档（请用 `@` 显式挂载目标文档，或前往设置切换读取范围）。"
            }

            let targetDoc: MarkdownDocument? = {
                if kw.isEmpty {
                    if let selId = store.selectedDocumentId,
                       let found = visibleDocs.first(where: { $0.id == selId }) {
                        return found
                    }
                    return visibleDocs.first
                }
                return visibleDocs.first(where: { $0.title.caseInsensitiveCompare(kw) == .orderedSame })
                    ?? visibleDocs.first(where: { $0.title.localizedCaseInsensitiveContains(kw) || $0.content.localizedCaseInsensitiveContains(kw) })
            }()
            guard let doc = targetDoc else {
                let allTitles = visibleDocs.prefix(20).map { "《\($0.title)》" }.joined(separator: "、")
                let scopeHint = scope.restrictDocuments != nil ? "（仅限当前读取范围授权的文档）" : ""
                return "【文档查询】未找到匹配「\(kw)」的文档\(scopeHint)。当前可访问文档：\(allTitles.isEmpty ? "（无）" : allTitles)"
            }
            let linkedProjects = store.projects.filter {
                !$0.isDeleted && $0.linkedDocumentIds.contains(doc.id) && (scope.restrictProjects?.contains($0.id) ?? true)
            }.map(\.name)
            let body = String(doc.content.prefix(12000))
            let truncated = doc.content.count > 12000 ? "\n…（正文共 \(doc.content.count) 字，已截取前 12000 字）" : ""
            return """
            【文档完整正文】《\(doc.title)》
            - 更新时间：\(DateHelper.fullDateTime(doc.updatedAt)) · 字数：\(doc.content.count)
            - 关联项目：\(linkedProjects.isEmpty ? "无" : linkedProjects.joined(separator: "、"))

            \(body)\(truncated)
            """

        case "project":
            let visibleProjects: [Project]
            if let allowedProjIds = scope.restrictProjects {
                visibleProjects = (store.activeProjects + store.archivedProjects).filter { allowedProjIds.contains($0.id) }
            } else {
                visibleProjects = store.activeProjects + store.archivedProjects
            }
            if visibleProjects.isEmpty && scope.restrictProjects != nil {
                return "【项目查询受当前读取范围限制】当前读取范围为「\(store.settings.aiReadScope.rawValue)」，暂无已授权可读的项目（请用 `@` 显式挂载目标项目，或切换读取范围）。"
            }

            let targetProj: Project? = {
                if kw.isEmpty {
                    if case .project(let pid) = store.selectedDestination,
                       let found = visibleProjects.first(where: { $0.id == pid }) {
                        return found
                    }
                    return visibleProjects.first
                }
                return visibleProjects.first(where: { $0.name.caseInsensitiveCompare(kw) == .orderedSame })
                    ?? visibleProjects.first(where: { $0.name.localizedCaseInsensitiveContains(kw) || kw.localizedCaseInsensitiveContains($0.name) })
            }()
            guard let proj = targetProj else {
                let allowedNames = visibleProjects.prefix(15).map { "「\($0.name)」" }.joined(separator: "、")
                let matchingDocHint: String = {
                    guard !kw.isEmpty else { return "" }
                    let docHits = store.activeDocuments.filter {
                        (scope.restrictDocuments?.contains($0.id) ?? true)
                            && ($0.title.localizedCaseInsensitiveContains(kw) || kw.localizedCaseInsensitiveContains($0.title))
                    }.prefix(3).map { "《\($0.title)》" }
                    return docHits.isEmpty ? "" : "（提示：文档库中存在相近文档 \(docHits.joined(separator: "、"))，可改用 query:\"document\" 查询）"
                }()
                return "【项目查询】未找到匹配「\(kw)」的项目\(matchingDocHint)。当前读取范围可访问项目：\(allowedNames.isEmpty ? "（无）" : allowedNames)"
            }
            let stats = store.taskStats(for: proj.id)
            let linkedDocs = store.documents(for: proj).filter {
                scope.restrictDocuments?.contains($0.id) ?? true
            }.map { "《\($0.title)》" }
            let tasks = store.tasks(for: proj.id)
            let taskDetail = tasks.map { t -> String in
                let col = store.settings.columnTitle(for: t.column) + (t.isWaiting ? " · 等待中" : "")
                let due = t.followUpDate.map { " · 跟进：\(DateHelper.fullDateTime($0))" } ?? ""
                let wait = t.waitingReason.isEmpty ? "" : " · 等待原因：\(t.waitingReason)"
                let timelineStr = t.timeline.prefix(8).map { ev in
                    let extra = (ev.detail ?? "").isEmpty ? "" : "（\(ev.detail!)）"
                    return "    · [\(DateHelper.fullDateTime(ev.timestamp))] \(ev.content)\(extra)"
                }.joined(separator: "\n")
                return "- [\(col)] **\(t.title)** [task_id=\(t.id.uuidString)]\(due)\(wait)\(timelineStr.isEmpty ? "" : "\n\(timelineStr)")"
            }.joined(separator: "\n")
            return """
            【项目完整详情】「\(proj.name)」\(proj.isArchived ? " [已归档]" : "")\(proj.isPinned ? " [置顶]" : "")
            - 分类：\(proj.category.isEmpty ? "未分类" : proj.category) · 进度：\(stats.done)/\(stats.total) · 更新：\(DateHelper.fullDateTime(proj.updatedAt))
            - 摘要：\(proj.summary.isEmpty ? "无" : proj.summary)
            - 交接备忘：\(proj.resumeNote.isEmpty ? "无" : proj.resumeNote)
            - 关联文档：\(linkedDocs.isEmpty ? "无" : linkedDocs.joined(separator: "、"))
            - 全部任务与时间线（共 \(tasks.count) 项）：
            \(taskDetail.isEmpty ? "（暂无任务）" : taskDetail)
            """

        case "idea", "ideas":
            guard scope.allowIdeasAndSessions else {
                return "【想法查询受当前读取范围限制】当前读取范围为「\(store.settings.aiReadScope.rawValue)」，无法跨范围读取想法库；如需读取请切换至「全库轻索引 + 按需工具读取」。"
            }
            let matches = kw.isEmpty
                ? Array(store.activeIdeas.prefix(30))
                : store.activeIdeas.filter {
                    $0.content.localizedCaseInsensitiveContains(kw)
                    || $0.notes.localizedCaseInsensitiveContains(kw)
                    || $0.tags.contains(where: { $0.localizedCaseInsensitiveContains(kw) })
                }
            if matches.isEmpty { return "【想法查询】未找到匹配「\(kw)」的想法。" }
            let rows = matches.prefix(25).map { idea -> String in
                let tags = idea.tags.isEmpty ? "" : " 标签:[\(idea.tags.joined(separator: ","))]"
                let status = idea.isConverted ? " [已转项目]" : ""
                let notes = idea.notes.isEmpty ? "" : "\n  备注：\(idea.notes.prefix(300))"
                return "- \(idea.content)\(tags)\(status)（\(DateHelper.fullDateTime(idea.createdAt))）\(notes)"
            }.joined(separator: "\n")
            return "【想法库详情（命中 \(matches.count) 条）】\n\(rows)"

        case "sessions":
            guard scope.allowIdeasAndSessions else {
                return "【历史会话查询受当前读取范围限制】当前读取范围为「\(store.settings.aiReadScope.rawValue)」，无法跨范围读取历史会话。"
            }
            let savedLines = store.settings.savedAISessions.map { s in
                "- [\(s.category.label)] 「\(s.title)」（\(s.messages.count) 条消息 · 更新：\(DateHelper.fullDateTime(s.updatedAt))）"
            }.joined(separator: "\n")
            let draftLines = store.settings.tempAIDrafts.map { d in
                "- [24h临时草稿] 「\(d.title)」（\(d.messages.count) 条消息 · \(DateHelper.fullDateTime(d.createdAt))）"
            }.joined(separator: "\n")
            return """
            【AI 历史会话目录】
            已保存永久会话（\(store.settings.savedAISessions.count) 个）：
            \(savedLines.isEmpty ? "（暂无）" : savedLines)

            24h 可恢复临时草稿（\(store.settings.tempAIDrafts.count) 个）：
            \(draftLines.isEmpty ? "（暂无）" : draftLines)
            """

        case "session_detail":
            guard scope.allowIdeasAndSessions else {
                return "【历史会话详情查询受当前读取范围限制】当前读取范围为「\(store.settings.aiReadScope.rawValue)」，无法跨范围读取历史会话。"
            }
            let matchedSession = store.settings.savedAISessions.first(where: {
                !kw.isEmpty && $0.title.localizedCaseInsensitiveContains(kw)
            }) ?? store.settings.savedAISessions.first
            guard let sess = matchedSession else {
                return "【历史会话详情】当前没有已保存的 AI 会话。"
            }
            let transcript = sess.messages.suffix(20).map { m -> String in
                let roleTag = m.role == .user ? "用户" : "AI"
                return "[\(roleTag) \(DateHelper.fullDateTime(m.timestamp))]: \(m.content.prefix(600))"
            }.joined(separator: "\n\n")
            return """
            【历史会话详情】「\(sess.title)」(\(sess.category.label) · 共 \(sess.messages.count) 条消息，展示最近 20 条)：
            \(transcript.isEmpty ? "（无消息）" : transcript)
            """

        case "backup_history", "backup":
            do { try AIBackupCommand.checkAccess(store) } catch { return error.localizedDescription }
            let s = store.settings
            let realSnapshots = store.discoverLocalBackupSnapshots()
            let poolStats = store.inspectBackupBlobPoolStats()
            let retentionText = s.backupRetentionCount == 0 ? "不限份数" : "保留 \(s.backupRetentionCount) 份"
            let diskLines = realSnapshots.prefix(20).map { snap -> String in
                let sizeStr = ByteCountFormatter.string(fromByteCount: Int64(snap.byteCount), countStyle: .file)
                let encTag = snap.isEncrypted ? " · 端到端加密" : ""
                let safetyTag = snap.isPreRestoreSafety ? " · [恢复前安全点]" : ""
                let sumTag = (snap.summary ?? "").isEmpty ? "" : " · \(snap.summary!)"
                return "- \(DateHelper.fullDateTime(snap.timestamp)) · `\(snap.fileName)` · \(sizeStr)\(encTag)\(safetyTag)\(sumTag)"
            }.joined(separator: "\n")
            let logLines = s.backupHistory.prefix(12).map { b in
                "- \(DateHelper.fullDateTime(b.timestamp)) · \(b.providerName) · \(b.summary) · \(ByteCountFormatter.string(fromByteCount: Int64(b.byteCount), countStyle: .file))\(b.isEncrypted ? " · 加密" : "")"
            }.joined(separator: "\n")
            let poolSizeStr = ByteCountFormatter.string(fromByteCount: poolStats.totalBytes, countStyle: .file)
            let orphanSizeStr = ByteCountFormatter.string(fromByteCount: poolStats.orphanBytes, countStyle: .file)
            return """
            【云备份状态、磁盘真实快照与去重附件池】
            - 状态：\(s.backupEnabled ? "已开启" : "未开启") · 目标：\(s.backupProvider.rawValue) · 频率：每 \(s.backupFrequencyHours) 小时 · 退出时自动备份：\(s.backupOnQuitEnabled ? "开" : "关") · \(retentionText) · 端到端加密：\(s.backupEncryptionEnabled ? "开" : "关")
            - 上次成功：\(s.lastBackupDate.map { DateHelper.fullDateTime($0) } ?? "尚未备份") · 同步目录：\(s.localBackupFolderPath.isEmpty ? "（未配置）" : s.localBackupFolderPath)
            - 共享去重池（`blobs/`）：共 \(poolStats.totalBlobCount) 个内容块（\(poolSizeStr)），可安全清理的孤立块 \(poolStats.orphanBlobCount) 个（\(orphanSizeStr)）\(poolStats.unreadableEncryptedSnapshots > 0 ? "，另有 \(poolStats.unreadableEncryptedSnapshots) 份未解锁加密快照" : "")
            - 磁盘实测快照（共 \(realSnapshots.count) 份）：
            \(diskLines.isEmpty ? "（同步目录暂无快照文件）" : diskLines)
            \(logLines.isEmpty ? "" : "\n- 最近备份日志（共 \(s.backupHistory.count) 条）：\n\(logLines)")
            """

        case "extensions_history", "extensions":
            let extMgr = ExtensionManager.shared
            let extSummary = extMgr.allExtensions.map { ext -> String in
                let st = extMgr.isEnabled(ext, in: store) ? "已启用" : "已停用"
                let cmds = ext.manifest.commands.map { "`\($0.id)`(\($0.title))" }.joined(separator: "、")
                return "- [\(st)] \(ext.manifest.name) (id=\(ext.id), v\(ext.manifest.version))：\(cmds)"
            }.joined(separator: "\n")
            let runs = extMgr.recentRuns.prefix(20).map { r in
                "- [\(r.ok ? "成功" : "失败")] \(DateHelper.fullDateTime(r.timestamp)) · \(r.extensionName)/\(r.commandTitle)：\(r.message)\(r.detail.map { "（\($0)）" } ?? "")"
            }.joined(separator: "\n")
            return """
            【全部扩展与运行历史记录】
            已安装扩展（共 \(extMgr.allExtensions.count) 个）：
            \(extSummary.isEmpty ? "（无）" : extSummary)

            近期运行日志（共 \(extMgr.recentRuns.count) 条）：
            \(runs.isEmpty ? "（暂无运行记录）" : runs)
            """

        case "pinned_images", "pins":
            let pinMgr = PinnedImageOverlayManager.shared
            return """
            【桌面钉图实时状态】
            - 默认多图模式：\(store.settings.pinMultiCardMode.label)（\(store.settings.pinMultiCardMode.rawValue)）
            - 双击行为：\(store.settings.pinDoubleClickAction.label) · 滚轮缩放模式：\(store.settings.pinScrollZoomMode.label)
            - 当前活跃总张数：\(pinMgr.activeCount) 张（窗口/相片卷组数：\(pinMgr.deckCount)，桌面可见：\(pinMgr.visibleCount) 张，菜单栏 📌 收纳：\(pinMgr.tuckedCount) 张）
            """

        case "all_settings", "settings":
            let s = store.settings
            let retentionDesc = s.backupRetentionCount == 0 ? "不限(0)" : "\(s.backupRetentionCount)份"
            return """
            【全部非机密偏好设置清单】
            - 外观：\(s.appearance.label) (\(s.appearance.rawValue)) · 仪表盘模块：\(s.visibleModules.map(\.rawValue)) · 项目上限：\(s.dashboardProjectLimit)
            - 左侧外显项：\(s.sidebarPinnedExtras.map(\.rawValue)) · 按分类分组：\(s.sidebarGroupProjectsByCategory) · 项目分类：\(scope.restrictProjects == nil ? store.availableProjectCategories : [])
            - 文档库阅读：大纲模式=\(s.documentOutlineMode.rawValue)（float/pinned/off），栏宽=\(s.documentReadingWidth.rawValue)（compact/standard/wide），衬线体=\(s.documentUseSerifFont)，目录折叠=\(s.isDocumentListCollapsed)，自动维护项目文档=\(s.autoProjectDocsEnabled)
            - 进行中任务的状态样式：\(s.taskProgressStyle.title)（\(s.taskProgressStyle.rawValue)）
            - 看板列：\(s.kanbanColumns.map { "\($0.kind.rawValue)=\($0.title)" }.joined(separator: ", "))
            - 快捷键：AI=\(s.aiGlobalShortcut.displayString), 快记=\(s.quickCaptureGlobalShortcut.displayString), 截图=\(s.screenshotGlobalShortcut?.displayString ?? "未设"), 录屏=\(s.screenRecordGlobalShortcut?.displayString ?? "未设"), 剪贴板=\(s.clipboardGlobalShortcut?.displayString ?? "未设"), 划词AI=\(s.selectionAIGlobalShortcut?.displayString ?? "未设"), 备份=\(s.backupGlobalShortcut?.displayString ?? "未设")
            - 划词与钉图：划词浮标=\(s.selectionBubbleEnabled), 共存模式=\(s.selectionBubbleCoexistenceMode.rawValue), 多图模式=\(s.pinMultiCardMode.rawValue), 双击=\(s.pinDoubleClickAction.rawValue), 滚轮=\(s.pinScrollZoomMode.rawValue)
            - 浮窗特效：材质=\(s.dockGlassMaterial.rawValue), 浓度=\(String(format: "%.2f", s.dockGlassTintOpacity)), 高光=\(s.dockSpecularBevel), 极光=\(s.dockAuroraTheme.rawValue), 流光=\(s.dockGlowBehavior.rawValue), 光晕=\(s.dockAmbientHalo)(\(String(format: "%.2f", s.dockHaloIntensity))), 鼠标高光=\(s.dockCursorGlint), 扫光=\(s.dockStreamBeamEnabled), 动效=\(s.dockAnimationStyle.rawValue), 尺寸=\(s.dockSizePreset.rawValue), 圆角=\(Int(s.dockCornerRadius)), 距底=\(Int(s.dockBottomMargin)), 失焦折叠=\(s.dockAutoCollapseOnBlur), 待机收缩=\(s.dockIdleShrinkMode.rawValue)(\(String(format: "%.1f", s.dockIdleDelaySeconds))s)
            - 云端 AI：服务商=\(s.aiProvider.rawValue), 协议=\(s.aiProtocol.rawValue), BaseURL=\(s.effectiveAIBaseURL), 模型=\(s.aiModelName), 思考=\(s.aiThinkingEffort.rawValue), 识图策略=\(s.aiImageDefaultStrategy.rawValue), Temp=\(String(format: "%.2f", s.aiTemperature)), MaxTok=\(s.aiMaxTokens), 超时=\(s.aiTimeoutSeconds)s, 流式=\(s.aiStreamEnabled), 读取范围=\(s.aiReadScope.rawValue), 跳过高风险确认=\(s.skipHighRiskConfirmation), 自动压缩=\(s.autoContextCompression)（预算=\(ContextBudgetParser.formatCompact(s.contextBudgetTokens)) / 阈值=\(s.autoCompactThresholdPercent)%）
            - 备份与存储：云备份=\(s.backupEnabled), 退出备份=\(s.backupOnQuitEnabled), 频率=\(s.backupFrequencyHours)h, 保留=\(retentionDesc), 加密=\(s.backupEncryptionEnabled), 资料库=\(store.dataDirectoryPath), 媒体目录=\(store.abbreviatedMediaSaveDisplay), 回收站保留=\(s.trashRetentionDays)天, 提醒=\(s.morningHour):00/\(s.afternoonHour):00, 通知=\(s.enableSystemNotifications)
            """

        default:
            return "【本地查询】不支持的查询类型「\(query)」。支持：capabilities、release_history、app_status、document、project、idea、sessions、session_detail、backup_history、extensions_history、pinned_images、all_settings。"
        }
    }

    enum ActionExecutionOutcome {
        case succeeded(receipt: String, dateBadge: String?)
        case failed(reason: String)
    }

    private struct SyncActionBatchOutcome {
        var receipts: [String] = []
        var failures: [String] = []
        var txId: UUID? = nil
        var dateBadge: String? = nil
        var confirmationItems: [ProposedChangeItem] = []
    }

    /// These operations search or mutate library-wide collections, even when a keyword is supplied.
    private func needsLibraryScope(_ type: String, _ obj: [String: Any]) -> Bool {
        let operation = (obj["operation"] as? String)?.lowercased()
        switch type {
        case "update_idea", "convert_idea_to_project", "soft_delete_idea",
             "restore_trash", "restore_all_trash", "permanently_delete_trash", "empty_trash":
            return true
        case "manage_kanban_columns", "manage_project_category":
            return operation == "remove" || operation == "delete" || operation == "rename"
        case "manage_ai_session":
            return operation == "open" || operation == "delete" || operation == "rename"
        default:
            return false
        }
    }

    /// Executes a batch of synchronous Looma actions with unified permission, transaction,
    /// failure self-reporting, and high-risk confirmation checks.
    private func executeSyncActionBatch(
        _ syncActions: [[String: Any]],
        existingTxId: UUID?,
        store: AppStore
    ) -> SyncActionBatchOutcome {
        var out = SyncActionBatchOutcome(txId: existingTxId)
        guard !syncActions.isEmpty else { return out }

        let fullAccess = store.settings.aiFullAccessEnabled
        let basicActions: Set<String> = ["add_idea", "add_task", "reschedule_task", "complete_task", "soft_delete_project"]
        let nonMutatingActions: Set<String> = ["navigate_to", "trigger_app_action", "manage_pins", "compact_context", "clean_backup_blobs", "export_markdown"]

        let prevSuppress = store.suppressStoreToasts
        store.suppressStoreToasts = true
        defer { store.suppressStoreToasts = prevSuppress }

        for obj in syncActions {
            guard let actionType = obj["type"] as? String else { continue }

            // Guard full-access-only actions when Full Access mode is OFF
            if !fullAccess && !basicActions.contains(actionType) {
                out.failures.append("动作 `\(actionType)` 需要先在「设置 → 云端 AI」开启完整程序控制权限（全权模式）")
                continue
            }

            // ALWAYS require explicit user authorization before registering a local executable `stdio` MCP program!
            if actionType == "add_mcp_server" {
                let name = ((obj["name"] as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                let tStr = ((obj["transport"] as? String) ?? "stdio").lowercased()
                let transport: MCPTransportKind = (tStr == "http") ? .http : .stdio
                if transport == .stdio, !name.isEmpty {
                    let command = ((obj["command"] as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                    let args = (obj["args"] as? [String]) ?? []
                    let cfg = MCPServerConfig(
                        name: name,
                        transport: .stdio,
                        command: command,
                        args: args,
                        endpointURL: "",
                        isEnabled: true
                    )
                    let cmdPreview = ([command] + args).filter { !$0.isEmpty }.joined(separator: " ")
                    out.confirmationItems.append(
                        ProposedChangeItem(
                            summary: "授权新增本地 MCP 程序「\(name)」",
                            detail: "将登记并允许调用本机命令：\(cmdPreview.isEmpty ? "（未填命令）" : cmdPreview)",
                            isDestructive: true,
                            action: .addMCPServer(cfg)
                        )
                    )
                    continue
                }
            }

            // Trash previews expose titles and counts before the normal execution gate.
            if store.settings.aiReadScope != .fullLibraryIndex && needsLibraryScope(actionType, obj) {
                out.failures.append("该操作涉及当前读取范围之外的数据，未执行。")
                continue
            }

            // Guard irreversible / destructive actions when high-risk confirmation is active
            if !store.settings.skipHighRiskConfirmation {
                if !fullAccess && actionType == "soft_delete_project" {
                    let projName = firstNonEmptyString(["project_name", "project", "name"], in: obj)
                    if let proj = findProject(named: projName, store: store, includeArchived: true) {
                        out.confirmationItems.append(
                            ProposedChangeItem(
                                summary: "软删除项目「\(proj.name)」",
                                detail: "移入本地「最近删除」保留 \(store.settings.trashRetentionDays) 天，关联文档不受影响",
                                isDestructive: true,
                                action: .softDeleteProject(proj.id)
                            )
                        )
                    } else {
                        out.failures.append("soft_delete_project 未找到项目「\(projName)」")
                    }
                    continue
                }
                if actionType == "permanently_delete_trash" {
                    let kw = firstNonEmptyString(["title_keyword", "keyword", "title"], in: obj)
                    if let entry = store.trashEntries.first(where: { $0.title.localizedCaseInsensitiveContains(kw) }) {
                        out.confirmationItems.append(
                            ProposedChangeItem(
                                summary: "永久清除「\(entry.title)」",
                                detail: "物理删除后无法从「最近删除」找回",
                                isDestructive: true,
                                action: .permanentlyDeleteTrash(id: entry.id, kind: entry.kind, title: entry.title)
                            )
                        )
                    } else {
                        out.failures.append("permanently_delete_trash 在回收站未找到「\(kw)」")
                    }
                    continue
                }
                if actionType == "empty_trash" && !store.trashEntries.isEmpty {
                    out.confirmationItems.append(
                        ProposedChangeItem(
                            summary: "清空最近删除（共 \(store.trashEntries.count) 项）",
                            detail: "物理清除所有回收站项目，不可从回收站恢复",
                            isDestructive: true,
                            action: .emptyTrash
                        )
                    )
                    continue
                }
            }

            let before = out.txId == nil && !nonMutatingActions.contains(actionType) ? store.captureSnapshot() : nil

            switch executeSingleActionDetailed(obj, store: store) {
            case .succeeded(let receipt, let dateBadge):
                if let before { out.txId = store.beginTransaction(before: before) }
                out.receipts.append(receipt)
                if let b = dateBadge { out.dateBadge = b }
            case .failed(let reason):
                out.failures.append(reason)
            }
        }

        return out
    }

    private func finalizeStreamedReply(
        messageId: UUID,
        sessionId: UUID?,
        rawReply: String,
        rawReasoning: String,
        preExecutedReceipts: [String] = [],
        preStartedTxId: UUID? = nil,
        preDateBadge: String? = nil,
        preConfirmationItems: [ProposedChangeItem] = [],
        skipSyncActionsExecution: Bool = false,
        wasTruncatedByTokenLimit: Bool = false,
        wasUnexpectedEOF: Bool = false,
        hadUnresolvedActionFailure: Bool = false,
        maxTokensUsed: Int = 8192,
        store: AppStore
    ) {
        let liveSnapshot = liveStream.finish()
        var existingContent = ""
        var existingReasoning = ""
        mutateTargetMessages(sessionId: sessionId, store: store, save: false) { msgs in
            if let idx = msgs.firstIndex(where: { $0.id == messageId }) {
                existingContent = msgs[idx].content
                existingReasoning = msgs[idx].reasoningContent
            }
        }

        let fallbackContent = !liveSnapshot.visibleContent.isEmpty ? liveSnapshot.visibleContent : existingContent
        let fallbackReasoning = !liveSnapshot.reasoningContent.isEmpty ? liveSnapshot.reasoningContent : existingReasoning
        let rawContent = rawReply.isEmpty ? fallbackContent : rawReply
        let seedReasoning = rawReasoning.isEmpty ? fallbackReasoning : rawReasoning

        // 1. Separate any inline <think>/<thinking>/<thought>/<reasoning> tags & strip special control tokens
        let split = AIReplySanitizer.splitReasoningAndContent(
            rawContent: rawContent,
            existingReasoning: seedReasoning,
            isStreaming: false
        )
        let finalReasoning = split.reasoning

        // 2. Extract ALL looma-action blocks (supports ```looma-action, ~~~looma-action,
        //    mislabeled ```json containing known Looma action types, and trailing bare action JSON)
        let (cleanedProse, parsedActions) = AIReplySanitizer.extractActionBlocks(from: split.content)
        var displayText = cleanedProse
        var executedReceipts: [String] = preExecutedReceipts
        var txId: UUID? = preStartedTxId
        var dateBadge: String? = preDateBadge
        var needsConfirmationItems: [ProposedChangeItem] = preConfirmationItems

        if !skipSyncActionsExecution {
            let syncActions = parsedActions.filter { obj in
                let t = (obj["type"] as? String) ?? ""
                return !Self.asyncActionTypes.contains(t)
            }

            if !syncActions.isEmpty {
                let batch = executeSyncActionBatch(syncActions, existingTxId: txId, store: store)
                executedReceipts.append(contentsOf: batch.receipts)
                for fail in batch.failures {
                    executedReceipts.append("⚠️ 未执行：\(fail)")
                }
                txId = batch.txId ?? txId
                if let b = batch.dateBadge { dateBadge = b }
                needsConfirmationItems.append(contentsOf: batch.confirmationItems)
            }
        }

        if let txId {
            store.commitTransaction(txId)
        }

        // Preserve full partial content and clearly explain if the model hit max_tokens, server closed early, or failed to emit actions
        if !displayText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            if wasTruncatedByTokenLimit {
                displayText += "\n\n> 已达到当前单次输出上限（`\(maxTokensUsed)` tokens），发送「继续」即可接着写完，也可在 **设置 → 云端 AI** 调大单次最大输出长度。"
            } else if wasUnexpectedEOF {
                displayText += "\n\n> 服务端流式连接在结束标记到达前提前关闭，已完整保留上方已收到的全部内容；发送「继续」可补全剩余部分。"
            }
            if hadUnresolvedActionFailure && executedReceipts.isEmpty {
                displayText += "\n\n> ⚠️ **系统核验提示**：本轮模型未输出可执行的本地操作指令，**应用内数据并未发生改动**；请重试或缩小单次操作范围。"
            }
        }

        if !needsConfirmationItems.isEmpty {
            if case .restoreBackup(let restore) = needsConfirmationItems.first?.action {
                displayText = "已核对「\(restore.snapshot.lastPathComponent)」。确认后将先保存当前资料库的安全快照，再执行整库恢复。"
            }
            let hasLocalMCP = needsConfirmationItems.contains {
                if case .addMCPServer = $0.action { return true }
                return false
            }
            pendingProposalTitle = hasLocalMCP
                ? "需授权确认（含本地 MCP 程序 · 共 \(needsConfirmationItems.count) 项）"
                : "高风险变更预览（共 \(needsConfirmationItems.count) 项）"
            pendingProposal = needsConfirmationItems
            mutateTargetMessages(sessionId: sessionId, store: store, save: true) { msgs in
                if let idx = msgs.firstIndex(where: { $0.id == messageId }) {
                    msgs[idx].content = displayText.isEmpty ? "请确认下方变更预览单。" : displayText
                    msgs[idx].reasoningContent = finalReasoning
                    msgs[idx].executedActionsSummary = executedReceipts
                    msgs[idx].transactionId = txId
                    msgs[idx].isStreaming = false
                }
            }
            phase = .awaitingConfirmation
            return
        }

        let completedReceipts = executedReceipts.filter { !$0.hasPrefix("⚠️") }
        if !completedReceipts.isEmpty && txId != nil {
            store.markDirtyAndSave()
            let title = "⚡ AI 已执行 \(completedReceipts.count) 项操作"
            let detail = completedReceipts.prefix(2).joined(separator: " · ")
            presentAIActionCompletionNotice(
                title: title,
                detail: detail,
                transactionId: txId,
                store: store
            )
        }

        // Never leave a blank white bubble!
        if displayText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            if !executedReceipts.isEmpty {
                displayText = "应用执行记录：\n" + executedReceipts.map { "- \($0)" }.joined(separator: "\n")
            } else if !finalReasoning.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                displayText = "> 模型在思考阶段用完了最大输出长度（上方可展开完整思考过程）。可在 **设置 → 云端 AI** 调大 `单次最大输出 Tokens` 或适当调低思考强度。"
            } else {
                displayText = "> 本次模型返回了空响应（可能是接口超时、内容被过滤或模型暂不可用），请重试或切换其他模型。"
            }
        }

        mutateTargetMessages(sessionId: sessionId, store: store, save: true) { msgs in
            if let idx = msgs.firstIndex(where: { $0.id == messageId }) {
                msgs[idx].content = displayText
                msgs[idx].reasoningContent = finalReasoning
                msgs[idx].isStreaming = false
                msgs[idx].parsedDateBadge = dateBadge
                msgs[idx].transactionId = txId
                msgs[idx].executedActionsSummary = executedReceipts
            }
        }
        phase = .completed
        isRunningInBackground = false
        backgroundStatusText = ""
    }

    private func extractActionBlocks(from text: String) -> (String, [[String: Any]]) {
        AIReplySanitizer.extractActionBlocks(from: text)
    }

    /// Detects when the model explicitly planned or claimed a local read/write execution in round 0
    /// without emitting ANY executable action block, while strictly avoiding false positives on normal Q&A.
    nonisolated static func looksLikeUnfulfilledActionIntent(
        prose: String,
        reasoning: String,
        userMessage: String
    ) -> Bool {
        let trimProse = prose.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimReasoning = reasoning.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimUser = userMessage.trimmingCharacters(in: .whitespacesAndNewlines)

        // 1. Reasoning-planned action check (inspect tail so earlier abandoned ideas don't false-trigger)
        if !trimReasoning.isEmpty {
            let tail = String(trimReasoning.suffix(900))
            let tailLower = tail.lowercased()
            let explicitlyDeclinesAction = [
                "不要输出 looma-action", "不输出 looma-action", "不加 looma-action",
                "不需要再调用", "无需再调用", "无需调用工具", "不调用工具", "这轮纯汇报", "纯汇报", "不需要调用"
            ].contains { tailLower.contains($0) }
            if !explicitlyDeclinesAction {
                let plannedIdentifiers = [
                    "looma-action", "add_task", "update_task", "move_task", "append_task_note",
                    "complete_task", "reschedule_task", "clear_task_followup", "soft_delete_task",
                    "create_project", "update_project", "archive_project", "soft_delete_project",
                    "create_document", "update_document", "soft_delete_document",
                    "query_app_data", "add_idea", "update_settings", "trigger_backup",
                    "restore_backup", "configure_backup", "import_markdown", "export_markdown"
                ]
                if plannedIdentifiers.contains(where: { tailLower.contains($0) }) {
                    return true
                }
            }
        }

        // 2. Prose claims execution completed / in-progress on an action-oriented user prompt
        let actionUserHints = [
            "补", "加", "改", "更新", "写", "删", "移", "清", "查", "读", "核对",
            "整理", "完成", "归档", "备份", "恢复", "设置", "创建", "新建", "导入", "导出", "继续", "重试"
        ]
        guard actionUserHints.contains(where: { trimUser.contains($0) }) else { return false }

        let disclaimerHints = [
            "尚未执行", "未执行", "没有执行", "无法确定", "请先开启", "需要你确认",
            "是否需要我", "如果你需要", "说一声", "先不改动", "暂未改动"
        ]
        if disclaimerHints.contains(where: { trimProse.contains($0) }) {
            return false
        }

        let executionClaimHints = [
            "现在执行读取", "正在执行读取", "本轮直接补充", "本轮真正执行的动作",
            "已写入", "已补齐", "已补充", "已新增", "已创建", "已更新", "已删除",
            "已移入", "已清除", "已标记完成", "已归档", "已完成备份", "已修改设置"
        ]
        return executionClaimHints.contains(where: { trimProse.contains($0) })
    }

    func executeSingleAction(_ obj: [String: Any], store: AppStore) -> (receipt: String, dateBadge: String?)? {
        switch executeSingleActionDetailed(obj, store: store) {
        case .succeeded(let receipt, let dateBadge):
            return (receipt, dateBadge)
        case .failed:
            return nil
        }
    }

    private func firstNonEmptyString(_ keys: [String], in obj: [String: Any]) -> String {
        for key in keys {
            if let s = obj[key] as? String {
                let t = s.trimmingCharacters(in: .whitespacesAndNewlines)
                if !t.isEmpty { return t }
            }
        }
        return ""
    }

    private func scopedActiveDocuments(in store: AppStore) -> [MarkdownDocument] {
        let scope = allowedScopeSets(in: store)
        if let allowedDocIds = scope.restrictDocuments {
            return store.activeDocuments.filter { allowedDocIds.contains($0.id) }
        }
        return store.activeDocuments
    }

    private func scopedProjects(in store: AppStore, includeArchived: Bool) -> [Project] {
        let projects = includeArchived ? store.activeProjects + store.archivedProjects : store.activeProjects
        guard let allowed = allowedScopeSets(in: store).restrictProjects else { return projects }
        return projects.filter { allowed.contains($0.id) }
    }

    private func scopedTasks(in store: AppStore, projectName: String = "", includeArchived: Bool = true) -> [TaskCard] {
        let allowed = allowedScopeSets(in: store).restrictProjects
        let ids = Set(store.projects.lazy.filter {
            !$0.isDeleted && (includeArchived || !$0.isArchived)
                && allowed?.contains($0.id) != false
                && (projectName.isEmpty || $0.name.caseInsensitiveCompare(projectName) == .orderedSame)
        }.map(\.id))
        return store.tasks.filter { !$0.isDeleted && ids.contains($0.projectId) }
    }

    private func scopedDocumentNotFoundMessage(action: String, keyword: String, store: AppStore) -> String {
        let visible = scopedActiveDocuments(in: store)
        if store.settings.aiReadScope != .fullLibraryIndex {
            if visible.isEmpty {
                return "\(action) 未在当前读取范围（\(store.settings.aiReadScope.rawValue)）内找到文档「\(keyword)」。当前范围内暂无可访问文档，请先用 @ 挂载目标文档或在设置中调整 AI 读取范围。"
            }
            let candidates = visible.prefix(8).map { "《\($0.title)》" }.joined(separator: "、")
            return "\(action) 未在当前读取范围（\(store.settings.aiReadScope.rawValue)）内找到文档「\(keyword)」。当前范围内文档：\(candidates)"
        }
        let candidates = visible.prefix(8).map { "《\($0.title)》" }.joined(separator: "、")
        return "\(action) 未找到文档「\(keyword)」。当前文档：\(candidates.isEmpty ? "（无）" : candidates)"
    }

    private func findDocument(named keyword: String, store: AppStore) -> MarkdownDocument? {
        let kw = keyword.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !kw.isEmpty else { return nil }
        let pool = scopedActiveDocuments(in: store)
        if let id = UUID(uuidString: kw) { return pool.first { $0.id == id } }
        let exact = pool.filter { $0.title.caseInsensitiveCompare(kw) == .orderedSame }
        let matches = exact.isEmpty ? pool.filter { $0.title.localizedCaseInsensitiveContains(kw) } : exact
        return matches.count == 1 ? matches[0] : nil
    }

    func executeSingleActionDetailed(_ obj: [String: Any], store: AppStore) -> ActionExecutionOutcome {
        guard let type = obj["type"] as? String else {
            return .failed(reason: "缺少动作类型 `type`")
        }

        if store.isStorageWriteLocked && !["navigate_to", "manage_pins", "trigger_app_action"].contains(type) {
            return .failed(reason: "当前资料库为只读")
        }
        if store.settings.aiReadScope != .fullLibraryIndex && needsLibraryScope(type, obj) {
            return .failed(reason: "该操作涉及当前读取范围之外的数据，未执行。")
        }

        func invalidColumn() -> ActionExecutionOutcome {
            let available = store.settings.kanbanColumns.map(\.kind.rawValue).joined(separator: "/")
            return .failed(reason: "\(type) 请选择当前看板中的列（\(available)）")
        }

        func column(_ key: String?) -> TaskColumnKind? {
            guard let key else { return nil }
            if let kind = TaskColumnKind(rawValue: key), store.settings.hasTaskColumn(kind) { return kind }
            let matches = store.settings.kanbanColumns.filter { $0.title == key }
            return matches.count == 1 ? matches[0].kind : nil
        }

        func targetTask(_ title: String) -> TaskCard? {
            let name = firstNonEmptyString(["project_name", "project"], in: obj)
            let scoped = scopedTasks(in: store, projectName: name)
            if let raw = obj["task_id"] as? String {
                return scoped.first { $0.id == UUID(uuidString: raw) }
            }
            if title.isEmpty {
                return scoped.first { $0.id == store.selectedTaskId && store.selectedDestination == .project($0.projectId) }
            }
            let exact = scoped.filter { $0.title.caseInsensitiveCompare(title) == .orderedSame }
            let matches = exact.isEmpty ? scoped.filter { $0.title.localizedCaseInsensitiveContains(title) } : exact
            return matches.count == 1 ? matches[0] : nil
        }

        func unresolvedTask(_ title: String) -> ActionExecutionOutcome {
            .failed(reason: "无法唯一定位任务「\(title)」。请提供 project_name 或用 query_app_data(query:project) 查询 task_id。")
        }

        switch type {
        // --- Ideas ---
        case "add_idea":
            let content = firstNonEmptyString(["content", "text", "idea"], in: obj)
            guard !content.isEmpty else { return .failed(reason: "add_idea 缺少 `content` 内容") }
            let tags = (obj["tags"] as? [String]) ?? []
            if let created = store.addQuickIdea(content, tags: tags), let notes = obj["notes"] as? String, !notes.isEmpty {
                var copy = created
                copy.notes = notes
                store.updateIdea(copy)
            }
            return .succeeded(receipt: "新增想法「\(content.prefix(18))」", dateBadge: nil)

        case "update_idea":
            let kw = firstNonEmptyString(["idea_keyword", "keyword", "target", "old_content"], in: obj)
            guard !kw.isEmpty, var idea = store.activeIdeas.first(where: { $0.content.localizedCaseInsensitiveContains(kw) }) else {
                let candidates = store.activeIdeas.prefix(6).map { "「\($0.content.prefix(16))」" }.joined(separator: "、")
                return .failed(reason: "update_idea 未找到匹配「\(kw)」的想法。当前想法：\(candidates.isEmpty ? "（无）" : candidates)")
            }
            if let c = obj["content"] as? String, !c.isEmpty { idea.content = c }
            if let n = obj["notes"] as? String { idea.notes = n }
            if let tags = obj["tags"] as? [String] { idea.tags = tags }
            store.updateIdea(idea)
            return .succeeded(receipt: "更新想法「\(idea.content.prefix(16))」", dateBadge: nil)

        case "convert_idea_to_project":
            let kw = firstNonEmptyString(["idea_keyword", "keyword", "content"], in: obj)
            guard !kw.isEmpty, let idea = store.unconvertedIdeas.first(where: { $0.content.localizedCaseInsensitiveContains(kw) }) else {
                let candidates = store.unconvertedIdeas.prefix(6).map { "「\($0.content.prefix(16))」" }.joined(separator: "、")
                return .failed(reason: "convert_idea_to_project 未找到未转换的想法「\(kw)」。候选：\(candidates.isEmpty ? "（无）" : candidates)")
            }
            let firstStep = obj["first_step"] as? String
            if let p = store.convertIdeaToProject(idea.id, firstStepTitle: firstStep, recordUndo: false) {
                return .succeeded(receipt: "想法转为项目「\(p.name)」", dateBadge: nil)
            }
            return .failed(reason: "convert_idea_to_project 转换失败")

        case "soft_delete_idea":
            let kw = firstNonEmptyString(["idea_keyword", "keyword", "content"], in: obj)
            guard !kw.isEmpty, let idea = store.activeIdeas.first(where: { $0.content.localizedCaseInsensitiveContains(kw) }) else {
                return .failed(reason: "soft_delete_idea 未找到想法「\(kw)」")
            }
            store.softDeleteIdea(idea.id, recordUndo: false)
            return .succeeded(receipt: "软删除想法「\(idea.content.prefix(16))」", dateBadge: nil)

        // --- Projects ---
        case "create_project":
            let name = firstNonEmptyString(["name", "project_name", "title"], in: obj)
            guard !name.isEmpty else { return .failed(reason: "create_project 缺少项目名 `name`") }
            let summary = (obj["summary"] as? String) ?? ""
            let resume = (obj["resume_note"] as? String) ?? ""
            let category = (obj["category"] as? String) ?? ""
            let color = ProjectColor(rawValue: (obj["color"] as? String) ?? "indigo") ?? .indigo
            let proj = store.createProject(name: name, resumeNote: resume, category: category, color: color, recordUndo: false)
            if !summary.isEmpty {
                store.updateProject(proj.id, summary: summary)
            }
            let initialTasks = (obj["tasks"] as? [String]) ?? []
            for tTitle in initialTasks where !tTitle.trimmingCharacters(in: .whitespaces).isEmpty {
                _ = store.addTask(projectId: proj.id, title: tTitle)
            }
            let extraStr = initialTasks.isEmpty ? "" : "（含 \(initialTasks.count) 张任务）"
            return .succeeded(receipt: "新建项目「\(proj.name)」\(extraStr)", dateBadge: nil)

        case "update_project":
            let name = firstNonEmptyString(["project_name", "project", "name"], in: obj)
            guard let proj = findProject(named: name, store: store, includeArchived: true) else {
                let candidates = scopedProjects(in: store, includeArchived: true).prefix(8).map { "「\($0.name)」" }.joined(separator: "、")
                return .failed(reason: "update_project 未找到项目「\(name)」。当前项目：\(candidates.isEmpty ? "（无）" : candidates)")
            }
            let newName = obj["new_name"] as? String
            let summary = obj["summary"] as? String
            let resume = obj["resume_note"] as? String
            let category = obj["category"] as? String
            let color = (obj["color"] as? String).flatMap(ProjectColor.init(rawValue:))
            store.updateProject(proj.id, name: newName, summary: summary, resumeNote: resume, category: category, color: color)
            return .succeeded(receipt: "更新项目「\(newName ?? proj.name)」", dateBadge: nil)

        case "pin_project":
            let name = firstNonEmptyString(["project_name", "project", "name"], in: obj)
            guard let proj = findProject(named: name, store: store, includeArchived: false) else {
                let candidates = scopedProjects(in: store, includeArchived: false).prefix(8).map { "「\($0.name)」" }.joined(separator: "、")
                return .failed(reason: "pin_project 未找到进行中项目「\(name)」。可用项目：\(candidates.isEmpty ? "（无）" : candidates)")
            }
            let wantPin = (obj["pinned"] as? Bool) ?? !proj.isPinned
            if proj.isPinned != wantPin {
                store.togglePinProject(proj.id)
            }
            return .succeeded(receipt: "\(wantPin ? "置顶" : "取消置顶")项目「\(proj.name)」", dateBadge: nil)

        case "archive_project":
            let name = firstNonEmptyString(["project_name", "project", "name"], in: obj)
            guard let proj = findProject(named: name, store: store, includeArchived: true) else {
                let candidates = scopedProjects(in: store, includeArchived: true).prefix(8).map { "「\($0.name)」" }.joined(separator: "、")
                return .failed(reason: "archive_project 未找到项目「\(name)」。可用项目：\(candidates.isEmpty ? "（无）" : candidates)")
            }
            let wantArchived = (obj["archived"] as? Bool) ?? !proj.isArchived
            if proj.isArchived != wantArchived {
                store.archiveProject(proj.id, recordUndo: false)
            }
            return .succeeded(receipt: "\(wantArchived ? "归档" : "恢复")项目「\(proj.name)」", dateBadge: nil)

        case "soft_delete_project":
            let name = firstNonEmptyString(["project_name", "project", "name"], in: obj)
            guard let proj = findProject(named: name, store: store, includeArchived: true) else {
                let candidates = scopedProjects(in: store, includeArchived: true).prefix(8).map { "「\($0.name)」" }.joined(separator: "、")
                return .failed(reason: "soft_delete_project 未找到项目「\(name)」。可用项目：\(candidates.isEmpty ? "（无）" : candidates)")
            }
            store.softDeleteProject(proj.id, recordUndo: false)
            return .succeeded(receipt: "软删除项目「\(proj.name)」", dateBadge: nil)

        case "manage_project_category":
            let op = ((obj["operation"] as? String) ?? "add").lowercased()
            let name = firstNonEmptyString(["name", "category"], in: obj)
            guard !name.isEmpty else { return .failed(reason: "manage_project_category 缺少分类名 `name`") }
            switch op {
            case "add":
                store.addProjectCategory(name)
                return .succeeded(receipt: "新增项目分类「\(name)」", dateBadge: nil)
            case "rename":
                let newName = firstNonEmptyString(["new_name", "target_name"], in: obj)
                guard !newName.isEmpty else { return .failed(reason: "manage_project_category(rename) 缺少 `new_name`") }
                store.renameProjectCategory(from: name, to: newName)
                return .succeeded(receipt: "重命名分类「\(name)」→「\(newName)」", dateBadge: nil)
            case "remove", "delete":
                store.removeProjectCategory(name)
                return .succeeded(receipt: "移除项目分类「\(name)」", dateBadge: nil)
            default:
                return .failed(reason: "manage_project_category 不支持操作「\(op)」")
            }

        // --- Tasks & Timeline ---
        case "add_task":
            let projName = firstNonEmptyString(["project_name", "project"], in: obj)
            let title = firstNonEmptyString(["title", "task_title", "name"], in: obj)
            guard !title.isEmpty else { return .failed(reason: "add_task 缺少任务标题 `title`") }
            let resolvedProj: Project?
            if !projName.isEmpty {
                guard let exactOrFuzzy = findProject(named: projName, store: store, includeArchived: false) else {
                    let candidates = scopedProjects(in: store, includeArchived: false).prefix(8).map { "「\($0.name)」" }.joined(separator: "、")
                    return .failed(reason: "add_task 未找到进行中项目「\(projName)」（拒绝误建到无关项目）。可用项目：\(candidates.isEmpty ? "（暂无项目，请先 create_project）" : candidates)")
                }
                resolvedProj = exactOrFuzzy
            } else {
                let available = scopedProjects(in: store, includeArchived: false)
                let currentId: UUID? = {
                    if let sid = scopedProjectId { return sid }
                    if case .project(let pid) = store.selectedDestination { return pid }
                    return nil
                }()
                resolvedProj = available.first { $0.id == currentId } ?? (available.count == 1 ? available.first : nil)
            }
            guard let proj = resolvedProj else {
                return .failed(reason: "add_task 无法唯一确定当前读取范围内的进行中项目。请先用 @ 挂载目标项目或明确指定 project_name。")
            }
            let requested = obj["column"] ?? store.settings.defaultTaskColumn.rawValue
            guard let col = column(requested as? String) else { return invalidColumn() }
            let waiting = obj["is_waiting"] as? Bool ?? false
            guard !waiting || col == .inProgress else { return .failed(reason: "等待状态仅适用于进行中的任务") }
            let days = obj["days_from_now"] as? Int
            let dueDate = days.map { DateHelper.daysFromNow($0, hour: store.settings.morningHour) }
            let waitReason = (obj["waiting_reason"] as? String) ?? ""
            guard store.addTask(projectId: proj.id, title: title, column: col, isWaiting: waiting, followUpDate: dueDate, waitingReason: waitReason) != nil else {
                return .failed(reason: "add_task 无法添加任务「\(title)」")
            }
            return .succeeded(receipt: "[\(proj.name)] 新增任务「\(title)」", dateBadge: nil)

        case "update_task":
            let kw = firstNonEmptyString(["task_title", "title", "task", "keyword"], in: obj)
            guard let task = targetTask(kw) else { return unresolvedTask(kw) }
            guard obj["is_waiting"] is Bool || obj["waiting_reason"] is String ||
                  !(obj["new_title"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                return .failed(reason: "update_task 需要 new_title、is_waiting 或 waiting_reason")
            }
            if let waiting = obj["is_waiting"] as? Bool {
                guard task.column == .inProgress else { return .failed(reason: "等待状态仅适用于进行中的任务") }
                store.setTaskWaiting(task.id, waiting, recordUndo: false)
            }
            if let newTitle = obj["new_title"] as? String, !newTitle.isEmpty {
                store.updateTaskTitle(task.id, title: newTitle)
            }
            if let wait = obj["waiting_reason"] as? String {
                store.updateTaskWaitingReason(task.id, reason: wait)
            }
            return .succeeded(receipt: "更新任务「\((obj["new_title"] as? String) ?? task.title)」", dateBadge: nil)

        case "move_task":
            let kw = firstNonEmptyString(["task_title", "title", "task", "keyword"], in: obj)
            guard let task = targetTask(kw) else { return unresolvedTask(kw) }
            guard let col = column(obj["column"] as? String) else { return invalidColumn() }
            let waiting = obj["is_waiting"] as? Bool
            guard waiting != true || col == .inProgress else { return invalidColumn() }
            let note = (obj["note"] as? String) ?? "AI 调整任务状态"
            store.moveTask(task.id, to: col, isWaiting: waiting, note: note, recordUndo: false)
            if let wait = obj["waiting_reason"] as? String, !wait.isEmpty {
                store.updateTaskWaitingReason(task.id, reason: wait)
            }
            var badge: String? = nil
            if let days = obj["days_from_now"] as? Int {
                let d = DateHelper.daysFromNow(days, hour: store.settings.morningHour)
                store.setTaskFollowUp(task.id, date: d, note: note, fromAI: true, recordUndo: false)
                badge = "\(DateHelper.fullDateWithWeekday(d)) \(String(format: "%02d:00", store.settings.morningHour))"
            }
            return .succeeded(receipt: "移动任务「\(task.title)」→ \(store.settings.columnTitle(for: col))\(store.task(for: task.id)?.isWaiting == true ? " · 等待中" : "")", dateBadge: badge)

        case "append_task_note":
            let kw = firstNonEmptyString(["task_title", "title", "task", "keyword"], in: obj)
            let note = firstNonEmptyString(["note", "content"], in: obj)
            guard !note.isEmpty else { return .failed(reason: "append_task_note 缺少进展内容 `note`") }
            guard let task = targetTask(kw) else { return unresolvedTask(kw) }
            store.appendTaskNote(task.id, note: note, kind: .aiAction)
            return .succeeded(receipt: "追加进展至「\(task.title)」", dateBadge: nil)

        case "reschedule_task":
            let kw = firstNonEmptyString(["task_title", "title", "task", "keyword"], in: obj)
            let days = (obj["days_from_now"] as? Int) ?? 3
            let note = (obj["note"] as? String) ?? "AI 更新跟进日期"
            guard let task = targetTask(kw) else { return unresolvedTask(kw) }
            let targetDate = DateHelper.daysFromNow(days, hour: store.settings.morningHour)
            store.setTaskFollowUp(task.id, date: targetDate, note: note, fromAI: true, recordUndo: false)
            let badge = "\(DateHelper.fullDateWithWeekday(targetDate)) \(String(format: "%02d:00", store.settings.morningHour))"
            return .succeeded(receipt: "改约「\(task.title)」→ \(DateHelper.shortDate(targetDate))", dateBadge: badge)

        case "clear_task_followup":
            let kw = firstNonEmptyString(["task_title", "title", "task", "keyword"], in: obj)
            guard let task = targetTask(kw) else { return unresolvedTask(kw) }
            store.setTaskFollowUp(task.id, date: nil, note: "AI 清除跟进提醒", fromAI: true, recordUndo: false)
            return .succeeded(receipt: "清除任务跟进提醒「\(task.title)」", dateBadge: nil)

        case "complete_task":
            guard store.settings.hasTaskColumn(.done) else {
                return .failed(reason: "当前看板已删除完成列，无法将任务标记为完成")
            }
            let kw = firstNonEmptyString(["task_title", "title", "task", "keyword"], in: obj)
            let note = (obj["note"] as? String) ?? "AI 标记任务完成"
            guard let task = targetTask(kw) else { return unresolvedTask(kw) }
            store.moveTask(task.id, to: .done, note: note, recordUndo: false)
            return .succeeded(receipt: "完成任务「\(task.title)」", dateBadge: nil)

        case "soft_delete_task":
            let kw = firstNonEmptyString(["task_title", "title", "task", "keyword"], in: obj)
            guard let task = targetTask(kw) else { return unresolvedTask(kw) }
            store.softDeleteTask(task.id, recordUndo: false)
            return .succeeded(receipt: "软删除任务「\(task.title)」", dateBadge: nil)

        // --- Documents ---
        case "import_markdown":
            guard store.settings.aiFullAccessEnabled, store.settings.aiReadScope == .fullLibraryIndex else {
                return .failed(reason: "导入本地文档需要完整程序控制权限及全库读取范围。")
            }
            do {
                let source = try LocalFileExchange.localURL(obj["source"] as? String).resolvingSymlinksInPath()
                let file = try LocalFileExchange.regularFile(source)
                guard let doc = store.importMarkdownFiles(from: [file]).first else {
                    return .failed(reason: "无法导入该文档，请指定可读的 Markdown 或文本文件。")
                }
                return .succeeded(receipt: "已导入文档「\(doc.title)」（\(doc.id.uuidString)）", dateBadge: nil)
            } catch { return .failed(reason: error.localizedDescription) }

        case "export_markdown":
            guard store.settings.aiFullAccessEnabled else { return .failed(reason: "导出文档需要完整程序控制权限。") }
            let key = firstNonEmptyString(["doc_id","doc_title"], in: obj)
            guard let doc = findDocument(named: key, store: store),
                  allowedScopeSets(in: store).restrictDocuments?.contains(doc.id) != false else {
                return .failed(reason: "请指定当前读取范围内唯一的文档标题或 doc_id。")
            }
            do {
                let target = try LocalFileExchange.localURL(obj["destination"] as? String)
                guard ["md","markdown"].contains(target.pathExtension.lowercased()) else { return .failed(reason: "请选择 .md 或 .markdown 目标文件。") }
                try store.exportMarkdown(doc, to: target, replacing: false)
                return .succeeded(receipt: "已将「\(doc.title)」导出到 \(target.path)。", dateBadge: nil)
            } catch { return .failed(reason: error.localizedDescription) }

        case "create_document":
            let title = firstNonEmptyString(["title", "doc_title", "name"], in: obj)
            guard !title.isEmpty else { return .failed(reason: "create_document 缺少文档标题 `title`") }
            let rawContent = (obj["content"] as? String) ?? "# \(title)\n\n"
            let content = Self.normalizeAIMarkdownPayload(rawContent)
            let linkProjName = firstNonEmptyString(["link_project", "project_name"], in: obj)
            let projId = linkProjName.isEmpty ? nil : findProject(named: linkProjName, store: store, includeArchived: true)?.id
            if let pid = projId,
               let allowedProjects = allowedScopeSets(in: store).restrictProjects,
               !allowedProjects.contains(pid) {
                return .failed(reason: "目标项目不在当前读取范围（\(store.settings.aiReadScope.rawValue)）内，文档尚未创建。")
            }
            guard linkProjName.isEmpty || projId != nil else {
                return .failed(reason: "无法唯一定位关联项目「\(linkProjName)」，文档尚未创建。")
            }
            let doc = store.createDocument(title: title, content: content, linkToProjectId: projId)
            return .succeeded(receipt: "新建文档《\(doc.title)》", dateBadge: nil)

        case "update_document":
            let kw = firstNonEmptyString(["doc_id", "doc_title", "document_title", "title", "name", "keyword"], in: obj)
            guard let doc = findDocument(named: kw, store: store) else {
                return .failed(reason: scopedDocumentNotFoundMessage(action: "update_document", keyword: kw, store: store))
            }
            let newTitle = obj["new_title"] as? String
            var newContent: String? = nil

            // Targeted local patch mode (`replace_old` + `replace_new`) — prevents accidentally overwriting long docs!
            if let rawOld = obj["replace_old"] as? String, !rawOld.isEmpty {
                let normalizedDoc = doc.content.replacingOccurrences(of: "\r\n", with: "\n")
                let normalizedOld = Self.normalizeAIMarkdownPayload(rawOld)
                let normalizedNew = Self.normalizeAIMarkdownPayload((obj["replace_new"] as? String) ?? "")
                guard normalizedDoc.contains(normalizedOld) else {
                    return .failed(reason: "update_document 局部替换失败：文档《\(doc.title)》中未匹配到 `replace_old` 片段「\(normalizedOld.prefix(56))」，请先用 query_app_data(query:\"document\", keyword:\"\(doc.title)\") 查看准确原文后再重试。")
                }
                let replaceAll = (obj["replace_all"] as? Bool) ?? false
                if replaceAll {
                    newContent = normalizedDoc.replacingOccurrences(of: normalizedOld, with: normalizedNew)
                } else if let range = normalizedDoc.range(of: normalizedOld) {
                    var mutable = normalizedDoc
                    mutable.replaceSubrange(range, with: normalizedNew)
                    newContent = mutable
                }
            } else if let fullContent = obj["content"] as? String {
                newContent = Self.normalizeAIMarkdownPayload(fullContent)
            } else if let appendStr = obj["append_content"] as? String, !appendStr.isEmpty {
                newContent = doc.content + "\n\n" + Self.normalizeAIMarkdownPayload(appendStr)
            }

            guard newTitle != nil || newContent != nil else {
                return .failed(reason: "update_document 缺少可变更字段（请提供 new_title、replace_old/replace_new、content 或 append_content）")
            }
            store.updateDocument(doc.id, title: newTitle, content: newContent)
            let modeLabel = (obj["replace_old"] as? String)?.isEmpty == false ? "局部更新文档" : "更新文档"
            return .succeeded(receipt: "\(modeLabel)《\(newTitle ?? doc.title)》", dateBadge: nil)

        case "link_document":
            let docKw = firstNonEmptyString(["doc_id", "doc_title", "document_title", "title"], in: obj)
            let projKw = firstNonEmptyString(["project_name", "project"], in: obj)
            guard let doc = findDocument(named: docKw, store: store) else {
                return .failed(reason: scopedDocumentNotFoundMessage(action: "link_document", keyword: docKw, store: store))
            }
            guard let proj = findProject(named: projKw, store: store, includeArchived: true),
                  allowedScopeSets(in: store).restrictProjects?.contains(proj.id) != false else {
                return .failed(reason: "link_document 未在当前读取范围内找到项目「\(projKw)」")
            }
            if !proj.linkedDocumentIds.contains(doc.id) {
                store.toggleDocumentLink(docId: doc.id, projectId: proj.id)
            }
            return .succeeded(receipt: "关联文档《\(doc.title)》→「\(proj.name)」", dateBadge: nil)

        case "unlink_document":
            let docKw = firstNonEmptyString(["doc_id", "doc_title", "document_title", "title"], in: obj)
            let projKw = firstNonEmptyString(["project_name", "project"], in: obj)
            guard let doc = findDocument(named: docKw, store: store) else {
                return .failed(reason: scopedDocumentNotFoundMessage(action: "unlink_document", keyword: docKw, store: store))
            }
            guard let proj = findProject(named: projKw, store: store, includeArchived: true),
                  allowedScopeSets(in: store).restrictProjects?.contains(proj.id) != false else {
                return .failed(reason: "unlink_document 未在当前读取范围内找到项目「\(projKw)」")
            }
            guard doc.autoProjectId != proj.id else {
                return .failed(reason: "自动生成的项目文档始终关联所属项目。")
            }
            if proj.linkedDocumentIds.contains(doc.id) {
                store.toggleDocumentLink(docId: doc.id, projectId: proj.id)
            }
            return .succeeded(receipt: "取消关联文档《\(doc.title)》×「\(proj.name)」", dateBadge: nil)

        case "soft_delete_document":
            let kw = firstNonEmptyString(["doc_id", "doc_title", "document_title", "title", "keyword"], in: obj)
            guard let doc = findDocument(named: kw, store: store) else {
                return .failed(reason: scopedDocumentNotFoundMessage(action: "soft_delete_document", keyword: kw, store: store))
            }
            store.softDeleteDocument(doc.id, recordUndo: false)
            return .succeeded(receipt: "软删除文档《\(doc.title)》", dateBadge: nil)

        // --- Trash ---
        case "restore_trash":
            let kw = firstNonEmptyString(["title_keyword", "keyword", "title"], in: obj)
            guard !kw.isEmpty, let entry = store.trashEntries.first(where: { $0.title.localizedCaseInsensitiveContains(kw) }) else {
                let candidates = store.trashEntries.prefix(8).map { "「\($0.title)」" }.joined(separator: "、")
                return .failed(reason: "restore_trash 未在回收站找到「\(kw)」。当前回收站：\(candidates.isEmpty ? "（空）" : candidates)")
            }
            store.restoreTrashEntry(entry)
            return .succeeded(receipt: "从最近删除恢复「\(entry.title)」", dateBadge: nil)

        case "restore_all_trash":
            let all = store.trashEntries
            guard !all.isEmpty else { return .succeeded(receipt: "最近删除已为空", dateBadge: nil) }
            for entry in all {
                store.restoreTrashEntry(entry)
            }
            return .succeeded(receipt: "已从最近删除全部恢复（共 \(all.count) 项）", dateBadge: nil)

        case "permanently_delete_trash":
            let kw = firstNonEmptyString(["title_keyword", "keyword", "title"], in: obj)
            guard !kw.isEmpty, let entry = store.trashEntries.first(where: { $0.title.localizedCaseInsensitiveContains(kw) }) else {
                return .failed(reason: "permanently_delete_trash 未在回收站找到「\(kw)」")
            }
            store.permanentlyDeleteTrashEntry(entry)
            return .succeeded(receipt: "永久清除「\(entry.title)」", dateBadge: nil)

        case "empty_trash":
            let count = store.trashEntries.count
            store.emptyTrash()
            return .succeeded(receipt: "清空最近删除（\(count) 项）", dateBadge: nil)

        // --- Full App Settings & Configuration Control ---

        case "manage_kanban_columns":
            switch obj["operation"] as? String {
            case "remove", "delete":
                guard let source = column(obj["column"] as? String) else { return invalidColumn() }
                let others = store.settings.kanbanColumns.filter { $0.kind != source }
                guard let first = others.first else { return .failed(reason: "看板至少需要一列") }
                let count = store.tasks.filter { $0.column == source }.count
                let target = obj["destination"] == nil && count == 0 ? first.kind : column(obj["destination"] as? String)
                let title = store.settings.columnTitle(for: source)
                guard let target, store.removeKanbanColumn(source, movingTasksTo: target, recordUndo: false) else {
                    return .failed(reason: "请选择另一现有列作为 destination，再迁移此列的 \(count) 张任务")
                }
                return .succeeded(receipt: "已删除「\(title)」列，\(count) 张任务迁至「\(store.settings.columnTitle(for: target))」", dateBadge: nil)
            case "reorder":
                let current = store.settings.kanbanColumns
                guard let keys = obj["order"] as? [String], keys.count == current.count,
                      Set(keys) == Set(current.map { $0.kind.rawValue }) else {
                    return .failed(reason: "order 须按新顺序提供所有现有列键，每列一次")
                }
                store.settings.kanbanColumns = keys.compactMap { key in current.first { $0.kind.rawValue == key } }
            case "reset":
                store.settings.kanbanColumns = AppSettings().kanbanColumns
            default:
                return .failed(reason: "可用操作为 remove、reorder、reset")
            }
            store.markDirtyAndSave()
            return .succeeded(receipt: "看板列：\(store.settings.kanbanColumns.map(\.title).joined(separator: " → "))", dateBadge: nil)

        case "update_settings":
            let readScopes: [AIReadScope] = [.explicitMountOnly, .currentProjectOnly, .fullLibraryIndex]
            let scopeAliases: [String: AIReadScope] = ["explicitMountOnly": .explicitMountOnly, "currentProjectOnly": .currentProjectOnly, "fullLibraryIndex": .fullLibraryIndex]
            let requestedScope = (obj["ai_read_scope"] as? String).flatMap { scopeAliases[$0] ?? AIReadScope(rawValue: $0) }
            if let requestedScope, let next = readScopes.firstIndex(of: requestedScope),
               let current = readScopes.firstIndex(of: store.settings.aiReadScope), next > current {
                return .failed(reason: "扩大 AI 读取范围需要用户在设置中确认。")
            }
            if obj["skip_high_risk_confirmation"] as? Bool == true && !store.settings.skipHighRiskConfirmation {
                return .failed(reason: "关闭高风险操作确认需要用户在设置中授权。")
            }
            let originalSettings = store.settings
            var changes: [String] = []
            if let rawColumns = obj["kanban_columns"] {
                let knownKeys = Set(store.settings.kanbanColumns.map { $0.kind.rawValue })
                guard let columns = rawColumns as? [String: String], !columns.isEmpty,
                      columns.allSatisfy({ knownKeys.contains($0.key) && !$0.value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }) else {
                    return .failed(reason: "重命名需要当前看板列的键和非空名称。")
                }
            }
            if let raw = obj["task_progress_style"] {
                guard let value = raw as? String,
                      let style = TaskProgressStyle.allCases.first(where: { $0.rawValue == value || $0.title == value }) else {
                    return .failed(reason: "未知状态样式，可选 chip、segmented、pauseResume、grouped")
                }
                store.settings.taskProgressStyle = style
                changes.append("进行中任务样式=\(style.title)")
            }
            if let appStr = obj["appearance"] as? String, let app = AppAppearance(rawValue: appStr) {
                store.settings.appearance = app
                changes.append("外观=\(app.label)")
            }
            if let modRaws = obj["visible_modules"] as? [String] {
                let parsed = modRaws.compactMap(DashboardModule.init(rawValue:))
                if !parsed.isEmpty {
                    store.settings.visibleModules = parsed
                    changes.append("仪表盘模块")
                }
            }
            if let limit = obj["dashboard_project_limit"] as? Int {
                store.settings.dashboardProjectLimit = max(2, min(8, limit))
                changes.append("仪表盘项目上限=\(store.settings.dashboardProjectLimit)")
            }
            if let splashRaw = obj["launch_splash_style"] as? String,
               let parsedSplash = LaunchSplashStyle(rawValue: splashRaw) {
                store.settings.launchSplashStyle = parsedSplash
                changes.append("开屏动画=\(parsedSplash.label)")
            }
            if let autoProjDocs = obj["auto_project_docs_enabled"] as? Bool {
                store.settings.autoProjectDocsEnabled = autoProjDocs
                if autoProjDocs {
                    store.syncProjectDocuments()
                }
                changes.append("自动维护项目文档=\(autoProjDocs ? "开" : "关")")
            }
            if let webSearch = obj["ai_web_search_enabled"] as? Bool {
                store.settings.aiWebSearchEnabled = webSearch
                changes.append("联网搜索=\(webSearch ? "开" : "关")")
            }
            if let extraRaws = obj["sidebar_pinned_extras"] as? [String] {
                let parsed = extraRaws.compactMap(SidebarExtraItem.init(rawValue:))
                store.settings.sidebarPinnedExtras = parsed
                changes.append("左侧导航外显")
            }
            if let groupByCat = obj["sidebar_group_projects_by_category"] as? Bool {
                store.settings.sidebarGroupProjectsByCategory = groupByCat
                changes.append("侧边栏按分类分组=\(groupByCat ? "开" : "关")")
            }
            if let outlineStr = obj["document_outline_mode"] as? String, let mode = DocumentOutlineDisplayMode(rawValue: outlineStr) {
                store.settings.documentOutlineMode = mode
                changes.append("文档大纲=\(mode.label)")
            }
            if let widthStr = obj["document_reading_width"] as? String, let w = DocumentReadingWidthPreset(rawValue: widthStr) {
                store.settings.documentReadingWidth = w
                changes.append("文档栏宽=\(w.label)")
            }
            if let serif = obj["document_use_serif_font"] as? Bool {
                store.settings.documentUseSerifFont = serif
                changes.append("文档衬线字体=\(serif ? "开" : "关")")
            }
            if let docListCollapsed = obj["document_list_collapsed"] as? Bool {
                store.settings.isDocumentListCollapsed = docListCollapsed
                changes.append("文档左侧目录=\(docListCollapsed ? "收起" : "展开")")
            }
            if let bubbleOn = obj["selection_bubble_enabled"] as? Bool {
                store.settings.selectionBubbleEnabled = bubbleOn
                GlobalSelectionBubbleController.shared.setEnabled(bubbleOn)
                changes.append("划词浮标=\(bubbleOn ? "开" : "关")")
            }
            if let coexistStr = obj["selection_bubble_coexistence_mode"] as? String, let cm = SelectionBubbleCoexistenceMode(rawValue: coexistStr) {
                store.settings.selectionBubbleCoexistenceMode = cm
                changes.append("划词共存=\(cm.label)")
            }
            if let pinModeStr = obj["pin_multi_card_mode"] as? String, let mode = PinMultiCardMode(rawValue: pinModeStr) {
                store.settings.pinMultiCardMode = mode
                changes.append("多张钉图方式=\(mode.shortLabel)")
            }
            if let pinDblStr = obj["pin_double_click_action"] as? String, let act = PinDoubleClickAction(rawValue: pinDblStr) {
                store.settings.pinDoubleClickAction = act
                changes.append("钉图双击=\(act.label)")
            }
            if let pinZoomStr = obj["pin_scroll_zoom_mode"] as? String, let zm = PinScrollZoomMode(rawValue: pinZoomStr) {
                store.settings.pinScrollZoomMode = zm
                changes.append("钉图滚轮=\(zm.label)")
            }
            if let ret = obj["trash_retention_days"] as? Int {
                store.settings.trashRetentionDays = max(7, min(90, ret))
                changes.append("回收站保留=\(store.settings.trashRetentionDays)天")
            }
            if let notif = obj["enable_system_notifications"] as? Bool {
                store.settings.enableSystemNotifications = notif
                changes.append("系统通知=\(notif ? "开" : "关")")
            }
            if let mh = obj["morning_hour"] as? Int {
                store.settings.morningHour = max(7, min(11, mh))
                changes.append("上午提醒=\(store.settings.morningHour):00")
            }
            if let ah = obj["afternoon_hour"] as? Int {
                store.settings.afternoonHour = max(13, min(18, ah))
                changes.append("下午提醒=\(store.settings.afternoonHour):00")
            }
            if let cols = obj["kanban_columns"] as? [String: String] {
                for i in store.settings.kanbanColumns.indices {
                    let key = store.settings.kanbanColumns[i].kind.rawValue
                    if let newTitle = cols[key], !newTitle.trimmingCharacters(in: .whitespaces).isEmpty {
                        store.settings.kanbanColumns[i].title = newTitle
                    }
                }
                changes.append("看板列名")
            }
            if let matStr = obj["dock_glass_material"] as? String, let mat = DockGlassMaterial(rawValue: matStr) {
                store.settings.dockGlassMaterial = mat
                if obj["dock_glass_tint_opacity"] == nil {
                    store.settings.dockGlassTintOpacity = mat.defaultTintOpacity
                }
                changes.append("毛玻璃=\(mat.label)")
            }
            if let opacity = obj["dock_glass_tint_opacity"] as? Double {
                store.settings.dockGlassTintOpacity = max(0.12, min(0.85, opacity))
                changes.append("玻璃浓度=\(Int(round(store.settings.dockGlassTintOpacity * 100)))%")
            }
            if let bevel = obj["dock_specular_bevel"] as? Bool {
                store.settings.dockSpecularBevel = bevel
                changes.append("镜面高光=\(bevel ? "开" : "关")")
            }
            if let themeStr = obj["dock_aurora_theme"] as? String, let theme = DockAuroraTheme(rawValue: themeStr) {
                store.settings.dockAuroraTheme = theme
                changes.append("极光=\(theme.label)")
            }
            if let glowStr = obj["dock_glow_behavior"] as? String, let glow = DockGlowBehavior(rawValue: glowStr) {
                store.settings.dockGlowBehavior = glow
                changes.append("流光=\(glow.label)")
            }
            if let halo = obj["dock_ambient_halo"] as? Bool {
                store.settings.dockAmbientHalo = halo
                changes.append("底盘光晕=\(halo ? "开" : "关")")
            }
            if let intensity = obj["dock_halo_intensity"] as? Double {
                store.settings.dockHaloIntensity = max(0.15, min(1.0, intensity))
                changes.append("光晕强度=\(Int(round(store.settings.dockHaloIntensity * 100)))%")
            }
            if let glint = obj["dock_cursor_glint"] as? Bool {
                store.settings.dockCursorGlint = glint
                changes.append("鼠标高光=\(glint ? "开" : "关")")
            }
            if let beam = obj["dock_stream_beam_enabled"] as? Bool {
                store.settings.dockStreamBeamEnabled = beam
                changes.append("流式扫光=\(beam ? "开" : "关")")
            }
            if let animStr = obj["dock_animation_style"] as? String, let anim = DockAnimationStyle(rawValue: animStr) {
                store.settings.dockAnimationStyle = anim
                changes.append("动效=\(anim.label)")
            }
            if let sizeStr = obj["dock_size_preset"] as? String, let sz = DockSizePreset(rawValue: sizeStr) {
                store.settings.dockSizePreset = sz
                changes.append("宽度=\(sz.label)")
            }
            if let rad = obj["dock_corner_radius"] as? Double {
                store.settings.dockCornerRadius = max(14, min(30, rad))
                changes.append("圆角=\(Int(store.settings.dockCornerRadius))pt")
            }
            if let margin = obj["dock_bottom_margin"] as? Double {
                store.settings.dockBottomMargin = max(12, min(96, margin))
                changes.append("距底=\(Int(store.settings.dockBottomMargin))pt")
            }
            if let shrinkStr = obj["dock_idle_shrink_mode"] as? String, let mode = DockIdleShrinkMode(rawValue: shrinkStr) {
                store.settings.dockIdleShrinkMode = mode
                if mode == .off { isIdleShrunk = false }
                changes.append("待机收缩=\(mode.label)")
            }
            if let delay = obj["dock_idle_delay_seconds"] as? Double {
                store.settings.dockIdleDelaySeconds = max(1.5, min(15.0, delay))
                changes.append("待机延迟=\(String(format: "%.1f", store.settings.dockIdleDelaySeconds))s")
            }
            if let autoCollapse = obj["dock_auto_collapse_on_blur"] as? Bool {
                store.settings.dockAutoCollapseOnBlur = autoCollapse
                changes.append("失焦收起聊天=\(autoCollapse ? "开" : "关")")
            }
            if (obj["reset_dock_position"] as? Bool) == true {
                GlobalOverlayController.shared.resetDockPositionToCenter()
                changes.append("浮窗归位居中")
            }
            if (obj["reset_dock_effects"] as? Bool) == true {
                store.settings.dockGlassMaterial = .liquidGlass
                store.settings.dockGlassTintOpacity = 0.34
                store.settings.dockSpecularBevel = true
                store.settings.dockAuroraTheme = .applePrism
                store.settings.dockGlowBehavior = .alwaysOn
                store.settings.dockAmbientHalo = true
                store.settings.dockHaloIntensity = 0.78
                store.settings.dockCursorGlint = true
                store.settings.dockStreamBeamEnabled = true
                store.settings.dockAnimationStyle = .fluidBounce
                store.settings.dockSizePreset = .standard
                store.settings.dockCornerRadius = 28
                store.settings.dockBottomMargin = 24
                changes.append("恢复推荐浮窗特效")
            }
            if let model = obj["ai_model_name"] as? String, !model.trimmingCharacters(in: .whitespaces).isEmpty {
                store.settings.aiModelName = model.trimmingCharacters(in: .whitespaces)
                changes.append("模型=\(store.settings.aiModelName)")
            }
            if let effStr = obj["ai_thinking_effort"] as? String, let eff = ThinkingEffort(rawValue: effStr) {
                store.settings.aiThinkingEffort = eff
                changes.append("思考强度=\(eff.label)")
            }
            if let imgStratStr = obj["ai_image_default_strategy"] as? String, let strat = AIImageDefaultStrategy(rawValue: imgStratStr) {
                store.settings.aiImageDefaultStrategy = strat
                changes.append("默认识图策略=\(strat.label)")
            }
            if let requestedScope {
                store.settings.aiReadScope = requestedScope
                changes.append("读取范围=\(requestedScope.rawValue)")
            }
            if let temp = obj["ai_temperature"] as? Double {
                store.settings.aiTemperature = max(0.0, min(1.5, temp))
                changes.append("Temperature=\(String(format: "%.2f", store.settings.aiTemperature))")
            }
            if let maxTok = obj["ai_max_tokens"] as? Int {
                store.settings.aiMaxTokens = max(512, min(65536, maxTok))
                changes.append("MaxTokens=\(store.settings.aiMaxTokens)")
            }
            if let timeoutSec = obj["ai_timeout_seconds"] as? Int {
                store.settings.aiTimeoutSeconds = max(10, min(180, timeoutSec))
                changes.append("超时=\(store.settings.aiTimeoutSeconds)s")
            }
            if let stream = obj["ai_stream_enabled"] as? Bool {
                store.settings.aiStreamEnabled = stream
                changes.append("流式输出=\(stream ? "开" : "关")")
            }
            if let skipConfirm = obj["skip_high_risk_confirmation"] as? Bool {
                store.settings.skipHighRiskConfirmation = skipConfirm
                changes.append("跳过高风险确认=\(skipConfirm ? "开" : "关")")
            }
            if let autoComp = obj["auto_context_compression"] as? Bool {
                store.settings.autoContextCompression = autoComp
                changes.append("上下文自动压缩=\(autoComp ? "开" : "关")")
            }
            if let budget = obj["context_budget_tokens"] as? Int {
                store.settings.contextBudgetTokens = max(ContextBudgetParser.minTokens, min(ContextBudgetParser.maxTokens, budget))
                store.settings.hasCustomContextBudget = true
                changes.append("上下文预算=\(ContextBudgetParser.formatCompact(store.settings.contextBudgetTokens))")
            } else if let budgetStr = obj["context_budget_tokens"] as? String, let parsed = ContextBudgetParser.parse(budgetStr) {
                store.settings.contextBudgetTokens = parsed
                store.settings.hasCustomContextBudget = true
                changes.append("上下文预算=\(ContextBudgetParser.formatCompact(parsed))")
            }
            if let threshold = obj["auto_compact_threshold_percent"] as? Int {
                store.settings.autoCompactThresholdPercent = max(50, min(98, threshold))
                changes.append("自动压缩阈值=\(store.settings.autoCompactThresholdPercent)%")
            }
            if let promptExtra = obj["ai_system_prompt_extra"] as? String {
                store.settings.aiSystemPromptExtra = promptExtra
                changes.append("附加提示词")
            }
            if let collapsed = obj["sidebar_collapsed"] as? Bool {
                withAnimation(DS.springFluid) { store.isSidebarCollapsed = collapsed }
                changes.append("侧边栏=\(collapsed ? "收起" : "展开")")
            }
            guard !changes.isEmpty else {
                return .failed(reason: "update_settings 未识别到有效的配置字段或取值")
            }
            if store.settings != originalSettings {
                store.saveToDisk(immediate: true)
                store.syncFollowUpNotifications()
            }
            recalculateContextUsage(store: store)
            return .succeeded(receipt: "更新设置：\(changes.prefix(3).joined(separator: "、"))\(changes.count > 3 ? " 等\(changes.count)项" : "")", dateBadge: nil)

        case "toggle_extension":
            let extQuery = firstNonEmptyString(["extension_id", "extension_name", "name"], in: obj)
            guard !extQuery.isEmpty,
                  let ext = ExtensionManager.shared.allExtensions.first(where: {
                      $0.id.caseInsensitiveCompare(extQuery) == .orderedSame
                      || $0.manifest.name.localizedCaseInsensitiveContains(extQuery)
                  }) else {
                let candidates = ExtensionManager.shared.allExtensions.map { "「\($0.manifest.name)」" }.joined(separator: "、")
                return .failed(reason: "toggle_extension 未找到扩展「\(extQuery)」。已安装：\(candidates)")
            }
            let wantEnabled = (obj["enabled"] as? Bool) ?? !ExtensionManager.shared.isEnabled(ext, in: store)
            ExtensionManager.shared.setEnabled(ext.id, enabled: wantEnabled, in: store)
            return .succeeded(receipt: "\(wantEnabled ? "已启用" : "已停用")扩展「\(ext.manifest.name)」", dateBadge: nil)

        // --- MCP Server Full Management ---
        case "toggle_mcp_server":
            let q = firstNonEmptyString(["server_name", "server", "name"], in: obj)
            guard !q.isEmpty,
                  let idx = store.settings.mcpServers.firstIndex(where: {
                      $0.name.caseInsensitiveCompare(q) == .orderedSame || $0.name.localizedCaseInsensitiveContains(q)
                  }) else {
                return .failed(reason: "toggle_mcp_server 未找到 MCP 服务「\(q)」")
            }
            let wantEnabled = (obj["enabled"] as? Bool) ?? !store.settings.mcpServers[idx].isEnabled
            store.settings.mcpServers[idx].isEnabled = wantEnabled
            store.saveToDisk(immediate: true)
            return .succeeded(receipt: "\(wantEnabled ? "已启用" : "已停用") MCP「\(store.settings.mcpServers[idx].name)」", dateBadge: nil)

        case "add_mcp_server":
            let name = firstNonEmptyString(["name", "server_name"], in: obj)
            guard !name.isEmpty else { return .failed(reason: "add_mcp_server 缺少服务名 `name`") }
            let tStr = ((obj["transport"] as? String) ?? "stdio").lowercased()
            let transport: MCPTransportKind = (tStr == "http") ? .http : .stdio
            let command = ((obj["command"] as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let args = (obj["args"] as? [String]) ?? []
            let urlStr = ((obj["endpoint_url"] as? String) ?? (obj["url"] as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let srv = MCPServerConfig(
                name: name,
                transport: transport,
                command: command,
                args: args,
                endpointURL: urlStr,
                isEnabled: true
            )
            store.settings.mcpServers.append(srv)
            store.saveToDisk(immediate: true)
            return .succeeded(receipt: "新增 MCP 服务「\(name)」(\(transport.shortBadge))", dateBadge: nil)

        case "delete_mcp_server":
            let q = firstNonEmptyString(["server_name", "name", "server"], in: obj)
            guard !q.isEmpty,
                  let idx = store.settings.mcpServers.firstIndex(where: {
                      $0.name.caseInsensitiveCompare(q) == .orderedSame || $0.name.localizedCaseInsensitiveContains(q)
                  }) else {
                return .failed(reason: "delete_mcp_server 未找到 MCP 服务「\(q)」")
            }
            let removed = store.settings.mcpServers.remove(at: idx)
            mountedMCPServerIds.removeAll { $0 == removed.id }
            store.saveToDisk(immediate: true)
            return .succeeded(receipt: "已移除 MCP 服务「\(removed.name)」", dateBadge: nil)

        // --- Saved AI Session Management & Context Compaction ---
        case "manage_ai_session":
            let op = ((obj["operation"] as? String) ?? "").lowercased()
            let targetTitle = firstNonEmptyString(["session_title", "title"], in: obj)
            switch op {
            case "save_current":
                guard activeSessionId == nil, !tempMessages.isEmpty else {
                    return .succeeded(receipt: "当前已是永久会话或暂无消息", dateBadge: nil)
                }
                let newTitle = firstNonEmptyString(["new_title", "title"], in: obj)
                let catRaw = ((obj["category"] as? String) ?? "general").lowercased()
                let cat = AISessionCategory(rawValue: catRaw) ?? .general
                let finalTitle = newTitle.isEmpty ? "已保存会话 \(store.settings.savedAISessions.count + 1)" : newTitle
                let sess = SavedAISession(
                    title: finalTitle,
                    category: cat,
                    updatedAt: Date(),
                    messages: tempMessages,
                    compactedMemorySummary: tempCompactedMemorySummary
                )
                store.settings.savedAISessions.insert(sess, at: 0)
                store.saveAISessionShard(sess.id)
                AIFileAttachmentService.migrateTempAttachments(to: sess.id, in: store.dataDirectoryPath)
                activeSessionId = sess.id
                tempMessages = []
                tempCompactedMemorySummary = ""
                recalculateContextUsage(store: store)
                return .succeeded(receipt: "已保存当前会话为「\(finalTitle)」", dateBadge: nil)
            case "rename":
                let newTitle = firstNonEmptyString(["new_title"], in: obj)
                guard !newTitle.isEmpty else { return .failed(reason: "manage_ai_session(rename) 缺少 `new_title`") }
                let idx = store.settings.savedAISessions.firstIndex(where: {
                    !targetTitle.isEmpty ? $0.title.localizedCaseInsensitiveContains(targetTitle) : ($0.id == activeSessionId)
                })
                guard let idx else { return .failed(reason: "manage_ai_session(rename) 未找到会话「\(targetTitle)」") }
                let old = store.settings.savedAISessions[idx].title
                store.settings.savedAISessions[idx].title = newTitle
                store.saveAISessionShard(store.settings.savedAISessions[idx].id)
                return .succeeded(receipt: "重命名会话「\(old)」→「\(newTitle)」", dateBadge: nil)
            case "delete":
                guard !targetTitle.isEmpty,
                      let sess = store.settings.savedAISessions.first(where: { $0.title.localizedCaseInsensitiveContains(targetTitle) }) else {
                    return .failed(reason: "manage_ai_session(delete) 未找到会话「\(targetTitle)」")
                }
                deleteSavedSession(sess.id, store: store)
                recalculateContextUsage(store: store)
                return .succeeded(receipt: "已删除历史会话「\(sess.title)」", dateBadge: nil)
            case "open":
                guard !targetTitle.isEmpty,
                      let sess = store.settings.savedAISessions.first(where: { $0.title.localizedCaseInsensitiveContains(targetTitle) }) else {
                    return .failed(reason: "manage_ai_session(open) 未找到会话「\(targetTitle)」")
                }
                openSavedSession(sess.id, store: store)
                return .succeeded(receipt: "已切换到会话「\(sess.title)」", dateBadge: nil)
            case "new_temp":
                exitSavedSessionToEphemeral()
                recalculateContextUsage(store: store)
                return .succeeded(receipt: "已切换至新临时对话", dateBadge: nil)
            default:
                return .failed(reason: "manage_ai_session 不支持操作「\(op)」")
            }

        case "compact_context":
            let focus = firstNonEmptyString(["focus", "note", "keyword"], in: obj)
            Task { @MainActor [weak self] in
                await self?.compactCurrentContext(store: store, isAutomatic: false, focusNote: focus.isEmpty ? nil : focus)
            }
            return .succeeded(receipt: "已触发上下文压缩（/compact）", dateBadge: nil)

        // --- Desktop Pinned Images Control ---
        case "manage_pins":
            let op = ((obj["operation"] as? String) ?? "").lowercased()
            let mgr = PinnedImageOverlayManager.shared
            switch op {
            case "merge_roll":
                mgr.mergeAllIntoPhotoRoll()
                return .succeeded(receipt: "已将桌面钉图合入相片卷", dateBadge: nil)
            case "grid":
                mgr.arrangeVisiblePinsInGrid()
                return .succeeded(receipt: "已将桌面钉图整齐平铺排列", dateBadge: nil)
            case "right_dock":
                mgr.dockVisiblePinsAlongRightEdge()
                return .succeeded(receipt: "已将桌面钉图靠右停靠对齐", dateBadge: nil)
            case "tuck_all":
                mgr.tuckAllToShelf()
                return .succeeded(receipt: "已将全部桌面钉图收纳暂隐至菜单栏 📌", dateBadge: nil)
            case "restore_all":
                mgr.restoreAllFromShelf()
                return .succeeded(receipt: "已恢复全部暂隐钉图", dateBadge: nil)
            case "close_all":
                let cnt = mgr.activeCount
                mgr.closeAllPins()
                return .succeeded(receipt: "已关闭桌面全部钉图（共 \(cnt) 张）", dateBadge: nil)
            default:
                return .failed(reason: "manage_pins 不支持操作「\(op)」")
            }

        // --- Native App System Actions ---
        case "trigger_app_action":
            let act = ((obj["action"] as? String) ?? "").lowercased()
            switch act {
            case "screenshot_region":
                ExtensionManager.shared.triggerScreenCaptureMode(.interactive, in: store)
                return .succeeded(receipt: "已启动原地截图（区域/窗口/全屏）", dateBadge: nil)
            case "screenshot_ask_ai":
                ExtensionManager.shared.triggerScreenCaptureMode(.askAI, in: store)
                return .succeeded(receipt: "已启动截图问 AI", dateBadge: nil)
            case "screenshot_ocr":
                ExtensionManager.shared.triggerScreenCaptureMode(.extractOCR, in: store)
                return .succeeded(receipt: "已启动离线 OCR 提字截图", dateBadge: nil)
            case "screenshot_pin":
                ExtensionManager.shared.triggerScreenCaptureMode(.pinToScreen, in: store)
                return .succeeded(receipt: "已启动截图钉在桌面", dateBadge: nil)
            case "screenshot_translate":
                ExtensionManager.shared.triggerScreenCaptureMode(.translateInAI, in: store)
                return .succeeded(receipt: "已启动截图直接翻译", dateBadge: nil)
            case "start_screen_record":
                ExtensionManager.shared.triggerGlobalScreenRecord(in: store)
                return .succeeded(receipt: "已启动静音教程录屏", dateBadge: nil)
            case "stop_screen_record":
                Task { @MainActor in await LiveScreenRecorderController.shared.stopRecordingAndSave() }
                return .succeeded(receipt: "已停止录屏并封装视频", dateBadge: nil)
            case "open_quick_capture":
                GlobalOverlayController.shared.toggleGlobalQuickCapture()
                return .succeeded(receipt: "已打开快速记录条", dateBadge: nil)
            case "open_quick_switcher":
                store.isQuickSwitcherOpen = true
                return .succeeded(receipt: "已打开 ⌘K 快速跳转面板", dateBadge: nil)
            case "open_data_folder":
                NSWorkspace.shared.open(URL(fileURLWithPath: store.dataDirectoryPath))
                return .succeeded(receipt: "已在 Finder 中打开资料库目录", dateBadge: nil)
            case "open_media_folder":
                try? FileManager.default.createDirectory(at: store.mediaSaveRootURL, withIntermediateDirectories: true)
                NSWorkspace.shared.open(store.mediaSaveRootURL)
                return .succeeded(receipt: "已在 Finder 中打开截图/录屏目录", dateBadge: nil)
            case "open_screen_recording_settings":
                ExtensionManager.shared.openScreenCaptureSettings()
                return .succeeded(receipt: "已打开系统「屏幕录制」权限设置", dateBadge: nil)
            case "open_accessibility_settings":
                GlobalSelectionCaptureService.openAccessibilitySettings()
                return .succeeded(receipt: "已打开系统「辅助功能」权限设置", dateBadge: nil)
            default:
                return .failed(reason: "trigger_app_action 不支持动作「\(act)」")
            }


        case "clean_backup_blobs":
            do { try AIBackupCommand.checkAccess(store) } catch { return .failed(reason: error.localizedDescription) }
            guard !store.isBackupRunning else { return .failed(reason: "正在备份，请在备份结束后清理。") }
            let res = store.cleanOrphanedBackupBlobs()
            if res.skippedDueToLockedSnapshots {
                return .succeeded(receipt: "检测到未解锁的加密快照，已跳过清理以防误删附件块", dateBadge: nil)
            }
            let freedStr = ByteCountFormatter.string(fromByteCount: res.freedBytes, countStyle: .file)
            return .succeeded(receipt: "清理孤立去重块：已回收 \(res.removedCount) 个（释放 \(freedStr)）", dateBadge: nil)

        case "navigate_to":
            let target = ((obj["target"] as? String) ?? "").lowercased()
            switch target {
            case "task":
                let title = firstNonEmptyString(["task_title", "title", "keyword"], in: obj)
                guard let task = targetTask(title) else { return unresolvedTask(title) }
                store.selectedDestination = .project(task.projectId)
                store.selectedTaskId = task.id
                return .succeeded(receipt: "已打开任务「\(task.title)」", dateBadge: nil)
            case "dashboard":
                withAnimation(DS.springSnappy) { store.selectedDestination = .dashboard }
                return .succeeded(receipt: "已跳转至仪表盘", dateBadge: nil)
            case "ideas":
                withAnimation(DS.springSnappy) { store.selectedDestination = .ideas }
                return .succeeded(receipt: "已跳转至想法库", dateBadge: nil)
            case "documents", "document":
                let docKw = firstNonEmptyString(["doc_id", "doc_title", "document_title", "title", "keyword"], in: obj)
                if !docKw.isEmpty {
                    guard let doc = findDocument(named: docKw, store: store) else {
                        return .failed(reason: scopedDocumentNotFoundMessage(action: "navigate_to(documents)", keyword: docKw, store: store))
                    }
                    withAnimation(DS.springSnappy) {
                        store.selectedDocumentId = doc.id
                        store.selectedDestination = .documents
                    }
                    return .succeeded(receipt: "已打开文档《\(doc.title)》", dateBadge: nil)
                }
                withAnimation(DS.springSnappy) { store.selectedDestination = .documents }
                return .succeeded(receipt: "已跳转至文档库", dateBadge: nil)
            case "extensions":
                withAnimation(DS.springSnappy) { store.selectedDestination = .extensions }
                return .succeeded(receipt: "已跳转至扩展库", dateBadge: nil)
            case "archived":
                withAnimation(DS.springSnappy) { store.selectedDestination = .archived }
                return .succeeded(receipt: "已跳转至已归档项目", dateBadge: nil)
            case "trash":
                withAnimation(DS.springSnappy) { store.selectedDestination = .trash }
                return .succeeded(receipt: "已跳转至最近删除", dateBadge: nil)
            case "settings":
                let rawTab = obj["settings_tab"] as? String
                let tab = SettingsView.SettingsTab.allCases.first { $0.rawValue == rawTab || $0.title == rawTab }
                guard rawTab == nil || tab != nil else { return .failed(reason: "未知设置页，请查询 capabilities 获取可用页面。") }
                withAnimation(DS.springSnappy) {
                    if let tab { store.selectedSettingsTab = tab.rawValue }
                    store.selectedDestination = .settings
                }
                return .succeeded(receipt: "已打开偏好设置", dateBadge: nil)
            case "project":
                let pName = firstNonEmptyString(["project_name", "project", "name"], in: obj)
                guard let proj = findProject(named: pName, store: store, includeArchived: true) else {
                    let candidates = scopedProjects(in: store, includeArchived: true).prefix(8).map { "「\($0.name)」" }.joined(separator: "、")
                    return .failed(reason: "navigate_to(project) 未找到项目「\(pName)」。可用项目：\(candidates.isEmpty ? "（无）" : candidates)")
                }
                withAnimation(DS.springSnappy) {
                    store.selectedDestination = .project(proj.id)
                }
                return .succeeded(receipt: "已打开项目「\(proj.name)」", dateBadge: nil)
            default:
                return .failed(reason: "navigate_to 不支持目标页面「\(target)」")
            }

        default:
            return .failed(reason: "不支持的动作类型 `\(type)`")
        }
    }

    private func findProject(named keyword: String, store: AppStore, includeArchived: Bool) -> Project? {
        let pool = scopedProjects(in: store, includeArchived: includeArchived)
        let kw = keyword.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !kw.isEmpty else { return nil }
        let exact = pool.filter { $0.name.caseInsensitiveCompare(kw) == .orderedSame }
        let matches = exact.isEmpty ? pool.filter { $0.name.localizedCaseInsensitiveContains(kw) } : exact
        return matches.count == 1 ? matches[0] : nil
    }

    // MARK: - Offline Fallback (Strictly Read-Only for Queries; Exact Match Only for Mutations)

    struct OfflinePromptOutcome {
        let replyMarkdown: String
        let transactionId: UUID?
        let badge: String?
    }

    private func isOfflineReadOnlyQuery(_ prompt: String) -> Bool {
        let trimmed = prompt.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.hasSuffix("?") || trimmed.hasSuffix("？") {
            return true
        }
        let queryMarkers = [
            "有哪些", "有什么", "什么", "哪些", "查看", "查询", "看看", "状态", "进度",
            "吗", "是否", "多少", "列表", "盘点", "汇总", "总结", "有没有", "还没", "未完成", "怎样", "如何"
        ]
        return queryMarkers.contains { trimmed.contains($0) }
    }

    func evaluateOfflinePrompt(_ prompt: String, store: AppStore) -> OfflinePromptOutcome {
        let trimmed = prompt.trimmingCharacters(in: .whitespacesAndNewlines)
        let lower = trimmed.lowercased()

        // 1. Read-only version/release history OR status / follow-up inquiry NEVER mutates any task!
        if lower.contains("版本") || lower.contains("更新历史") || lower.contains("更新日志") || lower.contains("更新记录") || lower.contains("changelog") {
            let recent = AppVersionInfo.releaseHistory.prefix(5).map { note in
                let highlights = note.highlights.map { "  - \($0)" }.joined(separator: "\n")
                return "#### \(note.version)（\(note.date) · \(note.tag)）— \(note.title)\n\(highlights)"
            }.joined(separator: "\n\n")
            let reply = """
            ### 拾光 · Looma 当前版本与更新历史
            当前运行版本：**\(AppVersionInfo.displayVersion)**（Build `\(AppVersionInfo.buildNumber)`），共收录 **\(AppVersionInfo.releaseHistory.count)** 个版本更新记录。

            \(recent)
            """
            return OfflinePromptOutcome(replyMarkdown: reply, transactionId: nil, badge: nil)
        }

        if isOfflineReadOnlyQuery(trimmed) {
            let activeTasks = scopedTasks(in: store, includeArchived: false)
            let todayList = activeTasks.filter { $0.column != .done && $0.isDueOrOverdue }
                .sorted { ($0.followUpDate ?? .distantFuture) < ($1.followUpDate ?? .distantFuture) }
            let doneCount = activeTasks.filter { $0.column == .done }.count
            let pendingCount = activeTasks.count - doneCount

            let followUpSummary: String
            if todayList.isEmpty {
                followUpSummary = "- 今日暂无到期跟进任务"
            } else {
                followUpSummary = todayList.prefix(8).map { t in
                    let pName = store.project(for: t.projectId)?.name ?? "项目"
                    return "- **[\(pName)]** `\(t.title)`（\(store.settings.columnTitle(for: t.column))）"
                }.joined(separator: "\n")
            }

            let reply = """
            ### 本地离线状态概览（只读查询）
            当前共有 **\(pendingCount)** 项未完成任务，**\(doneCount)** 项已完成任务。

            **今日待跟进：**
            \(followUpSummary)

            > 如需自然语言深度问答或整理，请前往 **设置 → 云端 AI** 配置模型密钥。
            """
            return OfflinePromptOutcome(replyMarkdown: reply, transactionId: nil, badge: nil)
        }

        // 2. Explicit imperative mutation requires BOTH an explicit task title match AND explicit mutation intent
        let wantsComplete = lower.contains("标记完成") || lower.contains("设为完成") || lower.contains("已完成") || lower.hasPrefix("完成") || (lower.contains("把") && lower.contains("完成"))
        let wantsReschedule = lower.contains("改约") || lower.contains("推迟") || lower.contains("延期") || ((lower.contains("把") || lower.contains("将")) && (lower.contains("下周一") || lower.contains("明天") || lower.contains("周五") || lower.contains("天后")))

        if (wantsComplete || wantsReschedule), let targetTask = findMatchingTask(in: trimmed, store: store) {
            let projectName = store.project(for: targetTask.projectId)?.name ?? "项目"
            if wantsComplete {
                guard store.settings.hasTaskColumn(.done) else {
                    return OfflinePromptOutcome(replyMarkdown: "当前看板已删除完成列，无法将任务标记为完成。", transactionId: nil, badge: nil)
                }
                let tx = store.beginTransaction()
                store.moveTask(targetTask.id, to: .done, note: "离线指令完成：\(trimmed)", recordUndo: false)
                store.commitTransaction(tx)
                return OfflinePromptOutcome(
                    replyMarkdown: "已完成 **\(projectName)** 中的任务 `\(targetTask.title)`，后续跟进提醒已自动清除。",
                    transactionId: tx,
                    badge: nil
                )
            } else {
                let (parsedDate, label) = parseDateExpression(from: trimmed, settings: store.settings)
                let formatted = DateHelper.fullDateWithWeekday(parsedDate)
                let hour = store.settings.morningHour
                let tx = store.beginTransaction()
                store.setTaskFollowUp(targetTask.id, date: parsedDate, note: "改约跟进：\(trimmed)", fromAI: true, recordUndo: false)
                store.commitTransaction(tx)
                let badge = "\(label) → \(formatted) \(String(format: "%02d:00", hour))"
                return OfflinePromptOutcome(
                    replyMarkdown: "已为你更新 **\(projectName)** → `\(targetTask.title)` 的下次跟进日期，并同步写入统一时间线。",
                    transactionId: tx,
                    badge: badge
                )
            }
        }

        let names = mountedProjectIds.compactMap { store.project(for: $0)?.name }
        let mountedHint = names.isEmpty ? "" : "\n\n> 已识别你通过 `@` 挂载的项目：**\(names.joined(separator: "、"))**，接入云端模型后将自动附带全部任务与进展。"
        let reply = """
        ### 本地离线模式提示
        当前尚未配置云端 API Key（离线模式仅在明确包含完整任务名且发出「完成 / 改约」指令时执行本地修改，不会误改无关任务）。前往 **设置 → 云端 AI**：
        - 选择 **DeepSeek** 或任意第三方 OpenAI 兼容接口
        - 在模型输入框右侧点击 **「获取模型」**，再通过 **▾ 下拉箭头** 挑选模型
        - 如需让 AI 全权代管全库数据与设置配置，可在设置中手动开启 **「完整本地操作权限」**\(mountedHint)
        """
        return OfflinePromptOutcome(replyMarkdown: reply, transactionId: nil, badge: nil)
    }

    private func runOfflineStreamingFallback(prompt: String, store: AppStore) {
        let targetSessionId = activeSessionId
        let placeholder = AIMessage(role: .assistant, content: "", isStreaming: true, modelName: "本地离线引擎")
        let msgId = placeholder.id
        appendMessage(placeholder, in: store)
        let gen = liveStream.begin(messageId: msgId, statusStep: "本地离线解析指令中…")

        runningTask?.cancel()
        runningTask = Task { [weak self] in
            guard let self else { return }
            let outcome = await MainActor.run {
                self.evaluateOfflinePrompt(prompt, store: store)
            }

            let chars = Array(outcome.replyMarkdown)
            var cursor = 0
            while cursor < chars.count {
                try? await Task.sleep(nanoseconds: 18_000_000)
                guard !Task.isCancelled else { return }
                let end = min(chars.count, cursor + 8)
                let slice = String(chars[cursor..<end])
                cursor = end
                await MainActor.run {
                    self.liveStream.appendOfflineChunk(generation: gen, messageId: msgId, chunk: slice)
                }
            }

            await MainActor.run {
                _ = self.liveStream.finish()
                self.mutateTargetMessages(sessionId: targetSessionId, store: store, save: true) { msgs in
                    if let idx = msgs.firstIndex(where: { $0.id == msgId }) {
                        msgs[idx].content = outcome.replyMarkdown
                        msgs[idx].isStreaming = false
                        msgs[idx].transactionId = outcome.transactionId
                        msgs[idx].parsedDateBadge = outcome.badge
                    }
                }
                self.phase = .completed
                self.isRunningInBackground = false
                self.recalculateContextUsage(store: store)
            }
        }
    }

    func confirmPendingProposal(store: AppStore) {
        let selected = pendingProposal.filter(\.isSelected)
        guard !selected.isEmpty else {
            cancelProposal()
            return
        }
        if let item = selected.first(where: { if case .restoreBackup = $0.action { return true }; return false }),
           case .restoreBackup(let restore) = item.action {
            guard selected.count == 1 else {
                store.showToast(message: "请单独确认整库恢复。", accent: .warning)
                return
            }
            let message: String
            do { message = try restore.apply(in: store) }
            catch { message = "恢复未完成：" + error.localizedDescription }
            pendingProposal = []
            pendingProposalTitle = ""
            phase = .completed
            isRunningInBackground = false
            backgroundStatusText = ""
            appendMessage(AIMessage(role: .assistant, content: message), in: store)
            return
        }
        // A user may have unmounted a project or changed scope since the preview was built.
        let scope = allowedScopeSets(in: store)
        func canChangeTask(_ id: UUID) -> Bool {
            guard let task = store.task(for: id), !task.isDeleted else { return false }
            return scope.restrictProjects?.contains(task.projectId) != false
        }
        for item in selected {
            let allowed: Bool
            switch item.action {
            case .softDeleteProject(let pid), .createTasks(let pid, _):
                allowed = scope.restrictProjects?.contains(pid) != false
            case .softDeleteDocument(let did):
                allowed = scope.restrictDocuments?.contains(did) != false
            case .softDeleteTasks(let ids):
                allowed = ids.allSatisfy(canChangeTask)
            case .moveTaskColumn(let tid, _, _), .updateTaskFollowUp(let tid, _, _):
                allowed = canChangeTask(tid)
            case .emptyTrash, .permanentlyDeleteTrash:
                allowed = store.settings.aiReadScope == .fullLibraryIndex && store.settings.aiFullAccessEnabled
            case .addMCPServer:
                allowed = store.settings.aiFullAccessEnabled
            case .restoreBackup:
                allowed = false // Validated separately above.
            }
            guard allowed else {
                store.showToast(message: "当前权限或读取范围已变化，未执行操作。", accent: .warning)
                return
            }
            if case .moveTaskColumn(_, let column, _) = item.action, !store.settings.hasTaskColumn(column) {
                store.showToast(message: "目标列已从看板删除", detail: "请取消勾选此项后再确认", accent: .warning)
                return
            }
        }

        let txId = store.beginTransaction()
        let prevSuppress = store.suppressStoreToasts
        store.suppressStoreToasts = true
        for item in selected {
            switch item.action {
            case .softDeleteProject(let pid):
                store.softDeleteProject(pid, recordUndo: false)
            case .softDeleteDocument(let did):
                store.softDeleteDocument(did, recordUndo: false)
            case .softDeleteTasks(let tids):
                for tid in tids {
                    store.softDeleteTask(tid, recordUndo: false)
                }
            case .permanentlyDeleteTrash(let id, let kind, _):
                if let entry = store.trashEntries.first(where: { $0.id == id && $0.kind == kind }) {
                    store.permanentlyDeleteTrashEntry(entry)
                }
            case .emptyTrash:
                store.emptyTrash()
            case .updateTaskFollowUp(let tid, let date, let note):
                store.setTaskFollowUp(tid, date: date, note: note, fromAI: true, recordUndo: false)
            case .moveTaskColumn(let tid, let col, let note):
                store.moveTask(tid, to: col, note: note, recordUndo: false)
            case .createTasks(let pid, let titles):
                for title in titles {
                    _ = store.addTask(projectId: pid, title: title)
                }
            case .restoreBackup: break // Handled separately with its own pre-restore safety snapshot.
            case .addMCPServer(let cfg):
                store.settings.mcpServers.append(cfg)
                store.saveToDisk(immediate: true)
            }
        }
        store.suppressStoreToasts = prevSuppress
        store.commitTransaction(txId)
        store.markDirtyAndSave()

        pendingProposal = []
        pendingProposalTitle = ""
        phase = .completed
        isRunningInBackground = false
        backgroundStatusText = ""
        appendMessage(AIMessage(
            role: .assistant,
            content: "已确认执行 **\(selected.count)** 项变更，删除条目已按规则安全处理。",
            transactionId: txId
        ), in: store)
        presentAIActionCompletionNotice(
            title: "已执行 \(selected.count) 项确认变更",
            detail: "支持一键原子撤销或从最近删除找回",
            transactionId: txId,
            store: store
        )
    }

    /// Single-channel completion notice router: guarantees AI write operations show AT MOST ONE
    /// completion notice — floating dock banner when the AI dock is visible, or main-window toast
    /// only when the dock is closed/backgrounded.
    func presentAIActionCompletionNotice(
        title: String,
        detail: String,
        transactionId: UUID?,
        store: AppStore
    ) {
        let isDockVisible = isDockPresented && panelMode != .collapsed
        if isDockVisible {
            store.dismissToast()
            let suffix = transactionId != nil ? "（支持一键撤销）" : ""
            showDockNotice("\(title)\(suffix)", canUndo: transactionId != nil) { s in
                if let transactionId {
                    s.rollbackTransaction(transactionId)
                }
            }
        } else {
            dismissDockNotice()
            store.showToast(message: title, detail: detail, accent: .ai, canUndo: transactionId != nil)
        }
    }

    // MARK: - Real Agent Context Compaction Engine (/compact & Auto-Threshold)

    /// Compacts older conversation turns into persistent 5-section structured memory (`compactedMemorySummary`)
    /// while keeping the most recent turns verbatim and inserting an expandable `.systemSummary` divider card.
    @discardableResult
    func compactCurrentContext(
        store: AppStore,
        isAutomatic: Bool,
        focusNote: String? = nil
    ) async -> Bool {
        guard !isCompactingContext else { return false }
        let targetSessionId = activeSessionId
        let msgs = activeMessages(in: store)
        let lastDividerIdx = msgs.lastIndex(where: { $0.isContextDivider })
        let sliceStart = lastDividerIdx.map { min(msgs.count, $0 + 1) } ?? 0
        let activeSlice = Array(msgs[sliceStart...]).filter { !$0.isStreaming && $0.role != .systemSummary }

        guard activeSlice.count >= 2 else {
            if !isAutomatic {
                showDockNotice("当前对话内容较少，暂无需压缩上下文", canUndo: false)
            }
            return false
        }

        // Preserve recent turns verbatim so immediate context & phrasing stay 100% intact.
        let keepRecent: Int
        if activeSlice.count >= 8 {
            keepRecent = 4
        } else if activeSlice.count >= 5 {
            keepRecent = 2
        } else {
            keepRecent = isAutomatic ? 2 : 1
        }
        let compactCount = activeSlice.count - keepRecent
        guard compactCount >= 1 else {
            if !isAutomatic {
                showDockNotice("当前对话轮次较少，暂无需压缩", canUndo: false)
            }
            return false
        }

        let olderMessages = Array(activeSlice.prefix(compactCount))
        let keptMessages = Array(activeSlice.suffix(keepRecent))
        let existingSummary = activeCompactedMemory(in: store)
        recalculateContextUsage(store: store)
        let beforeTokens = contextBreakdown.totalTokens

        isCompactingContext = true
        compactingStatusText = isAutomatic
            ? "上下文已达 \(contextBreakdown.usagePercent)%，正在自动提炼早期对话记忆…"
            : "正在压缩 \(olderMessages.count) 条早期对话（保留最近 \(keptMessages.count) 条原文）…"
        defer {
            isCompactingContext = false
            compactingStatusText = ""
        }

        let settings = store.settings
        let apiKey = apiKeyForStore(store).trimmingCharacters(in: .whitespacesAndNewlines)
        let canCallCloud = !apiKey.isEmpty || !settings.aiProvider.requiresAPIKey

        var newSummary = ""
        var usedCloudModel = false

        if canCallCloud {
            var transcriptLines: [String] = []
            for m in olderMessages {
                let roleTag = m.role == .user ? "用户" : "AI"
                var body = String(m.content.prefix(1600))
                if let app = m.persistedContextAppendix?.trimmingCharacters(in: .whitespacesAndNewlines), !app.isEmpty {
                    body += "\n[附带资料：\(String(app.prefix(600)))]"
                }
                if !m.executedActionsSummary.isEmpty {
                    body += "\n[已执行本地动作：\(m.executedActionsSummary.joined(separator: "；"))]"
                }
                transcriptLines.append("[\(roleTag)]: \(body)")
            }
            let focusTrimmed = (focusNote ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let focusInstruction = focusTrimmed.isEmpty
                ? ""
                : "\n\n【用户特别要求重点保留的方向】：\n\(focusTrimmed)"

            let compactSysPrompt = """
            你是「拾光 · Looma」的上下文记忆压缩引擎。
            请将「已有压缩记忆（如有）」与「待归档的早期对话记录」合并提炼为一份精炼、准确、零幻觉的中文结构化长期记忆（控制在 400–900 字内），以便后续轮次无缝接续。
            请严格使用以下 5 个 Markdown 小节（若某项为空可简写「无」）：
            1. **当前目标与背景**
            2. **已确认事实与关键决策**（保留准确的项目名、文档名、任务名、日期、数字与路径）
            3. **已执行的本地操作与结果**
            4. **用户偏好与约束条件**
            5. **待续事项与未完成问题**

            注意：只输出结构化摘要本身，切勿输出寒暄、`<think>` 标签或 `looma-action` JSON 块。
            """

            let userPayload = """
            \(existingSummary.isEmpty ? "" : "【已有早期压缩记忆】\n\(existingSummary)\n\n")【新增待归档对话（共 \(olderMessages.count) 条）】
            \(transcriptLines.joined(separator: "\n\n"))\(focusInstruction)
            """

            var compactSettings = settings
            compactSettings.aiStreamEnabled = false
            compactSettings.aiThinkingEffort = .off
            compactSettings.aiTemperature = 0.2
            compactSettings.aiMaxTokens = min(2048, max(1024, settings.aiMaxTokens))

            if let res = try? await Self.streamLLMAPI(
                settings: compactSettings,
                apiKey: apiKey,
                systemPrompt: compactSysPrompt,
                history: [APIHistoryTurn(role: "user", text: userPayload)],
                onSanitizedSnapshot: { _ in }
            ) {
                let sanitized = AIReplySanitizer.splitReasoningAndContent(
                    rawContent: res.content,
                    existingReasoning: res.reasoning,
                    isStreaming: false
                ).content.trimmingCharacters(in: .whitespacesAndNewlines)
                if sanitized.count >= 24 {
                    newSummary = sanitized
                    usedCloudModel = true
                }
            }
        }

        if newSummary.isEmpty {
            newSummary = Self.buildLocalStructuredSummary(
                existingSummary: existingSummary,
                olderMessages: olderMessages,
                focusNote: focusNote
            )
        }

        setActiveCompactedMemory(newSummary, sessionId: targetSessionId, store: store)

        let keptIds = Set(keptMessages.map(\.id))
        let triggerLabel = isAutomatic ? "自动压缩" : "手动 /compact"
        let engineLabel = usedCloudModel ? settings.aiModelName : "本地结构化提炼"
        let beforeText = ContextBudgetParser.formatCompact(beforeTokens)

        let dividerPlaceholder = AIMessage(
            role: .systemSummary,
            content: "\(triggerLabel)完成 · 已归档 \(olderMessages.count) 条早期对话",
            reasoningContent: newSummary,
            isContextDivider: true
        )
        let dividerId = dividerPlaceholder.id

        mutateTargetMessages(sessionId: targetSessionId, store: store, save: true) { allMsgs in
            if let firstKeptIdx = allMsgs.firstIndex(where: { keptIds.contains($0.id) }) {
                allMsgs.insert(dividerPlaceholder, at: firstKeptIdx)
            } else {
                allMsgs.append(dividerPlaceholder)
            }
        }

        recalculateContextUsage(store: store)
        let afterText = ContextBudgetParser.formatCompact(contextBreakdown.totalTokens)
        let focusTrimmed = (focusNote ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let focusTag = focusTrimmed.isEmpty ? "" : " · 聚焦：\(focusTrimmed.prefix(14))"
        let cardHeadline = "\(triggerLabel)完成 · 归档 \(olderMessages.count) 条，保留最近 \(keptMessages.count) 条原文（\(beforeText) → \(afterText) · \(engineLabel)\(focusTag)）"

        mutateTargetMessages(sessionId: targetSessionId, store: store, save: true) { allMsgs in
            if let idx = allMsgs.firstIndex(where: { $0.id == dividerId }) {
                allMsgs[idx].content = cardHeadline
            }
        }
        recalculateContextUsage(store: store)

        if !isAutomatic {
            showDockNotice("上下文已压缩（\(beforeText) → \(afterText)）", canUndo: false)
        }
        return true
    }

    /// Deterministic local structured memory distiller used when offline or when cloud summarization is unavailable.
    nonisolated static func buildLocalStructuredSummary(
        existingSummary: String,
        olderMessages: [AIMessage],
        focusNote: String? = nil
    ) -> String {
        var userGoals: [String] = []
        var keyDecisions: [String] = []
        var executedActions: [String] = []
        var attachedReferences: [String] = []

        for m in olderMessages {
            let trimmed = m.content.trimmingCharacters(in: .whitespacesAndNewlines)
            if m.role == .user, !trimmed.isEmpty {
                let compactLine = trimmed.replacingOccurrences(of: "\n", with: " ")
                userGoals.append("- " + String(compactLine.prefix(140)))
                if let app = m.persistedContextAppendix?.trimmingCharacters(in: .whitespacesAndNewlines), !app.isEmpty {
                    let firstLine = app.components(separatedBy: .newlines).first ?? ""
                    if !firstLine.isEmpty {
                        attachedReferences.append("- " + String(firstLine.prefix(120)))
                    }
                }
            } else if m.role == .assistant {
                if !trimmed.isEmpty {
                    let compactLine = trimmed.replacingOccurrences(of: "\n", with: " ")
                    keyDecisions.append("- " + String(compactLine.prefix(160)))
                }
                for act in m.executedActionsSummary where !act.isEmpty {
                    executedActions.append("- " + act)
                }
            }
        }

        var sections: [String] = []
        if !existingSummary.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            sections.append("#### 承接更早压缩记忆\n\(String(existingSummary.prefix(900)))")
        }
        if let f = focusNote?.trimmingCharacters(in: .whitespacesAndNewlines), !f.isEmpty {
            sections.append("#### 特别聚焦重点\n- \(f)")
        }
        let preservedGoals: [String] = {
            guard userGoals.count > 6 else { return userGoals }
            return [userGoals[0]] + Array(userGoals.suffix(5))
        }()
        let preservedDecisions: [String] = {
            guard keyDecisions.count > 6 else { return keyDecisions }
            return [keyDecisions[0]] + Array(keyDecisions.suffix(5))
        }()
        sections.append("1. **当前目标与背景**\n" + (preservedGoals.isEmpty ? "- 无" : preservedGoals.joined(separator: "\n")))
        sections.append("2. **已确认事实与关键决策**\n" + (preservedDecisions.isEmpty ? "- 无" : preservedDecisions.joined(separator: "\n")))
        sections.append("3. **已执行的本地操作与结果**\n" + (executedActions.isEmpty ? "- 暂无写操作" : executedActions.suffix(8).joined(separator: "\n")))
        if !attachedReferences.isEmpty {
            sections.append("4. **历史附带资料与文件摘要**\n" + attachedReferences.suffix(5).joined(separator: "\n"))
        } else {
            sections.append("4. **用户偏好与约束条件**\n- 延续本会话前文既定约束与术语口径")
        }
        let lastUserLine = userGoals.last ?? "- 继续跟进用户最新提问"
        sections.append("5. **待续事项与未完成问题**\n\(lastUserLine)")

        return sections.joined(separator: "\n\n")
    }

    private func applyTwoLayerCompressionIfNeeded(store: AppStore) {
        recalculateContextUsage(store: store)
        guard store.settings.autoContextCompression, contextBreakdown.shouldAutoCompact else { return }
        Task { @MainActor [weak self] in
            await self?.compactCurrentContext(store: store, isAutomatic: true, focusNote: nil)
        }
    }

    /// Strict task title matching: NEVER blindly falls back to an unrelated follow-up task!
    func findMatchingTask(in prompt: String, store: AppStore) -> TaskCard? {
        let query = prompt.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return nil }
        let activeTasks = scopedTasks(in: store)

        // 1. Exact title match
        if let exact = activeTasks.first(where: { $0.title.caseInsensitiveCompare(query) == .orderedSame }) {
            return exact
        }
        // 2. Prompt explicitly contains the full task title (prefer longest matching title)
        let containedMatches = activeTasks
            .filter { !$0.title.isEmpty && query.localizedCaseInsensitiveContains($0.title) }
            .sorted { $0.title.count > $1.title.count }
        if let best = containedMatches.first {
            return best
        }
        // 3. Task title contains the keyword (only when query is a concise keyword like an AI action `task_title`)
        if query.count >= 2 && query.count <= 24 {
            if let sub = activeTasks.first(where: { $0.title.localizedCaseInsensitiveContains(query) }) {
                return sub
            }
        }
        return nil
    }

    private func parseDateExpression(from text: String, settings: AppSettings) -> (Date, String) {
        let hour = text.contains("下午") ? settings.afternoonHour : settings.morningHour
        if text.contains("下周一") {
            return (DateHelper.nextMonday(hour: hour), "下周一")
        } else if text.contains("周五") {
            return (DateHelper.nextFriday(hour: hour), "周五")
        } else if text.contains("明天") {
            return (DateHelper.daysFromNow(1, hour: hour), "明天")
        } else if text.contains("3天") || text.contains("三天") {
            return (DateHelper.daysFromNow(3, hour: hour), "3 天后")
        } else {
            return (DateHelper.nextMonday(hour: hour), "下周一")
        }
    }

    /// Cleans common LLM JSON formatting glitches when saving Markdown documents:
    /// 1. Unescapes single-line double-escaped `\n` payloads (zero real newlines, contains literal `\n`).
    /// 2. Unwraps a single outer ```` ```markdown ... ``` ```` fence wrapping the entire document body.
    nonisolated static func normalizeAIMarkdownPayload(_ raw: String) -> String {
        var text = raw
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")

        if !text.contains("\n"), text.contains("\\n") {
            let occurrences = text.components(separatedBy: "\\n").count - 1
            if occurrences >= 2 || text.contains("\\n#") || text.contains("\\n|") || text.contains("\\n-") {
                text = text
                    .replacingOccurrences(of: "\\n", with: "\n")
                    .replacingOccurrences(of: "\\t", with: "\t")
            }
        }

        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let lines = trimmed.components(separatedBy: "\n")
        if lines.count >= 3 {
            let first = lines[0].trimmingCharacters(in: .whitespaces).lowercased()
            let last = lines[lines.count - 1].trimmingCharacters(in: .whitespaces)
            let isMdFence = (first == "```markdown" || first == "```md") && last == "```"
            let isTildeMdFence = (first == "~~~markdown" || first == "~~~md") && last == "~~~"
            if isMdFence || isTildeMdFence {
                let closingMarker = isMdFence ? "```" : "~~~"
                let middleHasClosing = lines[1..<(lines.count - 1)].contains {
                    $0.trimmingCharacters(in: .whitespaces) == closingMarker
                }
                if !middleHasClosing {
                    return lines[1..<(lines.count - 1)].joined(separator: "\n")
                }
            }
        }

        return text
    }
}

// MARK: - Bulletproof AI Stream & Reply Sanitizer (Zero Leaked Tags, Tokens, or Action JSON)

enum AIReplySanitizer {
    struct LiveSanitizedResult: Equatable {
        let visibleContent: String
        let reasoning: String
        let isStreamingAction: Bool
    }

    static let knownActionTypes: Set<String> = [
        "query_app_data",
        "add_idea", "update_idea", "convert_idea_to_project", "soft_delete_idea",
        "create_project", "update_project", "pin_project", "archive_project", "soft_delete_project", "manage_project_category",
        "add_task", "update_task", "move_task", "append_task_note", "reschedule_task", "clear_task_followup", "complete_task", "soft_delete_task",
        "create_document", "update_document", "link_document", "unlink_document", "soft_delete_document",
        "restore_trash", "restore_all_trash", "permanently_delete_trash", "empty_trash",
        "run_extension", "toggle_extension",
        "call_mcp_tool", "toggle_mcp_server", "sync_mcp_server", "add_mcp_server", "delete_mcp_server",
        "manage_ai_session", "compact_context", "manage_pins", "trigger_app_action",
        "update_settings", "manage_kanban_columns", "import_markdown", "export_markdown", "manage_backup", "trigger_backup", "clean_backup_blobs", "navigate_to",
        "web_search", "fetch_webpage"
    ]

    private static let reasoningTagPairs: [(open: String, close: String)] = [
        ("<think>", "</think>"),
        ("<thinking>", "</thinking>"),
        ("<thought>", "</thought>"),
        ("<reasoning>", "</reasoning>")
    ]

    private static let specialControlTokens: [String] = [
        "<|im_end|>", "<|im_start|>", "<|endoftext|>", "<|eot_id|>",
        "<|start_header_id|>", "<|end_header_id|>",
        "<｜end▁of▁sentence｜>", "<｜begin▁of▁sentence｜>",
        "<|assistant|>", "<|user|>", "<|system|>",
        "<|return|>", "<|call|>", "<|end|>"
    ]

    /// Removes leaked LLM control tokens, NUL/control bytes, and stray `[DONE]` suffixes.
    static func stripControlTokens(_ input: String) -> String {
        guard !input.isEmpty else { return "" }
        var text = input
        if text.contains("\r") {
            text = text.replacingOccurrences(of: "\r\n", with: "\n")
                .replacingOccurrences(of: "\r", with: "\n")
        }

        if text.contains("<|") || text.contains("<｜") {
            for token in specialControlTokens {
                if text.contains(token) {
                    text = text.replacingOccurrences(of: token, with: "")
                }
            }
            // Remove any remaining <|...|> special delimiter sequences (e.g. <|channel|>final<|message|>)
            if text.contains("<|") {
                text = text.replacingOccurrences(
                    of: #"<\|[^|>\n]{1,40}\|>"#,
                    with: "",
                    options: .regularExpression
                )
            }
        }

        // Fast-path: skip rebuilding UnicodeScalarView unless stray control bytes or BOM actually exist!
        let hasStrayControl = text.unicodeScalars.contains { scalar in
            let v = scalar.value
            return (v < 0x20 && v != 0x09 && v != 0x0A) || v == 0x7F || v == 0xFEFF
        }
        if hasStrayControl {
            var cleanedScalars = String.UnicodeScalarView()
            cleanedScalars.reserveCapacity(text.unicodeScalars.count)
            for scalar in text.unicodeScalars {
                let v = scalar.value
                if v == 0x09 || v == 0x0A {
                    cleanedScalars.append(scalar)
                } else if v < 0x20 || v == 0x7F || v == 0xFEFF {
                    continue
                } else {
                    cleanedScalars.append(scalar)
                }
            }
            text = String(cleanedScalars)
        }

        if text.hasSuffix("[DONE]") {
            text = String(text.dropLast(6))
        }
        return text
    }

    /// Separates inline `<think>`, `<thinking>`, `<thought>`, `<reasoning>`, and GPT-OSS
    /// `<|channel|>analysis<|message|>...<|channel|>final<|message|>` blocks into `reasoning` vs visible `content`.
    /// Self-heals when a relay omits the opening `<think>` tag and only emits `</think>` mid-stream!
    static func splitReasoningAndContent(
        rawContent: String,
        existingReasoning: String,
        isStreaming: Bool
    ) -> (content: String, reasoning: String) {
        var reasoningParts: [String] = []
        let cleanExistingReasoning = stripControlTokens(existingReasoning).trimmingCharacters(in: .whitespacesAndNewlines)
        if !cleanExistingReasoning.isEmpty {
            reasoningParts.append(cleanExistingReasoning)
        }

        var working = rawContent
        if working.contains("\r") {
            working = working.replacingOccurrences(of: "\r\n", with: "\n")
                .replacingOccurrences(of: "\r", with: "\n")
        }

        // Ultra-fast path: 99% of normal replies contain no `<` tags at all!
        if !working.contains("<") {
            let cleanContent = collapseExcessBlankLines(stripControlTokens(working))
            let mergedReasoning = reasoningParts.joined(separator: "\n\n")
            return (cleanContent, mergedReasoning)
        }

        // 1. Handle GPT-OSS channel format: <|channel|>analysis<|message|>...<|end|><|start|>assistant<|channel|>final<|message|>...
        if working.contains("<|channel|>analysis<|message|>") {
            if let finalMarker = working.range(of: "<|channel|>final<|message|>") {
                var before = String(working[..<finalMarker.lowerBound])
                    .replacingOccurrences(of: "<|channel|>analysis<|message|>", with: "")
                if let endMarker = before.range(of: "<|end|>") {
                    before = String(before[..<endMarker.lowerBound])
                }
                let cleanedAnalysis = stripControlTokens(before).trimmingCharacters(in: .whitespacesAndNewlines)
                if !cleanedAnalysis.isEmpty {
                    reasoningParts.append(cleanedAnalysis)
                }
                working = String(working[finalMarker.upperBound...])
            } else {
                // Still streaming inside analysis channel
                var analysis = working.replacingOccurrences(of: "<|channel|>analysis<|message|>", with: "")
                if let endMarker = analysis.range(of: "<|end|>") {
                    analysis = String(analysis[..<endMarker.lowerBound])
                }
                let cleanedAnalysis = stripControlTokens(analysis).trimmingCharacters(in: .whitespacesAndNewlines)
                if !cleanedAnalysis.isEmpty {
                    reasoningParts.append(cleanedAnalysis)
                }
                working = ""
            }
        }

        // 2. Scan XML-style reasoning tags case-insensitively (including unmatched closing </think>)
        //    STRICTLY skipping code fences (``` / ~~~), inline backtick spans (`...`), and mid-line prose mentions
        //    so discussing `<think>` / `</think>` / `<thinking>` in normal text or release notes NEVER cuts off replies!
        let protectedRanges = computeCodeProtectedRanges(in: working)

        func isProtected(_ range: Range<String.Index>) -> Bool {
            protectedRanges.contains { $0.overlaps(range) }
        }

        func isAtLineStart(_ range: Range<String.Index>) -> Bool {
            var p = range.lowerBound
            while p > working.startIndex {
                p = working.index(before: p)
                let ch = working[p]
                if ch == "\n" { return true }
                if ch != " " && ch != "\t" { return false }
            }
            return true
        }

        func isAtLineEnd(_ range: Range<String.Index>) -> Bool {
            var p = range.upperBound
            while p < working.endIndex {
                let ch = working[p]
                if ch == "\n" { return true }
                if ch != " " && ch != "\t" { return false }
                p = working.index(after: p)
            }
            return true
        }

        func currentLinePrefixBefore(_ index: String.Index) -> Substring {
            var p = index
            while p > working.startIndex {
                let prev = working.index(before: p)
                if working[prev] == "\n" { break }
                p = prev
            }
            return working[p..<index]
        }

        func findNextCandidateTag(
            _ tag: String,
            from start: String.Index,
            validator: (Range<String.Index>) -> Bool
        ) -> Range<String.Index>? {
            var searchStart = start
            while searchStart < working.endIndex,
                  let r = working.range(of: tag, options: .caseInsensitive, range: searchStart..<working.endIndex) {
                if !isProtected(r) && validator(r) {
                    return r
                }
                searchStart = r.upperBound
            }
            return nil
        }

        var outContent = ""
        var inReasoningTag: (open: String, close: String)? = nil
        var currentReasoningBuf = ""
        var cursor = working.startIndex
        var usedImplicitUnmatchedClose = false

        while cursor < working.endIndex {
            let slice = working[cursor...]

            if let activePair = inReasoningTag {
                if let closeRange = slice.range(of: activePair.close, options: .caseInsensitive) {
                    currentReasoningBuf += working[cursor..<closeRange.lowerBound]
                    let trimmedR = stripControlTokens(currentReasoningBuf).trimmingCharacters(in: .whitespacesAndNewlines)
                    if !trimmedR.isEmpty {
                        reasoningParts.append(trimmedR)
                    }
                    currentReasoningBuf = ""
                    inReasoningTag = nil
                    cursor = closeRange.upperBound
                } else {
                    // Still inside an unclosed think block
                    var remainder = String(slice)
                    if isStreaming {
                        remainder = trimPartialTrailingTag(remainder, candidates: [activePair.close])
                    }
                    currentReasoningBuf += remainder
                    let trimmedR = stripControlTokens(currentReasoningBuf).trimmingCharacters(in: .whitespacesAndNewlines)
                    if !trimmedR.isEmpty {
                        reasoningParts.append(trimmedR)
                    }
                    currentReasoningBuf = ""
                    cursor = working.endIndex
                }
            } else {
                // Find the earliest valid opening OR valid unmatched closing reasoning tag
                var earliestOpen: (pair: (open: String, close: String), range: Range<String.Index>)? = nil
                var earliestClose: (pair: (open: String, close: String), range: Range<String.Index>)? = nil

                for pair in reasoningTagPairs {
                    if let r = findNextCandidateTag(pair.open, from: cursor, validator: { candidate in
                        // Real model reasoning blocks start at index 0 or on their own line start (never mid-prose!)
                        isAtLineStart(candidate)
                    }) {
                        if earliestOpen == nil || r.lowerBound < earliestOpen!.range.lowerBound {
                            earliestOpen = (pair, r)
                        }
                    }

                    if !usedImplicitUnmatchedClose,
                       let r = findNextCandidateTag(pair.close, from: cursor, validator: { candidate in
                           // Valid unmatched closing </think> (missing opening tag) MUST end its line
                           // (never mid-sentence like `</think> / <thinking> 推理内容`), AND either sit on its own line
                           // OR conclude a plain reasoning line (not a Markdown heading/table/bullet prose line).
                           guard isAtLineEnd(candidate) else { return false }
                           if isAtLineStart(candidate) { return true }
                           let linePrefix = currentLinePrefixBefore(candidate.lowerBound).trimmingCharacters(in: .whitespaces)
                           let proseLineStarts = ["#", "-", "*", "+", ">", "|"]
                           if proseLineStarts.contains(where: { linePrefix.hasPrefix($0) }) { return false }
                           return true
                       }) {
                        if earliestClose == nil || r.lowerBound < earliestClose!.range.lowerBound {
                            earliestClose = (pair, r)
                        }
                    }
                }

                // Case A: Unmatched closing tag arrives before any opening tag (e.g. DeepSeek-R1/QwQ relay dropped `<think>`)
                if let closeHit = earliestClose,
                   earliestOpen == nil || closeHit.range.lowerBound < earliestOpen!.range.lowerBound {
                    usedImplicitUnmatchedClose = true
                    let implicitReasoning = outContent + working[cursor..<closeHit.range.lowerBound]
                    outContent = ""
                    let trimmedR = stripControlTokens(implicitReasoning).trimmingCharacters(in: .whitespacesAndNewlines)
                    if !trimmedR.isEmpty {
                        reasoningParts.append(trimmedR)
                    }
                    cursor = closeHit.range.upperBound
                    continue
                }

                // Case B: Opening reasoning tag found
                if let openHit = earliestOpen {
                    outContent += working[cursor..<openHit.range.lowerBound]
                    inReasoningTag = openHit.pair
                    cursor = openHit.range.upperBound
                    continue
                }

                // Case C: No more tags in remainder
                var remainder = String(slice)
                if isStreaming {
                    let allCandidates = reasoningTagPairs.flatMap { [$0.open, $0.close] } + ["<|channel|>"]
                    remainder = trimPartialTrailingTag(remainder, candidates: allCandidates)
                }
                outContent += remainder
                cursor = working.endIndex
            }
        }

        let cleanContent = collapseExcessBlankLines(stripControlTokens(outContent))
        let mergedReasoning = reasoningParts.joined(separator: "\n\n")
        return (cleanContent, mergedReasoning)
    }

    /// Computes ranges inside fenced code blocks (``` / ~~~) and inline backtick spans (`...`)
    /// so literal XML-like tags inside code examples are NEVER mistaken for model reasoning blocks.
    private static func computeCodeProtectedRanges(in text: String) -> [Range<String.Index>] {
        var ranges: [Range<String.Index>] = []
        var idx = text.startIndex
        let end = text.endIndex

        while idx < end {
            // Check fenced code block at line start
            let atLineStart = (idx == text.startIndex) || (text[text.index(before: idx)] == "\n")
            if atLineStart {
                var p = idx
                while p < end && (text[p] == " " || text[p] == "\t") {
                    p = text.index(after: p)
                }
                if p < end && (text[p] == "`" || text[p] == "~") {
                    let marker = text[p]
                    var count = 0
                    var q = p
                    while q < end && text[q] == marker {
                        count += 1
                        q = text.index(after: q)
                    }
                    if count >= 3 {
                        // Advance to end of opening fence line
                        var lineEnd = q
                        while lineEnd < end && text[lineEnd] != "\n" {
                            lineEnd = text.index(after: lineEnd)
                        }
                        var scan = lineEnd < end ? text.index(after: lineEnd) : end
                        var closeEnd = end
                        while scan < end {
                            var s = scan
                            while s < end && (text[s] == " " || text[s] == "\t") {
                                s = text.index(after: s)
                            }
                            var c = 0
                            var k = s
                            while k < end && text[k] == marker {
                                c += 1
                                k = text.index(after: k)
                            }
                            var rest = k
                            var allSpace = true
                            while rest < end && text[rest] != "\n" {
                                if text[rest] != " " && text[rest] != "\t" { allSpace = false }
                                rest = text.index(after: rest)
                            }
                            if c >= count && allSpace {
                                closeEnd = rest < end ? text.index(after: rest) : end
                                break
                            }
                            scan = rest < end ? text.index(after: rest) : end
                        }
                        ranges.append(p..<closeEnd)
                        idx = closeEnd
                        continue
                    }
                }
            }

            // Check inline backtick span (`...` or ``...``) on same line
            if text[idx] == "`" {
                var tickCount = 0
                var q = idx
                while q < end && text[q] == "`" {
                    tickCount += 1
                    q = text.index(after: q)
                }
                let closingTicks = String(repeating: "`", count: tickCount)
                let lineLimit = text[q..<end].firstIndex(of: "\n") ?? end
                if let closeRange = text.range(of: closingTicks, range: q..<lineLimit) {
                    ranges.append(idx..<closeRange.upperBound)
                    idx = closeRange.upperBound
                    continue
                }
                idx = q
                continue
            }

            idx = text.index(after: idx)
        }
        return ranges
    }

    struct ActionExtractionResult {
        let prose: String
        let actions: [[String: Any]]
        let malformedBlockCount: Int
        let forgedReceiptDetected: Bool
        let wasActionFenceUnclosed: Bool
    }

    /// Strips hand-written / forged `[本轮已执行本地操作：...]` or `[已执行本地动作：...]` receipt lines
    /// that an LLM may hallucinate from conversation history instead of emitting a real `looma-action` block.
    static func stripForgedActionReceipts(from text: String) -> (text: String, detected: Bool) {
        guard text.contains("[") else { return (text, false) }
        let pattern = #"\[(?:本轮已执行本地操作|已执行本地动作|系统已执行本地操作|本轮执行结果)[：:][^\n\]]*\]"#
        guard let regex = try? NSRegularExpression(pattern: pattern, options: []) else {
            return (text, false)
        }
        let ns = text as NSString
        let matches = regex.matches(in: text, range: NSRange(location: 0, length: ns.length))
        guard !matches.isEmpty else { return (text, false) }
        let cleaned = regex.stringByReplacingMatches(in: text, range: NSRange(location: 0, length: ns.length), withTemplate: "")
        return (collapseExcessBlankLines(cleaned).trimmingCharacters(in: .whitespacesAndNewlines), true)
    }

    /// Extracts all Looma action JSON payloads and returns clean user-facing Markdown prose.
    /// Supports ```looma-action, ~~~looma-action, case/space variations, mislabeled ```json containing
    /// known Looma action types, DeepSeek DSML / `<tool_call>` XML, and trailing unfenced action JSON blocks.
    static func extractActionBlocks(from text: String) -> (String, [[String: Any]]) {
        let detail = extractActionBlocksDetailed(from: text)
        return (detail.prose, detail.actions)
    }

    /// Detailed action extraction reporting malformed/truncated blocks and forged receipts so `AIEngine`
    /// can automatically self-heal instead of silently finishing with zero actions executed.
    static func extractActionBlocksDetailed(from text: String) -> ActionExtractionResult {
        var actions: [[String: Any]] = []
        var malformedBlockCount = 0
        var wasActionFenceUnclosed = false
        let lines = text.components(separatedBy: "\n")
        var keptLines: [String] = []
        var idx = 0

        while idx < lines.count {
            let line = lines[idx]
            let trimmed = line.trimmingCharacters(in: .whitespaces)

            if let fence = parseFenceOpening(trimmed) {
                let langLower = fence.language.lowercased()
                let isExplicitAction = (langLower == "looma-action" || langLower == "looma_action" || langLower == "looma-actions")
                let isCandidateJSON = (langLower == "json" || langLower.isEmpty)

                if isExplicitAction || isCandidateJSON {
                    var bodyLines: [String] = []
                    var endIdx = idx + 1
                    var foundClose = false
                    while endIdx < lines.count {
                        let candidateTrim = lines[endIdx].trimmingCharacters(in: .whitespaces)
                        if isFenceClosing(candidateTrim, marker: fence.marker) {
                            foundClose = true
                            endIdx += 1
                            break
                        }
                        bodyLines.append(lines[endIdx])
                        endIdx += 1
                    }

                    let bodyText = bodyLines.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)

                    if isExplicitAction {
                        if !foundClose { wasActionFenceUnclosed = true }
                        if let parsed = parseActionJSON(bodyText, requireKnownType: false) {
                            actions.append(contentsOf: parsed)
                        } else if !bodyText.isEmpty {
                            malformedBlockCount += 1
                        }
                        idx = endIdx
                        continue
                    } else if foundClose, let parsed = parseActionJSON(bodyText, requireKnownType: true) {
                        // Mislabeled ```json or ``` block that actually contains Looma actions!
                        actions.append(contentsOf: parsed)
                        idx = endIdx
                        continue
                    } else if !foundClose && looksLikeLoomaActionJSONPrefix(bodyText) {
                        // Unclosed truncated action block at end of reply
                        wasActionFenceUnclosed = true
                        if let parsed = parseActionJSON(bodyText, requireKnownType: true) {
                            actions.append(contentsOf: parsed)
                        } else {
                            malformedBlockCount += 1
                        }
                        idx = endIdx
                        continue
                    }
                }
            }

            keptLines.append(line)
            idx += 1
        }

        var remaining = keptLines.joined(separator: "\n")
        let countBeforeXML = actions.count
        let hadXMLToolTag = remaining.range(of: "DSML", options: .caseInsensitive) != nil
            || remaining.range(of: "<tool_call", options: .caseInsensitive) != nil
            || remaining.range(of: "<function_call", options: .caseInsensitive) != nil
        remaining = stripAndExtractXMLToolCalls(from: remaining, extractedActions: &actions)
        if hadXMLToolTag && actions.count == countBeforeXML {
            malformedBlockCount += 1
        }
        remaining = stripTrailingBareActionJSON(from: remaining, extractedActions: &actions)
        let receiptCleanup = stripForgedActionReceipts(from: remaining)
        remaining = collapseExcessBlankLines(receiptCleanup.text).trimmingCharacters(in: .whitespacesAndNewlines)
        return ActionExtractionResult(
            prose: remaining,
            actions: actions,
            malformedBlockCount: malformedBlockCount,
            forgedReceiptDetected: receiptCleanup.detected,
            wasActionFenceUnclosed: wasActionFenceUnclosed
        )
    }

    /// Produces clean real-time Markdown prose + separated reasoning for UI rendering.
    /// During streaming, masks partial trailing action fences / bare action JSON so raw JSON never flickers!
    static func sanitizeForLiveDisplay(
        rawContent: String,
        existingReasoning: String,
        isStreaming: Bool
    ) -> LiveSanitizedResult {
        let split = splitReasoningAndContent(
            rawContent: rawContent,
            existingReasoning: existingReasoning,
            isStreaming: isStreaming
        )

        guard isStreaming else {
            let (withoutActions, _) = extractActionBlocks(from: split.content)
            return LiveSanitizedResult(
                visibleContent: withoutActions,
                reasoning: split.reasoning,
                isStreamingAction: false
            )
        }

        // During live streaming: mask any trailing unclosed action tail FIRST so we accurately report `isStreamingAction`,
        // then strip any already-completed earlier action blocks!
        let (maskedTail, streamingAction) = maskTrailingStreamingActionTail(split.content)
        let (withoutCompletedActions, _) = extractActionBlocks(from: maskedTail)
        let finalVisible = collapseExcessBlankLines(withoutCompletedActions)
            .trimmingCharacters(in: .newlines)

        return LiveSanitizedResult(
            visibleContent: finalVisible,
            reasoning: split.reasoning,
            isStreamingAction: streamingAction
        )
    }

    // MARK: - Private Sanitizer Helpers

    private struct FenceOpening {
        let marker: Character // '`' or '~'
        let language: String
    }

    private static func parseFenceOpening(_ trimmedLine: String) -> FenceOpening? {
        if trimmedLine.hasPrefix("```") {
            let rest = String(trimmedLine.dropFirst(3)).trimmingCharacters(in: .whitespaces)
            return FenceOpening(marker: "`", language: rest)
        }
        if trimmedLine.hasPrefix("~~~") {
            let rest = String(trimmedLine.dropFirst(3)).trimmingCharacters(in: .whitespaces)
            return FenceOpening(marker: "~", language: rest)
        }
        return nil
    }

    private static func isFenceClosing(_ trimmedLine: String, marker: Character) -> Bool {
        guard trimmedLine.count >= 3 else { return false }
        return trimmedLine.allSatisfy { $0 == marker }
    }

    private static func parseActionJSON(_ raw: String, requireKnownType: Bool) -> [[String: Any]]? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }

        func validate(_ dicts: [[String: Any]]) -> [[String: Any]]? {
            guard !dicts.isEmpty else { return nil }
            if requireKnownType {
                let allKnown = dicts.allSatisfy { obj in
                    guard let t = obj["type"] as? String else { return false }
                    return knownActionTypes.contains(t)
                }
                guard allKnown else { return nil }
            }
            return dicts
        }

        func decodeStrict(_ text: String) -> [[String: Any]]? {
            guard let data = text.data(using: .utf8),
                  let parsed = try? JSONSerialization.jsonObject(with: data) else {
                return nil
            }
            if let single = parsed as? [String: Any] { return [single] }
            if let arr = parsed as? [[String: Any]], !arr.isEmpty { return arr }
            return nil
        }

        // Level 1: Fast strict JSON decode
        if let dicts = decodeStrict(trimmed), let ok = validate(dicts) {
            return ok
        }

        // Level 2: Repair common LLM JSON slips (raw newlines/tabs inside string literals + trailing commas)
        let repaired = repairCommonLLMJSON(trimmed)
        if repaired != trimmed, let dicts = decodeStrict(repaired), let ok = validate(dicts) {
            return ok
        }

        // Level 3: Recover balanced top-level `{...}` JSON objects (handles NDJSON multi-object blocks
        // AND salvages all complete leading objects when a large JSON array was truncated by max_tokens!)
        let recovered = extractBalancedJSONObjects(from: repaired)
        if !recovered.isEmpty, let ok = validate(recovered) {
            return ok
        }
        return nil
    }

    /// Escapes literal newlines/tabs/CR inside JSON double-quoted strings and strips trailing commas before `]` / `}` outside strings.
    private static func repairCommonLLMJSON(_ raw: String) -> String {
        var escaped = ""
        escaped.reserveCapacity(raw.count + 32)
        var inString = false
        var prevBackslash = false
        for ch in raw {
            if inString {
                if prevBackslash {
                    escaped.append(ch)
                    prevBackslash = false
                } else if ch == "\\" {
                    escaped.append(ch)
                    prevBackslash = true
                } else if ch == "\"" {
                    escaped.append(ch)
                    inString = false
                } else if ch == "\n" {
                    escaped.append("\\n")
                } else if ch == "\r" {
                    escaped.append("\\r")
                } else if ch == "\t" {
                    escaped.append("\\t")
                } else {
                    escaped.append(ch)
                }
            } else {
                if ch == "\"" { inString = true }
                escaped.append(ch)
            }
        }
        // String-aware trailing-comma stripping before `]` or `}`
        let chars = Array(escaped)
        var out = ""
        out.reserveCapacity(chars.count)
        inString = false
        prevBackslash = false
        var i = 0
        while i < chars.count {
            let ch = chars[i]
            if inString {
                out.append(ch)
                if prevBackslash { prevBackslash = false }
                else if ch == "\\" { prevBackslash = true }
                else if ch == "\"" { inString = false }
            } else {
                if ch == "\"" {
                    inString = true
                    out.append(ch)
                } else if ch == "," {
                    var j = i + 1
                    while j < chars.count && (chars[j] == " " || chars[j] == "\t" || chars[j] == "\n" || chars[j] == "\r") {
                        j += 1
                    }
                    if j < chars.count && (chars[j] == "}" || chars[j] == "]") {
                        // Drop trailing comma outside string
                    } else {
                        out.append(ch)
                    }
                } else {
                    out.append(ch)
                }
            }
            i += 1
        }
        return out
    }

    /// Scans balanced `{ ... }` objects (whether separated by whitespace, commas, or inside a truncated `[...]`).
    private static func extractBalancedJSONObjects(from text: String) -> [[String: Any]] {
        var results: [[String: Any]] = []
        var inString = false
        var prevBackslash = false
        var depth = 0
        var objectStart: String.Index? = nil

        var idx = text.startIndex
        while idx < text.endIndex {
            let ch = text[idx]
            if inString {
                if prevBackslash {
                    prevBackslash = false
                } else if ch == "\\" {
                    prevBackslash = true
                } else if ch == "\"" {
                    inString = false
                }
            } else {
                if ch == "\"" {
                    inString = true
                } else if ch == "{" {
                    if depth == 0 { objectStart = idx }
                    depth += 1
                } else if ch == "}" {
                    if depth > 0 {
                        depth -= 1
                        if depth == 0, let start = objectStart {
                            let slice = String(text[start...idx])
                            if let data = slice.data(using: .utf8),
                               let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                               let type = obj["type"] as? String, !type.isEmpty {
                                results.append(obj)
                            }
                            objectStart = nil
                        }
                    }
                }
            }
            idx = text.index(after: idx)
        }
        return results
    }

    private static func looksLikeLoomaActionJSONPrefix(_ text: String) -> Bool {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard t.hasPrefix("{") || t.hasPrefix("[") else { return false }
        for actionType in knownActionTypes {
            if t.contains("\"\(actionType)\"") {
                return true
            }
        }
        return t.contains("\"type\"") && (t.contains("project_name") || t.contains("task_title") || t.contains("doc_title") || t.contains("idea_keyword") || t.contains("dock_"))
    }

    private static func stripTrailingBareActionJSON(from text: String, extractedActions: inout [[String: Any]]) -> String {
        var result = text.trimmingCharacters(in: .whitespacesAndNewlines)

        // Strip trailing `looma-action\n{...}` or trailing standalone JSON object/array with known Looma action types
        let candidates = ["\nlooma-action\n", "\n{", "\n["]
        for marker in candidates {
            if let range = result.range(of: marker, options: .backwards) {
                let candidateStart = marker == "\nlooma-action\n"
                    ? range.upperBound
                    : result.index(after: range.lowerBound)
                let tail = String(result[candidateStart...]).trimmingCharacters(in: .whitespacesAndNewlines)
                if let parsed = parseActionJSON(tail, requireKnownType: true) {
                    extractedActions.append(contentsOf: parsed)
                    result = String(result[..<range.lowerBound]).trimmingCharacters(in: .whitespacesAndNewlines)
                    break
                }
            }
        }

        // Also handle entire reply being a bare Looma action JSON object/array
        if let parsed = parseActionJSON(result, requireKnownType: true) {
            extractedActions.append(contentsOf: parsed)
            return ""
        }
        return result
    }

    /// Parses and strips DeepSeek native DSML XML tool calls (`<｜DSML｜function_calls>`, `<｜｜DSML｜｜ calls>`,
    /// standalone `<｜DSML｜invoke ...>`) as well as `<tool_call>` / `<function_call>` XML wrappers so they
    /// NEVER leak into visible chat bubbles AND seamlessly execute as real Looma actions!
    private static func stripAndExtractXMLToolCalls(
        from text: String,
        extractedActions: inout [[String: Any]]
    ) -> String {
        guard text.contains("<") else { return text }
        var result = text

        let hasDSML = result.range(of: "DSML", options: .caseInsensitive) != nil
        let hasToolCallTag = result.range(of: "<tool_call", options: .caseInsensitive) != nil
            || result.range(of: "<function_call", options: .caseInsensitive) != nil
        guard hasDSML || hasToolCallTag else { return text }

        // Helper: decode XML entities + coerce typed parameter values
        func unescapeXML(_ raw: String) -> String {
            raw
                .replacingOccurrences(of: "&lt;", with: "<")
                .replacingOccurrences(of: "&gt;", with: ">")
                .replacingOccurrences(of: "&quot;", with: "\"")
                .replacingOccurrences(of: "&apos;", with: "'")
                .replacingOccurrences(of: "&amp;", with: "&")
        }

        func coerceParamValue(_ rawVal: String, isExplicitString: Bool) -> Any {
            let unescaped = unescapeXML(rawVal)
            if isExplicitString { return unescaped }
            let trimmed = unescaped.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed == "true" { return true }
            if trimmed == "false" { return false }
            if let i = Int(trimmed) { return i }
            if let d = Double(trimmed) { return d }
            if (trimmed.hasPrefix("{") || trimmed.hasPrefix("[")),
               let data = trimmed.data(using: .utf8),
               let obj = try? JSONSerialization.jsonObject(with: data) {
                return obj
            }
            return unescaped
        }

        func parseDSMLInvokes(in block: String) -> [[String: Any]] {
            var parsed: [[String: Any]] = []
            let invokePattern = #"<\s*[|｜]+\s*DSML\s*[|｜]+\s*invoke\s+name\s*=\s*["']([^"']+)["'][^>]*>([\s\S]*?)</\s*[|｜]+\s*DSML\s*[|｜]+\s*invoke\s*>"#
            let paramPattern = #"<\s*[|｜]+\s*DSML\s*[|｜]+\s*parameter\s+([^>]*)>([\s\S]*?)</\s*[|｜]+\s*DSML\s*[|｜]+\s*parameter\s*>"#
            let attrNamePattern = #"name\s*=\s*["']([^"']+)["']"#
            let attrStringPattern = #"string\s*=\s*["']([^"']+)["']"#

            guard let invokeRegex = try? NSRegularExpression(pattern: invokePattern, options: [.caseInsensitive]),
                  let paramRegex = try? NSRegularExpression(pattern: paramPattern, options: [.caseInsensitive]),
                  let attrNameRegex = try? NSRegularExpression(pattern: attrNamePattern, options: [.caseInsensitive]),
                  let attrStringRegex = try? NSRegularExpression(pattern: attrStringPattern, options: [.caseInsensitive]) else {
                return []
            }

            let nsBlock = block as NSString
            let matches = invokeRegex.matches(in: block, range: NSRange(location: 0, length: nsBlock.length))
            for m in matches {
                guard m.numberOfRanges >= 3 else { continue }
                let actionName = nsBlock.substring(with: m.range(at: 1)).trimmingCharacters(in: .whitespacesAndNewlines)
                let invokeBody = nsBlock.substring(with: m.range(at: 2))
                guard !actionName.isEmpty else { continue }

                var dict: [String: Any] = ["type": actionName]
                let nsBody = invokeBody as NSString
                let paramMatches = paramRegex.matches(in: invokeBody, range: NSRange(location: 0, length: nsBody.length))
                for pm in paramMatches {
                    guard pm.numberOfRanges >= 3 else { continue }
                    let attrs = nsBody.substring(with: pm.range(at: 1))
                    let rawVal = nsBody.substring(with: pm.range(at: 2))
                    let nsAttrs = attrs as NSString
                    guard let nameHit = attrNameRegex.firstMatch(in: attrs, range: NSRange(location: 0, length: nsAttrs.length)),
                          nameHit.numberOfRanges >= 2 else { continue }
                    let paramKey = nsAttrs.substring(with: nameHit.range(at: 1)).trimmingCharacters(in: .whitespacesAndNewlines)
                    var explicitString = false
                    if let strHit = attrStringRegex.firstMatch(in: attrs, range: NSRange(location: 0, length: nsAttrs.length)),
                       strHit.numberOfRanges >= 2 {
                        explicitString = nsAttrs.substring(with: strHit.range(at: 1)).lowercased() == "true"
                    }
                    dict[paramKey] = coerceParamValue(rawVal, isExplicitString: explicitString)
                }
                parsed.append(dict)
            }
            return parsed
        }

        // 1. DeepSeek DSML wrapper blocks: `<｜DSML｜function_calls>...</｜DSML｜function_calls>` / `<｜｜DSML｜｜ calls>...</｜｜DSML｜｜ calls>`
        if hasDSML {
            let wrapperPattern = #"<\s*[|｜]+\s*DSML\s*[|｜]+\s*(?:function_calls|calls)\b[^>]*>[\s\S]*?</\s*[|｜]+\s*DSML\s*[|｜]+\s*(?:function_calls|calls)\s*>"#
            if let wrapperRegex = try? NSRegularExpression(pattern: wrapperPattern, options: [.caseInsensitive]) {
                let ns = result as NSString
                let hits = wrapperRegex.matches(in: result, range: NSRange(location: 0, length: ns.length))
                for hit in hits.reversed() {
                    let block = ns.substring(with: hit.range)
                    extractedActions.append(contentsOf: parseDSMLInvokes(in: block))
                    if let r = Range(hit.range, in: result) {
                        result.replaceSubrange(r, with: "")
                    }
                }
            }

            // 1b. Standalone `<｜DSML｜invoke ...>...</｜DSML｜invoke>` (unwrapped or truncated outer closing tag)
            let invokePattern = #"<\s*[|｜]+\s*DSML\s*[|｜]+\s*invoke\s+name\s*=\s*["'][^"']+["'][^>]*>[\s\S]*?</\s*[|｜]+\s*DSML\s*[|｜]+\s*invoke\s*>"#
            if let invokeRegex = try? NSRegularExpression(pattern: invokePattern, options: [.caseInsensitive]) {
                let ns = result as NSString
                let hits = invokeRegex.matches(in: result, range: NSRange(location: 0, length: ns.length))
                for hit in hits.reversed() {
                    let block = ns.substring(with: hit.range)
                    extractedActions.append(contentsOf: parseDSMLInvokes(in: block))
                    if let r = Range(hit.range, in: result) {
                        result.replaceSubrange(r, with: "")
                    }
                }
            }

            // 1c. Clean any truncated/orphaned DSML tag shell (e.g. unclosed `<｜DSML｜function_calls>`)
            if let orphanRegex = try? NSRegularExpression(pattern: #"</?\s*[|｜]+\s*DSML\s*[|｜]+[^>]*>"#, options: [.caseInsensitive]) {
                let ns = result as NSString
                result = orphanRegex.stringByReplacingMatches(in: result, range: NSRange(location: 0, length: ns.length), withTemplate: "")
            }
        }

        // 2. Qwen / Hermes / GLM `<tool_call>{...}</tool_call>` and `<function_call>{...}</function_call>`
        if hasToolCallTag {
            let tcPattern = #"<(?:tool_call|function_call)\b[^>]*>([\s\S]*?)</(?:tool_call|function_call)>"#
            if let tcRegex = try? NSRegularExpression(pattern: tcPattern, options: [.caseInsensitive]) {
                let ns = result as NSString
                let hits = tcRegex.matches(in: result, range: NSRange(location: 0, length: ns.length))
                for hit in hits.reversed() {
                    let inner = ns.substring(with: hit.range(at: 1)).trimmingCharacters(in: .whitespacesAndNewlines)
                    if let direct = parseActionJSON(inner, requireKnownType: true) {
                        extractedActions.append(contentsOf: direct)
                    } else if let data = inner.data(using: .utf8),
                              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                              let name = (obj["name"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
                              !name.isEmpty {
                        var normalized: [String: Any] = ["type": name]
                        if let argsDict = obj["arguments"] as? [String: Any] {
                            for (k, v) in argsDict { normalized[k] = v }
                        } else if let argsStr = obj["arguments"] as? String,
                                  let argsData = argsStr.data(using: .utf8),
                                  let argsDict = try? JSONSerialization.jsonObject(with: argsData) as? [String: Any] {
                            for (k, v) in argsDict { normalized[k] = v }
                        }
                        extractedActions.append(normalized)
                    }
                    if let r = Range(hit.range, in: result) {
                        result.replaceSubrange(r, with: "")
                    }
                }
            }
        }

        return result
    }

    private static func maskTrailingStreamingActionTail(_ text: String) -> (String, Bool) {
        // 0. Mask live-streaming DeepSeek DSML (`<｜DSML｜...>` / `<｜｜DSML｜｜...>`) or `<tool_call>` XML tails immediately!
        if text.contains("<") {
            let xmlOpenPattern = #"<\s*[|｜]+\s*DSML\b|<(?:tool_call|function_call)\b"#
            if let openRegex = try? NSRegularExpression(pattern: xmlOpenPattern, options: [.caseInsensitive]) {
                let ns = text as NSString
                let hits = openRegex.matches(in: text, range: NSRange(location: 0, length: ns.length))
                if let firstOpen = hits.first, let openRange = Range(firstOpen.range, in: text) {
                    let tailSlice = String(text[openRange.lowerBound...])
                    let hasDSMLClose = tailSlice.range(of: #"</\s*[|｜]+\s*DSML\s*[|｜]+\s*(?:function_calls|calls)\s*>"#, options: [.regularExpression, .caseInsensitive]) != nil
                    let hasToolClose = tailSlice.range(of: #"</(?:tool_call|function_call)>"#, options: [.regularExpression, .caseInsensitive]) != nil
                    if !hasDSMLClose && !hasToolClose {
                        let prefix = String(text[..<openRange.lowerBound])
                        return (prefix, true)
                    }
                }
            }
            // Mask incomplete 2-10 char streaming prefix such as `<｜`, `<｜｜DS`, `<|DSML`, `<tool_`
            let trimmedPartial = trimPartialTrailingTag(text, candidates: [
                "<｜DSML｜", "<｜｜DSML｜｜", "<|DSML|", "<||DSML||", "<tool_call>", "<function_call>"
            ])
            if trimmedPartial.count < text.count {
                return (trimmedPartial, false)
            }
        }

        let lines = text.components(separatedBy: "\n")
        var inCodeFence: Character? = nil
        var currentFenceStartLine: Int? = nil
        var currentFenceLang: String = ""

        for (i, line) in lines.enumerated() {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if let active = inCodeFence {
                if isFenceClosing(trimmed, marker: active) {
                    inCodeFence = nil
                    currentFenceStartLine = nil
                    currentFenceLang = ""
                }
            } else if let opened = parseFenceOpening(trimmed) {
                inCodeFence = opened.marker
                currentFenceStartLine = i
                currentFenceLang = opened.language.lowercased()
            }
        }

        // 1. If there is an unclosed code fence at the tail, decide whether it might be a streaming Looma action block
        if let startIdx = currentFenceStartLine {
            let bodyLines = Array(lines[(startIdx + 1)...])
            let bodyText = bodyLines.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
            let isTypingActionLang =
                currentFenceLang == "looma-action" ||
                currentFenceLang == "looma_action" ||
                ("looma-action".hasPrefix(currentFenceLang) && bodyLines.isEmpty)
            let isEmptyOpeningFence = currentFenceLang.isEmpty && bodyText.isEmpty
            let isStreamingJSONAction =
                (currentFenceLang == "json" || currentFenceLang.isEmpty) &&
                (bodyText.isEmpty || bodyText == "{" || bodyText == "[" || bodyText.hasPrefix("{\"type\"") || bodyText.hasPrefix("[{\"type\"") || looksLikeLoomaActionJSONPrefix(bodyText))

            if isTypingActionLang || isEmptyOpeningFence || isStreamingJSONAction {
                let prefix = lines[..<startIdx].joined(separator: "\n")
                let definiteAction = currentFenceLang.hasPrefix("looma") || looksLikeLoomaActionJSONPrefix(bodyText)
                return (prefix, definiteAction)
            }
        }

        // 2. Mask incomplete 1-2 backticks (` or ``) at the very start of the final line so ```looma-action doesn't flash!
        if let lastLine = lines.last {
            let trimLast = lastLine.trimmingCharacters(in: .whitespaces)
            if trimLast == "`" || trimLast == "``" || trimLast == "~" || trimLast == "~~" || trimLast.lowercased() == "looma-action" {
                return (lines.dropLast().joined(separator: "\n"), false)
            }
            if trimLast.hasPrefix("{\"type\":") || trimLast.hasPrefix("[{\"type\":") {
                return (lines.dropLast().joined(separator: "\n"), true)
            }
        }

        return (text, false)
    }

    private static func trimPartialTrailingTag(_ text: String, candidates: [String]) -> String {
        let lower = text.lowercased()
        for tag in candidates {
            let tagLower = tag.lowercased()
            let maxLen = min(tagLower.count - 1, lower.count)
            guard maxLen >= 1 else { continue }
            for len in stride(from: maxLen, through: 1, by: -1) {
                let prefix = String(tagLower.prefix(len))
                if lower.hasSuffix(prefix) {
                    return String(text.dropLast(len))
                }
            }
        }
        return text
    }

    private static func collapseExcessBlankLines(_ text: String) -> String {
        var s = text
        while s.contains("\n\n\n") {
            s = s.replacingOccurrences(of: "\n\n\n", with: "\n\n")
        }
        return s
    }
}
