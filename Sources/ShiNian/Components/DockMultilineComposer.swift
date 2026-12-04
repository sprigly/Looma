import SwiftUI
import AppKit

// MARK: - Native Auto-Growing Multiline Composer TextView (IME & Dictation-Safe Placeholder + Enter/Shift+Enter + ⌘V Paste)

final class LoomaComposerNSTextView: NSTextView {
    var placeholderText: String = "" {
        didSet {
            if placeholderText != oldValue { needsDisplay = true }
        }
    }
    var placeholderColor: NSColor = .placeholderTextColor {
        didSet {
            if placeholderColor != oldValue { needsDisplay = true }
        }
    }
    var isSingleLine: Bool = false

    var onSubmit: (() -> Void)?
    var onEscape: (() -> Void)?
    var onActivated: (() -> Void)?
    var onInterceptPaste: (() -> Bool)?
    var onLiveTextOrCompositionChanged: (() -> Void)?

    /// Pure unit-testable visibility rule: placeholder hides immediately when EITHER committed text
    /// is non-empty OR macOS Dictation / IME marked composition is active.
    static func shouldDisplayPlaceholder(committedText: String, hasMarkedText: Bool) -> Bool {
        committedText.isEmpty && !hasMarkedText
    }

    override func mouseDown(with event: NSEvent) {
        onActivated?()
        if let win = window {
            if !win.isKeyWindow {
                win.orderFrontRegardless()
                win.makeKey()
            }
            if win.firstResponder !== self {
                win.makeFirstResponder(self)
            }
        }
        super.mouseDown(with: event)
    }

    override func becomeFirstResponder() -> Bool {
        let ok = super.becomeFirstResponder()
        if ok {
            needsDisplay = true
            scrollRangeToVisible(selectedRange())
        }
        return ok
    }

    override func setMarkedText(_ string: Any, selectedRange: NSRange, replacementRange: NSRange) {
        super.setMarkedText(string, selectedRange: selectedRange, replacementRange: replacementRange)
        needsDisplay = true
        if isSingleLine { scrollRangeToVisible(self.selectedRange()) }
        onLiveTextOrCompositionChanged?()
    }

    override func unmarkText() {
        super.unmarkText()
        needsDisplay = true
        if isSingleLine { scrollRangeToVisible(self.selectedRange()) }
        onLiveTextOrCompositionChanged?()
    }

    override func insertText(_ string: Any, replacementRange: NSRange) {
        super.insertText(string, replacementRange: replacementRange)
        needsDisplay = true
        if isSingleLine { scrollRangeToVisible(self.selectedRange()) }
        onLiveTextOrCompositionChanged?()
    }

    override func didChangeText() {
        super.didChangeText()
        needsDisplay = true
        if isSingleLine { scrollRangeToVisible(self.selectedRange()) }
        onLiveTextOrCompositionChanged?()
    }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)

        guard !placeholderText.isEmpty,
              Self.shouldDisplayPlaceholder(committedText: self.string, hasMarkedText: self.hasMarkedText()),
              let tc = textContainer else {
            return
        }

        let origin = textContainerOrigin
        let pad = tc.lineFragmentPadding
        let drawWidth = max(40, bounds.width - origin.x * 2 - pad * 2)
        let drawRect = NSRect(
            x: origin.x + pad,
            y: origin.y,
            width: drawWidth,
            height: max(20, bounds.height - origin.y * 2)
        )

        let para = NSMutableParagraphStyle()
        para.lineSpacing = isSingleLine ? 0 : 3.5
        para.lineBreakMode = isSingleLine ? .byTruncatingTail : .byWordWrapping

        let attrs: [NSAttributedString.Key: Any] = [
            .font: font ?? NSFont.systemFont(ofSize: 13.5, weight: .regular),
            .foregroundColor: placeholderColor,
            .paragraphStyle: para
        ]
        (placeholderText as NSString).draw(
            with: drawRect,
            options: isSingleLine ? [.usesLineFragmentOrigin, .truncatesLastVisibleLine] : [.usesLineFragmentOrigin],
            attributes: attrs
        )
    }

    override func keyDown(with event: NSEvent) {
        // Escape (when not composing IME / Dictation candidate)
        if event.keyCode == 53 && !hasMarkedText() {
            onEscape?()
            return
        }
        // Return / Numpad Enter
        if (event.keyCode == 36 || event.keyCode == 76) && !hasMarkedText() {
            let mods = event.modifierFlags.intersection([.shift, .option, .command, .control])
            if !isSingleLine && (mods.contains(.shift) || mods.contains(.option)) {
                super.insertNewline(nil)
                return
            }
            if mods.isEmpty {
                onSubmit?()
                return
            }
        }
        super.keyDown(with: event)
    }

    override func paste(_ sender: Any?) {
        if onInterceptPaste?() == true {
            return
        }
        pasteAsPlainText(sender)
    }
}

/// Dedicated NSScrollView wrapper that keeps single-line & multiline LoomaComposerNSTextView
/// geometry (`frame`, `minSize`, `textContainer.containerSize`) strictly non-zero across SwiftUI
/// layout passes and forwards clicks anywhere inside the box to the text view immediately.
final class DockComposerScrollView: NSScrollView {
    override func layout() {
        super.layout()
        syncDocumentGeometry()
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        syncDocumentGeometry()
    }

    func syncDocumentGeometry() {
        guard let tv = documentView as? LoomaComposerNSTextView else { return }
        let clipSize = contentView.bounds.size
        guard clipSize.width > 1, clipSize.height > 1 else { return }

        if tv.isSingleLine {
            tv.minSize = NSSize(width: clipSize.width, height: clipSize.height)
            tv.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: clipSize.height)
            tv.textContainer?.widthTracksTextView = false
            tv.textContainer?.heightTracksTextView = false
            tv.textContainer?.containerSize = NSSize(
                width: CGFloat.greatestFiniteMagnitude,
                height: CGFloat.greatestFiniteMagnitude
            )
            let neededW = max(clipSize.width, tv.frame.width)
            if abs(tv.frame.height - clipSize.height) > 0.5 || tv.frame.width < clipSize.width {
                tv.frame = NSRect(x: 0, y: 0, width: neededW, height: clipSize.height)
            }
        } else {
            tv.minSize = NSSize(width: clipSize.width, height: clipSize.height)
            tv.maxSize = NSSize(width: clipSize.width, height: CGFloat.greatestFiniteMagnitude)
            tv.textContainer?.widthTracksTextView = true
            tv.textContainer?.heightTracksTextView = false
            tv.textContainer?.containerSize = NSSize(
                width: clipSize.width,
                height: CGFloat.greatestFiniteMagnitude
            )
            if abs(tv.frame.width - clipSize.width) > 0.5 || tv.frame.height < clipSize.height {
                tv.frame = NSRect(
                    x: 0,
                    y: 0,
                    width: clipSize.width,
                    height: max(clipSize.height, tv.frame.height)
                )
            }
        }
    }

    override func mouseDown(with event: NSEvent) {
        if let tv = documentView as? LoomaComposerNSTextView {
            tv.onActivated?()
            if let win = window {
                if !win.isKeyWindow {
                    win.orderFrontRegardless()
                    win.makeKey()
                }
                if win.firstResponder !== tv {
                    win.makeFirstResponder(tv)
                }
            }
            tv.mouseDown(with: event)
            return
        }
        super.mouseDown(with: event)
    }
}

struct DockAutoGrowingTextView: NSViewRepresentable {
    @Binding var text: String
    @Binding var measuredHeight: CGFloat
    @Binding var isFocused: Bool

    var placeholder: String = ""
    var placeholderColor: NSColor = .placeholderTextColor
    var textColor: NSColor
    var focusTick: Int
    var blurTick: Int
    var isSingleLine: Bool = false
    var minHeight: CGFloat = 40
    var maxHeight: CGFloat = 112

    var onSubmit: () -> Void
    var onEscape: () -> Void
    var onActivated: () -> Void
    var onInterceptPaste: () -> Bool

    func makeCoordinator() -> Coordinator {
        Coordinator(parent: self)
    }

    func makeNSView(context: Context) -> DockComposerScrollView {
        let scroll = DockComposerScrollView(frame: NSRect(x: 0, y: 0, width: 240, height: minHeight))
        scroll.drawsBackground = false
        scroll.borderType = .noBorder
        scroll.hasVerticalScroller = false
        scroll.hasHorizontalScroller = false
        scroll.autohidesScrollers = true
        scroll.scrollerStyle = .overlay

        let textView = LoomaComposerNSTextView(frame: NSRect(x: 0, y: 0, width: 240, height: minHeight))
        textView.delegate = context.coordinator
        textView.drawsBackground = false
        textView.backgroundColor = .clear
        textView.isEditable = true
        textView.isSelectable = true
        textView.isRichText = false
        textView.importsGraphics = false
        textView.isAutomaticQuoteSubstitutionEnabled = false
        textView.isAutomaticDashSubstitutionEnabled = false
        textView.isAutomaticTextReplacementEnabled = false
        textView.allowsUndo = true
        textView.isSingleLine = isSingleLine
        textView.placeholderText = placeholder
        textView.placeholderColor = placeholderColor
        textView.font = NSFont.systemFont(ofSize: 13.5, weight: .regular)
        textView.textColor = textColor
        textView.insertionPointColor = textColor
        textView.textContainerInset = NSSize(width: 0, height: isSingleLine ? 3 : 4)
        textView.textContainer?.lineFragmentPadding = 2
        textView.textContainer?.maximumNumberOfLines = isSingleLine ? 1 : 0
        textView.textContainer?.widthTracksTextView = !isSingleLine
        textView.textContainer?.heightTracksTextView = false
        textView.textContainer?.containerSize = NSSize(
            width: isSingleLine ? CGFloat.greatestFiniteMagnitude : 240,
            height: CGFloat.greatestFiniteMagnitude
        )
        textView.isHorizontallyResizable = isSingleLine
        textView.isVerticallyResizable = !isSingleLine
        textView.autoresizingMask = isSingleLine ? [.width, .height] : [.width]
        textView.minSize = NSSize(width: 120, height: minHeight)
        textView.maxSize = NSSize(
            width: CGFloat.greatestFiniteMagnitude,
            height: isSingleLine ? minHeight : CGFloat.greatestFiniteMagnitude
        )

        let paragraph = NSMutableParagraphStyle()
        paragraph.lineSpacing = isSingleLine ? 0 : 3.5
        paragraph.lineBreakMode = isSingleLine ? .byClipping : .byWordWrapping
        textView.defaultParagraphStyle = paragraph
        textView.typingAttributes = [
            .font: NSFont.systemFont(ofSize: 13.5, weight: .regular),
            .foregroundColor: textColor,
            .paragraphStyle: paragraph
        ]

        textView.string = text
        if !text.isEmpty {
            let endPos = (text as NSString).length
            textView.setSelectedRange(NSRange(location: endPos, length: 0))
        }
        textView.onSubmit = onSubmit
        textView.onEscape = onEscape
        textView.onActivated = onActivated
        textView.onInterceptPaste = onInterceptPaste
        textView.onLiveTextOrCompositionChanged = { [weak coord = context.coordinator] in
            coord?.recalculateHeight()
        }

        scroll.documentView = textView
        scroll.syncDocumentGeometry()
        context.coordinator.textView = textView
        context.coordinator.scrollView = scroll
        context.coordinator.lastFocusTick = focusTick
        context.coordinator.lastBlurTick = blurTick
        context.coordinator.recalculateHeight()
        return scroll
    }

    func updateNSView(_ scroll: DockComposerScrollView, context: Context) {
        context.coordinator.parent = self
        guard let tv = context.coordinator.textView else { return }

        tv.isSingleLine = isSingleLine
        tv.placeholderText = placeholder
        tv.placeholderColor = placeholderColor
        tv.onSubmit = onSubmit
        tv.onEscape = onEscape
        tv.onActivated = onActivated
        tv.onInterceptPaste = onInterceptPaste
        scroll.syncDocumentGeometry()

        if tv.textColor != textColor {
            tv.textColor = textColor
            tv.insertionPointColor = textColor
            var attrs = tv.typingAttributes
            attrs[.foregroundColor] = textColor
            tv.typingAttributes = attrs
            if let storage = tv.textStorage, storage.length > 0 {
                storage.addAttribute(.foregroundColor, value: textColor, range: NSRange(location: 0, length: storage.length))
            }
        }

        if tv.string != text && !tv.hasMarkedText() {
            context.coordinator.isProgrammaticSync = true
            tv.string = text
            let endPos = (text as NSString).length
            tv.setSelectedRange(NSRange(location: endPos, length: 0))
            tv.needsDisplay = true
            context.coordinator.isProgrammaticSync = false
            context.coordinator.recalculateHeight()
        }

        if focusTick != context.coordinator.lastFocusTick {
            context.coordinator.lastFocusTick = focusTick
            DispatchQueue.main.async {
                guard let win = tv.window else { return }
                if !win.isKeyWindow {
                    win.orderFrontRegardless()
                    win.makeKey()
                }
                win.makeFirstResponder(tv)
                let endPos = (tv.string as NSString).length
                tv.setSelectedRange(NSRange(location: endPos, length: 0))
                tv.needsDisplay = true
            }
        }
        if blurTick != context.coordinator.lastBlurTick {
            context.coordinator.lastBlurTick = blurTick
            DispatchQueue.main.async {
                if tv.window?.firstResponder === tv {
                    tv.window?.makeFirstResponder(nil)
                }
            }
        }
    }

    final class Coordinator: NSObject, NSTextViewDelegate {
        var parent: DockAutoGrowingTextView
        weak var textView: LoomaComposerNSTextView?
        weak var scrollView: NSScrollView?
        var lastFocusTick: Int = 0
        var lastBlurTick: Int = 0
        var isProgrammaticSync: Bool = false

        init(parent: DockAutoGrowingTextView) {
            self.parent = parent
        }

        func textDidBeginEditing(_ notification: Notification) {
            DispatchQueue.main.async { [weak self] in
                self?.parent.isFocused = true
            }
        }

        func textDidEndEditing(_ notification: Notification) {
            DispatchQueue.main.async { [weak self] in
                self?.parent.isFocused = false
            }
        }

        func textDidChange(_ notification: Notification) {
            guard !isProgrammaticSync, let tv = textView else { return }
            let newVal = tv.string
            if parent.text != newVal {
                parent.text = newVal
            }
            tv.needsDisplay = true
            recalculateHeight()
        }

        func recalculateHeight() {
            guard !parent.isSingleLine else { return }
            guard let tv = textView,
                  let lm = tv.layoutManager,
                  let tc = tv.textContainer else { return }
            lm.ensureLayout(for: tc)
            let used = lm.usedRect(for: tc).height
            let inset = tv.textContainerInset.height * 2
            let target = min(parent.maxHeight, max(parent.minHeight, ceil(used + inset + 2)))
            scrollView?.hasVerticalScroller = (used + inset > parent.maxHeight + 2)
            if abs(parent.measuredHeight - target) > 0.5 {
                DispatchQueue.main.async { [weak self] in
                    guard let self else { return }
                    withAnimation(.spring(response: 0.22, dampingFraction: 0.86)) {
                        self.parent.measuredHeight = target
                    }
                }
            }
        }
    }
}

/// Interactive hover-pill button style for Style 1 composer bottom toolbar tools.
struct ComposerToolbarHoverButtonStyle: ButtonStyle {
    var isDarkGlass: Bool
    var isActive: Bool = false
    var accent: Color = DS.aiIris
    var horizontalPadding: CGFloat = 7.5

    @State private var isHovered: Bool = false

    func makeBody(configuration: Configuration) -> some View {
        let bg: Color
        if isActive {
            bg = accent.opacity(isDarkGlass ? 0.22 : 0.13)
        } else if isHovered {
            bg = isDarkGlass ? Color.white.opacity(0.10) : Color.black.opacity(0.06)
        } else {
            bg = Color.clear
        }

        let fg: Color
        if isActive {
            fg = accent
        } else if isHovered {
            fg = isDarkGlass ? Color(hex: 0xF8FAFC) : DS.inkPrimary
        } else {
            fg = isDarkGlass ? Color(hex: 0x94A3B8) : DS.inkSecondary
        }

        return configuration.label
            .foregroundStyle(fg)
            .padding(.horizontal, horizontalPadding)
            .frame(height: 27)
            .background(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(bg)
            )
            .scaleEffect(configuration.isPressed ? 0.93 : 1.0)
            .animation(.spring(response: 0.18, dampingFraction: 0.78), value: configuration.isPressed)
            .animation(.easeOut(duration: 0.14), value: isHovered)
            .animation(.easeOut(duration: 0.16), value: isActive)
            .contentShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
            .onHover { isHovered = $0 }
            .pointingHand()
    }
}
