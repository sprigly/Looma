import SwiftUI
import AppKit
import UniformTypeIdentifiers

// MARK: - Reusable 3-Bar Thinking Effort Signal Meter

struct EffortSignalBars: View {
    let effort: ThinkingEffort
    var activeColor: Color = DS.aiIris
    var inactiveColor: Color = DS.inkTertiary.opacity(0.28)
    var barWidth: CGFloat = 2.4

    var body: some View {
        HStack(alignment: .bottom, spacing: 1.8) {
            ForEach(1...3, id: \.self) { idx in
                let lit: Bool = idx <= effort.level
                let barHeight: CGFloat = 4.0 + CGFloat(idx) * 2.5
                Capsule(style: .continuous)
                    .fill(lit ? activeColor : inactiveColor)
                    .frame(width: barWidth, height: barHeight)
            }
        }
        .frame(height: 12, alignment: .bottom)
    }
}

/// Isolated cursor glint tracker so mouse motion updates ONLY the radial glint leaf
/// without re-evaluating `GlobalBottomAIDockView`, `AIDockChatCavity`, or `AIMarkdownView`.
@MainActor
private final class DockHoverTracker: ObservableObject {
    @Published var point: CGPoint? = nil
}

private struct DockCursorGlintLayer: View {
    @ObservedObject var tracker: DockHoverTracker
    let enabled: Bool
    let theme: DockAuroraTheme
    let isDarkGlass: Bool

    var body: some View {
        GeometryReader { geo in
            if enabled, let pt = tracker.point, geo.size.width > 1, geo.size.height > 1 {
                RadialGradient(
                    colors: [
                        theme.primaryAccent.opacity(isDarkGlass ? 0.24 : 0.15),
                        theme.colors[min(2, theme.colors.count - 1)].opacity(isDarkGlass ? 0.08 : 0.05),
                        Color.clear
                    ],
                    center: UnitPoint(x: pt.x / geo.size.width, y: pt.y / geo.size.height),
                    startRadius: 0,
                    endRadius: 155
                )
            }
        }
        .allowsHitTesting(false)
    }
}

// MARK: - V2.2 True Liquid Frosted-Glass & 120Hz Morphing Global AI Dock

struct GlobalBottomAIDockView: View {
    @EnvironmentObject var store: AppStore
    @EnvironmentObject var ai: AIEngine
    @Environment(\.colorScheme) private var systemColorScheme

    var onClose: () -> Void
    var isPresentedOverride: Bool? = nil

    @State private var isComposerFocused: Bool = false
    @State private var composerHeight: CGFloat = 42
    @State private var isFileDropTargeted: Bool = false
    @State private var isBarHovered: Bool = false
    @State private var measuredCavityHeights: [AIDockCavity: CGFloat] = [:]
    @State private var measuredRestingHeight: CGFloat = 50
    @StateObject private var hoverTracker = DockHoverTracker()

    private var settings: AppSettings { store.settings }

    private var isPresented: Bool {
        isPresentedOverride ?? ai.isDockPresented
    }

    private var isDarkGlass: Bool {
        if settings.dockGlassMaterial == .crystalDark { return true }
        if settings.appearance == .dark { return true }
        if settings.appearance == .light { return false }
        return systemColorScheme == .dark
    }

    private var effectiveColorScheme: ColorScheme? {
        if settings.dockGlassMaterial == .crystalDark { return .dark }
        return settings.appearance.colorScheme
    }

    private var activeMsgs: [AIMessage] {
        ai.activeMessages(in: store)
    }

    private var activeSession: SavedAISession? {
        ai.activeSession(in: store)
    }

    private var isThinking: Bool {
        ai.isCurrentlyStreaming(in: store)
    }

    private var shouldAnimateAurora: Bool {
        switch settings.dockGlowBehavior {
        case .alwaysOn:
            return isPresented
        case .focusAndStream:
            return isPresented && (isThinking || isComposerFocused || isBarHovered)
        case .streamOnly:
            return isPresented && isThinking
        case .off:
            return false
        }
    }

    private var hasInputText: Bool {
        !ai.inputText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private var hasSendableContent: Bool {
        hasInputText
            || !ai.mountedImages.isEmpty
            || !ai.mountedFiles.isEmpty
            || !(ai.mountedSelectionText ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private func compactSessionLabel(_ raw: String, maxUnits: Double) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "会话" }
        var units: Double = 0
        var out = ""
        for ch in trimmed {
            let w: Double = (ch.unicodeScalars.first?.value ?? 0) > 0x2E7F ? 1.8 : 1.0
            if units + w > maxUnits {
                return out + "…"
            }
            out.append(ch)
            units += w
        }
        return out
    }

    private var shortModelLabel: String {
        let raw = settings.aiModelName.trimmingCharacters(in: .whitespaces)
        if raw.isEmpty { return "未选模型" }
        let lastSeg = raw.split(separator: "/").last.map(String.init) ?? raw
        if lastSeg.count > 19 {
            return String(lastSeg.prefix(18)) + "…"
        }
        return lastSeg
    }

    private var glassMaterial: NSVisualEffectView.Material {
        switch settings.dockGlassMaterial {
        case .liquidGlass: return .hudWindow
        case .ultraFrosted: return .underWindowBackground
        case .crystalDark: return .hudWindow
        case .solidMinimal: return .popover
        }
    }

    private var glassTintColor: Color {
        if isDarkGlass {
            return Color(hex: 0x13151F).opacity(max(0.56, settings.dockGlassTintOpacity))
        } else {
            return Color.white.opacity(settings.dockGlassTintOpacity)
        }
    }

    private var dockPrimaryInk: Color {
        isDarkGlass ? Color(hex: 0xF8FAFC) : Color(hex: 0x1C1917)
    }

    private var dockSecondaryInk: Color {
        isDarkGlass ? Color(hex: 0xCBD5E1) : Color(hex: 0x57534E)
    }

    private var dockTertiaryInk: Color {
        isDarkGlass ? Color(hex: 0x94A3B8) : Color(hex: 0x8C857D)
    }

    private var morphSpring: Animation {
        settings.dockAnimationStyle.morphSpring
    }

    private var microSpring: Animation {
        settings.dockAnimationStyle.microSpring
    }

    private var contextSyncKey: String {
        "\(ai.activeSessionId?.uuidString ?? "temp")|\(ai.mountedProjectIds.count)|\(ai.mountedDocumentIds.count)|\(ai.mountedFiles.count)|\(ai.mountedImages.count)|\(ai.mountedSelectionText?.count ?? 0)|\(settings.contextBudgetTokens)|\(settings.autoCompactThresholdPercent)|\(settings.aiFullAccessEnabled)"
    }

    var body: some View {
        VStack(spacing: 10) {
            Spacer(minLength: 0)

            // Inline Dock Undo Notice (works even when main app window is hidden)
            if let notice = ai.dockUndoNotice, isPresented {
                dockUndoBanner(notice)
                    .transition(.asymmetric(
                        insertion: .move(edge: .bottom).combined(with: .scale(scale: 0.92)).combined(with: .opacity),
                        removal: .opacity
                    ))
            }

            // NOTE: TimelineView is isolated strictly inside GPU-only Aurora/Orb/Beam leaf views!
            // This keeps ScrollView, VStack, and AIMarkdownView 100% immune to 60fps re-render flicker,
            // blank frames, and scroll cancellation!
            dockVessel
                .scaleEffect(isPresented ? 1.0 : 0.90, anchor: .bottom)
                .offset(y: isPresented ? 0 : 32)
                .opacity(isPresented ? 1.0 : 0.0)
                .animation(morphSpring, value: isPresented)
                .animation(morphSpring, value: ai.cavity)
                .animation(morphSpring, value: ai.isIdleShrunk)
                .animation(microSpring, value: ai.hasMountedChips)
        }
        .padding(.horizontal, 44)
        .padding(.top, 20)
        .padding(.bottom, 28)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
        .preferredColorScheme(effectiveColorScheme)
        .onAppear {
            ai.recalculateContextUsage(store: store)
            if !ai.isIdleShrunk {
                ai.requestInputFocus()
            }
        }
        .onChange(of: contextSyncKey) { _, _ in
            ai.recalculateContextUsage(store: store)
        }
        .onChange(of: ai.inputText) { _, newValue in
            if !newValue.isEmpty { ai.cancelIdleShrink() }
            withAnimation(morphSpring) {
                ai.handleInputTextChanged(newValue)
            }
        }
        .onChange(of: isComposerFocused) { _, focused in
            if focused {
                ai.cancelIdleShrink()
            } else if !isBarHovered && ai.cavity == .none {
                ai.scheduleIdleShrink(store: store)
            }
        }
        .onChange(of: settings.dockIdleShrinkMode) { _, mode in
            if mode == .off {
                ai.wakeFromIdleShrink(store: store, focusInput: false)
            }
        }
        .onKeyPress(.escape) {
            withAnimation(morphSpring) {
                ai.handleEscape(store: store)
            }
            if ai.panelMode == .collapsed {
                onClose()
            }
            return .handled
        }
        .background {
            Group {
                Button("") {
                    withAnimation(morphSpring) { ai.setCavity(.vault) }
                }
                .keyboardShortcut("j", modifiers: .command)
                Button("") {
                    withAnimation(morphSpring) { ai.setCavity(.model) }
                }
                .keyboardShortcut("m", modifiers: .command)
            }
            .opacity(0)
            .frame(width: 0, height: 0)
        }
    }

    // MARK: - Inline Undo Banner (Frosted Glass Pill)

    private func dockUndoBanner(_ notice: DockUndoNotice) -> some View {
        HStack(spacing: 10) {
            Image(systemName: notice.canUndo ? "arrow.uturn.backward.circle.fill" : "checkmark.circle.fill")
                .font(.system(size: 12.5))
                .foregroundStyle(notice.canUndo ? DS.warmAmber : DS.sage)

            Text(notice.message)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(DS.inkPrimary)
                .lineLimit(1)

            if notice.canUndo {
                Button("撤销") {
                    withAnimation(morphSpring) {
                        ai.performDockUndo(store: store)
                    }
                }
                .buttonStyle(PillActionButtonStyle(foreground: .white, background: DS.warmAmber, border: .clear))
            }

            Button {
                ai.dismissDockNotice()
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 9.5, weight: .bold))
                    .foregroundStyle(DS.inkTertiary)
            }
            .buttonStyle(.plain)
            .pointingHand()
        }
        .padding(.horizontal, 13)
        .padding(.vertical, 7.5)
        .background(
            ZStack {
                NativeGlassView(material: glassMaterial, blendingMode: .behindWindow, state: .active)
                Capsule(style: .continuous).fill(glassTintColor)
            }
            .clipShape(Capsule(style: .continuous))
            .shadow(color: Color.black.opacity(0.20), radius: 14, y: 5)
        )
        .overlay(Capsule().strokeBorder(Color.white.opacity(isDarkGlass ? 0.18 : 0.72), lineWidth: 1))
    }

    // MARK: - One-Piece Frame-Locked Morphing Liquid-Glass Vessel + Isolated GPU Aurora Effects

    private func estimatedExpandedHeight(for cavity: AIDockCavity) -> CGFloat {
        switch cavity {
        case .slash: return 406
        case .model: return 468
        case .mention: return 476
        case .vault: return 468
        case .context: return 472
        case .chat: return ai.isRenamingSave ? 516 : 502
        case .none: return 50
        }
    }

    private var dockVessel: some View {
        let isShrunk = ai.isIdleShrunk && ai.cavity == .none && settings.dockIdleShrinkMode != .off
        let isExpanded = !isShrunk && ai.cavity != .none
        let baseRadius = CGFloat(settings.dockCornerRadius)
        let radius: CGFloat = isShrunk
            ? 19
            : (isExpanded ? max(16, baseRadius - 6) : (ai.hasMountedChips ? max(18, baseRadius - 5) : baseRadius))
        let shrunkWidth: CGFloat = (isThinking || !activeMsgs.isEmpty || !store.settings.tempAIDrafts.isEmpty) ? 148 : 122
        let cardWidth: CGFloat = isShrunk
            ? shrunkWidth
            : (isExpanded ? settings.dockSizePreset.expandedWidth : settings.dockSizePreset.restingWidth)
        let targetVesselHeight: CGFloat = isShrunk
            ? 38
            : (isExpanded
               ? (measuredCavityHeights[ai.cavity] ?? estimatedExpandedHeight(for: ai.cavity))
               : max(50, measuredRestingHeight))
        let theme = settings.dockAuroraTheme

        let haloBaseOpacity: Double = isShrunk
            ? 0.26
            : (isThinking ? 0.68 : (isComposerFocused || isBarHovered ? 0.40 : 0.20))
        let effectiveHaloOpacity = settings.dockAmbientHalo && settings.dockGlowBehavior != .off
            ? haloBaseOpacity * settings.dockHaloIntensity
            : 0.0

        return VStack(spacing: 0) {
            if isShrunk {
                standbyShrunkPill
                    .transition(.opacity)
            } else if isExpanded {
                // Subtle tactile top drag grabber pill for expanded dock cavities
                ZStack {
                    Color.clear.frame(height: 14)
                    Capsule(style: .continuous)
                        .fill(Color.white.opacity(isDarkGlass ? 0.24 : 0.65))
                        .frame(width: 34, height: 3.5)
                        .overlay(
                            Capsule(style: .continuous)
                                .fill(Color.black.opacity(isDarkGlass ? 0.0 : 0.14))
                        )
                    DockPanelDragHandle(onDoubleClick: {
                        GlobalOverlayController.shared.resetDockPositionToCenter()
                    })
                }
                .frame(height: 14)
                .help("按住拖动浮窗位置 · 双击归位底部居中")

                upperCavityView
                    .transition(.opacity)
                Rectangle()
                    .fill(Color.white.opacity(isDarkGlass ? 0.11 : 0.48))
                    .frame(height: 0.75)

                // Style 1: Sculpted Liquid-Glass Well Multiline Composer (full-width input + rich bottom toolbar)
                expandedStyle1Composer
                    .transition(.opacity)
            } else {
                if ai.hasMountedChips {
                    mountedChipsStrip
                        .transition(.opacity)
                    Rectangle()
                        .fill(Color.white.opacity(isDarkGlass ? 0.09 : 0.35))
                        .frame(height: 0.75)
                }

                restingInputBar
                    .transition(.opacity)
            }
        }
        .frame(width: cardWidth)
        .fixedSize(horizontal: false, vertical: true)
        .background(
            GeometryReader { geo in
                Color.clear.preference(key: DockVesselMeasuredHeightKey.self, value: geo.size.height)
            }
        )
        .onPreferenceChange(DockVesselMeasuredHeightKey.self) { measuredH in
            guard measuredH > 20 else { return }
            if isExpanded {
                let prev = measuredCavityHeights[ai.cavity] ?? 0
                if abs(prev - measuredH) > 0.5 {
                    measuredCavityHeights[ai.cavity] = measuredH
                }
            } else if !isShrunk {
                if abs(measuredRestingHeight - measuredH) > 0.5 {
                    measuredRestingHeight = measuredH
                }
            }
        }
        // Frame-locked Animatable vessel shell: drives AppKit NSVisualEffectView, glass tint,
        // specular bevel, outer rainbow border, and ambient halo with the EXACT SAME (w, h, r) every vsync frame!
        .modifier(
            SynchronizedGlassVesselModifier(
                width: cardWidth,
                height: targetVesselHeight,
                radius: radius,
                glassMaterial: glassMaterial,
                glassTintColor: glassTintColor,
                specularBevel: settings.dockSpecularBevel,
                isDarkGlass: isDarkGlass,
                hoverTracker: hoverTracker,
                cursorGlint: settings.dockCursorGlint,
                theme: theme,
                isThinking: isThinking,
                isExpanded: isExpanded,
                shouldAnimateAurora: shouldAnimateAurora,
                isBarHovered: isBarHovered,
                glowOff: settings.dockGlowBehavior == .off,
                effectiveHaloOpacity: effectiveHaloOpacity
            )
        )
        .animation(microSpring, value: measuredCavityHeights[ai.cavity] ?? 0)
        .animation(microSpring, value: measuredRestingHeight)
        .onContinuousHover(coordinateSpace: .local) { phase in
            switch phase {
            case .active(let loc):
                if !isBarHovered {
                    isBarHovered = true
                    ai.cancelIdleShrink()
                    if ai.isIdleShrunk && settings.dockIdleShrinkMode == .hover {
                        ai.wakeFromIdleShrink(store: store, focusInput: false)
                    }
                }
                if settings.dockCursorGlint { hoverTracker.point = loc }
            case .ended:
                isBarHovered = false
                hoverTracker.point = nil
                if !isComposerFocused && ai.cavity == .none && !ai.isIdleShrunk {
                    ai.scheduleIdleShrink(store: store)
                }
            }
        }
        .onDrop(of: [.fileURL, .image], isTargeted: $isFileDropTargeted) { providers in
            handleImageDrop(providers)
        }
        .overlay {
            if isFileDropTargeted && !isShrunk {
                RoundedRectangle(cornerRadius: radius, style: .continuous)
                    .strokeBorder(theme.primaryAccent.opacity(0.92), style: StrokeStyle(lineWidth: 2, dash: [6, 4]))
                    .background(
                        RoundedRectangle(cornerRadius: radius, style: .continuous)
                            .fill(theme.primaryAccent.opacity(isDarkGlass ? 0.16 : 0.09))
                    )
                    .overlay(
                        HStack(spacing: 6) {
                            Image(systemName: "tray.and.arrow.down.fill")
                                .font(.system(size: 13, weight: .bold))
                            Text("松开添加到 AI 专属附件区（支持 PDF / 文档 / 代码 / 图片）")
                                .font(.system(size: 12, weight: .semibold))
                        }
                        .foregroundStyle(theme.primaryAccent)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 7)
                        .background(Capsule().fill(isDarkGlass ? Color(hex: 0x161926).opacity(0.92) : Color.white.opacity(0.94)))
                        .shadow(color: Color.black.opacity(0.14), radius: 10, y: 4)
                    )
                    .allowsHitTesting(false)
                    .transition(.opacity.combined(with: .scale(scale: 0.97)))
            }
        }
        .animation(.spring(response: 0.24, dampingFraction: 0.84), value: isFileDropTargeted)
    }

    private func handleImageDrop(_ providers: [NSItemProvider]) -> Bool {
        var accepted = false
        for provider in providers {
            if provider.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) {
                accepted = true
                provider.loadItem(forTypeIdentifier: UTType.fileURL.identifier, options: nil) { item, _ in
                    let resolvedURL: URL?
                    if let data = item as? Data {
                        resolvedURL = URL(dataRepresentation: data, relativeTo: nil)
                    } else if let url = item as? URL {
                        resolvedURL = url
                    } else {
                        resolvedURL = nil
                    }
                    guard let url = resolvedURL else { return }
                    Task { @MainActor in
                        withAnimation(microSpring) {
                            _ = ai.attachFileFromURL(url, store: store)
                        }
                    }
                }
            } else if provider.hasItemConformingToTypeIdentifier(UTType.image.identifier) {
                accepted = true
                provider.loadDataRepresentation(forTypeIdentifier: UTType.image.identifier) { data, _ in
                    guard let data, let img = NSImage(data: data),
                          let tiff = img.tiffRepresentation,
                          let rep = NSBitmapImageRep(data: tiff),
                          let png = rep.representation(using: .png, properties: [:]) else { return }
                    Task { @MainActor in
                        withAnimation(microSpring) {
                            ai.attachScreenshotAndOpen(pngData: png, label: "拖入图片", store: store)
                        }
                    }
                }
            }
        }
        return accepted
    }

    // MARK: - Dynamic-Island Standby Compact Capsule

    private var standbyShrunkPill: some View {
        let theme = settings.dockAuroraTheme
        let hasBadgeDot = !activeMsgs.isEmpty || !store.settings.tempAIDrafts.isEmpty

        return HStack(spacing: 7) {
            // Draggable mini orb even while shrunk!
            LuminousSparkOrb(
                theme: theme,
                isThinking: isThinking,
                shouldAnimate: shouldAnimateAurora
            )
            .scaleEffect(0.76)
            .frame(width: 22, height: 22)
            .overlay(
                DockPanelDragHandle(onDoubleClick: {
                    GlobalOverlayController.shared.resetDockPositionToCenter()
                })
            )

            Button {
                ai.wakeFromIdleShrink(store: store, focusInput: true)
            } label: {
                HStack(spacing: 5) {
                    Text(isThinking ? "AI 生成中…" : (!activeMsgs.isEmpty ? "继续对话" : "拾光 AI"))
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(dockPrimaryInk)
                        .lineLimit(1)

                    if isThinking || hasBadgeDot {
                        Circle()
                            .fill((isThinking || !activeMsgs.isEmpty) ? theme.primaryAccent : DS.warmAmber)
                            .frame(width: 5.5, height: 5.5)
                    }

                    Image(systemName: settings.dockIdleShrinkMode == .click ? "hand.tap.fill" : "chevron.up")
                        .font(.system(size: 9, weight: .bold))
                        .foregroundStyle(dockTertiaryInk)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .pointingHand()
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .help(settings.dockIdleShrinkMode == .hover
              ? "鼠标触碰或点击即可展开 拾光 AI 浮窗（按住光球可拖动）"
              : "点击展开 拾光 AI 浮窗（按住光球可拖动）")
    }

    // MARK: - Mounted @ Chips, Uploaded Files, Visual Screenshots & Cross-App Selection Strip

    private var mountedChipsStrip: some View {
        mountedChipsContent(isEmbeddedInWell: false)
    }

    private func mountedChipsContent(isEmbeddedInWell: Bool) -> some View {
        let showQuickPresets = !hasInputText && (!ai.mountedImages.isEmpty || !(ai.mountedSelectionText ?? "").isEmpty)
        let hPad: CGFloat = isEmbeddedInWell ? 0 : 14
        let vPad: CGFloat = isEmbeddedInWell ? 0 : 7

        return VStack(alignment: .leading, spacing: 0) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    // 0. Mounted Uploaded File Cards (PDF / Markdown / TXT / CSV / Code — archived in ai_sessions/attachments/)
                    ForEach(ai.mountedFiles) { file in
                        mountedFileCard(file)
                    }

                    // 1. Mounted Screenshot / Pasted Image Chips (with clickable Vision ↔ Offline OCR toggle!)
                    ForEach(ai.mountedImages) { item in
                        let imgStrategy = settings.aiImageDefaultStrategy
                        let usesVision = item.resolvedUsesVision(for: settings.aiModelName, strategy: imgStrategy)
                        let modeTint = usesVision ? DS.aiIris : DS.warmAmber
                        HStack(spacing: 5) {
                            if let nsImg = NSImage(data: item.pngData) {
                                Image(nsImage: nsImg)
                                    .resizable()
                                    .scaledToFill()
                                    .frame(width: 20, height: 20)
                                    .clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous))
                                    .overlay(RoundedRectangle(cornerRadius: 4, style: .continuous).strokeBorder(.white.opacity(0.3), lineWidth: 0.6))
                            }
                            Text(item.label)
                                .font(.system(size: 10.5, weight: .semibold))
                                .foregroundStyle(dockPrimaryInk)
                                .lineLimit(1)

                            Button {
                                withAnimation(microSpring) {
                                    ai.cycleImageSendMode(item.id, modelName: settings.aiModelName, strategy: imgStrategy)
                                }
                            } label: {
                                Text(item.modeBadgeLabel(for: settings.aiModelName, strategy: imgStrategy))
                                    .font(.system(size: 9.5, weight: .bold))
                                    .foregroundStyle(modeTint)
                                    .padding(.horizontal, 5.5)
                                    .padding(.vertical, 2)
                                    .background(Capsule().fill(modeTint.opacity(isDarkGlass ? 0.24 : 0.14)))
                            }
                            .buttonStyle(.plain)
                            .pointingHand()
                            .help("点击切换：视觉原图（多模态）↔ 离线 OCR 纯文字（兼容所有模型且零额外费用）")

                            Button {
                                withAnimation(microSpring) {
                                    ai.removeMountedImage(item.id)
                                }
                            } label: {
                                Image(systemName: "xmark")
                                    .font(.system(size: 8.5, weight: .bold))
                                    .foregroundStyle(dockTertiaryInk)
                            }
                            .buttonStyle(.plain)
                            .pointingHand()
                        }
                        .padding(.leading, 4)
                        .padding(.trailing, 7)
                        .padding(.vertical, 3.5)
                        .background(Capsule().fill(modeTint.opacity(isDarkGlass ? 0.16 : 0.10)))
                        .overlay(Capsule().strokeBorder(modeTint.opacity(0.32), lineWidth: 1))
                        .transition(.scale(scale: 0.80).combined(with: .opacity))
                    }

                    // 2. Mounted Cross-App Selected Text Chip
                    if let sel = ai.mountedSelectionText, !sel.isEmpty {
                        let cleanOneLine = sel.replacingOccurrences(of: "\n", with: " ")
                        let snippet = cleanOneLine.count > 22 ? String(cleanOneLine.prefix(21)) + "…" : cleanOneLine
                        HStack(spacing: 5) {
                            Image(systemName: "text.quote")
                                .font(.system(size: 9.5, weight: .bold))
                                .foregroundStyle(DS.warmAmber)
                            Text("划词：\(snippet)")
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundStyle(DS.warmAmber)
                                .lineLimit(1)
                            Button {
                                withAnimation(microSpring) {
                                    ai.clearMountedSelection()
                                }
                            } label: {
                                Image(systemName: "xmark")
                                    .font(.system(size: 8.5, weight: .bold))
                                    .foregroundStyle(DS.warmAmber.opacity(0.8))
                            }
                            .buttonStyle(.plain)
                            .pointingHand()
                        }
                        .padding(.horizontal, 8.5)
                        .padding(.vertical, 4)
                        .background(Capsule().fill(DS.warmAmber.opacity(isDarkGlass ? 0.22 : 0.13)))
                        .overlay(Capsule().strokeBorder(DS.warmAmber.opacity(0.35), lineWidth: 1))
                        .transition(.scale(scale: 0.80).combined(with: .opacity))
                    }

                    // 3. Mounted @Extension Locked Chips
                    ForEach(ai.mountedExtensionIds, id: \.self) { eid in
                        if let ext = ExtensionManager.shared.allExtensions.first(where: { $0.id == eid }) {
                            HStack(spacing: 5) {
                                Image(systemName: "puzzlepiece.extension.fill")
                                    .font(.system(size: 9.5))
                                    .foregroundStyle(DS.sage)
                                Text("@\(ext.manifest.name)")
                                    .font(.system(size: 11, weight: .semibold))
                                    .foregroundStyle(DS.sage)
                                    .lineLimit(1)
                                Button {
                                    withAnimation(microSpring) {
                                        ai.toggleMountExtension(eid)
                                    }
                                } label: {
                                    Image(systemName: "xmark")
                                        .font(.system(size: 8.5, weight: .bold))
                                        .foregroundStyle(DS.sage.opacity(0.75))
                                }
                                .buttonStyle(.plain)
                                .pointingHand()
                            }
                            .padding(.horizontal, 8.5)
                            .padding(.vertical, 4)
                            .background(Capsule().fill(DS.sage.opacity(isDarkGlass ? 0.22 : 0.13)))
                            .overlay(Capsule().strokeBorder(DS.sage.opacity(0.34), lineWidth: 1))
                            .transition(.scale(scale: 0.80).combined(with: .opacity))
                        }
                    }

                    // 4. Mounted @MCP Server Locked Chips
                    ForEach(ai.mountedMCPServerIds, id: \.self) { sid in
                        if let srv = store.settings.mcpServers.first(where: { $0.id == sid }) {
                            HStack(spacing: 5) {
                                Image(systemName: "network")
                                    .font(.system(size: 9.5))
                                    .foregroundStyle(DS.aiIris)
                                Text("@MCP:\(srv.name)")
                                    .font(.system(size: 11, weight: .semibold))
                                    .foregroundStyle(DS.aiIris)
                                    .lineLimit(1)
                                Button {
                                    withAnimation(microSpring) {
                                        ai.toggleMountMCPServer(sid)
                                    }
                                } label: {
                                    Image(systemName: "xmark")
                                        .font(.system(size: 8.5, weight: .bold))
                                        .foregroundStyle(DS.aiIris.opacity(0.75))
                                }
                                .buttonStyle(.plain)
                                .pointingHand()
                            }
                            .padding(.horizontal, 8.5)
                            .padding(.vertical, 4)
                            .background(Capsule().fill(DS.aiIris.opacity(isDarkGlass ? 0.22 : 0.13)))
                            .overlay(Capsule().strokeBorder(DS.aiIris.opacity(0.34), lineWidth: 1))
                            .transition(.scale(scale: 0.80).combined(with: .opacity))
                        }
                    }

                    // 5. Mounted @Project Chips
                    ForEach(ai.mountedProjectIds, id: \.self) { pid in
                        if let proj = store.project(for: pid) {
                            HStack(spacing: 5) {
                                Circle().fill(proj.color.color).frame(width: 6, height: 6)
                                Text("@\(proj.name)")
                                    .font(.system(size: 11, weight: .semibold))
                                    .foregroundStyle(proj.color.color)
                                    .lineLimit(1)
                                Button {
                                    withAnimation(microSpring) {
                                        ai.toggleMountProject(pid)
                                    }
                                } label: {
                                    Image(systemName: "xmark")
                                        .font(.system(size: 8.5, weight: .bold))
                                        .foregroundStyle(proj.color.color.opacity(0.75))
                                }
                                .buttonStyle(.plain)
                                .pointingHand()
                            }
                            .padding(.horizontal, 8.5)
                            .padding(.vertical, 4)
                            .background(Capsule().fill(proj.color.color.opacity(isDarkGlass ? 0.22 : 0.13)))
                            .overlay(Capsule().strokeBorder(proj.color.color.opacity(0.35), lineWidth: 1))
                            .transition(.scale(scale: 0.80).combined(with: .opacity))
                        }
                    }

                    // 6. Mounted @Document Chips
                    ForEach(ai.mountedDocumentIds, id: \.self) { did in
                        if let doc = store.document(for: did) {
                            HStack(spacing: 5) {
                                Image(systemName: "doc.text.fill")
                                    .font(.system(size: 9.5))
                                    .foregroundStyle(DS.accent)
                                Text("@\(doc.title)")
                                    .font(.system(size: 11, weight: .semibold))
                                    .foregroundStyle(DS.accent)
                                    .lineLimit(1)
                                Button {
                                    withAnimation(microSpring) {
                                        ai.toggleMountDocument(did)
                                    }
                                } label: {
                                    Image(systemName: "xmark")
                                        .font(.system(size: 8.5, weight: .bold))
                                        .foregroundStyle(DS.accent.opacity(0.75))
                                }
                                .buttonStyle(.plain)
                                .pointingHand()
                            }
                            .padding(.horizontal, 8.5)
                            .padding(.vertical, 4)
                            .background(Capsule().fill(DS.accent.opacity(isDarkGlass ? 0.22 : 0.12)))
                            .overlay(Capsule().strokeBorder(DS.accent.opacity(0.32), lineWidth: 1))
                            .transition(.scale(scale: 0.80).combined(with: .opacity))
                        }
                    }
                }
                .padding(.horizontal, hPad)
                .padding(.vertical, vPad)
            }

            // 1-click contextual quick-ask actions for mounted screenshots or selected text
            if showQuickPresets {
                mountedQuickPresetsRow(hPad: hPad, isEmbeddedInWell: isEmbeddedInWell)
            }
        }
        .background(isEmbeddedInWell ? Color.clear : Color.white.opacity(isDarkGlass ? 0.04 : 0.16))
        .animation(microSpring, value: ai.mountedFiles.count)
        .animation(microSpring, value: ai.mountedImages.count)
    }

    private func mountedFileCard(_ file: MountedFileAttachment) -> some View {
        let badgeColor: Color = file.isPDF ? DS.warmAmber : (file.isCode ? DS.aiIris : DS.accent)
        return HStack(spacing: 7) {
            Text(file.badgeTag)
                .font(.system(size: 8.5, weight: .heavy, design: .monospaced))
                .foregroundStyle(badgeColor)
                .frame(width: 26, height: 22)
                .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(badgeColor.opacity(isDarkGlass ? 0.24 : 0.14)))

            VStack(alignment: .leading, spacing: 1) {
                Text(file.fileName)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(dockPrimaryInk)
                    .lineLimit(1)
                Text(file.summaryBadge)
                    .font(.system(size: 9.5))
                    .foregroundStyle(dockTertiaryInk)
                    .lineLimit(1)
            }
            .frame(maxWidth: 145, alignment: .leading)

            Button {
                withAnimation(microSpring) {
                    ai.removeMountedFile(file.id, store: store)
                }
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 8.5, weight: .bold))
                    .foregroundStyle(dockTertiaryInk)
                    .frame(width: 16, height: 16)
            }
            .buttonStyle(.plain)
            .pointingHand()
            .help("移除此文件（未发送前会同步清理归档副本）")
        }
        .padding(.leading, 5)
        .padding(.trailing, 6)
        .padding(.vertical, 4)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(isDarkGlass ? Color.white.opacity(0.08) : Color.black.opacity(0.045))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(isDarkGlass ? Color.white.opacity(0.13) : Color.black.opacity(0.08), lineWidth: 0.9)
        )
        .transition(.asymmetric(
            insertion: .scale(scale: 0.84).combined(with: .opacity),
            removal: .scale(scale: 0.84).combined(with: .opacity)
        ))
        .help("已归档至专属目录：\(file.relativePath)")
    }

    private func mountedQuickPresetsRow(hPad: CGFloat, isEmbeddedInWell: Bool) -> some View {
        let presets: [(label: String, prompt: String)] = !ai.mountedImages.isEmpty
            ? [
                ("解释报错与修复", "请分析这张图中的核心内容或报错原因，并给出具体排查与修复步骤。"),
                ("提取待办成任务", "请从图中提取所有关键待办事项，整理为清晰的任务清单，并询问我要写入哪个项目看板。"),
                ("整理为 Markdown", "请将图中的关键信息整理成一篇结构清晰的 Markdown 笔记。"),
                ("翻译图中文案", "请将图中的外文内容准确翻译为自然流畅的中文。")
            ]
            : [
                ("中英互译", "请将这段选中文本准确翻译为自然流畅的中文（若已是中文则翻译为地道英文）。"),
                ("提炼核心要点", "请用 3-5 条精炼的要点总结这段选中文本的核心信息与行动建议。"),
                ("存入想法库", "请将这段选中文本提炼成一条精简想法并直接帮我存入想法库，同时配上 2 个标签。"),
                ("拆成看板任务", "请基于这段选中文本提炼出 2-3 个可执行的下一步任务建议。")
            ]

        return ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                ForEach(presets, id: \.label) { preset in
                    Button {
                        withAnimation(morphSpring) {
                            ai.submitPrompt(preset.prompt, store: store)
                        }
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: "sparkles")
                                .font(.system(size: 9, weight: .bold))
                            Text(preset.label)
                                .font(.system(size: 10.5, weight: .semibold))
                        }
                        .foregroundStyle(dockSecondaryInk)
                        .padding(.horizontal, 8.5)
                        .padding(.vertical, 4)
                        .background(Capsule().fill(isDarkGlass ? Color.white.opacity(0.08) : Color.black.opacity(0.05)))
                        .overlay(Capsule().strokeBorder(Color.white.opacity(isDarkGlass ? 0.12 : 0.45), lineWidth: 0.8))
                    }
                    .buttonStyle(TactileButtonStyle(scale: 0.94))
                    .pointingHand()
                }
            }
            .padding(.horizontal, hPad)
            .padding(.top, isEmbeddedInWell ? 6 : 0)
            .padding(.bottom, isEmbeddedInWell ? 2 : 7)
        }
    }

    // MARK: - Expanded Style 1: Sculpted Liquid-Glass Well Multiline Composer

    private var expandedStyle1Composer: some View {
        let theme = settings.dockAuroraTheme
        let chipBg = isDarkGlass ? Color.white.opacity(0.09) : Color.black.opacity(0.05)
        let wellFill = isDarkGlass
            ? Color.white.opacity(isComposerFocused ? 0.085 : 0.052)
            : Color.white.opacity(isComposerFocused ? 0.90 : 0.72)
        let wellBorder = isComposerFocused
            ? theme.primaryAccent.opacity(isDarkGlass ? 0.54 : 0.45)
            : (isDarkGlass ? Color.white.opacity(0.11) : Color.black.opacity(0.085))
        let focusShadowColor = isComposerFocused
            ? theme.primaryAccent.opacity(isDarkGlass ? 0.24 : 0.13)
            : Color.black.opacity(isDarkGlass ? 0.18 : 0.035)
        let textNSColor: NSColor = isDarkGlass
            ? NSColor(srgbRed: 0.973, green: 0.980, blue: 0.988, alpha: 1.0)
            : NSColor(srgbRed: 0.110, green: 0.098, blue: 0.090, alpha: 1.0)

        return VStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 0) {
                // 1. Inline Attachments, Files, Images & @ Chips Tray
                if ai.hasMountedChips {
                    mountedChipsContent(isEmbeddedInWell: true)
                        .padding(.horizontal, 12)
                        .padding(.top, 9)
                        .padding(.bottom, 5)
                        .transition(.asymmetric(
                            insertion: .move(edge: .top).combined(with: .opacity),
                            removal: .opacity
                        ))
                }

                // 2. Full-Width Auto-Growing Multiline Text Input (Native Dictation & IME-safe placeholder + Enter/Shift+Enter + ⌘V paste)
                let placeholderNSColor: NSColor = isDarkGlass
                    ? NSColor(srgbRed: 0.580, green: 0.639, blue: 0.722, alpha: 0.90)
                    : NSColor(srgbRed: 0.549, green: 0.522, blue: 0.490, alpha: 0.90)

                DockAutoGrowingTextView(
                    text: $ai.inputText,
                    measuredHeight: $composerHeight,
                    isFocused: $isComposerFocused,
                    placeholder: "继续追问、拖入文件/截图，或点击左下角 + 使用工具与上下文…",
                    placeholderColor: placeholderNSColor,
                    textColor: textNSColor,
                    focusTick: ai.inputFocusTick,
                    blurTick: ai.inputBlurTick,
                    minHeight: 40,
                    maxHeight: 112,
                    onSubmit: {
                        withAnimation(morphSpring) {
                            ai.submitPrompt(store: store)
                        }
                    },
                    onEscape: {
                        withAnimation(morphSpring) {
                            ai.handleEscape(store: store)
                        }
                        if ai.panelMode == .collapsed {
                            onClose()
                        }
                    },
                    onActivated: {
                        GlobalOverlayController.shared.focusAIPanel()
                        ai.handleInputBoxActivated(store: store)
                    },
                    onInterceptPaste: {
                        ai.attachImageFromClipboardIfPresent(store: store)
                    }
                )
                .frame(height: composerHeight)
                .padding(.horizontal, 12)
                .padding(.top, ai.hasMountedChips ? 2 : 9)
                .padding(.bottom, 6)

                // 3. Subtle Inner Hairline Divider
                Rectangle()
                    .fill(isDarkGlass ? Color.white.opacity(0.08) : Color.black.opacity(0.055))
                    .frame(height: 0.75)
                    .padding(.horizontal, 10)

                // 4. Enriched Bottom Action Toolbar (Zero horizontal button jitter!)
                HStack(spacing: 5) {
                    // Compact Draggable Spark Orb
                    LuminousSparkOrb(
                        theme: theme,
                        isThinking: isThinking,
                        shouldAnimate: shouldAnimateAurora
                    )
                    .scaleEffect(0.80)
                    .frame(width: 26, height: 26)
                    .overlay(
                        DockPanelDragHandle(onDoubleClick: {
                            GlobalOverlayController.shared.resetDockPositionToCenter()
                        })
                    )
                    .help("按住拖动浮窗位置 · 双击归位底部居中")

                    // Tight-Fit Session Pill (Zero dead whitespace!) OR History Icon
                    if let session = activeSession {
                        Button {
                            withAnimation(morphSpring) { ai.setCavity(.vault) }
                        } label: {
                            HStack(spacing: 5) {
                                Circle()
                                    .fill(session.category.color)
                                    .frame(width: 6, height: 6)
                                Text(compactSessionLabel(session.title, maxUnits: 14))
                                    .font(.system(size: 11, weight: .semibold))
                                    .foregroundStyle(session.category.color)
                                    .lineLimit(1)
                                    .fixedSize(horizontal: true, vertical: false)
                            }
                            .padding(.horizontal, 8)
                            .frame(height: 25)
                            .background(Capsule().fill(session.category.color.opacity(isDarkGlass ? 0.22 : 0.12)))
                            .overlay(Capsule().strokeBorder(session.category.color.opacity(0.32), lineWidth: 0.9))
                        }
                        .buttonStyle(TactileButtonStyle(scale: 0.94))
                        .help("当前会话：\(session.title)（点击切换历史会话 ⌘J）")
                        .transition(.scale(scale: 0.88).combined(with: .opacity))
                    } else {
                        Button {
                            withAnimation(morphSpring) { ai.setCavity(.vault) }
                        } label: {
                            ZStack(alignment: .topTrailing) {
                                Image(systemName: "clock.arrow.circlepath")
                                    .font(.system(size: 12.5, weight: .semibold))
                                    .frame(width: 22, height: 22)

                                if !store.settings.tempAIDrafts.isEmpty {
                                    Circle()
                                        .fill(DS.warmAmber)
                                        .frame(width: 6, height: 6)
                                        .offset(x: 1, y: 1)
                                }
                            }
                        }
                        .buttonStyle(ComposerToolbarHoverButtonStyle(
                            isDarkGlass: isDarkGlass,
                            isActive: ai.cavity == .vault,
                            accent: theme.primaryAccent,
                            horizontalPadding: 3
                        ))
                        .help("历史会话与暂存草稿 (⌘J)")
                    }

                    Rectangle()
                        .fill(isDarkGlass ? Color.white.opacity(0.12) : Color.black.opacity(0.10))
                        .frame(width: 1, height: 13)
                        .padding(.horizontal, 2)

                    // Unified Compact Tools & Capabilities Container Menu (`+`):
                    // Consolidates Files, Images, Screenshots, @ Mentions, / Slash Commands, and Web Search toggle
                    // so the floating toolbar stays airy and uncluttered at every width.
                    let mountedCount = ai.mountedFiles.count
                        + ai.mountedImages.count
                        + ai.mountedProjectIds.count
                        + ai.mountedDocumentIds.count
                        + ai.mountedExtensionIds.count
                        + ai.mountedMCPServerIds.count
                    let hasActiveTools = mountedCount > 0 || ai.cavity == .mention || ai.cavity == .slash

                    Menu {
                        Section("附件与采集") {
                            Button {
                                AIFileAttachmentService.pickFilesForAI { urls in
                                    Task { @MainActor in
                                        withAnimation(microSpring) {
                                            for u in urls {
                                                _ = ai.attachFileFromURL(u, store: store)
                                            }
                                        }
                                    }
                                }
                            } label: {
                                Label("上传文件（PDF / 文档 / 代码）…", systemImage: "paperclip")
                            }

                            Button {
                                AIFileAttachmentService.pickImagesForAI { urls in
                                    Task { @MainActor in
                                        withAnimation(microSpring) {
                                            for u in urls {
                                                _ = ai.attachImageFromFileURL(u, store: store)
                                            }
                                        }
                                    }
                                }
                            } label: {
                                Label("上传本地图片…", systemImage: "photo.on.rectangle")
                            }

                            Button {
                                if !ai.attachImageFromClipboardIfPresent(store: store) {
                                    ai.showDockNotice("剪贴板中当前暂无图片或文件", canUndo: false)
                                }
                            } label: {
                                Label("粘贴剪贴板图片或文件 (⌘V)", systemImage: "doc.on.clipboard")
                            }

                            Menu {
                                Button {
                                    ExtensionManager.shared.triggerScreenCaptureMode(.askAI, in: store)
                                } label: {
                                    Label("框选截图发进聊天框", systemImage: "viewfinder")
                                }
                                Button {
                                    ExtensionManager.shared.triggerScreenCaptureMode(.translateInAI, in: store)
                                } label: {
                                    Label("框选截图直接翻译", systemImage: "translate")
                                }
                                Button {
                                    ExtensionManager.shared.triggerScreenCaptureMode(.ocrToAIInput, in: store)
                                } label: {
                                    Label("框选离线提字填入输入框", systemImage: "text.viewfinder")
                                }
                            } label: {
                                Label("框选屏幕截图", systemImage: "viewfinder")
                            }
                        }

                        Divider()

                        Section("上下文与指令") {
                            Button {
                                withAnimation(morphSpring) {
                                    ai.setCavity(ai.cavity == .mention ? .chat : .mention)
                                }
                            } label: {
                                Label(
                                    mountedCount > 0 ? "挂载项目 / 文档 / MCP (@ · 已挂 \(mountedCount))" : "挂载项目 / 文档 / MCP (@)",
                                    systemImage: "at"
                                )
                            }

                            Button {
                                withAnimation(morphSpring) {
                                    ai.setCavity(ai.cavity == .slash ? .chat : .slash)
                                }
                            } label: {
                                Label("快捷指令 (/compact /followup 等)", systemImage: "command")
                            }
                        }

                        Divider()

                        Section("联网能力") {
                            Button {
                                store.settings.aiWebSearchEnabled.toggle()
                                store.saveToDisk()
                            } label: {
                                Label(
                                    store.settings.aiWebSearchEnabled
                                        ? "✓ 联网搜索：已开启（点击关闭）"
                                        : "联网搜索：已关闭（点击开启）",
                                    systemImage: "globe"
                                )
                            }
                        }
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: "plus")
                                .font(.system(size: 12, weight: .bold))
                            if mountedCount > 0 {
                                Text("\(mountedCount)")
                                    .font(.system(size: 10, weight: .bold, design: .monospaced))
                            } else if store.settings.aiWebSearchEnabled {
                                Image(systemName: "globe")
                                    .font(.system(size: 9.5, weight: .semibold))
                                    .opacity(0.75)
                            }
                        }
                        .foregroundStyle(
                            hasActiveTools
                                ? theme.primaryAccent
                                : (isDarkGlass ? Color(hex: 0xCBD5E1) : DS.inkSecondary)
                        )
                        .padding(.horizontal, mountedCount > 0 || store.settings.aiWebSearchEnabled ? 8 : 7)
                        .frame(height: 27)
                        .background(
                            Capsule()
                                .fill(
                                    hasActiveTools
                                        ? theme.primaryAccent.opacity(isDarkGlass ? 0.22 : 0.13)
                                        : (isDarkGlass ? Color.white.opacity(0.08) : Color.black.opacity(0.05))
                                )
                        )
                        .overlay(
                            Capsule()
                                .strokeBorder(
                                    hasActiveTools
                                        ? theme.primaryAccent.opacity(0.36)
                                        : Color.white.opacity(isDarkGlass ? 0.12 : 0.45),
                                    lineWidth: 0.85
                                )
                                .allowsHitTesting(false)
                        )
                        .contentShape(Capsule())
                    }
                    .menuStyle(.borderlessButton)
                    .menuIndicator(.hidden)
                    .fixedSize()
                    .pointingHand()
                    .accessibilityLabel("工具与附件")
                    .help("工具与附件（文件 / 图片 / 截图 / @ 挂载 / / 指令 · 联网搜索\(store.settings.aiWebSearchEnabled ? "已开启" : "已关闭")）")

                    Spacer(minLength: 4)

                    // Right-1: Live Agent Context Usage Ring Pill (clicks to open Context Inspector & /compact)
                    contextUsageRingPill(theme: theme, chipBg: chipBg)

                    // Right-2: Model + Thinking Effort Pill
                    Button {
                        withAnimation(morphSpring) {
                            ai.setCavity(ai.cavity == .model ? .chat : .model)
                        }
                    } label: {
                        HStack(spacing: 5) {
                            Text(shortModelLabel)
                                .font(.system(size: 10.5, weight: .semibold, design: .monospaced))
                                .foregroundStyle(ai.cavity == .model ? theme.primaryAccent : dockSecondaryInk)
                                .lineLimit(1)

                            EffortSignalBars(
                                effort: AppSettings.modelSupportsThinking(settings.aiModelName)
                                    ? settings.aiThinkingEffort
                                    : .off,
                                activeColor: theme.primaryAccent
                            )
                        }
                        .padding(.horizontal, 8.5)
                        .frame(height: 26)
                        .background(Capsule().fill(ai.cavity == .model ? theme.primaryAccent.opacity(0.16) : chipBg))
                        .overlay(Capsule().strokeBorder(ai.cavity == .model ? theme.primaryAccent.opacity(0.40) : Color.white.opacity(isDarkGlass ? 0.14 : 0.48), lineWidth: 0.9))
                    }
                    .buttonStyle(TactileButtonStyle(scale: 0.94))
                    .help("切换模型与思考强度：\(settings.aiModelName) · \(settings.aiThinkingEffort.label) (⌘M)")

                    // Right: Persistent Send ↑ / Stop ■ Orb (Fixed slot — zero horizontal jitter!)
                    if isThinking {
                        Button {
                            ai.stopExecution(store: store)
                        } label: {
                            Image(systemName: "stop.fill")
                                .font(.system(size: 9.5, weight: .bold))
                                .foregroundStyle(.white)
                                .frame(width: 28, height: 28)
                                .background(Circle().fill(DS.danger))
                                .shadow(color: DS.danger.opacity(0.36), radius: 6, y: 2)
                        }
                        .buttonStyle(TactileButtonStyle(scale: 0.90))
                        .transition(.scale(scale: 0.80).combined(with: .opacity))
                        .help("停止生成 (⌘.)")
                    } else {
                        Button {
                            guard hasSendableContent else { return }
                            withAnimation(morphSpring) {
                                ai.submitPrompt(store: store)
                            }
                        } label: {
                            Image(systemName: "arrow.up")
                                .font(.system(size: 12, weight: .bold))
                                .foregroundStyle(hasSendableContent ? .white : dockTertiaryInk.opacity(0.7))
                                .frame(width: 28, height: 28)
                                .background(
                                    Circle().fill(
                                        hasSendableContent
                                        ? AnyShapeStyle(
                                            LinearGradient(
                                                colors: [theme.primaryAccent, theme.colors[min(2, theme.colors.count - 1)]],
                                                startPoint: .topLeading,
                                                endPoint: .bottomTrailing
                                            )
                                        )
                                        : AnyShapeStyle(chipBg)
                                    )
                                )
                                .shadow(
                                    color: hasSendableContent ? theme.primaryAccent.opacity(0.38) : .clear,
                                    radius: hasSendableContent ? 7 : 0,
                                    y: hasSendableContent ? 2 : 0
                                )
                                .scaleEffect(hasSendableContent ? 1.0 : 0.94)
                                .animation(.spring(response: 0.24, dampingFraction: 0.78), value: hasSendableContent)
                        }
                        .buttonStyle(TactileButtonStyle(scale: 0.90))
                        .disabled(!hasSendableContent)
                        .help(hasSendableContent ? "发送 (Enter · Shift+Enter 换行)" : "输入内容或添加文件/图片后发送")
                    }
                }
                .padding(.horizontal, 9)
                .padding(.vertical, 7)
            }
            .background(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .fill(wellFill)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .strokeBorder(wellBorder, lineWidth: isComposerFocused ? 1.15 : 0.9)
            )
            .shadow(color: focusShadowColor, radius: isComposerFocused ? 10 : 3, y: isComposerFocused ? 3 : 1)
            .animation(.spring(response: 0.25, dampingFraction: 0.84), value: isComposerFocused)
            .animation(microSpring, value: ai.hasMountedChips)
        }
        .padding(.horizontal, 10)
        .padding(.top, 9)
        .padding(.bottom, 10)
    }

    // MARK: - Bottom Resting Input Pill (Collapsed Slim Capsule Mode)

    private var restingInputBar: some View {
        let theme = settings.dockAuroraTheme
        let chipBg = isDarkGlass ? Color.white.opacity(0.09) : Color.black.opacity(0.055)

        return HStack(spacing: 8) {
            // 1. Luminous Specular Pulsing Spark Orb (Grab to drag floating dock anywhere! Double-click to recenter!)
            LuminousSparkOrb(
                theme: theme,
                isThinking: isThinking,
                shouldAnimate: shouldAnimateAurora
            )
            .overlay(
                DockPanelDragHandle(onDoubleClick: {
                    GlobalOverlayController.shared.resetDockPositionToCenter()
                })
            )
            .help("按住拖动浮窗位置 · 双击归位底部居中")

            // 2. Left Session Switcher (Tight-Fit Session Pill w/ ZERO greedy dead padding! OR Quiet History Icon)
            if let session = activeSession {
                HStack(spacing: 5) {
                    Button {
                        withAnimation(morphSpring) { ai.setCavity(.vault) }
                    } label: {
                        HStack(spacing: 5) {
                            Circle()
                                .fill(session.category.color)
                                .frame(width: 6, height: 6)
                            Text(compactSessionLabel(session.title, maxUnits: 10))
                                .font(.system(size: 11.5, weight: .semibold))
                                .foregroundStyle(session.category.color)
                                .lineLimit(1)
                                .fixedSize(horizontal: true, vertical: false)
                        }
                    }
                    .buttonStyle(.plain)
                    .pointingHand()

                    Button {
                        withAnimation(morphSpring) { ai.exitSavedSessionToEphemeral() }
                    } label: {
                        Image(systemName: "xmark")
                            .font(.system(size: 8.5, weight: .bold))
                            .foregroundStyle(session.category.color.opacity(0.8))
                    }
                    .buttonStyle(.plain)
                    .pointingHand()
                    .help("退出当前会话，回到干净临时输入")
                }
                .padding(.horizontal, 8.5)
                .padding(.vertical, 5)
                .background(Capsule().fill(session.category.color.opacity(isDarkGlass ? 0.22 : 0.13)))
                .overlay(Capsule().strokeBorder(session.category.color.opacity(0.32), lineWidth: 1))
                .help("当前会话：\(session.title)")
                .transition(.scale(scale: 0.85).combined(with: .opacity))
            } else {
                Button {
                    withAnimation(morphSpring) { ai.setCavity(.vault) }
                } label: {
                    ZStack(alignment: .topTrailing) {
                        Image(systemName: "clock.arrow.circlepath")
                            .font(.system(size: 12.5, weight: .semibold))
                            .foregroundStyle(ai.cavity == .vault ? theme.primaryAccent : dockSecondaryInk)
                            .frame(width: 28, height: 28)
                            .background(Circle().fill(ai.cavity == .vault ? theme.primaryAccent.opacity(0.18) : chipBg))

                        if !store.settings.tempAIDrafts.isEmpty {
                            Circle()
                                .fill(DS.warmAmber)
                                .frame(width: 6.5, height: 6.5)
                                .overlay(Circle().strokeBorder(isDarkGlass ? Color(hex: 0x161822) : Color.white, lineWidth: 1.2))
                                .offset(x: -1, y: 1)
                        }
                    }
                }
                .buttonStyle(TactileButtonStyle(scale: 0.92))
                .help(store.settings.tempAIDrafts.isEmpty
                    ? "历史会话与暂存草稿 (⌘J)"
                    : "历史会话 · 有 \(store.settings.tempAIDrafts.count) 条受保护的临时聊天草稿 (⌘J)")
            }

            // 3. Clean Distraction-Free Input Box (Native Dictation/IME-safe placeholder; clicking re-expands folded chat!)
            let restingTextColor: NSColor = isDarkGlass
                ? NSColor(srgbRed: 0.973, green: 0.980, blue: 0.988, alpha: 1.0)
                : NSColor(srgbRed: 0.110, green: 0.098, blue: 0.090, alpha: 1.0)
            let restingPlaceholderColor: NSColor = isDarkGlass
                ? NSColor(srgbRed: 0.580, green: 0.639, blue: 0.722, alpha: 0.90)
                : NSColor(srgbRed: 0.549, green: 0.522, blue: 0.490, alpha: 0.90)

            DockAutoGrowingTextView(
                text: $ai.inputText,
                measuredHeight: .constant(24),
                isFocused: $isComposerFocused,
                placeholder: "提问、拖入文件或 @ 挂载项目…",
                placeholderColor: restingPlaceholderColor,
                textColor: restingTextColor,
                focusTick: ai.inputFocusTick,
                blurTick: ai.inputBlurTick,
                isSingleLine: true,
                minHeight: 24,
                maxHeight: 24,
                onSubmit: {
                    withAnimation(morphSpring) {
                        ai.submitPrompt(store: store)
                    }
                },
                onEscape: {
                    withAnimation(morphSpring) {
                        ai.handleEscape(store: store)
                    }
                    if ai.panelMode == .collapsed {
                        onClose()
                    }
                },
                onActivated: {
                    GlobalOverlayController.shared.focusAIPanel()
                    ai.handleInputBoxActivated(store: store)
                },
                onInterceptPaste: {
                    ai.attachImageFromClipboardIfPresent(store: store)
                }
            )
            .frame(minWidth: 110, maxWidth: .infinity, minHeight: 24, maxHeight: 24)

            // 3.4 Quick File Upload Button right inside collapsed pill
            Button {
                AIFileAttachmentService.pickFilesForAI { urls in
                    Task { @MainActor in
                        withAnimation(microSpring) {
                            for u in urls {
                                _ = ai.attachFileFromURL(u, store: store)
                            }
                        }
                    }
                }
            } label: {
                Image(systemName: "paperclip")
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(ai.mountedFiles.isEmpty ? dockTertiaryInk : theme.primaryAccent)
                    .frame(width: 24, height: 24)
                    .contentShape(Rectangle())
            }
            .buttonStyle(TactileButtonStyle(scale: 0.92))
            .pointingHand()
            .help("上传 PDF / Markdown / 表格 / 代码文件（统一归档至 AI 专属目录）")

            // 3.5 Integrated Liquid-Glass Capture-to-Chat Menu (every action lands directly inside this AI chat!)
            Menu {
                Button {
                    AIFileAttachmentService.pickImagesForAI { urls in
                        Task { @MainActor in
                            withAnimation(microSpring) {
                                for u in urls {
                                    _ = ai.attachImageFromFileURL(u, store: store)
                                }
                            }
                        }
                    }
                } label: {
                    Label("选择本地图片上传", systemImage: "photo.on.rectangle")
                }
                Divider()
                Button {
                    ExtensionManager.shared.triggerScreenCaptureMode(.askAI, in: store)
                } label: {
                    Label("框选截图发进聊天框（默认多模态）", systemImage: "viewfinder")
                }
                Button {
                    ExtensionManager.shared.triggerScreenCaptureMode(.translateInAI, in: store)
                } label: {
                    Label("框选截图直接在聊天框翻译", systemImage: "translate")
                }
                Button {
                    ExtensionManager.shared.triggerScreenCaptureMode(.ocrToAIInput, in: store)
                } label: {
                    Label("框选离线提字并填入输入框", systemImage: "text.viewfinder")
                }
                Divider()
                Button {
                    if !ai.attachImageFromClipboardIfPresent(store: store) {
                        ai.showDockNotice("剪贴板中当前暂无图片或文件", canUndo: false)
                    }
                } label: {
                    Label("粘贴剪贴板图片或文件 (⌘V)", systemImage: "photo.on.rectangle.angled")
                }
            } label: {
                Image(systemName: "plus.viewfinder")
                    .font(.system(size: 13.5, weight: .medium))
                    .foregroundStyle(ai.mountedImages.isEmpty ? dockTertiaryInk : theme.primaryAccent)
                    .frame(width: 24, height: 24)
                    .contentShape(Rectangle())
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .frame(width: 24, height: 24)
            .pointingHand()
            .help("上传图片 / 截图发进聊天框 / 截图直接翻译 / 提字填入输入框（也支持直接 ⌘V 贴图或拖入文件）")

            // 4. Compact Model + 3-Bar Thinking Effort Trigger Pill (⌘M)
            Button {
                withAnimation(morphSpring) { ai.setCavity(.model) }
            } label: {
                HStack(spacing: 5) {
                    Text(shortModelLabel)
                        .font(.system(size: 10.5, weight: .semibold, design: .monospaced))
                        .foregroundStyle(ai.cavity == .model ? theme.primaryAccent : dockSecondaryInk)
                        .lineLimit(1)

                    EffortSignalBars(
                        effort: AppSettings.modelSupportsThinking(settings.aiModelName)
                            ? settings.aiThinkingEffort
                            : .off,
                        activeColor: theme.primaryAccent
                    )
                }
                .padding(.horizontal, 8.5)
                .padding(.vertical, 5)
                .background(Capsule().fill(ai.cavity == .model ? theme.primaryAccent.opacity(0.16) : chipBg))
                .overlay(Capsule().strokeBorder(ai.cavity == .model ? theme.primaryAccent.opacity(0.40) : Color.white.opacity(isDarkGlass ? 0.14 : 0.45), lineWidth: 1))
            }
            .buttonStyle(TactileButtonStyle(scale: 0.94))
            .help("切换模型与思考强度：\(settings.aiModelName) · \(settings.aiThinkingEffort.label) (⌘M)")

            // 5. Auto-Hiding Fold Chevron (STRICTLY HIDDEN when 0 messages)
            if !activeMsgs.isEmpty {
                Button {
                    withAnimation(morphSpring) {
                        ai.toggleChatCavity(store: store)
                    }
                } label: {
                    Image(systemName: ai.cavity == .chat ? "chevron.down" : "chevron.up")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(dockSecondaryInk)
                        .frame(width: 26, height: 26)
                        .background(Circle().fill(chipBg))
                }
                .buttonStyle(TactileButtonStyle(scale: 0.90))
                .transition(.scale(scale: 0.65).combined(with: .opacity))
                .help(ai.cavity == .chat ? "收起对话内容" : "展开对话内容")
            }

            // 6. Auto-Hiding Send ↑ / Stop ■ Orb (STRICTLY HIDDEN when input empty & idle)
            if isThinking {
                Button {
                    ai.stopExecution(store: store)
                } label: {
                    Image(systemName: "stop.fill")
                        .font(.system(size: 9.5, weight: .bold))
                        .foregroundStyle(.white)
                        .frame(width: 28, height: 28)
                        .background(Circle().fill(DS.danger))
                        .shadow(color: DS.danger.opacity(0.35), radius: 6, y: 2)
                }
                .buttonStyle(TactileButtonStyle(scale: 0.90))
                .transition(.scale(scale: 0.65).combined(with: .opacity))
                .help("停止生成 (⌘.)")
            } else if hasSendableContent {
                Button {
                    withAnimation(morphSpring) {
                        ai.submitPrompt(store: store)
                    }
                } label: {
                    Image(systemName: "arrow.up")
                        .font(.system(size: 12, weight: .bold))
                        .foregroundStyle(.white)
                        .frame(width: 28, height: 28)
                        .background(
                            Circle().fill(
                                LinearGradient(
                                    colors: [theme.primaryAccent, theme.colors[min(2, theme.colors.count - 1)]],
                                    startPoint: .topLeading,
                                    endPoint: .bottomTrailing
                                )
                            )
                        )
                        .shadow(color: theme.primaryAccent.opacity(0.38), radius: 7, y: 2)
                }
                .buttonStyle(TactileButtonStyle(scale: 0.90))
                .transition(.scale(scale: 0.65).combined(with: .opacity))
            }

            // 7. Explicit Close Button
            Button(action: onClose) {
                Image(systemName: "xmark")
                    .font(.system(size: 9.5, weight: .bold))
                    .foregroundStyle(dockTertiaryInk)
                    .frame(width: 26, height: 26)
                    .background(Circle().fill(chipBg))
            }
            .buttonStyle(TactileButtonStyle(scale: 0.90))
            .help("关闭浮窗（临时对话会自动暂存保护 24 小时；再按 \(settings.aiGlobalShortcut.displayString) 也可关闭）")
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .animation(microSpring, value: hasSendableContent)
        .animation(microSpring, value: activeMsgs.isEmpty)
        .animation(microSpring, value: activeSession?.id)
    }

    // MARK: - Live Agent Context Usage Ring Pill (Bottom Toolbar)

    private func contextUsageRingPill(theme: DockAuroraTheme, chipBg: Color) -> some View {
        let bd = ai.contextBreakdown
        let pct = bd.usagePercent
        let ratio = CGFloat(min(1.0, max(0.03, bd.usageRatio)))
        let isContextOpen = (ai.cavity == .context)
        let ringColor: Color = {
            if ai.isCompactingContext { return theme.primaryAccent }
            if pct >= bd.thresholdPercent { return DS.danger }
            if pct >= 70 { return DS.warmAmber }
            return isContextOpen ? theme.primaryAccent : DS.aiIris
        }()
        let pillBg: Color = {
            if isContextOpen { return theme.primaryAccent.opacity(0.16) }
            if pct >= bd.thresholdPercent { return DS.danger.opacity(isDarkGlass ? 0.22 : 0.12) }
            if pct >= 70 { return DS.warmAmber.opacity(isDarkGlass ? 0.18 : 0.11) }
            return chipBg
        }()
        let pillBorder: Color = {
            if isContextOpen { return theme.primaryAccent.opacity(0.42) }
            if pct >= bd.thresholdPercent { return DS.danger.opacity(0.45) }
            if pct >= 70 { return DS.warmAmber.opacity(0.40) }
            return Color.white.opacity(isDarkGlass ? 0.14 : 0.48)
        }()
        let usedText = ContextBudgetParser.formatCompact(bd.totalTokens)
        let budgetText = ContextBudgetParser.formatCompact(bd.budgetTokens)
        let showBudgetSuffix = settings.dockSizePreset != .compact

        return Button {
            ai.recalculateContextUsage(store: store)
            withAnimation(morphSpring) {
                ai.setCavity(ai.cavity == .context ? .chat : .context)
            }
        } label: {
            HStack(spacing: 4.5) {
                if ai.isCompactingContext {
                    ProgressView()
                        .controlSize(.mini)
                        .scaleEffect(0.70)
                        .frame(width: 13, height: 13)
                    Text("压缩中")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(theme.primaryAccent)
                        .lineLimit(1)
                } else {
                    ZStack {
                        Circle()
                            .stroke(ringColor.opacity(isDarkGlass ? 0.22 : 0.18), lineWidth: 2.0)
                        Circle()
                            .trim(from: 0, to: ratio)
                            .stroke(ringColor, style: StrokeStyle(lineWidth: 2.0, lineCap: .round))
                            .rotationEffect(.degrees(-90))
                    }
                    .frame(width: 12.5, height: 12.5)

                    Text(showBudgetSuffix ? "\(pct)% · \(budgetText)" : "\(pct)%")
                        .font(.system(size: 10, weight: .semibold, design: .monospaced))
                        .foregroundStyle(pct >= 70 ? ringColor : (isContextOpen ? theme.primaryAccent : dockSecondaryInk))
                        .lineLimit(1)
                        .fixedSize(horizontal: true, vertical: false)
                }
            }
            .padding(.horizontal, 7.5)
            .frame(height: 26)
            .background(Capsule().fill(pillBg))
            .overlay(Capsule().strokeBorder(pillBorder, lineWidth: 0.9))
        }
        .buttonStyle(TactileButtonStyle(scale: 0.94))
        .help("上下文窗口占用：\(usedText) / \(budgetText)（\(pct)% · 自动压缩阈值 \(bd.thresholdPercent)%）\n点击查看 4 段构成、调整 8K–2M 上限或一键 /compact 压缩")
    }

    // MARK: - Single Unified Upper Cavity Switcher

    @ViewBuilder
    private var upperCavityView: some View {
        switch ai.cavity {
        case .none:
            EmptyView()
        case .vault:
            AIDockVaultCavity(isDarkGlass: isDarkGlass)
        case .model:
            AIDockModelCavity(isDarkGlass: isDarkGlass)
        case .mention:
            AIDockMentionCavity(isDarkGlass: isDarkGlass)
        case .slash:
            AIDockSlashCavity(isDarkGlass: isDarkGlass)
        case .context:
            AIDockContextCavity(isDarkGlass: isDarkGlass)
        case .chat:
            AIDockChatCavity(isDarkGlass: isDarkGlass, onClose: onClose)
        }
    }
}

// MARK: - Frame-Locked 120Hz Synchronized Liquid-Glass Vessel Shell (Zero Border Lag on Collapse!)

private struct DockVesselMeasuredHeightKey: PreferenceKey {
    static var defaultValue: CGFloat = 50
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        let next = nextValue()
        if next > 0 { value = next }
    }
}

private struct SynchronizedGlassVesselModifier: ViewModifier, Animatable {
    var width: CGFloat
    var height: CGFloat
    var radius: CGFloat

    let glassMaterial: NSVisualEffectView.Material
    let glassTintColor: Color
    let specularBevel: Bool
    let isDarkGlass: Bool
    let hoverTracker: DockHoverTracker
    let cursorGlint: Bool
    let theme: DockAuroraTheme
    let isThinking: Bool
    let isExpanded: Bool
    let shouldAnimateAurora: Bool
    let isBarHovered: Bool
    let glowOff: Bool
    let effectiveHaloOpacity: Double

    var animatableData: AnimatablePair<CGFloat, AnimatablePair<CGFloat, CGFloat>> {
        get { AnimatablePair(width, AnimatablePair(height, radius)) }
        set {
            width = newValue.first
            height = newValue.second.first
            radius = newValue.second.second
        }
    }

    func body(content: Content) -> some View {
        let w = max(60, width)
        let h = max(36, height)
        let r = max(12, min(radius, min(w, h) / 2.0))

        content
            .frame(width: w, height: h, alignment: .bottom)
            .background(
                ZStack {
                    NativeGlassView(
                        material: glassMaterial,
                        blendingMode: .behindWindow,
                        state: .active,
                        isEmphasized: true
                    )

                    RoundedRectangle(cornerRadius: r, style: .continuous)
                        .fill(glassTintColor)

                    if specularBevel {
                        LinearGradient(
                            colors: [
                                Color.white.opacity(isDarkGlass ? 0.14 : 0.50),
                                Color.white.opacity(isDarkGlass ? 0.02 : 0.08),
                                Color.clear
                            ],
                            startPoint: .top,
                            endPoint: .center
                        )
                        .allowsHitTesting(false)
                    }

                    DockCursorGlintLayer(
                        tracker: hoverTracker,
                        enabled: cursorGlint,
                        theme: theme,
                        isDarkGlass: isDarkGlass
                    )
                }
            )
            .clipShape(RoundedRectangle(cornerRadius: r, style: .continuous))
            .overlay {
                if specularBevel {
                    RoundedRectangle(cornerRadius: r, style: .continuous)
                        .strokeBorder(
                            LinearGradient(
                                colors: [
                                    Color.white.opacity(isDarkGlass ? 0.30 : 0.92),
                                    Color.white.opacity(isDarkGlass ? 0.07 : 0.22),
                                    Color.black.opacity(isDarkGlass ? 0.28 : 0.06)
                                ],
                                startPoint: .top,
                                endPoint: .bottom
                            ),
                            lineWidth: 1.0
                        )
                        .padding(1.2)
                        .allowsHitTesting(false)
                }
            }
            .overlay(
                AuroraBorderOverlay(
                    radius: r,
                    theme: theme,
                    isThinking: isThinking,
                    isExpanded: isExpanded,
                    shouldAnimate: shouldAnimateAurora,
                    isHovered: isBarHovered,
                    glowOff: glowOff,
                    isDarkGlass: isDarkGlass
                )
                .allowsHitTesting(false)
            )
            .background {
                ZStack {
                    if effectiveHaloOpacity > 0.01 {
                        AuroraHaloLayer(
                            radius: r + 6,
                            theme: theme,
                            isThinking: isThinking,
                            isExpanded: isExpanded,
                            shouldAnimate: shouldAnimateAurora,
                            opacity: effectiveHaloOpacity
                        )
                        .allowsHitTesting(false)
                    }

                    RoundedRectangle(cornerRadius: r, style: .continuous)
                        .fill(Color.black.opacity(0.001))
                        .shadow(
                            color: Color.black.opacity(isDarkGlass ? 0.52 : 0.18),
                            radius: isExpanded ? 24 : 18,
                            x: 0,
                            y: isExpanded ? 11 : 8
                        )
                        .allowsHitTesting(false)
                }
            }
            .frame(width: w, height: h, alignment: .bottom)
    }
}

// MARK: - Unrestricted 120Hz Screen-Space Panel Drag Handle (Zero Invisible Ceiling, Smart Edge Clamping!)

private struct DockPanelDragHandle: NSViewRepresentable {
    var onDoubleClick: (() -> Void)? = nil

    func makeNSView(context: Context) -> DragNSView {
        let view = DragNSView()
        view.onDoubleClick = onDoubleClick
        return view
    }

    func updateNSView(_ nsView: DragNSView, context: Context) {
        nsView.onDoubleClick = onDoubleClick
    }

    final class DragNSView: NSView {
        var onDoubleClick: (() -> Void)?
        private var trackingArea: NSTrackingArea?
        private var isDraggingPanel: Bool = false

        override var mouseDownCanMoveWindow: Bool { false }

        override func updateTrackingAreas() {
            super.updateTrackingAreas()
            if let existing = trackingArea { removeTrackingArea(existing) }
            let area = NSTrackingArea(
                rect: bounds,
                options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
                owner: self,
                userInfo: nil
            )
            addTrackingArea(area)
            trackingArea = area
        }

        override func mouseEntered(with event: NSEvent) {
            if !isDraggingPanel { NSCursor.openHand.set() }
        }

        override func mouseExited(with event: NSEvent) {
            if !isDraggingPanel { NSCursor.arrow.set() }
        }

        override func mouseDown(with event: NSEvent) {
            if event.clickCount == 2 {
                onDoubleClick?()
                return
            }
            isDraggingPanel = true
            NSCursor.closedHand.set()
            let startPt = NSEvent.mouseLocation
            MainActor.assumeIsolated {
                GlobalOverlayController.shared.beginUserDrag(atScreenPoint: startPt)
            }
        }

        override func mouseDragged(with event: NSEvent) {
            guard isDraggingPanel else { return }
            let pt = NSEvent.mouseLocation
            MainActor.assumeIsolated {
                GlobalOverlayController.shared.updateUserDrag(toScreenPoint: pt)
            }
        }

        override func mouseUp(with event: NSEvent) {
            guard isDraggingPanel else { return }
            isDraggingPanel = false
            NSCursor.openHand.set()
            let pt = NSEvent.mouseLocation
            MainActor.assumeIsolated {
                GlobalOverlayController.shared.endUserDrag(atScreenPoint: pt)
            }
        }
    }
}

// MARK: - Persistent-Identity GPU Aurora Leaves (Paused When Expanded -> 0% CPU + Zero Collapse Lag!)

private struct AuroraHaloLayer: View {
    let radius: CGFloat
    let theme: DockAuroraTheme
    let isThinking: Bool
    var isExpanded: Bool = false
    let shouldAnimate: Bool
    let opacity: Double

    var body: some View {
        // Single persistent TimelineView identity (paused when expanded or static) so SwiftUI NEVER
        // tears down and recreates the halo during collapse/expand transitions!
        let paused = isExpanded || !shouldAnimate
        TimelineView(.animation(minimumInterval: 1.0 / 30.0, paused: paused)) { tl in
            let angle: Double = {
                if paused { return 38.0 }
                let t = tl.date.timeIntervalSinceReferenceDate
                let period: Double = isThinking ? 2.8 : 6.0
                return (t.truncatingRemainder(dividingBy: period) / period) * 360.0
            }()
            RoundedRectangle(cornerRadius: radius, style: .continuous)
                .fill(AngularGradient(gradient: Gradient(colors: theme.colors), center: .center, angle: .degrees(angle)))
                .padding(-4)
                .blur(radius: isExpanded ? 14 : 15)
                .opacity(opacity)
        }
    }
}

private struct AuroraBorderOverlay: View {
    let radius: CGFloat
    let theme: DockAuroraTheme
    let isThinking: Bool
    var isExpanded: Bool = false
    let shouldAnimate: Bool
    let isHovered: Bool
    let glowOff: Bool
    let isDarkGlass: Bool

    var body: some View {
        // Single persistent TimelineView identity keeps border 100% locked to the vessel shape on every frame!
        let paused = isExpanded || !shouldAnimate
        TimelineView(.animation(minimumInterval: 1.0 / 30.0, paused: paused)) { tl in
            let angle: Double = {
                if paused { return isThinking ? 115.0 : 35.0 }
                let t = tl.date.timeIntervalSinceReferenceDate
                let period: Double = isThinking ? 2.8 : 6.0
                return (t.truncatingRemainder(dividingBy: period) / period) * 360.0
            }()
            let strokeStyle: AnyShapeStyle = shouldAnimate
                ? AnyShapeStyle(AngularGradient(gradient: Gradient(colors: theme.colors), center: .center, angle: .degrees(angle)))
                : AnyShapeStyle(
                    LinearGradient(
                        colors: [
                            theme.primaryAccent.opacity(glowOff ? 0.0 : (isHovered ? 0.55 : 0.30)),
                            Color.white.opacity(isDarkGlass ? 0.22 : 0.65),
                            theme.colors[min(3, theme.colors.count - 1)].opacity(glowOff ? 0.0 : 0.22)
                        ],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                )

            RoundedRectangle(cornerRadius: radius, style: .continuous)
                .strokeBorder(
                    strokeStyle,
                    lineWidth: isThinking ? 2.0 : (shouldAnimate ? 1.55 : 1.05)
                )
        }
    }
}

private struct LuminousSparkOrb: View {
    let theme: DockAuroraTheme
    let isThinking: Bool
    let shouldAnimate: Bool

    @State private var spinDegrees: Double = 0
    @State private var isPulsing: Bool = false

    var body: some View {
        ZStack {
            if isThinking {
                Circle()
                    .fill(theme.primaryAccent.opacity(0.42))
                    .frame(width: 34, height: 34)
                    .blur(radius: 5)
            }
            Circle()
                .fill(AngularGradient(colors: theme.colors, center: .center, angle: .degrees(35)))
                .rotationEffect(.degrees(shouldAnimate ? spinDegrees : 0))
                .frame(width: 29, height: 29)
                .overlay(
                    Circle()
                        .strokeBorder(
                            LinearGradient(colors: [.white.opacity(0.75), .clear], startPoint: .top, endPoint: .bottom),
                            lineWidth: 1.1
                        )
                )
                .shadow(color: theme.primaryAccent.opacity(0.40), radius: 7, y: 2)

            Image(systemName: "sparkles")
                .font(.system(size: 12, weight: .bold))
                .foregroundStyle(.white)
                .scaleEffect(isThinking && isPulsing ? 1.12 : 1.0)
        }
        .frame(width: 30, height: 30)
        .onAppear { startAnimationsIfNeeded() }
        .onChange(of: shouldAnimate) { _, _ in startAnimationsIfNeeded() }
        .onChange(of: isThinking) { _, _ in startAnimationsIfNeeded() }
    }

    private func startAnimationsIfNeeded() {
        if shouldAnimate {
            spinDegrees = 0
            withAnimation(.linear(duration: isThinking ? 2.2 : 5.6).repeatForever(autoreverses: false)) {
                spinDegrees = 360
            }
        } else {
            withAnimation(.easeOut(duration: 0.2)) { spinDegrees = 0 }
        }
        if isThinking {
            isPulsing = false
            withAnimation(.easeInOut(duration: 0.75).repeatForever(autoreverses: true)) {
                isPulsing = true
            }
        } else {
            withAnimation(.easeOut(duration: 0.15)) { isPulsing = false }
        }
    }
}

private struct LiquidStreamBeam: View {
    let theme: DockAuroraTheme
    @State private var phase: CGFloat = 0

    var body: some View {
        GeometryReader { geo in
            let w = max(1, geo.size.width)
            LinearGradient(
                colors: theme.colors + theme.colors,
                startPoint: .leading,
                endPoint: .trailing
            )
            .frame(width: w * 2, height: 2.2)
            .offset(x: -w * phase)
            .onAppear {
                phase = 0
                withAnimation(.linear(duration: 1.45).repeatForever(autoreverses: false)) {
                    phase = 1
                }
            }
        }
        .frame(height: 2.2)
        .clipped()
    }
}

// MARK: - Cavity 1: Session Vault & 24h Protected Temporary Drafts (⌘J)

private struct AIDockVaultCavity: View {
    @EnvironmentObject var store: AppStore
    @EnvironmentObject var ai: AIEngine
    let isDarkGlass: Bool

    @State private var searchText: String = ""
    @State private var selectedCategory: AISessionCategory? = nil

    private var filteredSessions: [SavedAISession] {
        let q = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        return store.settings.savedAISessions.filter { s in
            if let cat = selectedCategory, s.category != cat { return false }
            if q.isEmpty { return true }
            if s.title.localizedCaseInsensitiveContains(q) { return true }
            return s.messages.contains { $0.content.localizedCaseInsensitiveContains(q) }
        }
    }

    var body: some View {
        let fieldFill = isDarkGlass ? Color.white.opacity(0.08) : Color.black.opacity(0.05)

        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                HStack(spacing: 6) {
                    Image(systemName: "magnifyingglass")
                        .font(.system(size: 11))
                        .foregroundStyle(DS.inkTertiary)
                    TextField("搜索历史会话或聊天内容…", text: $searchText)
                        .textFieldStyle(.plain)
                        .font(.system(size: 12))
                    if !searchText.isEmpty {
                        Button { searchText = "" } label: {
                            Image(systemName: "xmark.circle.fill")
                                .font(.system(size: 11))
                                .foregroundStyle(DS.inkTertiary)
                        }
                        .buttonStyle(.plain)
                        .pointingHand()
                    }
                }
                .padding(.horizontal, 9)
                .padding(.vertical, 6)
                .background(RoundedRectangle(cornerRadius: 8).fill(fieldFill))

                Button {
                    withAnimation(store.settings.dockAnimationStyle.morphSpring) {
                        ai.createBlankSavedSession(category: selectedCategory ?? .general, store: store)
                    }
                } label: {
                    Label("新会话", systemImage: "plus")
                }
                .buttonStyle(PillActionButtonStyle(foreground: .white, background: store.settings.dockAuroraTheme.primaryAccent, border: .clear))
            }
            .padding(.horizontal, 14)
            .padding(.top, 11)
            .padding(.bottom, 8)

            HStack(spacing: 6) {
                categoryChip(title: "全部", active: selectedCategory == nil, color: DS.inkPrimary) {
                    withAnimation(store.settings.dockAnimationStyle.microSpring) { selectedCategory = nil }
                }
                ForEach(AISessionCategory.allCases) { cat in
                    categoryChip(title: cat.label, active: selectedCategory == cat, color: cat.color) {
                        withAnimation(store.settings.dockAnimationStyle.microSpring) { selectedCategory = cat }
                    }
                }
                Spacer()
                Text("共 \(store.settings.savedAISessions.count) 个会话")
                    .font(.system(size: 10.5))
                    .foregroundStyle(DS.inkTertiary)
            }
            .padding(.horizontal, 14)
            .padding(.bottom, 8)

            Divider().opacity(0.35)

            ScrollView {
                VStack(alignment: .leading, spacing: 10) {
                    if !store.settings.tempAIDrafts.isEmpty {
                        VStack(alignment: .leading, spacing: 7) {
                            HStack(spacing: 6) {
                                Image(systemName: "shield.lefthalf.filled.badge.checkmark")
                                    .font(.system(size: 11.5, weight: .semibold))
                                    .foregroundStyle(DS.warmAmber)
                                Text("受保护的临时聊天（24 小时内自动留存 · \(store.settings.tempAIDrafts.count) 条）")
                                    .font(.system(size: 11, weight: .bold))
                                    .foregroundStyle(DS.warmAmber)
                                Spacer()
                            }

                            ForEach(store.settings.tempAIDrafts) { draft in
                                HStack(spacing: 8) {
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(draft.title)
                                            .font(.system(size: 12, weight: .semibold))
                                            .foregroundStyle(DS.inkPrimary)
                                            .lineLimit(1)
                                        Text("\(draft.messages.count) 条消息 · 暂存于 \(DateHelper.fullDateTime(draft.createdAt))")
                                            .font(.system(size: 10.5))
                                            .foregroundStyle(DS.inkSecondary)
                                    }
                                    Spacer()

                                    Button("继续聊") {
                                        withAnimation(store.settings.dockAnimationStyle.morphSpring) {
                                            ai.resumeTempDraft(draft.id, store: store)
                                        }
                                    }
                                    .buttonStyle(PillActionButtonStyle(foreground: DS.warmAmber, background: DS.surface.opacity(0.75), border: DS.warmAmberBorder))

                                    Button("存为会话") {
                                        withAnimation(store.settings.dockAnimationStyle.morphSpring) {
                                            ai.promoteTempDraftToSession(draft.id, store: store)
                                        }
                                    }
                                    .buttonStyle(PillActionButtonStyle(foreground: DS.aiIris, background: DS.aiSoft, border: DS.aiIris.opacity(0.28)))

                                    Button {
                                        withAnimation(store.settings.dockAnimationStyle.microSpring) {
                                            ai.discardTempDraft(draft.id, store: store)
                                        }
                                    } label: {
                                        Image(systemName: "trash")
                                            .font(.system(size: 10.5))
                                            .foregroundStyle(DS.inkTertiary)
                                            .frame(width: 24, height: 24)
                                            .background(Circle().fill(DS.surface.opacity(0.55)))
                                    }
                                    .buttonStyle(.plain)
                                    .pointingHand()
                                    .help("丢弃此草稿（支持 5 秒内撤销）")
                                }
                                .padding(8)
                                .background(RoundedRectangle(cornerRadius: 9).fill(DS.surface.opacity(isDarkGlass ? 0.35 : 0.65)))
                            }
                        }
                        .padding(10)
                        .background(RoundedRectangle(cornerRadius: 11).fill(DS.warmAmber.opacity(isDarkGlass ? 0.14 : 0.10)))
                        .overlay(RoundedRectangle(cornerRadius: 11).strokeBorder(DS.warmAmberBorder, lineWidth: 1))
                    }

                    if filteredSessions.isEmpty {
                        VStack(spacing: 6) {
                            Image(systemName: "bubble.left.and.bubble.right")
                                .font(.system(size: 20))
                                .foregroundStyle(DS.inkTertiary.opacity(0.6))
                            Text(store.settings.savedAISessions.isEmpty
                                 ? "暂无已保存的长期会话"
                                 : "没有匹配的会话")
                                .font(.system(size: 12, weight: .medium))
                                .foregroundStyle(DS.inkSecondary)
                            Text("你可以直接开始临时对话，有价值时再点「存为会话」归档")
                                .font(.system(size: 11))
                                .foregroundStyle(DS.inkTertiary)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 36)
                    } else {
                        VStack(spacing: 5) {
                            ForEach(filteredSessions) { session in
                                SavedSessionVaultRow(
                                    session: session,
                                    isActive: ai.activeSessionId == session.id,
                                    isDarkGlass: isDarkGlass,
                                    onOpen: {
                                        withAnimation(store.settings.dockAnimationStyle.morphSpring) {
                                            ai.openSavedSession(session.id, store: store)
                                        }
                                    },
                                    onDelete: {
                                        withAnimation(store.settings.dockAnimationStyle.microSpring) {
                                            ai.deleteSavedSession(session.id, store: store)
                                        }
                                    }
                                )
                            }
                        }
                    }
                }
                .padding(12)
            }
            .frame(height: 282)
        }
    }

    private func categoryChip(title: String, active: Bool, color: Color, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 11, weight: active ? .semibold : .medium))
                .foregroundStyle(active ? color : DS.inkSecondary)
                .padding(.horizontal, 9)
                .padding(.vertical, 4)
                .background(Capsule().fill(active ? color.opacity(isDarkGlass ? 0.22 : 0.13) : (isDarkGlass ? Color.white.opacity(0.07) : Color.black.opacity(0.045))))
                .overlay(Capsule().strokeBorder(active ? color.opacity(0.38) : Color.clear, lineWidth: 1))
        }
        .buttonStyle(.plain)
        .pointingHand()
    }
}

private struct SavedSessionVaultRow: View {
    let session: SavedAISession
    let isActive: Bool
    let isDarkGlass: Bool
    let onOpen: () -> Void
    let onDelete: () -> Void

    @State private var isHovered: Bool = false

    private var previewText: String {
        session.messages.last?.content
            .replacingOccurrences(of: "\n", with: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? "空白会话 · 等待第一条消息"
    }

    var body: some View {
        let baseFill = isDarkGlass ? Color.white.opacity(0.05) : Color.white.opacity(0.45)
        let hoverFill = isDarkGlass ? Color.white.opacity(0.11) : Color.white.opacity(0.75)

        HStack(spacing: 9) {
            Button(action: onOpen) {
                HStack(spacing: 9) {
                    Circle()
                        .fill(session.category.color)
                        .frame(width: 7.5, height: 7.5)

                    VStack(alignment: .leading, spacing: 2.5) {
                        HStack(spacing: 6) {
                            Text(session.title)
                                .font(.system(size: 12.5, weight: .semibold))
                                .foregroundStyle(DS.inkPrimary)
                                .lineLimit(1)

                            Text(session.category.label)
                                .font(.system(size: 9.5, weight: .semibold))
                                .foregroundStyle(session.category.color)
                                .padding(.horizontal, 5.5)
                                .padding(.vertical, 1.5)
                                .background(Capsule().fill(session.category.color.opacity(0.14)))
                        }

                        Text(previewText)
                            .font(.system(size: 11))
                            .foregroundStyle(DS.inkSecondary)
                            .lineLimit(1)
                    }

                    Spacer()

                    VStack(alignment: .trailing, spacing: 2) {
                        Text(DateHelper.shortDate(session.updatedAt))
                            .font(.system(size: 10))
                            .monospacedDigit()
                            .foregroundStyle(DS.inkTertiary)
                        Text("\(session.messages.count) 条")
                            .font(.system(size: 10))
                            .foregroundStyle(DS.inkTertiary)
                    }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .pointingHand()

            Button(action: onDelete) {
                Image(systemName: "trash")
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundStyle(isHovered ? DS.danger : DS.inkTertiary.opacity(0.55))
                    .frame(width: 26, height: 26)
                    .background(Circle().fill(isHovered ? DS.dangerSoft : Color.clear))
            }
            .buttonStyle(.plain)
            .pointingHand()
            .help("删除此历史会话（支持 5 秒内撤销）")
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(isActive ? DS.aiSoft.opacity(0.75) : (isHovered ? hoverFill : baseFill))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(isActive ? DS.aiIris.opacity(0.38) : Color.white.opacity(isDarkGlass ? 0.10 : 0.45), lineWidth: 1)
        )
        .onHover { isHovered = $0 }
    }
}

// MARK: - Cavity 2: Multi-Model Picker & 4-Level Thinking Effort (⌘M)

private struct AIDockModelCavity: View {
    @EnvironmentObject var store: AppStore
    @EnvironmentObject var ai: AIEngine
    let isDarkGlass: Bool

    @State private var searchQuery: String = ""
    @State private var onlyThinkingModels: Bool = false
    @State private var isFetching: Bool = false
    @State private var fetchHint: String? = nil

    private var filteredModels: [String] {
        let q = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        return store.settings.selectableModels.filter { m in
            if onlyThinkingModels && !AppSettings.modelSupportsThinking(m) { return false }
            if q.isEmpty { return true }
            return m.localizedCaseInsensitiveContains(q)
        }
    }

    var body: some View {
        let currentSupportsThinking = AppSettings.modelSupportsThinking(store.settings.aiModelName)
        let accent = store.settings.dockAuroraTheme.primaryAccent
        let cardFill = isDarkGlass ? Color.white.opacity(0.07) : Color.white.opacity(0.48)

        VStack(alignment: .leading, spacing: 10) {
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Label("思考强度（Thinking Effort）", systemImage: "brain.head.profile")
                        .font(.system(size: 11.5, weight: .bold))
                        .foregroundStyle(DS.inkPrimary)
                    Spacer()
                    Text(currentSupportsThinking ? "当前模型支持原生推理强度" : "当前模型为极速直出型")
                        .font(.system(size: 10.5))
                        .foregroundStyle(currentSupportsThinking ? accent : DS.inkTertiary)
                }

                HStack(spacing: 7) {
                    ForEach(ThinkingEffort.allCases) { effort in
                        let selected = store.settings.aiThinkingEffort == effort
                        Button {
                            withAnimation(store.settings.dockAnimationStyle.microSpring) {
                                store.settings.aiThinkingEffort = effort
                                store.saveToDisk()
                            }
                        } label: {
                            VStack(alignment: .leading, spacing: 4) {
                                HStack {
                                    EffortSignalBars(
                                        effort: effort,
                                        activeColor: selected ? accent : DS.inkSecondary
                                    )
                                    Spacer()
                                    if selected {
                                        Image(systemName: "checkmark.circle.fill")
                                            .font(.system(size: 11))
                                            .foregroundStyle(accent)
                                    }
                                }
                                Text(effort.label)
                                    .font(.system(size: 12, weight: .bold))
                                    .foregroundStyle(selected ? accent : DS.inkPrimary)
                                Text(effort.shortDesc)
                                    .font(.system(size: 10))
                                    .foregroundStyle(DS.inkTertiary)
                            }
                            .padding(8.5)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(RoundedRectangle(cornerRadius: 10).fill(selected ? accent.opacity(isDarkGlass ? 0.22 : 0.13) : cardFill))
                            .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(selected ? accent.opacity(0.55) : Color.white.opacity(isDarkGlass ? 0.10 : 0.45), lineWidth: selected ? 1.3 : 1))
                        }
                        .buttonStyle(TactileButtonStyle(scale: 0.97))
                    }
                }
            }
            .padding(.horizontal, 14)
            .padding(.top, 12)

            Divider().opacity(0.35)

            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 7) {
                    HStack(spacing: 5) {
                        Image(systemName: "magnifyingglass")
                            .font(.system(size: 10.5))
                            .foregroundStyle(DS.inkTertiary)
                        TextField("搜索可用模型（\(store.settings.selectableModels.count) 个）…", text: $searchQuery)
                            .textFieldStyle(.plain)
                            .font(.system(size: 12))
                    }
                    .padding(.horizontal, 8)
                    .padding(.vertical, 5.5)
                    .background(RoundedRectangle(cornerRadius: 8).fill(cardFill))

                    Button {
                        withAnimation(store.settings.dockAnimationStyle.microSpring) {
                            onlyThinkingModels.toggle()
                        }
                    } label: {
                        Text("仅看思考")
                            .font(.system(size: 11, weight: onlyThinkingModels ? .semibold : .medium))
                            .foregroundStyle(onlyThinkingModels ? accent : DS.inkSecondary)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 5)
                            .background(Capsule().fill(onlyThinkingModels ? accent.opacity(0.18) : cardFill))
                    }
                    .buttonStyle(.plain)
                    .pointingHand()

                    Button {
                        fetchModelsNow()
                    } label: {
                        HStack(spacing: 4) {
                            if isFetching {
                                ProgressView().controlSize(.small)
                            } else {
                                Image(systemName: "arrow.triangle.2.circlepath")
                                    .font(.system(size: 10, weight: .semibold))
                            }
                            Text(isFetching ? "拉取中" : "拉取")
                        }
                    }
                    .buttonStyle(PillActionButtonStyle(foreground: accent, background: accent.opacity(0.15), border: accent.opacity(0.32)))
                    .disabled(isFetching)
                }
                .padding(.horizontal, 14)

                if let hint = fetchHint {
                    Text(hint)
                        .font(.system(size: 10.5, weight: .medium))
                        .foregroundStyle(DS.inkSecondary)
                        .padding(.horizontal, 14)
                }

                ScrollView {
                    if filteredModels.isEmpty {
                        VStack(spacing: 6) {
                            Text(store.settings.selectableModels.isEmpty ? "尚未从接口拉取可用模型" : "没有匹配的模型")
                                .font(.system(size: 12, weight: .medium))
                                .foregroundStyle(DS.inkSecondary)
                            if store.settings.selectableModels.isEmpty {
                                Text("点击右上角「拉取」获取当前接口真实可用的模型")
                                    .font(.system(size: 11))
                                    .foregroundStyle(DS.inkTertiary)
                            }
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 42)
                    } else {
                        LazyVStack(spacing: 4) {
                            ForEach(filteredModels, id: \.self) { modelId in
                                let isSelected = store.settings.aiModelName == modelId
                                let supports = AppSettings.modelSupportsThinking(modelId)
                                let supportsVision = AppSettings.modelSupportsVision(modelId)
                                Button {
                                    withAnimation(store.settings.dockAnimationStyle.morphSpring) {
                                        store.settings.aiModelName = modelId
                                        store.saveToDisk()
                                        ai.cavity = .none
                                        ai.panelMode = .quickCommand
                                    }
                                } label: {
                                    HStack(spacing: 8) {
                                        Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                                            .font(.system(size: 12))
                                            .foregroundStyle(isSelected ? accent : DS.inkTertiary.opacity(0.6))

                                        Text(modelId)
                                            .font(.system(size: 12, weight: isSelected ? .semibold : .regular, design: .monospaced))
                                            .foregroundStyle(isSelected ? accent : DS.inkPrimary)
                                            .lineLimit(1)

                                        Spacer()

                                        if supportsVision {
                                            Text("识图")
                                                .font(.system(size: 9.5, weight: .semibold))
                                                .foregroundStyle(DS.sage)
                                                .padding(.horizontal, 6)
                                                .padding(.vertical, 2)
                                                .background(Capsule().fill(DS.sage.opacity(0.15)))
                                        }

                                        if supports {
                                            Text("支持思考")
                                                .font(.system(size: 9.5, weight: .semibold))
                                                .foregroundStyle(accent)
                                                .padding(.horizontal, 6)
                                                .padding(.vertical, 2)
                                                .background(Capsule().fill(accent.opacity(0.15)))
                                        }
                                    }
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 6.5)
                                    .background(RoundedRectangle(cornerRadius: 8).fill(isSelected ? accent.opacity(isDarkGlass ? 0.20 : 0.12) : Color.clear))
                                    .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                                .pointingHand()
                            }
                        }
                        .padding(.horizontal, 12)
                        .padding(.bottom, 10)
                    }
                }
                .frame(height: 186)
            }
        }
    }

    private func fetchModelsNow() {
        isFetching = true
        fetchHint = nil
        Task {
            let res = await store.fetchAvailableModels()
            await MainActor.run {
                isFetching = false
                fetchHint = res.message
            }
        }
    }
}

// MARK: - Cavity 3: @ Context & Tool Lock Picker (Extensions + MCP + Projects + Documents)

private struct AIDockMentionCavity: View {
    @EnvironmentObject var store: AppStore
    @EnvironmentObject var ai: AIEngine
    @ObservedObject private var extensions = ExtensionManager.shared
    let isDarkGlass: Bool

    private var filteredExtensions: [LoadedExtension] {
        let q = ai.mentionQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        return extensions.allExtensions.filter { ext in
            guard extensions.isEnabled(ext, in: store) else { return false }
            if q.isEmpty { return true }
            return ext.manifest.name.localizedCaseInsensitiveContains(q)
                || ext.id.localizedCaseInsensitiveContains(q)
                || ext.manifest.commands.contains(where: { $0.title.localizedCaseInsensitiveContains(q) })
        }
    }

    private var filteredMCPServers: [MCPServerConfig] {
        let q = ai.mentionQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        return MCPClientManager.shared.enabledServers(in: store).filter { srv in
            if q.isEmpty { return true }
            return srv.name.localizedCaseInsensitiveContains(q)
                || srv.cachedTools.contains(where: { $0.name.localizedCaseInsensitiveContains(q) })
        }
    }

    private var filteredProjects: [Project] {
        let q = ai.mentionQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        return store.activeProjects.filter { q.isEmpty || $0.name.localizedCaseInsensitiveContains(q) }
    }

    private var filteredDocs: [MarkdownDocument] {
        let q = ai.mentionQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        return store.activeDocuments.filter { q.isEmpty || $0.title.localizedCaseInsensitiveContains(q) }
    }

    var body: some View {
        let cardFill = isDarkGlass ? Color.white.opacity(0.06) : Color.white.opacity(0.48)

        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 6) {
                Text("@")
                    .font(.system(size: 13, weight: .bold, design: .monospaced))
                    .foregroundStyle(DS.accent)
                Text("挂载上下文或锁定扩展 / MCP 工具（可多选）")
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(DS.inkPrimary)
                Spacer()
                if !ai.mentionQuery.isEmpty {
                    Text("筛选：\(ai.mentionQuery)")
                        .font(.system(size: 10.5, design: .monospaced))
                        .foregroundStyle(DS.aiIris)
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .background(Color.white.opacity(isDarkGlass ? 0.04 : 0.18))

            Divider().opacity(0.35)

            ScrollView {
                VStack(alignment: .leading, spacing: 10) {
                    if !filteredExtensions.isEmpty {
                        Text("锁定扩展（AI 优先调用）")
                            .font(.system(size: 10.5, weight: .bold))
                            .foregroundStyle(DS.inkTertiary)
                            .padding(.horizontal, 4)

                        VStack(spacing: 4) {
                            ForEach(filteredExtensions) { ext in
                                let mounted = ai.mountedExtensionIds.contains(ext.id)
                                Button {
                                    withAnimation(store.settings.dockAnimationStyle.morphSpring) {
                                        ai.toggleMountExtension(ext.id)
                                    }
                                } label: {
                                    HStack(spacing: 9) {
                                        Image(systemName: ext.manifest.icon)
                                            .font(.system(size: 11.5, weight: .semibold))
                                            .foregroundStyle(DS.sage)
                                            .frame(width: 18)
                                        VStack(alignment: .leading, spacing: 2) {
                                            HStack(spacing: 6) {
                                                Text(ext.manifest.name)
                                                    .font(.system(size: 12.5, weight: .semibold))
                                                    .foregroundStyle(DS.inkPrimary)
                                                Text(ext.isBuiltIn ? "内置" : "外部扩展")
                                                    .font(.system(size: 9.5, weight: .semibold))
                                                    .foregroundStyle(DS.sage)
                                                    .padding(.horizontal, 5)
                                                    .padding(.vertical, 1)
                                                    .background(Capsule().fill(DS.sage.opacity(0.14)))
                                            }
                                            Text(ext.manifest.commands.map(\.title).prefix(3).joined(separator: " · "))
                                                .font(.system(size: 10.5))
                                                .foregroundStyle(DS.inkSecondary)
                                                .lineLimit(1)
                                        }
                                        Spacer()
                                        Image(systemName: mounted ? "checkmark.circle.fill" : "plus.circle")
                                            .font(.system(size: 13))
                                            .foregroundStyle(mounted ? DS.sage : DS.inkTertiary)
                                    }
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 7)
                                    .background(RoundedRectangle(cornerRadius: 9).fill(mounted ? DS.sage.opacity(isDarkGlass ? 0.18 : 0.12) : cardFill))
                                    .overlay(RoundedRectangle(cornerRadius: 9).strokeBorder(mounted ? DS.sage.opacity(0.38) : Color.white.opacity(isDarkGlass ? 0.10 : 0.45), lineWidth: 1))
                                    .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                                .pointingHand()
                            }
                        }
                    }

                    if !filteredMCPServers.isEmpty {
                        Text("锁定 MCP 服务")
                            .font(.system(size: 10.5, weight: .bold))
                            .foregroundStyle(DS.inkTertiary)
                            .padding(.horizontal, 4)
                            .padding(.top, 2)

                        VStack(spacing: 4) {
                            ForEach(filteredMCPServers) { srv in
                                let mounted = ai.mountedMCPServerIds.contains(srv.id)
                                Button {
                                    withAnimation(store.settings.dockAnimationStyle.morphSpring) {
                                        ai.toggleMountMCPServer(srv.id)
                                    }
                                } label: {
                                    HStack(spacing: 9) {
                                        Image(systemName: "network")
                                            .font(.system(size: 11.5, weight: .semibold))
                                            .foregroundStyle(DS.aiIris)
                                            .frame(width: 18)
                                        VStack(alignment: .leading, spacing: 2) {
                                            HStack(spacing: 6) {
                                                Text(srv.name)
                                                    .font(.system(size: 12.5, weight: .semibold))
                                                    .foregroundStyle(DS.inkPrimary)
                                                Text("\(srv.cachedTools.count) 个工具")
                                                    .font(.system(size: 10))
                                                    .foregroundStyle(DS.inkTertiary)
                                            }
                                            if !srv.cachedTools.isEmpty {
                                                Text(srv.cachedTools.prefix(4).map(\.name).joined(separator: " · "))
                                                    .font(.system(size: 10.5, design: .monospaced))
                                                    .foregroundStyle(DS.inkSecondary)
                                                    .lineLimit(1)
                                            }
                                        }
                                        Spacer()
                                        Image(systemName: mounted ? "checkmark.circle.fill" : "plus.circle")
                                            .font(.system(size: 13))
                                            .foregroundStyle(mounted ? DS.aiIris : DS.inkTertiary)
                                    }
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 7)
                                    .background(RoundedRectangle(cornerRadius: 9).fill(mounted ? DS.aiIris.opacity(isDarkGlass ? 0.18 : 0.12) : cardFill))
                                    .overlay(RoundedRectangle(cornerRadius: 9).strokeBorder(mounted ? DS.aiIris.opacity(0.38) : Color.white.opacity(isDarkGlass ? 0.10 : 0.45), lineWidth: 1))
                                    .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                                .pointingHand()
                            }
                        }
                    }

                    if !filteredProjects.isEmpty {
                        Text("进行中的项目")
                            .font(.system(size: 10.5, weight: .bold))
                            .foregroundStyle(DS.inkTertiary)
                            .padding(.horizontal, 4)
                            .padding(.top, 2)

                        VStack(spacing: 4) {
                            ForEach(filteredProjects) { project in
                                let mounted = ai.mountedProjectIds.contains(project.id)
                                let stats = store.taskStats(for: project.id)
                                Button {
                                    withAnimation(store.settings.dockAnimationStyle.morphSpring) {
                                        ai.toggleMountProject(project.id)
                                    }
                                } label: {
                                    HStack(spacing: 9) {
                                        Circle().fill(project.color.color).frame(width: 8, height: 8)
                                        VStack(alignment: .leading, spacing: 2) {
                                            HStack(spacing: 6) {
                                                Text(project.name)
                                                    .font(.system(size: 12.5, weight: .semibold))
                                                    .foregroundStyle(DS.inkPrimary)
                                                Text("已完成 \(stats.done)/\(stats.total)")
                                                    .font(.system(size: 10.5))
                                                    .foregroundStyle(DS.inkTertiary)
                                            }
                                            if !project.resumeNote.isEmpty {
                                                Text(project.resumeNote)
                                                    .font(.system(size: 11))
                                                    .foregroundStyle(DS.inkSecondary)
                                                    .lineLimit(1)
                                            }
                                        }
                                        Spacer()
                                        Image(systemName: mounted ? "checkmark.circle.fill" : "plus.circle")
                                            .font(.system(size: 13))
                                            .foregroundStyle(mounted ? project.color.color : DS.inkTertiary)
                                    }
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 7.5)
                                    .background(RoundedRectangle(cornerRadius: 9).fill(mounted ? project.color.color.opacity(isDarkGlass ? 0.18 : 0.12) : cardFill))
                                    .overlay(RoundedRectangle(cornerRadius: 9).strokeBorder(mounted ? project.color.color.opacity(0.40) : Color.white.opacity(isDarkGlass ? 0.10 : 0.45), lineWidth: 1))
                                    .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                                .pointingHand()
                            }
                        }
                    }

                    if !filteredDocs.isEmpty {
                        Text("Markdown 文档")
                            .font(.system(size: 10.5, weight: .bold))
                            .foregroundStyle(DS.inkTertiary)
                            .padding(.horizontal, 4)
                            .padding(.top, 2)

                        VStack(spacing: 4) {
                            ForEach(filteredDocs) { doc in
                                let mounted = ai.mountedDocumentIds.contains(doc.id)
                                Button {
                                    withAnimation(store.settings.dockAnimationStyle.morphSpring) {
                                        ai.toggleMountDocument(doc.id)
                                    }
                                } label: {
                                    HStack(spacing: 9) {
                                        Image(systemName: "doc.text.fill")
                                            .font(.system(size: 11.5))
                                            .foregroundStyle(DS.accent)
                                        VStack(alignment: .leading, spacing: 2) {
                                            Text(doc.title)
                                                .font(.system(size: 12.5, weight: .semibold))
                                                .foregroundStyle(DS.inkPrimary)
                                            Text(doc.excerpt)
                                                .font(.system(size: 11))
                                                .foregroundStyle(DS.inkSecondary)
                                                .lineLimit(1)
                                        }
                                        Spacer()
                                        Image(systemName: mounted ? "checkmark.circle.fill" : "plus.circle")
                                            .font(.system(size: 13))
                                            .foregroundStyle(mounted ? DS.accent : DS.inkTertiary)
                                    }
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 7.5)
                                    .background(RoundedRectangle(cornerRadius: 9).fill(mounted ? DS.accent.opacity(0.16) : cardFill))
                                    .overlay(RoundedRectangle(cornerRadius: 9).strokeBorder(mounted ? DS.accent.opacity(0.38) : Color.white.opacity(isDarkGlass ? 0.10 : 0.45), lineWidth: 1))
                                    .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                                .pointingHand()
                            }
                        }
                    }

                    if filteredExtensions.isEmpty && filteredMCPServers.isEmpty && filteredProjects.isEmpty && filteredDocs.isEmpty {
                        Text("没有找到匹配「\(ai.mentionQuery)」的扩展、MCP、项目或文档")
                            .font(.system(size: 12))
                            .foregroundStyle(DS.inkTertiary)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 32)
                    }
                }
                .padding(12)
            }
            .frame(height: 296)
        }
    }
}

// MARK: - Cavity 4: Inline / Slash Command Palette

private struct AIDockSlashCavity: View {
    @EnvironmentObject var store: AppStore
    @EnvironmentObject var ai: AIEngine
    let isDarkGlass: Bool

    private struct SlashItem: Identifiable {
        let id: String
        let icon: String
        let title: String
        let desc: String
    }

    private let allItems: [SlashItem] = [
        SlashItem(id: "/compact", icon: "arrow.triangle.2.circlepath.circle.fill", title: "/compact", desc: "压缩早期对话为结构化记忆，释放上下文空间（支持 /compact 重点）"),
        SlashItem(id: "/context", icon: "gauge.with.dots.needle.67percent", title: "/context", desc: "查看上下文 4 段占用仪表盘、自定义 8K–2M 上限与自动压缩阈值"),
        SlashItem(id: "/screen", icon: "viewfinder", title: "/screen", desc: "框选屏幕截图直接问 AI（多模态原图 + 离线 OCR 自动降级）"),
        SlashItem(id: "/ocr", icon: "text.viewfinder", title: "/ocr", desc: "框选屏幕离线提字并复制到剪贴板（macOS 原生 Vision）"),
        SlashItem(id: "/pin", icon: "pin.fill", title: "/pin", desc: "框选屏幕区域钉在桌面上方悬浮对照（支持多张钉图）"),
        SlashItem(id: "/weekly", icon: "calendar.badge.clock", title: "/weekly", desc: "汇总近 7 天项目进展、已完成任务与灵感，生成周报"),
        SlashItem(id: "/followup", icon: "bell.badge", title: "/followup", desc: "盘点今日待跟进与阻塞任务"),
        SlashItem(id: "/idea", icon: "lightbulb", title: "/idea", desc: "把随手灵感整理并记入本地想法库"),
        SlashItem(id: "/model", icon: "cpu", title: "/model", desc: "切换第三方可用模型与 4 档思考强度"),
        SlashItem(id: "/sessions", icon: "clock.arrow.circlepath", title: "/sessions", desc: "打开历史会话与受保护的 24h 临时草稿"),
        SlashItem(id: "/save", icon: "bookmark.fill", title: "/save", desc: "将当前临时对话归档保存为永久会话")
    ]

    private var filtered: [SlashItem] {
        let q = ai.inputText.trimmingCharacters(in: .whitespaces).lowercased()
        if q.isEmpty || q == "/" { return allItems }
        return allItems.filter { $0.id.contains(q) || $0.desc.contains(q) }
    }

    var body: some View {
        let accent = store.settings.dockAuroraTheme.primaryAccent
        VStack(alignment: .leading, spacing: 4) {
            Text("快捷动作（输入 / 直达）")
                .font(.system(size: 10.5, weight: .bold))
                .foregroundStyle(DS.inkTertiary)
                .padding(.horizontal, 14)
                .padding(.top, 10)

            ScrollView {
                VStack(alignment: .leading, spacing: 2) {
                    ForEach(filtered) { item in
                        Button {
                            withAnimation(store.settings.dockAnimationStyle.morphSpring) {
                                ai.executeSlashCommand(item.id, store: store)
                            }
                        } label: {
                            HStack(spacing: 10) {
                                Image(systemName: item.icon)
                                    .font(.system(size: 12, weight: .semibold))
                                    .foregroundStyle(accent)
                                    .frame(width: 24, height: 24)
                                    .background(RoundedRectangle(cornerRadius: 6).fill(accent.opacity(0.16)))
                                Text(item.title)
                                    .font(.system(size: 12.5, weight: .bold, design: .monospaced))
                                    .foregroundStyle(DS.inkPrimary)
                                Text(item.desc)
                                    .font(.system(size: 11.5))
                                    .foregroundStyle(DS.inkSecondary)
                                    .lineLimit(1)
                                Spacer()
                            }
                            .padding(.horizontal, 12)
                            .padding(.vertical, 7.5)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .pointingHand()
                    }
                }
                .padding(.bottom, 8)
            }
        }
        .frame(height: 268, alignment: .top)
    }
}

// MARK: - Cavity 4.5: Agent Context Window Inspector, Budget Picker & /compact Console

private struct AIDockContextCavity: View {
    @EnvironmentObject var store: AppStore
    @EnvironmentObject var ai: AIEngine
    let isDarkGlass: Bool

    @State private var customBudgetInput: String = ""
    @State private var budgetValidationHint: String? = nil
    @State private var compactFocusNote: String = ""
    @State private var isMemoryPreviewExpanded: Bool = false

    private let thresholds = [80, 85, 90, 95]

    private var breakdown: ContextUsageBreakdown {
        ai.contextBreakdown
    }

    private var activeMemory: String {
        ai.activeCompactedMemory(in: store).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var canCompactNow: Bool {
        let msgs = ai.activeMessages(in: store)
        let start = msgs.lastIndex(where: { $0.isContextDivider }).map { min(msgs.count, $0 + 1) } ?? 0
        let count = msgs[start...].filter { !$0.isStreaming && $0.role != .systemSummary }.count
        return !ai.isCompactingContext && count >= 2
    }

    private func applyCustomBudget() {
        let trimmed = customBudgetInput.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        if let parsed = ContextBudgetParser.parse(trimmed) {
            ai.updateContextBudget(parsed, store: store)
            budgetValidationHint = "已设为 \(ContextBudgetParser.formatCompact(parsed)) tokens"
            customBudgetInput = ""
        } else {
            budgetValidationHint = "格式支持 32K / 256K / 1M / 1.5M 或数字（8K–2M）"
        }
    }

    var body: some View {
        let theme = store.settings.dockAuroraTheme
        let bd = breakdown
        let pct = bd.usagePercent
        let statusTint: Color = pct >= bd.thresholdPercent ? DS.danger : (pct >= 70 ? DS.warmAmber : theme.primaryAccent)
        let cardFill = isDarkGlass ? Color.white.opacity(0.055) : Color.black.opacity(0.032)
        let cardBorder = isDarkGlass ? Color.white.opacity(0.10) : Color.black.opacity(0.065)

        VStack(spacing: 0) {
            // Header
            HStack(spacing: 8) {
                Image(systemName: "gauge.with.dots.needle.67percent")
                    .font(.system(size: 12.5, weight: .bold))
                    .foregroundStyle(statusTint)
                Text("上下文窗口 & 记忆压缩")
                    .font(.system(size: 12.5, weight: .bold))
                    .foregroundStyle(DS.inkPrimary)

                Text("\(ContextBudgetParser.formatCompact(bd.totalTokens)) / \(ContextBudgetParser.formatCompact(bd.budgetTokens)) · \(pct)%")
                    .font(.system(size: 10.5, weight: .bold, design: .monospaced))
                    .foregroundStyle(statusTint)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 2.5)
                    .background(Capsule().fill(statusTint.opacity(isDarkGlass ? 0.22 : 0.12)))

                Spacer()

                if !ai.activeMessages(in: store).isEmpty {
                    Button {
                        withAnimation(store.settings.dockAnimationStyle.morphSpring) {
                            ai.setCavity(.chat)
                        }
                    } label: {
                        HStack(spacing: 3) {
                            Image(systemName: "bubble.left.and.bubble.right")
                                .font(.system(size: 10, weight: .semibold))
                            Text("返回对话")
                                .font(.system(size: 11, weight: .semibold))
                        }
                        .foregroundStyle(DS.inkSecondary)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3.5)
                        .background(Capsule().fill(cardFill))
                    }
                    .buttonStyle(.plain)
                    .pointingHand()
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 9)
            .background(Color.white.opacity(isDarkGlass ? 0.04 : 0.16))

            Divider().opacity(0.32)

            ScrollView {
                VStack(alignment: .leading, spacing: 11) {
                    // 1. 4-Segment Stacked Usage Bar + Auto-Compact Threshold Marker
                    VStack(alignment: .leading, spacing: 7) {
                        GeometryReader { geo in
                            let w = max(1, geo.size.width)
                            let budget = Double(max(1, bd.budgetTokens))
                            let sysW = CGFloat(min(1.0, Double(bd.systemTokens) / budget)) * w
                            let sumW = CGFloat(min(1.0, Double(bd.summaryTokens) / budget)) * w
                            let histW = CGFloat(min(1.0, Double(bd.historyTokens) / budget)) * w
                            let mntW = CGFloat(min(1.0, Double(bd.mountedTokens) / budget)) * w
                            let tickX = CGFloat(Double(bd.thresholdPercent) / 100.0) * w

                            ZStack(alignment: .leading) {
                                Capsule(style: .continuous)
                                    .fill(isDarkGlass ? Color.white.opacity(0.08) : Color.black.opacity(0.07))
                                    .frame(height: 8)

                                HStack(spacing: 0.8) {
                                    if bd.systemTokens > 0 {
                                        Rectangle().fill(DS.aiIris).frame(width: max(3, sysW), height: 8)
                                    }
                                    if bd.summaryTokens > 0 {
                                        Rectangle().fill(DS.sage).frame(width: max(3, sumW), height: 8)
                                    }
                                    if bd.historyTokens > 0 {
                                        Rectangle().fill(DS.warmAmber).frame(width: max(3, histW), height: 8)
                                    }
                                    if bd.mountedTokens > 0 {
                                        Rectangle().fill(Color(hex: 0xEC4899)).frame(width: max(3, mntW), height: 8)
                                    }
                                    Spacer(minLength: 0)
                                }
                                .frame(width: w, height: 8)
                                .clipShape(Capsule(style: .continuous))

                                // Auto-compact threshold indicator tick
                                if store.settings.autoContextCompression {
                                    Rectangle()
                                        .fill(DS.danger.opacity(0.85))
                                        .frame(width: 1.5, height: 13)
                                        .offset(x: min(w - 2, max(0, tickX - 0.75)))
                                }
                            }
                        }
                        .frame(height: 13)

                        // 4-Segment Legend Row
                        HStack(spacing: 10) {
                            contextSegmentChip(color: DS.aiIris, label: "系统提示", tokens: bd.systemTokens)
                            contextSegmentChip(color: DS.sage, label: "压缩记忆", tokens: bd.summaryTokens)
                            contextSegmentChip(color: DS.warmAmber, label: "对话历史", tokens: bd.historyTokens)
                            contextSegmentChip(color: Color(hex: 0xEC4899), label: "@挂载/附件", tokens: bd.mountedTokens)
                            Spacer(minLength: 0)
                        }
                    }
                    .padding(10)
                    .background(RoundedRectangle(cornerRadius: 11, style: .continuous).fill(cardFill))
                    .overlay(RoundedRectangle(cornerRadius: 11, style: .continuous).strokeBorder(cardBorder, lineWidth: 0.8))

                    // 2. Context Budget Presets (32K - 1M) + Custom Input (8K - 2M)
                    VStack(alignment: .leading, spacing: 7) {
                        HStack {
                            Text("上下文窗口上限（支持 8K – 2M 自定义）")
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundStyle(DS.inkSecondary)
                            Spacer()
                            Text("当前：\(ContextBudgetParser.formatCompact(store.settings.contextBudgetTokens))")
                                .font(.system(size: 10.5, weight: .bold, design: .monospaced))
                                .foregroundStyle(theme.primaryAccent)
                        }

                        HStack(spacing: 5) {
                            ForEach(ContextBudgetParser.quickPresets, id: \.tokens) { preset in
                                let active = store.settings.contextBudgetTokens == preset.tokens
                                Button {
                                    ai.updateContextBudget(preset.tokens, store: store)
                                    budgetValidationHint = nil
                                } label: {
                                    Text(preset.label)
                                        .font(.system(size: 11, weight: active ? .bold : .semibold, design: .monospaced))
                                        .foregroundStyle(active ? .white : DS.inkPrimary)
                                        .padding(.horizontal, 9)
                                        .padding(.vertical, 4.5)
                                        .background(
                                            Capsule().fill(active ? theme.primaryAccent : (isDarkGlass ? Color.white.opacity(0.08) : Color.black.opacity(0.05)))
                                        )
                                }
                                .buttonStyle(.plain)
                                .pointingHand()
                            }

                            Spacer(minLength: 4)

                            HStack(spacing: 4) {
                                TextField("自定义如 256K", text: $customBudgetInput)
                                    .textFieldStyle(.plain)
                                    .font(.system(size: 11, design: .monospaced))
                                    .frame(width: 96)
                                    .padding(.horizontal, 7)
                                    .padding(.vertical, 4)
                                    .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(isDarkGlass ? Color.white.opacity(0.07) : Color.white.opacity(0.82)))
                                    .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous).strokeBorder(cardBorder, lineWidth: 0.8))
                                    .onSubmit { applyCustomBudget() }

                                Button("应用") { applyCustomBudget() }
                                    .font(.system(size: 10.5, weight: .semibold))
                                    .foregroundStyle(theme.primaryAccent)
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 4)
                                    .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(theme.primaryAccent.opacity(isDarkGlass ? 0.20 : 0.12)))
                                    .buttonStyle(.plain)
                                    .pointingHand()
                            }
                        }

                        if let hint = budgetValidationHint {
                            Text(hint)
                                .font(.system(size: 10))
                                .foregroundStyle(DS.inkTertiary)
                        }
                    }
                    .padding(10)
                    .background(RoundedRectangle(cornerRadius: 11, style: .continuous).fill(cardFill))
                    .overlay(RoundedRectangle(cornerRadius: 11, style: .continuous).strokeBorder(cardBorder, lineWidth: 0.8))

                    // 3. Auto-Compact Threshold & Switch
                    HStack(spacing: 8) {
                        Toggle(isOn: Binding(
                            get: { store.settings.autoContextCompression },
                            set: { newVal in
                                store.settings.autoContextCompression = newVal
                                store.saveToDisk()
                                ai.recalculateContextUsage(store: store)
                            }
                        )) {
                            VStack(alignment: .leading, spacing: 1) {
                                Text("达到阈值自动压缩")
                                    .font(.system(size: 11.5, weight: .semibold))
                                    .foregroundStyle(DS.inkPrimary)
                                Text("保留最近原文，用当前模型提炼早期结构化记忆")
                                    .font(.system(size: 10))
                                    .foregroundStyle(DS.inkTertiary)
                            }
                        }
                        .toggleStyle(.switch)
                        .controlSize(.mini)

                        Spacer(minLength: 6)

                        HStack(spacing: 4) {
                            ForEach(thresholds, id: \.self) { t in
                                let sel = store.settings.autoCompactThresholdPercent == t
                                Button {
                                    ai.updateAutoCompactThreshold(t, store: store)
                                } label: {
                                    Text("\(t)%")
                                        .font(.system(size: 10.5, weight: sel ? .bold : .medium, design: .monospaced))
                                        .foregroundStyle(sel ? .white : DS.inkSecondary)
                                        .padding(.horizontal, 7)
                                        .padding(.vertical, 3.5)
                                        .background(Capsule().fill(sel ? DS.warmAmber : (isDarkGlass ? Color.white.opacity(0.08) : Color.black.opacity(0.05))))
                                }
                                .buttonStyle(.plain)
                                .pointingHand()
                            }
                        }
                        .opacity(store.settings.autoContextCompression ? 1.0 : 0.45)
                        .disabled(!store.settings.autoContextCompression)
                    }
                    .padding(10)
                    .background(RoundedRectangle(cornerRadius: 11, style: .continuous).fill(cardFill))
                    .overlay(RoundedRectangle(cornerRadius: 11, style: .continuous).strokeBorder(cardBorder, lineWidth: 0.8))

                    // 4. Current Persisted Compacted Memory Preview (if any)
                    if !activeMemory.isEmpty {
                        VStack(alignment: .leading, spacing: 6) {
                            HStack {
                                Button {
                                    withAnimation(.easeOut(duration: 0.16)) {
                                        isMemoryPreviewExpanded.toggle()
                                    }
                                } label: {
                                    HStack(spacing: 5) {
                                        Image(systemName: isMemoryPreviewExpanded ? "chevron.down" : "chevron.right")
                                            .font(.system(size: 9.5, weight: .bold))
                                        Image(systemName: "brain.head.profile")
                                            .font(.system(size: 11, weight: .semibold))
                                        Text("已持久化压缩记忆（\(ContextBudgetParser.formatCompact(bd.summaryTokens)) tok）")
                                            .font(.system(size: 11, weight: .semibold))
                                    }
                                    .foregroundStyle(DS.sage)
                                }
                                .buttonStyle(.plain)
                                .pointingHand()

                                Spacer()

                                Button("清空摘要") {
                                    ai.setActiveCompactedMemory("", sessionId: ai.activeSessionId, store: store)
                                    ai.recalculateContextUsage(store: store)
                                }
                                .font(.system(size: 10, weight: .medium))
                                .foregroundStyle(DS.inkTertiary)
                                .buttonStyle(.plain)
                                .pointingHand()
                            }

                            if isMemoryPreviewExpanded {
                                Text(activeMemory)
                                    .font(.system(size: 11))
                                    .foregroundStyle(DS.inkSecondary)
                                    .textSelection(.enabled)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .padding(8)
                                    .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(isDarkGlass ? Color.black.opacity(0.20) : Color.white.opacity(0.65)))
                            }
                        }
                        .padding(10)
                        .background(RoundedRectangle(cornerRadius: 11, style: .continuous).fill(DS.sage.opacity(isDarkGlass ? 0.12 : 0.08)))
                        .overlay(RoundedRectangle(cornerRadius: 11, style: .continuous).strokeBorder(DS.sage.opacity(0.28), lineWidth: 0.8))
                    }

                    // 5. One-Click /compact Action Bar with Optional Focus Note
                    HStack(spacing: 8) {
                        TextField("可选保留重点（等同 /compact 重点）…", text: $compactFocusNote)
                            .textFieldStyle(.plain)
                            .font(.system(size: 11.5))
                            .padding(.horizontal, 9)
                            .padding(.vertical, 6)
                            .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(isDarkGlass ? Color.white.opacity(0.07) : Color.white.opacity(0.84)))
                            .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(cardBorder, lineWidth: 0.8))

                        Button {
                            let focus = compactFocusNote.trimmingCharacters(in: .whitespacesAndNewlines)
                            compactFocusNote = ""
                            withAnimation(store.settings.dockAnimationStyle.morphSpring) {
                                ai.setCavity(.chat)
                            }
                            Task { @MainActor in
                                await ai.compactCurrentContext(store: store, isAutomatic: false, focusNote: focus.isEmpty ? nil : focus)
                            }
                        } label: {
                            HStack(spacing: 5) {
                                Image(systemName: "arrow.triangle.2.circlepath")
                                    .font(.system(size: 11, weight: .bold))
                                Text(ai.isCompactingContext ? "压缩中…" : "立即压缩 (/compact)")
                                    .font(.system(size: 11.5, weight: .semibold))
                            }
                            .foregroundStyle(.white)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 6.5)
                            .background(Capsule().fill(canCompactNow ? theme.primaryAccent : DS.inkTertiary.opacity(0.45)))
                        }
                        .buttonStyle(.plain)
                        .disabled(!canCompactNow)
                        .pointingHand()
                    }
                }
                .padding(12)
            }
            .frame(height: 296)
        }
        .onAppear {
            ai.recalculateContextUsage(store: store)
        }
    }

    private func contextSegmentChip(color: Color, label: String, tokens: Int) -> some View {
        HStack(spacing: 4) {
            Circle().fill(color).frame(width: 6, height: 6)
            Text(label)
                .font(.system(size: 10, weight: .medium))
                .foregroundStyle(DS.inkTertiary)
            Text(ContextBudgetParser.formatCompact(tokens))
                .font(.system(size: 10, weight: .bold, design: .monospaced))
                .foregroundStyle(DS.inkPrimary)
        }
    }
}

// MARK: - Cavity 5: Streaming Markdown Chat Cavity (Moving 2px Stream Beam!)

private struct AIDockChatCavity: View {
    @EnvironmentObject var store: AppStore
    @EnvironmentObject var ai: AIEngine

    let isDarkGlass: Bool
    var onClose: (() -> Void)? = nil

    private var activeSession: SavedAISession? {
        ai.activeSession(in: store)
    }

    private var msgs: [AIMessage] {
        ai.activeMessages(in: store)
    }

    private var isThinking: Bool {
        ai.isCurrentlyStreaming(in: store)
    }

    private var webMessagePayloads: [AIChatWebMessagePayload] {
        msgs.map { msg in
            AIChatWebMessagePayload(
                id: msg.id.uuidString,
                role: msg.role.rawValue,
                content: msg.content,
                reasoningContent: msg.reasoningContent,
                isStreaming: msg.isStreaming,
                isContextDivider: msg.isContextDivider,
                modelName: msg.modelName,
                effortLabel: msg.effortLabel,
                mentionNames: msg.mentionNames,
                attachmentSummary: msg.attachmentSummary,
                executedActionsSummary: msg.executedActionsSummary,
                parsedDateBadge: msg.parsedDateBadge,
                transactionId: msg.transactionId?.uuidString,
                canUndoTransaction: msg.transactionId.map { store.canRollbackTransaction($0) } ?? false
            )
        }
    }

    var body: some View {
        let theme = store.settings.dockAuroraTheme

        VStack(spacing: 0) {
            HStack(spacing: 8) {
                if let session = activeSession {
                    Circle().fill(session.category.color).frame(width: 7, height: 7)
                    Text(session.title)
                        .font(.system(size: 12, weight: .bold))
                        .foregroundStyle(DS.inkPrimary)
                        .lineLimit(1)
                    Text(session.category.label)
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(session.category.color)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(Capsule().fill(session.category.color.opacity(0.14)))
                } else {
                    Text(store.settings.aiModelName)
                        .font(.system(size: 10.5, weight: .semibold, design: .monospaced))
                        .foregroundStyle(theme.primaryAccent)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 2.5)
                        .background(Capsule().fill(theme.primaryAccent.opacity(0.15)))
                }

                if store.settings.aiFullAccessEnabled {
                    HStack(spacing: 3) {
                        Image(systemName: "bolt.shield.fill")
                            .font(.system(size: 9.5, weight: .bold))
                        Text("全权模式")
                            .font(.system(size: 10, weight: .bold))
                    }
                    .foregroundStyle(DS.warmAmber)
                    .padding(.horizontal, 6.5)
                    .padding(.vertical, 2.5)
                    .background(Capsule().fill(DS.warmAmberSoft.opacity(isDarkGlass ? 0.25 : 0.85)))
                    .overlay(Capsule().strokeBorder(DS.warmAmberBorder, lineWidth: 0.8))
                    .help("已手动开启完全控制权限：AI 可直接操作全库数据与应用设置（所有操作均支持一键原子撤销）")
                }

                if isThinking {
                    StreamingWaveBadge(tint: theme.primaryAccent)
                }

                Spacer()

                if let session = activeSession {
                    Button {
                        withAnimation(store.settings.dockAnimationStyle.morphSpring) {
                            ai.exitSavedSessionToEphemeral()
                        }
                    } label: {
                        Text("退出会话")
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(DS.inkSecondary)
                    }
                    .buttonStyle(.plain)
                    .pointingHand()
                    .help("退出当前老会话，回到干净临时对话")

                    Button {
                        withAnimation(store.settings.dockAnimationStyle.morphSpring) {
                            ai.deleteSavedSession(session.id, store: store)
                        }
                    } label: {
                        HStack(spacing: 3) {
                            Image(systemName: "trash")
                                .font(.system(size: 10))
                            Text("删除")
                                .font(.system(size: 11, weight: .medium))
                        }
                        .foregroundStyle(DS.inkTertiary)
                    }
                    .buttonStyle(.plain)
                    .pointingHand()
                } else if !msgs.isEmpty {
                    Button {
                        withAnimation(store.settings.dockAnimationStyle.microSpring) {
                            ai.beginSaveTempFlow()
                        }
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: "sparkles")
                                .font(.system(size: 9.5, weight: .bold))
                            Text("存为会话")
                                .font(.system(size: 11, weight: .semibold))
                        }
                        .foregroundStyle(theme.primaryAccent)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3.5)
                        .background(Capsule().fill(theme.primaryAccent.opacity(0.15)))
                    }
                    .buttonStyle(.plain)
                    .pointingHand()

                    Button {
                        withAnimation(store.settings.dockAnimationStyle.morphSpring) {
                            ai.clearTempChat(store: store)
                        }
                    } label: {
                        Text("清空")
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(DS.inkTertiary)
                    }
                    .buttonStyle(.plain)
                    .pointingHand()
                }

                // Compact Collapse & Close Controls in Top-Right Chat Header
                Button {
                    withAnimation(store.settings.dockAnimationStyle.morphSpring) {
                        ai.toggleChatCavity(store: store)
                    }
                } label: {
                    Image(systemName: "chevron.down")
                        .font(.system(size: 9.5, weight: .bold))
                        .foregroundStyle(DS.inkSecondary)
                        .frame(width: 22, height: 22)
                        .background(Circle().fill(isDarkGlass ? Color.white.opacity(0.08) : Color.black.opacity(0.05)))
                }
                .buttonStyle(TactileButtonStyle(scale: 0.90))
                .help("收起对话内容")

                if let onClose {
                    Button(action: onClose) {
                        Image(systemName: "xmark")
                            .font(.system(size: 9, weight: .bold))
                            .foregroundStyle(DS.inkTertiary)
                            .frame(width: 22, height: 22)
                            .background(Circle().fill(isDarkGlass ? Color.white.opacity(0.08) : Color.black.opacity(0.05)))
                    }
                    .buttonStyle(TactileButtonStyle(scale: 0.90))
                    .help("关闭 AI 浮窗")
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 8.5)
            .background(Color.white.opacity(isDarkGlass ? 0.04 : 0.18))

            // 2px Gliding Liquid Stream Beam (Isolated TimelineView leaf!)
            if (isThinking || ai.isCompactingContext) && store.settings.dockStreamBeamEnabled {
                LiquidStreamBeam(theme: theme)
            } else {
                Divider().opacity(0.35)
            }

            if ai.isCompactingContext {
                HStack(spacing: 8) {
                    ProgressView()
                        .controlSize(.mini)
                        .scaleEffect(0.76)
                    Text(ai.compactingStatusText.isEmpty ? "正在压缩早期对话上下文…" : ai.compactingStatusText)
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(DS.sage)
                        .lineLimit(1)
                    Spacer()
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 6.5)
                .background(DS.sage.opacity(isDarkGlass ? 0.16 : 0.10))
                .overlay(alignment: .bottom) { Divider().opacity(0.3) }
            }

            if ai.isRenamingSave {
                HStack(spacing: 7) {
                    TextField("输入会话标题…", text: $ai.saveDraftTitle)
                        .textFieldStyle(.plain)
                        .font(.system(size: 12))
                        .padding(.horizontal, 8)
                        .padding(.vertical, 5)
                        .background(RoundedRectangle(cornerRadius: 7).fill(DS.surface.opacity(0.75)))
                        .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(theme.primaryAccent.opacity(0.4), lineWidth: 1))
                        .onSubmit { ai.confirmSaveTempAsSession(store: store) }

                    ForEach(AISessionCategory.allCases) { cat in
                        let sel = ai.saveDraftCategory == cat
                        Button(cat.label) {
                            ai.saveDraftCategory = cat
                        }
                        .font(.system(size: 11, weight: sel ? .bold : .medium))
                        .foregroundStyle(sel ? .white : cat.color)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(Capsule().fill(sel ? cat.color : cat.color.opacity(0.14)))
                        .buttonStyle(.plain)
                        .pointingHand()
                    }

                    Button("保存") {
                        ai.confirmSaveTempAsSession(store: store)
                    }
                    .buttonStyle(PillActionButtonStyle(foreground: .white, background: theme.primaryAccent, border: .clear))

                    Button("取消") {
                        withAnimation(store.settings.dockAnimationStyle.microSpring) { ai.isRenamingSave = false }
                    }
                    .buttonStyle(PillActionButtonStyle())
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .background(theme.primaryAccent.opacity(0.12))
                .overlay(alignment: .bottom) { Divider().opacity(0.35) }
            }

            // Native transparent WebKit chat transcript:
            // Runs 100% of Markdown parsing, real CSS table layout, syntax highlighting, and incremental
            // block-level streaming DOM updates in WebKit's dedicated GPU WebContent process (0ms MainActor cost!)
            AIChatTranscriptWebView(
                messages: webMessagePayloads,
                liveStream: ai.liveStream,
                isDarkGlass: isDarkGlass,
                accentHex: theme.primaryAccentHex,
                onUndoTransaction: { txId in
                    _ = store.rollbackTransaction(txId)
                },
                onEscapePressed: {
                    withAnimation(store.settings.dockAnimationStyle.morphSpring) {
                        ai.handleEscape(store: store)
                    }
                    if ai.panelMode == .collapsed {
                        GlobalOverlayController.shared.hideAIPanel()
                    }
                }
            )
            .frame(height: chatScrollHeight)

            if ai.phase == .awaitingConfirmation && !ai.pendingProposal.isEmpty {
                compactConfirmationCard
            }
        }
    }

    private var chatScrollHeight: CGFloat {
        var h: CGFloat = ai.phase == .awaitingConfirmation ? 216 : 316
        if ai.isRenamingSave { h -= 44 }
        return h
    }

    private var compactConfirmationCard: some View {
        let hasLocalMCP = ai.pendingProposal.contains {
            if case .addMCPServer = $0.action { return true }
            return false
        }
        return VStack(alignment: .leading, spacing: 8) {
            HStack {
                Image(systemName: hasLocalMCP ? "terminal.fill" : "shield.lefthalf.filled.badge.checkmark")
                    .foregroundStyle(DS.warmAmber)
                Text(ai.pendingProposalTitle)
                    .font(.system(size: 12, weight: .bold))
                    .foregroundStyle(DS.inkPrimary)
                Spacer()
                Text(hasLocalMCP ? "本地命令授权" : "安全确认")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(hasLocalMCP ? DS.warmAmber : DS.sage)
            }

            ForEach(ai.pendingProposal.indices, id: \.self) { idx in
                let item = ai.pendingProposal[idx]
                HStack(alignment: .top, spacing: 7) {
                    Image(systemName: item.isSelected ? "checkmark.square.fill" : "square")
                        .foregroundStyle(item.isSelected ? DS.warmAmber : DS.inkTertiary)
                        .padding(.top, 1.5)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(item.summary)
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(DS.inkPrimary)
                        if !item.detail.isEmpty {
                            Text(item.detail)
                                .font(.system(size: 10.5))
                                .foregroundStyle(DS.inkTertiary)
                                .lineLimit(2)
                        }
                    }
                    Spacer()
                }
                .contentShape(Rectangle())
                .pointingHand()
                .onTapGesture { ai.pendingProposal[idx].isSelected.toggle() }
            }

            HStack {
                Button("取消") { ai.cancelProposal() }
                    .buttonStyle(PillActionButtonStyle())
                Spacer()
                Button("确认执行") { ai.confirmPendingProposal(store: store) }
                    .buttonStyle(PillActionButtonStyle(foreground: .white, background: DS.warmAmber, border: .clear))
            }
        }
        .padding(12)
        .background(DS.warmAmberSoft.opacity(0.42))
        .overlay(alignment: .top) { Divider() }
    }
}

/// Isolated scroll-anchor leaf so throttled streaming scroll ticks NEVER re-render `AIDockChatCavity`
/// or any settled message bubble!
private struct LiveScrollFollowAnchor: View {
    @ObservedObject var liveStream: AIStreamLiveBuffer
    let settledFingerprint: String
    let proxy: ScrollViewProxy

    var body: some View {
        Color.clear
            .frame(height: 2)
            .id("bottom-anchor")
            .onChange(of: liveStream.scrollTick) { _, _ in
                proxy.scrollTo("bottom-anchor", anchor: .bottom)
            }
            .onChange(of: settledFingerprint) { _, _ in
                DispatchQueue.main.async {
                    proxy.scrollTo("bottom-anchor", anchor: .bottom)
                }
            }
    }
}

/// Isolated live-streaming assistant bubble that observes ONLY `AIStreamLiveBuffer`!
/// During streaming, ONLY this single view re-renders while the rest of Looma stays 100% idle.
private struct LiveStreamingAIMessageBubble: View {
    @ObservedObject var liveStream: AIStreamLiveBuffer
    let baseMessage: AIMessage
    let isDarkGlass: Bool
    let accent: Color

    @State private var showReasoning: Bool = false

    private var activeContent: String {
        if liveStream.streamingMessageId == baseMessage.id {
            return liveStream.visibleContent
        }
        return baseMessage.content
    }

    private var activeReasoning: String {
        if liveStream.streamingMessageId == baseMessage.id {
            return liveStream.reasoningContent
        }
        return baseMessage.reasoningContent
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if !activeReasoning.isEmpty {
                VStack(alignment: .leading, spacing: 5) {
                    Button {
                        withAnimation(DS.springSnappy) { showReasoning.toggle() }
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: "brain.head.profile")
                                .font(.system(size: 10.5))
                            Text(activeContent.isEmpty ? "正在深度思考…" : "深度思考过程（\(activeReasoning.count) 字）")
                                .font(.system(size: 11, weight: .semibold))
                            Spacer()
                            Image(systemName: showReasoning ? "chevron.up" : "chevron.down")
                                .font(.system(size: 9, weight: .bold))
                        }
                        .foregroundStyle(accent)
                    }
                    .buttonStyle(.plain)
                    .pointingHand()

                    if showReasoning || activeContent.isEmpty {
                        Text(activeReasoning)
                            .font(.system(size: 11.5))
                            .foregroundStyle(isDarkGlass ? Color(hex: 0xCBD5E1) : DS.inkSecondary)
                            .lineSpacing(3.5)
                            .fixedSize(horizontal: false, vertical: true)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .textSelection(.enabled)
                    }
                }
                .padding(9)
                .background(RoundedRectangle(cornerRadius: 9).fill(accent.opacity(isDarkGlass ? 0.15 : 0.09)))
                .overlay(RoundedRectangle(cornerRadius: 9).strokeBorder(accent.opacity(0.24), lineWidth: 1))
            }

            if activeContent.isEmpty && activeReasoning.isEmpty {
                HStack(spacing: 6) {
                    ProgressView().controlSize(.small)
                    Text(liveStream.statusStep.isEmpty ? "正在生成回复…" : liveStream.statusStep)
                        .font(.system(size: 12))
                        .foregroundStyle(isDarkGlass ? Color(hex: 0xCBD5E1) : DS.inkSecondary)
                }
            } else if !activeContent.isEmpty {
                AIMarkdownView(
                    markdown: activeContent,
                    isStreaming: true,
                    accent: accent,
                    isDarkSurface: isDarkGlass,
                    alreadySanitized: true
                )
            } else {
                StreamingPulseFooter(accent: accent, label: "深度思考中")
            }

            if !baseMessage.executedActionsSummary.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    ForEach(baseMessage.executedActionsSummary, id: \.self) { receipt in
                        HStack(spacing: 5) {
                            Image(systemName: receipt.hasPrefix("需在") ? "lock.shield" : "bolt.circle.fill")
                                .font(.system(size: 10.5))
                                .foregroundStyle(receipt.hasPrefix("需在") ? DS.warmAmber : DS.sage)
                            Text(receipt)
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundStyle(isDarkGlass ? Color(hex: 0xE2E8F0) : DS.inkPrimary)
                                .lineLimit(1)
                        }
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3.5)
                        .background(Capsule().fill((receipt.hasPrefix("需在") ? DS.warmAmber : DS.sage).opacity(isDarkGlass ? 0.22 : 0.13)))
                    }
                }
                .padding(.top, 2)
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 13, style: .continuous).fill(isDarkGlass ? Color.white.opacity(0.065) : Color.white.opacity(0.55)))
        .overlay(RoundedRectangle(cornerRadius: 13, style: .continuous).strokeBorder(Color.white.opacity(isDarkGlass ? 0.11 : 0.55), lineWidth: 1))
    }
}

/// Pure CoreAnimation repeating pulse dot — ZERO SwiftUI body evaluations per frame!
private struct StreamingPulseFooter: View {
    let accent: Color
    var label: String = "流式生成中"
    @State private var pulsing: Bool = false

    var body: some View {
        HStack(spacing: 5) {
            Circle()
                .fill(accent)
                .frame(width: 6.5, height: 6.5)
                .scaleEffect(pulsing ? 1.12 : 0.72)
                .opacity(pulsing ? 1.0 : 0.38)
                .animation(.easeInOut(duration: 0.65).repeatForever(autoreverses: true), value: pulsing)
            Text(label)
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(accent.opacity(0.85))
        }
        .padding(.top, 2)
        .onAppear { pulsing = true }
    }
}

// MARK: - Live Streaming 3-Bar Pulse Indicator (Zero-TimelineView CoreAnimation)

private struct StreamingWaveBadge: View {
    var tint: Color = DS.aiIris
    @State private var animating: Bool = false

    var body: some View {
        HStack(spacing: 5) {
            HStack(spacing: 2) {
                ForEach(0..<3, id: \.self) { idx in
                    Capsule()
                        .fill(tint)
                        .frame(width: 2.2, height: 10)
                        .scaleEffect(y: animating ? 1.0 : 0.36, anchor: .bottom)
                        .animation(
                            .easeInOut(duration: 0.45)
                                .repeatForever(autoreverses: true)
                                .delay(Double(idx) * 0.14),
                            value: animating
                        )
                }
            }
            .frame(height: 12, alignment: .bottom)
            Text("流式输出中")
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(tint)
        }
        .padding(.horizontal, 7)
        .padding(.vertical, 2.5)
        .background(Capsule().fill(tint.opacity(0.16)))
        .onAppear { animating = true }
    }
}

// MARK: - Rich Message Bubble (Equatable Settled Glass Card + Mentions + Reasoning + Full Markdown)

private struct RichAIMessageBubble: View, Equatable {
    let msg: AIMessage
    var isDarkGlass: Bool = false
    var accent: Color = DS.aiIris
    var canUndoTransaction: Bool = false
    let onUndo: (UUID) -> Void

    static func == (lhs: RichAIMessageBubble, rhs: RichAIMessageBubble) -> Bool {
        lhs.msg == rhs.msg
            && lhs.isDarkGlass == rhs.isDarkGlass
            && lhs.canUndoTransaction == rhs.canUndoTransaction
    }

    @State private var showReasoning: Bool = false
    @State private var copied: Bool = false
    @State private var isHovered: Bool = false

    var body: some View {
        if msg.isContextDivider {
            HStack(spacing: 8) {
                Rectangle().fill(DS.borderSubtle).frame(height: 1)
                Text(msg.content)
                    .font(.system(size: 10))
                    .foregroundStyle(DS.inkTertiary)
                Rectangle().fill(DS.borderSubtle).frame(height: 1)
            }
        } else if msg.role == .user {
            HStack {
                Spacer(minLength: 56)
                VStack(alignment: .trailing, spacing: 4) {
                    if !msg.mentionNames.isEmpty || !(msg.attachmentSummary ?? "").isEmpty {
                        HStack(spacing: 5) {
                            if let att = msg.attachmentSummary, !att.isEmpty {
                                HStack(spacing: 3.5) {
                                    Image(systemName: att.contains("附图") ? "photo.fill" : "text.quote")
                                        .font(.system(size: 9))
                                    Text(att)
                                        .font(.system(size: 10, weight: .semibold))
                                }
                                .foregroundStyle(DS.aiIris)
                                .padding(.horizontal, 6.5)
                                .padding(.vertical, 2)
                                .background(Capsule().fill(DS.aiIris.opacity(isDarkGlass ? 0.22 : 0.14)))
                            }
                            ForEach(msg.mentionNames, id: \.self) { m in
                                Text(m)
                                    .font(.system(size: 10, weight: .semibold))
                                    .foregroundStyle(DS.accent)
                                    .padding(.horizontal, 6.5)
                                    .padding(.vertical, 2)
                                    .background(Capsule().fill(DS.accent.opacity(isDarkGlass ? 0.22 : 0.14)))
                            }
                        }
                    }
                    Text(msg.content)
                        .font(.system(size: 12.5))
                        .foregroundStyle(isDarkGlass ? Color(hex: 0x111216) : .white)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 8)
                        .background(RoundedRectangle(cornerRadius: 13, style: .continuous).fill(isDarkGlass ? Color(hex: 0xF4F3EE) : DS.inkPrimary))
                        .textSelection(.enabled)
                }
            }
        } else {
            VStack(alignment: .leading, spacing: 8) {
                if !msg.reasoningContent.isEmpty {
                    VStack(alignment: .leading, spacing: 5) {
                        Button {
                            withAnimation(DS.springSnappy) { showReasoning.toggle() }
                        } label: {
                            HStack(spacing: 5) {
                                Image(systemName: "brain.head.profile")
                                    .font(.system(size: 10.5))
                                Text(msg.isStreaming && msg.content.isEmpty ? "正在深度思考…" : "深度思考过程（\(msg.reasoningContent.count) 字）")
                                    .font(.system(size: 11, weight: .semibold))
                                Spacer()
                                Image(systemName: showReasoning ? "chevron.up" : "chevron.down")
                                    .font(.system(size: 9, weight: .bold))
                            }
                            .foregroundStyle(accent)
                        }
                        .buttonStyle(.plain)
                        .pointingHand()

                        if showReasoning || (msg.isStreaming && msg.content.isEmpty) {
                            Text(msg.reasoningContent)
                                .font(.system(size: 11.5))
                                .foregroundStyle(isDarkGlass ? Color(hex: 0xCBD5E1) : DS.inkSecondary)
                                .lineSpacing(3.5)
                                .fixedSize(horizontal: false, vertical: true)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .textSelection(.enabled)
                        }
                    }
                    .padding(9)
                    .background(RoundedRectangle(cornerRadius: 9).fill(accent.opacity(isDarkGlass ? 0.15 : 0.09)))
                    .overlay(RoundedRectangle(cornerRadius: 9).strokeBorder(accent.opacity(0.24), lineWidth: 1))
                }

                if msg.content.isEmpty && msg.isStreaming && msg.reasoningContent.isEmpty {
                    HStack(spacing: 6) {
                        ProgressView().controlSize(.small)
                        Text("正在生成回复…")
                            .font(.system(size: 12))
                            .foregroundStyle(isDarkGlass ? Color(hex: 0xCBD5E1) : DS.inkSecondary)
                    }
                } else if !msg.content.isEmpty {
                    AIMarkdownView(
                        markdown: msg.content,
                        isStreaming: msg.isStreaming,
                        accent: accent,
                        isDarkSurface: isDarkGlass,
                        alreadySanitized: true
                    )
                }

                if !msg.executedActionsSummary.isEmpty {
                    VStack(alignment: .leading, spacing: 4) {
                        ForEach(msg.executedActionsSummary, id: \.self) { receipt in
                            HStack(spacing: 5) {
                                Image(systemName: receipt.hasPrefix("需在") ? "lock.shield" : "bolt.circle.fill")
                                    .font(.system(size: 10.5))
                                    .foregroundStyle(receipt.hasPrefix("需在") ? DS.warmAmber : DS.sage)
                                Text(receipt)
                                    .font(.system(size: 11, weight: .semibold))
                                    .foregroundStyle(isDarkGlass ? Color(hex: 0xE2E8F0) : DS.inkPrimary)
                                    .lineLimit(1)
                            }
                            .padding(.horizontal, 8)
                            .padding(.vertical, 3.5)
                            .background(Capsule().fill((receipt.hasPrefix("需在") ? DS.warmAmber : DS.sage).opacity(isDarkGlass ? 0.22 : 0.13)))
                        }
                    }
                    .padding(.top, 2)
                }

                if !msg.isStreaming {
                    HStack(spacing: 7) {
                        if let mName = msg.modelName {
                            Text(msg.effortLabel.map { "\(mName) · \($0)" } ?? mName)
                                .font(.system(size: 9.5, weight: .medium, design: .monospaced))
                                .foregroundStyle(DS.inkTertiary)
                        }

                        if let badge = msg.parsedDateBadge {
                            Text(badge)
                                .font(.system(size: 10.5, weight: .semibold))
                                .monospacedDigit()
                                .foregroundStyle(DS.sage)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 3)
                                .background(Capsule().fill(DS.sageSoft))
                        }

                        if let txId = msg.transactionId, canUndoTransaction {
                            Button {
                                onUndo(txId)
                            } label: {
                                Label("撤销修改", systemImage: "arrow.uturn.backward")
                            }
                            .buttonStyle(PillActionButtonStyle())
                        }

                        Spacer()

                        Button {
                            NSPasteboard.general.clearContents()
                            NSPasteboard.general.setString(msg.content, forType: .string)
                            withAnimation(DS.springSnappy) { copied = true }
                            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
                                withAnimation(DS.springSnappy) { copied = false }
                            }
                        } label: {
                            HStack(spacing: 4) {
                                Image(systemName: copied ? "checkmark" : "doc.on.doc")
                                    .font(.system(size: 9.5, weight: .semibold))
                                Text(copied ? "已复制" : "复制")
                                    .font(.system(size: 10.5, weight: .medium))
                            }
                            .foregroundStyle(copied ? DS.sage : DS.inkTertiary)
                            .padding(.horizontal, 7)
                            .padding(.vertical, 3)
                            .background(Capsule().fill(isDarkGlass ? Color.white.opacity(isHovered || copied ? 0.14 : 0.07) : DS.surface.opacity(isHovered || copied ? 0.90 : 0.55)))
                        }
                        .buttonStyle(.plain)
                        .pointingHand()
                    }
                    .padding(.top, 2)
                }
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 13, style: .continuous).fill(isDarkGlass ? Color.white.opacity(0.065) : Color.white.opacity(0.55)))
            .overlay(RoundedRectangle(cornerRadius: 13, style: .continuous).strokeBorder(Color.white.opacity(isDarkGlass ? 0.11 : 0.55), lineWidth: 1))
            .onHover { isHovered = $0 }
        }
    }
}

// MARK: - Streaming-Safe Rich Markdown Parser & Renderer

enum MDTableColumnAlignment: Equatable {
    case leading
    case center
    case trailing

    var swiftUIAlignment: Alignment {
        switch self {
        case .leading: return .leading
        case .center: return .center
        case .trailing: return .trailing
        }
    }

    var textAlignment: TextAlignment {
        switch self {
        case .leading: return .leading
        case .center: return .center
        case .trailing: return .trailing
        }
    }
}

enum MDBlock: Identifiable, Equatable {
    case heading(id: Int, level: Int, text: String)
    case quote(id: Int, lines: [String])
    case checklist(id: Int, checked: Bool, indent: Int, text: String)
    case bullet(id: Int, indent: Int, text: String)
    case ordered(id: Int, number: String, indent: Int, text: String)
    case codeBlock(id: Int, language: String, code: String)
    case table(id: Int, headers: [String], alignments: [MDTableColumnAlignment], rows: [[String]])
    case divider(id: Int)
    case paragraph(id: Int, text: String)

    var id: Int {
        switch self {
        case .heading(let i, _, _),
             .quote(let i, _),
             .checklist(let i, _, _, _),
             .bullet(let i, _, _),
             .ordered(let i, _, _, _),
             .codeBlock(let i, _, _),
             .table(let i, _, _, _),
             .divider(let i),
             .paragraph(let i, _):
            return i
        }
    }
}

/// Zero-regex, CJK-safe, streaming-safe Markdown block parser:
/// - Groups multi-line blockquotes (`> ...`) into a single cohesive quote card
/// - Merges consecutive plain prose lines cleanly into one paragraph (preserving soft line breaks)
/// - Attaches indented continuation lines to parent bullets/ordered/checklist items
/// - Handles headings with or without space (`### 标题` / `###标题`) and strips redundant outer `**`
/// - Handles escape-aware & inline-code-aware pipe tables with alignment specs (`:---`, `:---:`, `---:`)
enum AIMarkdownParser {
    static func parse(_ source: String, isStreaming: Bool = false) -> [MDBlock] {
        let normalized = source.contains("\r")
            ? source.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
            : source
        let lines = normalized.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
        var result: [MDBlock] = []
        result.reserveCapacity(max(8, lines.count / 2))
        var idx = 0
        var blockId = 0

        while idx < lines.count {
            let line = lines[idx]
            let leadingSpaces = countLeadingIndent(line)
            let indentLevel = min(3, leadingSpaces / 2)
            let trimmed = line.trimmingCharacters(in: .whitespaces)

            // 1. Fenced code blocks (``` / ```` / ~~~)
            if let fence = parseFenceStart(trimmed) {
                var codeLines: [String] = []
                idx += 1
                while idx < lines.count {
                    let nextTrim = lines[idx].trimmingCharacters(in: .whitespaces)
                    if isFenceClose(nextTrim, marker: fence.marker, minCount: fence.count) {
                        idx += 1
                        break
                    }
                    codeLines.append(lines[idx])
                    idx += 1
                }
                let codeText = codeLines.joined(separator: "\n")
                if !(isStreaming && codeText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty) {
                    result.append(.codeBlock(id: blockId, language: fence.language, code: codeText))
                    blockId += 1
                }
                continue
            }

            if trimmed.isEmpty {
                idx += 1
                continue
            }

            // 2. Markdown pipe tables (escape-aware & inline-code-aware, with column alignments)
            if trimmed.contains("|") && idx + 1 < lines.count && isTableSeparator(lines[idx + 1]) {
                let headers = splitTableRow(trimmed)
                if headers.count >= 2 {
                    let sepCells = splitTableRow(lines[idx + 1])
                    let alignments: [MDTableColumnAlignment] = (0..<headers.count).map { c in
                        let spec = c < sepCells.count ? sepCells[c].trimmingCharacters(in: .whitespaces) : ""
                        let left = spec.hasPrefix(":")
                        let right = spec.hasSuffix(":")
                        if left && right { return .center }
                        if right { return .trailing }
                        return .leading
                    }
                    idx += 2
                    var rows: [[String]] = []
                    while idx < lines.count {
                        let rowTrim = lines[idx].trimmingCharacters(in: .whitespaces)
                        guard !rowTrim.isEmpty && rowTrim.contains("|") else { break }
                        if isTableSeparator(rowTrim) {
                            idx += 1
                            continue
                        }
                        var cells = splitTableRow(rowTrim)
                        if cells.count < headers.count {
                            cells.append(contentsOf: Array(repeating: "", count: headers.count - cells.count))
                        } else if cells.count > headers.count {
                            let overflow = cells[headers.count...].joined(separator: " | ")
                            cells = Array(cells.prefix(headers.count))
                            cells[headers.count - 1] += " | " + overflow
                        }
                        rows.append(cells)
                        idx += 1
                    }
                    result.append(.table(id: blockId, headers: headers, alignments: alignments, rows: rows))
                    blockId += 1
                    continue
                }
            }

            // 3. Horizontal rules (---, ***, ___)
            if isHorizontalRule(trimmed) {
                result.append(.divider(id: blockId))
                blockId += 1
                idx += 1
                continue
            }

            // 4. Headings (# .. ######)
            if let heading = parseHeading(trimmed) {
                result.append(.heading(id: blockId, level: heading.level, text: heading.text))
                blockId += 1
                idx += 1
                continue
            }

            // 5. Grouped multi-line blockquotes (`> ...`)
            if trimmed.hasPrefix(">") {
                var quoteLines: [String] = []
                while idx < lines.count {
                    let qTrim = lines[idx].trimmingCharacters(in: .whitespaces)
                    guard qTrim.hasPrefix(">") else { break }
                    var content = String(qTrim.dropFirst())
                    if content.hasPrefix(" ") { content.removeFirst() }
                    content = content.trimmingCharacters(in: .whitespaces)
                    if !content.isEmpty || !quoteLines.isEmpty {
                        quoteLines.append(content)
                    }
                    idx += 1
                }
                while quoteLines.last?.isEmpty == true { quoteLines.removeLast() }
                if !quoteLines.isEmpty {
                    result.append(.quote(id: blockId, lines: quoteLines))
                    blockId += 1
                }
                continue
            }

            // 6. Checklists (- [x] / - [ ] / * [x] / * [ ])
            if let check = parseChecklist(trimmed) {
                var itemText = check.text
                idx += 1
                while idx < lines.count && isContinuationLine(lines[idx], parentLeadingSpaces: leadingSpaces) {
                    itemText += "\n" + lines[idx].trimmingCharacters(in: .whitespaces)
                    idx += 1
                }
                result.append(.checklist(id: blockId, checked: check.checked, indent: indentLevel, text: itemText))
                blockId += 1
                continue
            }

            // 7. Unordered bullets (- / * / + / • / ·)
            if let bulletText = parseBullet(trimmed) {
                var itemText = bulletText
                idx += 1
                while idx < lines.count && isContinuationLine(lines[idx], parentLeadingSpaces: leadingSpaces) {
                    itemText += "\n" + lines[idx].trimmingCharacters(in: .whitespaces)
                    idx += 1
                }
                result.append(.bullet(id: blockId, indent: indentLevel, text: itemText))
                blockId += 1
                continue
            }

            // 8. Ordered list items (1. / 1) / 1、 — fast zero-regex scanner!)
            if let ord = parseOrderedListItem(trimmed) {
                var itemText = ord.text
                idx += 1
                while idx < lines.count && isContinuationLine(lines[idx], parentLeadingSpaces: leadingSpaces) {
                    itemText += "\n" + lines[idx].trimmingCharacters(in: .whitespaces)
                    idx += 1
                }
                result.append(.ordered(id: blockId, number: ord.number, indent: indentLevel, text: itemText))
                blockId += 1
                continue
            }

            // 9. Cohesive paragraph (groups consecutive plain prose lines until a blank line or structural block)
            var paraLines: [String] = [trimmed]
            idx += 1
            while idx < lines.count {
                let nextRaw = lines[idx]
                let nextTrim = nextRaw.trimmingCharacters(in: .whitespaces)
                if nextTrim.isEmpty { break }
                if startsStructuralBlock(lines, at: idx, trimmed: nextTrim) { break }
                paraLines.append(nextTrim)
                idx += 1
            }
            result.append(.paragraph(id: blockId, text: paraLines.joined(separator: "\n")))
            blockId += 1
        }
        return result
    }

    private static func countLeadingIndent(_ line: String) -> Int {
        var count = 0
        for ch in line {
            if ch == " " { count += 1 }
            else if ch == "\t" { count += 2 }
            else { break }
        }
        return count
    }

    private static func parseFenceStart(_ trimmed: String) -> (marker: Character, count: Int, language: String)? {
        guard let first = trimmed.first, first == "`" || first == "~" else { return nil }
        var count = 0
        for ch in trimmed {
            if ch == first { count += 1 } else { break }
        }
        guard count >= 3 else { return nil }
        let rest = String(trimmed.dropFirst(count)).trimmingCharacters(in: .whitespaces)
        // A line like ```` `inline` ```` is NOT a fence if marker is ` and rest contains another `
        if first == "`" && rest.contains("`") { return nil }
        return (first, count, rest)
    }

    private static func isFenceClose(_ trimmed: String, marker: Character, minCount: Int) -> Bool {
        guard trimmed.count >= minCount else { return false }
        return trimmed.allSatisfy { $0 == marker }
    }

    private static func startsStructuralBlock(_ lines: [String], at idx: Int, trimmed: String) -> Bool {
        if parseFenceStart(trimmed) != nil { return true }
        if isHorizontalRule(trimmed) { return true }
        if parseHeading(trimmed) != nil { return true }
        if trimmed.hasPrefix(">") { return true }
        if parseChecklist(trimmed) != nil { return true }
        if parseBullet(trimmed) != nil { return true }
        if parseOrderedListItem(trimmed) != nil { return true }
        if trimmed.contains("|") && idx + 1 < lines.count && isTableSeparator(lines[idx + 1]) { return true }
        return false
    }

    private static func isContinuationLine(_ line: String, parentLeadingSpaces: Int) -> Bool {
        let trimmed = line.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty else { return false }
        let indent = countLeadingIndent(line)
        guard indent >= parentLeadingSpaces + 2 else { return false }
        if parseFenceStart(trimmed) != nil
            || isHorizontalRule(trimmed)
            || parseHeading(trimmed) != nil
            || trimmed.hasPrefix(">")
            || parseChecklist(trimmed) != nil
            || parseBullet(trimmed) != nil
            || parseOrderedListItem(trimmed) != nil {
            return false
        }
        return true
    }

    static func parseHeading(_ trimmed: String) -> (level: Int, text: String)? {
        var hashes = 0
        for ch in trimmed {
            if ch == "#" { hashes += 1 } else { break }
        }
        guard (1...6).contains(hashes) else { return nil }
        let restIdx = trimmed.index(trimmed.startIndex, offsetBy: hashes)
        guard restIdx < trimmed.endIndex else { return nil }
        let afterHashes = trimmed[restIdx]
        // Support standard `### 标题` AND common CJK omission `###标题` (while avoiding `#tag` single-hash hashtags without space!)
        let restSubstring: Substring
        if afterHashes == " " || afterHashes == "\t" {
            restSubstring = trimmed[trimmed.index(after: restIdx)...]
        } else if hashes >= 2 {
            restSubstring = trimmed[restIdx...]
        } else {
            return nil
        }
        var content = String(restSubstring).trimmingCharacters(in: .whitespaces)
        // Strip optional closing ` ###`
        while content.hasSuffix("#") {
            let dropped = content.dropLast()
            if dropped.last == " " || dropped.last == "#" {
                content = String(dropped).trimmingCharacters(in: .whitespaces)
            } else {
                break
            }
        }
        // Strip redundant outer bold wrapper `### **标题**` (headings are already bold!)
        if content.hasPrefix("**") && content.hasSuffix("**") && content.count > 4 {
            let inner = String(content.dropFirst(2).dropLast(2))
            if !inner.contains("**") {
                content = inner
            }
        }
        return content.isEmpty ? nil : (hashes, content)
    }

    private static func parseChecklist(_ trimmed: String) -> (checked: Bool, text: String)? {
        for prefix in ["- [x] ", "- [X] ", "* [x] ", "* [X] ", "+ [x] ", "+ [X] "] {
            if trimmed.hasPrefix(prefix) {
                return (true, String(trimmed.dropFirst(prefix.count)))
            }
        }
        for prefix in ["- [ ] ", "* [ ] ", "+ [ ] "] {
            if trimmed.hasPrefix(prefix) {
                return (false, String(trimmed.dropFirst(prefix.count)))
            }
        }
        return nil
    }

    private static func parseBullet(_ trimmed: String) -> String? {
        for prefix in ["- ", "* ", "+ ", "• ", "· "] {
            if trimmed.hasPrefix(prefix) {
                return String(trimmed.dropFirst(prefix.count))
            }
        }
        return nil
    }

    /// Zero-regex ordered list detector supporting `1. `, `1) `, and Chinese `1、`.
    static func parseOrderedListItem(_ trimmed: String) -> (number: String, text: String)? {
        var idx = trimmed.startIndex
        let end = trimmed.endIndex
        var digitCount = 0
        while idx < end && digitCount < 4 {
            let ch = trimmed[idx]
            if ch >= "0" && ch <= "9" {
                digitCount += 1
                idx = trimmed.index(after: idx)
            } else {
                break
            }
        }
        guard digitCount > 0, idx < end else { return nil }
        let sep = trimmed[idx]
        guard sep == "." || sep == ")" || sep == "、" else { return nil }
        let afterSep = trimmed.index(after: idx)
        if sep == "、" {
            let rest = String(trimmed[afterSep...]).trimmingCharacters(in: .whitespaces)
            guard !rest.isEmpty else { return nil }
            let num = String(trimmed[..<idx]) + "."
            return (num, rest)
        }
        guard afterSep < end, trimmed[afterSep] == " " || trimmed[afterSep] == "\t" else { return nil }
        let rest = String(trimmed[afterSep...]).trimmingCharacters(in: .whitespaces)
        guard !rest.isEmpty else { return nil }
        let num = String(trimmed[..<afterSep])
        return (num, rest)
    }

    static func isHorizontalRule(_ trimmed: String) -> Bool {
        let compact = trimmed.replacingOccurrences(of: " ", with: "")
        guard compact.count >= 3 else { return false }
        return compact.allSatisfy { $0 == "-" } || compact.allSatisfy { $0 == "*" } || compact.allSatisfy { $0 == "_" }
    }

    static func isTableSeparator(_ line: String) -> Bool {
        let t = line.trimmingCharacters(in: .whitespaces)
        guard t.contains("|") && t.contains("-") else { return false }
        for scalar in t.unicodeScalars {
            let v = scalar.value
            if !(v == 0x7C || v == 0x2D || v == 0x3A || v == 0x20 || v == 0x09) {
                return false
            }
        }
        return true
    }

    /// Escape-aware and inline-code-aware pipe splitter (preserves `\|` and `` `a|b` `` inside cells!).
    static func splitTableRow(_ line: String) -> [String] {
        var t = line.trimmingCharacters(in: .whitespaces)
        if t.hasPrefix("|") { t.removeFirst() }
        if t.hasSuffix("|") && !t.hasSuffix("\\|") { t.removeLast() }

        var cells: [String] = []
        var current = ""
        var inBacktick = false
        var escaped = false

        for ch in t {
            if escaped {
                current.append(ch)
                escaped = false
                continue
            }
            if ch == "\\" && !inBacktick {
                escaped = true
                continue
            }
            if ch == "`" {
                inBacktick.toggle()
                current.append(ch)
                continue
            }
            if ch == "|" && !inBacktick {
                cells.append(current.trimmingCharacters(in: .whitespaces))
                current = ""
                continue
            }
            current.append(ch)
        }
        if escaped { current.append("\\") }
        cells.append(current.trimmingCharacters(in: .whitespaces))
        return cells
    }
}

struct AIMarkdownView: View {
    let markdown: String
    var isStreaming: Bool = false
    var accent: Color = DS.aiIris
    var isDarkSurface: Bool = false
    var alreadySanitized: Bool = false

    private var primaryText: Color {
        isDarkSurface ? Color(hex: 0xF8FAFC) : DS.inkPrimary
    }

    private var secondaryText: Color {
        isDarkSurface ? Color(hex: 0xCBD5E1) : DS.inkSecondary
    }

    private var tertiaryText: Color {
        isDarkSurface ? Color(hex: 0x94A3B8) : DS.inkTertiary
    }

    private var blocks: [MDBlock] {
        let source: String
        if alreadySanitized {
            source = markdown
        } else {
            source = AIReplySanitizer.sanitizeForLiveDisplay(
                rawContent: markdown,
                existingReasoning: "",
                isStreaming: isStreaming
            ).visibleContent
        }
        return AIMarkdownParser.parse(source, isStreaming: isStreaming)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            ForEach(blocks) { block in
                switch block {
                case .heading(let id, let level, let text):
                    let fontSize: CGFloat = level == 1 ? 15.5 : (level == 2 ? 14.2 : (level == 3 ? 13.0 : 12.5))
                    VStack(alignment: .leading, spacing: 4) {
                        inlineMarkdown(text)
                            .font(.system(size: fontSize, weight: .bold))
                            .foregroundStyle(primaryText)
                            .fixedSize(horizontal: false, vertical: true)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        if level == 1 {
                            Divider().opacity(isDarkSurface ? 0.25 : 0.45)
                        }
                    }
                    .padding(.top, id == 0 ? 0 : (level <= 2 ? 6 : 4))

                case .quote(_, let lines):
                    HStack(alignment: .top, spacing: 8) {
                        RoundedRectangle(cornerRadius: 1.5)
                            .fill(accent.opacity(0.85))
                            .frame(width: 2.5)
                        VStack(alignment: .leading, spacing: 3) {
                            ForEach(lines.indices, id: \.self) { lineIdx in
                                let qLine = lines[lineIdx]
                                if qLine.isEmpty {
                                    Color.clear.frame(height: 3)
                                } else {
                                    inlineMarkdown(qLine)
                                        .font(.system(size: 12))
                                        .foregroundStyle(secondaryText)
                                        .lineSpacing(3.5)
                                        .fixedSize(horizontal: false, vertical: true)
                                        .frame(maxWidth: .infinity, alignment: .leading)
                                }
                            }
                        }
                    }
                    .padding(.vertical, 6)
                    .padding(.horizontal, 10)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(accent.opacity(isDarkSurface ? 0.16 : 0.09)))

                case .checklist(_, let checked, let indent, let text):
                    HStack(alignment: .top, spacing: 7) {
                        Image(systemName: checked ? "checkmark.square.fill" : "square")
                            .font(.system(size: 12.5))
                            .foregroundStyle(checked ? DS.sage : tertiaryText)
                            .padding(.top, 2)
                        inlineMarkdown(text)
                            .font(.system(size: 12.5))
                            .foregroundStyle(checked ? tertiaryText : primaryText)
                            .strikethrough(checked, color: tertiaryText)
                            .lineSpacing(3.5)
                            .fixedSize(horizontal: false, vertical: true)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .padding(.leading, CGFloat(indent) * 14)

                case .bullet(_, let indent, let text):
                    HStack(alignment: .top, spacing: 7) {
                        Group {
                            if indent == 0 {
                                Circle()
                                    .fill(accent.opacity(0.9))
                                    .frame(width: 4.5, height: 4.5)
                            } else if indent == 1 {
                                Circle()
                                    .strokeBorder(tertiaryText.opacity(0.85), lineWidth: 1.1)
                                    .frame(width: 4.5, height: 4.5)
                            } else {
                                RoundedRectangle(cornerRadius: 1)
                                    .fill(tertiaryText.opacity(0.75))
                                    .frame(width: 4, height: 4)
                            }
                        }
                        .padding(.top, 6.5)

                        inlineMarkdown(text)
                            .font(.system(size: 12.5))
                            .foregroundStyle(primaryText)
                            .lineSpacing(3.5)
                            .fixedSize(horizontal: false, vertical: true)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .padding(.leading, CGFloat(indent) * 14)

                case .ordered(_, let number, let indent, let text):
                    HStack(alignment: .top, spacing: 6) {
                        Text(number)
                            .font(.system(size: 12, weight: .bold))
                            .monospacedDigit()
                            .foregroundStyle(DS.accent)
                            .frame(minWidth: 20, alignment: .trailing)
                            .padding(.top, 0.5)
                        inlineMarkdown(text)
                            .font(.system(size: 12.5))
                            .foregroundStyle(primaryText)
                            .lineSpacing(3.5)
                            .fixedSize(horizontal: false, vertical: true)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .padding(.leading, CGFloat(indent) * 14)

                case .codeBlock(_, let lang, let code):
                    AICodeBlockView(language: lang, code: code, isDarkSurface: isDarkSurface)

                case .table(_, let headers, let alignments, let rows):
                    AIMarkdownTableView(
                        headers: headers,
                        alignments: alignments,
                        rows: rows,
                        isStreaming: isStreaming,
                        isDarkSurface: isDarkSurface,
                        accent: accent
                    )

                case .divider:
                    Divider()
                        .opacity(isDarkSurface ? 0.28 : 0.65)
                        .padding(.vertical, 3)

                case .paragraph(_, let text):
                    inlineMarkdown(text)
                        .font(.system(size: 12.5))
                        .foregroundStyle(primaryText)
                        .lineSpacing(4)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }

            if isStreaming {
                StreamingPulseFooter(accent: accent)
            }
        }
        .textSelection(.enabled)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func inlineMarkdown(_ raw: String) -> Text {
        AIMarkdownInlineFormatter.renderText(raw, isStreaming: isStreaming, isDarkSurface: isDarkSurface, accent: accent)
    }
}

/// Deterministic CJK-safe inline Markdown parser:
/// - Fast-path HTML normalization (`<br>`, `&nbsp;`, `&lt;`, `&gt;`, `&amp;`, `&quot;`, `<b>`/`<i>`/`<code>`)
/// - Escaped punctuation (`\*`, `\_`, `` \` ``, `\[`, `\]`, `\|`, `\\`)
/// - Reliably renders `***bold-italic***`, `**bold**` / `__bold__` (100% CJK & punctuation safe!),
///   `` `code` `` / `` ``code`` `` (styled with crisp pill tint), `~~strike~~`, `*italic*` / `_italic_`,
///   and `[label](url)` links (including balanced parentheses in URLs!)
/// - Smoothly handles unclosed trailing `**` / `***` / `~~` / `` ` `` mid-stream without leaking raw syntax!
enum AIMarkdownInlineFormatter {
    static func normalizedInlineSource(_ raw: String, isStreaming: Bool = false) -> String {
        var s = raw
        if s.contains("<") {
            s = s.replacingOccurrences(of: "<br\\s*/?>", with: "\n", options: [.regularExpression, .caseInsensitive])
            if s.localizedCaseInsensitiveContains("<strong>") || s.localizedCaseInsensitiveContains("<b>") {
                s = s.replacingOccurrences(of: "</?(strong|b)>", with: "**", options: [.regularExpression, .caseInsensitive])
            }
            if s.localizedCaseInsensitiveContains("<em>") || s.localizedCaseInsensitiveContains("<i>") {
                s = s.replacingOccurrences(of: "</?(em|i)>", with: "*", options: [.regularExpression, .caseInsensitive])
            }
            if s.localizedCaseInsensitiveContains("<code>") {
                s = s.replacingOccurrences(of: "</?code>", with: "`", options: [.regularExpression, .caseInsensitive])
            }
        }
        if s.contains("&") {
            s = s
                .replacingOccurrences(of: "&nbsp;", with: " ")
                .replacingOccurrences(of: "&lt;", with: "<")
                .replacingOccurrences(of: "&gt;", with: ">")
                .replacingOccurrences(of: "&quot;", with: "\"")
                .replacingOccurrences(of: "&#39;", with: "'")
                .replacingOccurrences(of: "&amp;", with: "&")
        }

        if isStreaming {
            // Strip dangling trailing opener tokens so half-typed markers don't flash during live streaming
            if s.hasSuffix("***") && countOccurrences(of: "***", in: s) % 2 == 1 {
                s = String(s.dropLast(3))
            } else if s.hasSuffix("**") && countOccurrences(of: "**", in: s) % 2 == 1 {
                s = String(s.dropLast(2))
            } else if s.hasSuffix("~~") && countOccurrences(of: "~~", in: s) % 2 == 1 {
                s = String(s.dropLast(2))
            } else if s.hasSuffix("`") && s.filter({ $0 == "`" }).count % 2 == 1 {
                s = String(s.dropLast())
            }
        }
        return s
    }

    private static func countOccurrences(of needle: String, in haystack: String) -> Int {
        var count = 0
        var idx = haystack.startIndex
        while let r = haystack.range(of: needle, range: idx..<haystack.endIndex) {
            count += 1
            idx = r.upperBound
        }
        return count
    }

    private static func isWordChar(_ ch: Character) -> Bool {
        ch.isLetter || ch.isNumber
    }

    static func attributedString(
        for raw: String,
        isStreaming: Bool = false,
        isDarkSurface: Bool = false,
        accent: Color = DS.aiIris
    ) -> AttributedString {
        let source = normalizedInlineSource(raw, isStreaming: isStreaming)
        var result = AttributedString()
        var idx = source.startIndex

        let codeForeground: Color = isDarkSurface ? Color(hex: 0xE2E8F0) : accent
        let codeBackground: Color = isDarkSurface ? Color.white.opacity(0.11) : accent.opacity(0.09)

        func appendPlain(_ slice: Substring) {
            guard !slice.isEmpty else { return }
            result.append(AttributedString(String(slice)))
        }

        func makeCodeSpan(_ text: String) -> AttributedString {
            var seg = AttributedString(text)
            seg.inlinePresentationIntent = .code
            seg.font = .system(size: 11.5, design: .monospaced)
            seg.foregroundColor = codeForeground
            seg.backgroundColor = codeBackground
            return seg
        }

        while idx < source.endIndex {
            let ch = source[idx]

            // 0. Backslash escape (`\*`, `\_`, `` \` ``, `\[`, `\]`, `\|`, `\\`, `\~`)
            if ch == "\\" {
                let next = source.index(after: idx)
                if next < source.endIndex {
                    let escapedChar = source[next]
                    if "*_`[]|\\~#<>".contains(escapedChar) {
                        result.append(AttributedString(String(escapedChar)))
                        idx = source.index(after: next)
                        continue
                    }
                }
            }

            // 1. Inline code: ``...`` or `...`
            if ch == "`" {
                let isDouble = source[idx...].hasPrefix("``")
                let delim = isDouble ? "``" : "`"
                let afterOpen = source.index(idx, offsetBy: delim.count)
                if let closeRange = source.range(of: delim, range: afterOpen..<source.endIndex) {
                    let codeContent = String(source[afterOpen..<closeRange.lowerBound])
                    if !codeContent.contains("\n") {
                        result.append(makeCodeSpan(codeContent))
                        idx = closeRange.upperBound
                        continue
                    }
                } else if isStreaming {
                    // Unclosed inline code while streaming -> render smoothly as code without leaking backtick
                    let tail = String(source[afterOpen...])
                    if !tail.contains("\n") && !tail.isEmpty {
                        result.append(makeCodeSpan(tail))
                        idx = source.endIndex
                        continue
                    }
                }
            }

            // 2. Bold + Italic: ***...*** or ___...___
            if (ch == "*" && source[idx...].hasPrefix("***")) || (ch == "_" && source[idx...].hasPrefix("___")) {
                let delim = ch == "*" ? "***" : "___"
                let afterOpen = source.index(idx, offsetBy: 3)
                if let closeRange = source.range(of: delim, range: afterOpen..<source.endIndex),
                   closeRange.lowerBound > afterOpen {
                    let inner = String(source[afterOpen..<closeRange.lowerBound])
                    if !inner.contains("\n") {
                        var seg = attributedString(for: inner, isStreaming: false, isDarkSurface: isDarkSurface, accent: accent)
                        for run in seg.runs {
                            let existing = seg[run.range].inlinePresentationIntent ?? []
                            seg[run.range].inlinePresentationIntent = existing.union([.stronglyEmphasized, .emphasized])
                        }
                        result.append(seg)
                        idx = closeRange.upperBound
                        continue
                    }
                }
            }

            // 3. Bold: **...** or __...__ (100% CJK & punctuation safe!)
            if (ch == "*" && source[idx...].hasPrefix("**")) || (ch == "_" && source[idx...].hasPrefix("__")) {
                let delim = ch == "*" ? "**" : "__"
                let afterOpen = source.index(idx, offsetBy: 2)
                if let closeRange = source.range(of: delim, range: afterOpen..<source.endIndex),
                   closeRange.lowerBound > afterOpen {
                    let inner = String(source[afterOpen..<closeRange.lowerBound])
                    if !inner.contains("\n") {
                        var seg = attributedString(for: inner, isStreaming: false, isDarkSurface: isDarkSurface, accent: accent)
                        for run in seg.runs {
                            let existing = seg[run.range].inlinePresentationIntent ?? []
                            seg[run.range].inlinePresentationIntent = existing.union(.stronglyEmphasized)
                        }
                        result.append(seg)
                        idx = closeRange.upperBound
                        continue
                    }
                } else if isStreaming && ch == "*" {
                    // Unclosed trailing `**正在输入` mid-stream -> render bold cleanly instead of leaking raw `**`!
                    let tail = String(source[afterOpen...])
                    if !tail.contains("\n") && !tail.isEmpty {
                        var seg = attributedString(for: tail, isStreaming: false, isDarkSurface: isDarkSurface, accent: accent)
                        for run in seg.runs {
                            let existing = seg[run.range].inlinePresentationIntent ?? []
                            seg[run.range].inlinePresentationIntent = existing.union(.stronglyEmphasized)
                        }
                        result.append(seg)
                        idx = source.endIndex
                        continue
                    }
                }
            }

            // 4. Strikethrough: ~~...~~
            if ch == "~", source[idx...].hasPrefix("~~") {
                let afterOpen = source.index(idx, offsetBy: 2)
                if let closeRange = source.range(of: "~~", range: afterOpen..<source.endIndex),
                   closeRange.lowerBound > afterOpen {
                    let inner = String(source[afterOpen..<closeRange.lowerBound])
                    if !inner.contains("\n") {
                        var seg = attributedString(for: inner, isStreaming: false, isDarkSurface: isDarkSurface, accent: accent)
                        for run in seg.runs {
                            let existing = seg[run.range].inlinePresentationIntent ?? []
                            seg[run.range].inlinePresentationIntent = existing.union(.strikethrough)
                        }
                        result.append(seg)
                        idx = closeRange.upperBound
                        continue
                    }
                }
            }

            // 5. Italic: *...* or word-boundary _..._ (never breaks snake_case_identifiers!)
            if ch == "*", !source[idx...].hasPrefix("**") {
                let afterOpen = source.index(after: idx)
                if afterOpen < source.endIndex, source[afterOpen] != " ",
                   let closeIdx = source[afterOpen...].firstIndex(of: "*"),
                   closeIdx > afterOpen {
                    let inner = String(source[afterOpen..<closeIdx])
                    if !inner.contains("\n") && !inner.hasSuffix(" ") {
                        var seg = AttributedString(inner)
                        seg.inlinePresentationIntent = .emphasized
                        result.append(seg)
                        idx = source.index(after: closeIdx)
                        continue
                    }
                }
            } else if ch == "_", !source[idx...].hasPrefix("__") {
                let prevIsWord = idx > source.startIndex && isWordChar(source[source.index(before: idx)])
                if !prevIsWord {
                    let afterOpen = source.index(after: idx)
                    if afterOpen < source.endIndex, source[afterOpen] != " ",
                       let closeIdx = source[afterOpen...].firstIndex(of: "_"),
                       closeIdx > afterOpen {
                        let nextAfterClose = source.index(after: closeIdx)
                        let nextIsWord = nextAfterClose < source.endIndex && isWordChar(source[nextAfterClose])
                        let inner = String(source[afterOpen..<closeIdx])
                        if !nextIsWord && !inner.contains("\n") && !inner.hasSuffix(" ") {
                            var seg = AttributedString(inner)
                            seg.inlinePresentationIntent = .emphasized
                            result.append(seg)
                            idx = nextAfterClose
                            continue
                        }
                    }
                }
            }

            // 6. Markdown Link: [label](url) with balanced parentheses support
            if ch == "[" {
                let afterOpen = source.index(after: idx)
                if let closeBracket = source[afterOpen...].firstIndex(of: "]") {
                    let afterBracket = source.index(after: closeBracket)
                    if afterBracket < source.endIndex, source[afterBracket] == "(" {
                        let urlStart = source.index(after: afterBracket)
                        var scan = urlStart
                        var parenDepth = 1
                        var closeParen: String.Index? = nil
                        while scan < source.endIndex {
                            let c = source[scan]
                            if c == "\n" { break }
                            if c == "(" { parenDepth += 1 }
                            else if c == ")" {
                                parenDepth -= 1
                                if parenDepth == 0 {
                                    closeParen = scan
                                    break
                                }
                            }
                            scan = source.index(after: scan)
                        }
                        if let closeParen {
                            let label = String(source[afterOpen..<closeBracket])
                            let urlStr = String(source[urlStart..<closeParen]).trimmingCharacters(in: .whitespaces)
                            if !label.isEmpty, let url = URL(string: urlStr) {
                                var seg = attributedString(for: label, isStreaming: false, isDarkSurface: isDarkSurface, accent: accent)
                                for run in seg.runs {
                                    seg[run.range].link = url
                                    seg[run.range].foregroundColor = accent
                                }
                                result.append(seg)
                                idx = source.index(after: closeParen)
                                continue
                            }
                        }
                    }
                }
            }

            // Plain character — jump straight to next potential syntax trigger for speed
            let nextIdx = source.index(after: idx)
            var scan = nextIdx
            while scan < source.endIndex {
                let c = source[scan]
                if c == "`" || c == "*" || c == "_" || c == "~" || c == "[" || c == "\\" {
                    break
                }
                scan = source.index(after: scan)
            }
            appendPlain(source[idx..<scan])
            idx = scan
        }

        return result
    }

    static func renderText(
        _ raw: String,
        isStreaming: Bool = false,
        isDarkSurface: Bool = false,
        accent: Color = DS.aiIris
    ) -> Text {
        Text(attributedString(for: raw, isStreaming: isStreaming, isDarkSurface: isDarkSurface, accent: accent))
    }
}

private struct AICodeBlockView: View {
    let language: String
    let code: String
    var isDarkSurface: Bool = false
    @State private var copied = false

    var body: some View {
        let headerBg = isDarkSurface ? Color.white.opacity(0.08) : DS.surfaceMuted.opacity(0.85)
        let bodyBg = isDarkSurface ? Color.black.opacity(0.28) : DS.surface.opacity(0.85)
        let borderCol = isDarkSurface ? Color.white.opacity(0.14) : DS.borderSubtle
        let codeInk = isDarkSurface ? Color(hex: 0xF1F5F9) : DS.inkPrimary
        let metaInk = isDarkSurface ? Color(hex: 0x94A3B8) : DS.inkTertiary

        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text(language.isEmpty ? "code" : language)
                    .font(.system(size: 10, weight: .semibold, design: .monospaced))
                    .foregroundStyle(metaInk)
                Spacer()
                Button {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(code, forType: .string)
                    withAnimation(DS.springSnappy) { copied = true }
                    DispatchQueue.main.asyncAfter(deadline: .now() + 1.4) {
                        withAnimation(DS.springSnappy) { copied = false }
                    }
                } label: {
                    HStack(spacing: 3) {
                        Image(systemName: copied ? "checkmark" : "doc.on.doc")
                            .font(.system(size: 9))
                        Text(copied ? "已复制" : "复制代码")
                            .font(.system(size: 10, weight: .medium))
                    }
                    .foregroundStyle(copied ? DS.sage : metaInk)
                }
                .buttonStyle(.plain)
                .pointingHand()
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .background(headerBg)

            Divider().opacity(isDarkSurface ? 0.25 : 0.6)

            ScrollView(.horizontal, showsIndicators: true) {
                Text(code)
                    .font(.system(size: 11.5, design: .monospaced))
                    .foregroundStyle(codeInk)
                    .lineSpacing(3.5)
                    .fixedSize(horizontal: true, vertical: true)
                    .padding(10)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .background(bodyBg)
        }
        .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).strokeBorder(borderCol, lineWidth: 1))
    }
}

private struct AIMarkdownTableView: View {
    let headers: [String]
    let alignments: [MDTableColumnAlignment]
    let rows: [[String]]
    var isStreaming: Bool = false
    var isDarkSurface: Bool = false
    var accent: Color = DS.aiIris

    /// Estimate readable column width from CJK/ASCII visual length so narrow label columns stay compact
    /// and description columns never crush into 1-char vertical towers!
    private var columnWidths: [CGFloat] {
        headers.indices.map { c in
            var maxScore: Double = visualWeight(headers[c])
            for r in rows.prefix(24) where c < r.count {
                maxScore = max(maxScore, visualWeight(r[c]))
            }
            let rawPt = CGFloat(maxScore) * 6.8 + 20
            return min(260, max(68, rawPt))
        }
    }

    private func visualWeight(_ raw: String) -> Double {
        let stripped = raw
            .replacingOccurrences(of: "**", with: "")
            .replacingOccurrences(of: "`", with: "")
        var score = 0.0
        for scalar in stripped.unicodeScalars {
            if scalar.value == 0x0A { break }
            score += scalar.value > 0x2E7F ? 1.85 : 1.0
            if score >= 36 { break }
        }
        return score
    }

    private func alignmentFor(_ col: Int) -> MDTableColumnAlignment {
        col < alignments.count ? alignments[col] : .leading
    }

    var body: some View {
        let headerBg = isDarkSurface ? Color.white.opacity(0.11) : DS.surfaceMuted.opacity(0.88)
        let rowBgEven = isDarkSurface ? Color.white.opacity(0.035) : DS.surface.opacity(0.76)
        let rowBgOdd = isDarkSurface ? Color.white.opacity(0.065) : DS.surfaceMuted.opacity(0.32)
        let borderCol = isDarkSurface ? Color.white.opacity(0.15) : DS.borderSubtle
        let hairline = isDarkSurface ? Color.white.opacity(0.10) : DS.borderSubtle.opacity(0.65)
        let headerInk = isDarkSurface ? Color(hex: 0xF8FAFC) : DS.inkPrimary
        let cellInk = isDarkSurface ? Color(hex: 0xCBD5E1) : DS.inkSecondary

        let widths = columnWidths
        let totalWidth = widths.reduce(0, +)
        let useHorizontalScroll = headers.count >= 4 || totalWidth > 540

        Group {
            if useHorizontalScroll {
                ScrollView(.horizontal, showsIndicators: true) {
                    tableBody(
                        widths: widths,
                        fixedWidths: true,
                        headerBg: headerBg,
                        rowBgEven: rowBgEven,
                        rowBgOdd: rowBgOdd,
                        hairline: hairline,
                        headerInk: headerInk,
                        cellInk: cellInk
                    )
                }
            } else {
                tableBody(
                    widths: widths,
                    fixedWidths: false,
                    headerBg: headerBg,
                    rowBgEven: rowBgEven,
                    rowBgOdd: rowBgOdd,
                    hairline: hairline,
                    headerInk: headerInk,
                    cellInk: cellInk
                )
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(borderCol, lineWidth: 1))
    }

    private func tableBody(
        widths: [CGFloat],
        fixedWidths: Bool,
        headerBg: Color,
        rowBgEven: Color,
        rowBgOdd: Color,
        hairline: Color,
        headerInk: Color,
        cellInk: Color
    ) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .top, spacing: 0) {
                ForEach(headers.indices, id: \.self) { c in
                    let align = alignmentFor(c)
                    AIMarkdownInlineFormatter.renderText(headers[c], isStreaming: isStreaming, isDarkSurface: isDarkSurface, accent: accent)
                        .font(.system(size: 11, weight: .bold))
                        .foregroundStyle(headerInk)
                        .multilineTextAlignment(align.textAlignment)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.horizontal, 9)
                        .padding(.vertical, 6.5)
                        .frame(
                            minWidth: fixedWidths ? widths[c] : 64,
                            maxWidth: fixedWidths ? widths[c] : .infinity,
                            alignment: align.swiftUIAlignment
                        )
                    if c < headers.count - 1 {
                        Rectangle().fill(hairline).frame(width: 0.5)
                    }
                }
            }
            .background(headerBg)

            ForEach(rows.indices, id: \.self) { r in
                Rectangle().fill(hairline).frame(height: 0.5)
                HStack(alignment: .top, spacing: 0) {
                    ForEach(headers.indices, id: \.self) { c in
                        let val = c < rows[r].count ? rows[r][c] : ""
                        let align = alignmentFor(c)
                        AIMarkdownInlineFormatter.renderText(val, isStreaming: isStreaming, isDarkSurface: isDarkSurface, accent: accent)
                            .font(.system(size: 11.2))
                            .foregroundStyle(cellInk)
                            .lineSpacing(3)
                            .multilineTextAlignment(align.textAlignment)
                            .fixedSize(horizontal: false, vertical: true)
                            .padding(.horizontal, 9)
                            .padding(.vertical, 6)
                            .frame(
                                minWidth: fixedWidths ? widths[c] : 64,
                                maxWidth: fixedWidths ? widths[c] : .infinity,
                                alignment: align.swiftUIAlignment
                            )
                        if c < headers.count - 1 {
                            Rectangle().fill(hairline).frame(width: 0.5)
                        }
                    }
                }
                .background(r.isMultiple(of: 2) ? rowBgEven : rowBgOdd)
            }
        }
    }
}

// MARK: - Global Quick Capture Panel View

struct GlobalQuickCapturePanelView: View {
    @EnvironmentObject var store: AppStore
    @EnvironmentObject var ai: AIEngine

    var onClose: () -> Void

    var body: some View {
        VStack(spacing: 8) {
            QuickCaptureBar(isSpotlightStyle: true, initialAIMode: false) {
                onClose()
            }
            HStack(spacing: 12) {
                Label("Enter 本地落盘", systemImage: "return")
                Label("Tab / `/` 切至 AI", systemImage: "sparkles")
                Spacer()
                Button(action: onClose) {
                    Label("关闭 (\(store.settings.quickCaptureGlobalShortcut.displayString))", systemImage: "xmark.circle")
                }
                .buttonStyle(.plain)
                .pointingHand()
            }
            .font(.system(size: 11, weight: .medium))
            .foregroundStyle(DS.inkSecondary)
            .padding(.horizontal, 12)
            .padding(.vertical, 5)
            .background(Capsule().fill(DS.surfaceElevated.opacity(0.92)))
            .overlay(Capsule().strokeBorder(DS.borderSubtle, lineWidth: 1))
        }
        .padding(10)
        .preferredColorScheme(store.settings.appearance.colorScheme)
        .onKeyPress(.escape) {
            onClose()
            return .handled
        }
    }
}

// MARK: - Background Execution Status Capsule

struct AIBackgroundCapsule: View {
    @EnvironmentObject var store: AppStore
    @EnvironmentObject var ai: AIEngine

    var body: some View {
        HStack(spacing: 10) {
            if case .thinking = ai.phase {
                StreamingWaveBadge(tint: store.settings.dockAuroraTheme.primaryAccent)
            } else {
                Image(systemName: "exclamationmark.bubble.fill")
                    .foregroundStyle(DS.warmAmber)
            }

            Button {
                GlobalOverlayController.shared.toggleGlobalAI()
            } label: {
                Text(ai.backgroundStatusText.isEmpty ? "AI 后台生成中" : ai.backgroundStatusText)
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(DS.inkPrimary)
                    .lineLimit(1)
            }
            .buttonStyle(.plain)
            .pointingHand()

            Button {
                ai.stopExecution(store: store)
            } label: {
                Text("停止")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(DS.danger)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3.5)
                    .background(Capsule().fill(DS.dangerSoft))
            }
            .buttonStyle(TactileButtonStyle())
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(
            ZStack {
                NativeGlassView(material: .hudWindow, blendingMode: .behindWindow, state: .active)
                Capsule(style: .continuous).fill(DS.surfaceElevated.opacity(0.55))
            }
            .clipShape(Capsule(style: .continuous))
            .shadow(color: Color.black.opacity(0.16), radius: 14, y: 6)
        )
        .overlay(Capsule().strokeBorder(store.settings.dockAuroraTheme.primaryAccent.opacity(0.42), lineWidth: 1.1))
    }
}
