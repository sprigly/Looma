import Foundation
import AppKit
import SwiftUI
import ApplicationServices

// MARK: - Sniper-Accurate Selection Trigger Policy (Zero False Positives on Double-Click / Scroll / Stale Selection!)

enum SelectionBubbleTriggerPolicy {
    static let minDragDistance: CGFloat = 18
    static let minHoldDuration: TimeInterval = 0.085
    static let scrollCooldownSeconds: TimeInterval = 0.45

    /// Evaluates whether a mouse-up gesture represents a genuine intentional text drag selection
    /// (filtering out double-clicks, post-scroll clicks, micro-jitter, and pure vertical scrollbar drags).
    static func shouldTriggerDragSelection(
        downPoint: NSPoint?,
        upPoint: NSPoint,
        clickCount: Int,
        holdDuration: TimeInterval,
        secondsSinceLastScroll: TimeInterval
    ) -> (shouldTrigger: Bool, allowClipboardFallback: Bool) {
        // Never trigger on double/triple clicks or right after scrolling
        guard clickCount == 1 else { return (false, false) }
        guard secondsSinceLastScroll >= scrollCooldownSeconds else { return (false, false) }
        guard let downPoint else { return (false, false) }
        guard holdDuration >= minHoldDuration else { return (false, false) }

        let dx = abs(upPoint.x - downPoint.x)
        let dy = abs(upPoint.y - downPoint.y)
        let distance = hypot(dx, dy)
        guard distance >= minDragDistance else { return (false, false) }

        // Pure vertical drag with minimal horizontal motion is almost always a scrollbar/window drag
        let looksLikeVerticalScrollbarDrag = (dx < 10 && dy > 36)
        if looksLikeVerticalScrollbarDrag {
            return (false, false)
        }

        let allowFallback = (distance >= 18 && holdDuration >= minHoldDuration && dx >= 10)
        return (true, allowFallback)
    }

    /// Rejects stale pre-existing selections (e.g., dragging a window titlebar while older text stayed highlighted).
    static func isFreshSelection(newText: String, previousSelectionAtMouseDown: String?) -> Bool {
        let cleaned = newText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard cleaned.count >= 2 && cleaned.count <= 4500 else { return false }
        if let prev = previousSelectionAtMouseDown?.trimmingCharacters(in: .whitespacesAndNewlines),
           !prev.isEmpty,
           prev == cleaned {
            return false
        }
        return true
    }
}

// MARK: - Pure Testable Bottom-Right + Edge-Flip Placement Geometry

enum SelectionBubblePlacement {
    static let shadowPadding: CGFloat = 16
    static let collapsedCapsuleSize = NSSize(width: 38, height: 38)
    static let expandedCapsuleSize = NSSize(width: 268, height: 38)
    static let cursorOffsetX: CGFloat = 12
    static let cursorOffsetY: CGFloat = 14
    static let screenMargin: CGFloat = 10

    struct Layout: Equatable {
        /// Screen rect of the visible capsule (excluding transparent shadow padding).
        let capsuleRect: NSRect
        /// Screen rect of the transparent NSPanel (padded so drop shadow is NEVER clipped into a rectangle).
        let panelFrame: NSRect
        /// True when the bubble flipped to the left of the cursor (or grows leftward on expand).
        let flippedLeft: Bool
        /// True when the bubble flipped above the cursor because bottom space was tight.
        let flippedTop: Bool
    }

    /// Computes initial collapsed bubble placement anchored strictly to the **bottom-right** of `cursor`
    /// (in macOS Cocoa screen coordinates where Y increases upward), flipping cleanly to the left
    /// if right space is insufficient, flipping cleanly above the cursor if bottom space is insufficient,
    /// and optionally avoiding or yielding to nearby third-party translator popups (Bob / PopClip / etc.).
    static func computeCollapsedLayout(
        cursor: NSPoint,
        visibleFrame vis: NSRect,
        avoidingRects obstacles: [NSRect] = [],
        coexistenceMode: SelectionBubbleCoexistenceMode = .avoid
    ) -> Layout? {
        let size = collapsedCapsuleSize
        let rightX = cursor.x + cursorOffsetX
        let fitsRight = (rightX + size.width) <= (vis.maxX - screenMargin)
        let flippedLeft = !fitsRight
        let rawX = flippedLeft ? (cursor.x - cursorOffsetX - size.width) : rightX
        var capsuleX = max(vis.minX + screenMargin, min(vis.maxX - screenMargin - size.width, rawX))

        // Cocoa screen coordinates: Y goes UP -> "below cursor" means cursor.y - offsetY - height
        let belowY = cursor.y - cursorOffsetY - size.height
        let fitsBelow = belowY >= (vis.minY + screenMargin)
        let flippedTop = !fitsBelow
        let rawY = flippedTop ? (cursor.y + cursorOffsetY) : belowY
        var capsuleY = max(vis.minY + screenMargin, min(vis.maxY - screenMargin - size.height, rawY))

        var cap = NSRect(x: round(capsuleX), y: round(capsuleY), width: size.width, height: size.height)

        if !obstacles.isEmpty && coexistenceMode != .direct {
            let gap: CGFloat = 8
            let colliding = obstacles.first { $0.insetBy(dx: -6, dy: -6).intersects(cap) }
            if let obs = colliding {
                if coexistenceMode == .yield {
                    return nil
                }
                // Try clean offset positions around the existing translator bubble (~36–46pt away)
                let candidates: [(x: CGFloat, y: CGFloat, flipL: Bool, flipT: Bool)] = [
                    // 1. Directly below the translator bubble
                    (cap.minX, obs.minY - gap - size.height, flippedLeft, flippedTop),
                    // 2. Directly to the right of the translator bubble
                    (obs.maxX + gap, cap.minY, false, flippedTop),
                    // 3. Directly above the translator bubble
                    (cap.minX, obs.maxY + gap, flippedLeft, true),
                    // 4. Directly to the left of the translator bubble
                    (obs.minX - gap - size.width, cap.minY, true, flippedTop)
                ]
                for c in candidates {
                    let testRect = NSRect(x: round(c.x), y: round(c.y), width: size.width, height: size.height)
                    let insideScreen = testRect.minX >= vis.minX + screenMargin
                        && testRect.maxX <= vis.maxX - screenMargin
                        && testRect.minY >= vis.minY + screenMargin
                        && testRect.maxY <= vis.maxY - screenMargin
                    let overlapsAny = obstacles.contains { $0.insetBy(dx: -4, dy: -4).intersects(testRect) }
                    if insideScreen && !overlapsAny {
                        capsuleX = testRect.minX
                        capsuleY = testRect.minY
                        cap = testRect
                        let panel = cap.insetBy(dx: -shadowPadding, dy: -shadowPadding)
                        return Layout(capsuleRect: cap, panelFrame: panel, flippedLeft: c.flipL, flippedTop: c.flipT)
                    }
                }
                // Fallback if corner-trapped: nudge vertically below/above cursor by 44pt
                let fallbackY = flippedTop ? (cap.minY + 44) : (cap.minY - 44)
                let clampedY = max(vis.minY + screenMargin, min(vis.maxY - screenMargin - size.height, fallbackY))
                cap = NSRect(x: cap.minX, y: round(clampedY), width: size.width, height: size.height)
            } else if coexistenceMode == .yield {
                // Also yield if a translator popup is hovering right next to the cursor (within 24pt)
                let nearCursor = obstacles.contains { $0.insetBy(dx: -24, dy: -24).intersects(cap) }
                if nearCursor { return nil }
            }
        }

        let panel = cap.insetBy(dx: -shadowPadding, dy: -shadowPadding)
        return Layout(capsuleRect: cap, panelFrame: panel, flippedLeft: flippedLeft, flippedTop: flippedTop)
    }

    /// Computes expanded hover layout keeping the ✨ orb anchored stationary directly beneath the pointer!
    /// If expanding rightward would overflow the screen edge, grows leftward instead (`flippedLeft = true`).
    static func computeExpandedLayout(from anchor: Layout, visibleFrame vis: NSRect) -> Layout {
        let expSize = expandedCapsuleSize
        let fitsGrowingRight = (anchor.capsuleRect.minX + expSize.width) <= (vis.maxX - screenMargin)
        let fitsGrowingLeft = (anchor.capsuleRect.maxX - expSize.width) >= (vis.minX + screenMargin)

        let growLeft: Bool
        if anchor.flippedLeft {
            growLeft = fitsGrowingLeft || !fitsGrowingRight
        } else {
            growLeft = !fitsGrowingRight && fitsGrowingLeft
        }

        let rawX = growLeft
            ? (anchor.capsuleRect.maxX - expSize.width)
            : anchor.capsuleRect.minX
        let capsuleX = max(vis.minX + screenMargin, min(vis.maxX - screenMargin - expSize.width, rawX))
        let capsuleY = max(vis.minY + screenMargin, min(vis.maxY - screenMargin - expSize.height, anchor.capsuleRect.minY))

        let cap = NSRect(x: round(capsuleX), y: round(capsuleY), width: expSize.width, height: expSize.height)
        let panel = cap.insetBy(dx: -shadowPadding, dy: -shadowPadding)
        return Layout(capsuleRect: cap, panelFrame: panel, flippedLeft: growLeft, flippedTop: anchor.flippedTop)
    }
}

// MARK: - Active-Always Pointing Hand Cursor View (Works Inside Background Non-Activating Panels!)

private struct ActiveAlwaysPointingHandOverlay: NSViewRepresentable {
    var onHoverChanged: ((Bool) -> Void)? = nil

    func makeNSView(context: Context) -> TrackingCursorNSView {
        let v = TrackingCursorNSView()
        v.onHoverChanged = onHoverChanged
        return v
    }

    func updateNSView(_ nsView: TrackingCursorNSView, context: Context) {
        nsView.onHoverChanged = onHoverChanged
    }

    final class TrackingCursorNSView: NSView {
        var onHoverChanged: ((Bool) -> Void)?
        private var trackingArea: NSTrackingArea?
        private var isPointerInside: Bool = false

        override func hitTest(_ point: NSPoint) -> NSView? {
            // Transparent to clicks so underlying SwiftUI buttons receive taps seamlessly!
            return nil
        }

        override func updateTrackingAreas() {
            super.updateTrackingAreas()
            if let existing = trackingArea {
                removeTrackingArea(existing)
            }
            let area = NSTrackingArea(
                rect: bounds,
                options: [.mouseEnteredAndExited, .mouseMoved, .cursorUpdate, .activeAlways, .inVisibleRect],
                owner: self,
                userInfo: nil
            )
            addTrackingArea(area)
            trackingArea = area
        }

        override func resetCursorRects() {
            super.resetCursorRects()
            addCursorRect(bounds, cursor: .pointingHand)
        }

        override func mouseEntered(with event: NSEvent) {
            isPointerInside = true
            NSCursor.pointingHand.set()
            onHoverChanged?(true)
        }

        override func mouseMoved(with event: NSEvent) {
            if isPointerInside {
                NSCursor.pointingHand.set()
            }
        }

        override func cursorUpdate(with event: NSEvent) {
            if isPointerInside {
                NSCursor.pointingHand.set()
            }
        }

        override func mouseExited(with event: NSEvent) {
            isPointerInside = false
            NSCursor.arrow.set()
            onHoverChanged?(false)
        }
    }
}

// MARK: - PopClip / Bob-Style Non-Activating Floating Selection Icon Controller

@MainActor
final class GlobalSelectionBubbleState: ObservableObject {
    @Published var isVisible: Bool = false
    @Published var isExpanded: Bool = false
    @Published var expandLeftward: Bool = false
    @Published var selectedText: String = ""
    @Published var sourceAppName: String? = nil

    var onTranslate: (() -> Void)?
    var onSummarize: (() -> Void)?
    var onSaveIdea: (() -> Void)?
    var onAskAI: (() -> Void)?
    var onHoverChanged: ((Bool) -> Void)?
}

private final class NonActivatingBubblePanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

@MainActor
final class GlobalSelectionBubbleController {
    static let shared = GlobalSelectionBubbleController()

    private weak var store: AppStore?
    private weak var ai: AIEngine?

    private var isEnabledFlag: Bool = false
    private var mouseDownMonitor: Any?
    private var mouseUpMonitor: Any?
    private var dismissMonitor: Any?
    private var localDismissMonitor: Any?

    private var mouseDownScreenPoint: NSPoint?
    private var mouseDownTimestamp: TimeInterval = 0
    private var selectionAtMouseDown: String? = nil
    private var lastScrollTimestamp: TimeInterval = 0
    private var lastPresentedText: String? = nil
    private var lastPresentedTimestamp: TimeInterval = 0
    private var detectTask: Task<Void, Never>?
    private var autoHideTask: Task<Void, Never>?

    private var bubblePanel: NonActivatingBubblePanel?
    private let bubbleState = GlobalSelectionBubbleState()
    private var isBubbleHovered: Bool = false
    private var anchorLayout: SelectionBubblePlacement.Layout?
    private var anchorVisibleFrame: NSRect = NSRect(x: 0, y: 0, width: 1440, height: 900)

    func bind(store: AppStore, ai: AIEngine) {
        self.store = store
        self.ai = ai
        setEnabled(store.settings.selectionBubbleEnabled)
    }

    func setEnabled(_ enabled: Bool) {
        isEnabledFlag = enabled
        if enabled {
            installMonitorsIfNeeded()
        } else {
            removeMonitors()
            hideBubble()
        }
    }

    /// Direct in-app entry point (e.g., Looma Document Library WebKit preview) — works even without macOS Accessibility permission!
    func presentInAppBubble(for text: String, sourceApp: String = "拾光文档库", near cursorPt: NSPoint) {
        guard isEnabledFlag, let store, store.settings.aiEnabled else { return }
        if LiveScreenCaptureController.shared.isPresenting || LiveScreenRecorderController.shared.isBusy {
            return
        }
        let cleaned = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard cleaned.count >= 2 && cleaned.count <= 4500 else { return }
        presentBubble(for: cleaned, sourceApp: sourceApp, near: cursorPt)
    }

    private func installMonitorsIfNeeded() {
        guard mouseDownMonitor == nil else { return }

        mouseDownMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown]) { [weak self] _ in
            let pt = NSEvent.mouseLocation
            let now = ProcessInfo.processInfo.systemUptime
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.mouseDownScreenPoint = pt
                self.mouseDownTimestamp = now
                // Proactively wake Chromium/Electron/VS Code/Obsidian AX tree on mouseDown + snapshot prior selection
                GlobalSelectionCaptureService.warmUpFrontmostAppAccessibility()
                self.selectionAtMouseDown = GlobalSelectionCaptureService.readAXSelectedTextSynchronously().text
                if let panel = self.bubblePanel, panel.isVisible {
                    let hitRect = panel.frame.insetBy(
                        dx: SelectionBubblePlacement.shadowPadding - 4,
                        dy: SelectionBubblePlacement.shadowPadding - 4
                    )
                    if !hitRect.contains(pt) {
                        self.hideBubble()
                    }
                }
            }
        }

        mouseUpMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseUp]) { [weak self] event in
            let upPt = NSEvent.mouseLocation
            let clicks = event.clickCount
            let now = ProcessInfo.processInfo.systemUptime
            Task { @MainActor [weak self] in
                guard let self, self.isEnabledFlag else { return }
                self.handleGlobalMouseUp(at: upPt, clickCount: clicks, timestamp: now)
            }
        }

        dismissMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.keyDown, .scrollWheel, .rightMouseDown]) { [weak self] event in
            let isScroll = (event.type == .scrollWheel)
            let now = ProcessInfo.processInfo.systemUptime
            Task { @MainActor [weak self] in
                guard let self else { return }
                if isScroll {
                    self.lastScrollTimestamp = now
                    self.mouseDownScreenPoint = nil
                    self.detectTask?.cancel()
                }
                if let panel = self.bubblePanel, panel.isVisible {
                    self.hideBubble()
                }
            }
        }

        localDismissMonitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .keyDown, .scrollWheel]) { [weak self] event in
            guard let self else { return event }
            if event.type == .scrollWheel {
                self.lastScrollTimestamp = ProcessInfo.processInfo.systemUptime
                self.mouseDownScreenPoint = nil
                self.detectTask?.cancel()
            }
            guard let panel = self.bubblePanel, panel.isVisible else { return event }
            if event.type == .leftMouseDown {
                let pt = NSEvent.mouseLocation
                let hitRect = panel.frame.insetBy(
                    dx: SelectionBubblePlacement.shadowPadding - 4,
                    dy: SelectionBubblePlacement.shadowPadding - 4
                )
                if !hitRect.contains(pt) {
                    self.hideBubble()
                }
            } else {
                self.hideBubble()
            }
            return event
        }
    }

    private func removeMonitors() {
        if let m = mouseDownMonitor { NSEvent.removeMonitor(m); mouseDownMonitor = nil }
        if let m = mouseUpMonitor { NSEvent.removeMonitor(m); mouseUpMonitor = nil }
        if let m = dismissMonitor { NSEvent.removeMonitor(m); dismissMonitor = nil }
        if let m = localDismissMonitor { NSEvent.removeMonitor(m); localDismissMonitor = nil }
        detectTask?.cancel()
        detectTask = nil
    }

    private func handleGlobalMouseUp(at upPt: NSPoint, clickCount: Int, timestamp now: TimeInterval) {
        guard AXIsProcessTrusted() else { return }
        guard let store, store.settings.aiEnabled else { return }
        // Never trigger from global monitor inside Looma's own windows (Document Library uses direct in-app bridge)
        let ownPID = ProcessInfo.processInfo.processIdentifier
        if let front = NSWorkspace.shared.frontmostApplication, front.processIdentifier == ownPID {
            return
        }
        if LiveScreenCaptureController.shared.isPresenting || LiveScreenRecorderController.shared.isBusy {
            return
        }
        if let panel = bubblePanel, panel.isVisible, panel.frame.contains(upPt) {
            return
        }

        let downPt = mouseDownScreenPoint
        let priorSelection = selectionAtMouseDown
        let holdDuration = max(0, now - mouseDownTimestamp)
        let sinceScroll = max(0, now - lastScrollTimestamp)
        mouseDownScreenPoint = nil
        selectionAtMouseDown = nil

        let decision = SelectionBubbleTriggerPolicy.shouldTriggerDragSelection(
            downPoint: downPt,
            upPoint: upPt,
            clickCount: clickCount,
            holdDuration: holdDuration,
            secondsSinceLastScroll: sinceScroll
        )
        guard decision.shouldTrigger else { return }

        detectTask?.cancel()
        let appName = NSWorkspace.shared.frontmostApplication?.localizedName
        detectTask = Task { @MainActor [weak self] in
            // Gentle 145ms debounce so host app commits text selection and any immediate scroll cancels it
            try? await Task.sleep(nanoseconds: 145_000_000)
            guard !Task.isCancelled, let self, self.isEnabledFlag else { return }
            let nowAfterWait = ProcessInfo.processInfo.systemUptime
            guard (nowAfterWait - self.lastScrollTimestamp) >= SelectionBubbleTriggerPolicy.scrollCooldownSeconds else { return }

            guard let text = await GlobalSelectionCaptureService.capturePassiveBubbleSelection(
                allowClipboardFallback: decision.allowClipboardFallback
            ) else {
                return
            }
            guard !Task.isCancelled else { return }
            guard SelectionBubbleTriggerPolicy.isFreshSelection(
                newText: text,
                previousSelectionAtMouseDown: priorSelection
            ) else {
                return
            }
            // Cooldown against accidentally re-triggering identical text within 1.2s
            if let lastTxt = self.lastPresentedText,
               lastTxt == text,
               (nowAfterWait - self.lastPresentedTimestamp) < 1.2 {
                return
            }
            self.lastPresentedText = text
            self.lastPresentedTimestamp = nowAfterWait
            self.presentBubble(for: text, sourceApp: appName, near: upPt)
        }
    }

    private func presentBubble(for text: String, sourceApp: String?, near cursorPt: NSPoint) {
        guard let store, let ai else { return }

        let screen = NSScreen.screens.first(where: { NSMouseInRect(cursorPt, $0.frame, false) })
            ?? NSScreen.main
            ?? NSScreen.screens.first
        let vis = screen?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        let coexistenceMode = store.settings.selectionBubbleCoexistenceMode
        let obstacles = (coexistenceMode == .direct)
            ? []
            : GlobalSelectionCaptureService.detectNearbyFloatingOverlayRects(near: cursorPt)
        guard let collapsed = SelectionBubblePlacement.computeCollapsedLayout(
            cursor: cursorPt,
            visibleFrame: vis,
            avoidingRects: obstacles,
            coexistenceMode: coexistenceMode
        ) else {
            return
        }

        anchorVisibleFrame = vis
        anchorLayout = collapsed

        bubbleState.selectedText = text
        bubbleState.sourceAppName = sourceApp
        bubbleState.isExpanded = false
        bubbleState.expandLeftward = collapsed.flippedLeft
        bubbleState.isVisible = false

        bubbleState.onHoverChanged = { [weak self] hovering in
            guard let self else { return }
            self.isBubbleHovered = hovering
            if hovering {
                self.autoHideTask?.cancel()
                if let anchor = self.anchorLayout, let panel = self.bubblePanel, panel.isVisible {
                    let expanded = SelectionBubblePlacement.computeExpandedLayout(from: anchor, visibleFrame: self.anchorVisibleFrame)
                    self.bubbleState.expandLeftward = expanded.flippedLeft
                    panel.setFrame(expanded.panelFrame, display: true)
                    panel.invalidateShadow()
                }
                withAnimation(.spring(response: 0.24, dampingFraction: 0.80)) {
                    self.bubbleState.isExpanded = true
                }
            } else {
                self.scheduleAutoHide(seconds: 2.0)
            }
        }

        bubbleState.onTranslate = { [weak self] in
            guard let self else { return }
            let txt = self.bubbleState.selectedText
            let app = self.bubbleState.sourceAppName
            self.hideBubble()
            ai.attachSelectedTextAndOpen(text: txt, sourceApp: app, store: store)
            ai.submitPrompt("请将这段选中文本准确翻译为自然流畅的中文（若已是中文则翻译为地道英文），保留原格式。", store: store)
        }

        bubbleState.onSummarize = { [weak self] in
            guard let self else { return }
            let txt = self.bubbleState.selectedText
            let app = self.bubbleState.sourceAppName
            self.hideBubble()
            ai.attachSelectedTextAndOpen(text: txt, sourceApp: app, store: store)
            ai.submitPrompt("请用 3-5 条精炼要点提炼这段选中文本的核心结论与行动建议。", store: store)
        }

        bubbleState.onSaveIdea = { [weak self] in
            guard let self else { return }
            let txt = self.bubbleState.selectedText
            let app = self.bubbleState.sourceAppName
            self.hideBubble()
            let trimmed = txt.count > 260 ? String(txt.prefix(260)) + "…" : txt
            let tag = (app ?? "").isEmpty ? "划词摘录" : app!
            if let idea = store.addQuickIdea(trimmed, recordUndo: true) {
                store.updateIdea(idea.id, notes: txt.count > 260 ? txt : nil, tags: [tag])
            }
            store.showToast(message: "已将划词摘录存入想法库", detail: trimmed, accent: .success, canUndo: true)
        }

        bubbleState.onAskAI = { [weak self] in
            guard let self else { return }
            let txt = self.bubbleState.selectedText
            let app = self.bubbleState.sourceAppName
            self.hideBubble()
            ai.attachSelectedTextAndOpen(text: txt, sourceApp: app, store: store)
        }

        if bubblePanel == nil {
            let panel = NonActivatingBubblePanel(
                contentRect: collapsed.panelFrame,
                styleMask: [.borderless, .nonactivatingPanel],
                backing: .buffered,
                defer: false
            )
            panel.level = .floating
            panel.isOpaque = false
            panel.backgroundColor = .clear
            panel.hasShadow = false
            panel.hidesOnDeactivate = false
            panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
            let hosting = NSHostingView(rootView: SelectionSparkBubbleView(state: bubbleState))
            hosting.wantsLayer = true
            hosting.layer?.backgroundColor = NSColor.clear.cgColor
            hosting.sizingOptions = []
            panel.contentView = hosting
            bubblePanel = panel
        }

        guard let panel = bubblePanel else { return }
        panel.setFrame(collapsed.panelFrame, display: true)
        panel.invalidateShadow()
        panel.alphaValue = 1.0
        panel.orderFrontRegardless()
        withAnimation(.spring(response: 0.26, dampingFraction: 0.76)) {
            bubbleState.isVisible = true
        }
        scheduleAutoHide(seconds: 4.8)
    }

    private func scheduleAutoHide(seconds: Double) {
        autoHideTask?.cancel()
        autoHideTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
            guard !Task.isCancelled, let self, !self.isBubbleHovered else { return }
            self.hideBubble()
        }
    }

    func hideBubble() {
        autoHideTask?.cancel()
        autoHideTask = nil
        if isBubbleHovered {
            NSCursor.arrow.set()
        }
        isBubbleHovered = false
        bubbleState.isExpanded = false
        bubbleState.isVisible = false
        bubblePanel?.orderOut(nil)
    }
}

private struct SelectionSparkBubbleView: View {
    @ObservedObject var state: GlobalSelectionBubbleState

    private var orbButton: some View {
        Button {
            state.onAskAI?()
        } label: {
            ZStack {
                Circle()
                    .fill(
                        LinearGradient(
                            colors: [Color(hex: 0x6366F1), Color(hex: 0x38BDF8)],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
                    .frame(width: 28, height: 28)
                    .shadow(color: Color(hex: 0x6366F1).opacity(0.40), radius: 4, y: 1)
                Image(systemName: "sparkles")
                    .font(.system(size: 12, weight: .bold))
                    .foregroundStyle(.white)
            }
        }
        .buttonStyle(TactileButtonStyle(scale: 0.90))
        .help("携带划词内容打开拾光 AI 副驾")
    }

    private var expandedChips: some View {
        HStack(spacing: 4) {
            actionChip(title: "问 AI", icon: "bubble.left.and.sparkles.fill", tint: Color(hex: 0xC084FC), help: "带入拾光 AI 对话") {
                state.onAskAI?()
            }
            actionChip(title: "译", icon: "translate", tint: Color(hex: 0x38BDF8), help: "立即翻译选中文本") {
                state.onTranslate?()
            }
            actionChip(title: "提炼", icon: "list.bullet.rectangle", tint: Color(hex: 0xA5B4FC), help: "提炼核心要点") {
                state.onSummarize?()
            }
            actionChip(title: "灵感", icon: "lightbulb.fill", tint: Color(hex: 0xFBBF24), help: "直接存入想法库") {
                state.onSaveIdea?()
            }
        }
        .transition(.asymmetric(
            insertion: .move(edge: state.expandLeftward ? .trailing : .leading).combined(with: .opacity),
            removal: .opacity
        ))
    }

    var body: some View {
        HStack(spacing: 4) {
            if state.expandLeftward {
                if state.isExpanded {
                    expandedChips
                }
                orbButton
            } else {
                orbButton
                if state.isExpanded {
                    expandedChips
                }
            }
        }
        .padding(.horizontal, 5)
        .padding(.vertical, 5)
        .background(
            Capsule(style: .continuous)
                .fill(Color(hex: 0x151823).opacity(0.94))
                .shadow(color: .black.opacity(0.28), radius: 7, y: 2)
        )
        .overlay(
            Capsule(style: .continuous)
                .strokeBorder(.white.opacity(0.22), lineWidth: 1)
        )
        // Active-always AppKit tracking view strictly matching the visible capsule (hand cursor works even over other apps!)
        .overlay(
            ActiveAlwaysPointingHandOverlay { hovering in
                state.onHoverChanged?(hovering)
            }
            .clipShape(Capsule(style: .continuous))
        )
        .scaleEffect(state.isVisible ? 1.0 : 0.72)
        .opacity(state.isVisible ? 1.0 : 0.0)
        .offset(y: state.isVisible ? 0 : 6)
        .frame(
            maxWidth: .infinity,
            maxHeight: .infinity,
            alignment: state.expandLeftward ? .trailing : .leading
        )
        .padding(SelectionBubblePlacement.shadowPadding)
    }

    private func actionChip(title: String, icon: String, tint: Color, help: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 3) {
                Image(systemName: icon)
                    .font(.system(size: 9.5, weight: .bold))
                    .foregroundStyle(tint)
                Text(title)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.white)
            }
            .padding(.horizontal, 7)
            .padding(.vertical, 4)
            .background(Capsule().fill(.white.opacity(0.11)))
            .contentShape(Capsule())
        }
        .buttonStyle(TactileButtonStyle(scale: 0.92))
        .help(help)
    }
}
