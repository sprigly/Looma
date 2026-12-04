import SwiftUI
import AppKit
import CoreGraphics
import CoreMedia
import CoreVideo
import AVFoundation
import ScreenCaptureKit

// MARK: - Recording Target Mode & Live Tutorial Annotation Models

enum ScreenRecordMode: String, CaseIterable, Identifiable {
    case region
    case window
    case fullScreen

    var id: String { rawValue }

    var label: String {
        switch self {
        case .region: return "框选区域"
        case .window: return "应用窗口"
        case .fullScreen: return "全屏录制"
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

enum TutorialDrawTool: String, CaseIterable, Identifiable {
    case pointer
    case pen
    case highlighter
    case rectangle
    case arrow
    case eraser

    var id: String { rawValue }

    var label: String {
        switch self {
        case .pointer: return "操作应用（穿透）"
        case .pen: return "画笔"
        case .highlighter: return "马克笔"
        case .rectangle: return "矩形框"
        case .arrow: return "箭头"
        case .eraser: return "橡皮擦"
        }
    }

    var icon: String {
        switch self {
        case .pointer: return "cursorarrow"
        case .pen: return "scribble.variable"
        case .highlighter: return "highlighter"
        case .rectangle: return "rectangle"
        case .arrow: return "arrow.up.right"
        case .eraser: return "eraser.fill"
        }
    }
}

struct TutorialStroke: Identifiable, Equatable {
    enum Kind: Equatable {
        case freehand(points: [CGPoint], isHighlighter: Bool)
        case rectangle(start: CGPoint, end: CGPoint)
        case arrow(start: CGPoint, end: CGPoint)
    }

    var id: UUID = UUID()
    var kind: Kind
    var color: ScreenshotAnnotationColor
    var stroke: ScreenshotStrokePreset
}

struct SelectableCaptureWindow: Identifiable, Equatable {
    let id: CGWindowID
    let appName: String
    let windowTitle: String
    /// Window rectangle in active display overlay coordinates (top-left origin, points).
    let overlayRect: CGRect

    var displayLabel: String {
        let trimmed = windowTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty || trimmed == appName {
            return appName
        }
        let shortTitle = trimmed.count > 24 ? String(trimmed.prefix(23)) + "…" : trimmed
        return "\(appName) · \(shortTitle)"
    }
}

// MARK: - Pure Unit-Testable Screen Recording Geometry & Eraser Hit-Testing

enum ScreenRecordingGeometry {
    /// H.264 hardware/software encoders require even pixel dimensions (`>= 16`).
    static func evenH264Dimension(_ raw: Int) -> Int {
        let clamped = max(16, raw)
        return clamped - (clamped % 2)
    }

    /// Computes SCStream `sourceRect` (display-local points) and even-aligned H.264 output dimensions (pixels).
    static func streamRegion(
        overlayRect: CGRect,
        overlaySize: CGSize,
        backingScale: CGFloat,
        maxLongSidePx: Int = 3840
    ) -> (sourceRect: CGRect, outputWidthPx: Int, outputHeightPx: Int) {
        let clamped = overlayRect.intersection(CGRect(origin: .zero, size: overlaySize))
        let safeW = max(16, clamped.width)
        let safeH = max(16, clamped.height)
        let safeRect = CGRect(x: clamped.minX, y: clamped.minY, width: safeW, height: safeH)

        let scale = max(1.0, backingScale)
        var pxW = safeW * scale
        var pxH = safeH * scale
        let longest = max(pxW, pxH)
        if longest > CGFloat(maxLongSidePx) {
            let ratio = CGFloat(maxLongSidePx) / longest
            pxW *= ratio
            pxH *= ratio
        }

        return (
            sourceRect: safeRect,
            outputWidthPx: evenH264Dimension(Int(round(pxW))),
            outputHeightPx: evenH264Dimension(Int(round(pxH)))
        )
    }

    /// Maps a Quartz global-origin `SCWindow.frame` into top-left overlay points relative to `scDisplayFrame`.
    static func windowRectInDisplayOverlay(scWindowFrame: CGRect, scDisplayFrame: CGRect) -> CGRect? {
        let local = CGRect(
            x: scWindowFrame.minX - scDisplayFrame.minX,
            y: scWindowFrame.minY - scDisplayFrame.minY,
            width: scWindowFrame.width,
            height: scWindowFrame.height
        )
        let clipped = local.intersection(CGRect(origin: .zero, size: scDisplayFrame.size))
        guard clipped.width >= 60, clipped.height >= 40 else { return nil }
        return clipped
    }

    /// Converts top-left SwiftUI overlay points on `screenFrame` to AppKit bottom-left screen coordinates.
    static func appKitWindowFrame(forOverlayRect overlayRect: CGRect, onScreenFrame screenFrame: NSRect) -> NSRect {
        NSRect(
            x: round(screenFrame.minX + overlayRect.minX),
            y: round(screenFrame.maxY - overlayRect.maxY),
            width: round(overlayRect.width),
            height: round(overlayRect.height)
        )
    }

    /// Computes a Dock-safe, MenuBar-safe AppKit origin for the live recording control bar so the Stop/Pause
    /// buttons are NEVER hidden behind the macOS Dock (including auto-hidden bottom Docks) or side Docks.
    static func dockSafeControlBarOrigin(
        recordingRect: NSRect,
        barSize: NSSize,
        screenFrame: NSRect,
        visibleFrame: NSRect
    ) -> NSPoint {
        let minX = visibleFrame.minX + 14
        let maxX = max(minX, visibleFrame.maxX - barSize.width - 14)
        let barX = max(minX, min(maxX, round(recordingRect.midX - barSize.width * 0.5)))

        // Keep strictly above both visible bottom Dock AND auto-hidden Dock trigger area (~76pt)
        let safeBottomMinY = max(visibleFrame.minY + 16, screenFrame.minY + 78)
        let safeTopMaxY = max(safeBottomMinY + barSize.height, visibleFrame.maxY - 14)

        let belowY = round(recordingRect.minY - barSize.height - 12)
        if belowY >= safeBottomMinY {
            return NSPoint(x: barX, y: belowY)
        }

        let aboveY = round(recordingRect.maxY + 12)
        if aboveY + barSize.height <= safeTopMaxY {
            return NSPoint(x: barX, y: aboveY)
        }

        // Tall / full-screen / near-bottom window: dock cleanly near the top safe area (zero Dock overlap!)
        let topFallbackY = max(safeBottomMinY, round(safeTopMaxY - barSize.height))
        return NSPoint(x: barX, y: topFallbackY)
    }

    /// Computes a Dock-safe top-left Y coordinate inside a fullscreen SwiftUI overlay (setup pill or screenshot toolbar).
    static func dockSafeOverlayPillTop(
        selectionRect: CGRect,
        pillHeight: CGFloat,
        overlayHeight: CGFloat,
        dockBottomInset: CGFloat,
        topSafeMinY: CGFloat = 16,
        gap: CGFloat = 12
    ) -> (topY: CGFloat, placedAbove: Bool) {
        let bottomClearance = max(dockBottomInset + 16, 78)
        let bottomHardLimit = max(topSafeMinY + pillHeight, overlayHeight - bottomClearance)

        let belowTop = selectionRect.maxY + gap
        if belowTop + pillHeight <= bottomHardLimit {
            return (round(belowTop), false)
        }

        let aboveTop = selectionRect.minY - gap - pillHeight
        if aboveTop >= topSafeMinY {
            return (round(aboveTop), true)
        }

        // Inside-selection safe placement strictly above the Dock zone
        let insideSafeTop = max(topSafeMinY, min(bottomHardLimit - pillHeight, selectionRect.maxY - pillHeight - 16))
        return (round(insideSafeTop), true)
    }

    /// Distance from point `p` to line segment `a -> b`.
    static func distanceToSegment(point p: CGPoint, a: CGPoint, b: CGPoint) -> CGFloat {
        let dx = b.x - a.x
        let dy = b.y - a.y
        let lenSq = dx * dx + dy * dy
        if lenSq < 0.0001 {
            return hypot(p.x - a.x, p.y - a.y)
        }
        let t = max(0, min(1, ((p.x - a.x) * dx + (p.y - a.y) * dy) / lenSq))
        let proj = CGPoint(x: a.x + t * dx, y: a.y + t * dy)
        return hypot(p.x - proj.x, p.y - proj.y)
    }

    /// Returns true when the live tutorial eraser brush intersects `stroke` (in canvas points).
    static func strokeHitsEraser(_ stroke: TutorialStroke, eraserPoint: CGPoint, eraserRadius: CGFloat = 18) -> Bool {
        let baseW = stroke.stroke.baseLineWidth
        switch stroke.kind {
        case .freehand(let points, let isHighlighter):
            guard !points.isEmpty else { return false }
            let threshold = eraserRadius + (isHighlighter ? baseW * 1.9 : baseW * 0.7)
            if points.count == 1 {
                return hypot(eraserPoint.x - points[0].x, eraserPoint.y - points[0].y) <= threshold
            }
            for i in 1..<points.count {
                if distanceToSegment(point: eraserPoint, a: points[i - 1], b: points[i]) <= threshold {
                    return true
                }
            }
            return false

        case .rectangle(let start, let end):
            let minX = min(start.x, end.x)
            let maxX = max(start.x, end.x)
            let minY = min(start.y, end.y)
            let maxY = max(start.y, end.y)
            let tl = CGPoint(x: minX, y: minY)
            let tr = CGPoint(x: maxX, y: minY)
            let br = CGPoint(x: maxX, y: maxY)
            let bl = CGPoint(x: minX, y: maxY)
            let threshold = eraserRadius + baseW * 0.7
            return distanceToSegment(point: eraserPoint, a: tl, b: tr) <= threshold
                || distanceToSegment(point: eraserPoint, a: tr, b: br) <= threshold
                || distanceToSegment(point: eraserPoint, a: br, b: bl) <= threshold
                || distanceToSegment(point: eraserPoint, a: bl, b: tl) <= threshold

        case .arrow(let start, let end):
            let threshold = eraserRadius + baseW * 0.9
            return distanceToSegment(point: eraserPoint, a: start, b: end) <= threshold
        }
    }
}

// MARK: - Timeout & Safe Async Helpers

private enum RecorderAsyncTimeoutError: LocalizedError {
    case timedOut(String)

    var errorDescription: String? {
        switch self {
        case .timedOut(let stage):
            return "\(stage)超时，已自动中止以防界面卡死"
        }
    }
}

private func runWithRecorderTimeout<T: Sendable>(
    seconds: Double,
    stage: String,
    operation: @escaping @Sendable () async throws -> T
) async throws -> T {
    try await withThrowingTaskGroup(of: T.self) { group in
        group.addTask {
            try await operation()
        }
        group.addTask {
            try await Task.sleep(nanoseconds: UInt64(max(0.1, seconds) * 1_000_000_000))
            throw RecorderAsyncTimeoutError.timedOut(stage)
        }
        guard let first = try await group.next() else {
            throw RecorderAsyncTimeoutError.timedOut(stage)
        }
        group.cancelAll()
        return first
    }
}

/// Thread-safe one-shot completion gate so callback-based AVFoundation / Dispatch continuations
/// can NEVER hang forever or crash from double-resume.
private final class OneShotContinuationGate: @unchecked Sendable {
    private let lock = NSLock()
    private var resumed = false

    func tryClaim() -> Bool {
        lock.lock()
        defer { lock.unlock() }
        if resumed { return false }
        resumed = true
        return true
    }
}

// MARK: - Silent ScreenCaptureKit + AVAssetWriter Video Pipeline (30fps H.264 MP4)

final class ScreenCaptureStreamRecorder: NSObject, SCStreamOutput, SCStreamDelegate, @unchecked Sendable {
    private let videoQueue = DispatchQueue(label: "com.looma.screenrecorder.video", qos: .userInitiated)
    let outputURL: URL
    let outputWidth: Int
    let outputHeight: Int

    private var stream: SCStream?
    private var assetWriter: AVAssetWriter?
    private var videoInput: AVAssetWriterInput?
    private var pixelBufferAdaptor: AVAssetWriterInputPixelBufferAdaptor?

    private let stateLock = NSLock()
    private var isRecordingActive: Bool = false
    private var hasStopped: Bool = false
    private var isPaused: Bool = false
    private var pauseStartedPTS: CMTime? = nil
    private var totalPausedOffset: CMTime = .zero
    private var firstSamplePTS: CMTime? = nil
    private var lastWrittenPTS: CMTime = .invalid
    private var sessionStarted: Bool = false
    private var writtenFrames: Int = 0
    private var lastAppendedPixelBuffer: CVPixelBuffer? = nil
    private var recordingStartUptime: TimeInterval = 0
    private var firstFrameUptime: TimeInterval? = nil
    private var pauseStartUptime: TimeInterval? = nil
    private var totalPausedUptime: TimeInterval = 0
    private var streamFailureError: Error? = nil

    var onStreamError: ((Error) -> Void)?

    init(outputURL: URL, outputWidth: Int, outputHeight: Int) {
        self.outputURL = outputURL
        self.outputWidth = ScreenRecordingGeometry.evenH264Dimension(outputWidth)
        self.outputHeight = ScreenRecordingGeometry.evenH264Dimension(outputHeight)
        super.init()
    }

    /// Initializes the H.264 AVAssetWriter pipeline without starting an SCStream.
    /// Separated so unit tests can verify real pixel encoding and clean stop semantics offline.
    func prepareWriter() throws {
        try? FileManager.default.removeItem(at: outputURL)

        let writer = try AVAssetWriter(outputURL: outputURL, fileType: .mp4)
        let pixelCount = Double(outputWidth * outputHeight)
        let targetBitrate = max(2_800_000, min(14_000_000, Int(pixelCount * 5.2)))

        let videoSettings: [String: Any] = [
            AVVideoCodecKey: AVVideoCodecType.h264,
            AVVideoWidthKey: outputWidth,
            AVVideoHeightKey: outputHeight,
            AVVideoCompressionPropertiesKey: [
                AVVideoAverageBitRateKey: targetBitrate,
                AVVideoExpectedSourceFrameRateKey: 30,
                AVVideoMaxKeyFrameIntervalKey: 60,
                AVVideoProfileLevelKey: AVVideoProfileLevelH264HighAutoLevel
            ]
        ]

        let input = AVAssetWriterInput(mediaType: .video, outputSettings: videoSettings)
        input.expectsMediaDataInRealTime = true

        let sourcePixelAttrs: [String: Any] = [
            kCVPixelBufferPixelFormatTypeKey as String: Int(kCVPixelFormatType_32BGRA),
            kCVPixelBufferWidthKey as String: outputWidth,
            kCVPixelBufferHeightKey as String: outputHeight,
            kCVPixelBufferIOSurfacePropertiesKey as String: [:]
        ]
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(
            assetWriterInput: input,
            sourcePixelBufferAttributes: sourcePixelAttrs
        )

        guard writer.canAdd(input) else {
            throw NSError(domain: "LoomaScreenRecorder", code: 10, userInfo: [NSLocalizedDescriptionKey: "无法初始化 H.264 视频写入通道"])
        }
        writer.add(input)

        guard writer.startWriting() else {
            let desc = writer.error?.localizedDescription ?? "无法创建视频输出文件"
            throw NSError(domain: "LoomaScreenRecorder", code: 11, userInfo: [NSLocalizedDescriptionKey: desc])
        }

        self.assetWriter = writer
        self.videoInput = input
        self.pixelBufferAdaptor = adaptor

        stateLock.withLock {
            isRecordingActive = true
            hasStopped = false
            isPaused = false
            pauseStartedPTS = nil
            totalPausedOffset = .zero
            firstSamplePTS = nil
            lastWrittenPTS = .invalid
            sessionStarted = false
            writtenFrames = 0
            lastAppendedPixelBuffer = nil
            recordingStartUptime = ProcessInfo.processInfo.systemUptime
            firstFrameUptime = nil
            pauseStartUptime = nil
            totalPausedUptime = 0
            streamFailureError = nil
        }
    }

    func start(
        filter: SCContentFilter,
        sourceRect: CGRect,
        displaySize: CGSize,
        isDesktopIndependentWindow: Bool = false
    ) async throws {
        try prepareWriter()

        let config = SCStreamConfiguration()
        if !isDesktopIndependentWindow {
            // Integer-align and strictly clamp sourceRect within the display bounds so ScreenCaptureKit never stalls
            let displayBounds = CGRect(origin: .zero, size: displaySize)
            let clipped = sourceRect.intersection(displayBounds)
            let alignedRect = CGRect(
                x: floor(max(0, clipped.minX)),
                y: floor(max(0, clipped.minY)),
                width: max(16, floor(clipped.width)),
                height: max(16, floor(clipped.height))
            )
            config.sourceRect = alignedRect
        }
        config.width = outputWidth
        config.height = outputHeight
        config.scalesToFit = true
        config.minimumFrameInterval = CMTime(value: 1, timescale: 30)
        config.pixelFormat = kCVPixelFormatType_32BGRA
        config.showsCursor = true
        config.capturesAudio = false // Strictly silent tutorial recording
        config.queueDepth = 5

        let scStream = SCStream(filter: filter, configuration: config, delegate: self)
        try scStream.addStreamOutput(self, type: .screen, sampleHandlerQueue: videoQueue)

        do {
            try await runWithRecorderTimeout(seconds: 6.0, stage: "启动屏幕采集流") {
                try await scStream.startCapture()
            }
            self.stream = scStream
        } catch {
            stateLock.withLock {
                isRecordingActive = false
                hasStopped = true
            }
            if assetWriter?.status == .writing {
                assetWriter?.cancelWriting()
            }
            try? FileManager.default.removeItem(at: outputURL)
            assetWriter = nil
            videoInput = nil
            pixelBufferAdaptor = nil
            throw error
        }
    }

    func setPaused(_ paused: Bool) {
        let now = ProcessInfo.processInfo.systemUptime
        stateLock.withLock {
            if paused && !isPaused {
                pauseStartUptime = now
            } else if !paused && isPaused {
                if let pStart = pauseStartUptime {
                    totalPausedUptime += max(0, now - pStart)
                    pauseStartUptime = nil
                }
            }
            isPaused = paused
        }
    }

    /// Appends a single BGRA pixel buffer directly through the real encoding path (used by unit tests & static-frame keepalive).
    func appendFrameForTesting(_ pixelBuffer: CVPixelBuffer, rawPTS: CMTime) -> Bool {
        var result = false
        videoQueue.sync {
            result = encodePixelBufferOnVideoQueue(pixelBuffer, rawPTS: rawPTS)
        }
        return result
    }

    func stop() async throws -> (url: URL, frames: Int) {
        let alreadyStopped: Bool = stateLock.withLock {
            if hasStopped { return true }
            hasStopped = true
            isRecordingActive = false
            return false
        }
        if alreadyStopped {
            let frames = stateLock.withLock { writtenFrames }
            if frames > 0 && FileManager.default.fileExists(atPath: outputURL.path) {
                return (outputURL, frames)
            }
            throw NSError(domain: "LoomaScreenRecorder", code: 15, userInfo: [NSLocalizedDescriptionKey: "录屏已结束"])
        }

        // 1. Stop SCStream with a hard timeout so replayd can NEVER hang the app
        if let scStream = stream {
            stream = nil
            _ = try? await runWithRecorderTimeout(seconds: 4.0, stage: "停止屏幕采集流") {
                try await scStream.stopCapture()
            }
        }

        // 2. Drain in-flight callbacks on videoQueue (bounded by 2s safety timeout)
        await withCheckedContinuation { (cont: CheckedContinuation<Void, Never>) in
            let gate = OneShotContinuationGate()
            videoQueue.async {
                if gate.tryClaim() { cont.resume() }
            }
            DispatchQueue.global(qos: .userInitiated).asyncAfter(deadline: .now() + 2.0) {
                if gate.tryClaim() { cont.resume() }
            }
        }

        // 3. Preserve trailing static hold duration!
        //    Whenever the user pauses on a result screen before clicking Stop (even after >=2 frames),
        //    extend the video timeline up to the true unpaused stop time so the final screen NEVER vanishes.
        let stopUptime = ProcessInfo.processInfo.systemUptime
        let (framesBeforeClose, captureErr, didStartSession, lastBuf, startUptime, firstUptime, pStartUptime, pausedTotal, lastPTS) = stateLock.withLock {
            (writtenFrames, streamFailureError, sessionStarted, lastAppendedPixelBuffer, recordingStartUptime, firstFrameUptime, pauseStartUptime, totalPausedUptime, lastWrittenPTS)
        }

        guard let writer = assetWriter, let input = videoInput else {
            throw captureErr ?? NSError(domain: "LoomaScreenRecorder", code: 12, userInfo: [NSLocalizedDescriptionKey: "录屏写入器未就绪"])
        }

        if writer.status == .writing, didStartSession, framesBeforeClose >= 1, let buf = lastBuf, let adaptor = pixelBufferAdaptor {
            let activePauseTail = pStartUptime.map { max(0, stopUptime - $0) } ?? 0
            let effectivePaused = pausedTotal + activePauseTail
            let originUptime = firstUptime ?? startUptime
            let unpausedElapsed = max(0, (stopUptime - originUptime) - effectivePaused)

            let lastSec = lastPTS.isValid ? lastPTS.seconds : 0
            let needsTailFrame = (framesBeforeClose == 1) || (unpausedElapsed - lastSec >= 0.05)
            if needsTailFrame {
                let targetSeconds = framesBeforeClose == 1 ? max(0.35, unpausedElapsed) : unpausedElapsed
                let closingPTS = CMTime(seconds: targetSeconds, preferredTimescale: 600)
                if !lastPTS.isValid || closingPTS > lastPTS, input.isReadyForMoreMediaData {
                    if adaptor.append(buf, withPresentationTime: closingPTS) {
                        stateLock.withLock {
                            writtenFrames += 1
                            lastWrittenPTS = closingPTS
                        }
                    }
                }
            }
        }

        let finalFrames = stateLock.withLock { writtenFrames }

        // 4. Safely finalize or cancel AVAssetWriter ONLY in legal `.writing` state (zero Obj-C exception / hang risk!)
        var finishTimedOut = false
        if writer.status == .writing {
            if finalFrames > 0 && didStartSession {
                input.markAsFinished()
                finishTimedOut = await withCheckedContinuation { (cont: CheckedContinuation<Bool, Never>) in
                    let gate = OneShotContinuationGate()
                    writer.finishWriting {
                        if gate.tryClaim() { cont.resume(returning: false) }
                    }
                    DispatchQueue.global(qos: .userInitiated).asyncAfter(deadline: .now() + 6.0) {
                        if gate.tryClaim() { cont.resume(returning: true) }
                    }
                }
            } else {
                writer.cancelWriting()
                try? FileManager.default.removeItem(at: outputURL)
            }
        } else if writer.status == .unknown {
            writer.cancelWriting()
            try? FileManager.default.removeItem(at: outputURL)
        }

        let finalWriterStatus = writer.status
        let finalWriterError = writer.error

        assetWriter = nil
        videoInput = nil
        pixelBufferAdaptor = nil
        stateLock.withLock {
            lastAppendedPixelBuffer = nil
        }

        if finishTimedOut {
            throw NSError(domain: "LoomaScreenRecorder", code: 16, userInfo: [NSLocalizedDescriptionKey: "封装视频文件超时，请重试"])
        }
        if finalWriterStatus == .failed {
            try? FileManager.default.removeItem(at: outputURL)
            throw finalWriterError ?? NSError(domain: "LoomaScreenRecorder", code: 13, userInfo: [NSLocalizedDescriptionKey: "封装视频文件失败"])
        }
        guard finalFrames > 0, FileManager.default.fileExists(atPath: outputURL.path) else {
            throw captureErr ?? NSError(domain: "LoomaScreenRecorder", code: 14, userInfo: [NSLocalizedDescriptionKey: "未采集到有效视频帧，请确认系统「屏幕录制」权限已授权"])
        }
        return (outputURL, finalFrames)
    }

    func stream(_ stream: SCStream, didOutputSampleBuffer sampleBuffer: CMSampleBuffer, of type: SCStreamOutputType) {
        guard type == .screen, sampleBuffer.isValid else { return }

        // Only encode complete screen frames (skip idle/status-only buffers)
        if let attachments = CMSampleBufferGetSampleAttachmentsArray(sampleBuffer, createIfNecessary: false) as? [[SCStreamFrameInfo: Any]],
           let statusRaw = attachments.first?[.status] as? Int,
           let status = SCFrameStatus(rawValue: statusRaw),
           status != .complete {
            return
        }

        guard let pixelBuffer = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }
        let rawPTS = CMSampleBufferGetPresentationTimeStamp(sampleBuffer)
        guard rawPTS.isValid else { return }

        _ = encodePixelBufferOnVideoQueue(pixelBuffer, rawPTS: rawPTS)
    }

    private func encodePixelBufferOnVideoQueue(_ pixelBuffer: CVPixelBuffer, rawPTS: CMTime) -> Bool {
        let decision: (adjustedPTS: CMTime, needStartSession: Bool)? = stateLock.withLock {
            guard isRecordingActive else { return nil }

            if isPaused {
                if pauseStartedPTS == nil {
                    pauseStartedPTS = rawPTS
                }
                return nil
            } else if let pauseStart = pauseStartedPTS {
                let delta = CMTimeSubtract(rawPTS, pauseStart)
                if delta.isValid && delta > .zero {
                    totalPausedOffset = CMTimeAdd(totalPausedOffset, delta)
                }
                pauseStartedPTS = nil
            }

            if firstSamplePTS == nil {
                firstSamplePTS = rawPTS
            }
            let basePTS = firstSamplePTS ?? rawPTS
            let adjustedPTS = CMTimeSubtract(CMTimeSubtract(rawPTS, basePTS), totalPausedOffset)

            if adjustedPTS < .zero || (lastWrittenPTS.isValid && adjustedPTS <= lastWrittenPTS) {
                return nil
            }

            let needStart = !sessionStarted
            return (adjustedPTS, needStart)
        }

        guard let decision else { return false }
        guard let writer = assetWriter,
              let input = videoInput,
              let adaptor = pixelBufferAdaptor,
              writer.status == .writing,
              input.isReadyForMoreMediaData else {
            return false
        }

        if decision.needStartSession {
            writer.startSession(atSourceTime: .zero)
            stateLock.withLock {
                sessionStarted = true
            }
        }

        let ok = adaptor.append(pixelBuffer, withPresentationTime: decision.adjustedPTS)
        if ok {
            let nowUptime = ProcessInfo.processInfo.systemUptime
            stateLock.withLock {
                if firstFrameUptime == nil {
                    firstFrameUptime = nowUptime
                }
                lastWrittenPTS = decision.adjustedPTS
                writtenFrames += 1
                lastAppendedPixelBuffer = pixelBuffer
            }
        } else if writer.status == .failed, let err = writer.error {
            stateLock.withLock {
                streamFailureError = err
                isRecordingActive = false
            }
        }
        return ok
    }

    func stream(_ stream: SCStream, didStopWithError error: Error) {
        let wasActive: Bool = stateLock.withLock {
            streamFailureError = error
            let active = isRecordingActive
            isRecordingActive = false
            return active
        }

        if wasActive {
            onStreamError?(error)
        }
    }
}

// MARK: - Keyable Recording Panels & Tactile Drag Handle (Never Swallows Button Clicks!)

private final class KeyableRecordingControlPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
}

private final class KeyableDrawingOverlayPanel: NSPanel {
    override var canBecomeKey: Bool { !ignoresMouseEvents }
    override var canBecomeMain: Bool { false }
}

private struct RecordingBarDragGrip: NSViewRepresentable {
    func makeNSView(context: Context) -> GripNSView { GripNSView() }
    func updateNSView(_ nsView: GripNSView, context: Context) {}

    final class GripNSView: NSView {
        private var tracking: NSTrackingArea?

        override func updateTrackingAreas() {
            super.updateTrackingAreas()
            if let existing = tracking { removeTrackingArea(existing) }
            let area = NSTrackingArea(
                rect: bounds,
                options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
                owner: self,
                userInfo: nil
            )
            addTrackingArea(area)
            tracking = area
        }

        override func mouseEntered(with event: NSEvent) {
            NSCursor.openHand.set()
        }

        override func mouseExited(with event: NSEvent) {
            NSCursor.arrow.set()
        }

        override func mouseDown(with event: NSEvent) {
            NSCursor.closedHand.set()
            window?.performDrag(with: event)
            NSCursor.openHand.set()
        }
    }
}

// MARK: - Observable State for Setup Phase & Live Tutorial Recording Phase

@MainActor
final class RecorderSetupState: ObservableObject {
    @Published var mode: ScreenRecordMode
    @Published var selectionRect: CGRect?
    @Published var isLocked: Bool
    @Published var hoveredWindowId: CGWindowID? = nil
    @Published var selectedWindowId: CGWindowID? = nil

    let fullCGImage: CGImage
    let fullNSImage: NSImage
    let overlaySize: CGSize
    let dockBottomInset: CGFloat
    let availableWindows: [SelectableCaptureWindow]

    var onStartRecording: ((CGRect, ScreenRecordMode, CGWindowID?, String) -> Void)?
    var onCancel: (() -> Void)?
    var onUIHoverChanged: ((Bool) -> Void)?
    var onDesiredCursorChanged: ((NSCursor) -> Void)?

    init(
        fullCGImage: CGImage,
        overlaySize: CGSize,
        dockBottomInset: CGFloat = 0,
        availableWindows: [SelectableCaptureWindow],
        initialMode: ScreenRecordMode = .region,
        initialSelectionRect: CGRect? = nil,
        initialLocked: Bool = false
    ) {
        self.fullCGImage = fullCGImage
        self.fullNSImage = NSImage(cgImage: fullCGImage, size: overlaySize)
        self.overlaySize = overlaySize
        self.dockBottomInset = max(0, dockBottomInset)
        self.availableWindows = availableWindows
        self.mode = initialMode
        self.selectionRect = initialSelectionRect
        self.isLocked = initialLocked
    }

    func switchMode(_ newMode: ScreenRecordMode) {
        mode = newMode
        switch newMode {
        case .fullScreen:
            selectedWindowId = nil
            selectionRect = CGRect(origin: .zero, size: overlaySize)
            isLocked = true
        case .window:
            if let first = availableWindows.first {
                selectedWindowId = first.id
                selectionRect = first.overlayRect
                isLocked = true
            } else {
                selectedWindowId = nil
                selectionRect = nil
                isLocked = false
            }
        case .region:
            selectedWindowId = nil
            if selectionRect == CGRect(origin: .zero, size: overlaySize) {
                selectionRect = nil
                isLocked = false
            }
        }
    }

    func selectWindow(_ win: SelectableCaptureWindow) {
        mode = .window
        selectedWindowId = win.id
        selectionRect = win.overlayRect
        isLocked = true
    }

    var currentTargetSummary: String {
        switch mode {
        case .fullScreen:
            return "全屏录制"
        case .window:
            if let id = selectedWindowId, let win = availableWindows.first(where: { $0.id == id }) {
                return win.displayLabel
            }
            return "应用窗口"
        case .region:
            if let r = selectionRect {
                return "区域 \(Int(round(r.width))) × \(Int(round(r.height)))"
            }
            return "框选区域"
        }
    }

    func confirmStart() {
        guard let rect = selectionRect, rect.width >= 20, rect.height >= 20 else { return }
        let targetWinId: CGWindowID? = (mode == .window) ? selectedWindowId : nil
        onStartRecording?(rect, mode, targetWinId, currentTargetSummary)
    }
}

@MainActor
final class LiveTutorialRecordingState: ObservableObject {
    @Published var elapsedSeconds: Int = 0
    @Published var isPaused: Bool = false
    @Published var activeTool: TutorialDrawTool = .pointer
    @Published var selectedColor: ScreenshotAnnotationColor = .crimson
    @Published var selectedStroke: ScreenshotStrokePreset = .medium
    @Published var strokes: [TutorialStroke] = []
    @Published var activeDraft: TutorialStroke? = nil
    @Published var eraserCursorPoint: CGPoint? = nil

    let targetSummary: String
    let canvasSize: CGSize

    var onToolChanged: ((TutorialDrawTool) -> Void)?
    var onTogglePause: (() -> Void)?
    var onStop: (() -> Void)?

    init(
        targetSummary: String,
        canvasSize: CGSize,
        initialTool: TutorialDrawTool = .pointer,
        initialStrokes: [TutorialStroke] = [],
        initialElapsedSeconds: Int = 0
    ) {
        self.targetSummary = targetSummary
        self.canvasSize = canvasSize
        self.activeTool = initialTool
        self.strokes = initialStrokes
        self.elapsedSeconds = initialElapsedSeconds
    }

    var formattedDuration: String {
        let mins = elapsedSeconds / 60
        let secs = elapsedSeconds % 60
        return String(format: "%02d:%02d", mins, secs)
    }

    func selectTool(_ tool: TutorialDrawTool) {
        if activeTool == tool && tool != .pointer {
            activeTool = .pointer
        } else {
            activeTool = tool
        }
        eraserCursorPoint = nil
        onToolChanged?(activeTool)
    }

    func undoLastStroke() {
        _ = strokes.popLast()
    }

    func clearStrokes() {
        strokes.removeAll()
        activeDraft = nil
    }

    func eraseAt(_ pt: CGPoint) {
        eraserCursorPoint = pt
        strokes.removeAll { ScreenRecordingGeometry.strokeHitsEraser($0, eraserPoint: pt, eraserRadius: 20) }
    }
}

// MARK: - Native Screen Recorder Controller (Setup -> Live Silent Recording + Tutorial Overlay -> MP4)

enum ScreenRecordingOutcome {
    case saved(url: URL, durationSeconds: Int, targetSummary: String)
    case cancelled
    case failed(String)
}

@MainActor
final class LiveScreenRecorderController {
    static let shared = LiveScreenRecorderController()

    private var setupPanel: KeyHandlingCapturePanel?
    private var setupKeyMonitor: Any?

    private var drawingWindow: KeyableDrawingOverlayPanel?
    private var borderWindow: NSPanel?
    private var controlWindow: KeyableRecordingControlPanel?
    private var statusItem: NSStatusItem?
    private var timerTask: Task<Void, Never>?

    private var activeRecorder: ScreenCaptureStreamRecorder?
    private var liveState: LiveTutorialRecordingState?
    private var activeCompletion: ((ScreenRecordingOutcome) -> Void)?
    private var isStartingFlow: Bool = false
    private var isStopping: Bool = false
    private var startSessionToken: UInt64 = 0
    private var isStartCancelled: Bool = false
    private var liveStartTask: Task<Void, Never>?

    var isBusy: Bool {
        isStartingFlow || setupPanel != nil || activeRecorder != nil || isStopping
    }

    var isRecordingNow: Bool {
        activeRecorder != nil || (isStartingFlow && liveState != nil && !isStartCancelled)
    }

    func startFlow(
        outputURL: URL,
        appearance: AppAppearance,
        onComplete: @escaping (ScreenRecordingOutcome) -> Void
    ) async {
        // Pressing Screen Record shortcut again while recording immediately stops and saves!
        if isRecordingNow {
            await stopRecordingAndSave()
            return
        }

        if isStartingFlow || isStopping {
            return
        }

        if setupPanel != nil {
            dismissSetupOnly()
            let done = activeCompletion
            activeCompletion = nil
            done?(.cancelled)
            onComplete(.cancelled)
            return
        }

        guard CGPreflightScreenCaptureAccess() else {
            _ = CGRequestScreenCaptureAccess()
            onComplete(.failed("尚未获得 macOS「屏幕录制」权限"))
            return
        }

        isStartingFlow = true
        defer { isStartingFlow = false }

        let mouseLoc = NSEvent.mouseLocation
        guard let targetScreen = NSScreen.screens.first(where: { NSMouseInRect(mouseLoc, $0.frame, false) })
                ?? NSScreen.main
                ?? NSScreen.screens.first else {
            onComplete(.failed("未检测到可录制的显示器"))
            return
        }

        let screenFrame = targetScreen.frame
        let visibleFrame = targetScreen.visibleFrame
        let dockBottomInset = max(0, visibleFrame.minY - screenFrame.minY)
        let scale = max(1.0, targetScreen.backingScaleFactor)
        let targetDisplayID = (targetScreen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)
            .map { CGDirectDisplayID($0.uint32Value) }

        let capturedSetup: (snapshotCG: CGImage, windows: [SelectableCaptureWindow], displayID: CGDirectDisplayID)
        do {
            let ownPID = ProcessInfo.processInfo.processIdentifier
            capturedSetup = try await runWithRecorderTimeout(seconds: 6.0, stage: "初始化屏幕预览") {
                let shareable = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
                guard let foundDisplay = shareable.displays.first(where: { $0.displayID == targetDisplayID }) ?? shareable.displays.first else {
                    throw NSError(domain: "LoomaScreenRecorder", code: 20, userInfo: [NSLocalizedDescriptionKey: "未找到对应显示器"])
                }

                let snapFilter = SCContentFilter(display: foundDisplay, excludingWindows: [])
                let snapConfig = SCStreamConfiguration()
                snapConfig.width = max(1, Int(round(screenFrame.width * scale)))
                snapConfig.height = max(1, Int(round(screenFrame.height * scale)))
                snapConfig.showsCursor = false
                snapConfig.capturesAudio = false
                let snapshotCG = try await SCScreenshotManager.captureImage(contentFilter: snapFilter, configuration: snapConfig)

                // Gather real visible app windows on this display for 1-click App Window recording
                let excludedApps: Set<String> = ["Window Server", "Dock", "Control Center", "Notification Center"]
                var windowList: [SelectableCaptureWindow] = []
                for win in shareable.windows {
                    guard win.isOnScreen, win.windowLayer == 0 else { continue }
                    guard let app = win.owningApplication, app.processID != ownPID else { continue }
                    guard !excludedApps.contains(app.applicationName) else { continue }
                    guard let localRect = ScreenRecordingGeometry.windowRectInDisplayOverlay(
                        scWindowFrame: win.frame,
                        scDisplayFrame: foundDisplay.frame
                    ) else { continue }
                    guard localRect.width >= 120, localRect.height >= 80 else { continue }
                    windowList.append(SelectableCaptureWindow(
                        id: win.windowID,
                        appName: app.applicationName,
                        windowTitle: win.title ?? "",
                        overlayRect: localRect
                    ))
                }

                return (snapshotCG, Array(windowList.prefix(16)), foundDisplay.displayID)
            }
        } catch {
            onComplete(.failed("屏幕采集初始化失败：\(error.localizedDescription)"))
            return
        }

        self.activeCompletion = onComplete

        let setupState = RecorderSetupState(
            fullCGImage: capturedSetup.snapshotCG,
            overlaySize: screenFrame.size,
            dockBottomInset: dockBottomInset,
            availableWindows: capturedSetup.windows,
            initialMode: .region
        )

        setupState.onCancel = { [weak self] in
            guard let self else { return }
            self.dismissSetupOnly()
            let done = self.activeCompletion
            self.activeCompletion = nil
            done?(.cancelled)
        }

        setupState.onStartRecording = { [weak self] selectedRect, recordMode, targetWindowID, targetSummary in
            guard let self else { return }
            self.dismissSetupOnly()
            self.liveStartTask?.cancel()
            self.liveStartTask = Task { @MainActor [weak self] in
                await self?.beginLiveRecording(
                    overlayRect: selectedRect,
                    recordMode: recordMode,
                    targetWindowID: targetWindowID,
                    targetSummary: targetSummary,
                    screenFrame: screenFrame,
                    visibleFrame: visibleFrame,
                    backingScale: scale,
                    displayID: capturedSetup.displayID,
                    outputURL: outputURL,
                    appearance: appearance
                )
            }
        }

        presentSetupPanel(state: setupState, screenFrame: screenFrame, appearance: appearance)
    }

    private func presentSetupPanel(state: RecorderSetupState, screenFrame: NSRect, appearance: AppAppearance) {
        let panel = KeyHandlingCapturePanel(
            contentRect: screenFrame,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.level = .screenSaver
        panel.isOpaque = true
        panel.backgroundColor = .black
        panel.hasShadow = false
        panel.hidesOnDeactivate = false
        panel.isMovable = false
        panel.isMovableByWindowBackground = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
        panel.onCancelRequested = { [weak state] in
            Task { @MainActor in state?.onCancel?() }
        }

        let rootView = RecorderSetupOverlayView(state: state)
            .preferredColorScheme(appearance.colorScheme)
        let hosting = CursorControlledHostingView(rootView: rootView)
        hosting.sizingOptions = []
        hosting.desiredCursor = .crosshair
        hosting.frame = NSRect(origin: .zero, size: screenFrame.size)
        panel.contentView = hosting
        panel.setFrame(screenFrame, display: true)
        self.setupPanel = panel

        state.onUIHoverChanged = { [weak hosting] hovering in
            hosting?.isPointerOverUI = hovering
        }
        state.onDesiredCursorChanged = { [weak hosting] cursor in
            hosting?.desiredCursor = cursor
        }

        setupKeyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak state, weak panel] event in
            guard let state, let panel, panel.isVisible else { return event }
            if event.keyCode == 53 { // Esc cancels
                Task { @MainActor in state.onCancel?() }
                return nil
            }
            if event.keyCode == 36 || event.keyCode == 76 { // Return starts recording when locked
                if state.isLocked && state.selectionRect != nil {
                    Task { @MainActor in state.confirmStart() }
                    return nil
                }
            }
            return event
        }

        NSApp.activate(ignoringOtherApps: true)
        panel.makeKeyAndOrderFront(nil)
        panel.invalidateCursorRects(for: hosting)
        NSCursor.crosshair.set()
    }

    private func dismissSetupOnly() {
        if let m = setupKeyMonitor {
            NSEvent.removeMonitor(m)
            setupKeyMonitor = nil
        }
        setupPanel?.orderOut(nil)
        setupPanel?.close()
        setupPanel = nil
        NSCursor.arrow.set()
    }

    // MARK: - Phase 2: Begin Silent SCStream + Live Tutorial Annotation Windows

    private func beginLiveRecording(
        overlayRect: CGRect,
        recordMode: ScreenRecordMode,
        targetWindowID: CGWindowID?,
        targetSummary: String,
        screenFrame: NSRect,
        visibleFrame: NSRect,
        backingScale: CGFloat,
        displayID: CGDirectDisplayID,
        outputURL: URL,
        appearance: AppAppearance
    ) async {
        guard !isStartingFlow, activeRecorder == nil else { return }
        startSessionToken &+= 1
        let myToken = startSessionToken
        isStartCancelled = false
        isStartingFlow = true
        defer {
            if myToken == startSessionToken {
                isStartingFlow = false
                liveStartTask = nil
            }
        }

        func wasCancelledDuringStart() -> Bool {
            Task.isCancelled || isStartCancelled || myToken != startSessionToken
        }

        let region = ScreenRecordingGeometry.streamRegion(
            overlayRect: overlayRect,
            overlaySize: screenFrame.size,
            backingScale: backingScale
        )
        let appKitRect = ScreenRecordingGeometry.appKitWindowFrame(
            forOverlayRect: region.sourceRect,
            onScreenFrame: screenFrame
        )

        let state = LiveTutorialRecordingState(
            targetSummary: targetSummary,
            canvasSize: region.sourceRect.size,
            initialTool: .pointer
        )
        self.liveState = state

        // 1. Live Tutorial Drawing Overlay (INCLUDED in video capture so highlighter/pen/eraser strokes appear in video!)
        let drawWin = KeyableDrawingOverlayPanel(
            contentRect: appKitRect,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        drawWin.level = .floating
        drawWin.isOpaque = false
        drawWin.backgroundColor = .clear
        drawWin.hasShadow = false
        drawWin.isMovable = false
        drawWin.isMovableByWindowBackground = false
        drawWin.ignoresMouseEvents = true // Default to Pointer/Passthrough mode so user operates target app freely!
        drawWin.hidesOnDeactivate = false
        drawWin.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        let drawHost = CursorControlledHostingView(rootView: TutorialDrawingCanvasView(state: state))
        drawHost.sizingOptions = []
        drawHost.desiredCursor = .crosshair
        drawWin.contentView = drawHost
        drawWin.orderFrontRegardless()
        self.drawingWindow = drawWin

        // 2. Subtle Recording Boundary Indicator (EXCLUDED from video capture!)
        let borderRect = appKitRect.insetBy(dx: -3, dy: -3)
        let bWin = NSPanel(
            contentRect: borderRect,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        bWin.level = .floating
        bWin.isOpaque = false
        bWin.backgroundColor = .clear
        bWin.hasShadow = false
        bWin.ignoresMouseEvents = true
        bWin.hidesOnDeactivate = false
        bWin.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        let borderHost = NSHostingView(rootView: RecordingBorderFrameView())
        borderHost.sizingOptions = []
        bWin.contentView = borderHost
        bWin.orderFrontRegardless()
        self.borderWindow = bWin

        // 3. Floating Draggable Tutorial Control Bar (EXCLUDED from video capture!)
        //    Placed strictly within Dock-safe & MenuBar-safe visible bounds and elevated above macOS Dock level
        //    so Stop / Pause / Draw controls are NEVER obscured by the Dock!
        let barSize = NSSize(width: 676, height: 48)
        let barOrigin = ScreenRecordingGeometry.dockSafeControlBarOrigin(
            recordingRect: appKitRect,
            barSize: barSize,
            screenFrame: screenFrame,
            visibleFrame: visibleFrame
        )

        let ctrlWin = KeyableRecordingControlPanel(
            contentRect: NSRect(origin: barOrigin, size: barSize),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        ctrlWin.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.statusWindow)) + 2)
        ctrlWin.isOpaque = false
        ctrlWin.backgroundColor = .clear
        ctrlWin.hasShadow = false
        ctrlWin.isMovable = true
        ctrlWin.isMovableByWindowBackground = false
        ctrlWin.hidesOnDeactivate = false
        ctrlWin.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        let ctrlHost = NSHostingView(rootView: LiveRecordingControlBarView(state: state).preferredColorScheme(appearance.colorScheme))
        ctrlHost.sizingOptions = []
        ctrlWin.contentView = ctrlHost
        ctrlWin.orderFrontRegardless()
        self.controlWindow = ctrlWin

        // Wire live toolbar callbacks
        state.onToolChanged = { [weak drawWin, weak drawHost, weak ctrlWin] tool in
            let passthrough = (tool == .pointer)
            drawWin?.ignoresMouseEvents = passthrough
            drawHost?.desiredCursor = passthrough ? .arrow : .crosshair
            if !passthrough {
                drawWin?.orderFrontRegardless()
                ctrlWin?.orderFrontRegardless()
                NSCursor.crosshair.set()
            } else {
                NSCursor.arrow.set()
            }
        }
        state.onTogglePause = { [weak self, weak state] in
            guard let self, let state else { return }
            state.isPaused.toggle()
            self.activeRecorder?.setPaused(state.isPaused)
            self.updateMenuBarBadge()
        }
        state.onStop = { [weak self] in
            Task { @MainActor [weak self] in
                await self?.stopRecordingAndSave()
            }
        }

        // 4. macOS Menu Bar live stop pill (always accessible even if user hides/moves control bar)
        installMenuBarStatusItem()

        // 5. Fetch ONE coherent SCShareableContent snapshot so freshDisplay & excluded windows always come from the same snapshot!
        let excludedIDs: Set<CGWindowID> = [
            CGWindowID(bWin.windowNumber),
            CGWindowID(ctrlWin.windowNumber)
        ]

        try? await Task.sleep(nanoseconds: 80_000_000)
        if wasCancelledDuringStart() {
            cleanupLiveUI()
            return
        }

        let filter: SCContentFilter
        let freshDisplaySize: CGSize
        let isSingleWindowCapture: Bool
        let outputW: Int
        let outputH: Int
        do {
            let prepared = try await runWithRecorderTimeout(seconds: 6.0, stage: "准备录屏采集通道") {
                let latestShareable = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
                guard let freshDisplay = latestShareable.displays.first(where: { $0.displayID == displayID }) ?? latestShareable.displays.first else {
                    throw NSError(domain: "LoomaScreenRecorder", code: 21, userInfo: [NSLocalizedDescriptionKey: "目标显示器不可用"])
                }

                // True single-window ScreenCaptureKit filter when recording a specific app window:
                // Moving or covering the target window mid-recording NEVER leaks other apps into the video!
                if recordMode == .window,
                   let winID = targetWindowID,
                   let targetSCWindow = latestShareable.windows.first(where: { $0.windowID == winID }) {
                    let winFilter = SCContentFilter(desktopIndependentWindow: targetSCWindow)
                    let winW = ScreenRecordingGeometry.evenH264Dimension(Int(round(targetSCWindow.frame.width * backingScale)))
                    let winH = ScreenRecordingGeometry.evenH264Dimension(Int(round(targetSCWindow.frame.height * backingScale)))
                    return (winFilter, freshDisplay.frame.size, true, winW, winH)
                }

                let excludeSCWins = latestShareable.windows.filter { excludedIDs.contains($0.windowID) }
                let contentFilter = SCContentFilter(display: freshDisplay, excludingWindows: excludeSCWins)
                return (contentFilter, freshDisplay.frame.size, false, region.outputWidthPx, region.outputHeightPx)
            }
            filter = prepared.0
            freshDisplaySize = prepared.1
            isSingleWindowCapture = prepared.2
            outputW = prepared.3
            outputH = prepared.4
        } catch {
            cleanupLiveUI()
            if !wasCancelledDuringStart() {
                let done = activeCompletion
                activeCompletion = nil
                done?(.failed("初始化屏幕录制失败：\(error.localizedDescription)"))
            }
            return
        }

        if wasCancelledDuringStart() {
            cleanupLiveUI()
            return
        }

        let recorder = ScreenCaptureStreamRecorder(
            outputURL: outputURL,
            outputWidth: outputW,
            outputHeight: outputH
        )
        recorder.onStreamError = { [weak self] err in
            Task { @MainActor [weak self] in
                guard let self, !self.isStopping else { return }
                self.cleanupLiveUI()
                self.activeRecorder = nil
                let done = self.activeCompletion
                self.activeCompletion = nil
                done?(.failed("录屏中断：\(err.localizedDescription)"))
            }
        }

        do {
            try await recorder.start(
                filter: filter,
                sourceRect: region.sourceRect,
                displaySize: freshDisplaySize,
                isDesktopIndependentWindow: isSingleWindowCapture
            )
            // CRITICAL RACE GUARD: if user clicked Stop while `recorder.start` was in flight,
            // immediately tear down the newly started capture stream and delete any temp file!
            if wasCancelledDuringStart() {
                _ = try? await recorder.stop()
                try? FileManager.default.removeItem(at: outputURL)
                cleanupLiveUI()
                return
            }
            self.activeRecorder = recorder
            startElapsedTimer()
        } catch {
            cleanupLiveUI()
            if !wasCancelledDuringStart() {
                let done = activeCompletion
                activeCompletion = nil
                done?(.failed("启动屏幕录制失败：\(error.localizedDescription)"))
            }
        }
    }

    func stopRecordingAndSave() async {
        guard !isStopping else { return }
        guard let recorder = activeRecorder else {
            // User clicked Stop while `beginLiveRecording` was still initializing SCStream:
            // cancel the pending start so the late start callback tears down its stream cleanly!
            isStartCancelled = true
            startSessionToken &+= 1
            liveStartTask?.cancel()
            liveStartTask = nil
            cleanupLiveUI()
            let done = activeCompletion
            activeCompletion = nil
            done?(.cancelled)
            return
        }
        isStopping = true
        defer { isStopping = false }

        activeRecorder = nil
        let duration = liveState?.elapsedSeconds ?? 0
        let summary = liveState?.targetSummary ?? "屏幕录制"
        cleanupLiveUI()

        let done = activeCompletion
        activeCompletion = nil

        do {
            let result = try await recorder.stop()
            done?(.saved(url: result.url, durationSeconds: max(1, duration), targetSummary: summary))
        } catch {
            done?(.failed(error.localizedDescription))
        }
    }

    private func startElapsedTimer() {
        timerTask?.cancel()
        timerTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 1_000_000_000)
                guard !Task.isCancelled else { return }
                await MainActor.run { [weak self] in
                    guard let self, let state = self.liveState else { return }
                    if !state.isPaused {
                        state.elapsedSeconds += 1
                        self.updateMenuBarBadge()
                    }
                }
            }
        }
    }

    private func installMenuBarStatusItem() {
        removeMenuBarStatusItem()
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        if let btn = item.button {
            btn.action = #selector(handleMenuBarStopClick)
            btn.target = self
            btn.toolTip = "点击停止拾光屏幕录制并保存视频"
        }
        statusItem = item
        updateMenuBarBadge()
    }

    private func updateMenuBarBadge() {
        guard let btn = statusItem?.button, let state = liveState else { return }
        let prefix = state.isPaused ? "⏸" : "●"
        let text = " \(prefix) \(state.formattedDuration) 停止"
        let attrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .bold),
            .foregroundColor: state.isPaused ? NSColor.systemOrange : NSColor.systemRed
        ]
        btn.attributedTitle = NSAttributedString(string: text, attributes: attrs)
    }

    @objc private func handleMenuBarStopClick() {
        Task { @MainActor in
            await stopRecordingAndSave()
        }
    }

    private func removeMenuBarStatusItem() {
        if let item = statusItem {
            NSStatusBar.system.removeStatusItem(item)
            statusItem = nil
        }
    }

    private func cleanupLiveUI() {
        timerTask?.cancel()
        timerTask = nil
        removeMenuBarStatusItem()
        drawingWindow?.orderOut(nil)
        drawingWindow?.close()
        drawingWindow = nil
        borderWindow?.orderOut(nil)
        borderWindow?.close()
        borderWindow = nil
        controlWindow?.orderOut(nil)
        controlWindow?.close()
        controlWindow = nil
        liveState = nil
        NSCursor.arrow.set()
    }
}

// MARK: - Phase 1 SwiftUI Setup Overlay (Region / App Window / Full Screen)

struct RecorderSetupOverlayView: View {
    @ObservedObject var state: RecorderSetupState
    @State private var dragOrigin: CGPoint? = nil
    @State private var isHoveringTopBar: Bool = false
    @State private var isHoveringActionPill: Bool = false

    private func syncHover() {
        state.onUIHoverChanged?(isHoveringTopBar || isHoveringActionPill)
    }

    var body: some View {
        let W = state.overlaySize.width
        let H = state.overlaySize.height

        ZStack(alignment: .topLeading) {
            // 1. Frozen 1:1 screen preview
            Image(nsImage: state.fullNSImage)
                .resizable()
                .interpolation(.none)
                .frame(width: W, height: H)
                .allowsHitTesting(false)

            // 2. Dimmed overlay outside selected recording area
            RecorderDimCutoutShape(cutout: state.selectionRect)
                .fill(Color.black.opacity(0.44), style: FillStyle(eoFill: true))
                .frame(width: W, height: H)
                .allowsHitTesting(false)

            // 3. Canvas gesture layer (region drag OR click-to-pick window)
            Color.clear
                .frame(width: W, height: H)
                .contentShape(Rectangle())
                .gesture(
                    DragGesture(minimumDistance: 0, coordinateSpace: .local)
                        .onChanged { value in
                            if state.mode == .region {
                                if dragOrigin == nil {
                                    dragOrigin = clamped(value.startLocation)
                                }
                                let p1 = dragOrigin ?? clamped(value.startLocation)
                                let p2 = clamped(value.location)
                                state.selectionRect = CGRect(
                                    x: min(p1.x, p2.x),
                                    y: min(p1.y, p2.y),
                                    width: abs(p2.x - p1.x),
                                    height: abs(p2.y - p1.y)
                                )
                                state.isLocked = false
                            } else if state.mode == .window {
                                let loc = clamped(value.location)
                                if let hit = state.availableWindows.first(where: { $0.overlayRect.contains(loc) }) {
                                    state.selectWindow(hit)
                                }
                            }
                        }
                        .onEnded { value in
                            defer { dragOrigin = nil }
                            if state.mode == .region {
                                if let r = state.selectionRect, r.width >= 20, r.height >= 20 {
                                    state.isLocked = true
                                } else {
                                    state.selectionRect = nil
                                    state.isLocked = false
                                }
                            } else if state.mode == .window {
                                let loc = clamped(value.location)
                                if let hit = state.availableWindows.first(where: { $0.overlayRect.contains(loc) }) {
                                    state.selectWindow(hit)
                                }
                            }
                        }
                )

            // 4. Crimson Dashed Selection Frame + Target Badge (strictly non-hit-testing, offset-positioned!)
            if let rect = state.selectionRect, rect.width >= 8, rect.height >= 8 {
                Rectangle()
                    .stroke(Color(hex: 0xEF4444), style: StrokeStyle(lineWidth: 2, dash: [7, 5]))
                    .frame(width: rect.width, height: rect.height)
                    .offset(x: rect.minX, y: rect.minY)
                    .allowsHitTesting(false)

                let topSafeLimit: CGFloat = (state.mode == .window) ? 124 : 76
                let badgeX = max(14, min(W - 240, rect.minX))
                let badgeY = rect.minY >= topSafeLimit ? (rect.minY - 30) : (rect.maxY - 34)
                HStack(spacing: 6) {
                    Circle().fill(Color(hex: 0xEF4444)).frame(width: 7, height: 7)
                    Text(state.currentTargetSummary)
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(.white)
                    Text("· 静音 MP4")
                        .font(.system(size: 10.5, weight: .medium))
                        .foregroundStyle(.white.opacity(0.72))
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 4)
                .background(Capsule().fill(Color(hex: 0x161822).opacity(0.88)))
                .overlay(Capsule().strokeBorder(.white.opacity(0.18), lineWidth: 0.8))
                .offset(x: badgeX, y: max(14, min(H - 34, badgeY)))
                .allowsHitTesting(false)
            }

            // 5. Start Recording / Cancel Action Pill — strictly Dock-safe & tight .offset positioned
            if state.isLocked, let rect = state.selectionRect {
                let pillW: CGFloat = 276
                let pillH: CGFloat = 44
                let pillLeft = max(16, min(W - pillW - 16, rect.midX - pillW * 0.5))
                let topSafeMinY: CGFloat = (state.mode == .window) ? 124 : 84
                let pillTop = ScreenRecordingGeometry.dockSafeOverlayPillTop(
                    selectionRect: rect,
                    pillHeight: pillH,
                    overlayHeight: H,
                    dockBottomInset: state.dockBottomInset,
                    topSafeMinY: topSafeMinY,
                    gap: 12
                ).topY

                HStack(spacing: 8) {
                    Button {
                        state.onCancel?()
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: "xmark")
                                .font(.system(size: 11, weight: .bold))
                            Text("取消 (Esc)")
                                .font(.system(size: 12, weight: .medium))
                        }
                        .foregroundStyle(.white.opacity(0.85))
                        .padding(.horizontal, 12)
                        .frame(height: 32)
                        .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(.white.opacity(0.10)))
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .pointingHand()

                    Button {
                        state.confirmStart()
                    } label: {
                        HStack(spacing: 6) {
                            Circle().fill(.white).frame(width: 8, height: 8)
                            Text("开始录制 (↩)")
                                .font(.system(size: 12.5, weight: .bold))
                        }
                        .foregroundStyle(.white)
                        .padding(.horizontal, 16)
                        .frame(height: 32)
                        .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color(hex: 0xEF4444)))
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .pointingHand()
                }
                .padding(.horizontal, 8)
                .frame(width: pillW, height: pillH)
                .background(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill(Color(hex: 0x161923).opacity(0.94))
                        .shadow(color: .black.opacity(0.40), radius: 16, y: 6)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .strokeBorder(.white.opacity(0.18), lineWidth: 1)
                )
                .onHover { hovering in
                    isHoveringActionPill = hovering
                    syncHover()
                }
                .offset(x: pillLeft, y: pillTop)
            }
        }
        .frame(width: W, height: H)
        // 6. Top Mode Switcher Bar anchored strictly to its compact bounds via .overlay(alignment: .top)
        //    so it NEVER creates a fullscreen .position/.onHover hit trap over the canvas!
        .overlay(alignment: .top) {
            VStack(spacing: 8) {
                HStack(spacing: 4) {
                    ForEach(ScreenRecordMode.allCases) { m in
                        let active = state.mode == m
                        Button {
                            state.switchMode(m)
                        } label: {
                            HStack(spacing: 5) {
                                Image(systemName: m.icon)
                                    .font(.system(size: 11.5, weight: .semibold))
                                Text(m.label)
                                    .font(.system(size: 12, weight: active ? .bold : .medium))
                            }
                            .foregroundStyle(active ? .white : .white.opacity(0.8))
                            .padding(.horizontal, 11)
                            .padding(.vertical, 6)
                            .background(
                                Capsule(style: .continuous)
                                    .fill(active ? Color(hex: 0xEF4444) : Color.clear)
                            )
                            .contentShape(Capsule())
                        }
                        .buttonStyle(.plain)
                        .pointingHand()
                    }

                    Rectangle().fill(.white.opacity(0.16)).frame(width: 1, height: 18).padding(.horizontal, 4)

                    HStack(spacing: 4) {
                        Image(systemName: "speaker.slash.fill")
                            .font(.system(size: 10.5))
                            .foregroundStyle(.white.opacity(0.72))
                        Text("静音教程录屏")
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(.white.opacity(0.78))
                    }
                    .padding(.trailing, 6)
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
                    syncHover()
                }

                if state.mode == .window && !state.availableWindows.isEmpty {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 6) {
                            ForEach(state.availableWindows) { win in
                                let sel = state.selectedWindowId == win.id
                                Button {
                                    state.selectWindow(win)
                                } label: {
                                    HStack(spacing: 5) {
                                        Image(systemName: "macwindow")
                                            .font(.system(size: 10.5))
                                        Text(win.displayLabel)
                                            .font(.system(size: 11, weight: sel ? .semibold : .medium))
                                            .lineLimit(1)
                                    }
                                    .foregroundStyle(sel ? .white : .white.opacity(0.84))
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 5)
                                    .background(
                                        Capsule(style: .continuous)
                                            .fill(sel ? Color(hex: 0xEF4444) : Color(hex: 0x1A1E2B).opacity(0.9))
                                    )
                                    .overlay(
                                        Capsule().strokeBorder(.white.opacity(sel ? 0.35 : 0.14), lineWidth: 0.9)
                                    )
                                }
                                .buttonStyle(.plain)
                                .pointingHand()
                            }
                        }
                        .padding(.horizontal, 8)
                    }
                    .frame(maxWidth: min(W - 80, 760))
                    .onHover { hovering in
                        isHoveringTopBar = hovering
                        syncHover()
                    }
                }
            }
            .padding(.top, 22)
        }
        .onChange(of: state.mode) { _, newMode in
            state.onDesiredCursorChanged?(newMode == .fullScreen ? .arrow : .crosshair)
        }
        .onChange(of: state.isLocked) { _, locked in
            if !locked {
                isHoveringActionPill = false
                syncHover()
            }
        }
    }

    private func clamped(_ p: CGPoint) -> CGPoint {
        CGPoint(
            x: max(0, min(state.overlaySize.width, p.x)),
            y: max(0, min(state.overlaySize.height, p.y))
        )
    }
}

private struct RecorderDimCutoutShape: Shape {
    var cutout: CGRect?

    func path(in rect: CGRect) -> Path {
        var p = Path()
        p.addRect(rect)
        if let cutout, cutout.width >= 4, cutout.height >= 4 {
            p.addRect(cutout)
        }
        return p
    }
}

// MARK: - Phase 2 Views: Live Tutorial Drawing Overlay + Border + Excluded Control Pill

struct TutorialDrawingCanvasView: View {
    @ObservedObject var state: LiveTutorialRecordingState

    var body: some View {
        let allItems = state.strokes + (state.activeDraft.map { [$0] } ?? [])

        ZStack {
            Canvas { context, _ in
                for item in allItems {
                    drawTutorialStroke(item, context: &context)
                }
            }
            .allowsHitTesting(false)

            // Visual eraser ring while dragging eraser
            if state.activeTool == .eraser, let pt = state.eraserCursorPoint {
                Circle()
                    .strokeBorder(.white, lineWidth: 1.8)
                    .background(Circle().fill(Color(hex: 0xEF4444).opacity(0.22)))
                    .frame(width: 34, height: 34)
                    .position(pt)
                    .allowsHitTesting(false)
            }

            if state.activeTool != .pointer {
                Color.white.opacity(0.001)
                    .contentShape(Rectangle())
                    .gesture(
                        DragGesture(minimumDistance: 0, coordinateSpace: .local)
                            .onChanged { value in
                                handleDrawChanged(value)
                            }
                            .onEnded { _ in
                                handleDrawEnded()
                            }
                    )
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func handleDrawChanged(_ value: DragGesture.Value) {
        let loc = value.location
        let start = value.startLocation

        if state.activeTool == .eraser {
            state.eraseAt(loc)
            return
        }

        if state.activeDraft == nil {
            let kind: TutorialStroke.Kind
            switch state.activeTool {
            case .pen:
                kind = .freehand(points: [start, loc], isHighlighter: false)
            case .highlighter:
                kind = .freehand(points: [start, loc], isHighlighter: true)
            case .rectangle:
                kind = .rectangle(start: start, end: loc)
            case .arrow:
                kind = .arrow(start: start, end: loc)
            case .pointer, .eraser:
                return
            }
            state.activeDraft = TutorialStroke(kind: kind, color: state.selectedColor, stroke: state.selectedStroke)
        } else if var draft = state.activeDraft {
            switch draft.kind {
            case .freehand(var pts, let isHi):
                if let last = pts.last, hypot(last.x - loc.x, last.y - loc.y) < 1.8 { return }
                pts.append(loc)
                draft.kind = .freehand(points: pts, isHighlighter: isHi)
            case .rectangle(let s, _):
                draft.kind = .rectangle(start: s, end: loc)
            case .arrow(let s, _):
                draft.kind = .arrow(start: s, end: loc)
            }
            state.activeDraft = draft
        }
    }

    private func handleDrawEnded() {
        if state.activeTool == .eraser {
            state.eraserCursorPoint = nil
            return
        }
        if let draft = state.activeDraft {
            state.strokes.append(draft)
            state.activeDraft = nil
        }
    }

    private func drawTutorialStroke(_ item: TutorialStroke, context: inout GraphicsContext) {
        let lw = item.stroke.baseLineWidth

        switch item.kind {
        case .freehand(let pts, let isHi):
            guard pts.count >= 2 else { return }
            var path = Path()
            path.move(to: pts[0])
            for i in 1..<pts.count {
                let mid = CGPoint(x: (pts[i - 1].x + pts[i].x) * 0.5, y: (pts[i - 1].y + pts[i].y) * 0.5)
                path.addQuadCurve(to: mid, control: pts[i - 1])
            }
            if let last = pts.last { path.addLine(to: last) }
            let col = isHi ? item.color.swiftUIColor.opacity(0.40) : item.color.swiftUIColor
            context.stroke(
                path,
                with: .color(col),
                style: StrokeStyle(lineWidth: isHi ? lw * 4.2 : lw, lineCap: .round, lineJoin: .round)
            )

        case .rectangle(let s, let e):
            let rect = CGRect(x: min(s.x, e.x), y: min(s.y, e.y), width: abs(e.x - s.x), height: abs(e.y - s.y))
            guard rect.width > 2, rect.height > 2 else { return }
            let corner = min(8, min(rect.width, rect.height) * 0.22)
            context.stroke(Path(roundedRect: rect, cornerRadius: corner), with: .color(item.color.swiftUIColor), lineWidth: lw)

        case .arrow(let p1, let p2):
            let dx = p2.x - p1.x
            let dy = p2.y - p1.y
            guard hypot(dx, dy) > 6 else { return }
            let angle = atan2(dy, dx)
            let headLen = max(14, lw * 3.8)
            let spread: CGFloat = .pi / 6.2
            let shaftEnd = CGPoint(x: p2.x - cos(angle) * headLen * 0.65, y: p2.y - sin(angle) * headLen * 0.65)
            var shaft = Path()
            shaft.move(to: p1)
            shaft.addLine(to: shaftEnd)
            context.stroke(shaft, with: .color(item.color.swiftUIColor), style: StrokeStyle(lineWidth: lw, lineCap: .round))

            let w1 = CGPoint(x: p2.x - headLen * cos(angle - spread), y: p2.y - headLen * sin(angle - spread))
            let w2 = CGPoint(x: p2.x - headLen * cos(angle + spread), y: p2.y - headLen * sin(angle + spread))
            var head = Path()
            head.move(to: p2)
            head.addLine(to: w1)
            head.addLine(to: w2)
            head.closeSubpath()
            context.fill(head, with: .color(item.color.swiftUIColor))
        }
    }
}

private struct RecordingBorderFrameView: View {
    var body: some View {
        Rectangle()
            .stroke(Color(hex: 0xEF4444).opacity(0.88), style: StrokeStyle(lineWidth: 2, dash: [8, 5]))
            .padding(1)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

struct LiveRecordingControlBarView: View {
    @ObservedObject var state: LiveTutorialRecordingState

    private let palette: [ScreenshotAnnotationColor] = [.crimson, .amber, .emerald, .cobalt, .violet]

    var body: some View {
        HStack(spacing: 6) {
            // Dedicated left drag handle (moves floating bar without ever intercepting button clicks!)
            ZStack {
                Image(systemName: "line.3.horizontal")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.45))
                RecordingBarDragGrip()
            }
            .frame(width: 18, height: 30)
            .help("按住拖动悬浮控制栏")

            // Live REC timer pill
            HStack(spacing: 6) {
                Circle()
                    .fill(state.isPaused ? DS.warmAmber : Color(hex: 0xEF4444))
                    .frame(width: 8, height: 8)
                Text(state.formattedDuration)
                    .font(.system(size: 12, weight: .bold, design: .monospaced))
                    .foregroundStyle(.white)
            }
            .padding(.horizontal, 9)
            .padding(.vertical, 5)
            .background(Capsule().fill(.white.opacity(0.08)))

            barDivider

            // Tutorial live tools (Pointer / Pen / Highlighter / Rect / Arrow / Eraser)
            HStack(spacing: 2) {
                ForEach(TutorialDrawTool.allCases) { tool in
                    let active = state.activeTool == tool
                    Button {
                        state.selectTool(tool)
                    } label: {
                        Image(systemName: tool.icon)
                            .font(.system(size: 12.5, weight: .semibold))
                            .foregroundStyle(active ? .white : .white.opacity(0.82))
                            .frame(width: 30, height: 30)
                            .background(
                                RoundedRectangle(cornerRadius: 7, style: .continuous)
                                    .fill(active ? (tool == .eraser ? DS.warmAmber : DS.accent) : Color.clear)
                            )
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .pointingHand()
                    .help(tool.label)
                }
            }

            barDivider

            // Compact 5-color dots
            HStack(spacing: 5) {
                ForEach(palette) { col in
                    let active = state.selectedColor == col
                    Button {
                        state.selectedColor = col
                        if state.activeTool == .pointer || state.activeTool == .eraser {
                            state.selectTool(.highlighter)
                        }
                    } label: {
                        Circle()
                            .fill(col.swiftUIColor)
                            .frame(width: 13.5, height: 13.5)
                            .overlay(Circle().strokeBorder(.white, lineWidth: active ? 2 : 0.6))
                            .scaleEffect(active ? 1.15 : 1.0)
                    }
                    .buttonStyle(.plain)
                    .pointingHand()
                }
            }

            barDivider

            // Undo & Clear live tutorial marks
            Button {
                state.undoLastStroke()
            } label: {
                Image(systemName: "arrow.uturn.backward")
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(state.strokes.isEmpty ? .white.opacity(0.28) : .white.opacity(0.86))
                    .frame(width: 26, height: 28)
            }
            .buttonStyle(.plain)
            .disabled(state.strokes.isEmpty)
            .pointingHand(!state.strokes.isEmpty)
            .help("撤销上一笔")

            Button {
                state.clearStrokes()
            } label: {
                Image(systemName: "trash")
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(state.strokes.isEmpty ? .white.opacity(0.28) : Color(hex: 0xFCA5A5))
                    .frame(width: 26, height: 28)
            }
            .buttonStyle(.plain)
            .disabled(state.strokes.isEmpty)
            .pointingHand(!state.strokes.isEmpty)
            .help("一键清空全部标注")

            barDivider

            // Pause / Resume
            Button {
                state.onTogglePause?()
            } label: {
                Image(systemName: state.isPaused ? "play.fill" : "pause.fill")
                    .font(.system(size: 11.5, weight: .bold))
                    .foregroundStyle(state.isPaused ? DS.warmAmber : .white.opacity(0.88))
                    .frame(width: 28, height: 28)
                    .background(RoundedRectangle(cornerRadius: 7).fill(.white.opacity(0.08)))
            }
            .buttonStyle(.plain)
            .pointingHand()
            .help(state.isPaused ? "继续录制" : "暂停录制")

            // Stop & Save MP4
            Button {
                state.onStop?()
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: "stop.fill")
                        .font(.system(size: 10, weight: .bold))
                    Text("停止")
                        .font(.system(size: 12, weight: .bold))
                }
                .foregroundStyle(.white)
                .padding(.horizontal, 12)
                .frame(height: 30)
                .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color(hex: 0xEF4444)))
            }
            .buttonStyle(.plain)
            .pointingHand()
            .help("停止录制并保存为静音 .mp4 视频")
        }
        .padding(.horizontal, 10)
        .frame(width: 676, height: 48)
        .background(
            RoundedRectangle(cornerRadius: 13, style: .continuous)
                .fill(Color(hex: 0x151822).opacity(0.94))
                .shadow(color: .black.opacity(0.42), radius: 16, y: 6)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 13, style: .continuous)
                .strokeBorder(.white.opacity(0.18), lineWidth: 1)
        )
    }

    private var barDivider: some View {
        Rectangle()
            .fill(.white.opacity(0.15))
            .frame(width: 1, height: 18)
    }
}
