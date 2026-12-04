import SwiftUI
import AppKit
import CoreGraphics
import ScreenCaptureKit
import UniformTypeIdentifiers

// MARK: - AppKit Cursor-Locked Hosting View (Keeps Crosshair 100% Rock-Solid on Mouse Move!)

final class CursorControlledHostingView<Content: View>: NSHostingView<Content> {
    var desiredCursor: NSCursor = .crosshair {
        didSet {
            guard desiredCursor !== oldValue else { return }
            window?.invalidateCursorRects(for: self)
            if !isPointerOverUI {
                desiredCursor.set()
            }
        }
    }

    var isPointerOverUI: Bool = false {
        didSet {
            guard isPointerOverUI != oldValue else { return }
            window?.invalidateCursorRects(for: self)
            (isPointerOverUI ? NSCursor.arrow : desiredCursor).set()
        }
    }

    private var cursorTrackingArea: NSTrackingArea?

    override func resetCursorRects() {
        super.resetCursorRects()
        discardCursorRects()
        addCursorRect(bounds, cursor: isPointerOverUI ? .arrow : desiredCursor)
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let existing = cursorTrackingArea {
            removeTrackingArea(existing)
        }
        let area = NSTrackingArea(
            rect: bounds,
            options: [.cursorUpdate, .mouseEnteredAndExited, .mouseMoved, .activeAlways, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        cursorTrackingArea = area
    }

    override func cursorUpdate(with event: NSEvent) {
        (isPointerOverUI ? NSCursor.arrow : desiredCursor).set()
    }

    override func mouseEntered(with event: NSEvent) {
        super.mouseEntered(with: event)
        (isPointerOverUI ? NSCursor.arrow : desiredCursor).set()
    }

    override func mouseMoved(with event: NSEvent) {
        super.mouseMoved(with: event)
        (isPointerOverUI ? NSCursor.arrow : desiredCursor).set()
    }
}

// MARK: - Native Borderless Fullscreen Panel with Reliable AppKit Key Handling

final class KeyHandlingCapturePanel: NSPanel {
    var onCancelRequested: (() -> Void)?

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }

    override func cancelOperation(_ sender: Any?) {
        onCancelRequested?()
    }

    override func keyDown(with event: NSEvent) {
        if event.keyCode == 53 { // Escape
            onCancelRequested?()
            return
        }
        super.keyDown(with: event)
    }
}

// MARK: - Observable Session State for In-Place Locked Screenshot & Annotation

enum ScreenCaptureTargetMode: String, CaseIterable, Identifiable {
    case region
    case window
    case fullScreen

    var id: String { rawValue }

    var label: String {
        switch self {
        case .region: return "框选区域"
        case .window: return "应用窗口"
        case .fullScreen: return "全屏截图"
        }
    }

    var icon: String {
        switch self {
        case .region: return "rectangle.dashed"
        case .window: return "macwindow"
        case .fullScreen: return "display"
        }
    }
}

enum DirectCaptureMode: Equatable {
    case interactive
    case askAI
    case extractOCR
    case ocrToAIInput
    case translateInAI
    case pinToScreen

    var shortBadgeText: String {
        switch self {
        case .interactive: return "Esc 取消"
        case .askAI: return "截图问 AI"
        case .extractOCR: return "离线提字"
        case .ocrToAIInput: return "提字入 AI"
        case .translateInAI: return "截图翻译"
        case .pinToScreen: return "钉在桌面"
        }
    }

    var instructionText: String {
        switch self {
        case .interactive:
            return "拖拽框选区域 · 释放后原地锁定并呼出快捷工具栏 · Esc 取消"
        case .askAI:
            return "拖拽框选区域 · 释放后直接带图回到 AI 输入框 · Esc 取消"
        case .extractOCR:
            return "拖拽框选区域 · 释放后离线 OCR 提字并自动复制 · Esc 取消"
        case .ocrToAIInput:
            return "拖拽框选区域 · 释放后离线提字并直接填入 AI 聊天框 · Esc 取消"
        case .translateInAI:
            return "拖拽框选区域 · 释放后直接回到 AI 聊天框自动翻译 · Esc 取消"
        case .pinToScreen:
            return "拖拽框选区域 · 释放后按 1:1 原尺寸钉在桌面置顶对照 · Esc 取消"
        }
    }

    var instructionIcon: String {
        switch self {
        case .interactive: return "crop"
        case .askAI: return "sparkles"
        case .extractOCR: return "text.viewfinder"
        case .ocrToAIInput: return "text.viewfinder"
        case .translateInAI: return "translate"
        case .pinToScreen: return "pin.fill"
        }
    }
}

@MainActor
final class LiveCaptureSessionState: ObservableObject {
    @Published var targetMode: ScreenCaptureTargetMode = .region
    @Published var selectionRect: CGRect? = nil
    @Published var hoveredWindowId: CGWindowID? = nil
    @Published var selectedWindowId: CGWindowID? = nil
    @Published var isLocked: Bool = false
    @Published var selectedTool: ScreenshotTool? = nil
    @Published var selectedColor: ScreenshotAnnotationColor = .crimson
    @Published var selectedStroke: ScreenshotStrokePreset = .medium

    @Published var annotations: [ScreenshotAnnotation] = []
    @Published var redoStack: [ScreenshotAnnotation] = []
    @Published var activeDraft: ScreenshotAnnotation? = nil

    // Inline text annotation inside the locked selection
    @Published var pendingTextOrigin: CGPoint? = nil
    @Published var pendingTextDraft: String = ""

    // Dedicated unoccluded single-window CGImage fetched via SCContentFilter(desktopIndependentWindow:)
    @Published var dedicatedWindowImage: CGImage? = nil

    var onFinish: ((ScreenshotOutputAction, Data?) -> Void)?
    var onFinishCGImage: ((ScreenshotOutputAction, CGImage?, [ScreenshotAnnotation], CGWindowID?) -> Void)?
    var onRequestSaveAs: ((Data?) -> Void)?
    var onRequestSaveAsCGImage: ((CGImage?, [ScreenshotAnnotation], CGWindowID?) -> Void)?
    var onSelectDedicatedWindow: ((CGWindowID) -> Void)?
    var onDesiredCursorChanged: ((NSCursor) -> Void)?
    var onToolbarHoverChanged: ((Bool) -> Void)?

    let fullCGImage: CGImage
    let fullNSImage: NSImage
    let overlaySize: CGSize
    let screenFrame: NSRect
    let dockBottomInset: CGFloat
    let backingScale: CGFloat
    let directMode: DirectCaptureMode
    let availableWindows: [SelectableCaptureWindow]

    init(
        fullCGImage: CGImage,
        overlaySize: CGSize,
        screenFrame: NSRect = .zero,
        dockBottomInset: CGFloat = 0,
        backingScale: CGFloat,
        directMode: DirectCaptureMode = .interactive,
        availableWindows: [SelectableCaptureWindow] = [],
        initialTargetMode: ScreenCaptureTargetMode = .region,
        initialSelectionRect: CGRect? = nil,
        initialLocked: Bool = false,
        initialTool: ScreenshotTool? = nil,
        initialAnnotations: [ScreenshotAnnotation] = []
    ) {
        self.fullCGImage = fullCGImage
        self.fullNSImage = NSImage(cgImage: fullCGImage, size: overlaySize)
        self.overlaySize = overlaySize
        self.screenFrame = screenFrame == .zero ? NSRect(origin: .zero, size: overlaySize) : screenFrame
        self.dockBottomInset = max(0, dockBottomInset)
        self.backingScale = max(1.0, backingScale)
        self.directMode = directMode
        self.availableWindows = availableWindows
        self.targetMode = initialTargetMode
        self.selectionRect = initialSelectionRect
        self.isLocked = initialLocked
        self.selectedTool = initialTool
        self.annotations = initialAnnotations
    }

    var hoveredWindow: SelectableCaptureWindow? {
        guard let id = hoveredWindowId else { return nil }
        return availableWindows.first(where: { $0.id == id })
    }

    var activeDisplayCutout: CGRect? {
        if let rect = selectionRect { return rect }
        if targetMode == .window, let hovered = hoveredWindow {
            return hovered.overlayRect
        }
        return nil
    }

    func switchTargetMode(_ newMode: ScreenCaptureTargetMode) {
        targetMode = newMode
        selectedTool = nil
        dedicatedWindowImage = nil
        cancelPendingText()

        switch newMode {
        case .region:
            selectedWindowId = nil
            hoveredWindowId = nil
            selectionRect = nil
            isLocked = false

        case .window:
            selectedWindowId = nil
            selectionRect = nil
            isLocked = false
            hoveredWindowId = availableWindows.first?.id

        case .fullScreen:
            selectedWindowId = nil
            hoveredWindowId = nil
            selectionRect = CGRect(origin: .zero, size: overlaySize)
            completeSelectionOrLock()
        }
    }

    func selectWindowAndLock(_ win: SelectableCaptureWindow) {
        targetMode = .window
        selectedWindowId = win.id
        hoveredWindowId = nil
        dedicatedWindowImage = nil
        selectionRect = win.overlayRect
        onSelectDedicatedWindow?(win.id)
        completeSelectionOrLock()
    }

    func unlockForReselect() {
        clearAnnotations()
        selectedTool = nil
        selectedWindowId = nil
        dedicatedWindowImage = nil
        hoveredWindowId = targetMode == .window ? availableWindows.first?.id : nil
        selectionRect = nil
        isLocked = false
        if targetMode == .fullScreen {
            targetMode = .region
        }
    }

    func completeSelectionOrLock() {
        guard let rect = selectionRect, rect.width >= 10, rect.height >= 10 else {
            if !isLocked { selectionRect = nil }
            return
        }
        switch directMode {
        case .interactive:
            isLocked = true
        case .askAI:
            finish(.askAI)
        case .extractOCR:
            finish(.extractOCR)
        case .ocrToAIInput:
            finish(.ocrToAIInput)
        case .translateInAI:
            finish(.translateInAI)
        case .pinToScreen:
            finish(.pinToScreen(currentAppKitSelectionFrame()))
        }
    }

    func currentAppKitSelectionFrame() -> NSRect? {
        guard let rect = selectionRect, rect.width >= 10, rect.height >= 10 else { return nil }
        return ScreenRecordingGeometry.appKitWindowFrame(forOverlayRect: rect, onScreenFrame: screenFrame)
    }

    var isEditingText: Bool {
        pendingTextOrigin != nil
    }

    var selectionPixelSize: (w: Int, h: Int) {
        guard let rect = selectionRect, overlaySize.width > 0, overlaySize.height > 0 else {
            return (0, 0)
        }
        let pxW = Int(round((rect.width / overlaySize.width) * CGFloat(fullCGImage.width)))
        let pxH = Int(round((rect.height / overlaySize.height) * CGFloat(fullCGImage.height)))
        return (max(1, pxW), max(1, pxH))
    }

    func normalizedSelectionRect() -> CGRect? {
        guard let rect = selectionRect,
              overlaySize.width > 1,
              overlaySize.height > 1,
              rect.width >= 4,
              rect.height >= 4 else {
            return nil
        }
        return CGRect(
            x: max(0, min(1, rect.minX / overlaySize.width)),
            y: max(0, min(1, rect.minY / overlaySize.height)),
            width: max(0.001, min(1, rect.width / overlaySize.width)),
            height: max(0.001, min(1, rect.height / overlaySize.height))
        )
    }

    func croppedCGImage() -> CGImage? {
        if targetMode == .window, selectedWindowId != nil, let winCG = dedicatedWindowImage {
            return winCG
        }
        guard let norm = normalizedSelectionRect() else { return nil }
        return ScreenshotAnnotationRenderer.cropCGImage(fullCGImage, normalizedRect: norm)
    }

    func renderFinalPNGData() -> Data? {
        commitPendingText()
        guard let cropped = croppedCGImage() else { return nil }
        return ScreenshotAnnotationRenderer.renderPNGData(baseImage: cropped, annotations: annotations)
    }

    func commitPendingText() {
        guard let origin = pendingTextOrigin else { return }
        let trimmed = pendingTextDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty {
            annotations.append(
                ScreenshotAnnotation(
                    kind: .text(origin: origin, content: trimmed),
                    color: selectedColor,
                    stroke: selectedStroke
                )
            )
            redoStack.removeAll()
        }
        pendingTextOrigin = nil
        pendingTextDraft = ""
    }

    func cancelPendingText() {
        pendingTextOrigin = nil
        pendingTextDraft = ""
    }

    func undoAnnotation() {
        guard let last = annotations.popLast() else { return }
        redoStack.append(last)
    }

    func redoAnnotation() {
        guard let next = redoStack.popLast() else { return }
        annotations.append(next)
    }

    func clearAnnotations() {
        guard !annotations.isEmpty else { return }
        annotations.removeAll()
        redoStack.removeAll()
        activeDraft = nil
        cancelPendingText()
    }

    func finish(_ action: ScreenshotOutputAction) {
        if case .cancel = action {
            onFinish?(.cancel, nil)
            return
        }
        commitPendingText()
        let activeWindowId = (targetMode == .window) ? selectedWindowId : nil
        if let asyncFinish = onFinishCGImage {
            asyncFinish(action, croppedCGImage(), annotations, activeWindowId)
            return
        }
        let data = renderFinalPNGData()
        onFinish?(action, data)
    }

    func triggerSaveAs() {
        commitPendingText()
        let activeWindowId = (targetMode == .window) ? selectedWindowId : nil
        if let asyncSaveAs = onRequestSaveAsCGImage {
            asyncSaveAs(croppedCGImage(), annotations, activeWindowId)
            return
        }
        let data = renderFinalPNGData()
        onRequestSaveAs?(data)
    }

    func handleEscapeKey() {
        if isEditingText {
            cancelPendingText()
            return
        }
        if activeDraft != nil {
            activeDraft = nil
            return
        }
        finish(.cancel)
    }

    func handleReturnKey() {
        if isEditingText {
            commitPendingText()
            return
        }
        guard isLocked, selectionRect != nil else { return }
        finish(.copyToClipboard)
    }
}

// MARK: - In-Place Fullscreen Capture Controller (ScreenCaptureKit + Borderless Overlay)

@MainActor
final class LiveScreenCaptureController {
    static let shared = LiveScreenCaptureController()

    private var panel: KeyHandlingCapturePanel?
    private var keyMonitor: Any?
    private var session: LiveCaptureSessionState?
    private var activeCompletion: ((ScreenshotOutputAction, Data?) -> Void)?
    private var capturedSCWindowsById: [CGWindowID: SCWindow] = [:]
    private var currentBackingScale: CGFloat = 2.0

    var isPresenting: Bool {
        panel != nil
    }

    enum CaptureLaunchError: LocalizedError {
        case permissionDenied
        case noDisplayAvailable
        case captureFailed(String)

        var errorDescription: String? {
            switch self {
            case .permissionDenied:
                return "尚未获得 macOS「屏幕录制」权限，系统会限制截图仅显示桌面壁纸。"
            case .noDisplayAvailable:
                return "未检测到可截取的显示器。"
            case .captureFailed(let detail):
                return "屏幕画面采集失败：\(detail)"
            }
        }
    }

    /// Captures the active screen under the cursor using ScreenCaptureKit and presents a
    /// WeChat / Snipaste-style in-place locked selection + floating toolbar overlay.
    func startCapture(
        appearance: AppAppearance,
        directMode: DirectCaptureMode = .interactive,
        onComplete: @escaping (ScreenshotOutputAction, Data?) -> Void
    ) async throws {
        // Prevent overlapping capture sessions
        if isPresenting {
            dismiss(invokeCancel: false)
        }

        // 1. Verify macOS Screen Recording TCC permission BEFORE capturing
        guard CGPreflightScreenCaptureAccess() else {
            _ = CGRequestScreenCaptureAccess()
            throw CaptureLaunchError.permissionDenied
        }

        // 2. Locate exact screen under mouse cursor
        let mouseLoc = NSEvent.mouseLocation
        guard let targetScreen = NSScreen.screens.first(where: { NSMouseInRect(mouseLoc, $0.frame, false) })
                ?? NSScreen.main
                ?? NSScreen.screens.first else {
            throw CaptureLaunchError.noDisplayAvailable
        }

        let screenFrame = targetScreen.frame
        let dockBottomInset = max(0, targetScreen.visibleFrame.minY - screenFrame.minY)
        let scale = max(1.0, targetScreen.backingScaleFactor)
        let targetDisplayID = (targetScreen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)
            .map { CGDirectDisplayID($0.uint32Value) }

        // 3. Capture native Retina display image + visible app windows in ONE ScreenCaptureKit snapshot
        let cgImage: CGImage
        let windowList: [SelectableCaptureWindow]
        var scWindowMap: [CGWindowID: SCWindow] = [:]
        do {
            let ownPID = ProcessInfo.processInfo.processIdentifier
            let shareable = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
            guard let scDisplay = shareable.displays.first(where: { $0.displayID == targetDisplayID })
                    ?? shareable.displays.first else {
                throw CaptureLaunchError.noDisplayAvailable
            }

            let filter = SCContentFilter(display: scDisplay, excludingWindows: [])
            let config = SCStreamConfiguration()
            config.width = max(1, Int(round(screenFrame.width * scale)))
            config.height = max(1, Int(round(screenFrame.height * scale)))
            config.showsCursor = false
            config.capturesAudio = false
            config.scalesToFit = false

            cgImage = try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: config)

            let excludedApps: Set<String> = ["Window Server", "Dock", "Control Center", "Notification Center"]
            var collected: [SelectableCaptureWindow] = []
            for win in shareable.windows {
                guard win.isOnScreen, win.windowLayer == 0 else { continue }
                guard let app = win.owningApplication, app.processID != ownPID else { continue }
                guard !excludedApps.contains(app.applicationName) else { continue }
                guard let localRect = ScreenRecordingGeometry.windowRectInDisplayOverlay(
                    scWindowFrame: win.frame,
                    scDisplayFrame: scDisplay.frame
                ) else { continue }
                guard localRect.width >= 90, localRect.height >= 60 else { continue }
                scWindowMap[win.windowID] = win
                collected.append(SelectableCaptureWindow(
                    id: win.windowID,
                    appName: app.applicationName,
                    windowTitle: win.title ?? "",
                    overlayRect: localRect
                ))
            }
            windowList = Array(collected.prefix(16))
        } catch let err as CaptureLaunchError {
            throw err
        } catch {
            let msg = error.localizedDescription
            if msg.localizedCaseInsensitiveContains("declined") || msg.localizedCaseInsensitiveContains("tcc") || msg.localizedCaseInsensitiveContains("permission") {
                throw CaptureLaunchError.permissionDenied
            }
            throw CaptureLaunchError.captureFailed(msg)
        }

        self.capturedSCWindowsById = scWindowMap
        self.currentBackingScale = scale

        // 4. Present 1:1 borderless fullscreen overlay directly over the captured display
        presentOverlay(
            cgImage: cgImage,
            screenFrame: screenFrame,
            dockBottomInset: dockBottomInset,
            backingScale: scale,
            appearance: appearance,
            directMode: directMode,
            availableWindows: windowList,
            onComplete: onComplete
        )
    }

    /// Captures a single app window cleanly via `SCContentFilter(desktopIndependentWindow:)`
    /// so overlapping windows NEVER bleed into the window screenshot!
    static func captureDedicatedWindowImage(scWindow: SCWindow, scale: CGFloat) async -> CGImage? {
        let filter = SCContentFilter(desktopIndependentWindow: scWindow)
        let config = SCStreamConfiguration()
        config.width = max(1, Int(round(scWindow.frame.width * max(1.0, scale))))
        config.height = max(1, Int(round(scWindow.frame.height * max(1.0, scale))))
        config.showsCursor = false
        config.capturesAudio = false
        config.scalesToFit = true
        return try? await SCScreenshotManager.captureImage(contentFilter: filter, configuration: config)
    }

    private func presentOverlay(
        cgImage: CGImage,
        screenFrame: NSRect,
        dockBottomInset: CGFloat,
        backingScale: CGFloat,
        appearance: AppAppearance,
        directMode: DirectCaptureMode,
        availableWindows: [SelectableCaptureWindow],
        onComplete: @escaping (ScreenshotOutputAction, Data?) -> Void
    ) {
        let preservedWindows = capturedSCWindowsById
        let preservedScale = currentBackingScale
        dismiss(invokeCancel: false)
        capturedSCWindowsById = preservedWindows
        currentBackingScale = preservedScale

        let state = LiveCaptureSessionState(
            fullCGImage: cgImage,
            overlaySize: screenFrame.size,
            screenFrame: screenFrame,
            dockBottomInset: dockBottomInset,
            backingScale: backingScale,
            directMode: directMode,
            availableWindows: availableWindows
        )
        self.session = state
        self.activeCompletion = onComplete

        // Pre-fetch true single-window SCWindow image as soon as user locks a window in Window Mode
        state.onSelectDedicatedWindow = { [weak self, weak state] windowId in
            guard let self, let scWin = self.capturedSCWindowsById[windowId] else { return }
            let scale = self.currentBackingScale
            Task { @MainActor in
                if let winCG = await Self.captureDedicatedWindowImage(scWindow: scWin, scale: scale),
                   let state, state.selectedWindowId == windowId {
                    state.dedicatedWindowImage = winCG
                }
            }
        }

        state.onFinish = { [weak self] action, pngData in
            guard let self else { return }
            let completion = self.activeCompletion
            self.activeCompletion = nil
            self.dismiss(invokeCancel: false)
            completion?(action, pngData)
        }

        state.onFinishCGImage = { [weak self] action, fallbackCG, annotations, windowId in
            guard let self else { return }
            let completion = self.activeCompletion
            self.activeCompletion = nil
            let scWin = windowId.flatMap { self.capturedSCWindowsById[$0] }
            let scale = self.currentBackingScale
            let alreadyHadDedicated = (self.session?.dedicatedWindowImage != nil)
            // Dismiss fullscreen overlay IMMEDIATELY for 0ms perceived latency
            self.dismiss(invokeCancel: false)

            Task { @MainActor in
                var baseCG = fallbackCG
                if let scWin, !alreadyHadDedicated,
                   let dedicated = await Self.captureDedicatedWindowImage(scWindow: scWin, scale: scale) {
                    baseCG = dedicated
                }
                guard let resolvedBase = baseCG else {
                    completion?(action, nil)
                    return
                }
                // Composite annotations (0ms zero-copy when annotations.isEmpty!) + encode PNG OFF MainActor!
                let pngData: Data? = await Task.detached(priority: .userInitiated) {
                    guard let composited = ScreenshotAnnotationRenderer.renderCGImage(baseImage: resolvedBase, annotations: annotations) else {
                        return nil
                    }
                    return ScreenshotAnnotationRenderer.encodePNGData(from: composited)
                }.value
                completion?(action, pngData)
            }
        }

        state.onRequestSaveAsCGImage = { [weak self] fallbackCG, annotations, windowId in
            guard let self else { return }
            let completion = self.activeCompletion
            self.activeCompletion = nil
            let scWin = windowId.flatMap { self.capturedSCWindowsById[$0] }
            let scale = self.currentBackingScale
            let alreadyHadDedicated = (self.session?.dedicatedWindowImage != nil)
            // Dismiss fullscreen overlay BEFORE opening NSSavePanel so Save sheet is never obscured!
            self.dismiss(invokeCancel: false)

            Task { @MainActor in
                var baseCG = fallbackCG
                if let scWin, !alreadyHadDedicated,
                   let dedicated = await Self.captureDedicatedWindowImage(scWindow: scWin, scale: scale) {
                    baseCG = dedicated
                }
                let pngData: Data? = await Task.detached(priority: .userInitiated) {
                    guard let resolvedBase = baseCG,
                          let composited = ScreenshotAnnotationRenderer.renderCGImage(baseImage: resolvedBase, annotations: annotations) else {
                        return nil
                    }
                    return ScreenshotAnnotationRenderer.encodePNGData(from: composited)
                }.value

                let savePanel = NSSavePanel()
                savePanel.allowedContentTypes = [.png]
                let fmt = DateFormatter()
                fmt.locale = Locale(identifier: "en_US_POSIX")
                fmt.dateFormat = "yyyyMMdd-HHmmss"
                savePanel.nameFieldStringValue = "looma-shot-\(fmt.string(from: Date())).png"
                savePanel.prompt = "保存截图"
                NSApp.activate(ignoringOtherApps: true)
                savePanel.begin { response in
                    Task { @MainActor in
                        if response == .OK, let url = savePanel.url {
                            completion?(.saveAs(url), pngData)
                        } else {
                            completion?(.cancel, nil)
                        }
                    }
                }
            }
        }

        state.onRequestSaveAs = { [weak self] pngData in
            guard let self else { return }
            let completion = self.activeCompletion
            self.activeCompletion = nil
            // Dismiss fullscreen overlay BEFORE opening NSSavePanel so Save sheet is never obscured!
            self.dismiss(invokeCancel: false)

            let savePanel = NSSavePanel()
            savePanel.allowedContentTypes = [.png]
            let fmt = DateFormatter()
            fmt.locale = Locale(identifier: "en_US_POSIX")
            fmt.dateFormat = "yyyyMMdd-HHmmss"
            savePanel.nameFieldStringValue = "looma-shot-\(fmt.string(from: Date())).png"
            savePanel.prompt = "保存截图"
            NSApp.activate(ignoringOtherApps: true)
            savePanel.begin { response in
                Task { @MainActor in
                    if response == .OK, let url = savePanel.url {
                        completion?(.saveAs(url), pngData)
                    } else {
                        completion?(.cancel, nil)
                    }
                }
            }
        }

        let capturePanel = KeyHandlingCapturePanel(
            contentRect: screenFrame,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        capturePanel.level = .screenSaver
        capturePanel.isOpaque = true
        capturePanel.backgroundColor = .black
        capturePanel.hasShadow = false
        capturePanel.hidesOnDeactivate = false
        capturePanel.isMovable = false
        capturePanel.isMovableByWindowBackground = false
        capturePanel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
        capturePanel.onCancelRequested = { [weak state] in
            Task { @MainActor in
                state?.handleEscapeKey()
            }
        }

        let rootView = LiveScreenCaptureOverlayView(session: state)
            .preferredColorScheme(appearance.colorScheme)
        let hosting = CursorControlledHostingView(rootView: rootView)
        hosting.sizingOptions = []
        hosting.desiredCursor = .crosshair
        hosting.frame = NSRect(origin: .zero, size: screenFrame.size)
        capturePanel.contentView = hosting
        capturePanel.setFrame(screenFrame, display: true)

        state.onDesiredCursorChanged = { [weak hosting] cursor in
            hosting?.desiredCursor = cursor
        }
        state.onToolbarHoverChanged = { [weak hosting] hovering in
            hosting?.isPointerOverUI = hovering
        }

        self.panel = capturePanel
        installKeyboardMonitor(for: state, targetWindow: capturePanel)

        NSApp.activate(ignoringOtherApps: true)
        capturePanel.makeKeyAndOrderFront(nil)
        capturePanel.invalidateCursorRects(for: hosting)
        NSCursor.crosshair.set()
    }

    private func installKeyboardMonitor(for state: LiveCaptureSessionState, targetWindow: NSWindow) {
        if let m = keyMonitor {
            NSEvent.removeMonitor(m)
            keyMonitor = nil
        }

        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak state, weak targetWindow] event in
            guard let state, let targetWindow, targetWindow.isVisible else { return event }

            // Escape ALWAYS works regardless of SwiftUI focus state!
            if event.keyCode == 53 {
                Task { @MainActor in state.handleEscapeKey() }
                return nil
            }

            // While typing inside an inline text annotation box, let normal keys pass to the TextField
            if state.isEditingText {
                return event
            }

            // Return / Enter confirms locked selection -> Copy to Clipboard
            if event.keyCode == 36 || event.keyCode == 76 {
                if state.isLocked && state.selectionRect != nil {
                    Task { @MainActor in state.handleReturnKey() }
                    return nil
                }
                return event
            }

            let mods = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
            let chars = event.charactersIgnoringModifiers?.lowercased() ?? ""

            if mods == [.command] {
                switch chars {
                case "c":
                    if state.isLocked && state.selectionRect != nil {
                        Task { @MainActor in state.finish(.copyToClipboard) }
                        return nil
                    }
                case "s":
                    if state.isLocked && state.selectionRect != nil {
                        Task { @MainActor in state.finish(.saveToDefaultFolder) }
                        return nil
                    }
                case "z":
                    if state.isLocked {
                        Task { @MainActor in state.undoAnnotation() }
                        return nil
                    }
                default:
                    break
                }
            } else if mods == [.command, .shift], chars == "z" {
                if state.isLocked {
                    Task { @MainActor in state.redoAnnotation() }
                    return nil
                }
            }

            return event
        }
    }

    func dismiss(invokeCancel: Bool = false) {
        if let m = keyMonitor {
            NSEvent.removeMonitor(m)
            keyMonitor = nil
        }
        panel?.orderOut(nil)
        panel?.close()
        panel = nil
        session = nil
        capturedSCWindowsById = [:]
        NSCursor.arrow.set()

        if invokeCancel, let completion = activeCompletion {
            activeCompletion = nil
            completion(.cancel, nil)
        }
    }
}

// MARK: - SwiftUI In-Place Locked Screenshot Overlay & Fixed-Geometry Floating Toolbar

struct LiveScreenCaptureOverlayView: View {
    @ObservedObject var session: LiveCaptureSessionState

    @State private var isDraggingSelection: Bool = false
    @State private var dragMode: SelectionDragMode? = nil
    @State private var dragStartRect: CGRect = .zero
    @State private var isHoveringToolbar: Bool = false
    @State private var isHoveringTopBar: Bool = false
    @FocusState private var isTextInputFocused: Bool

    private func syncUIHover() {
        let overUI = isHoveringToolbar || isHoveringTopBar
        session.onToolbarHoverChanged?(overUI)
        if overUI {
            NSCursor.arrow.set()
        } else {
            updateCursorForState()
        }
    }

    private enum SelectionDragMode {
        case create(origin: CGPoint)
        case move
        case resizeTopLeft
        case resizeTop
        case resizeTopRight
        case resizeRight
        case resizeBottomRight
        case resizeBottom
        case resizeBottomLeft
        case resizeLeft
    }

    // Strict fixed toolbar dimensions — switching tools NEVER shifts width or height by even 1px!
    private static let primaryBarWidth: CGFloat = 684
    private static let primaryBarHeight: CGFloat = 42
    private static let subBarWidth: CGFloat = 252
    private static let subBarHeight: CGFloat = 34
    private static let toolbarGap: CGFloat = 10

    var body: some View {
        let W = session.overlaySize.width
        let H = session.overlaySize.height

        ZStack(alignment: .topLeading) {
            // 1. Frozen 1:1 full-display image (crystal sharp native Retina pixels)
            Image(nsImage: session.fullNSImage)
                .resizable()
                .interpolation(.none)
                .frame(width: W, height: H)
                .allowsHitTesting(false)

            // 2. Dimmed vignette outside selection (or hovered window preview in `.window` mode)
            SelectionDimOverlayShape(cutout: session.activeDisplayCutout)
                .fill(Color.black.opacity(0.42), style: FillStyle(eoFill: true))
                .frame(width: W, height: H)
                .allowsHitTesting(false)

            // 3. Interactive Canvas Layer (region drag, click-to-pick window, move/resize, AND in-place annotations)
            Color.clear
                .frame(width: W, height: H)
                .contentShape(Rectangle())
                .onContinuousHover { phase in
                    guard !session.isLocked, session.targetMode == .window, !isHoveringTopBar else { return }
                    switch phase {
                    case .active(let loc):
                        let pt = clampedPoint(loc)
                        if let hit = session.availableWindows.first(where: { $0.overlayRect.contains(pt) }) {
                            if session.hoveredWindowId != hit.id {
                                session.hoveredWindowId = hit.id
                            }
                        } else if session.hoveredWindowId != nil {
                            session.hoveredWindowId = nil
                        }
                    case .ended:
                        break
                    }
                }
                .gesture(
                    DragGesture(minimumDistance: 0, coordinateSpace: .local)
                        .onChanged { value in
                            handleCanvasDragChanged(value)
                        }
                        .onEnded { value in
                            handleCanvasDragEnded(value)
                        }
                )
                .simultaneousGesture(
                    TapGesture(count: 2).onEnded {
                        if session.isLocked && session.selectedTool == nil && !session.isEditingText {
                            session.finish(.copyToClipboard)
                        }
                    }
                )

            // 4. Hovered Window Highlight Border & Floating Label (only while picking a window before lock)
            if !session.isLocked && session.targetMode == .window, let hovered = session.hoveredWindow {
                let wr = hovered.overlayRect
                Rectangle()
                    .strokeBorder(Color(hex: 0x38BDF8), lineWidth: 2)
                    .frame(width: wr.width, height: wr.height)
                    .offset(x: wr.minX, y: wr.minY)
                    .shadow(color: Color(hex: 0x38BDF8).opacity(0.45), radius: 6)
                    .allowsHitTesting(false)

                let badgeX = max(14, min(W - 260, wr.minX + 10))
                let badgeY = wr.minY >= 122 ? (wr.minY - 30) : (wr.minY + 12)
                HStack(spacing: 6) {
                    Image(systemName: "macwindow")
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(Color(hex: 0x38BDF8))
                    Text(hovered.displayLabel)
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(.white)
                        .lineLimit(1)
                    Text("· 点击截取")
                        .font(.system(size: 10.5, weight: .medium))
                        .foregroundStyle(.white.opacity(0.72))
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 4)
                .background(Capsule().fill(Color(hex: 0x14171F).opacity(0.88)))
                .overlay(Capsule().strokeBorder(.white.opacity(0.18), lineWidth: 0.8))
                .offset(x: badgeX, y: max(14, min(H - 36, badgeY)))
                .allowsHitTesting(false)
            }

            // 5. Locked / Active Selection Box + Live In-Place Annotations + Outside Dimension Pill
            if let rect = session.selectionRect, rect.width >= 2, rect.height >= 2 {
                // Clipped annotation stage directly inside the locked selection rectangle!
                inPlaceAnnotationLayer(in: rect)
                    .frame(width: rect.width, height: rect.height)
                    .clipped()
                    .offset(x: rect.minX, y: rect.minY)
                    .allowsHitTesting(session.isEditingText)

                // Crisp selection border + 8 resize handles (shown when adjusting box)
                selectionBorderAndHandles(rect: rect)
                    .allowsHitTesting(false)

                // Compact live dimension badge placed OUTSIDE top-left of selection (with 1-click reselect pill!)
                dimensionBadge(for: rect, screenWidth: W, screenHeight: H)
            }

            // 6. Floating Compact Action & Annotation Toolbar (strictly Dock-safe!)
            if session.isLocked, let rect = session.selectionRect {
                floatingToolbarCluster(for: rect, screenWidth: W, screenHeight: H)
            }
        }
        .frame(width: W, height: H)
        // 7. Top Mode Switcher Bar (框选区域 / 应用窗口 / 全屏截图) — compact .overlay(alignment: .top), zero fullscreen hit trap!
        .overlay(alignment: .top) {
            if !session.isLocked && !isDraggingSelection {
                topCaptureModeSwitcher(screenWidth: W)
                    .padding(.top, 20)
            }
        }
        .onAppear {
            updateCursorForState()
        }
        .onChange(of: session.isLocked) { _, locked in
            if locked {
                isHoveringTopBar = false
                syncUIHover()
            } else {
                isHoveringToolbar = false
                syncUIHover()
            }
        }
        .onChange(of: session.targetMode) { _, _ in
            if !isHoveringTopBar && !isHoveringToolbar { updateCursorForState() }
        }
        .onChange(of: session.selectedTool) { _, _ in
            if !isHoveringToolbar && !isHoveringTopBar { updateCursorForState() }
        }
    }

    // MARK: - Top Compact 3-Mode Capture Switcher (Matches Screen Recorder UX)

    private func topCaptureModeSwitcher(screenWidth W: CGFloat) -> some View {
        VStack(spacing: 8) {
            HStack(spacing: 4) {
                ForEach(ScreenCaptureTargetMode.allCases) { mode in
                    let active = session.targetMode == mode
                    Button {
                        session.switchTargetMode(mode)
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: mode.icon)
                                .font(.system(size: 11.5, weight: .semibold))
                            Text(mode.label)
                                .font(.system(size: 12, weight: active ? .bold : .medium))
                        }
                        .foregroundStyle(active ? .white : .white.opacity(0.82))
                        .padding(.horizontal, 11)
                        .padding(.vertical, 6)
                        .background(
                            Capsule(style: .continuous)
                                .fill(active ? DS.accent : Color.clear)
                        )
                        .contentShape(Capsule())
                    }
                    .buttonStyle(.plain)
                    .pointingHand()
                }

                Rectangle().fill(.white.opacity(0.16)).frame(width: 1, height: 18).padding(.horizontal, 4)

                HStack(spacing: 4.5) {
                    Image(systemName: session.directMode.instructionIcon)
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(Color(hex: 0x38BDF8))
                    Text(session.directMode.shortBadgeText)
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(.white.opacity(0.82))
                }
                .padding(.trailing, 7)
            }
            .padding(5)
            .background(
                Capsule(style: .continuous)
                    .fill(Color(hex: 0x151822).opacity(0.92))
                    .shadow(color: .black.opacity(0.36), radius: 16, y: 5)
            )
            .overlay(Capsule().strokeBorder(.white.opacity(0.18), lineWidth: 1))
            .onHover { hovering in
                isHoveringTopBar = hovering
                syncUIHover()
            }

            if session.targetMode == .window && !session.availableWindows.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(session.availableWindows) { win in
                            let highlighted = session.hoveredWindowId == win.id || session.selectedWindowId == win.id
                            Button {
                                session.selectWindowAndLock(win)
                            } label: {
                                HStack(spacing: 5) {
                                    Image(systemName: "macwindow")
                                        .font(.system(size: 10.5))
                                    Text(win.displayLabel)
                                        .font(.system(size: 11, weight: highlighted ? .semibold : .medium))
                                        .lineLimit(1)
                                }
                                .foregroundStyle(highlighted ? .white : .white.opacity(0.84))
                                .padding(.horizontal, 10)
                                .padding(.vertical, 5)
                                .background(
                                    Capsule(style: .continuous)
                                        .fill(highlighted ? DS.accent : Color(hex: 0x1A1E2B).opacity(0.90))
                                )
                                .overlay(
                                    Capsule().strokeBorder(.white.opacity(highlighted ? 0.35 : 0.14), lineWidth: 0.9)
                                )
                            }
                            .buttonStyle(.plain)
                            .pointingHand()
                            .onHover { overChip in
                                if overChip {
                                    session.hoveredWindowId = win.id
                                }
                            }
                        }
                    }
                    .padding(.horizontal, 8)
                }
                .frame(maxWidth: min(W - 80, 760))
                .onHover { hovering in
                    isHoveringTopBar = hovering
                    syncUIHover()
                }
            }
        }
    }

    // MARK: - In-Place Annotations Rendered Directly Over the Locked Selection

    private func inPlaceAnnotationLayer(in rect: CGRect) -> some View {
        let allItems = session.annotations + (session.activeDraft.map { [$0] } ?? [])
        let cropBase = session.croppedCGImage()

        return ZStack(alignment: .topLeading) {
            // 1. Authentic pixel-downsampled mosaic tiles
            if let cropBase {
                ForEach(allItems) { ann in
                    if case .mosaic(let start, let end) = ann.kind {
                        let norm = ScreenshotAnnotationRenderer.normalizedRect(from: start, to: end)
                        if let tileCG = ScreenshotAnnotationRenderer.makeMosaicTile(
                            from: cropBase,
                            normalizedRect: norm,
                            preset: ann.stroke
                        ) {
                            Image(nsImage: NSImage(cgImage: tileCG, size: NSSize(width: tileCG.width, height: tileCG.height)))
                                .resizable()
                                .interpolation(.none)
                                .frame(width: norm.width * rect.width, height: norm.height * rect.height)
                                .offset(x: norm.minX * rect.width, y: norm.minY * rect.height)
                                .allowsHitTesting(false)
                        }
                    }
                }
            }

            // 2. Vector strokes (pen, highlighter, rect, ellipse, arrow)
            Canvas { context, size in
                let strokeScale = max(0.85, min(size.width, size.height) / 680.0)
                for ann in allItems {
                    ScreenshotAnnotationRenderer.drawInSwiftUI(ann, context: &context, size: size, scaleFactor: strokeScale)
                }
            }
            .frame(width: rect.width, height: rect.height)
            .allowsHitTesting(false)

            // 3. Committed text annotation pills
            ForEach(allItems) { ann in
                if case .text(let origin, let content) = ann.kind, !content.isEmpty {
                    let fontSize = 13.0 + ann.stroke.baseLineWidth * 1.15
                    Text(content)
                        .font(.system(size: fontSize, weight: .bold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(
                            RoundedRectangle(cornerRadius: 6, style: .continuous)
                                .fill(ann.color.swiftUIColor.opacity(0.92))
                        )
                        .shadow(color: Color.black.opacity(0.24), radius: 3, y: 1)
                        .position(
                            x: min(max(36, rect.width - 36), max(36, origin.x * rect.width + 28)),
                            y: min(max(16, rect.height - 16), max(16, origin.y * rect.height + 12))
                        )
                        .allowsHitTesting(false)
                }
            }

            // 4. Active inline text editor pill inside selection
            if let textOrigin = session.pendingTextOrigin {
                HStack(spacing: 4) {
                    TextField("输入标注文字，回车确认…", text: $session.pendingTextDraft)
                        .textFieldStyle(.plain)
                        .font(.system(size: 13, weight: .bold))
                        .foregroundStyle(.white)
                        .focused($isTextInputFocused)
                        .frame(minWidth: 130, maxWidth: min(230, max(130, rect.width - 28)))
                        .onSubmit {
                            session.commitPendingText()
                        }
                    Button {
                        session.commitPendingText()
                    } label: {
                        Image(systemName: "checkmark.circle.fill")
                            .font(.system(size: 13))
                            .foregroundStyle(.white.opacity(0.92))
                    }
                    .buttonStyle(.plain)
                }
                .padding(.horizontal, 9)
                .padding(.vertical, 5)
                .background(
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .fill(session.selectedColor.swiftUIColor.opacity(0.95))
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .strokeBorder(.white.opacity(0.75), lineWidth: 1.2)
                )
                .shadow(color: .black.opacity(0.32), radius: 8, y: 3)
                .position(
                    x: min(max(90, rect.width - 90), max(90, textOrigin.x * rect.width + 64)),
                    y: min(max(20, rect.height - 20), max(20, textOrigin.y * rect.height + 14))
                )
            }
        }
    }

    // MARK: - Selection Border, 8 Resize Handles & Outside Dimension Pill

    private func selectionBorderAndHandles(rect: CGRect) -> some View {
        let borderAccent = Color(hex: 0x38BDF8)
        let showHandles = session.isLocked && session.selectedTool == nil

        return ZStack(alignment: .topLeading) {
            Rectangle()
                .strokeBorder(borderAccent, lineWidth: 1.5)
                .frame(width: rect.width, height: rect.height)
                .offset(x: rect.minX, y: rect.minY)
                .shadow(color: .black.opacity(0.35), radius: 2)

            if showHandles {
                let handlePts: [CGPoint] = [
                    CGPoint(x: rect.minX, y: rect.minY),
                    CGPoint(x: rect.midX, y: rect.minY),
                    CGPoint(x: rect.maxX, y: rect.minY),
                    CGPoint(x: rect.maxX, y: rect.midY),
                    CGPoint(x: rect.maxX, y: rect.maxY),
                    CGPoint(x: rect.midX, y: rect.maxY),
                    CGPoint(x: rect.minX, y: rect.maxY),
                    CGPoint(x: rect.minX, y: rect.midY)
                ]
                ForEach(handlePts.indices, id: \.self) { idx in
                    Circle()
                        .fill(.white)
                        .frame(width: 8, height: 8)
                        .overlay(Circle().strokeBorder(borderAccent, lineWidth: 1.6))
                        .shadow(color: .black.opacity(0.35), radius: 2)
                        .position(handlePts[idx])
                }
            }
        }
    }

    private func dimensionBadge(for rect: CGRect, screenWidth: CGFloat, screenHeight: CGFloat) -> some View {
        let px = session.selectionPixelSize
        let canReselect = session.isLocked && session.selectedTool == nil && session.annotations.isEmpty
        let badgeY: CGFloat = rect.minY >= 34 ? (rect.minY - 28) : (rect.minY + 10)
        let badgeX: CGFloat = max(12, min(screenWidth - 220, rect.minX))

        return HStack(spacing: 6) {
            HStack(spacing: 4) {
                Text("\(px.w) × \(px.h)")
                    .font(.system(size: 10.5, weight: .semibold, design: .monospaced))
                    .foregroundStyle(.white)
                if session.isLocked && session.selectedTool == nil {
                    Text("· 双击复制")
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(.white.opacity(0.72))
                }
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(Capsule(style: .continuous).fill(Color(hex: 0x14171F).opacity(0.84)))
            .overlay(Capsule(style: .continuous).strokeBorder(.white.opacity(0.16), lineWidth: 0.8))
            .allowsHitTesting(false)

            if canReselect {
                Button {
                    session.unlockForReselect()
                } label: {
                    HStack(spacing: 3) {
                        Image(systemName: "arrow.counterclockwise")
                            .font(.system(size: 9.5, weight: .bold))
                        Text("重选模式")
                            .font(.system(size: 10, weight: .semibold))
                    }
                    .foregroundStyle(.white.opacity(0.92))
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(Capsule(style: .continuous).fill(Color(hex: 0x14171F).opacity(0.86)))
                    .overlay(Capsule(style: .continuous).strokeBorder(.white.opacity(0.18), lineWidth: 0.8))
                }
                .buttonStyle(.plain)
                .pointingHand()
                .onHover { hovering in
                    isHoveringTopBar = hovering
                    syncUIHover()
                }
                .help("重新选择框选区域 / 应用窗口 / 全屏截图")
            }
        }
        .offset(x: badgeX, y: max(10, min(screenHeight - 32, badgeY)))
    }

    // MARK: - Smart-Positioned Dock-Safe Fixed-Geometry Floating Toolbar Cluster

    private func floatingToolbarCluster(for rect: CGRect, screenWidth: CGFloat, screenHeight: CGFloat) -> some View {
        let hasSubBar = session.selectedTool != nil
        let totalHeight = Self.primaryBarHeight + (hasSubBar ? (Self.subBarHeight + 6) : 0)
        let margin: CGFloat = 12

        // Strictly Dock-safe vertical placement (never obscured by macOS Dock on bottom-edge or fullscreen captures!)
        let placement = ScreenRecordingGeometry.dockSafeOverlayPillTop(
            selectionRect: rect,
            pillHeight: totalHeight,
            overlayHeight: screenHeight,
            dockBottomInset: session.dockBottomInset,
            topSafeMinY: margin,
            gap: Self.toolbarGap
        )
        let topY = placement.topY
        let placeSubBarAbovePrimary = placement.placedAbove

        // Right-align to selection (classic Snipaste / WeChat ergonomics), clamped strictly within screen bounds
        let idealLeft = rect.maxX - Self.primaryBarWidth
        let clampedLeft = max(margin, min(screenWidth - Self.primaryBarWidth - margin, idealLeft))

        return VStack(alignment: .leading, spacing: 6) {
            if hasSubBar && placeSubBarAbovePrimary {
                styleSubToolbar
            }
            primaryFloatingToolbar
            if hasSubBar && !placeSubBarAbovePrimary {
                styleSubToolbar
            }
        }
        .onHover { hovering in
            isHoveringToolbar = hovering
            syncUIHover()
        }
        .offset(x: clampedLeft, y: topY)
    }

    private var primaryFloatingToolbar: some View {
        HStack(spacing: 4) {
            // 7 Compact Icon Annotation Tools (Fixed width, zero jitter!)
            HStack(spacing: 2) {
                ForEach(ScreenshotTool.allCases) { tool in
                    let active = session.selectedTool == tool
                    Button {
                        session.commitPendingText()
                        if session.selectedTool == tool {
                            session.selectedTool = nil
                        } else {
                            session.selectedTool = tool
                        }
                    } label: {
                        Image(systemName: tool.icon)
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(active ? .white : Color.white.opacity(0.84))
                            .frame(width: 30, height: 30)
                            .background(
                                RoundedRectangle(cornerRadius: 7, style: .continuous)
                                    .fill(active ? DS.accent : Color.clear)
                            )
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .pointingHand()
                    .help(tool.label + (active ? "（再次点击退出绘制并调整框选）" : ""))
                }
            }

            toolbarDivider

            // Undo / Redo / Clear (Clear ALWAYS occupies fixed slot — never shifts toolbar width!)
            HStack(spacing: 2) {
                toolbarIconButton(
                    icon: "arrow.uturn.backward",
                    disabled: session.annotations.isEmpty,
                    help: "撤销上一笔 (⌘Z)"
                ) {
                    session.undoAnnotation()
                }

                toolbarIconButton(
                    icon: "arrow.uturn.forward",
                    disabled: session.redoStack.isEmpty,
                    help: "重做 (⌘⇧Z)"
                ) {
                    session.redoAnnotation()
                }

                toolbarIconButton(
                    icon: "trash",
                    tint: session.annotations.isEmpty ? Color.white.opacity(0.30) : Color(hex: 0xFCA5A5),
                    disabled: session.annotations.isEmpty,
                    help: "清空全部标注"
                ) {
                    session.clearAnnotations()
                }
            }

            toolbarDivider

            // Save to Default Folder / Save As / More Menu
            HStack(spacing: 2) {
                toolbarIconButton(
                    icon: "square.and.arrow.down",
                    help: "保存到默认目录 (⌘S)"
                ) {
                    session.finish(.saveToDefaultFolder)
                }

                toolbarIconButton(
                    icon: "folder.badge.plus",
                    help: "另存为…"
                ) {
                    session.triggerSaveAs()
                }

                Menu {
                    Button {
                        session.finish(.saveAndCopy)
                    } label: {
                        Label("保存到文件并复制到剪贴板", systemImage: "square.on.square")
                    }
                    Button {
                        session.finish(.saveToIdea)
                    } label: {
                        Label("保存图片并附记到想法库（不建文档）", systemImage: "lightbulb")
                    }
                } label: {
                    Image(systemName: "ellipsis")
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.84))
                        .frame(width: 28, height: 30)
                        .contentShape(Rectangle())
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .frame(width: 28, height: 30)
                .pointingHand()
                .help("更多保存选项")
            }

            toolbarDivider

            // Pin to Screen / Offline OCR / Ask AI (Strict Fixed Slots!)
            HStack(spacing: 3) {
                toolbarIconButton(
                    icon: "pin.fill",
                    tint: Color(hex: 0x38BDF8),
                    help: "钉在桌面上方对照（支持多张钉图、滚轮缩放与透明度调节）"
                ) {
                    session.finish(.pinToScreen(session.currentAppKitSelectionFrame()))
                }

                toolbarIconButton(
                    icon: "text.viewfinder",
                    tint: Color(hex: 0xFBBF24),
                    help: "离线 OCR 提字并复制（100% 本地 Vision 识别，零费用）"
                ) {
                    session.finish(.extractOCR)
                }

                Button {
                    session.finish(.askAI)
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "sparkles")
                            .font(.system(size: 11, weight: .bold))
                        Text("问 AI")
                            .font(.system(size: 11.5, weight: .bold))
                    }
                    .foregroundStyle(.white)
                    .frame(width: 66, height: 30)
                    .background(
                        RoundedRectangle(cornerRadius: 7.5, style: .continuous)
                            .fill(Color(hex: 0x6366F1))
                    )
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .pointingHand()
                .help("发送截图到 AI 副驾提问（自动适配多模态视觉 / 离线 OCR 双轨）")
            }

            toolbarDivider

            // Cancel (Esc)
            Button {
                session.finish(.cancel)
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 12, weight: .bold))
                    .foregroundStyle(.white.opacity(0.82))
                    .frame(width: 30, height: 30)
                    .background(
                        RoundedRectangle(cornerRadius: 7, style: .continuous)
                            .fill(.white.opacity(0.08))
                    )
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .pointingHand()
            .help("取消截图 (Esc)")

            // Primary Confirm & Copy (↩)
            Button {
                session.finish(.copyToClipboard)
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: "checkmark")
                        .font(.system(size: 11.5, weight: .bold))
                    Text("复制")
                        .font(.system(size: 12, weight: .semibold))
                }
                .foregroundStyle(.white)
                .frame(width: 64, height: 30)
                .background(
                    RoundedRectangle(cornerRadius: 7.5, style: .continuous)
                        .fill(DS.accent)
                )
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .pointingHand()
            .help("完成并复制到剪贴板 (↩ / ⌘C)")
        }
        .padding(.horizontal, 8)
        .frame(width: Self.primaryBarWidth, height: Self.primaryBarHeight)
        .background(
            RoundedRectangle(cornerRadius: 11, style: .continuous)
                .fill(Color(hex: 0x171A23).opacity(0.92))
                .shadow(color: .black.opacity(0.38), radius: 16, y: 6)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 11, style: .continuous)
                .strokeBorder(.white.opacity(0.16), lineWidth: 1)
        )
    }

    /// Secondary color & stroke / mosaic-granularity bar with STRICT FIXED SIZE (252 × 34pt)
    /// so switching between Pen, Highlighter, Mosaic, and Text produces ZERO layout shift!
    private var styleSubToolbar: some View {
        ZStack {
            if session.selectedTool == .mosaic {
                HStack(spacing: 10) {
                    HStack(spacing: 5) {
                        Image(systemName: "checkerboard.rectangle")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(DS.warmAmber)
                        Text("马赛克像素块")
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(.white.opacity(0.86))
                    }

                    toolbarDivider

                    strokePresetDots
                }
            } else {
                HStack(spacing: 8) {
                    HStack(spacing: 6) {
                        ForEach(ScreenshotAnnotationColor.allCases) { col in
                            let active = session.selectedColor == col
                            Button {
                                session.selectedColor = col
                            } label: {
                                Circle()
                                    .fill(col.swiftUIColor)
                                    .frame(width: 15, height: 15)
                                    .overlay(
                                        Circle()
                                            .strokeBorder(.white, lineWidth: active ? 2 : 0.7)
                                    )
                                    .scaleEffect(active ? 1.15 : 1.0)
                            }
                            .buttonStyle(.plain)
                            .pointingHand()
                        }
                    }

                    toolbarDivider

                    strokePresetDots
                }
            }
        }
        .padding(.horizontal, 10)
        .frame(width: Self.subBarWidth, height: Self.subBarHeight)
        .background(
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .fill(Color(hex: 0x171A23).opacity(0.90))
                .shadow(color: .black.opacity(0.32), radius: 12, y: 4)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .strokeBorder(.white.opacity(0.14), lineWidth: 1)
        )
    }

    private var strokePresetDots: some View {
        HStack(spacing: 4) {
            ForEach(ScreenshotStrokePreset.allCases) { preset in
                let active = session.selectedStroke == preset
                Button {
                    session.selectedStroke = preset
                } label: {
                    Circle()
                        .fill(active ? .white : .white.opacity(0.45))
                        .frame(width: preset.dotDiameter, height: preset.dotDiameter)
                        .frame(width: 22, height: 22)
                        .background(Circle().fill(active ? DS.accent.opacity(0.85) : Color.clear))
                }
                .buttonStyle(.plain)
                .pointingHand()
                .help("尺寸：\(preset.label)")
            }
        }
    }

    private var toolbarDivider: some View {
        Rectangle()
            .fill(.white.opacity(0.14))
            .frame(width: 1, height: 18)
    }

    private func toolbarIconButton(
        icon: String,
        tint: Color = .white.opacity(0.86),
        disabled: Bool = false,
        help: String,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: 12.5, weight: .semibold))
                .foregroundStyle(disabled ? Color.white.opacity(0.28) : tint)
                .frame(width: 28, height: 30)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(disabled)
        .pointingHand(!disabled)
        .help(help)
    }

    // MARK: - Selection, Resize & In-Place Annotation Gesture Engine

    private func handleCanvasDragChanged(_ value: DragGesture.Value) {
        let loc = clampedPoint(value.location)
        let start = clampedPoint(value.startLocation)

        // Mode 0: Window picker mode before lock (hover/press highlights window under cursor)
        if !session.isLocked && session.targetMode == .window {
            if let hit = session.availableWindows.first(where: { $0.overlayRect.contains(loc) }) {
                session.hoveredWindowId = hit.id
            }
            return
        }

        // Mode A: Active drawing tool inside locked selection
        if session.isLocked, let tool = session.selectedTool, let rect = session.selectionRect {
            if tool == .text { return }
            guard rect.insetBy(dx: -8, dy: -8).contains(start) || session.activeDraft != nil else { return }

            if session.isEditingText {
                session.commitPendingText()
            }
            let normCur = normalizedPoint(loc, in: rect)
            if session.activeDraft == nil {
                let normStart = normalizedPoint(start, in: rect)
                session.activeDraft = makeInitialDraft(tool: tool, start: normStart, current: normCur)
            } else {
                updateActiveDraft(current: normCur)
            }
            return
        }

        // Mode B: Selecting initial region OR moving/resizing locked region (when no tool active)
        if dragMode == nil {
            if session.isLocked, let rect = session.selectionRect {
                if let detected = hitTestSelection(start, rect: rect) {
                    dragMode = detected
                    dragStartRect = rect
                } else if session.annotations.isEmpty {
                    // Dragging outside locked selection when no annotations yet starts a fresh selection!
                    session.isLocked = false
                    dragMode = .create(origin: start)
                    isDraggingSelection = true
                } else {
                    return
                }
            } else {
                dragMode = .create(origin: start)
                isDraggingSelection = true
            }
        }

        guard let mode = dragMode else { return }
        switch mode {
        case .create(let origin):
            session.selectionRect = rectFromPoints(origin, loc)

        case .move:
            let dx = loc.x - start.x
            let dy = loc.y - start.y
            let newX = max(0, min(session.overlaySize.width - dragStartRect.width, dragStartRect.minX + dx))
            let newY = max(0, min(session.overlaySize.height - dragStartRect.height, dragStartRect.minY + dy))
            session.selectionRect = CGRect(x: newX, y: newY, width: dragStartRect.width, height: dragStartRect.height)

        case .resizeTopLeft, .resizeTop, .resizeTopRight, .resizeRight,
             .resizeBottomRight, .resizeBottom, .resizeBottomLeft, .resizeLeft:
            session.selectionRect = resizedRect(from: dragStartRect, mode: mode, current: loc)
        }
    }

    private func handleCanvasDragEnded(_ value: DragGesture.Value) {
        let loc = clampedPoint(value.location)

        // Mode 0: Window picker click locks hovered window immediately
        if !session.isLocked && session.targetMode == .window {
            if let hit = session.availableWindows.first(where: { $0.overlayRect.contains(loc) }) ?? session.hoveredWindow {
                session.selectWindowAndLock(hit)
            }
            return
        }

        // Tool interaction completion
        if session.isLocked, let tool = session.selectedTool, let rect = session.selectionRect {
            if tool == .text {
                if rect.contains(loc) {
                    if session.isEditingText {
                        session.commitPendingText()
                    }
                    session.pendingTextOrigin = normalizedPoint(loc, in: rect)
                    session.pendingTextDraft = ""
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.03) {
                        isTextInputFocused = true
                    }
                } else if session.isEditingText {
                    session.commitPendingText()
                }
                return
            }

            if let draft = session.activeDraft {
                session.annotations.append(draft)
                session.redoStack.removeAll()
                session.activeDraft = nil
            }
            return
        }

        // Selection / Resize completion
        defer {
            dragMode = nil
            isDraggingSelection = false
        }

        session.completeSelectionOrLock()
    }

    private func hitTestSelection(_ pt: CGPoint, rect: CGRect) -> SelectionDragMode? {
        let tol: CGFloat = 11
        let nearLeft = abs(pt.x - rect.minX) <= tol
        let nearRight = abs(pt.x - rect.maxX) <= tol
        let nearTop = abs(pt.y - rect.minY) <= tol
        let nearBottom = abs(pt.y - rect.maxY) <= tol
        let withinX = pt.x >= rect.minX - tol && pt.x <= rect.maxX + tol
        let withinY = pt.y >= rect.minY - tol && pt.y <= rect.maxY + tol

        if nearTop && nearLeft { return .resizeTopLeft }
        if nearTop && nearRight { return .resizeTopRight }
        if nearBottom && nearRight { return .resizeBottomRight }
        if nearBottom && nearLeft { return .resizeBottomLeft }
        if nearTop && withinX { return .resizeTop }
        if nearBottom && withinX { return .resizeBottom }
        if nearLeft && withinY { return .resizeLeft }
        if nearRight && withinY { return .resizeRight }
        if rect.contains(pt) { return .move }
        return nil
    }

    private func resizedRect(from base: CGRect, mode: SelectionDragMode, current: CGPoint) -> CGRect {
        let minSide: CGFloat = 24
        var minX = base.minX
        var maxX = base.maxX
        var minY = base.minY
        var maxY = base.maxY

        switch mode {
        case .resizeTopLeft:
            minX = min(current.x, maxX - minSide)
            minY = min(current.y, maxY - minSide)
        case .resizeTop:
            minY = min(current.y, maxY - minSide)
        case .resizeTopRight:
            maxX = max(current.x, minX + minSide)
            minY = min(current.y, maxY - minSide)
        case .resizeRight:
            maxX = max(current.x, minX + minSide)
        case .resizeBottomRight:
            maxX = max(current.x, minX + minSide)
            maxY = max(current.y, minY + minSide)
        case .resizeBottom:
            maxY = max(current.y, minY + minSide)
        case .resizeBottomLeft:
            minX = min(current.x, maxX - minSide)
            maxY = max(current.y, minY + minSide)
        case .resizeLeft:
            minX = min(current.x, maxX - minSide)
        case .create, .move:
            break
        }

        minX = max(0, minX)
        minY = max(0, minY)
        maxX = min(session.overlaySize.width, maxX)
        maxY = min(session.overlaySize.height, maxY)
        return CGRect(x: minX, y: minY, width: max(minSide, maxX - minX), height: max(minSide, maxY - minY))
    }

    private func rectFromPoints(_ a: CGPoint, _ b: CGPoint) -> CGRect {
        CGRect(
            x: min(a.x, b.x),
            y: min(a.y, b.y),
            width: abs(b.x - a.x),
            height: abs(b.y - a.y)
        )
    }

    private func clampedPoint(_ p: CGPoint) -> CGPoint {
        CGPoint(
            x: max(0, min(session.overlaySize.width, p.x)),
            y: max(0, min(session.overlaySize.height, p.y))
        )
    }

    private func normalizedPoint(_ p: CGPoint, in rect: CGRect) -> CGPoint {
        CGPoint(
            x: max(0, min(1, (p.x - rect.minX) / max(1, rect.width))),
            y: max(0, min(1, (p.y - rect.minY) / max(1, rect.height)))
        )
    }

    private func makeInitialDraft(tool: ScreenshotTool, start: CGPoint, current: CGPoint) -> ScreenshotAnnotation {
        let kind: ScreenshotAnnotation.Kind
        switch tool {
        case .pen: kind = .freehand(points: [start, current], isHighlighter: false)
        case .highlighter: kind = .freehand(points: [start, current], isHighlighter: true)
        case .rectangle: kind = .rectangle(start: start, end: current)
        case .ellipse: kind = .ellipse(start: start, end: current)
        case .arrow: kind = .arrow(start: start, end: current)
        case .mosaic: kind = .mosaic(start: start, end: current)
        case .text: kind = .text(origin: start, content: "")
        }
        return ScreenshotAnnotation(kind: kind, color: session.selectedColor, stroke: session.selectedStroke)
    }

    private func updateActiveDraft(current: CGPoint) {
        guard var draft = session.activeDraft else { return }
        switch draft.kind {
        case .freehand(var pts, let isHi):
            if let last = pts.last, hypot(last.x - current.x, last.y - current.y) < 0.0025 {
                return
            }
            pts.append(current)
            draft.kind = .freehand(points: pts, isHighlighter: isHi)
        case .rectangle(let start, _):
            draft.kind = .rectangle(start: start, end: current)
        case .ellipse(let start, _):
            draft.kind = .ellipse(start: start, end: current)
        case .arrow(let start, _):
            draft.kind = .arrow(start: start, end: current)
        case .mosaic(let start, _):
            draft.kind = .mosaic(start: start, end: current)
        case .text:
            break
        }
        session.activeDraft = draft
    }

    private func updateCursorForState() {
        let cursor: NSCursor
        if !session.isLocked {
            cursor = (session.targetMode == .window) ? .pointingHand : .crosshair
        } else {
            cursor = (session.selectedTool != nil) ? .crosshair : .arrow
        }
        session.onDesiredCursorChanged?(cursor)
        if !isHoveringToolbar && !isHoveringTopBar {
            cursor.set()
        }
    }
}

// MARK: - Even-Odd Dimmed Cutout Shape

private struct SelectionDimOverlayShape: Shape {
    var cutout: CGRect?

    func path(in rect: CGRect) -> Path {
        var path = Path()
        path.addRect(rect)
        if let cutout, cutout.width >= 2, cutout.height >= 2 {
            path.addRect(cutout)
        }
        return path
    }
}
