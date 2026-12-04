import Foundation
import AppKit
import SwiftUI
import CoreGraphics
import ApplicationServices

// MARK: - Pin Annotation & In-Place Translation Models (Normalized 0...1 Image Coordinates)

enum PinAnnotateTool: String, CaseIterable, Identifiable {
    case pen
    case highlighter
    case rectangle
    case arrow
    case eraser

    var id: String { rawValue }

    var label: String {
        switch self {
        case .pen: return "画笔"
        case .highlighter: return "马克笔"
        case .rectangle: return "矩形框"
        case .arrow: return "箭头"
        case .eraser: return "橡皮擦"
        }
    }

    var icon: String {
        switch self {
        case .pen: return "scribble.variable"
        case .highlighter: return "highlighter"
        case .rectangle: return "rectangle"
        case .arrow: return "arrow.up.right"
        case .eraser: return "eraser.fill"
        }
    }
}

struct PinTranslatedOverlayBlock: Identifiable, Equatable {
    let id: UUID
    let originalText: String
    let translatedText: String
    /// Normalized top-left rect (`0...1`) over the image.
    let normalizedRect: CGRect
    let bgRed: Double
    let bgGreen: Double
    let bgBlue: Double
    let isLightBackground: Bool
}

struct PinAnnotationStroke: Identifiable, Equatable {
    enum Kind: Equatable {
        case freehand(points: [CGPoint], isHighlighter: Bool)
        case rectangle(start: CGPoint, end: CGPoint)
        case arrow(start: CGPoint, end: CGPoint)
    }

    var id: UUID = UUID()
    var kind: Kind
    var color: ScreenshotAnnotationColor
    var stroke: ScreenshotStrokePreset = .medium
}

// MARK: - Individual Pinned Photo Item (Preserves Strokes & Translations Across Roll / Detached Transitions)

@MainActor
final class PinnedPhotoItem: Identifiable, ObservableObject {
    let id: UUID
    let indexNumber: Int
    let baseCGImage: CGImage
    let baseNSImage: NSImage
    let basePNGData: Data
    let originalLogicalSize: NSSize
    var preferredDisplaySize: NSSize

    @Published var strokes: [PinAnnotationStroke] = []
    @Published var activeDraft: PinAnnotationStroke? = nil

    @Published var isTranslating: Bool = false
    @Published var showTranslationOverlay: Bool = false
    @Published var translatedBlocks: [PinTranslatedOverlayBlock] = []

    init(
        id: UUID = UUID(),
        indexNumber: Int,
        baseCGImage: CGImage,
        baseNSImage: NSImage,
        basePNGData: Data,
        originalLogicalSize: NSSize
    ) {
        self.id = id
        self.indexNumber = indexNumber
        self.baseCGImage = baseCGImage
        self.baseNSImage = baseNSImage
        self.basePNGData = basePNGData
        self.originalLogicalSize = originalLogicalSize
        self.preferredDisplaySize = originalLogicalSize
    }

    var dimensionText: String {
        "\(Int(round(originalLogicalSize.width)))×\(Int(round(originalLogicalSize.height)))"
    }

    func undoStroke() {
        _ = strokes.popLast()
    }

    func clearStrokes() {
        strokes.removeAll()
        activeDraft = nil
    }

    func eraseNormalized(at normPt: CGPoint) {
        let radius: CGFloat = 0.042
        strokes.removeAll { stroke in
            switch stroke.kind {
            case .freehand(let pts, _):
                if pts.count == 1 {
                    return hypot(normPt.x - pts[0].x, normPt.y - pts[0].y) <= radius
                }
                for i in 1..<pts.count {
                    if ScreenRecordingGeometry.distanceToSegment(point: normPt, a: pts[i - 1], b: pts[i]) <= radius {
                        return true
                    }
                }
                return false
            case .rectangle(let s, let e):
                let minX = min(s.x, e.x), maxX = max(s.x, e.x)
                let minY = min(s.y, e.y), maxY = max(s.y, e.y)
                let tl = CGPoint(x: minX, y: minY), tr = CGPoint(x: maxX, y: minY)
                let br = CGPoint(x: maxX, y: maxY), bl = CGPoint(x: minX, y: maxY)
                return ScreenRecordingGeometry.distanceToSegment(point: normPt, a: tl, b: tr) <= radius
                    || ScreenRecordingGeometry.distanceToSegment(point: normPt, a: tr, b: br) <= radius
                    || ScreenRecordingGeometry.distanceToSegment(point: normPt, a: br, b: bl) <= radius
                    || ScreenRecordingGeometry.distanceToSegment(point: normPt, a: bl, b: tl) <= radius
            case .arrow(let s, let e):
                return ScreenRecordingGeometry.distanceToSegment(point: normPt, a: s, b: e) <= radius
            }
        }
    }

    /// Composites the original Retina CGImage with live annotations and active in-place translations into a crisp PNG.
    func renderCompositePNGData() -> Data {
        guard !strokes.isEmpty || (showTranslationOverlay && !translatedBlocks.isEmpty) else {
            return basePNGData
        }

        let w = baseCGImage.width
        let h = baseCGImage.height
        let cs = CGColorSpaceCreateDeviceRGB()
        guard let ctx = CGContext(
            data: nil,
            width: w,
            height: h,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: cs,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else {
            return basePNGData
        }

        ctx.draw(baseCGImage, in: CGRect(x: 0, y: 0, width: w, height: h))
        ctx.saveGState()
        ctx.translateBy(x: 0, y: CGFloat(h))
        ctx.scaleBy(x: 1, y: -1)

        let canvasSize = CGSize(width: w, height: h)
        let scaleFactor = max(1.0, min(CGFloat(w), CGFloat(h)) / 520.0)

        if showTranslationOverlay && !translatedBlocks.isEmpty {
            let nsCtx = NSGraphicsContext(cgContext: ctx, flipped: true)
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = nsCtx
            for block in translatedBlocks {
                let r = CGRect(
                    x: block.normalizedRect.minX * canvasSize.width,
                    y: block.normalizedRect.minY * canvasSize.height,
                    width: block.normalizedRect.width * canvasSize.width,
                    height: block.normalizedRect.height * canvasSize.height
                ).insetBy(dx: -3 * scaleFactor, dy: -2 * scaleFactor)

                let bgColor = NSColor(srgbRed: block.bgRed, green: block.bgGreen, blue: block.bgBlue, alpha: 0.94)
                bgColor.setFill()
                NSBezierPath(roundedRect: r, xRadius: 4 * scaleFactor, yRadius: 4 * scaleFactor).fill()

                let fgColor: NSColor = block.isLightBackground ? NSColor(srgbRed: 0.10, green: 0.10, blue: 0.12, alpha: 1) : .white
                let fontSize = max(11 * scaleFactor, min(r.height * 0.72, 28 * scaleFactor))
                let attrs: [NSAttributedString.Key: Any] = [
                    .font: NSFont.systemFont(ofSize: fontSize, weight: .semibold),
                    .foregroundColor: fgColor
                ]
                (block.translatedText as NSString).draw(in: r.insetBy(dx: 2, dy: 1), withAttributes: attrs)
            }
            NSGraphicsContext.restoreGraphicsState()
        }

        for item in strokes {
            let lw = item.stroke.baseLineWidth * scaleFactor
            switch item.kind {
            case .freehand(let pts, let isHi):
                guard pts.count >= 2 else { continue }
                let path = CGMutablePath()
                path.move(to: CGPoint(x: pts[0].x * canvasSize.width, y: pts[0].y * canvasSize.height))
                for pt in pts.dropFirst() {
                    path.addLine(to: CGPoint(x: pt.x * canvasSize.width, y: pt.y * canvasSize.height))
                }
                let col = isHi ? item.color.nsColor.withAlphaComponent(0.38).cgColor : item.color.cgColor
                ctx.setStrokeColor(col)
                ctx.setLineWidth(isHi ? lw * 4.2 : lw)
                ctx.setLineCap(.round)
                ctx.setLineJoin(.round)
                ctx.addPath(path)
                ctx.strokePath()

            case .rectangle(let s, let e):
                let rect = CGRect(
                    x: min(s.x, e.x) * canvasSize.width,
                    y: min(s.y, e.y) * canvasSize.height,
                    width: abs(e.x - s.x) * canvasSize.width,
                    height: abs(e.y - s.y) * canvasSize.height
                )
                ctx.setStrokeColor(item.color.cgColor)
                ctx.setLineWidth(lw)
                ctx.stroke(rect)

            case .arrow(let s, let e):
                let p1 = CGPoint(x: s.x * canvasSize.width, y: s.y * canvasSize.height)
                let p2 = CGPoint(x: e.x * canvasSize.width, y: e.y * canvasSize.height)
                let dx = p2.x - p1.x
                let dy = p2.y - p1.y
                guard hypot(dx, dy) > 4 else { continue }
                let angle = atan2(dy, dx)
                let headLen = max(14 * scaleFactor, lw * 3.8)
                let spread: CGFloat = .pi / 6.2
                let shaftEnd = CGPoint(x: p2.x - cos(angle) * headLen * 0.65, y: p2.y - sin(angle) * headLen * 0.65)
                ctx.setStrokeColor(item.color.cgColor)
                ctx.setLineWidth(lw)
                ctx.setLineCap(.round)
                ctx.move(to: p1)
                ctx.addLine(to: shaftEnd)
                ctx.strokePath()

                let w1 = CGPoint(x: p2.x - headLen * cos(angle - spread), y: p2.y - headLen * sin(angle - spread))
                let w2 = CGPoint(x: p2.x - headLen * cos(angle + spread), y: p2.y - headLen * sin(angle + spread))
                ctx.setFillColor(item.color.cgColor)
                ctx.move(to: p2)
                ctx.addLine(to: w1)
                ctx.addLine(to: w2)
                ctx.closePath()
                ctx.fillPath()
            }
        }
        ctx.restoreGState()

        guard let outCG = ctx.makeImage() else { return basePNGData }
        let rep = NSBitmapImageRep(cgImage: outCG)
        return rep.representation(using: .png, properties: [:]) ?? basePNGData
    }
}

/// Typealias preserved for unit-test compatibility.
typealias PinnedCardState = PinnedPhotoItem

// MARK: - Observable Deck State (Manages 1 Photo OR an Auto-Centering Photo Roll of N Photos)

@MainActor
final class PinnedDeckState: ObservableObject {
    let deckId: UUID
    @Published var items: [PinnedPhotoItem]
    @Published var activeIndex: Int = 0
    @Published var isHovered: Bool = false
    @Published var isFolded: Bool = false
    @Published var isTuckedInShelf: Bool = false
    @Published var currentZoom: CGFloat = 1.0
    @Published var currentOpacity: CGFloat = 1.0
    @Published var transientBadge: String? = nil
    @Published var canDockBackToAnotherDeck: Bool = false

    // Live Inline Drawing Mode
    @Published var isAnnotating: Bool = false
    @Published var activeTool: PinAnnotateTool = .highlighter
    @Published var selectedColor: ScreenshotAnnotationColor = .crimson

    // Callbacks wired by PinnedDeckPanel
    var onSelectIndex: ((Int) -> Void)?
    var onStepSlide: ((Int) -> Void)?
    var onRemoveItemAt: ((Int) -> Void)?
    var onRemoveActiveItem: (() -> Void)?
    var onCloseWholeDeck: (() -> Void)?
    var onPopOutActive: (() -> Void)?
    var onDockBackToRoll: (() -> Void)?
    var onToggleFold: (() -> Void)?
    var onTuckToShelf: (() -> Void)?
    var onToggleAnnotate: (() -> Void)?
    var onToggleTranslate: (() -> Void)?
    var onCopyActive: (() -> Void)?
    var onSaveActive: (() -> Void)?
    var onAskAIActive: (() -> Void)?
    var onOCRActive: (() -> Void)?
    var onResetZoom: (() -> Void)?

    private var badgeTimer: Task<Void, Never>?

    init(deckId: UUID = UUID(), items: [PinnedPhotoItem]) {
        self.deckId = deckId
        self.items = items
        self.activeIndex = 0
    }

    var activeItem: PinnedPhotoItem? {
        guard !items.isEmpty else { return nil }
        let safeIdx = max(0, min(items.count - 1, activeIndex))
        return items[safeIdx]
    }

    var isMultiPhoto: Bool {
        items.count > 1
    }

    func flashBadge(_ text: String) {
        badgeTimer?.cancel()
        transientBadge = text
        badgeTimer = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 1_050_000_000)
            guard !Task.isCancelled else { return }
            await MainActor.run {
                self?.transientBadge = nil
            }
        }
    }
}

// MARK: - 8-Direction Aspect-Locked Resize Geometry & Multi-Pin Layout Calculator (Pure & Unit-Testable)

enum PinResizeEdge: Equatable {
    case none
    case left
    case right
    case top
    case bottom
    case topLeft
    case topRight
    case bottomLeft
    case bottomRight

    var isCorner: Bool {
        switch self {
        case .topLeft, .topRight, .bottomLeft, .bottomRight: return true
        default: return false
        }
    }
}

enum PinnedLayoutPlanner {
    /// Computes an aspect-ratio-locked resized frame for all 8 edges & corners in AppKit screen coordinates
    /// (origin at bottom-left, `+y` upwards), keeping the opposite edge or corner strictly anchored.
    static func resizedFrame(
        startFrame: NSRect,
        edge: PinResizeEdge,
        delta: CGSize,
        aspectRatio: CGFloat,
        minSize: NSSize,
        maxSize: NSSize
    ) -> NSRect {
        guard edge != .none else { return startFrame }
        let safeAspect = max(0.12, min(12.0, aspectRatio))
        let minW = max(36, minSize.width)
        let minH = max(28, minSize.height)
        let maxW = max(minW, maxSize.width)
        let maxH = max(minH, maxSize.height)

        func clampedSize(fromWidth rawW: CGFloat) -> NSSize {
            var w = max(minW, min(maxW, rawW))
            var h = w / safeAspect
            if h < minH {
                h = minH
                w = h * safeAspect
            } else if h > maxH {
                h = maxH
                w = h * safeAspect
            }
            return NSSize(width: round(w), height: round(h))
        }

        func clampedSize(fromHeight rawH: CGFloat) -> NSSize {
            var h = max(minH, min(maxH, rawH))
            var w = h * safeAspect
            if w < minW {
                w = minW
                h = w / safeAspect
            } else if w > maxW {
                w = maxW
                h = w / safeAspect
            }
            return NSSize(width: round(w), height: round(h))
        }

        switch edge {
        case .none:
            return startFrame

        case .right:
            let s = clampedSize(fromWidth: startFrame.width + delta.width)
            return NSRect(x: startFrame.minX, y: round(startFrame.midY - s.height * 0.5), width: s.width, height: s.height)

        case .left:
            let s = clampedSize(fromWidth: startFrame.width - delta.width)
            return NSRect(x: startFrame.maxX - s.width, y: round(startFrame.midY - s.height * 0.5), width: s.width, height: s.height)

        case .top:
            let s = clampedSize(fromHeight: startFrame.height + delta.height)
            return NSRect(x: round(startFrame.midX - s.width * 0.5), y: startFrame.minY, width: s.width, height: s.height)

        case .bottom:
            let s = clampedSize(fromHeight: startFrame.height - delta.height)
            return NSRect(x: round(startFrame.midX - s.width * 0.5), y: startFrame.maxY - s.height, width: s.width, height: s.height)

        case .topRight:
            // Anchor bottom-left
            let candW = startFrame.width + delta.width
            let candH = startFrame.height + delta.height
            let s = abs(delta.width / max(1, startFrame.width)) >= abs(delta.height / max(1, startFrame.height))
                ? clampedSize(fromWidth: candW)
                : clampedSize(fromHeight: candH)
            return NSRect(x: startFrame.minX, y: startFrame.minY, width: s.width, height: s.height)

        case .topLeft:
            // Anchor bottom-right
            let candW = startFrame.width - delta.width
            let candH = startFrame.height + delta.height
            let s = abs(delta.width / max(1, startFrame.width)) >= abs(delta.height / max(1, startFrame.height))
                ? clampedSize(fromWidth: candW)
                : clampedSize(fromHeight: candH)
            return NSRect(x: startFrame.maxX - s.width, y: startFrame.minY, width: s.width, height: s.height)

        case .bottomRight:
            // Anchor top-left
            let candW = startFrame.width + delta.width
            let candH = startFrame.height - delta.height
            let s = abs(delta.width / max(1, startFrame.width)) >= abs(delta.height / max(1, startFrame.height))
                ? clampedSize(fromWidth: candW)
                : clampedSize(fromHeight: candH)
            return NSRect(x: startFrame.minX, y: startFrame.maxY - s.height, width: s.width, height: s.height)

        case .bottomLeft:
            // Anchor top-right
            let candW = startFrame.width - delta.width
            let candH = startFrame.height - delta.height
            let s = abs(delta.width / max(1, startFrame.width)) >= abs(delta.height / max(1, startFrame.height))
                ? clampedSize(fromWidth: candW)
                : clampedSize(fromHeight: candH)
            return NSRect(x: startFrame.maxX - s.width, y: startFrame.maxY - s.height, width: s.width, height: s.height)
        }
    }

    static func tidyGridFrames(for sizes: [NSSize], in visibleFrame: NSRect, gap: CGFloat = 14) -> [NSRect] {
        guard !sizes.isEmpty else { return [] }
        let count = sizes.count
        let cols = count <= 2 ? count : (count <= 6 ? 3 : 4)
        let rows = Int(ceil(Double(count) / Double(cols)))

        let usableW = max(200, visibleFrame.width - 36)
        let usableH = max(200, visibleFrame.height - 48)
        let cellW = (usableW - CGFloat(max(0, cols - 1)) * gap) / CGFloat(cols)
        let cellH = (usableH - CGFloat(max(0, rows - 1)) * gap) / CGFloat(rows)

        var result: [NSRect] = []
        for (idx, orig) in sizes.enumerated() {
            let col = idx % cols
            let row = idx / cols
            let safeW = max(40, orig.width)
            let safeH = max(30, orig.height)
            let scale = min(1.0, min(cellW / safeW, cellH / safeH))
            let finalW = round(safeW * scale)
            let finalH = round(safeH * scale)

            let cellMinX = visibleFrame.minX + 18 + CGFloat(col) * (cellW + gap)
            let cellTopY = visibleFrame.maxY - 24 - CGFloat(row) * (cellH + gap)
            let x = round(cellMinX + (cellW - finalW) * 0.5)
            let y = round(cellTopY - cellH + (cellH - finalH) * 0.5)
            result.append(NSRect(x: x, y: y, width: finalW, height: finalH))
        }
        return result
    }

    static func rightDockFrames(for sizes: [NSSize], in visibleFrame: NSRect, gap: CGFloat = 10) -> [NSRect] {
        guard !sizes.isEmpty else { return [] }
        let maxColW = min(340, visibleFrame.width * 0.28)
        var cursorTop = visibleFrame.maxY - 24
        var result: [NSRect] = []
        for orig in sizes {
            let safeW = max(40, orig.width)
            let safeH = max(30, orig.height)
            let scale = min(1.0, min(maxColW / safeW, 240.0 / safeH))
            let w = round(safeW * scale)
            let h = round(safeH * scale)
            let x = round(visibleFrame.maxX - w - 16)
            let y = round(max(visibleFrame.minY + 18, cursorTop - h))
            result.append(NSRect(x: x, y: y, width: w, height: h))
            cursorTop = y - gap
        }
        return result
    }
}

// MARK: - Unlimited Multi-Pin & Photo Roll Manager + macOS Menu Bar 📌 Tray

@MainActor
final class PinnedImageOverlayManager: NSObject {
    static let shared = PinnedImageOverlayManager()

    private var decks: [UUID: PinnedDeckPanel] = [:]
    private var deckOrder: [UUID] = []
    private var nextPhotoCounter: Int = 1
    private var shelfStatusItem: NSStatusItem?

    // Hover-aware Esc / Delete / ← / → monitors (auto-removed when activeCount == 0)
    private weak var hoveredDeck: PinnedDeckPanel?
    private var localKeyMonitor: Any?
    private var globalKeyMonitor: Any?

    // Saved callbacks shared with popped-out / merged decks
    private var lastOnAskAI: ((Data) -> Void)?
    private var lastOnExtractOCR: ((Data) -> Void)?
    private var lastOnSaveFile: ((Data) -> Void)?
    private var lastOnTranslateBlocks: (([OCRTextBlock]) async throws -> [String])?

    /// Total number of pinned photos across all active decks (visible + tucked).
    var activeCount: Int {
        decks.values.reduce(0) { $0 + $1.deckState.items.count }
    }

    var deckCount: Int {
        decks.count
    }

    var visibleCount: Int {
        decks.values.filter { !$0.deckState.isTuckedInShelf }.reduce(0) { $0 + $1.deckState.items.count }
    }

    var tuckedCount: Int {
        decks.values.filter { $0.deckState.isTuckedInShelf }.reduce(0) { $0 + $1.deckState.items.count }
    }

    /// Pins a new image using the user's preferred multi-card mode (`.photoRoll` or `.independent`, configurable in Extensions & Settings).
    @discardableResult
    func pinImage(
        pngData: Data,
        initialScreenRect: NSRect? = nil,
        modeOverride: PinMultiCardMode? = nil,
        onAskAI: ((Data) -> Void)? = nil,
        onExtractOCR: ((Data) -> Void)? = nil,
        onSaveFile: ((Data) -> Void)? = nil,
        onTranslateBlocks: (([OCRTextBlock]) async throws -> [String])? = nil
    ) -> UUID? {
        guard let nsImage = NSImage(data: pngData),
              let cgImage = OfflineOCRService.cgImage(from: nsImage) else { return nil }

        if let cb = onAskAI { lastOnAskAI = cb }
        if let cb = onExtractOCR { lastOnExtractOCR = cb }
        if let cb = onSaveFile { lastOnSaveFile = cb }
        if let cb = onTranslateBlocks { lastOnTranslateBlocks = cb }

        let mouse = NSEvent.mouseLocation
        let screen = NSScreen.screens.first(where: { NSMouseInRect(mouse, $0.frame, false) })
            ?? NSScreen.main
            ?? NSScreen.screens.first
        let vis = screen?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        let backingScale = max(1.0, screen?.backingScaleFactor ?? 2.0)

        let logicalSize: NSSize
        let targetFrame: NSRect
        if let rect = initialScreenRect, rect.width >= 32, rect.height >= 32 {
            logicalSize = NSSize(width: round(rect.width), height: round(rect.height))
            targetFrame = NSRect(x: round(rect.origin.x), y: round(rect.origin.y), width: logicalSize.width, height: logicalSize.height)
        } else {
            let computed = OfflineOCRService.logicalPointSize(
                forPNGData: pngData,
                backingScale: backingScale,
                maxVisibleSize: vis.size
            ) ?? NSSize(width: round(CGFloat(cgImage.width) / backingScale), height: round(CGFloat(cgImage.height) / backingScale))
            logicalSize = computed
            let cascade = CGFloat(decks.count % 8) * 24.0
            let x = max(vis.minX + 18, min(vis.maxX - logicalSize.width - 18, vis.midX - logicalSize.width * 0.5 + cascade))
            let y = max(vis.minY + 18, min(vis.maxY - logicalSize.height - 18, vis.midY - logicalSize.height * 0.5 - cascade))
            targetFrame = NSRect(x: round(x), y: round(y), width: logicalSize.width, height: logicalSize.height)
        }

        let item = PinnedPhotoItem(
            id: UUID(),
            indexNumber: nextPhotoCounter,
            baseCGImage: cgImage,
            baseNSImage: nsImage,
            basePNGData: pngData,
            originalLogicalSize: logicalSize
        )
        nextPhotoCounter += 1

        let effectiveMode = modeOverride ?? AppStore.shared.settings.pinMultiCardMode

        // Mode A (Photo Roll): if a visible/existing deck already exists, seamlessly append into the roll!
        if effectiveMode == .photoRoll,
           let primaryDeckId = deckOrder.first(where: { decks[$0] != nil }),
           let existingDeck = decks[primaryDeckId] {
            existingDeck.appendPhotoAndActivate(item)
            syncAllDeckMetadataAndShelf()
            return item.id
        }

        // Otherwise create a brand-new 1:1 pure-image floating deck panel
        createDeckPanel(with: [item], frame: targetFrame)
        syncAllDeckMetadataAndShelf()
        return item.id
    }

    @discardableResult
    private func createDeckPanel(with items: [PinnedPhotoItem], frame: NSRect) -> PinnedDeckPanel {
        let state = PinnedDeckState(items: items)
        let panel = PinnedDeckPanel(deckState: state, initialFrame: frame)

        panel.onAskAI = { [weak self] data in self?.lastOnAskAI?(data) }
        panel.onExtractOCR = { [weak self] data in self?.lastOnExtractOCR?(data) }
        panel.onSaveFile = { [weak self] data in self?.lastOnSaveFile?(data) }
        panel.onTranslateBlocks = { [weak self] blocks in
            guard let fn = self?.lastOnTranslateBlocks else {
                throw NSError(domain: "LoomaTranslate", code: 1, userInfo: [NSLocalizedDescriptionKey: "未配置翻译引擎"])
            }
            return try await fn(blocks)
        }
        panel.onDeckEmptyOrClosed = { [weak self] deckId in
            self?.closeDeck(deckId: deckId)
        }
        panel.onPopOutActive = { [weak self] deckId in
            self?.popOutActiveItem(fromDeckId: deckId)
        }
        panel.onDockBackToRoll = { [weak self] deckId in
            self?.dockSingleDeckIntoRoll(deckId: deckId)
        }
        panel.onRequestMergeAll = { [weak self] in
            self?.mergeAllIntoPhotoRoll()
        }
        panel.onRequestCloseAll = { [weak self] in
            self?.closeAllPins()
        }
        panel.onStateMutated = { [weak self] in
            self?.syncAllDeckMetadataAndShelf()
        }
        panel.onHoverPresenceChanged = { [weak self, weak panel] isHovering in
            guard let self, let panel else { return }
            if isHovering {
                self.hoveredDeck = panel
            } else if self.hoveredDeck === panel {
                self.hoveredDeck = nil
            }
        }
        panel.totalPinCountProvider = { [weak self] in
            self?.activeCount ?? 1
        }

        decks[state.deckId] = panel
        deckOrder.append(state.deckId)
        installHoverKeyMonitorsIfNeeded()
        panel.orderFrontRegardless()
        return panel
    }

    // MARK: - Hover-Aware Esc / Delete / Arrow Shortcuts (Works Even Without Clicking First!)

    private func installHoverKeyMonitorsIfNeeded() {
        if localKeyMonitor == nil {
            localKeyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
                guard let self else { return event }
                return self.handleLocalHoverKeyEvent(event)
            }
        }
        if globalKeyMonitor == nil {
            globalKeyMonitor = NSEvent.addGlobalMonitorForEvents(matching: .keyDown) { [weak self] event in
                let keyCode = event.keyCode
                let mods = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
                Task { @MainActor [weak self] in
                    self?.handleGlobalHoverKeyEvent(keyCode: keyCode, modifiers: mods)
                }
            }
        }
    }

    private func teardownHoverKeyMonitorsIfIdle() {
        guard decks.isEmpty else { return }
        hoveredDeck = nil
        if let m = localKeyMonitor {
            NSEvent.removeMonitor(m)
            localKeyMonitor = nil
        }
        if let m = globalKeyMonitor {
            NSEvent.removeMonitor(m)
            globalKeyMonitor = nil
        }
    }

    private func activeHoveredDeckAtCursor() -> PinnedDeckPanel? {
        let mouse = NSEvent.mouseLocation
        if let d = hoveredDeck, d.isVisible, !d.deckState.isTuckedInShelf, d.containsScreenPoint(mouse) {
            return d
        }
        for id in deckOrder.reversed() {
            if let d = decks[id], d.isVisible, !d.deckState.isTuckedInShelf, d.containsScreenPoint(mouse) {
                return d
            }
        }
        return nil
    }

    private func handleLocalHoverKeyEvent(_ event: NSEvent) -> NSEvent? {
        // Never intercept while screenshot/screen-recording overlay is active or user is typing in a text view
        if LiveScreenCaptureController.shared.isPresenting { return event }
        if NSApp.keyWindow?.firstResponder is NSTextView { return event }

        guard let deck = activeHoveredDeckAtCursor() else { return event }
        // If this deck is already the key window, let PinnedDeckPanel.keyDown handle it natively (no double trigger)
        if NSApp.keyWindow === deck { return event }

        let mods = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        guard mods.isEmpty || mods == .function || mods == .numericPad else { return event }

        switch event.keyCode {
        case 53: // Esc
            if deck.deckState.isAnnotating {
                deck.toggleAnnotateMode()
            } else {
                deck.removeActivePhotoOnly()
            }
            return nil
        case 51, 117: // Delete / Forward Delete
            deck.removeActivePhotoOnly()
            return nil
        case 123: // Left arrow
            if deck.deckState.isMultiPhoto {
                deck.stepSlide(by: -1)
                return nil
            }
            return event
        case 124: // Right arrow
            if deck.deckState.isMultiPhoto {
                deck.stepSlide(by: 1)
                return nil
            }
            return event
        default:
            return event
        }
    }

    private func handleGlobalHoverKeyEvent(keyCode: UInt16, modifiers: NSEvent.ModifierFlags) {
        if LiveScreenCaptureController.shared.isPresenting { return }
        guard modifiers.isEmpty || modifiers == .function || modifiers == .numericPad else { return }
        guard let deck = activeHoveredDeckAtCursor() else { return }

        switch keyCode {
        case 53: // Esc works immediately whenever cursor rests on a pinned image
            if deck.deckState.isAnnotating {
                deck.toggleAnnotateMode()
            } else {
                deck.removeActivePhotoOnly()
            }
        case 51, 117: // Delete / Forward Delete: only remove hovered photo when NOT typing in an external text field
            guard !Self.isFocusedExternalTextInput() else { return }
            deck.removeActivePhotoOnly()
        case 123: // Left arrow on hovered Photo Roll when not typing
            guard deck.deckState.isMultiPhoto, !Self.isFocusedExternalTextInput() else { return }
            deck.stepSlide(by: -1)
        case 124: // Right arrow on hovered Photo Roll when not typing
            guard deck.deckState.isMultiPhoto, !Self.isFocusedExternalTextInput() else { return }
            deck.stepSlide(by: 1)
        default:
            break
        }
    }

    private static func isFocusedExternalTextInput() -> Bool {
        guard AXIsProcessTrusted() else { return false }
        let sysWide = AXUIElementCreateSystemWide()
        var focusedRef: CFTypeRef?
        guard AXUIElementCopyAttributeValue(sysWide, kAXFocusedUIElementAttribute as CFString, &focusedRef) == .success,
              let rawFocused = focusedRef else { return false }
        let elem = rawFocused as! AXUIElement
        var roleRef: CFTypeRef?
        if AXUIElementCopyAttributeValue(elem, kAXRoleAttribute as CFString, &roleRef) == .success,
           let role = roleRef as? String {
            let textRoles: Set<String> = [
                kAXTextFieldRole as String,
                kAXTextAreaRole as String,
                kAXComboBoxRole as String,
                "AXSearchField"
            ]
            if textRoles.contains(role) { return true }
        }
        return false
    }

    // MARK: - Pop-Out / Merge / Remove / Tuck Operations

    func popOutActiveItem(fromDeckId deckId: UUID) {
        guard let deck = decks[deckId], deck.deckState.items.count > 1 else { return }
        let idx = max(0, min(deck.deckState.items.count - 1, deck.deckState.activeIndex))
        let popped = deck.deckState.items.remove(at: idx)
        deck.deckState.activeIndex = min(idx, deck.deckState.items.count - 1)
        deck.syncFrameToActivePhoto(preserveWidth: true)

        let screen = deck.screen ?? NSScreen.main ?? NSScreen.screens.first
        let vis = screen?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        let popSize = popped.originalLogicalSize
        let rightCandidateX = deck.frame.maxX + 18
        let popX: CGFloat
        if rightCandidateX + popSize.width <= vis.maxX - 10 {
            popX = rightCandidateX
        } else {
            popX = max(vis.minX + 14, deck.frame.minX - popSize.width - 18)
        }
        let popY = max(vis.minY + 20, min(vis.maxY - popSize.height - 20, deck.frame.maxY - popSize.height))
        let newDeck = createDeckPanel(with: [popped], frame: NSRect(x: round(popX), y: round(popY), width: popSize.width, height: popSize.height))
        newDeck.deckState.flashBadge("已拆出独立窗")
        syncAllDeckMetadataAndShelf()
    }

    func dockSingleDeckIntoRoll(deckId: UUID) {
        guard let sourceDeck = decks[deckId] else { return }
        guard let targetDeckId = deckOrder.first(where: { $0 != deckId && decks[$0] != nil }),
              let targetDeck = decks[targetDeckId] else { return }

        let movedItems = sourceDeck.deckState.items
        closeDeck(deckId: deckId)
        for item in movedItems {
            targetDeck.appendPhotoAndActivate(item)
        }
        targetDeck.deckState.flashBadge("已收回相片卷")
        syncAllDeckMetadataAndShelf()
    }

    func mergeAllIntoPhotoRoll() {
        let allDecks = deckOrder.compactMap { decks[$0] }
        guard allDecks.count >= 2 else { return }
        let primary = allDecks[0]
        for other in allDecks.dropFirst() {
            let moved = other.deckState.items
            closeDeck(deckId: other.deckState.deckId)
            for item in moved {
                primary.appendPhotoAndActivate(item)
            }
        }
        primary.deckState.isTuckedInShelf = false
        if primary.deckState.isFolded { primary.toggleFoldMiniPill() }
        primary.orderFrontRegardless()
        primary.deckState.flashBadge("已合入相片卷（共 \(primary.deckState.items.count) 张）")
        syncAllDeckMetadataAndShelf()
    }

    /// Closes either a single pinned photo (by photo `UUID`) or a whole deck (by `deckId`).
    func closePin(id: UUID) {
        if decks[id] != nil {
            closeDeck(deckId: id)
            return
        }
        for deckId in deckOrder {
            guard let deck = decks[deckId] else { continue }
            if let idx = deck.deckState.items.firstIndex(where: { $0.id == id }) {
                deck.removePhoto(at: idx)
                return
            }
        }
    }

    func closeDeck(deckId: UUID) {
        guard let deck = decks.removeValue(forKey: deckId) else { return }
        deckOrder.removeAll { $0 == deckId }
        deck.tearDown()
        syncAllDeckMetadataAndShelf()
    }

    func closeAllPins() {
        let all = Array(decks.values)
        decks.removeAll()
        deckOrder.removeAll()
        for deck in all {
            deck.tearDown()
        }
        syncAllDeckMetadataAndShelf()
    }

    func tuckPinToShelf(id: UUID) {
        if let deck = decks[id] {
            deck.tuckToShelf()
            syncAllDeckMetadataAndShelf()
            return
        }
        for deckId in deckOrder {
            if let deck = decks[deckId], deck.deckState.items.contains(where: { $0.id == id }) {
                deck.tuckToShelf()
                syncAllDeckMetadataAndShelf()
                return
            }
        }
    }

    func restorePinFromShelf(id: UUID) {
        for deckId in deckOrder {
            guard let deck = decks[deckId] else { continue }
            if deckId == id {
                deck.restoreFromShelf()
                syncAllDeckMetadataAndShelf()
                return
            }
            if let idx = deck.deckState.items.firstIndex(where: { $0.id == id }) {
                deck.restoreFromShelf()
                deck.selectPhoto(at: idx)
                syncAllDeckMetadataAndShelf()
                return
            }
        }
    }

    func tuckAllToShelf() {
        for deck in decks.values {
            deck.tuckToShelf()
        }
        syncAllDeckMetadataAndShelf()
    }

    func restoreAllFromShelf() {
        for deckId in deckOrder {
            decks[deckId]?.restoreFromShelf()
        }
        syncAllDeckMetadataAndShelf()
    }

    func arrangeVisiblePinsInGrid() {
        let visibleDecks = deckOrder.compactMap { decks[$0] }.filter { !$0.deckState.isTuckedInShelf }
        guard !visibleDecks.isEmpty else { return }
        let screen = NSScreen.main ?? NSScreen.screens.first
        let vis = screen?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        for d in visibleDecks where d.deckState.isFolded { d.toggleFoldMiniPill() }
        let frames = PinnedLayoutPlanner.tidyGridFrames(
            for: visibleDecks.compactMap { $0.deckState.activeItem?.originalLogicalSize },
            in: vis
        )
        for (deck, target) in zip(visibleDecks, frames) {
            deck.setFrame(target, display: true, animate: true)
            deck.repositionHUDWindow()
        }
    }

    func dockVisiblePinsAlongRightEdge() {
        let visibleDecks = deckOrder.compactMap { decks[$0] }.filter { !$0.deckState.isTuckedInShelf }
        guard !visibleDecks.isEmpty else { return }
        let screen = NSScreen.main ?? NSScreen.screens.first
        let vis = screen?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        for d in visibleDecks where d.deckState.isFolded { d.toggleFoldMiniPill() }
        let frames = PinnedLayoutPlanner.rightDockFrames(
            for: visibleDecks.compactMap { $0.deckState.activeItem?.originalLogicalSize },
            in: vis
        )
        for (deck, target) in zip(visibleDecks, frames) {
            deck.setFrame(target, display: true, animate: true)
            deck.repositionHUDWindow()
        }
    }

    // MARK: - Sync Deck Capabilities & Menu Bar 📌 Shelf Tray

    private func syncAllDeckMetadataAndShelf() {
        let multiDecks = decks.count > 1
        for deck in decks.values {
            deck.deckState.canDockBackToAnotherDeck = multiDecks && !deck.deckState.isMultiPhoto
        }

        if activeCount == 0 {
            teardownHoverKeyMonitorsIfIdle()
            if let item = shelfStatusItem {
                NSStatusBar.system.removeStatusItem(item)
                shelfStatusItem = nil
            }
            return
        }

        if shelfStatusItem == nil {
            shelfStatusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        }
        guard let item = shelfStatusItem else { return }

        let total = activeCount
        let tucked = tuckedCount
        if let btn = item.button {
            let title = tucked > 0 ? " 📌 \(total) (\(tucked)收纳)" : " 📌 \(total)"
            btn.attributedTitle = NSAttributedString(
                string: title,
                attributes: [.font: NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .semibold)]
            )
            btn.toolTip = "拾光桌面钉图托盘（共 \(total) 张，点击切换排列、合卷、收纳或关闭）"
        }
        item.menu = buildShelfMenu()
    }

    private func buildShelfMenu() -> NSMenu {
        let menu = NSMenu()
        let modeText = AppStore.shared.settings.pinMultiCardMode.shortLabel
        let header = NSMenuItem(title: "桌面钉图 · 共 \(activeCount) 张（默认：\(modeText)）", action: nil, keyEquivalent: "")
        header.isEnabled = false
        menu.addItem(header)
        menu.addItem(.separator())

        if decks.count >= 2 {
            let mergeItem = NSMenuItem(title: "🎞 一键合入相片卷（共 \(activeCount) 张）", action: #selector(handleMenuMergeAll), keyEquivalent: "")
            mergeItem.target = self
            menu.addItem(mergeItem)

            let gridItem = NSMenuItem(title: "⊞ 整齐平铺排列", action: #selector(handleMenuGrid), keyEquivalent: "")
            gridItem.target = self
            menu.addItem(gridItem)

            let rightItem = NSMenuItem(title: "⇥ 靠右停靠对齐", action: #selector(handleMenuRightDock), keyEquivalent: "")
            rightItem.target = self
            menu.addItem(rightItem)
        }

        if visibleCount > 0 {
            let tuckAll = NSMenuItem(title: "📦 全部收纳暂隐", action: #selector(handleMenuTuckAll), keyEquivalent: "")
            tuckAll.target = self
            menu.addItem(tuckAll)
        }
        if tuckedCount > 0 {
            let restoreAll = NSMenuItem(title: "👁 恢复全部钉图", action: #selector(handleMenuRestoreAll), keyEquivalent: "")
            restoreAll.target = self
            menu.addItem(restoreAll)
        }

        menu.addItem(.separator())

        for deckId in deckOrder {
            guard let deck = decks[deckId] else { continue }
            for photo in deck.deckState.items {
                let tag = deck.deckState.isTuckedInShelf ? "已收纳" : (deck.deckState.isMultiPhoto ? "相片卷" : "独立窗")
                let row = NSMenuItem(title: "钉图 #\(photo.indexNumber) · \(photo.dimensionText) · \(tag)", action: nil, keyEquivalent: "")
                row.image = NSImage(cgImage: photo.baseCGImage, size: NSSize(width: 28, height: 20))

                let sub = NSMenu()
                let showOne = NSMenuItem(title: "定位显示此张", action: #selector(handleMenuRestoreOne(_:)), keyEquivalent: "")
                showOne.target = self
                showOne.representedObject = photo.id
                sub.addItem(showOne)

                let closeOne = NSMenuItem(title: "仅删除此一张", action: #selector(handleMenuCloseOne(_:)), keyEquivalent: "")
                closeOne.target = self
                closeOne.representedObject = photo.id
                sub.addItem(closeOne)

                row.submenu = sub
                menu.addItem(row)
            }
        }

        menu.addItem(.separator())
        let closeAll = NSMenuItem(title: "关闭全部钉图（共 \(activeCount) 张）", action: #selector(handleMenuCloseAll), keyEquivalent: "")
        closeAll.target = self
        menu.addItem(closeAll)
        return menu
    }

    @objc private func handleMenuMergeAll() { mergeAllIntoPhotoRoll() }
    @objc private func handleMenuGrid() { arrangeVisiblePinsInGrid() }
    @objc private func handleMenuRightDock() { dockVisiblePinsAlongRightEdge() }
    @objc private func handleMenuTuckAll() { tuckAllToShelf() }
    @objc private func handleMenuRestoreAll() { restoreAllFromShelf() }
    @objc private func handleMenuCloseAll() { closeAllPins() }
    @objc private func handleMenuRestoreOne(_ sender: NSMenuItem) {
        if let id = sender.representedObject as? UUID { restorePinFromShelf(id: id) }
    }
    @objc private func handleMenuCloseOne(_ sender: NSMenuItem) {
        if let id = sender.representedObject as? UUID { closePin(id: id) }
    }
}

// MARK: - Window A: Pure Borderless 8-Edge Native Resizable Photo Panel + Window B: Hover-Only Detached Glass HUD

private final class PinnedDeckHUDPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

private final class PinnedDeckPanel: NSPanel {
    let deckState: PinnedDeckState

    private let imageHost: PinnedImageInteractionHost<PinnedPureImageSurfaceView>
    private let hudPanel: PinnedDeckHUDPanel
    private let hudHost: PinnedHUDInteractionHost<PinnedFloatingHUDView>

    private var savedExpandedFrame: NSRect
    private var isImageHovered: Bool = false
    private var isHUDHovered: Bool = false
    private var hudHideTask: Task<Void, Never>?
    private var resizeObserver: Any?
    private var moveObserver: Any?

    var onAskAI: ((Data) -> Void)?
    var onExtractOCR: ((Data) -> Void)?
    var onSaveFile: ((Data) -> Void)?
    var onTranslateBlocks: (([OCRTextBlock]) async throws -> [String])?
    var onDeckEmptyOrClosed: ((UUID) -> Void)?
    var onPopOutActive: ((UUID) -> Void)?
    var onDockBackToRoll: ((UUID) -> Void)?
    var onRequestMergeAll: (() -> Void)?
    var onRequestCloseAll: (() -> Void)?
    var onStateMutated: (() -> Void)?
    var onHoverPresenceChanged: ((Bool) -> Void)?
    var totalPinCountProvider: (() -> Int)?

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    init(deckState: PinnedDeckState, initialFrame: NSRect) {
        self.deckState = deckState
        self.savedExpandedFrame = initialFrame

        self.imageHost = PinnedImageInteractionHost(rootView: PinnedPureImageSurfaceView(deck: deckState))
        self.hudHost = PinnedHUDInteractionHost(rootView: PinnedFloatingHUDView(deck: deckState))

        // Separate detached child HUD panel — invisible at rest (ZERO wasted screen space!),
        // fades in smoothly beneath the image ONLY on hover or while annotating!
        let hud = PinnedDeckHUDPanel(
            contentRect: NSRect(x: initialFrame.midX - 180, y: initialFrame.minY - 104, width: 360, height: 96),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        hud.level = NSWindow.Level(rawValue: NSWindow.Level.floating.rawValue + 1)
        hud.isOpaque = false
        hud.backgroundColor = .clear
        hud.hasShadow = false
        hud.hidesOnDeactivate = false
        hud.alphaValue = 0
        hud.ignoresMouseEvents = true
        hud.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        self.hudPanel = hud

        // Borderless non-activating panel paired with dedicated AppKit 8-edge resize + first-click drawing surface.
        super.init(
            contentRect: initialFrame,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )

        self.level = .floating
        self.isOpaque = false
        self.backgroundColor = .clear
        self.hasShadow = true
        self.isMovable = true
        self.isMovableByWindowBackground = false
        self.hidesOnDeactivate = false
        self.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]

        imageHost.sizingOptions = []
        imageHost.frame = NSRect(origin: .zero, size: initialFrame.size)
        imageHost.autoresizingMask = [.width, .height]
        imageHost.ownerPanel = self
        self.contentView = imageHost

        hudHost.sizingOptions = []
        hudHost.ownerPanel = self
        hudPanel.contentView = hudHost

        wireCallbacks()
        installWindowGeometryObservers()
    }

    func containsScreenPoint(_ screenPt: NSPoint) -> Bool {
        if frame.insetBy(dx: -4, dy: -4).contains(screenPt) { return true }
        if hudPanel.isVisible && hudPanel.alphaValue > 0.05 && hudPanel.frame.insetBy(dx: -4, dy: -4).contains(screenPt) {
            return true
        }
        return false
    }

    func computeMinSize(for original: NSSize) -> NSSize {
        let w = max(36, original.width)
        let h = max(28, original.height)
        let aspect = w / h
        let minShort = min(48, min(w, h))
        if aspect >= 1 {
            return NSSize(width: max(48, round(minShort * aspect)), height: max(32, round(minShort)))
        } else {
            return NSSize(width: max(36, round(minShort)), height: max(48, round(minShort / aspect)))
        }
    }

    func computeMaxSize(for original: NSSize) -> NSSize {
        let screen = self.screen ?? NSScreen.main ?? NSScreen.screens.first
        let vis = screen?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        return NSSize(
            width: max(original.width * 2.8, vis.width * 0.92),
            height: max(original.height * 2.8, vis.height * 0.88)
        )
    }

    func applyEdgeResizedFrame(_ newFrame: NSRect) {
        guard !deckState.isFolded, let item = deckState.activeItem else { return }
        setFrame(newFrame, display: true)
        savedExpandedFrame = frame
        item.preferredDisplaySize = frame.size
        let zoom = frame.width / max(1, item.originalLogicalSize.width)
        deckState.currentZoom = zoom
        repositionHUDWindow()
        deckState.flashBadge("\(Int(round(zoom * 100)))%")
    }

    private func installWindowGeometryObservers() {
        resizeObserver = NotificationCenter.default.addObserver(
            forName: NSWindow.didResizeNotification,
            object: self,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self, !self.deckState.isFolded else { return }
                if let item = self.deckState.activeItem, item.originalLogicalSize.width > 1 {
                    self.deckState.currentZoom = self.frame.width / item.originalLogicalSize.width
                }
                self.savedExpandedFrame = self.frame
                self.repositionHUDWindow()
            }
        }

        moveObserver = NotificationCenter.default.addObserver(
            forName: NSWindow.didMoveNotification,
            object: self,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self else { return }
                if !self.deckState.isFolded {
                    self.savedExpandedFrame = self.frame
                }
                self.repositionHUDWindow()
            }
        }
    }

    private func wireCallbacks() {
        deckState.onSelectIndex = { [weak self] idx in self?.selectPhoto(at: idx) }
        deckState.onStepSlide = { [weak self] delta in self?.stepSlide(by: delta) }
        deckState.onRemoveItemAt = { [weak self] idx in self?.removePhoto(at: idx) }
        deckState.onRemoveActiveItem = { [weak self] in self?.removeActivePhotoOnly() }
        deckState.onCloseWholeDeck = { [weak self] in
            guard let self else { return }
            self.onDeckEmptyOrClosed?(self.deckState.deckId)
        }
        deckState.onPopOutActive = { [weak self] in
            guard let self else { return }
            self.onPopOutActive?(self.deckState.deckId)
        }
        deckState.onDockBackToRoll = { [weak self] in
            guard let self else { return }
            self.onDockBackToRoll?(self.deckState.deckId)
        }
        deckState.onToggleFold = { [weak self] in self?.toggleFoldMiniPill() }
        deckState.onTuckToShelf = { [weak self] in
            self?.tuckToShelf()
            self?.onStateMutated?()
        }
        deckState.onToggleAnnotate = { [weak self] in self?.toggleAnnotateMode() }
        deckState.onToggleTranslate = { [weak self] in self?.handleInPlaceTranslateToggle() }
        deckState.onCopyActive = { [weak self] in self?.copyActiveCompositeToPasteboard() }
        deckState.onSaveActive = { [weak self] in
            guard let self, let item = self.deckState.activeItem else { return }
            self.onSaveFile?(item.renderCompositePNGData())
        }
        deckState.onAskAIActive = { [weak self] in
            guard let self, let item = self.deckState.activeItem else { return }
            self.onAskAI?(item.renderCompositePNGData())
        }
        deckState.onOCRActive = { [weak self] in
            guard let self, let item = self.deckState.activeItem else { return }
            self.onExtractOCR?(item.basePNGData)
        }
        deckState.onResetZoom = { [weak self] in self?.applyZoom(1.0) }
    }

    // MARK: - Detached Hover-Only HUD Visibility (Zero Wasted Space at Rest!)

    func setImageHovered(_ hovered: Bool) {
        isImageHovered = hovered
        syncHoverHUDVisibility()
    }

    func setHUDHovered(_ hovered: Bool) {
        isHUDHovered = hovered
        syncHoverHUDVisibility()
    }

    private func desiredHUDSize() -> NSSize {
        let hasStrip = deckState.isMultiPhoto
        let hasDrawBar = deckState.isAnnotating
        let h: CGFloat = 46 + (hasStrip ? 56 : 0) + (hasDrawBar ? 42 : 0)
        let w: CGFloat = hasStrip
            ? max(356, min(480, max(frame.width, 356)))
            : (hasDrawBar ? 380 : 326)
        return NSSize(width: round(w), height: round(h))
    }

    func repositionHUDWindow() {
        guard !deckState.isFolded, !deckState.isTuckedInShelf else { return }
        let hudSize = desiredHUDSize()
        let screen = self.screen ?? NSScreen.main ?? NSScreen.screens.first
        let vis = screen?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)

        let rawX = round(frame.midX - hudSize.width * 0.5)
        let clampedX = max(vis.minX + 10, min(vis.maxX - hudSize.width - 10, rawX))

        let belowY = round(frame.minY - hudSize.height - 8)
        let targetY: CGFloat
        if belowY >= vis.minY + 8 {
            targetY = belowY
        } else {
            // Flip cleanly above the pinned card if pinned right against bottom edge of screen
            targetY = min(vis.maxY - hudSize.height - 8, round(frame.maxY + 8))
        }

        let targetFrame = NSRect(x: clampedX, y: targetY, width: hudSize.width, height: hudSize.height)
        if hudPanel.frame != targetFrame {
            hudPanel.setFrame(targetFrame, display: true)
        }
    }

    private func syncHoverHUDVisibility() {
        let shouldShow = !deckState.isFolded && !deckState.isTuckedInShelf
            && (isImageHovered || isHUDHovered || deckState.isAnnotating || (deckState.activeItem?.isTranslating ?? false))

        let hoveringNow = isImageHovered || isHUDHovered
        deckState.isHovered = hoveringNow
        onHoverPresenceChanged?(hoveringNow)

        if shouldShow {
            hudHideTask?.cancel()
            hudHideTask = nil
            repositionHUDWindow()
            if hudPanel.parent == nil {
                addChildWindow(hudPanel, ordered: .above)
            }
            hudPanel.ignoresMouseEvents = false
            hudPanel.orderFrontRegardless()
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = 0.16
                ctx.timingFunction = CAMediaTimingFunction(name: .easeOut)
                hudPanel.animator().alphaValue = 1.0
            }
        } else {
            hudHideTask?.cancel()
            // Gentle 190ms bridge grace so moving mouse from image down into the detached HUD never flickers
            hudHideTask = Task { @MainActor [weak self] in
                try? await Task.sleep(nanoseconds: 190_000_000)
                guard !Task.isCancelled, let self else { return }
                let stillHidden = !self.isImageHovered && !self.isHUDHovered && !self.deckState.isAnnotating && !(self.deckState.activeItem?.isTranslating ?? false)
                guard stillHidden || self.deckState.isFolded || self.deckState.isTuckedInShelf else { return }
                self.hudPanel.ignoresMouseEvents = true
                NSAnimationContext.runAnimationGroup({ ctx in
                    ctx.duration = 0.16
                    self.hudPanel.animator().alphaValue = 0.0
                }, completionHandler: { [weak self] in
                    Task { @MainActor [weak self] in
                        guard let self, self.hudPanel.alphaValue <= 0.02 else { return }
                        if self.hudPanel.parent === self {
                            self.removeChildWindow(self.hudPanel)
                        }
                        self.hudPanel.orderOut(nil)
                    }
                })
            }
        }
    }

    // MARK: - Photo Roll Navigation, Append, Pop-Out, Remove Single Photo

    func appendPhotoAndActivate(_ item: PinnedPhotoItem) {
        deckState.items.append(item)
        deckState.activeIndex = deckState.items.count - 1
        deckState.isTuckedInShelf = false
        if deckState.isFolded { toggleFoldMiniPill() }
        syncFrameToActivePhoto(preserveWidth: true)
        orderFrontRegardless()
        repositionHUDWindow()
        deckState.flashBadge("\(deckState.activeIndex + 1) / \(deckState.items.count)")
    }

    func selectPhoto(at idx: Int) {
        guard !deckState.items.isEmpty else { return }
        let clamped = max(0, min(deckState.items.count - 1, idx))
        guard clamped != deckState.activeIndex else { return }
        deckState.activeIndex = clamped
        syncFrameToActivePhoto(preserveWidth: true)
        repositionHUDWindow()
    }

    func stepSlide(by delta: Int) {
        guard deckState.items.count > 1 else { return }
        let next = (deckState.activeIndex + delta + deckState.items.count) % deckState.items.count
        selectPhoto(at: next)
    }

    func removeActivePhotoOnly() {
        guard !deckState.items.isEmpty else { return }
        removePhoto(at: deckState.activeIndex)
    }

    func removePhoto(at idx: Int) {
        guard idx >= 0 && idx < deckState.items.count else { return }
        deckState.items.remove(at: idx)
        if deckState.items.isEmpty {
            onDeckEmptyOrClosed?(deckState.deckId)
            return
        }
        deckState.activeIndex = max(0, min(deckState.items.count - 1, deckState.activeIndex))
        syncFrameToActivePhoto(preserveWidth: true)
        repositionHUDWindow()
        onStateMutated?()
    }

    func syncFrameToActivePhoto(preserveWidth: Bool) {
        guard let item = deckState.activeItem, !deckState.isFolded else { return }
        let screen = self.screen ?? NSScreen.main ?? NSScreen.screens.first
        let vis = screen?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        let orig = item.originalLogicalSize
        let preferred = item.preferredDisplaySize
        let maxW = max(240, vis.width * 0.86)
        let maxH = max(180, vis.height * 0.78)

        let rawW = max(36, preferred.width)
        let rawH = max(28, preferred.height)
        let fitScale = min(1.0, min(maxW / rawW, maxH / rawH))
        let targetW = round(rawW * fitScale)
        let targetH = round(rawH * fitScale)

        let old = frame
        var newX = round(old.midX - targetW * 0.5)
        var newY = round(old.midY - targetH * 0.5)
        newX = max(vis.minX + 10, min(vis.maxX - targetW - 10, newX))
        newY = max(vis.minY + 12, min(vis.maxY - targetH - 12, newY))

        setFrame(NSRect(x: newX, y: newY, width: targetW, height: targetH), display: true)
        deckState.currentZoom = targetW / max(1, orig.width)
        savedExpandedFrame = frame
    }

    // MARK: - Keyboard Shortcuts (Esc / Delete = Single Photo Close! ← / → = Flip Roll!)

    override func keyDown(with event: NSEvent) {
        // Esc: exit drawing mode first; otherwise close ONLY the current single photo!
        if event.keyCode == 53 {
            if deckState.isAnnotating {
                toggleAnnotateMode()
                return
            }
            removeActivePhotoOnly()
            return
        }
        // Delete (Backspace 51) or Forward Delete (117): remove ONLY the current single photo!
        if event.keyCode == 51 || event.keyCode == 117 {
            removeActivePhotoOnly()
            return
        }
        // Left / Right arrows flip Photo Roll cleanly!
        if event.keyCode == 123 { // Left arrow
            stepSlide(by: -1)
            return
        }
        if event.keyCode == 124 { // Right arrow
            stepSlide(by: 1)
            return
        }

        let mods = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        let ch = event.charactersIgnoringModifiers?.lowercased()
        if mods == .command, ch == "c" {
            copyActiveCompositeToPasteboard()
            return
        }
        if mods == .command, ch == "s" {
            if let item = deckState.activeItem {
                onSaveFile?(item.renderCompositePNGData())
            }
            return
        }
        if mods == .command, ch == "z" {
            deckState.activeItem?.undoStroke()
            return
        }
        super.keyDown(with: event)
    }

    // MARK: - Zoom, Opacity, Fold, Annotate, Translate

    func adjustZoom(delta: CGFloat) {
        guard !deckState.isFolded else { return }
        let safeDelta = max(-0.12, min(0.12, delta))
        applyZoom(deckState.currentZoom * (1.0 + safeDelta))
    }

    func applyZoom(_ targetZoom: CGFloat) {
        guard !deckState.isFolded, let item = deckState.activeItem else { return }
        let clamped = max(0.24, min(3.2, targetZoom))
        deckState.currentZoom = clamped
        let base = item.originalLogicalSize
        let minSz = computeMinSize(for: base)
        let newW = max(minSz.width, round(base.width * clamped))
        let newH = max(minSz.height, round(base.height * clamped))
        let old = frame
        let newX = round(old.midX - newW * 0.5)
        let newY = round(old.midY - newH * 0.5)
        setFrame(NSRect(x: newX, y: newY, width: newW, height: newH), display: true)
        savedExpandedFrame = frame
        item.preferredDisplaySize = frame.size
        repositionHUDWindow()
        deckState.flashBadge("\(Int(round(clamped * 100)))%")
    }

    func adjustOpacity(delta: CGFloat) {
        let safeDelta = max(-0.08, min(0.08, delta))
        applyOpacity(deckState.currentOpacity + safeDelta)
    }

    func applyOpacity(_ value: CGFloat) {
        let clamped = max(0.28, min(1.0, value))
        deckState.currentOpacity = clamped
        alphaValue = clamped
        deckState.flashBadge("透明 \(Int(round(clamped * 100)))%")
    }

    func toggleAnnotateMode() {
        deckState.isAnnotating.toggle()
        if deckState.isAnnotating {
            // Focus key immediately so very first highlighter/pen stroke & ⌘Z / Esc work seamlessly!
            NSApp.activate(ignoringOtherApps: true)
            makeKeyAndOrderFront(nil)
            deckState.flashBadge("已开启涂画标注")
        } else {
            deckState.flashBadge("已退出标注")
        }
        repositionHUDWindow()
        syncHoverHUDVisibility()
    }

    func toggleFoldMiniPill() {
        if !deckState.isFolded {
            savedExpandedFrame = frame
            deckState.isAnnotating = false
            deckState.isFolded = true
            self.resizeIncrements = NSSize(width: 1, height: 1)
            let pillSize = NSSize(width: 166, height: 38)
            let pillOrigin = NSPoint(x: frame.minX, y: frame.maxY - pillSize.height)
            setFrame(NSRect(origin: pillOrigin, size: pillSize), display: true)
            syncHoverHUDVisibility()
        } else {
            deckState.isFolded = false
            let restoreW = max(48, savedExpandedFrame.width)
            let restoreH = max(32, savedExpandedFrame.height)
            let restoreOrigin = NSPoint(x: frame.minX, y: frame.maxY - restoreH)
            setFrame(NSRect(origin: restoreOrigin, size: NSSize(width: restoreW, height: restoreH)), display: true)
            repositionHUDWindow()
        }
        onStateMutated?()
    }

    func tuckToShelf() {
        deckState.isTuckedInShelf = true
        deckState.isAnnotating = false
        syncHoverHUDVisibility()
        hudPanel.orderOut(nil)
        orderOut(nil)
    }

    func restoreFromShelf() {
        deckState.isTuckedInShelf = false
        if deckState.isFolded { toggleFoldMiniPill() }
        orderFrontRegardless()
        makeKey()
    }

    func copyActiveCompositeToPasteboard() {
        guard let item = deckState.activeItem else { return }
        let png = item.renderCompositePNGData()
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.setData(png, forType: .png)
        if let img = NSImage(data: png), let tiff = img.tiffRepresentation {
            pb.setData(tiff, forType: .tiff)
        }
        deckState.flashBadge("已复制")
    }

    func handleInPlaceTranslateToggle() {
        guard let item = deckState.activeItem else { return }
        if item.isTranslating { return }

        if !item.translatedBlocks.isEmpty {
            item.showTranslationOverlay.toggle()
            deckState.flashBadge(item.showTranslationOverlay ? "译文覆盖" : "显示原图")
            return
        }

        item.isTranslating = true
        deckState.flashBadge("识别并原位翻译中…")
        syncHoverHUDVisibility()

        let cg = item.baseCGImage
        let translator = onTranslateBlocks
        Task { @MainActor [weak self, weak item] in
            guard let self, let item else { return }
            defer {
                item.isTranslating = false
                self.syncHoverHUDVisibility()
            }
            do {
                let ocr = try await OfflineOCRService.recognizeText(from: cg)
                guard !ocr.blocks.isEmpty else {
                    self.deckState.flashBadge("图中未检测到文字")
                    return
                }
                guard let translator else {
                    self.deckState.flashBadge("未配置翻译引擎")
                    return
                }
                let translatedStrings = try await translator(ocr.blocks)
                var overlays: [PinTranslatedOverlayBlock] = []
                for (idx, blk) in ocr.blocks.enumerated() {
                    let trans = (idx < translatedStrings.count ? translatedStrings[idx] : blk.text)
                        .trimmingCharacters(in: .whitespacesAndNewlines)
                    overlays.append(PinTranslatedOverlayBlock(
                        id: blk.id,
                        originalText: blk.text,
                        translatedText: trans.isEmpty ? blk.text : trans,
                        normalizedRect: blk.normalizedRect,
                        bgRed: blk.bgRed,
                        bgGreen: blk.bgGreen,
                        bgBlue: blk.bgBlue,
                        isLightBackground: blk.isLightBackground
                    ))
                }
                item.translatedBlocks = overlays
                item.showTranslationOverlay = true
                self.deckState.flashBadge("已原位翻译 \(overlays.count) 处")
            } catch {
                self.deckState.flashBadge("翻译失败：请检查 AI 设置")
            }
        }
    }

    func tearDown() {
        hudHideTask?.cancel()
        hudHideTask = nil
        if let obs = resizeObserver { NotificationCenter.default.removeObserver(obs); resizeObserver = nil }
        if let obs = moveObserver { NotificationCenter.default.removeObserver(obs); moveObserver = nil }
        if hudPanel.parent === self { removeChildWindow(hudPanel) }
        hudPanel.orderOut(nil)
        hudPanel.close()
        orderOut(nil)
        close()
    }

    // MARK: - Context Menu

    func makeContextMenu() -> NSMenu {
        let menu = NSMenu()
        let item = deckState.activeItem

        let transTitle = (item?.translatedBlocks.isEmpty ?? true)
            ? "原位翻译图中文字（直接覆盖显示）"
            : ((item?.showTranslationOverlay ?? false) ? "切回原图文字" : "显示原位译文覆盖")
        let transItem = NSMenuItem(title: transTitle, action: #selector(handleCtxTranslate), keyEquivalent: "")
        transItem.target = self
        menu.addItem(transItem)

        let drawItem = NSMenuItem(title: deckState.isAnnotating ? "退出涂画标注" : "在钉图上涂画（马克笔 / 画笔 / 箭头）", action: #selector(handleCtxAnnotate), keyEquivalent: "")
        drawItem.target = self
        menu.addItem(drawItem)

        let askItem = NSMenuItem(title: "发送到 AI 副驾提问", action: #selector(handleCtxAskAI), keyEquivalent: "")
        askItem.target = self
        menu.addItem(askItem)

        let ocrItem = NSMenuItem(title: "离线 OCR 提字并复制", action: #selector(handleCtxOCR), keyEquivalent: "")
        ocrItem.target = self
        menu.addItem(ocrItem)

        menu.addItem(.separator())

        if deckState.isMultiPhoto {
            let popItem = NSMenuItem(title: "拆出当前图为独立对照窗", action: #selector(handleCtxPopOut), keyEquivalent: "")
            popItem.target = self
            menu.addItem(popItem)
        } else if deckState.canDockBackToAnotherDeck {
            let backItem = NSMenuItem(title: "收回相片卷", action: #selector(handleCtxDockBack), keyEquivalent: "")
            backItem.target = self
            menu.addItem(backItem)
        }

        let copyItem = NSMenuItem(title: "复制图片 (⌘C)", action: #selector(handleCtxCopy), keyEquivalent: "")
        copyItem.target = self
        menu.addItem(copyItem)

        let saveItem = NSMenuItem(title: "保存到本地文件 (⌘S)", action: #selector(handleCtxSave), keyEquivalent: "")
        saveItem.target = self
        menu.addItem(saveItem)

        menu.addItem(.separator())

        let resetZoom = NSMenuItem(title: "重置 1:1 原始大小", action: #selector(handleCtxResetZoom), keyEquivalent: "")
        resetZoom.target = self
        menu.addItem(resetZoom)

        let opacityRoot = NSMenuItem(title: "透明度（当前 \(Int(round(deckState.currentOpacity * 100)))%）", action: nil, keyEquivalent: "")
        let opacitySub = NSMenu()
        for pct in [100, 85, 65, 45] {
            let opt = NSMenuItem(title: "\(pct)%", action: #selector(handleCtxOpacity(_:)), keyEquivalent: "")
            opt.target = self
            opt.tag = pct
            opt.state = abs(Int(round(deckState.currentOpacity * 100)) - pct) <= 4 ? .on : .off
            opacitySub.addItem(opt)
        }
        opacityRoot.submenu = opacitySub
        menu.addItem(opacityRoot)

        let foldItem = NSMenuItem(title: deckState.isFolded ? "展开钉图" : "折叠为迷你胶囊", action: #selector(handleCtxFold), keyEquivalent: "")
        foldItem.target = self
        menu.addItem(foldItem)

        let tuckItem = NSMenuItem(title: "收纳暂隐到菜单栏 📌 托盘", action: #selector(handleCtxTuck), keyEquivalent: "")
        tuckItem.target = self
        menu.addItem(tuckItem)

        menu.addItem(.separator())

        let closeOne = NSMenuItem(title: "仅删除当前这一张 (Esc / ⌫)", action: #selector(handleCtxRemoveOne), keyEquivalent: "")
        closeOne.target = self
        menu.addItem(closeOne)

        if deckState.isMultiPhoto {
            let closeRoll = NSMenuItem(title: "关闭当前整个相片卷（共 \(deckState.items.count) 张）", action: #selector(handleCtxCloseDeck), keyEquivalent: "")
            closeRoll.target = self
            menu.addItem(closeRoll)
        }

        let total = totalPinCountProvider?() ?? 1
        if total > deckState.items.count {
            let closeAll = NSMenuItem(title: "关闭桌面全部钉图（共 \(total) 张）", action: #selector(handleCtxCloseAll), keyEquivalent: "")
            closeAll.target = self
            menu.addItem(closeAll)
        }
        return menu
    }

    @objc private func handleCtxTranslate() { handleInPlaceTranslateToggle() }
    @objc private func handleCtxAnnotate() { toggleAnnotateMode() }
    @objc private func handleCtxAskAI() { deckState.onAskAIActive?() }
    @objc private func handleCtxOCR() { deckState.onOCRActive?() }
    @objc private func handleCtxPopOut() { onPopOutActive?(deckState.deckId) }
    @objc private func handleCtxDockBack() { onDockBackToRoll?(deckState.deckId) }
    @objc private func handleCtxCopy() { copyActiveCompositeToPasteboard() }
    @objc private func handleCtxSave() { deckState.onSaveActive?() }
    @objc private func handleCtxResetZoom() { applyZoom(1.0) }
    @objc private func handleCtxOpacity(_ sender: NSMenuItem) { applyOpacity(CGFloat(sender.tag) / 100.0) }
    @objc private func handleCtxFold() { toggleFoldMiniPill() }
    @objc private func handleCtxTuck() { tuckToShelf(); onStateMutated?() }
    @objc private func handleCtxRemoveOne() { removeActivePhotoOnly() }
    @objc private func handleCtxCloseDeck() { onDeckEmptyOrClosed?(deckState.deckId) }
    @objc private func handleCtxCloseAll() { onRequestCloseAll?() }
}

// MARK: - AppKit Hosting Views (First-Click Responsive, Trackpad Pinch, Horizontal Swipe Flip, Hover Tracking)

private final class PinnedImageInteractionHost<Content: View>: NSHostingView<Content> {
    weak var ownerPanel: PinnedDeckPanel?
    private var hoverTracking: NSTrackingArea?
    private var horizSwipeAccum: CGFloat = 0
    private var horizSwipeCooldownUntil: TimeInterval = 0

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let existing = hoverTracking { removeTrackingArea(existing) }
        let area = NSTrackingArea(
            rect: bounds,
            options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        hoverTracking = area
    }

    override func mouseEntered(with event: NSEvent) {
        super.mouseEntered(with: event)
        ownerPanel?.setImageHovered(true)
    }

    override func mouseExited(with event: NSEvent) {
        super.mouseExited(with: event)
        ownerPanel?.setImageHovered(false)
    }

    override func rightMouseDown(with event: NSEvent) {
        guard let panel = ownerPanel else { return }
        panel.makeKeyAndOrderFront(nil)
        NSMenu.popUpContextMenu(panel.makeContextMenu(), with: event, for: self)
    }

    override func magnify(with event: NSEvent) {
        guard let panel = ownerPanel, !panel.deckState.isFolded else { return }
        panel.adjustZoom(delta: event.magnification)
    }

    override func scrollWheel(with event: NSEvent) {
        guard let panel = ownerPanel, !panel.deckState.isFolded else { return }
        guard event.momentumPhase.isEmpty else { return }

        // 1. Trackpad two-finger horizontal swipe flips smoothly across Photo Roll!
        let dx = event.scrollingDeltaX
        let dy = event.scrollingDeltaY
        if panel.deckState.isMultiPhoto && !panel.deckState.isAnnotating && abs(dx) > abs(dy) && abs(dx) > 3 {
            let now = ProcessInfo.processInfo.systemUptime
            guard now >= horizSwipeCooldownUntil else { return }
            horizSwipeAccum += dx
            if abs(horizSwipeAccum) >= 36 {
                // Natural scrolling: swipe left (negative dx) -> next photo (+1)
                panel.stepSlide(by: horizSwipeAccum < 0 ? 1 : -1)
                horizSwipeAccum = 0
                horizSwipeCooldownUntil = now + 0.28
            }
            return
        }

        // 2. Option + Scroll adjusts transparency cleanly
        guard abs(dy) > 0.1 else { return }
        if event.modifierFlags.contains(.option) {
            let step = event.hasPreciseScrollingDeltas ? (dy * 0.004) : (dy * 0.04)
            panel.adjustOpacity(delta: step)
            return
        }

        // 3. Trackpad-safe zoom (never shrinks/vanishes on accidental two-finger vertical scroll!)
        let scrollMode = AppStore.shared.settings.pinScrollZoomMode
        let isTrackpadPrecise = event.hasPreciseScrollingDeltas
        let allowZoom = (scrollMode == .directScroll) || !isTrackpadPrecise || event.modifierFlags.contains(.command)
        guard allowZoom else { return }

        let step = isTrackpadPrecise ? (dy * 0.0045) : (dy * 0.05)
        panel.adjustZoom(delta: step)
    }
}

private final class PinnedHUDInteractionHost<Content: View>: NSHostingView<Content> {
    weak var ownerPanel: PinnedDeckPanel?
    private var hoverTracking: NSTrackingArea?

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let existing = hoverTracking { removeTrackingArea(existing) }
        let area = NSTrackingArea(
            rect: bounds,
            options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        hoverTracking = area
    }

    override func mouseEntered(with event: NSEvent) {
        super.mouseEntered(with: event)
        ownerPanel?.setHUDHovered(true)
    }

    override func mouseExited(with event: NSEvent) {
        super.mouseExited(with: event)
        ownerPanel?.setHUDHovered(false)
    }
}

// MARK: - Crisp Retina 2x 8-Direction Resize Cursors (Zero Private APIs)

private enum PinResizeCursor {
    static let nwse: NSCursor = makeDiagonalCursor(nwToSe: true)
    static let nesw: NSCursor = makeDiagonalCursor(nwToSe: false)

    static func cursor(for edge: PinResizeEdge) -> NSCursor {
        switch edge {
        case .left, .right: return .resizeLeftRight
        case .top, .bottom: return .resizeUpDown
        case .topLeft, .bottomRight: return nwse
        case .topRight, .bottomLeft: return nesw
        case .none: return .arrow
        }
    }

    private static func makeDiagonalCursor(nwToSe: Bool) -> NSCursor {
        let size = NSSize(width: 20, height: 20)
        let img = NSImage(size: size, flipped: false) { rect in
            guard let ctx = NSGraphicsContext.current?.cgContext else { return false }
            ctx.saveGState()
            ctx.translateBy(x: rect.midX, y: rect.midY)
            // Base horizontal double-arrow rotated to +45° (↗↙) or -45° (↖↘)
            ctx.rotate(by: nwToSe ? -.pi / 4 : .pi / 4)

            let arrowPath = CGMutablePath()
            // Double-headed arrow silhouette
            arrowPath.move(to: CGPoint(x: -7.5, y: 0))
            arrowPath.addLine(to: CGPoint(x: -3.5, y: 3.6))
            arrowPath.addLine(to: CGPoint(x: -3.5, y: 1.3))
            arrowPath.addLine(to: CGPoint(x: 3.5, y: 1.3))
            arrowPath.addLine(to: CGPoint(x: 3.5, y: 3.6))
            arrowPath.addLine(to: CGPoint(x: 7.5, y: 0))
            arrowPath.addLine(to: CGPoint(x: 3.5, y: -3.6))
            arrowPath.addLine(to: CGPoint(x: 3.5, y: -1.3))
            arrowPath.addLine(to: CGPoint(x: -3.5, y: -1.3))
            arrowPath.addLine(to: CGPoint(x: -3.5, y: -3.6))
            arrowPath.closeSubpath()

            ctx.addPath(arrowPath)
            ctx.setStrokeColor(NSColor.white.cgColor)
            ctx.setLineWidth(2.2)
            ctx.setLineJoin(.round)
            ctx.strokePath()

            ctx.addPath(arrowPath)
            ctx.setFillColor(NSColor.black.cgColor)
            ctx.fillPath()
            ctx.restoreGState()
            return true
        }
        return NSCursor(image: img, hotSpot: NSPoint(x: 10, y: 10))
    }
}

/// Pure AppKit 8-direction aspect-locked resize + interior drag + double-click surface.
/// Uses direct `mouseDown` / `mouseDragged` / `mouseUp` (zero dropped events even on non-activating panels!).
private struct PinGestureSurfaceView: NSViewRepresentable {
    var onDoubleClick: () -> Void

    func makeNSView(context: Context) -> GestureNSView {
        let v = GestureNSView()
        v.onDoubleClick = onDoubleClick
        return v
    }

    func updateNSView(_ nsView: GestureNSView, context: Context) {
        nsView.onDoubleClick = onDoubleClick
    }

    final class GestureNSView: NSView {
        var onDoubleClick: (() -> Void)?

        private var trackingAreaRef: NSTrackingArea?
        private var activeResizeEdge: PinResizeEdge = .none
        private var resizeStartFrame: NSRect = .zero
        private var resizeStartMouse: NSPoint = .zero
        private var resizeAspect: CGFloat = 1.0
        private var resizeMinSize: NSSize = NSSize(width: 48, height: 32)
        private var resizeMaxSize: NSSize = NSSize(width: 1400, height: 900)

        override var isFlipped: Bool { true }
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

        override func updateTrackingAreas() {
            super.updateTrackingAreas()
            if let existing = trackingAreaRef { removeTrackingArea(existing) }
            let area = NSTrackingArea(
                rect: bounds,
                options: [.mouseMoved, .mouseEnteredAndExited, .cursorUpdate, .activeAlways, .inVisibleRect],
                owner: self,
                userInfo: nil
            )
            addTrackingArea(area)
            trackingAreaRef = area
        }

        private func hitTestResizeEdge(at pt: NSPoint) -> PinResizeEdge {
            let w = bounds.width
            let h = bounds.height
            guard w >= 24, h >= 24 else { return .none }
            let corner = min(15, min(w, h) * 0.28)
            let edge = min(9, min(w, h) * 0.18)

            let nearLeftCorner = pt.x <= corner
            let nearRightCorner = pt.x >= w - corner
            let nearTopCorner = pt.y <= corner
            let nearBottomCorner = pt.y >= h - corner

            if nearTopCorner && nearLeftCorner { return .topLeft }
            if nearTopCorner && nearRightCorner { return .topRight }
            if nearBottomCorner && nearLeftCorner { return .bottomLeft }
            if nearBottomCorner && nearRightCorner { return .bottomRight }

            if pt.x <= edge { return .left }
            if pt.x >= w - edge { return .right }
            if pt.y <= edge { return .top }
            if pt.y >= h - edge { return .bottom }
            return .none
        }

        override func mouseMoved(with event: NSEvent) {
            let pt = convert(event.locationInWindow, from: nil)
            PinResizeCursor.cursor(for: hitTestResizeEdge(at: pt)).set()
        }

        override func cursorUpdate(with event: NSEvent) {
            let pt = convert(event.locationInWindow, from: nil)
            PinResizeCursor.cursor(for: hitTestResizeEdge(at: pt)).set()
        }

        override func mouseExited(with event: NSEvent) {
            if activeResizeEdge == .none {
                NSCursor.arrow.set()
            }
        }

        override func mouseDown(with event: NSEvent) {
            window?.makeKeyAndOrderFront(nil)
            let pt = convert(event.locationInWindow, from: nil)
            let edge = hitTestResizeEdge(at: pt)

            if edge != .none, let panel = window as? PinnedDeckPanel, let item = panel.deckState.activeItem {
                activeResizeEdge = edge
                resizeStartFrame = panel.frame
                resizeStartMouse = NSEvent.mouseLocation
                resizeAspect = item.originalLogicalSize.width / max(1, item.originalLogicalSize.height)
                resizeMinSize = panel.computeMinSize(for: item.originalLogicalSize)
                resizeMaxSize = panel.computeMaxSize(for: item.originalLogicalSize)
                PinResizeCursor.cursor(for: edge).set()
                return
            }

            activeResizeEdge = .none
            if event.clickCount == 2 {
                onDoubleClick?()
                return
            }
            window?.performDrag(with: event)
        }

        override func mouseDragged(with event: NSEvent) {
            guard activeResizeEdge != .none, let panel = window as? PinnedDeckPanel else { return }
            let now = NSEvent.mouseLocation
            let delta = CGSize(width: now.x - resizeStartMouse.x, height: now.y - resizeStartMouse.y)
            let nextFrame = PinnedLayoutPlanner.resizedFrame(
                startFrame: resizeStartFrame,
                edge: activeResizeEdge,
                delta: delta,
                aspectRatio: resizeAspect,
                minSize: resizeMinSize,
                maxSize: resizeMaxSize
            )
            panel.applyEdgeResizedFrame(nextFrame)
            PinResizeCursor.cursor(for: activeResizeEdge).set()
        }

        override func mouseUp(with event: NSEvent) {
            if activeResizeEdge != .none {
                activeResizeEdge = .none
                let pt = convert(event.locationInWindow, from: nil)
                PinResizeCursor.cursor(for: hitTestResizeEdge(at: pt)).set()
            }
        }
    }
}

/// Pure AppKit first-click-guaranteed drawing surface for pen / highlighter / rectangle / arrow / eraser.
/// Bypasses SwiftUI DragGesture panel-activation quirks completely so the very first stroke always draws!
private struct PinDrawingSurfaceView: NSViewRepresentable {
    @ObservedObject var deck: PinnedDeckState
    @ObservedObject var item: PinnedPhotoItem

    func makeNSView(context: Context) -> DrawingNSView {
        let v = DrawingNSView()
        v.deck = deck
        v.item = item
        return v
    }

    func updateNSView(_ nsView: DrawingNSView, context: Context) {
        nsView.deck = deck
        nsView.item = item
    }

    final class DrawingNSView: NSView {
        weak var deck: PinnedDeckState?
        weak var item: PinnedPhotoItem?

        private var trackingAreaRef: NSTrackingArea?
        private var startNorm: CGPoint = .zero
        private var isDrawingStroke: Bool = false

        override var isFlipped: Bool { true }
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

        override func updateTrackingAreas() {
            super.updateTrackingAreas()
            if let existing = trackingAreaRef { removeTrackingArea(existing) }
            let area = NSTrackingArea(
                rect: bounds,
                options: [.mouseEnteredAndExited, .mouseMoved, .cursorUpdate, .activeAlways, .inVisibleRect],
                owner: self,
                userInfo: nil
            )
            addTrackingArea(area)
            trackingAreaRef = area
        }

        override func mouseEntered(with event: NSEvent) { NSCursor.crosshair.set() }
        override func mouseMoved(with event: NSEvent) { NSCursor.crosshair.set() }
        override func cursorUpdate(with event: NSEvent) { NSCursor.crosshair.set() }
        override func mouseExited(with event: NSEvent) {
            if !isDrawingStroke { NSCursor.arrow.set() }
        }

        private func normalizedPoint(for event: NSEvent) -> CGPoint {
            let pt = convert(event.locationInWindow, from: nil)
            let w = max(1, bounds.width)
            let h = max(1, bounds.height)
            return CGPoint(
                x: max(0, min(1, pt.x / w)),
                y: max(0, min(1, pt.y / h))
            )
        }

        override func mouseDown(with event: NSEvent) {
            window?.makeKeyAndOrderFront(nil)
            guard let deck, let item else { return }
            NSCursor.crosshair.set()
            let norm = normalizedPoint(for: event)
            startNorm = norm
            isDrawingStroke = true

            if deck.activeTool == .eraser {
                item.eraseNormalized(at: norm)
                return
            }

            let kind: PinAnnotationStroke.Kind
            switch deck.activeTool {
            case .pen: kind = .freehand(points: [norm, norm], isHighlighter: false)
            case .highlighter: kind = .freehand(points: [norm, norm], isHighlighter: true)
            case .rectangle: kind = .rectangle(start: norm, end: norm)
            case .arrow: kind = .arrow(start: norm, end: norm)
            case .eraser: return
            }
            item.activeDraft = PinAnnotationStroke(kind: kind, color: deck.selectedColor, stroke: .medium)
        }

        override func mouseDragged(with event: NSEvent) {
            guard isDrawingStroke, let deck, let item else { return }
            let norm = normalizedPoint(for: event)

            if deck.activeTool == .eraser {
                item.eraseNormalized(at: norm)
                return
            }

            guard var draft = item.activeDraft else { return }
            switch draft.kind {
            case .freehand(var pts, let isHi):
                if let last = pts.last,
                   hypot((last.x - norm.x) * bounds.width, (last.y - norm.y) * bounds.height) < 1.6 {
                    return
                }
                pts.append(norm)
                draft.kind = .freehand(points: pts, isHighlighter: isHi)
            case .rectangle:
                draft.kind = .rectangle(start: startNorm, end: norm)
            case .arrow:
                draft.kind = .arrow(start: startNorm, end: norm)
            }
            item.activeDraft = draft
        }

        override func mouseUp(with event: NSEvent) {
            guard isDrawingStroke else { return }
            isDrawingStroke = false
            if let item, let draft = item.activeDraft {
                item.strokes.append(draft)
                item.activeDraft = nil
            }
            NSCursor.crosshair.set()
        }
    }
}

/// Simple drag/double-click bridge for folded mini capsules.
private struct PinSimpleDragBridge: NSViewRepresentable {
    var onDoubleClick: () -> Void

    func makeNSView(context: Context) -> DragNSView {
        let v = DragNSView()
        v.onDoubleClick = onDoubleClick
        return v
    }

    func updateNSView(_ nsView: DragNSView, context: Context) {
        nsView.onDoubleClick = onDoubleClick
    }

    final class DragNSView: NSView {
        var onDoubleClick: (() -> Void)?

        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

        override func mouseDown(with event: NSEvent) {
            window?.makeKeyAndOrderFront(nil)
            if event.clickCount == 2 {
                onDoubleClick?()
                return
            }
            window?.performDrag(with: event)
        }
    }
}

// MARK: - SwiftUI View A: Pure Borderless Apple-Finish Photo Surface

private struct PinnedPureImageSurfaceView: View {
    @ObservedObject var deck: PinnedDeckState

    var body: some View {
        if deck.isFolded {
            foldedMiniCapsule
        } else if let item = deck.activeItem {
            PinnedActivePhotoCanvas(deck: deck, item: item)
        } else {
            Color.clear
        }
    }

    private var foldedMiniCapsule: some View {
        HStack(spacing: 8) {
            if let item = deck.activeItem {
                Image(nsImage: item.baseNSImage)
                    .resizable()
                    .scaledToFill()
                    .frame(width: 24, height: 24)
                    .clipShape(RoundedRectangle(cornerRadius: 5, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 5).strokeBorder(.white.opacity(0.32), lineWidth: 0.7))
            }
            VStack(alignment: .leading, spacing: 0.5) {
                Text(deck.isMultiPhoto ? "相片卷 · \(deck.items.count) 张" : "钉图 #\(deck.activeItem?.indexNumber ?? 1)")
                    .font(.system(size: 11, weight: .bold))
                    .foregroundStyle(.white)
                if let dim = deck.activeItem?.dimensionText {
                    Text(dim)
                        .font(.system(size: 9.5, design: .monospaced))
                        .foregroundStyle(.white.opacity(0.65))
                }
            }
            Spacer(minLength: 2)
            Button { deck.onToggleFold?() } label: {
                Image(systemName: "arrow.up.left.and.arrow.down.right")
                    .font(.system(size: 10, weight: .bold))
                    .foregroundStyle(.white.opacity(0.9))
                    .frame(width: 22, height: 22)
                    .background(Circle().fill(.white.opacity(0.14)))
            }
            .buttonStyle(.plain)
            .pointingHand()
            .help("展开钉图")
        }
        .padding(.horizontal, 8)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(
            ZStack {
                NativeGlassView(material: .hudWindow, blendingMode: .behindWindow, state: .active)
                Capsule().fill(Color(hex: 0x151822).opacity(0.76))
            }
            .clipShape(Capsule())
        )
        .overlay(Capsule().strokeBorder(.white.opacity(0.24), lineWidth: 0.8))
        .background(PinSimpleDragBridge(onDoubleClick: { deck.onToggleFold?() }))
    }
}

private struct PinnedActivePhotoCanvas: View {
    @ObservedObject var deck: PinnedDeckState
    @ObservedObject var item: PinnedPhotoItem

    var body: some View {
        GeometryReader { geo in
            let W = max(1, geo.size.width)
            let H = max(1, geo.size.height)

            ZStack(alignment: .topLeading) {
                // 1. Crisp 1:1 Base Image
                Image(nsImage: item.baseNSImage)
                    .resizable()
                    .interpolation(.high)
                    .frame(width: W, height: H)
                    .allowsHitTesting(false)

                // 2. In-Place Translation Overlay (Local Surface Color-Matched Patches)
                if item.showTranslationOverlay && !item.translatedBlocks.isEmpty {
                    ForEach(item.translatedBlocks) { block in
                        let rx = block.normalizedRect.minX * W
                        let ry = block.normalizedRect.minY * H
                        let rw = max(24, block.normalizedRect.width * W)
                        let rh = max(14, block.normalizedRect.height * H)
                        let bg = Color(red: block.bgRed, green: block.bgGreen, blue: block.bgBlue).opacity(0.95)
                        let fg: Color = block.isLightBackground ? Color(hex: 0x14151A) : .white
                        let autoFont = max(9.5, min(rh * 0.72, 18))

                        Text(block.translatedText)
                            .font(.system(size: autoFont, weight: .semibold))
                            .foregroundStyle(fg)
                            .lineLimit(nil)
                            .minimumScaleFactor(0.55)
                            .padding(.horizontal, 3)
                            .padding(.vertical, 1)
                            .frame(minWidth: rw + 4, minHeight: rh + 2, alignment: .leading)
                            .background(
                                RoundedRectangle(cornerRadius: 4, style: .continuous)
                                    .fill(bg)
                                    .shadow(color: .black.opacity(0.14), radius: 2, y: 1)
                            )
                            .offset(x: max(2, rx - 2), y: max(2, ry - 1))
                            .allowsHitTesting(false)
                    }
                }

                // 3. Vector Live Annotations (Normalized 0...1 so resizing stays razor-sharp!)
                let allStrokes = item.strokes + (item.activeDraft.map { [$0] } ?? [])
                if !allStrokes.isEmpty {
                    Canvas { context, size in
                        let scaleFactor = max(0.75, min(size.width, size.height) / 480.0)
                        for stroke in allStrokes {
                            drawPinStroke(stroke, context: &context, size: size, scaleFactor: scaleFactor)
                        }
                    }
                    .frame(width: W, height: H)
                    .allowsHitTesting(false)
                }

                // 4. Interactive Layer: Pure AppKit First-Click Drawing OR 8-Edge Aspect-Locked Resize + Interior Move
                if deck.isAnnotating {
                    PinDrawingSurfaceView(deck: deck, item: item)
                        .frame(width: W, height: H)
                } else {
                    PinGestureSurfaceView {
                        switch AppStore.shared.settings.pinDoubleClickAction {
                        case .foldMiniPill: deck.onToggleFold?()
                        case .closePin: deck.onRemoveActiveItem?()
                        case .none: break
                        }
                    }
                    .frame(width: W, height: H)
                }

                // 5. Delicate Apple Translucent Corner Arcs on Hover ONLY (zero permanent cyan clutter!)
                if deck.isHovered && !deck.isAnnotating {
                    PinCornerBracketsOverlay()
                        .frame(width: W, height: H)
                        .allowsHitTesting(false)
                        .transition(.opacity)
                }

                // 6. Subtle Frosted Side Arrows for Multi-Photo Roll (Hover ONLY & not annotating)
                if deck.isMultiPhoto && deck.isHovered && !deck.isAnnotating {
                    HStack {
                        Button { deck.onStepSlide?(-1) } label: {
                            Image(systemName: "chevron.left")
                                .font(.system(size: 12, weight: .bold))
                                .foregroundStyle(.white)
                                .frame(width: 28, height: 28)
                                .background(Circle().fill(Color(hex: 0x14161F).opacity(0.74)))
                                .overlay(Circle().strokeBorder(.white.opacity(0.22), lineWidth: 0.7))
                        }
                        .buttonStyle(.plain)
                        .pointingHand()
                        .help("上一张 (←)")

                        Spacer()

                        Button { deck.onStepSlide?(1) } label: {
                            Image(systemName: "chevron.right")
                                .font(.system(size: 12, weight: .bold))
                                .foregroundStyle(.white)
                                .frame(width: 28, height: 28)
                                .background(Circle().fill(Color(hex: 0x14161F).opacity(0.74)))
                                .overlay(Circle().strokeBorder(.white.opacity(0.22), lineWidth: 0.7))
                        }
                        .buttonStyle(.plain)
                        .pointingHand()
                        .help("下一张 (→)")
                    }
                    .padding(.horizontal, 10)
                    .frame(width: W, height: H)
                    .transition(.opacity)
                }

                // 7. Transient Status Pill (Zoom %, Copy, Translate)
                if let badge = deck.transientBadge {
                    VStack {
                        Spacer()
                        Text(badge)
                            .font(.system(size: 11, weight: .semibold, design: .monospaced))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 4)
                            .background(Capsule().fill(Color(hex: 0x11131B).opacity(0.84)))
                            .overlay(Capsule().strokeBorder(.white.opacity(0.18), lineWidth: 0.7))
                            .padding(.bottom, 10)
                    }
                    .frame(width: W, height: H)
                    .allowsHitTesting(false)
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 11, style: .continuous)
                    .strokeBorder(
                        deck.isAnnotating
                            ? Color(hex: 0xFBBF24).opacity(0.88)
                            : Color.white.opacity(deck.isHovered ? 0.34 : 0.20),
                        lineWidth: deck.isAnnotating ? 1.8 : 0.85
                    )
                    .allowsHitTesting(false)
            )
            .animation(.easeOut(duration: 0.16), value: deck.isHovered)
        }
    }

    private func drawPinStroke(_ item: PinAnnotationStroke, context: inout GraphicsContext, size: CGSize, scaleFactor: CGFloat) {
        let lw = item.stroke.baseLineWidth * scaleFactor
        switch item.kind {
        case .freehand(let pts, let isHi):
            guard pts.count >= 2 else { return }
            var path = Path()
            path.move(to: CGPoint(x: pts[0].x * size.width, y: pts[0].y * size.height))
            for i in 1..<pts.count {
                let prev = CGPoint(x: pts[i - 1].x * size.width, y: pts[i - 1].y * size.height)
                let cur = CGPoint(x: pts[i].x * size.width, y: pts[i].y * size.height)
                let mid = CGPoint(x: (prev.x + cur.x) * 0.5, y: (prev.y + cur.y) * 0.5)
                path.addQuadCurve(to: mid, control: prev)
            }
            if let last = pts.last {
                path.addLine(to: CGPoint(x: last.x * size.width, y: last.y * size.height))
            }
            let col = isHi ? item.color.swiftUIColor.opacity(0.38) : item.color.swiftUIColor
            context.stroke(path, with: .color(col), style: StrokeStyle(lineWidth: isHi ? lw * 4.2 : lw, lineCap: .round, lineJoin: .round))

        case .rectangle(let s, let e):
            let rect = CGRect(
                x: min(s.x, e.x) * size.width,
                y: min(s.y, e.y) * size.height,
                width: abs(e.x - s.x) * size.width,
                height: abs(e.y - s.y) * size.height
            )
            guard rect.width > 2, rect.height > 2 else { return }
            context.stroke(Path(roundedRect: rect, cornerRadius: 5), with: .color(item.color.swiftUIColor), lineWidth: lw)

        case .arrow(let s, let e):
            let p1 = CGPoint(x: s.x * size.width, y: s.y * size.height)
            let p2 = CGPoint(x: e.x * size.width, y: e.y * size.height)
            let dx = p2.x - p1.x
            let dy = p2.y - p1.y
            guard hypot(dx, dy) > 6 else { return }
            let angle = atan2(dy, dx)
            let headLen = max(13 * scaleFactor, lw * 3.6)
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

private struct PinCornerBracketsOverlay: View {
    var body: some View {
        Canvas { ctx, size in
            let inset: CGFloat = 5
            let len: CGFloat = 11
            let stroke = StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round)
            let color = Color.white.opacity(0.86)

            var p = Path()
            // Top-left
            p.move(to: CGPoint(x: inset, y: inset + len))
            p.addLine(to: CGPoint(x: inset, y: inset))
            p.addLine(to: CGPoint(x: inset + len, y: inset))
            // Top-right
            p.move(to: CGPoint(x: size.width - inset - len, y: inset))
            p.addLine(to: CGPoint(x: size.width - inset, y: inset))
            p.addLine(to: CGPoint(x: size.width - inset, y: inset + len))
            // Bottom-left
            p.move(to: CGPoint(x: inset, y: size.height - inset - len))
            p.addLine(to: CGPoint(x: inset, y: size.height - inset))
            p.addLine(to: CGPoint(x: inset + len, y: size.height - inset))
            // Bottom-right
            p.move(to: CGPoint(x: size.width - inset - len, y: size.height - inset))
            p.addLine(to: CGPoint(x: size.width - inset, y: size.height - inset))
            p.addLine(to: CGPoint(x: size.width - inset, y: size.height - inset - len))

            ctx.stroke(p, with: .color(color), style: stroke)
        }
    }
}

// MARK: - SwiftUI View B: Hover-Only Detached Frosted-Glass HUD (Auto-Centering Photo Scrubber + Clean Icon Bar)

private struct PinnedFloatingHUDView: View {
    @ObservedObject var deck: PinnedDeckState

    private let palette: [ScreenshotAnnotationColor] = [.crimson, .amber, .emerald, .cobalt, .violet]

    var body: some View {
        VStack(spacing: 6) {
            // 1. Drawing Mini-Palette (strictly while annotating)
            if deck.isAnnotating, let activeItem = deck.activeItem {
                drawingPaletteBar(item: activeItem)
            }

            // 2. True macOS Photos / WeChat Visual Thumbnail Scrubber (ONLY when multi-photo, auto-centering!)
            if deck.isMultiPhoto {
                autoCenteringPhotoScrubber
            }

            // 3. Sleek Monochrome Frosted-Glass Action Pill (comfortably spaced — ZERO mis-clicks even on tiny images!)
            actionControlPill
        }
        .padding(.vertical, 4)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }

    private func drawingPaletteBar(item: PinnedPhotoItem) -> some View {
        HStack(spacing: 4) {
            ForEach(PinAnnotateTool.allCases) { tool in
                let active = deck.activeTool == tool
                Button { deck.activeTool = tool } label: {
                    Image(systemName: tool.icon)
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(active ? .white : .white.opacity(0.8))
                        .frame(width: 24, height: 24)
                        .background(RoundedRectangle(cornerRadius: 6).fill(active ? (tool == .eraser ? DS.warmAmber : DS.accent) : Color.clear))
                }
                .buttonStyle(.plain)
                .pointingHand()
                .help(tool.label)
            }

            hudDivider

            ForEach(palette) { col in
                let sel = deck.selectedColor == col
                Button {
                    deck.selectedColor = col
                    if deck.activeTool == .eraser { deck.activeTool = .highlighter }
                } label: {
                    Circle()
                        .fill(col.swiftUIColor)
                        .frame(width: 12, height: 12)
                        .overlay(Circle().strokeBorder(.white, lineWidth: sel ? 1.8 : 0.6))
                }
                .buttonStyle(.plain)
                .pointingHand()
            }

            hudDivider

            Button { item.undoStroke() } label: {
                Image(systemName: "arrow.uturn.backward")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(item.strokes.isEmpty ? .white.opacity(0.28) : .white.opacity(0.88))
                    .frame(width: 24, height: 24)
            }
            .buttonStyle(.plain)
            .disabled(item.strokes.isEmpty)
            .help("撤销上一笔 (⌘Z)")

            Button { item.clearStrokes() } label: {
                Image(systemName: "trash")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(item.strokes.isEmpty ? .white.opacity(0.28) : Color(hex: 0xFCA5A5))
                    .frame(width: 24, height: 24)
            }
            .buttonStyle(.plain)
            .disabled(item.strokes.isEmpty)
            .help("清空当前图批注")

            Button("完成") {
                deck.onToggleAnnotate?()
            }
            .buttonStyle(.plain)
            .font(.system(size: 11, weight: .semibold))
            .foregroundStyle(.white)
            .padding(.horizontal, 8)
            .padding(.vertical, 3.5)
            .background(Capsule().fill(.white.opacity(0.16)))
            .pointingHand()
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 5)
        .background(frostedPillBackground(radius: 18))
    }

    private var autoCenteringPhotoScrubber: some View {
        HStack(spacing: 4) {
            Button { deck.onStepSlide?(-1) } label: {
                Image(systemName: "chevron.left")
                    .font(.system(size: 10.5, weight: .bold))
                    .foregroundStyle(.white.opacity(0.75))
                    .frame(width: 22, height: 38)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .pointingHand()
            .help("上一张 (←)")

            ScrollViewReader { proxy in
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(Array(deck.items.enumerated()), id: \.element.id) { idx, photo in
                            let isActive = idx == deck.activeIndex
                            Button {
                                deck.onSelectIndex?(idx)
                            } label: {
                                ZStack(alignment: .bottomLeading) {
                                    Image(nsImage: photo.baseNSImage)
                                        .resizable()
                                        .scaledToFill()
                                        .frame(width: isActive ? 54 : 34, height: isActive ? 34 : 24)
                                        .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                                        .overlay(
                                            RoundedRectangle(cornerRadius: 6, style: .continuous)
                                                .strokeBorder(isActive ? Color.white : Color.white.opacity(0.18), lineWidth: isActive ? 1.6 : 0.8)
                                        )
                                        .opacity(isActive ? 1.0 : 0.56)
                                        .shadow(color: isActive ? .black.opacity(0.42) : .clear, radius: 6, y: 2)

                                    if !photo.strokes.isEmpty || photo.showTranslationOverlay {
                                        Circle()
                                            .fill(photo.showTranslationOverlay ? Color(hex: 0x38BDF8) : DS.warmAmber)
                                            .frame(width: 5, height: 5)
                                            .padding(3)
                                    }
                                }
                                .padding(.horizontal, isActive ? 3 : 0)
                                .animation(.spring(response: 0.26, dampingFraction: 0.84), value: isActive)
                            }
                            .buttonStyle(.plain)
                            .pointingHand()
                            .id(photo.id)
                            .contextMenu {
                                Button("仅删除这一张") {
                                    deck.onRemoveItemAt?(idx)
                                }
                            }
                        }
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 5)
                }
                .onChange(of: deck.activeItem?.id) { _, newId in
                    if let targetId = newId {
                        withAnimation(.spring(response: 0.28, dampingFraction: 0.86)) {
                            proxy.scrollTo(targetId, anchor: .center)
                        }
                    }
                }
                .onChange(of: deck.isHovered) { _, hovered in
                    if hovered, let targetId = deck.activeItem?.id {
                        proxy.scrollTo(targetId, anchor: .center)
                    }
                }
                .onAppear {
                    if let targetId = deck.activeItem?.id {
                        proxy.scrollTo(targetId, anchor: .center)
                    }
                }
            }
            .frame(height: 46)

            Button { deck.onStepSlide?(1) } label: {
                Image(systemName: "chevron.right")
                    .font(.system(size: 10.5, weight: .bold))
                    .foregroundStyle(.white.opacity(0.75))
                    .frame(width: 22, height: 38)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .pointingHand()
            .help("下一张 (→)")
        }
        .padding(.horizontal, 4)
        .background(frostedPillBackground(radius: 13))
    }

    private var actionControlPill: some View {
        let activeItem = deck.activeItem
        let translated = activeItem?.showTranslationOverlay ?? false
        let translating = activeItem?.isTranslating ?? false

        return HStack(spacing: 3) {
            if deck.isMultiPhoto {
                Text("\(deck.activeIndex + 1) / \(deck.items.count)")
                    .font(.system(size: 11, weight: .semibold, design: .monospaced))
                    .foregroundStyle(.white.opacity(0.84))
                    .padding(.horizontal, 7)
                hudDivider
            }

            hudIconBtn(
                icon: translating ? "hourglass" : "translate",
                tint: translated ? Color(hex: 0x38BDF8) : .white.opacity(0.88),
                activeBg: translated ? Color(hex: 0x38BDF8).opacity(0.24) : .clear,
                help: translated ? "切回原文" : "原位翻译图中文字（直接覆盖显示）"
            ) {
                deck.onToggleTranslate?()
            }

            hudIconBtn(
                icon: "highlighter",
                tint: deck.isAnnotating ? Color(hex: 0xFBBF24) : .white.opacity(0.88),
                activeBg: deck.isAnnotating ? Color(hex: 0xFBBF24).opacity(0.24) : .clear,
                help: deck.isAnnotating ? "退出批注 (Esc)" : "在钉图上画笔 / 马克笔涂画"
            ) {
                deck.onToggleAnnotate?()
            }

            if deck.isMultiPhoto {
                hudIconBtn(
                    icon: "arrow.up.right.square",
                    help: "将当前图拆出为独立浮窗并排对照"
                ) {
                    deck.onPopOutActive?()
                }
            } else if deck.canDockBackToAnotherDeck {
                hudIconBtn(
                    icon: "arrow.down.left.and.arrow.up.right",
                    tint: Color(hex: 0x34D399),
                    help: "收回相片卷统一收纳"
                ) {
                    deck.onDockBackToRoll?()
                }
            }

            hudIconBtn(icon: "doc.on.doc", help: "复制成图（含标注与译文 · ⌘C）") {
                deck.onCopyActive?()
            }

            hudIconBtn(icon: "sparkles", tint: Color(hex: 0xA5B4FC), help: "发送到 AI 副驾提问") {
                deck.onAskAIActive?()
            }

            hudDivider

            hudIconBtn(icon: "minus", help: "折叠为迷你胶囊") {
                deck.onToggleFold?()
            }

            // Dedicated single-photo delete button (comfortably placed outside the photo — ZERO mis-clicks!)
            hudIconBtn(
                icon: "xmark",
                tint: Color(hex: 0xFCA5A5),
                help: deck.isMultiPhoto ? "仅移除当前这一张（悬停或选中按 Esc / Delete）" : "关闭此钉图（悬停或选中按 Esc / Delete）"
            ) {
                deck.onRemoveActiveItem?()
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 5)
        .background(frostedPillBackground(radius: 18))
    }

    private func hudIconBtn(
        icon: String,
        tint: Color = .white.opacity(0.88),
        activeBg: Color = .clear,
        help: String,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(tint)
                .frame(width: 28, height: 28)
                .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(activeBg))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .pointingHand()
        .help(help)
    }

    private var hudDivider: some View {
        Rectangle()
            .fill(.white.opacity(0.16))
            .frame(width: 1, height: 15)
            .padding(.horizontal, 2)
    }

    private func frostedPillBackground(radius: CGFloat) -> some View {
        ZStack {
            NativeGlassView(material: .hudWindow, blendingMode: .behindWindow, state: .active)
            RoundedRectangle(cornerRadius: radius, style: .continuous)
                .fill(Color(hex: 0x13151E).opacity(0.76))
        }
        .clipShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: radius, style: .continuous)
                .strokeBorder(.white.opacity(0.18), lineWidth: 0.8)
        )
        .shadow(color: .black.opacity(0.38), radius: 14, y: 5)
    }
}
