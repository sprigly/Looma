import SwiftUI

// MARK: - Hero Quick Capture Bar (Zero-Latency Local + Explicit AI Switch)

struct QuickCaptureBar: View {
    @EnvironmentObject var store: AppStore
    @EnvironmentObject var ai: AIEngine

    @State private var text: String = ""
    @State private var isAIMode: Bool = false
    @FocusState private var isFocused: Bool
    @Namespace private var modeNS

    var isSpotlightStyle: Bool = false
    var initialAIMode: Bool = false
    var onSubmitted: (() -> Void)? = nil

    private var canUseAI: Bool {
        store.settings.aiEnabled
    }

    private var effectiveAIMode: Bool {
        canUseAI && (isAIMode || text.hasPrefix("/"))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                // Mode icon with fluid transition
                ZStack {
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(effectiveAIMode ? AnyShapeStyle(DS.aiGradient) : AnyShapeStyle(DS.surfaceMuted))
                        .frame(width: 28, height: 28)
                    Image(systemName: effectiveAIMode ? "sparkles" : "bolt.fill")
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundStyle(effectiveAIMode ? .white : DS.warmAmber)
                        .contentTransition(.symbolEffect(.replace))
                }
                .animation(DS.springSnappy, value: effectiveAIMode)

                // Input field
                TextField(
                    effectiveAIMode
                        ? "自然语言查询或更新全库项目与任务（如：把注册小程序改约到下周一）…"
                        : "随手记一句想法，回车零延迟落盘…  （按 Tab 或输入 / 切换 AI 副驾）",
                    text: $text
                )
                .textFieldStyle(.plain)
                .font(.system(size: isSpotlightStyle ? 14 : 13))
                .foregroundStyle(DS.inkPrimary)
                .focused($isFocused)
                .onSubmit { submit() }
                .onKeyPress(.tab) {
                    guard canUseAI else { return .ignored }
                    withAnimation(DS.springSnappy) {
                        isAIMode.toggle()
                    }
                    return .handled
                }

                // Mode Switch Segmented Pill
                if canUseAI {
                    HStack(spacing: 2) {
                        modePill(title: "本地快记", active: !effectiveAIMode) {
                            withAnimation(DS.springSnappy) {
                                isAIMode = false
                                if text.hasPrefix("/") { text.removeFirst() }
                            }
                        }
                        modePill(title: "AI 模式", active: effectiveAIMode, isAI: true) {
                            withAnimation(DS.springSnappy) {
                                isAIMode = true
                            }
                        }
                    }
                    .padding(2.5)
                    .background(Capsule(style: .continuous).fill(DS.surfaceMuted))
                }

                // Primary Submit Button
                Button(action: submit) {
                    HStack(spacing: 4) {
                        Text(effectiveAIMode ? "执行" : "记下来")
                            .font(.system(size: 12, weight: .semibold))
                        Image(systemName: effectiveAIMode ? "arrow.up" : "return")
                            .font(.system(size: 10, weight: .bold))
                    }
                    .foregroundStyle(.white)
                    .padding(.horizontal, 11)
                    .padding(.vertical, 6)
                    .background(
                        Capsule(style: .continuous)
                            .fill(effectiveAIMode ? AnyShapeStyle(DS.aiGradient) : AnyShapeStyle(DS.inkPrimary))
                    )
                    .opacity(text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? 0.45 : 1.0)
                }
                .buttonStyle(TactileButtonStyle())
                .disabled(text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, isSpotlightStyle ? 10 : 8.5)
            .background(
                RoundedRectangle(cornerRadius: DS.radiusLarge, style: .continuous)
                    .fill(DS.surfaceElevated)
                    .shadow(
                        color: effectiveAIMode ? DS.aiIris.opacity(0.14) : Color.black.opacity(isSpotlightStyle ? 0.14 : 0.045),
                        radius: isSpotlightStyle ? 18 : 6,
                        x: 0,
                        y: isSpotlightStyle ? 8 : 2
                    )
            )
            .overlay(
                RoundedRectangle(cornerRadius: DS.radiusLarge, style: .continuous)
                    .strokeBorder(
                        effectiveAIMode
                            ? AnyShapeStyle(DS.aiGradient)
                            : AnyShapeStyle(isFocused ? DS.accent.opacity(0.45) : DS.borderMedium),
                        lineWidth: effectiveAIMode ? 1.6 : 1
                    )
            )

            // Contextual Quick Hints strip when AI mode is active
            if effectiveAIMode {
                HStack(spacing: 7) {
                    HStack(spacing: 4) {
                        Circle().fill(DS.aiIris).frame(width: 6, height: 6)
                        Text("L0 索引就绪（\(store.activeProjects.count) 个进行中项目）")
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(DS.aiIris)
                    }
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3.5)
                    .background(Capsule().fill(DS.aiSoft))

                    Spacer(minLength: 4)

                    aiExampleChip("今天有哪些待跟进？")
                    aiExampleChip("总结各项目下一步进展")
                    aiExampleChip("帮我把刚想到的灵感拆成任务")
                }
                .transition(.move(edge: .top).combined(with: .opacity))
            }
        }
        .onAppear {
            isAIMode = initialAIMode && canUseAI
            if isSpotlightStyle {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) {
                    isFocused = true
                }
            }
        }
    }

    private func modePill(title: String, active: Bool, isAI: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 11.5, weight: active ? .semibold : .medium))
                .foregroundStyle(active ? (isAI ? DS.aiIris : DS.inkPrimary) : DS.inkTertiary)
                .padding(.horizontal, 9)
                .padding(.vertical, 4.5)
                .background {
                    if active {
                        Capsule(style: .continuous)
                            .fill(DS.surfaceElevated)
                            .shadow(color: Color.black.opacity(0.06), radius: 3, y: 1)
                            .matchedGeometryEffect(id: "capture-mode-pill", in: modeNS)
                    }
                }
        }
        .buttonStyle(.plain)
        .pointingHand()
    }

    private func aiExampleChip(_ prompt: String) -> some View {
        Button {
            text = prompt
            submit()
        } label: {
            Text(prompt)
                .font(.system(size: 11))
                .foregroundStyle(DS.inkSecondary)
                .padding(.horizontal, 8)
                .padding(.vertical, 3.5)
                .background(Capsule().fill(DS.surface))
                .overlay(Capsule().strokeBorder(DS.borderSubtle, lineWidth: 1))
        }
        .buttonStyle(TactileButtonStyle())
    }

    private func submit() {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }

        if effectiveAIMode {
            let cleanPrompt = trimmed.hasPrefix("/") ? String(trimmed.dropFirst()).trimmingCharacters(in: .whitespaces) : trimmed
            text = ""
            onSubmitted?()
            ai.openQuickCommand()
            ai.submitPrompt(cleanPrompt, store: store)
            GlobalOverlayController.shared.showAIPanelIfNeeded()
        } else {
            _ = store.addQuickIdea(trimmed)
            text = ""
            onSubmitted?()
        }
    }
}

// MARK: - Centered Global Quick Capture Overlay (PRD §6.1)

struct SpotlightQuickCaptureOverlay: View {
    @EnvironmentObject var store: AppStore
    @EnvironmentObject var ai: AIEngine

    var body: some View {
        ZStack(alignment: .top) {
            Color.black.opacity(0.24)
                .ignoresSafeArea()
                .onTapGesture {
                    withAnimation(DS.springSnappy) {
                        store.isSpotlightOpen = false
                    }
                }

            VStack(spacing: 10) {
                QuickCaptureBar(
                    isSpotlightStyle: true,
                    initialAIMode: store.spotlightInitialAIMode
                ) {
                    withAnimation(DS.springSnappy) {
                        store.isSpotlightOpen = false
                    }
                }
                HStack(spacing: 14) {
                    Label("Enter 立即本地落盘", systemImage: "return")
                    Label("Tab / `/` 切换 AI", systemImage: "sparkles")
                    Label("Esc 关闭", systemImage: "escape")
                }
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(.white.opacity(0.88))
                .padding(.horizontal, 12)
                .padding(.vertical, 5)
                .background(Capsule().fill(Color.black.opacity(0.42)))
            }
            .frame(maxWidth: 660)
            .padding(.top, 92)
            .padding(.horizontal, 24)
            .transition(.asymmetric(
                insertion: .scale(scale: 0.96, anchor: .top).combined(with: .opacity).combined(with: .offset(y: -14)),
                removal: .scale(scale: 0.97, anchor: .top).combined(with: .opacity)
            ))
        }
    }
}
