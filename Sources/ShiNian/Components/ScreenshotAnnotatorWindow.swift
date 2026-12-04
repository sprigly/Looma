import SwiftUI
import AppKit
import CoreGraphics
import UniformTypeIdentifiers

// MARK: - Screenshot Annotation Models

enum ScreenshotTool: String, CaseIterable, Identifiable {
    case pen
    case rectangle
    case ellipse
    case arrow
    case highlighter
    case mosaic
    case text

    var id: String { rawValue }

    var label: String {
        switch self {
        case .pen: return "画笔"
        case .rectangle: return "矩形框"
        case .ellipse: return "圆圈"
        case .arrow: return "箭头"
        case .highlighter: return "荧光笔"
        case .mosaic: return "马赛克"
        case .text: return "文字"
        }
    }

    var icon: String {
        switch self {
        case .pen: return "scribble.variable"
        case .rectangle: return "rectangle"
        case .ellipse: return "circle"
        case .arrow: return "arrow.up.right"
        case .highlighter: return "highlighter"
        case .mosaic: return "checkerboard.rectangle"
        case .text: return "t.square"
        }
    }
}

enum ScreenshotAnnotationColor: String, CaseIterable, Identifiable {
    case crimson
    case amber
    case emerald
    case cobalt
    case violet
    case ink

    var id: String { rawValue }

    var swiftUIColor: Color {
        Color(nsColor: nsColor)
    }

    var nsColor: NSColor {
        switch self {
        case .crimson: return NSColor(srgbRed: 0.93, green: 0.25, blue: 0.25, alpha: 1.0)
        case .amber: return NSColor(srgbRed: 0.96, green: 0.62, blue: 0.04, alpha: 1.0)
        case .emerald: return NSColor(srgbRed: 0.06, green: 0.72, blue: 0.50, alpha: 1.0)
        case .cobalt: return NSColor(srgbRed: 0.23, green: 0.51, blue: 0.96, alpha: 1.0)
        case .violet: return NSColor(srgbRed: 0.55, green: 0.36, blue: 0.96, alpha: 1.0)
        case .ink: return NSColor(srgbRed: 0.11, green: 0.10, blue: 0.09, alpha: 1.0)
        }
    }

    var cgColor: CGColor {
        nsColor.cgColor
    }
}

enum ScreenshotStrokePreset: String, CaseIterable, Identifiable {
    case thin
    case medium
    case bold

    var id: String { rawValue }

    var baseLineWidth: CGFloat {
        switch self {
        case .thin: return 2.5
        case .medium: return 4.2
        case .bold: return 7.0
        }
    }

    var dotDiameter: CGFloat {
        switch self {
        case .thin: return 5
        case .medium: return 7.5
        case .bold: return 10.5
        }
    }

    var label: String {
        switch self {
        case .thin: return "细"
        case .medium: return "中"
        case .bold: return "粗"
        }
    }
}

struct ScreenshotAnnotation: Identifiable, Equatable {
    enum Kind: Equatable {
        case freehand(points: [CGPoint], isHighlighter: Bool)
        case rectangle(start: CGPoint, end: CGPoint)
        case ellipse(start: CGPoint, end: CGPoint)
        case arrow(start: CGPoint, end: CGPoint)
        case mosaic(start: CGPoint, end: CGPoint)
        case text(origin: CGPoint, content: String)
    }

    var id: UUID = UUID()
    var kind: Kind
    var color: ScreenshotAnnotationColor
    var stroke: ScreenshotStrokePreset
}

enum ScreenshotOutputAction {
    case copyToClipboard
    case saveToDefaultFolder
    case saveAndCopy
    case saveAs(URL)
    case saveToIdea
    case askAI
    case extractOCR
    case ocrToAIInput
    case translateInAI
    case pinToScreen(CGRect?)
    case cancel
}

// MARK: - Full-Resolution Retina CoreGraphics Renderer (Headless & Unit-Testable)

enum ScreenshotAnnotationRenderer {
    static func normalizedRect(from a: CGPoint, to b: CGPoint) -> CGRect {
        let minX = max(0, min(1, min(a.x, b.x)))
        let maxX = max(0, min(1, max(a.x, b.x)))
        let minY = max(0, min(1, min(a.y, b.y)))
        let maxY = max(0, min(1, max(a.y, b.y)))
        return CGRect(x: minX, y: minY, width: maxX - minX, height: maxY - minY)
    }

    /// Crops a full-display Retina CGImage to a normalized top-left-origin selection rectangle (`0...1`).
    static func cropCGImage(_ fullImage: CGImage, normalizedRect: CGRect) -> CGImage? {
        let imgW = CGFloat(fullImage.width)
        let imgH = CGFloat(fullImage.height)
        guard imgW > 0, imgH > 0 else { return nil }
        let clamped = normalizedRect.intersection(CGRect(x: 0, y: 0, width: 1, height: 1))
        guard clamped.width > 0.0005, clamped.height > 0.0005 else { return nil }
        let pxRect = CGRect(
            x: floor(clamped.minX * imgW),
            y: floor(clamped.minY * imgH),
            width: max(1, round(clamped.width * imgW)),
            height: max(1, round(clamped.height * imgH))
        ).intersection(CGRect(x: 0, y: 0, width: imgW, height: imgH))
        guard pxRect.width >= 1, pxRect.height >= 1 else { return nil }
        return fullImage.cropping(to: pxRect)
    }

    /// Generates an authentic pixel-block mosaic CGImage for a normalized region of `baseImage`.
    /// Because it downsamples and nearest-neighbor scales back up, original sensitive pixels are irreversibly scrubbed.
    static func makeMosaicTile(
        from baseImage: CGImage,
        normalizedRect normRect: CGRect,
        preset: ScreenshotStrokePreset = .medium
    ) -> CGImage? {
        let imgW = CGFloat(baseImage.width)
        let imgH = CGFloat(baseImage.height)
        let pxRect = CGRect(
            x: floor(normRect.minX * imgW),
            y: floor(normRect.minY * imgH),
            width: ceil(normRect.width * imgW),
            height: ceil(normRect.height * imgH)
        ).intersection(CGRect(x: 0, y: 0, width: imgW, height: imgH))

        guard pxRect.width >= 2, pxRect.height >= 2,
              let cropped = baseImage.cropping(to: pxRect) else {
            return nil
        }

        let presetScale: CGFloat
        switch preset {
        case .thin: presetScale = 0.72
        case .medium: presetScale = 1.0
        case .bold: presetScale = 1.48
        }
        let blockPx = max(8.0, min(imgW, imgH) * 0.018 * presetScale)
        let smallW = max(1, Int(ceil(pxRect.width / blockPx)))
        let smallH = max(1, Int(ceil(pxRect.height / blockPx)))
        let colorSpace = CGColorSpaceCreateDeviceRGB()

        guard let downCtx = CGContext(
            data: nil,
            width: smallW,
            height: smallH,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else {
            return nil
        }
        downCtx.interpolationQuality = .low
        downCtx.draw(cropped, in: CGRect(x: 0, y: 0, width: smallW, height: smallH))
        guard let tiny = downCtx.makeImage() else { return nil }

        let targetW = max(1, Int(pxRect.width))
        let targetH = max(1, Int(pxRect.height))
        guard let upCtx = CGContext(
            data: nil,
            width: targetW,
            height: targetH,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else {
            return nil
        }
        upCtx.interpolationQuality = .none
        upCtx.draw(tiny, in: CGRect(x: 0, y: 0, width: targetW, height: targetH))
        return upCtx.makeImage()
    }

    static func encodePNGData(from cgImage: CGImage) -> Data? {
        let rep = NSBitmapImageRep(cgImage: cgImage)
        return rep.representation(using: .png, properties: [:])
    }

    static func renderPNGData(baseImage: CGImage, annotations: [ScreenshotAnnotation]) -> Data? {
        guard let composited = renderCGImage(baseImage: baseImage, annotations: annotations) else { return nil }
        return encodePNGData(from: composited)
    }

    static func renderCGImage(baseImage: CGImage, annotations: [ScreenshotAnnotation]) -> CGImage? {
        let width = baseImage.width
        let height = baseImage.height
        guard width > 0, height > 0 else { return nil }
        if annotations.isEmpty {
            return baseImage
        }

        let colorSpace = CGColorSpaceCreateDeviceRGB()
        guard let ctx = CGContext(
            data: nil,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else {
            return nil
        }

        let w = CGFloat(width)
        let h = CGFloat(height)

        // 1. Draw base screenshot right-side-up in standard CoreGraphics coordinates
        ctx.draw(baseImage, in: CGRect(x: 0, y: 0, width: w, height: h))

        // 2. Draw mosaic blocks first (in unflipped coordinates so CGImage draws right-side-up)
        for ann in annotations {
            if case .mosaic(let start, let end) = ann.kind {
                let norm = normalizedRect(from: start, to: end)
                if let tile = makeMosaicTile(from: baseImage, normalizedRect: norm, preset: ann.stroke) {
                    let destRect = CGRect(
                        x: norm.minX * w,
                        y: (1.0 - norm.maxY) * h,
                        width: norm.width * w,
                        height: norm.height * h
                    )
                    ctx.saveGState()
                    ctx.interpolationQuality = .none
                    ctx.draw(tile, in: destRect)
                    ctx.restoreGState()
                }
            }
        }

        // 3. Flip Y-axis to match SwiftUI top-left normalized coordinates for all vector & text annotations
        ctx.saveGState()
        ctx.translateBy(x: 0, y: h)
        ctx.scaleBy(x: 1, y: -1)

        let scaleFactor = max(1.0, min(w, h) / 680.0)

        for ann in annotations {
            let lineWidth = ann.stroke.baseLineWidth * scaleFactor

            switch ann.kind {
            case .mosaic:
                break

            case .freehand(let points, let isHighlighter):
                guard points.count >= 2 else { continue }
                ctx.saveGState()
                let effectiveWidth = isHighlighter ? lineWidth * 3.4 : lineWidth
                ctx.setLineWidth(effectiveWidth)
                ctx.setLineCap(.round)
                ctx.setLineJoin(.round)
                let baseColor = ann.color.nsColor
                let drawColor = isHighlighter ? baseColor.withAlphaComponent(0.36) : baseColor
                ctx.setStrokeColor(drawColor.cgColor)

                ctx.beginPath()
                ctx.move(to: CGPoint(x: points[0].x * w, y: points[0].y * h))
                for i in 1..<points.count {
                    let prev = CGPoint(x: points[i - 1].x * w, y: points[i - 1].y * h)
                    let curr = CGPoint(x: points[i].x * w, y: points[i].y * h)
                    let mid = CGPoint(x: (prev.x + curr.x) * 0.5, y: (prev.y + curr.y) * 0.5)
                    ctx.addQuadCurve(to: mid, control: prev)
                }
                if let last = points.last {
                    ctx.addLine(to: CGPoint(x: last.x * w, y: last.y * h))
                }
                ctx.strokePath()
                ctx.restoreGState()

            case .rectangle(let start, let end):
                let norm = normalizedRect(from: start, to: end)
                let rect = CGRect(x: norm.minX * w, y: norm.minY * h, width: norm.width * w, height: norm.height * h)
                guard rect.width > 1, rect.height > 1 else { continue }
                ctx.saveGState()
                let corner = min(10.0 * scaleFactor, min(rect.width, rect.height) * 0.25)
                let path = CGPath(roundedRect: rect, cornerWidth: corner, cornerHeight: corner, transform: nil)
                ctx.addPath(path)
                ctx.setStrokeColor(ann.color.cgColor)
                ctx.setLineWidth(lineWidth)
                ctx.strokePath()
                ctx.restoreGState()

            case .ellipse(let start, let end):
                let norm = normalizedRect(from: start, to: end)
                let rect = CGRect(x: norm.minX * w, y: norm.minY * h, width: norm.width * w, height: norm.height * h)
                guard rect.width > 1, rect.height > 1 else { continue }
                ctx.saveGState()
                ctx.setStrokeColor(ann.color.cgColor)
                ctx.setLineWidth(lineWidth)
                ctx.strokeEllipse(in: rect)
                ctx.restoreGState()

            case .arrow(let start, let end):
                let p1 = CGPoint(x: start.x * w, y: start.y * h)
                let p2 = CGPoint(x: end.x * w, y: end.y * h)
                let dx = p2.x - p1.x
                let dy = p2.y - p1.y
                let dist = hypot(dx, dy)
                guard dist > 4 else { continue }

                let angle = atan2(dy, dx)
                let headLen = max(14.0 * scaleFactor, lineWidth * 3.8)
                let headSpread: CGFloat = .pi / 6.2
                let shaftEnd = CGPoint(
                    x: p2.x - cos(angle) * (headLen * 0.65),
                    y: p2.y - sin(angle) * (headLen * 0.65)
                )

                ctx.saveGState()
                ctx.setStrokeColor(ann.color.cgColor)
                ctx.setFillColor(ann.color.cgColor)
                ctx.setLineWidth(lineWidth)
                ctx.setLineCap(.round)
                ctx.beginPath()
                ctx.move(to: p1)
                ctx.addLine(to: shaftEnd)
                ctx.strokePath()

                let wing1 = CGPoint(x: p2.x - headLen * cos(angle - headSpread), y: p2.y - headLen * sin(angle - headSpread))
                let wing2 = CGPoint(x: p2.x - headLen * cos(angle + headSpread), y: p2.y - headLen * sin(angle + headSpread))
                ctx.beginPath()
                ctx.move(to: p2)
                ctx.addLine(to: wing1)
                ctx.addLine(to: wing2)
                ctx.closePath()
                ctx.fillPath()
                ctx.restoreGState()

            case .text(let origin, let content):
                let trimmed = content.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !trimmed.isEmpty else { continue }

                let fontSize = (15.0 + ann.stroke.baseLineWidth * 1.4) * scaleFactor
                let font = NSFont.systemFont(ofSize: fontSize, weight: .bold)
                let attrs: [NSAttributedString.Key: Any] = [
                    .font: font,
                    .foregroundColor: NSColor.white
                ]
                let attrStr = NSAttributedString(string: trimmed, attributes: attrs)
                let textSize = attrStr.size()
                let padX = 10.0 * scaleFactor
                let padY = 5.0 * scaleFactor
                let pillRect = CGRect(
                    x: min(w - textSize.width - padX * 2, max(4, origin.x * w)),
                    y: min(h - textSize.height - padY * 2, max(4, origin.y * h)),
                    width: textSize.width + padX * 2,
                    height: textSize.height + padY * 2
                )

                ctx.saveGState()
                let bgPath = CGPath(roundedRect: pillRect, cornerWidth: 7.0 * scaleFactor, cornerHeight: 7.0 * scaleFactor, transform: nil)
                ctx.addPath(bgPath)
                ctx.setFillColor(ann.color.nsColor.withAlphaComponent(0.92).cgColor)
                ctx.fillPath()

                NSGraphicsContext.saveGraphicsState()
                NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: true)
                attrStr.draw(in: CGRect(
                    x: pillRect.minX + padX,
                    y: pillRect.minY + padY,
                    width: textSize.width + 4,
                    height: textSize.height + 2
                ))
                NSGraphicsContext.restoreGraphicsState()
                ctx.restoreGState()
            }
        }

        ctx.restoreGState()
        return ctx.makeImage()
    }

    /// Shared SwiftUI vector annotation renderer used by BOTH the in-place live capture overlay
    /// and the clipboard image annotator window.
    static func drawInSwiftUI(
        _ ann: ScreenshotAnnotation,
        context: inout GraphicsContext,
        size: CGSize,
        scaleFactor: CGFloat
    ) {
        let w = size.width
        let h = size.height
        let lineWidth = ann.stroke.baseLineWidth * scaleFactor

        switch ann.kind {
        case .mosaic, .text:
            break

        case .freehand(let points, let isHighlighter):
            guard points.count >= 2 else { return }
            var path = Path()
            path.move(to: CGPoint(x: points[0].x * w, y: points[0].y * h))
            for i in 1..<points.count {
                let prev = CGPoint(x: points[i - 1].x * w, y: points[i - 1].y * h)
                let curr = CGPoint(x: points[i].x * w, y: points[i].y * h)
                let mid = CGPoint(x: (prev.x + curr.x) * 0.5, y: (prev.y + curr.y) * 0.5)
                path.addQuadCurve(to: mid, control: prev)
            }
            if let last = points.last {
                path.addLine(to: CGPoint(x: last.x * w, y: last.y * h))
            }
            let drawColor = isHighlighter ? ann.color.swiftUIColor.opacity(0.36) : ann.color.swiftUIColor
            context.stroke(
                path,
                with: .color(drawColor),
                style: StrokeStyle(lineWidth: isHighlighter ? lineWidth * 3.4 : lineWidth, lineCap: .round, lineJoin: .round)
            )

        case .rectangle(let start, let end):
            let norm = normalizedRect(from: start, to: end)
            let rect = CGRect(x: norm.minX * w, y: norm.minY * h, width: norm.width * w, height: norm.height * h)
            guard rect.width > 1, rect.height > 1 else { return }
            let corner = min(9.0 * scaleFactor, min(rect.width, rect.height) * 0.25)
            let path = Path(roundedRect: rect, cornerRadius: corner)
            context.stroke(path, with: .color(ann.color.swiftUIColor), lineWidth: lineWidth)

        case .ellipse(let start, let end):
            let norm = normalizedRect(from: start, to: end)
            let rect = CGRect(x: norm.minX * w, y: norm.minY * h, width: norm.width * w, height: norm.height * h)
            guard rect.width > 1, rect.height > 1 else { return }
            context.stroke(Path(ellipseIn: rect), with: .color(ann.color.swiftUIColor), lineWidth: lineWidth)

        case .arrow(let start, let end):
            let p1 = CGPoint(x: start.x * w, y: start.y * h)
            let p2 = CGPoint(x: end.x * w, y: end.y * h)
            let dx = p2.x - p1.x
            let dy = p2.y - p1.y
            guard hypot(dx, dy) > 4 else { return }

            let angle = atan2(dy, dx)
            let headLen = max(13.0 * scaleFactor, lineWidth * 3.8)
            let headSpread: CGFloat = .pi / 6.2
            let shaftEnd = CGPoint(
                x: p2.x - cos(angle) * (headLen * 0.65),
                y: p2.y - sin(angle) * (headLen * 0.65)
            )

            var shaft = Path()
            shaft.move(to: p1)
            shaft.addLine(to: shaftEnd)
            context.stroke(shaft, with: .color(ann.color.swiftUIColor), style: StrokeStyle(lineWidth: lineWidth, lineCap: .round))

            let wing1 = CGPoint(x: p2.x - headLen * cos(angle - headSpread), y: p2.y - headLen * sin(angle - headSpread))
            let wing2 = CGPoint(x: p2.x - headLen * cos(angle + headSpread), y: p2.y - headLen * sin(angle + headSpread))
            var head = Path()
            head.move(to: p2)
            head.addLine(to: wing1)
            head.addLine(to: wing2)
            head.closeSubpath()
            context.fill(head, with: .color(ann.color.swiftUIColor))
        }
    }
}

// MARK: - Key-Handling Annotator Window (100% Reliable Esc + Zero Intrinsic Window Jumping)

final class KeyHandlingAnnotatorWindow: NSWindow {
    var onCancelRequested: (() -> Void)?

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

@MainActor
final class AnnotatorCommandBridge {
    var isEditingText: () -> Bool = { false }
    var onEscape: () -> Void = {}
    var onReturn: () -> Void = {}
    var onCopy: () -> Void = {}
    var onSave: () -> Void = {}
    var onUndo: () -> Void = {}
    var onRedo: () -> Void = {}
}

// MARK: - Floating Native Screenshot Annotator Window Controller (Used for Clipboard Image Annotation)

@MainActor
final class ScreenshotAnnotatorController {
    static let shared = ScreenshotAnnotatorController()

    private var window: KeyHandlingAnnotatorWindow?
    private var keyMonitor: Any?

    func present(
        image: NSImage,
        cgImage: CGImage,
        defaultSaveDirDisplay: String,
        appearance: AppAppearance,
        onComplete: @escaping (ScreenshotOutputAction, Data?) -> Void
    ) {
        dismiss()

        let mouseLoc = NSEvent.mouseLocation
        let targetScreen = NSScreen.screens.first(where: { NSMouseInRect(mouseLoc, $0.frame, false) })
            ?? NSScreen.main
            ?? NSScreen.screens.first
        let visibleFrame = targetScreen?.visibleFrame ?? NSRect(x: 100, y: 100, width: 1280, height: 800)

        let maxW = min(visibleFrame.width * 0.86, 1140)
        let maxH = min(visibleFrame.height * 0.86, 780)
        let chromeHeight: CGFloat = 132
        let imgAspect = max(0.35, min(3.2, CGFloat(cgImage.width) / max(1, CGFloat(cgImage.height))))

        let idealImgW = min(maxW - 48, max(540, CGFloat(cgImage.width) / 2.0))
        let idealImgH = idealImgW / imgAspect
        let finalImgH = min(maxH - chromeHeight, max(320, idealImgH))
        let finalImgW = min(maxW - 48, max(620, finalImgH * imgAspect))

        let winW = max(760, min(maxW, finalImgW + 48))
        let winH = max(500, min(maxH, finalImgH + chromeHeight))
        let originX = visibleFrame.midX - winW * 0.5
        let originY = visibleFrame.midY - winH * 0.5

        let win = KeyHandlingAnnotatorWindow(
            contentRect: NSRect(x: originX, y: originY, width: winW, height: winH),
            styleMask: [.titled, .closable, .resizable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        win.title = "拾光图片标注器"
        win.titleVisibility = .hidden
        win.titlebarAppearsTransparent = true
        win.isMovableByWindowBackground = false
        win.level = .floating
        win.isReleasedWhenClosed = false
        win.minSize = NSSize(width: 740, height: 460)
        win.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]

        let bridge = AnnotatorCommandBridge()
        win.onCancelRequested = {
            Task { @MainActor in bridge.onEscape() }
        }

        let rootView = ScreenshotAnnotatorView(
            image: image,
            cgImage: cgImage,
            defaultSaveDirDisplay: defaultSaveDirDisplay,
            initialAnnotations: [],
            commandBridge: bridge
        ) { [weak self] action, pngData in
            self?.dismiss()
            onComplete(action, pngData)
        }
        .preferredColorScheme(appearance.colorScheme)

        // sizingOptions = [] prevents SwiftUI toolbar state changes from EVER resizing the NSWindow!
        let hosting = NSHostingView(rootView: rootView)
        hosting.sizingOptions = []
        win.contentView = hosting
        self.window = win

        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak win] event in
            guard let win, win.isVisible, win.isKeyWindow else { return event }
            if event.keyCode == 53 { // Esc ALWAYS works!
                Task { @MainActor in bridge.onEscape() }
                return nil
            }
            if bridge.isEditingText() {
                return event
            }
            if event.keyCode == 36 || event.keyCode == 76 {
                Task { @MainActor in bridge.onReturn() }
                return nil
            }
            let mods = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
            let chars = event.charactersIgnoringModifiers?.lowercased() ?? ""
            if mods == [.command] {
                switch chars {
                case "c":
                    Task { @MainActor in bridge.onCopy() }
                    return nil
                case "s":
                    Task { @MainActor in bridge.onSave() }
                    return nil
                case "z":
                    Task { @MainActor in bridge.onUndo() }
                    return nil
                default:
                    break
                }
            } else if mods == [.command, .shift], chars == "z" {
                Task { @MainActor in bridge.onRedo() }
                return nil
            }
            return event
        }

        NSApp.activate(ignoringOtherApps: true)
        win.makeKeyAndOrderFront(nil)
    }

    func dismiss() {
        if let m = keyMonitor {
            NSEvent.removeMonitor(m)
            keyMonitor = nil
        }
        window?.close()
        window = nil
    }
}

// MARK: - SwiftUI Screenshot Annotator Studio View

struct ScreenshotAnnotatorView: View {
    let image: NSImage
    let cgImage: CGImage
    let defaultSaveDirDisplay: String
    private let commandBridge: AnnotatorCommandBridge?
    var onFinish: (ScreenshotOutputAction, Data?) -> Void

    @State private var selectedTool: ScreenshotTool = .rectangle
    @State private var selectedColor: ScreenshotAnnotationColor = .crimson
    @State private var selectedStroke: ScreenshotStrokePreset = .medium

    @State private var annotations: [ScreenshotAnnotation]
    @State private var redoStack: [ScreenshotAnnotation] = []
    @State private var activeDraft: ScreenshotAnnotation? = nil

    // Inline text annotation state
    @State private var pendingTextOrigin: CGPoint? = nil
    @State private var pendingTextDraft: String = ""
    @FocusState private var isTextInputFocused: Bool

    init(
        image: NSImage,
        cgImage: CGImage,
        defaultSaveDirDisplay: String,
        initialAnnotations: [ScreenshotAnnotation] = [],
        commandBridge: AnnotatorCommandBridge? = nil,
        onFinish: @escaping (ScreenshotOutputAction, Data?) -> Void
    ) {
        self.image = image
        self.cgImage = cgImage
        self.defaultSaveDirDisplay = defaultSaveDirDisplay
        self.commandBridge = commandBridge
        self.onFinish = onFinish
        _annotations = State(initialValue: initialAnnotations)
    }

    var body: some View {
        ZStack {
            VStack(spacing: 0) {
                topAnnotationToolbar
                Rectangle().fill(DS.borderSubtle).frame(height: 1)
                canvasStage
                Rectangle().fill(DS.borderSubtle).frame(height: 1)
                bottomActionBar
            }
            .background(DS.canvas)

            // Dedicated slim top drag handle (keeps canvas drags 100% free of window movement)
            VStack {
                WindowDragHandle()
                    .frame(height: 20)
                    .padding(.leading, 72)
                Spacer()
            }
        }
        .onAppear {
            wireCommandBridge()
        }
        .onKeyPress(.escape) {
            handleEscapeKey()
            return .handled
        }
        .onKeyPress(.return) {
            if pendingTextOrigin != nil {
                commitPendingText()
                return .handled
            }
            finishWith(.copyToClipboard)
            return .handled
        }
        .onKeyPress(characters: CharacterSet(charactersIn: "zZ")) { press in
            guard press.modifiers.contains(.command), pendingTextOrigin == nil else { return .ignored }
            if press.modifiers.contains(.shift) {
                redoAnnotation()
            } else {
                undoAnnotation()
            }
            return .handled
        }
        .onKeyPress(characters: CharacterSet(charactersIn: "cC")) { press in
            guard press.modifiers.contains(.command), pendingTextOrigin == nil else { return .ignored }
            finishWith(.copyToClipboard)
            return .handled
        }
        .onKeyPress(characters: CharacterSet(charactersIn: "sS")) { press in
            guard press.modifiers.contains(.command), pendingTextOrigin == nil else { return .ignored }
            finishWith(.saveToDefaultFolder)
            return .handled
        }
    }

    private func wireCommandBridge() {
        guard let bridge = commandBridge else { return }
        bridge.isEditingText = { pendingTextOrigin != nil }
        bridge.onEscape = { handleEscapeKey() }
        bridge.onReturn = { finishWith(.copyToClipboard) }
        bridge.onCopy = { finishWith(.copyToClipboard) }
        bridge.onSave = { finishWith(.saveToDefaultFolder) }
        bridge.onUndo = { undoAnnotation() }
        bridge.onRedo = { redoAnnotation() }
    }

    private func handleEscapeKey() {
        if pendingTextOrigin != nil {
            pendingTextOrigin = nil
            pendingTextDraft = ""
            return
        }
        onFinish(.cancel, nil)
    }

    // MARK: - Top Annotation Toolbar (Strict Fixed-Width Regions — Zero Layout Jump!)

    private var topAnnotationToolbar: some View {
        HStack(spacing: 10) {
            // Compact Icon Tool Selector Segmented Strip (Fixed width, tooltips for every tool)
            HStack(spacing: 2) {
                ForEach(ScreenshotTool.allCases) { tool in
                    let active = selectedTool == tool
                    Button {
                        commitPendingText()
                        selectedTool = tool
                    } label: {
                        Image(systemName: tool.icon)
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(active ? .white : DS.inkSecondary)
                            .frame(width: 30, height: 28)
                            .background(
                                RoundedRectangle(cornerRadius: 7, style: .continuous)
                                    .fill(active ? DS.accent : Color.clear)
                            )
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .pointingHand()
                    .help(tool.label)
                }
            }
            .padding(3)
            .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(DS.surfaceMuted))

            Rectangle().fill(DS.borderSubtle).frame(width: 1, height: 18)

            // Fixed-Width Options Container (232pt) so switching Mosaic <-> Highlighter/Pen NEVER shifts layout!
            ZStack(alignment: .leading) {
                if selectedTool == .mosaic {
                    HStack(spacing: 8) {
                        HStack(spacing: 4.5) {
                            Image(systemName: "checkerboard.rectangle")
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundStyle(DS.warmAmber)
                            Text("马赛克块")
                                .font(.system(size: 11, weight: .medium))
                                .foregroundStyle(DS.inkSecondary)
                        }
                        Spacer(minLength: 4)
                        Rectangle().fill(DS.borderSubtle).frame(width: 1, height: 16)
                        strokePresetStrip
                    }
                } else {
                    HStack(spacing: 8) {
                        HStack(spacing: 5.5) {
                            ForEach(ScreenshotAnnotationColor.allCases) { col in
                                let active = selectedColor == col
                                Button {
                                    selectedColor = col
                                } label: {
                                    Circle()
                                        .fill(col.swiftUIColor)
                                        .frame(width: 16, height: 16)
                                        .overlay(
                                            Circle()
                                                .strokeBorder(DS.surface, lineWidth: active ? 2 : 0)
                                                .padding(1)
                                        )
                                        .overlay(
                                            Circle()
                                                .strokeBorder(active ? col.swiftUIColor : DS.borderMedium, lineWidth: active ? 1.5 : 0.8)
                                        )
                                        .scaleEffect(active ? 1.12 : 1.0)
                                }
                                .buttonStyle(.plain)
                                .pointingHand()
                            }
                        }

                        Rectangle().fill(DS.borderSubtle).frame(width: 1, height: 16)

                        strokePresetStrip
                    }
                }
            }
            .frame(width: 232, height: 28, alignment: .leading)

            Spacer(minLength: 6)

            // Undo / Redo / Clear (Clear ALWAYS occupies fixed width — zero jumping!)
            HStack(spacing: 4) {
                Button(action: undoAnnotation) {
                    Image(systemName: "arrow.uturn.backward")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(annotations.isEmpty ? DS.inkTertiary.opacity(0.45) : DS.inkSecondary)
                        .frame(width: 26, height: 26)
                        .background(RoundedRectangle(cornerRadius: 7).fill(DS.surfaceMuted.opacity(0.85)))
                }
                .buttonStyle(.plain)
                .disabled(annotations.isEmpty)
                .pointingHand(!annotations.isEmpty)
                .help("撤销上一笔 (⌘Z)")

                Button(action: redoAnnotation) {
                    Image(systemName: "arrow.uturn.forward")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(redoStack.isEmpty ? DS.inkTertiary.opacity(0.45) : DS.inkSecondary)
                        .frame(width: 26, height: 26)
                        .background(RoundedRectangle(cornerRadius: 7).fill(DS.surfaceMuted.opacity(0.85)))
                }
                .buttonStyle(.plain)
                .disabled(redoStack.isEmpty)
                .pointingHand(!redoStack.isEmpty)
                .help("重做 (⌘⇧Z)")

                Button {
                    annotations.removeAll()
                    redoStack.removeAll()
                } label: {
                    Text("清空")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(annotations.isEmpty ? DS.inkTertiary.opacity(0.42) : DS.danger)
                        .frame(width: 40, height: 26)
                        .background(RoundedRectangle(cornerRadius: 7).fill(annotations.isEmpty ? DS.surfaceMuted.opacity(0.55) : DS.dangerSoft.opacity(0.6)))
                }
                .buttonStyle(.plain)
                .disabled(annotations.isEmpty)
                .pointingHand(!annotations.isEmpty)
            }
        }
        .padding(.leading, 76) // clear macOS traffic lights
        .padding(.trailing, 14)
        .padding(.top, 10)
        .padding(.bottom, 10)
        .frame(height: 50)
        .background(DS.surface)
    }

    private var strokePresetStrip: some View {
        HStack(spacing: 4) {
            ForEach(ScreenshotStrokePreset.allCases) { preset in
                let active = selectedStroke == preset
                Button {
                    selectedStroke = preset
                } label: {
                    Circle()
                        .fill(active ? DS.inkPrimary : DS.inkTertiary.opacity(0.65))
                        .frame(width: preset.dotDiameter, height: preset.dotDiameter)
                        .frame(width: 22, height: 22)
                        .background(Circle().fill(active ? DS.surfaceElevated : Color.clear))
                        .overlay(Circle().strokeBorder(active ? DS.borderMedium : Color.clear, lineWidth: 1))
                }
                .buttonStyle(.plain)
                .pointingHand()
                .help("尺寸：\(preset.label)")
            }
        }
    }

    // MARK: - Interactive Aspect-Fit Canvas Stage

    private var canvasStage: some View {
        GeometryReader { geo in
            let availW = max(80, geo.size.width - 36)
            let availH = max(80, geo.size.height - 32)
            let imgW = max(1, CGFloat(cgImage.width))
            let imgH = max(1, CGFloat(cgImage.height))
            let scale = min(availW / imgW, availH / imgH)
            let displaySize = CGSize(width: imgW * scale, height: imgH * scale)

            ZStack {
                Color.clear

                ZStack(alignment: .topLeading) {
                    // Base Screenshot
                    Image(nsImage: image)
                        .resizable()
                        .interpolation(.high)
                        .frame(width: displaySize.width, height: displaySize.height)

                    // Committed + Active Mosaic Tiles
                    let allItems = annotations + (activeDraft.map { [$0] } ?? [])
                    ForEach(allItems) { ann in
                        if case .mosaic(let start, let end) = ann.kind {
                            let norm = ScreenshotAnnotationRenderer.normalizedRect(from: start, to: end)
                            if let tileCG = ScreenshotAnnotationRenderer.makeMosaicTile(from: cgImage, normalizedRect: norm, preset: ann.stroke) {
                                Image(nsImage: NSImage(cgImage: tileCG, size: NSSize(width: tileCG.width, height: tileCG.height)))
                                    .resizable()
                                    .interpolation(.none)
                                    .frame(width: norm.width * displaySize.width, height: norm.height * displaySize.height)
                                    .offset(x: norm.minX * displaySize.width, y: norm.minY * displaySize.height)
                            }
                        }
                    }

                    // Vector & Text Overlay Canvas
                    Canvas { context, size in
                        let strokeScale = max(0.85, min(size.width, size.height) / 680.0)
                        for ann in allItems {
                            ScreenshotAnnotationRenderer.drawInSwiftUI(ann, context: &context, size: size, scaleFactor: strokeScale)
                        }
                    }
                    .frame(width: displaySize.width, height: displaySize.height)
                    .allowsHitTesting(false)

                    // Committed Text Pills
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
                                .shadow(color: Color.black.opacity(0.22), radius: 3, y: 1)
                                .position(
                                    x: min(displaySize.width - 44, max(44, origin.x * displaySize.width + 32)),
                                    y: min(displaySize.height - 16, max(16, origin.y * displaySize.height + 12))
                                )
                                .allowsHitTesting(false)
                        }
                    }

                    // Active Inline Text Input Box
                    if let textOrigin = pendingTextOrigin {
                        HStack(spacing: 4) {
                            TextField("输入标注文字，回车确认…", text: $pendingTextDraft)
                                .textFieldStyle(.plain)
                                .font(.system(size: 13.5, weight: .bold))
                                .foregroundStyle(.white)
                                .focused($isTextInputFocused)
                                .frame(minWidth: 140, maxWidth: 240)
                                .onSubmit { commitPendingText() }
                            Button {
                                commitPendingText()
                            } label: {
                                Image(systemName: "checkmark.circle.fill")
                                    .font(.system(size: 13))
                                    .foregroundStyle(.white.opacity(0.9))
                            }
                            .buttonStyle(.plain)
                        }
                        .padding(.horizontal, 9)
                        .padding(.vertical, 5)
                        .background(
                            RoundedRectangle(cornerRadius: 7, style: .continuous)
                                .fill(selectedColor.swiftUIColor.opacity(0.95))
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 7, style: .continuous)
                                .strokeBorder(.white.opacity(0.75), lineWidth: 1.2)
                        )
                        .shadow(color: Color.black.opacity(0.28), radius: 8, y: 3)
                        .position(
                            x: min(displaySize.width - 110, max(100, textOrigin.x * displaySize.width + 70)),
                            y: min(displaySize.height - 20, max(20, textOrigin.y * displaySize.height + 14))
                        )
                    }
                }
                .frame(width: displaySize.width, height: displaySize.height)
                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .strokeBorder(DS.borderMedium, lineWidth: 1)
                )
                .shadow(color: Color.black.opacity(0.18), radius: 16, y: 6)
                .contentShape(Rectangle())
                .onHover { hovering in
                    if hovering {
                        NSCursor.crosshair.set()
                    } else {
                        NSCursor.arrow.set()
                    }
                }
                .gesture(
                    DragGesture(minimumDistance: 0)
                        .onChanged { value in
                            let nx = max(0, min(1, value.location.x / max(1, displaySize.width)))
                            let ny = max(0, min(1, value.location.y / max(1, displaySize.height)))
                            let pt = CGPoint(x: nx, y: ny)

                            if selectedTool == .text {
                                return
                            }

                            if pendingTextOrigin != nil {
                                commitPendingText()
                            }

                            if activeDraft == nil {
                                let startX = max(0, min(1, value.startLocation.x / max(1, displaySize.width)))
                                let startY = max(0, min(1, value.startLocation.y / max(1, displaySize.height)))
                                let startPt = CGPoint(x: startX, y: startY)
                                activeDraft = makeInitialDraft(start: startPt, current: pt)
                            } else {
                                updateActiveDraft(current: pt)
                            }
                        }
                        .onEnded { value in
                            let nx = max(0, min(1, value.location.x / max(1, displaySize.width)))
                            let ny = max(0, min(1, value.location.y / max(1, displaySize.height)))
                            let pt = CGPoint(x: nx, y: ny)

                            if selectedTool == .text {
                                if pendingTextOrigin != nil {
                                    commitPendingText()
                                }
                                pendingTextOrigin = pt
                                pendingTextDraft = ""
                                DispatchQueue.main.asyncAfter(deadline: .now() + 0.03) {
                                    isTextInputFocused = true
                                }
                                return
                            }

                            if let draft = activeDraft {
                                annotations.append(draft)
                                redoStack.removeAll()
                                activeDraft = nil
                            }
                        }
                )
                .overlay(alignment: .bottomTrailing) {
                    Text("\(cgImage.width) × \(cgImage.height) px")
                        .font(.system(size: 10, weight: .semibold, design: .monospaced))
                        .foregroundStyle(DS.inkSecondary)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 3)
                        .background(Capsule().fill(DS.surfaceElevated.opacity(0.9)))
                        .overlay(Capsule().strokeBorder(DS.borderSubtle, lineWidth: 0.8))
                        .padding(10)
                        .allowsHitTesting(false)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    // MARK: - Bottom Output Action Bar

    private var bottomActionBar: some View {
        HStack(spacing: 10) {
            Button {
                onFinish(.cancel, nil)
            } label: {
                Label("取消 (Esc)", systemImage: "xmark")
            }
            .buttonStyle(PillActionButtonStyle())

            HStack(spacing: 5) {
                Image(systemName: "folder")
                    .font(.system(size: 10.5))
                    .foregroundStyle(DS.inkTertiary)
                Text("默认保存：\(defaultSaveDirDisplay)")
                    .font(.system(size: 11))
                    .foregroundStyle(DS.inkTertiary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }

            Spacer(minLength: 8)

            Menu {
                Button {
                    finishWith(.askAI)
                } label: {
                    Label("发送到 AI 副驾提问（多模态 / OCR 双轨）", systemImage: "sparkles")
                }
                Button {
                    finishWith(.extractOCR)
                } label: {
                    Label("离线 OCR 提字并复制到剪贴板", systemImage: "text.viewfinder")
                }
                Button {
                    finishWith(.pinToScreen(nil))
                } label: {
                    Label("钉在桌面上方悬浮对照", systemImage: "pin.fill")
                }
                Divider()
                Button {
                    finishWith(.saveAndCopy)
                } label: {
                    Label("保存到文件并同时复制到剪贴板", systemImage: "square.on.square")
                }
                Button {
                    finishWith(.saveToIdea)
                } label: {
                    Label("保存图片并附记到想法库（不建文档）", systemImage: "lightbulb")
                }
            } label: {
                Image(systemName: "ellipsis")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(DS.inkSecondary)
                    .frame(width: 28, height: 26)
                    .background(Capsule().fill(DS.surfaceMuted))
                    .overlay(Capsule().strokeBorder(DS.borderSubtle, lineWidth: 1))
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .frame(width: 28, height: 26)
            .pointingHand()
            .help("更多操作（问 AI / 离线提字 / 钉屏 / 保存选项）")

            Button {
                finishWith(.pinToScreen(nil))
            } label: {
                Label("钉屏", systemImage: "pin.fill")
            }
            .buttonStyle(PillActionButtonStyle())

            Button {
                finishWith(.askAI)
            } label: {
                Label("问 AI", systemImage: "sparkles")
            }
            .buttonStyle(PillActionButtonStyle(foreground: DS.aiIris, background: DS.aiIris.opacity(0.14), border: DS.aiIris.opacity(0.30)))

            Button {
                chooseSaveAsLocation()
            } label: {
                Label("另存为…", systemImage: "square.and.arrow.down.on.square")
            }
            .buttonStyle(PillActionButtonStyle())

            Button {
                finishWith(.saveToDefaultFolder)
            } label: {
                Label("保存到文件 (⌘S)", systemImage: "folder.badge.plus")
            }
            .buttonStyle(PillActionButtonStyle(foreground: DS.accent, background: DS.accentSoft, border: DS.accent.opacity(0.28)))

            Button {
                finishWith(.copyToClipboard)
            } label: {
                Label("复制到剪贴板 (↩)", systemImage: "doc.on.clipboard.fill")
            }
            .buttonStyle(PillActionButtonStyle(foreground: .white, background: DS.accent, border: .clear))
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 11)
        .background(DS.surface)
    }

    // MARK: - Drawing & State Helpers

    private func makeInitialDraft(start: CGPoint, current: CGPoint) -> ScreenshotAnnotation {
        let kind: ScreenshotAnnotation.Kind
        switch selectedTool {
        case .pen:
            kind = .freehand(points: [start, current], isHighlighter: false)
        case .highlighter:
            kind = .freehand(points: [start, current], isHighlighter: true)
        case .rectangle:
            kind = .rectangle(start: start, end: current)
        case .ellipse:
            kind = .ellipse(start: start, end: current)
        case .arrow:
            kind = .arrow(start: start, end: current)
        case .mosaic:
            kind = .mosaic(start: start, end: current)
        case .text:
            kind = .text(origin: start, content: "")
        }
        return ScreenshotAnnotation(kind: kind, color: selectedColor, stroke: selectedStroke)
    }

    private func updateActiveDraft(current: CGPoint) {
        guard var draft = activeDraft else { return }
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
        activeDraft = draft
    }

    private func commitPendingText() {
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

    private func undoAnnotation() {
        guard let last = annotations.popLast() else { return }
        redoStack.append(last)
    }

    private func redoAnnotation() {
        guard let next = redoStack.popLast() else { return }
        annotations.append(next)
    }

    private func finishWith(_ action: ScreenshotOutputAction) {
        commitPendingText()
        let pngData = ScreenshotAnnotationRenderer.renderPNGData(baseImage: cgImage, annotations: annotations)
        onFinish(action, pngData)
    }

    private func chooseSaveAsLocation() {
        commitPendingText()
        let pngData = ScreenshotAnnotationRenderer.renderPNGData(baseImage: cgImage, annotations: annotations)
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.png]
        let fmt = DateFormatter()
        fmt.dateFormat = "yyyyMMdd-HHmmss"
        panel.nameFieldStringValue = "looma-shot-\(fmt.string(from: Date())).png"
        panel.prompt = "保存截图"
        panel.begin { response in
            guard response == .OK, let url = panel.url else { return }
            Task { @MainActor in
                onFinish(.saveAs(url), pngData)
            }
        }
    }
}
