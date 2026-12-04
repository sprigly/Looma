import SwiftUI
import AppKit
import Combine

/// Custom borderless non-activating floating NSPanel that accepts keyboard input across all Spaces
/// WITHOUT activating or surfacing the main Looma application window.
/// Overrides `constrainFrameRect` so the invisible outer transparent canvas never hits an invisible
/// ceiling or side wall — instead, GlobalOverlayController clamps strictly against the VISIBLE dock card!
final class KeyableFloatingPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect {
        return frameRect
    }
}

/// Manages global screen-level floating panels with 120Hz SwiftUI Metal spring morphing,
/// unrestricted full-screen dragging, and smart left/right/top edge-safe expansion:
@MainActor
final class GlobalOverlayController: ObservableObject {
    static let shared = GlobalOverlayController()

    private enum HorizontalEdgeSnap {
        case left
        case right
    }

    private var aiPanel: KeyableFloatingPanel?
    private var capturePanel: KeyableFloatingPanel?
    private var cancellables = Set<AnyCancellable>()
    private var hideWorkItem: DispatchWorkItem? = nil
    private var resignKeyObserver: Any? = nil
    private var localMouseMonitor: Any? = nil
    private var localKeyMonitor: Any? = nil
    private var globalMouseMonitor: Any? = nil

    private var hasCustomDraggedPosition: Bool = false
    private var horizontalEdgeSnap: HorizontalEdgeSnap? = nil
    private var dragStartPanelOrigin: NSPoint = .zero
    private var dragStartMouseLocation: NSPoint = .zero

    weak var store: AppStore?
    weak var ai: AIEngine?

    private static let canvasHeight: CGFloat = 668
    private static let bottomCanvasPadding: CGFloat = 28
    private static let screenEdgeMargin: CGFloat = 12

    private struct DockPanelLayoutKey: Equatable {
        let appearance: AppAppearance
        let glassMaterial: DockGlassMaterial
        let sizePreset: DockSizePreset
        let bottomMargin: Int
    }

    func bind(store: AppStore, ai: AIEngine) {
        self.store = store
        self.ai = ai

        cancellables.removeAll()

        ai.$panelMode
            .removeDuplicates()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] mode in
                guard let self else { return }
                if mode == .collapsed {
                    self.hideAIPanel()
                } else {
                    self.presentAIPanel()
                }
            }
            .store(in: &cancellables)

        // Whenever dock expands/shrinks/changes cavity or mounted chips, keep the VISIBLE card 100% inside screen bounds!
        Publishers.CombineLatest4(
            ai.$isIdleShrunk.removeDuplicates(),
            ai.$cavity.removeDuplicates(),
            ai.$mountedImages.map(\.count).combineLatest(ai.$mountedFiles.map(\.count)).map { $0 + $1 }.removeDuplicates(),
            ai.$mountedSelectionText.map { !($0 ?? "").isEmpty }.removeDuplicates()
        )
        .receive(on: DispatchQueue.main)
        .sink { [weak self] _, _, _, _ in
            self?.adjustVisibleDockWithinScreen(animated: true)
        }
        .store(in: &cancellables)

        // Live-sync glass appearance & dock geometry as user adjusts sliders in Settings!
        store.$settings
            .map { s in
                DockPanelLayoutKey(
                    appearance: s.appearance,
                    glassMaterial: s.dockGlassMaterial,
                    sizePreset: s.dockSizePreset,
                    bottomMargin: Int(round(s.dockBottomMargin))
                )
            }
            .removeDuplicates()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] key in
                self?.syncPanelAppearance(key.appearance, dockGlassMaterial: key.glassMaterial)
                self?.repositionAIPanelIfVisible(preserveCustomPosition: true)
            }
            .store(in: &cancellables)
    }

    // MARK: - Unrestricted 120Hz Free Dragging (Clamped Strictly by Visible Dock Card!)

    func beginUserDrag(atScreenPoint mousePt: NSPoint) {
        guard let panel = aiPanel else { return }
        dragStartPanelOrigin = panel.frame.origin
        dragStartMouseLocation = mousePt
        hasCustomDraggedPosition = true
        horizontalEdgeSnap = nil
    }

    func updateUserDrag(toScreenPoint mousePt: NSPoint) {
        guard let panel = aiPanel else { return }
        let dx = mousePt.x - dragStartMouseLocation.x
        let dy = mousePt.y - dragStartMouseLocation.y
        let rawOrigin = NSPoint(x: dragStartPanelOrigin.x + dx, y: dragStartPanelOrigin.y + dy)
        let screen = screenContaining(point: mousePt)
        let clamped = clampOrigin(rawOrigin, for: panel.frame.size, on: screen, edgeSnap: nil)
        panel.setFrameOrigin(clamped)
    }

    func endUserDrag(atScreenPoint mousePt: NSPoint) {
        guard let panel = aiPanel else { return }
        let screen = screenContaining(point: mousePt)
        let vis = screen.visibleFrame
        let cardRect = visibleCardScreenRect(forOrigin: panel.frame.origin, panelSize: panel.frame.size)

        // Detect if user docked the pill near left or right edge so future expansions unfurl inward cleanly!
        let snapThreshold: CGFloat = 28
        if abs(cardRect.minX - (vis.minX + Self.screenEdgeMargin)) <= snapThreshold {
            horizontalEdgeSnap = .left
        } else if abs((vis.maxX - Self.screenEdgeMargin) - cardRect.maxX) <= snapThreshold {
            horizontalEdgeSnap = .right
        } else {
            horizontalEdgeSnap = nil
        }
    }

    func resetDockPositionToCenter() {
        hasCustomDraggedPosition = false
        horizontalEdgeSnap = nil
        guard let panel = aiPanel else { return }
        let target = targetCenteredAIFrame()
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.26
            ctx.timingFunction = CAMediaTimingFunction(name: .easeOut)
            panel.animator().setFrame(target, display: true)
        }
    }

    // MARK: - Visible Dock Geometry & Edge-Safe Clamping

    private func currentVisibleCardSize() -> NSSize {
        guard let store, let ai else { return NSSize(width: 572, height: 56) }
        let s = store.settings
        let isThinking = ai.isCurrentlyStreaming(in: store)
        let isShrunk = ai.isIdleShrunk && ai.cavity == .none && s.dockIdleShrinkMode != .off

        if isShrunk {
            let hasBadge = isThinking || !ai.activeMessages(in: store).isEmpty || !s.tempAIDrafts.isEmpty
            return NSSize(width: hasBadge ? 148 : 122, height: 40)
        }

        let chipExtra: CGFloat = ai.hasMountedChips
            ? ((!ai.mountedImages.isEmpty || !ai.mountedFiles.isEmpty || !(ai.mountedSelectionText ?? "").isEmpty) ? 78 : 40)
            : 0
        if ai.cavity != .none {
            let w = s.dockSizePreset.expandedWidth
            let h: CGFloat
            switch ai.cavity {
            case .slash: h = 404
            case .model: h = 480
            case .mention: h = 476
            case .vault: h = 490
            case .context: h = 486
            case .chat: h = ai.isRenamingSave ? 516 : 504
            case .none: h = 56
            }
            return NSSize(width: w, height: h + chipExtra)
        }

        return NSSize(width: s.dockSizePreset.restingWidth, height: 56 + chipExtra)
    }

    private func visibleCardScreenRect(forOrigin origin: NSPoint, panelSize: NSSize) -> NSRect {
        let card = currentVisibleCardSize()
        let xOffset = (panelSize.width - card.width) / 2.0
        return NSRect(
            x: origin.x + xOffset,
            y: origin.y + Self.bottomCanvasPadding,
            width: card.width,
            height: card.height
        )
    }

    private func clampOrigin(
        _ origin: NSPoint,
        for panelSize: NSSize,
        on screen: NSScreen,
        edgeSnap: HorizontalEdgeSnap?
    ) -> NSPoint {
        let vis = screen.visibleFrame
        let card = currentVisibleCardSize()
        let xOffset = (panelSize.width - card.width) / 2.0
        let margin = Self.screenEdgeMargin

        // Horizontal clamping on VISIBLE card (with optional sticky left/right edge pinning!)
        var cardMinX: CGFloat
        switch edgeSnap {
        case .left:
            cardMinX = vis.minX + margin
        case .right:
            cardMinX = vis.maxX - margin - card.width
        case nil:
            cardMinX = origin.x + xOffset
        }

        let minAllowedCardX = vis.minX + margin
        let maxAllowedCardX = max(minAllowedCardX, vis.maxX - margin - card.width)
        cardMinX = min(max(cardMinX, minAllowedCardX), maxAllowedCardX)

        // Vertical clamping on VISIBLE card (allows dragging all the way from bottom dock to right under menu bar!)
        var cardMinY = origin.y + Self.bottomCanvasPadding
        let minAllowedCardY = vis.minY + margin
        let maxAllowedCardY = max(minAllowedCardY, vis.maxY - margin - card.height)
        cardMinY = min(max(cardMinY, minAllowedCardY), maxAllowedCardY)

        return NSPoint(
            x: round(cardMinX - xOffset),
            y: round(cardMinY - Self.bottomCanvasPadding)
        )
    }

    private func adjustVisibleDockWithinScreen(animated: Bool) {
        guard let panel = aiPanel, panel.isVisible, hasCustomDraggedPosition else { return }
        let cardRect = visibleCardScreenRect(forOrigin: panel.frame.origin, panelSize: panel.frame.size)
        let centerPt = NSPoint(x: cardRect.midX, y: cardRect.midY)
        let screen = screenContaining(point: centerPt)
        let targetOrigin = clampOrigin(panel.frame.origin, for: panel.frame.size, on: screen, edgeSnap: horizontalEdgeSnap)

        guard abs(targetOrigin.x - panel.frame.origin.x) > 0.5 || abs(targetOrigin.y - panel.frame.origin.y) > 0.5 else {
            return
        }

        let targetFrame = NSRect(origin: targetOrigin, size: panel.frame.size)
        if animated {
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = 0.24
                ctx.timingFunction = CAMediaTimingFunction(name: .easeOut)
                panel.animator().setFrame(targetFrame, display: true)
            }
        } else {
            panel.setFrame(targetFrame, display: true)
        }
    }

    // MARK: - Global Bottom-Center AI Dock

    func toggleGlobalAI() {
        guard let store, let ai, store.settings.aiEnabled else { return }
        if aiPanel?.isVisible == true && ai.panelMode != .collapsed {
            if ai.isIdleShrunk {
                ai.wakeFromIdleShrink(store: store, focusInput: true)
            } else {
                ai.hideDockSafely(store: store)
                hideAIPanel()
            }
        } else {
            ai.openFreshRestingDock()
            presentAIPanel()
        }
    }

    func showAIPanelIfNeeded() {
        presentAIPanel()
    }

    func focusAIPanel() {
        aiPanel?.orderFrontRegardless()
        aiPanel?.makeKey()
    }

    private func canvasSize() -> NSSize {
        let maxW = (store?.settings.dockSizePreset.expandedWidth ?? 640) + 96
        return NSSize(width: maxW, height: Self.canvasHeight)
    }

    private func ensureAIPanel() {
        guard aiPanel == nil, let store, let ai else { return }
        let size = canvasSize()
        let panel = KeyableFloatingPanel(
            contentRect: NSRect(origin: .zero, size: size),
            styleMask: [.borderless, .nonactivatingPanel, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        panel.level = .floating
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.hidesOnDeactivate = false
        panel.becomesKeyOnlyIfNeeded = false
        panel.isMovableByWindowBackground = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]

        let root = AnyView(
            GlobalBottomAIDockView(onClose: { [weak self] in
                guard let self, let store = self.store else { return }
                self.ai?.hideDockSafely(store: store)
                self.hideAIPanel()
            })
            .environmentObject(store)
            .environmentObject(ai)
        )
        let hosting = NSHostingView(rootView: root)
        hosting.wantsLayer = true
        hosting.layer?.backgroundColor = NSColor.clear.cgColor
        panel.contentView = hosting
        self.aiPanel = panel
        syncPanelAppearance(store.settings.appearance, dockGlassMaterial: store.settings.dockGlassMaterial)
        installOutsideClickObservers(for: panel)
        // Pre-warm the single reusable WebKit chat engine so expanding the chat drawer is 0ms instant!
        _ = AIChatWebViewPool.shared.ensurePrepared()
    }

    private func installOutsideClickObservers(for panel: KeyableFloatingPanel) {
        if let obs = resignKeyObserver { NotificationCenter.default.removeObserver(obs) }
        if let local = localMouseMonitor { NSEvent.removeMonitor(local) }
        if let keyMon = localKeyMonitor { NSEvent.removeMonitor(keyMon) }
        if let global = globalMouseMonitor { NSEvent.removeMonitor(global) }

        // 0. Intercept Cmd+V strictly when AI dock is key AND clipboard carries an image (with no plain text),
        //    so pasting screenshots directly into the AI input works effortlessly without affecting text paste!
        localKeyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self,
                  let panel = self.aiPanel,
                  panel.isVisible,
                  panel.isKeyWindow,
                  let store = self.store,
                  let ai = self.ai else { return event }
            let mods = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
            if mods == .command, event.charactersIgnoringModifiers?.lowercased() == "v" {
                let pb = NSPasteboard.general
                let hasPlainText = !(pb.string(forType: .string)?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true)
                if !hasPlainText, NSImage(pasteboard: pb) != nil {
                    Task { @MainActor in
                        _ = ai.attachImageFromClipboardIfPresent(store: store)
                    }
                    return nil
                }
            }
            return event
        }

        // 1. Whenever user clicks another app or Looma's main window, the floating panel resigns key
        resignKeyObserver = NotificationCenter.default.addObserver(
            forName: NSWindow.didResignKeyNotification,
            object: panel,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self, let store = self.store, let ai = self.ai else { return }
                ai.collapseCavityOnOutsideClick(store: store)
            }
        }

        // 2. Backup local monitor (catches clicks on Looma main window even if panel wasn't key)
        localMouseMonitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] event in
            guard let self, let panel = self.aiPanel, panel.isVisible else { return event }
            if event.window !== panel {
                Task { @MainActor [weak self] in
                    guard let self, let store = self.store, let ai = self.ai else { return }
                    ai.collapseCavityOnOutsideClick(store: store)
                }
            }
            return event
        }

        // 3. Backup global monitor (catches clicks in other apps / desktop outside the visible dock card)
        globalMouseMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self, let panel = self.aiPanel, panel.isVisible,
                      let store = self.store, let ai = self.ai else { return }
                let clickPt = NSEvent.mouseLocation
                let visibleCard = self.visibleCardScreenRect(forOrigin: panel.frame.origin, panelSize: panel.frame.size)
                if !visibleCard.insetBy(dx: -16, dy: -16).contains(clickPt) {
                    ai.collapseCavityOnOutsideClick(store: store)
                }
            }
        }
    }

    private func targetCenteredAIFrame() -> NSRect {
        let size = canvasSize()
        let screen = activeScreen()
        let vis = screen.visibleFrame
        let bottomMargin = CGFloat(store?.settings.dockBottomMargin ?? 24)
        let x = round(vis.midX - size.width / 2.0)
        let y = round(vis.minY + max(0, bottomMargin - Self.bottomCanvasPadding))
        return NSRect(x: x, y: y, width: size.width, height: size.height)
    }

    private func repositionAIPanelIfVisible(preserveCustomPosition: Bool = false) {
        guard let panel = aiPanel, panel.isVisible else { return }
        let newSize = canvasSize()
        if preserveCustomPosition && hasCustomDraggedPosition {
            let old = panel.frame
            let rawOrigin = NSPoint(x: round(old.midX - newSize.width / 2.0), y: old.origin.y)
            let screen = screenContaining(point: NSPoint(x: old.midX, y: old.minY + 40))
            let clamped = clampOrigin(rawOrigin, for: newSize, on: screen, edgeSnap: horizontalEdgeSnap)
            panel.setFrame(NSRect(origin: clamped, size: newSize), display: true)
        } else {
            panel.setFrame(targetCenteredAIFrame(), display: true)
        }
    }

    private func presentAIPanel() {
        guard let store, let ai, store.settings.aiEnabled else { return }
        hideWorkItem?.cancel()
        hideWorkItem = nil

        ensureAIPanel()
        guard let panel = aiPanel else { return }

        if !hasCustomDraggedPosition {
            let target = targetCenteredAIFrame()
            if panel.frame != target {
                panel.setFrame(target, display: false)
            }
        } else {
            let cardRect = visibleCardScreenRect(forOrigin: panel.frame.origin, panelSize: panel.frame.size)
            let onScreen = NSScreen.screens.contains { $0.visibleFrame.intersects(cardRect) }
            if !onScreen {
                hasCustomDraggedPosition = false
                horizontalEdgeSnap = nil
                panel.setFrame(targetCenteredAIFrame(), display: false)
            } else {
                adjustVisibleDockWithinScreen(animated: false)
            }
        }

        if !panel.isVisible {
            ai.isDockPresented = false
            panel.alphaValue = 1.0
            panel.orderFrontRegardless()
            panel.makeKey()

            DispatchQueue.main.async {
                withAnimation(store.settings.dockAnimationStyle.morphSpring) {
                    ai.isDockPresented = true
                }
            }
        } else if !ai.isDockPresented {
            panel.orderFrontRegardless()
            panel.makeKey()
            withAnimation(store.settings.dockAnimationStyle.morphSpring) {
                ai.isDockPresented = true
            }
        }
    }

    func hideAIPanel() {
        guard let panel = aiPanel, panel.isVisible, let ai else { return }
        hideWorkItem?.cancel()

        withAnimation(.spring(response: 0.22, dampingFraction: 0.90)) {
            ai.isDockPresented = false
        }

        let work = DispatchWorkItem { [weak self, weak panel] in
            Task { @MainActor in
                guard let self, let panel, self.ai?.panelMode == .collapsed else { return }
                panel.orderOut(nil)
            }
        }
        hideWorkItem = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.22, execute: work)
    }

    // MARK: - Global Cross-App Selection-to-AI Trigger

    func triggerGlobalSelectionAI() {
        guard let store, let ai, store.settings.aiEnabled else { return }
        Task { @MainActor in
            let captured = await GlobalSelectionCaptureService.captureFocusedSelection()
            if let text = captured.text, !text.isEmpty {
                ai.attachSelectedTextAndOpen(text: text, sourceApp: captured.sourceAppName, store: store)
            } else {
                // Open AI dock cleanly and inform user if Accessibility permission or selection is needed
                ai.openFreshRestingDock()
                self.showAIPanelIfNeeded()
                self.focusAIPanel()
                if captured.needsAccessibilityHint {
                    ai.showDockNotice("跨应用划词需开启「系统设置 → 辅助功能」权限（也可直接 ⌘V 粘贴文本/图片）", canUndo: false)
                } else {
                    ai.showDockNotice("未检测到选中文本，请先划选文字再按快捷键", canUndo: false)
                }
            }
        }
    }

    // MARK: - Global Quick Capture Panel

    func toggleGlobalQuickCapture() {
        guard let store, let ai else { return }
        if capturePanel?.isVisible == true {
            hideCapturePanel()
            return
        }

        if capturePanel == nil {
            let panel = KeyableFloatingPanel(
                contentRect: NSRect(x: 0, y: 0, width: 600, height: 136),
                styleMask: [.borderless, .nonactivatingPanel, .fullSizeContentView],
                backing: .buffered,
                defer: false
            )
            panel.level = .floating
            panel.isOpaque = false
            panel.backgroundColor = .clear
            panel.hasShadow = false
            panel.hidesOnDeactivate = false
            panel.becomesKeyOnlyIfNeeded = false
            panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]

            let root = AnyView(
                GlobalQuickCapturePanelView(onClose: { [weak self] in
                    self?.hideCapturePanel()
                })
                .environmentObject(store)
                .environmentObject(ai)
            )
            let hosting = NSHostingView(rootView: root)
            panel.contentView = hosting
            self.capturePanel = panel
            syncPanelAppearance(store.settings.appearance, dockGlassMaterial: store.settings.dockGlassMaterial)
        }

        guard let panel = capturePanel else { return }
        let screen = activeScreen()
        let vis = screen.visibleFrame
        let width: CGFloat = 600
        let height: CGFloat = 136
        let x = round(vis.midX - width / 2.0)
        let y = round(vis.maxY - height - 110.0)
        let targetFrame = NSRect(x: x, y: y, width: width, height: height)

        panel.setFrame(NSRect(x: x, y: y + 10, width: width, height: height), display: false)
        panel.alphaValue = 0.0
        panel.orderFrontRegardless()
        panel.makeKey()

        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.18
            ctx.timingFunction = CAMediaTimingFunction(name: .easeOut)
            panel.animator().setFrame(targetFrame, display: true)
            panel.animator().alphaValue = 1.0
        }
    }

    func hideCapturePanel() {
        guard let panel = capturePanel, panel.isVisible else { return }
        NSAnimationContext.runAnimationGroup({ ctx in
            ctx.duration = 0.14
            panel.animator().alphaValue = 0.0
        }, completionHandler: {
            Task { @MainActor in
                panel.orderOut(nil)
            }
        })
    }

    /// Synchronously dismisses transient Looma floating overlays (AI Dock & Quick Capture)
    /// right before capturing the screen so nothing obstructs drag selection or leaks into the shot.
    func hideAllOverlaysImmediately() {
        hideWorkItem?.cancel()
        hideWorkItem = nil
        if let panel = aiPanel, panel.isVisible {
            panel.orderOut(nil)
            ai?.isDockPresented = false
            ai?.panelMode = .collapsed
            ai?.cavity = .none
        }
        if let cap = capturePanel, cap.isVisible {
            cap.orderOut(nil)
        }
    }

    // MARK: - Helpers

    private func activeScreen() -> NSScreen {
        screenContaining(point: NSEvent.mouseLocation)
    }

    private func screenContaining(point: NSPoint) -> NSScreen {
        if let screen = NSScreen.screens.first(where: { NSMouseInRect(point, $0.frame, false) }) {
            return screen
        }
        return NSScreen.main ?? NSScreen.screens.first!
    }

    private func syncPanelAppearance(_ appearance: AppAppearance, dockGlassMaterial: DockGlassMaterial) {
        let generalNSApp: NSAppearance?
        switch appearance {
        case .system: generalNSApp = nil
        case .light: generalNSApp = NSAppearance(named: .aqua)
        case .dark: generalNSApp = NSAppearance(named: .darkAqua)
        }
        aiPanel?.appearance = (dockGlassMaterial == .crystalDark)
            ? NSAppearance(named: .darkAqua)
            : generalNSApp
        capturePanel?.appearance = generalNSApp
    }
}
