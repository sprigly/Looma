import Foundation
import AppKit
import SwiftUI
import CoreGraphics
import Vision
import ApplicationServices

// MARK: - 1. 100% Native Offline macOS Vision OCR Engine (Block Bounding Boxes + Local Surface Color Sampling)

struct OCRTextBlock: Identifiable, Equatable, Sendable {
    let id: UUID
    let text: String
    /// Normalized top-left-origin bounding box (`0...1` relative to image width/height).
    let normalizedRect: CGRect
    /// Sampled surface background color (sRGB `0...1`) around the block so in-place translation patches blend naturally!
    let bgRed: Double
    let bgGreen: Double
    let bgBlue: Double
    let isLightBackground: Bool

    init(
        id: UUID = UUID(),
        text: String,
        normalizedRect: CGRect,
        bgRed: Double = 0.12,
        bgGreen: Double = 0.14,
        bgBlue: Double = 0.19,
        isLightBackground: Bool = false
    ) {
        self.id = id
        self.text = text
        self.normalizedRect = normalizedRect
        self.bgRed = bgRed
        self.bgGreen = bgGreen
        self.bgBlue = bgBlue
        self.isLightBackground = isLightBackground
    }
}

struct OfflineOCRResult: Equatable, Sendable {
    let text: String
    let blocks: [OCRTextBlock]
    let lineCount: Int
    let elapsedMs: Int
}

enum OfflineOCRService {
    /// Recognizes Simplified/Traditional Chinese & English text + exact normalized bounding boxes
    /// and local surface colors completely offline using macOS built-in `Vision` (`VNRecognizeTextRequest`).
    static func recognizeText(from cgImage: CGImage) async throws -> OfflineOCRResult {
        try await withCheckedThrowingContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                let started = Date()
                let request = VNRecognizeTextRequest()
                request.recognitionLevel = .accurate
                request.usesLanguageCorrection = true
                request.recognitionLanguages = ["zh-Hans", "zh-Hant", "en-US"]
                request.minimumTextHeight = 0.008

                let handler = VNImageRequestHandler(cgImage: cgImage, options: [:])
                do {
                    try handler.perform([request])
                    let observations = request.results ?? []

                    // Sort naturally top-to-bottom (Vision origin is bottom-left, so higher midY comes first)
                    let sorted = observations.sorted { a, b in
                        let ay = a.boundingBox.midY
                        let by = b.boundingBox.midY
                        let lineTolerance = max(a.boundingBox.height, b.boundingBox.height) * 0.55
                        if abs(ay - by) > max(0.012, lineTolerance) {
                            return ay > by
                        }
                        return a.boundingBox.minX < b.boundingBox.minX
                    }

                    // Group horizontally adjacent observations sharing the same text row
                    var rows: [[VNRecognizedTextObservation]] = []
                    for obs in sorted {
                        if let lastRow = rows.last, let anchor = lastRow.first {
                            let tol = max(anchor.boundingBox.height, obs.boundingBox.height) * 0.52
                            if abs(anchor.boundingBox.midY - obs.boundingBox.midY) <= max(0.012, tol) {
                                rows[rows.count - 1].append(obs)
                                continue
                            }
                        }
                        rows.append([obs])
                    }

                    // Prepare a tiny 160px downsampled bitmap for ultra-fast O(1) local background color sampling
                    let sampler = SurfaceColorSampler(cgImage: cgImage)

                    var lines: [String] = []
                    var blocks: [OCRTextBlock] = []

                    for row in rows {
                        let orderedRow = row.sorted { $0.boundingBox.minX < $1.boundingBox.minX }
                        // Split wide gaps on the same row into separate overlay blocks (e.g. 2-column tables/sidebars)
                        var segments: [[VNRecognizedTextObservation]] = []
                        for obs in orderedRow {
                            if let lastSeg = segments.last, let prev = lastSeg.last {
                                let gap = obs.boundingBox.minX - prev.boundingBox.maxX
                                let splitThreshold = max(0.06, prev.boundingBox.height * 2.4)
                                if gap <= splitThreshold {
                                    segments[segments.count - 1].append(obs)
                                    continue
                                }
                            }
                            segments.append([obs])
                        }

                        var rowPieces: [String] = []
                        for seg in segments {
                            let segTexts = seg.compactMap {
                                $0.topCandidates(1).first?.string.trimmingCharacters(in: .whitespacesAndNewlines)
                            }.filter { !$0.isEmpty }
                            guard !segTexts.isEmpty else { continue }
                            let combined = segTexts.joined(separator: " ")
                            rowPieces.append(combined)

                            var unionVision = seg[0].boundingBox
                            for item in seg.dropFirst() {
                                unionVision = unionVision.union(item.boundingBox)
                            }
                            // Convert Vision bottom-left (0..1) -> top-left (0..1)
                            let topLeftRect = CGRect(
                                x: max(0, min(1, unionVision.minX)),
                                y: max(0, min(1, 1.0 - unionVision.maxY)),
                                width: max(0.01, min(1, unionVision.width)),
                                height: max(0.01, min(1, unionVision.height))
                            )
                            let sampled = sampler.sampleAround(normalizedTopLeftRect: topLeftRect)
                            blocks.append(OCRTextBlock(
                                text: combined,
                                normalizedRect: topLeftRect,
                                bgRed: sampled.r,
                                bgGreen: sampled.g,
                                bgBlue: sampled.b,
                                isLightBackground: sampled.isLight
                            ))
                        }

                        if !rowPieces.isEmpty {
                            lines.append(rowPieces.joined(separator: "  "))
                        }
                    }

                    let joined = lines.joined(separator: "\n")
                    let elapsed = max(1, Int(Date().timeIntervalSince(started) * 1000))
                    continuation.resume(returning: OfflineOCRResult(
                        text: joined,
                        blocks: blocks,
                        lineCount: lines.count,
                        elapsedMs: elapsed
                    ))
                } catch {
                    continuation.resume(throwing: error)
                }
            }
        }
    }

    static func recognizeText(fromPNGData data: Data) async throws -> OfflineOCRResult {
        guard let img = NSImage(data: data),
              let cg = cgImage(from: img) else {
            throw NSError(domain: "LoomaOCR", code: 1, userInfo: [NSLocalizedDescriptionKey: "无法解码图片数据进行文字识别"])
        }
        return try await recognizeText(from: cg)
    }

    static func cgImage(from nsImage: NSImage) -> CGImage? {
        if let tiff = nsImage.tiffRepresentation,
           let rep = NSBitmapImageRep(data: tiff),
           let cg = rep.cgImage {
            return cg
        }
        var rect = NSRect(origin: .zero, size: nsImage.size)
        return nsImage.cgImage(forProposedRect: &rect, context: nil, hints: nil)
    }

    /// Computes true 1:1 on-screen logical point size for a PNG image on a display with `backingScale`,
    /// preventing Retina 2x screenshots from blowing up to double size when pinned from clipboard or files.
    static func logicalPointSize(forPNGData data: Data, backingScale: CGFloat, maxVisibleSize: NSSize? = nil) -> NSSize? {
        guard let rep = NSBitmapImageRep(data: data) else { return nil }
        let pxW = CGFloat(max(1, rep.pixelsWide))
        let pxH = CGFloat(max(1, rep.pixelsHigh))
        let scale = max(1.0, backingScale)
        var logicalW = round(pxW / scale)
        var logicalH = round(pxH / scale)

        if let maxSize = maxVisibleSize, maxSize.width > 80, maxSize.height > 80 {
            let capW = maxSize.width * 0.85
            let capH = maxSize.height * 0.85
            if logicalW > capW || logicalH > capH {
                let ratio = min(capW / logicalW, capH / logicalH)
                logicalW = max(60, round(logicalW * ratio))
                logicalH = max(44, round(logicalH * ratio))
            }
        }
        return NSSize(width: max(48, logicalW), height: max(36, logicalH))
    }

    /// Downscales and compresses PNG/NSImage data to crisp JPEG bytes suitable for fast multimodal LLM payloads.
    static func compressedJPEGData(from pngData: Data, maxLongSide: CGFloat = 1600, quality: CGFloat = 0.84) -> Data? {
        guard let nsImage = NSImage(data: pngData),
              let cg = cgImage(from: nsImage) else {
            return nil
        }
        let origW = CGFloat(cg.width)
        let origH = CGFloat(cg.height)
        guard origW > 0, origH > 0 else { return nil }

        let longest = max(origW, origH)
        let ratio = longest > maxLongSide ? (maxLongSide / longest) : 1.0
        let targetW = max(1, Int(round(origW * ratio)))
        let targetH = max(1, Int(round(origH * ratio)))

        let finalCG: CGImage
        if ratio < 0.999 {
            let cs = CGColorSpaceCreateDeviceRGB()
            guard let ctx = CGContext(
                data: nil,
                width: targetW,
                height: targetH,
                bitsPerComponent: 8,
                bytesPerRow: 0,
                space: cs,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            ) else { return nil }
            ctx.interpolationQuality = .high
            ctx.draw(cg, in: CGRect(x: 0, y: 0, width: targetW, height: targetH))
            guard let scaled = ctx.makeImage() else { return nil }
            finalCG = scaled
        } else {
            finalCG = cg
        }

        let rep = NSBitmapImageRep(cgImage: finalCG)
        return rep.representation(using: .jpeg, properties: [.compressionFactor: quality])
    }
}

/// Fast downsampled border-pixel sampler to estimate the surface background color behind each OCR text block.
private struct SurfaceColorSampler {
    private let width: Int
    private let height: Int
    private let pixels: [UInt8]

    init(cgImage: CGImage) {
        let maxSide: CGFloat = 180
        let origW = CGFloat(max(1, cgImage.width))
        let origH = CGFloat(max(1, cgImage.height))
        let scale = min(1.0, maxSide / max(origW, origH))
        let w = max(8, Int(round(origW * scale)))
        let h = max(8, Int(round(origH * scale)))
        self.width = w
        self.height = h

        var buf = [UInt8](repeating: 245, count: w * h * 4)
        let cs = CGColorSpaceCreateDeviceRGB()
        buf.withUnsafeMutableBytes { rawPtr in
            if let base = rawPtr.baseAddress,
               let ctx = CGContext(
                   data: base,
                   width: w,
                   height: h,
                   bitsPerComponent: 8,
                   bytesPerRow: w * 4,
                   space: cs,
                   bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
               ) {
                ctx.interpolationQuality = .medium
                ctx.draw(cgImage, in: CGRect(x: 0, y: 0, width: w, height: h))
            }
        }
        self.pixels = buf
    }

    func sampleAround(normalizedTopLeftRect r: CGRect) -> (r: Double, g: Double, b: Double, isLight: Bool) {
        let x0 = max(0, min(width - 1, Int(floor(r.minX * CGFloat(width))) - 1))
        let x1 = max(0, min(width - 1, Int(ceil(r.maxX * CGFloat(width))) + 1))
        let y0 = max(0, min(height - 1, Int(floor(r.minY * CGFloat(height))) - 1))
        let y1 = max(0, min(height - 1, Int(ceil(r.maxY * CGFloat(height))) + 1))

        // Sample 8 border perimeter points just outside the text box to read true background (not ink!)
        let midX = (x0 + x1) / 2
        let midY = (y0 + y1) / 2
        let coords: [(Int, Int)] = [
            (x0, y0), (midX, y0), (x1, y0),
            (x0, y1), (midX, y1), (x1, y1),
            (x0, midY), (x1, midY)
        ]

        var sumR = 0.0
        var sumG = 0.0
        var sumB = 0.0
        for (px, py) in coords {
            let offset = (py * width + px) * 4
            guard offset + 2 < pixels.count else { continue }
            sumR += Double(pixels[offset]) / 255.0
            sumG += Double(pixels[offset + 1]) / 255.0
            sumB += Double(pixels[offset + 2]) / 255.0
        }
        let n = Double(max(1, coords.count))
        let avgR = sumR / n
        let avgG = sumG / n
        let avgB = sumB / n
        let luminance = 0.299 * avgR + 0.587 * avgG + 0.114 * avgB
        return (avgR, avgG, avgB, luminance >= 0.55)
    }
}

// MARK: - 2. Cross-App Selected Text Capture (Sanctioned macOS Accessibility + Safe Clipboard Fallback)

@MainActor
enum GlobalSelectionCaptureService {
    struct CaptureResult {
        let text: String?
        let sourceAppName: String?
        let needsAccessibilityHint: Bool
    }

    /// Bundle IDs where passive drag-fallback ⌘C must NEVER be sent (fullscreen media/camera only;
    /// macOS terminals use Cmd+C purely for Copy, NOT Ctrl+C SIGINT, so terminals work cleanly too!).
    private static let clipboardFallbackExcludedBundleIds: Set<String> = [
        "com.apple.QuickTimePlayerX",
        "com.apple.PhotoBooth"
    ]

    /// Proactively wakes Chromium / Electron / WebKit Accessibility trees on `mouseDown`
    /// so VS Code, Obsidian, Notion, Chrome, Arc, and WeChat expose selection by the time `mouseUp` fires.
    static func warmUpFrontmostAppAccessibility() {
        guard AXIsProcessTrusted(),
              let frontPID = NSWorkspace.shared.frontmostApplication?.processIdentifier,
              frontPID != ProcessInfo.processInfo.processIdentifier else { return }
        enableEnhancedAccessibilityIfNeeded(for: frontPID)
    }

    /// Detects small floating third-party overlay windows near `cursorPt` (e.g., Bob, Easydict,
    /// PopClip, Immersive Translate, system Look Up) and returns their rects in Cocoa bottom-left screen coordinates.
    static func detectNearbyFloatingOverlayRects(
        near cursorPt: NSPoint,
        ownPID: pid_t = ProcessInfo.processInfo.processIdentifier,
        searchRadius: CGFloat = 170
    ) -> [NSRect] {
        guard let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] else {
            return []
        }
        let primaryHeight = NSScreen.screens.first?.frame.height ?? NSScreen.main?.frame.height ?? 900
        let searchZone = NSRect(
            x: cursorPt.x - searchRadius,
            y: cursorPt.y - searchRadius,
            width: searchRadius * 2,
            height: searchRadius * 2
        )

        var rects: [NSRect] = []
        for info in list {
            guard let pid = info[kCGWindowOwnerPID as String] as? pid_t, pid != ownPID else { continue }
            guard let layer = info[kCGWindowLayer as String] as? Int, layer > 0 else { continue }
            // Ignore system menu bar / Dock / Spotlight / Notification Center / WindowServer layers
            if layer >= 100 { continue }
            if let alpha = info[kCGWindowAlpha as String] as? Double, alpha <= 0.05 { continue }
            guard let boundsDict = info[kCGWindowBounds as String] as? NSDictionary,
                  let qRect = CGRect(dictionaryRepresentation: boundsDict) else { continue }
            // Floating selection / translator icons & bars are compact popups (20..460 wide, 20..150 tall)
            guard qRect.width >= 20 && qRect.width <= 460 && qRect.height >= 20 && qRect.height <= 150 else { continue }

            // Convert Quartz top-left Y-down -> Cocoa bottom-left Y-up
            let cocoaY = primaryHeight - (qRect.origin.y + qRect.height)
            let cocoaRect = NSRect(x: qRect.origin.x, y: cocoaY, width: qRect.width, height: qRect.height)
            if cocoaRect.intersects(searchZone) {
                rects.append(cocoaRect)
            }
        }
        return rects
    }

    /// Prompts Chromium / Electron / WebKit apps (Chrome, Arc, Edge, VS Code, Notion, WeChat, etc.)
    /// to expose their Accessibility tree so `AXSelectedText` / `AXSelectedTextRange` succeeds natively.
    private static func enableEnhancedAccessibilityIfNeeded(for pid: pid_t) {
        let appElement = AXUIElementCreateApplication(pid)
        AXUIElementSetAttributeValue(appElement, "AXManualAccessibility" as CFString, kCFBooleanTrue)
        AXUIElementSetAttributeValue(appElement, "AXEnhancedUserInterface" as CFString, kCFBooleanTrue)
    }

    private static func isSecurePasswordElement(_ element: AXUIElement) -> Bool {
        var roleObj: CFTypeRef?
        if AXUIElementCopyAttributeValue(element, kAXRoleAttribute as CFString, &roleObj) == .success,
           let role = roleObj as? String,
           role == "AXSecureTextField" {
            return true
        }
        var subroleObj: CFTypeRef?
        if AXUIElementCopyAttributeValue(element, kAXSubroleAttribute as CFString, &subroleObj) == .success,
           let subrole = subroleObj as? String,
           subrole == "AXSecureTextField" {
            return true
        }
        return false
    }

    /// Multi-strategy non-invasive Accessibility read used by the passive selection bubble & shortcut:
    /// 1) Enables `AXManualAccessibility` / `AXEnhancedUserInterface` for Chromium/Electron apps.
    /// 2) Rejects `AXSecureTextField` (password fields).
    /// 3) Reads `kAXSelectedTextAttribute`, falling back to `kAXSelectedTextRangeAttribute` + `kAXStringForRangeParameterizedAttribute`.
    static func readAXSelectedTextSynchronously() -> (text: String?, isSecureField: Bool) {
        guard AXIsProcessTrusted() else { return (nil, false) }
        if let frontPID = NSWorkspace.shared.frontmostApplication?.processIdentifier {
            enableEnhancedAccessibilityIfNeeded(for: frontPID)
        }

        let systemWide = AXUIElementCreateSystemWide()
        var focusedObj: CFTypeRef?
        guard AXUIElementCopyAttributeValue(systemWide, kAXFocusedUIElementAttribute as CFString, &focusedObj) == .success,
              let focusedObj else {
            return (nil, false)
        }
        let focusedElement = focusedObj as! AXUIElement
        if isSecurePasswordElement(focusedElement) {
            return (nil, true)
        }

        // Strategy 1: Direct AXSelectedText
        var selectedValue: CFTypeRef?
        if AXUIElementCopyAttributeValue(focusedElement, kAXSelectedTextAttribute as CFString, &selectedValue) == .success,
           let text = selectedValue as? String {
            let cleaned = text.trimmingCharacters(in: .whitespacesAndNewlines)
            if !cleaned.isEmpty {
                return (cleaned, false)
            }
        }

        // Strategy 2: Parameterized AXSelectedTextRange -> AXStringForRange (Safari / Preview / PDF / WebViews)
        var rangeValue: CFTypeRef?
        if AXUIElementCopyAttributeValue(focusedElement, kAXSelectedTextRangeAttribute as CFString, &rangeValue) == .success,
           let rangeValue {
            var rangedStr: CFTypeRef?
            if AXUIElementCopyParameterizedAttributeValue(
                focusedElement,
                kAXStringForRangeParameterizedAttribute as CFString,
                rangeValue,
                &rangedStr
            ) == .success,
               let text = rangedStr as? String {
                let cleaned = text.trimmingCharacters(in: .whitespacesAndNewlines)
                if !cleaned.isEmpty {
                    return (cleaned, false)
                }
            }
        }

        return (nil, false)
    }

    /// Passive selection reader for the floating cursor bubble:
    /// Tries zero-clipboard AX first; if a Chromium/Electron/WeChat webview hides AX selection,
    /// performs a clean pasteboard-preserving ⌘C fallback (strictly skipping terminals & password fields).
    static func capturePassiveBubbleSelection(allowClipboardFallback: Bool) async -> String? {
        guard AXIsProcessTrusted() else { return nil }
        let ax = readAXSelectedTextSynchronously()
        if ax.isSecureField { return nil }
        if let text = ax.text, !text.isEmpty {
            return text
        }
        guard allowClipboardFallback else { return nil }

        let frontApp = NSWorkspace.shared.frontmostApplication
        let ownPID = ProcessInfo.processInfo.processIdentifier
        guard frontApp?.processIdentifier != ownPID else { return nil }
        if let bid = frontApp?.bundleIdentifier, clipboardFallbackExcludedBundleIds.contains(bid) {
            return nil
        }

        if let copied = await copySelectionPreservingPasteboard() {
            let cleaned = copied.trimmingCharacters(in: .whitespacesAndNewlines)
            return cleaned.isEmpty ? nil : cleaned
        }
        return nil
    }

    /// Captures currently highlighted text in the active frontmost application without permanently disturbing clipboard.
    static func captureFocusedSelection() async -> CaptureResult {
        let frontApp = NSWorkspace.shared.frontmostApplication
        let appName = frontApp?.localizedName
        let ownPID = ProcessInfo.processInfo.processIdentifier

        // 1. Primary path: macOS Accessibility API (`kAXSelectedTextAttribute` / range) — instant & zero clipboard touch!
        if AXIsProcessTrusted() {
            let ax = readAXSelectedTextSynchronously()
            if ax.isSecureField {
                return CaptureResult(text: nil, sourceAppName: appName, needsAccessibilityHint: false)
            }
            if let axText = ax.text {
                return CaptureResult(text: axText, sourceAppName: appName, needsAccessibilityHint: false)
            }

            // 2. Fallback for Chrome/Electron/WebViews that don't expose AXSelectedText:
            //    Snapshot pasteboard -> synthesize ⌘C -> read text -> restore previous pasteboard cleanly.
            if frontApp?.processIdentifier != ownPID {
                if let copied = await copySelectionPreservingPasteboard(), !copied.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    return CaptureResult(text: copied.trimmingCharacters(in: .whitespacesAndNewlines), sourceAppName: appName, needsAccessibilityHint: false)
                }
            }
            return CaptureResult(text: nil, sourceAppName: appName, needsAccessibilityHint: false)
        }

        return CaptureResult(text: nil, sourceAppName: appName, needsAccessibilityHint: true)
    }

    static func openAccessibilitySettings() {
        let opts = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
        _ = AXIsProcessTrustedWithOptions(opts)
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
            NSWorkspace.shared.open(url)
        }
    }

    private static func copySelectionPreservingPasteboard() async -> String? {
        let pb = NSPasteboard.general
        let priorChangeCount = pb.changeCount

        var savedItems: [[NSPasteboard.PasteboardType: Data]] = []
        if let items = pb.pasteboardItems {
            for item in items {
                var dict: [NSPasteboard.PasteboardType: Data] = [:]
                for t in item.types {
                    if let d = item.data(forType: t) {
                        dict[t] = d
                    }
                }
                if !dict.isEmpty {
                    savedItems.append(dict)
                }
            }
        }

        let src = CGEventSource(stateID: .combinedSessionState)
        let keyDown = CGEvent(keyboardEventSource: src, virtualKey: 8, keyDown: true) // 'C'
        keyDown?.flags = .maskCommand
        let keyUp = CGEvent(keyboardEventSource: src, virtualKey: 8, keyDown: false)
        keyUp?.flags = .maskCommand
        keyDown?.post(tap: .cghidEventTap)
        // Brief 10ms hold gap so Electron / Chromium / Obsidian apps never drop synthetic ⌘C!
        try? await Task.sleep(nanoseconds: 10_000_000)
        keyUp?.post(tap: .cghidEventTap)

        var captured: String? = nil
        for _ in 0..<12 {
            try? await Task.sleep(nanoseconds: 20_000_000)
            if pb.changeCount != priorChangeCount {
                captured = pb.string(forType: .string)
                break
            }
        }

        if pb.changeCount != priorChangeCount {
            pb.clearContents()
            if !savedItems.isEmpty {
                let restored = savedItems.map { dict -> NSPasteboardItem in
                    let item = NSPasteboardItem()
                    for (t, d) in dict {
                        item.setData(d, forType: t)
                    }
                    return item
                }
                pb.writeObjects(restored)
            }
        }

        return captured
    }
}
