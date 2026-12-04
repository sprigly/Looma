import SwiftUI

// MARK: - Native 3-Style macOS Launch Splash Overlay (GPU-friendly, zero startup delay, click-to-skip)

struct LaunchSplashOverlay: View {
    let style: LaunchSplashStyle
    var onFinished: () -> Void

    @Environment(\.colorScheme) private var colorScheme

    @State private var iconScale: CGFloat = 0.76
    @State private var iconOffsetY: CGFloat = 8
    @State private var iconOpacity: Double = 0
    @State private var starRotation: Double = -18
    @State private var starScale: CGFloat = 0.82
    @State private var dotOpacity: Double = 0
    @State private var shimmerProgress: CGFloat = -1.4

    @State private var auraOpacity: Double = 0
    @State private var auraScale: CGFloat = 0.6
    @State private var pulseRingOpacity: Double = 0
    @State private var pulseRingScale: CGFloat = 0.82

    @State private var titleOpacity: Double = 0
    @State private var titleOffsetY: CGFloat = 10
    @State private var titleBlur: CGFloat = 4
    @State private var versionOpacity: Double = 0
    @State private var versionOffsetY: CGFloat = 6

    @State private var overlayOpacity: Double = 1
    @State private var overlayScale: CGFloat = 1
    @State private var overlayOffsetY: CGFloat = 0
    @State private var overlayBlur: CGFloat = 0

    @State private var didComplete: Bool = false
    @State private var animationTask: Task<Void, Never>? = nil

    private var isDark: Bool { colorScheme == .dark }

    var body: some View {
        ZStack {
            DS.canvas
                .ignoresSafeArea()

            // Ambient Indigo & Warm Amber Glows
            Circle()
                .fill(
                    RadialGradient(
                        colors: [
                            (isDark ? Color(hex: 0x748FFC, alpha: 0.34) : Color(hex: 0x3B5BDB, alpha: 0.20)),
                            (isDark ? Color(hex: 0xA78BFA, alpha: 0.14) : Color(hex: 0x7C3AED, alpha: 0.09)),
                            .clear
                        ],
                        center: .center,
                        startRadius: 6,
                        endRadius: 96
                    )
                )
                .frame(width: 192, height: 192)
                .blur(radius: 22)
                .opacity(auraOpacity)
                .scaleEffect(auraScale)

            Circle()
                .fill(
                    RadialGradient(
                        colors: [
                            Color(hex: 0xF59E0B, alpha: isDark ? 0.25 : 0.20),
                            .clear
                        ],
                        center: .center,
                        startRadius: 4,
                        endRadius: 66
                    )
                )
                .frame(width: 132, height: 132)
                .blur(radius: 20)
                .offset(x: 34, y: -32)
                .opacity(auraOpacity)
                .scaleEffect(auraScale)

            // Expanding Pulse Ring (Style A: Starlight Reveal)
            if style == .starlightReveal {
                RoundedRectangle(cornerRadius: 28, style: .continuous)
                    .strokeBorder(DS.accent.opacity(0.45), lineWidth: 1.5)
                    .frame(width: 102, height: 102)
                    .offset(y: -30)
                    .opacity(pulseRingOpacity)
                    .scaleEffect(pulseRingScale)
            }

            VStack(spacing: 0) {
                // Hero Brand Icon with animated 4-point star & specular sweep
                animatedBrandIcon
                    .frame(width: 82, height: 82)
                    .scaleEffect(iconScale)
                    .offset(y: iconOffsetY)
                    .opacity(iconOpacity)
                    .shadow(
                        color: Color(hex: 0x4338CA, alpha: isDark ? 0.42 : 0.26),
                        radius: 18,
                        x: 0,
                        y: 10
                    )
                    .padding(.bottom, 16)

                // Brand Title + Subtitle
                VStack(spacing: 5) {
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Text("拾光")
                            .font(.system(size: 23, weight: .bold))
                            .foregroundStyle(DS.inkPrimary)
                        Text("·")
                            .font(.system(size: 21, weight: .bold))
                            .foregroundStyle(DS.warmAmber)
                        Text("Looma")
                            .font(.system(size: 20, weight: .semibold, design: .rounded))
                            .foregroundStyle(DS.inkSecondary)
                    }

                    Text("捕捉灵光，从容推进每一件在意的事")
                        .font(.system(size: 12.5, weight: .medium))
                        .foregroundStyle(DS.inkSecondary.opacity(0.85))
                }
                .opacity(titleOpacity)
                .offset(y: titleOffsetY)
                .blur(radius: titleBlur)

                // Crisp Version Pill
                Text(AppVersionInfo.displayVersion)
                    .font(.system(size: 11, weight: .semibold, design: .monospaced))
                    .foregroundStyle(DS.inkTertiary)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 3)
                    .background(Capsule().fill(DS.surfaceMuted.opacity(0.9)))
                    .padding(.top, 14)
                    .opacity(versionOpacity)
                    .offset(y: versionOffsetY)
            }
        }
        .opacity(overlayOpacity)
        .scaleEffect(overlayScale)
        .offset(y: overlayOffsetY)
        .blur(radius: overlayBlur)
        .contentShape(Rectangle())
        .onTapGesture {
            skipImmediately()
        }
        .onAppear {
            startSequence()
        }
        .onDisappear {
            animationTask?.cancel()
            animationTask = nil
        }
        .accessibilityLabel("拾光启动开屏动画")
        .accessibilityHint("点击任意处可跳过")
    }

    // MARK: - Animated Hero Icon (Exact 1:1 Match with AppIcon.icns)

    private var animatedBrandIcon: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .fill(
                    LinearGradient(
                        colors: [
                            Color(red: 0.16, green: 0.22, blue: 0.54),
                            Color(red: 0.29, green: 0.34, blue: 0.85),
                            Color(red: 0.48, green: 0.28, blue: 0.86)
                        ],
                        startPoint: .bottomLeading,
                        endPoint: .topTrailing
                    )
                )

            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .fill(
                    RadialGradient(
                        colors: [
                            Color(red: 0.99, green: 0.78, blue: 0.42, opacity: 0.50),
                            .clear
                        ],
                        center: UnitPoint(x: 0.82, y: 0.18),
                        startRadius: 0,
                        endRadius: 54
                    )
                )

            // Four-point star
            FourPointStarShape()
                .fill(Color(red: 1.0, green: 0.99, blue: 0.96, opacity: 0.97))
                .frame(width: 50, height: 50)
                .shadow(color: Color.black.opacity(0.24), radius: 5, x: 0, y: 2)
                .rotationEffect(.degrees(starRotation))
                .scaleEffect(starScale)

            // Golden spark dot
            Circle()
                .fill(Color(red: 0.99, green: 0.80, blue: 0.38))
                .frame(width: 8.5, height: 8.5)
                .offset(x: 18, y: -18)
                .opacity(dotOpacity)

            // Specular diagonal shimmer bar (Style B: Aurora Sweep)
            if style == .auroraSweep {
                Rectangle()
                    .fill(
                        LinearGradient(
                            colors: [.clear, Color.white.opacity(0.45), .clear],
                            startPoint: .leading,
                            endPoint: .trailing
                        )
                    )
                    .frame(width: 36, height: 130)
                    .rotationEffect(.degrees(22))
                    .offset(x: shimmerProgress * 95)
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .strokeBorder(Color.white.opacity(0.25), lineWidth: 1.2)
                .allowsHitTesting(false)
        )
    }

    // MARK: - Animation Choreography

    private func startSequence() {
        animationTask?.cancel()
        didComplete = false

        animationTask = Task { @MainActor in
            switch style {
            case .starlightReveal:
                // Style A (~1.05s): Spring icon + expanding starlight ring + blur-to-sharp title + radial zoom fade
                iconScale = 0.76
                iconOffsetY = 8
                starRotation = -18
                starScale = 0.82
                dotOpacity = 0

                try? await Task.sleep(nanoseconds: 30_000_000)
                guard !Task.isCancelled else { return }
                withAnimation(.spring(response: 0.38, dampingFraction: 0.76)) {
                    iconOpacity = 1
                    iconScale = 1.0
                    iconOffsetY = 0
                    starRotation = 0
                    starScale = 1.0
                }
                withAnimation(.easeOut(duration: 0.52)) {
                    auraOpacity = 1
                    auraScale = 1.08
                }
                withAnimation(.easeOut(duration: 0.58)) {
                    pulseRingOpacity = 0.65
                    pulseRingScale = 1.42
                }

                try? await Task.sleep(nanoseconds: 160_000_000)
                guard !Task.isCancelled else { return }
                withAnimation(.easeOut(duration: 0.24)) {
                    dotOpacity = 1
                    pulseRingOpacity = 0
                }
                withAnimation(.easeOut(duration: 0.34)) {
                    titleOpacity = 1
                    titleOffsetY = 0
                    titleBlur = 0
                }

                try? await Task.sleep(nanoseconds: 120_000_000)
                guard !Task.isCancelled else { return }
                withAnimation(.easeOut(duration: 0.26)) {
                    versionOpacity = 0.85
                    versionOffsetY = 0
                }

                try? await Task.sleep(nanoseconds: 450_000_000)
                guard !Task.isCancelled else { return }
                withAnimation(.easeOut(duration: 0.28)) {
                    overlayOpacity = 0
                    overlayScale = 1.055
                }
                try? await Task.sleep(nanoseconds: 290_000_000)
                finishIfNeeded()

            case .auroraSweep:
                // Style B (~0.85s): Crisp fast emergence + diagonal specular light sweep + frosted dissolve
                iconScale = 0.88
                iconOffsetY = 0
                starRotation = 0
                starScale = 1.0
                dotOpacity = 1
                shimmerProgress = -1.4

                try? await Task.sleep(nanoseconds: 20_000_000)
                guard !Task.isCancelled else { return }
                withAnimation(.easeOut(duration: 0.24)) {
                    iconOpacity = 1
                    iconScale = 1.0
                    auraOpacity = 0.85
                    auraScale = 1.15
                    titleOpacity = 1
                    titleOffsetY = 0
                    titleBlur = 0
                    versionOpacity = 0.8
                    versionOffsetY = 0
                }

                try? await Task.sleep(nanoseconds: 130_000_000)
                guard !Task.isCancelled else { return }
                withAnimation(.easeInOut(duration: 0.40)) {
                    shimmerProgress = 1.6
                }

                try? await Task.sleep(nanoseconds: 430_000_000)
                guard !Task.isCancelled else { return }
                withAnimation(.easeOut(duration: 0.25)) {
                    overlayOpacity = 0
                    overlayBlur = 8
                }
                try? await Task.sleep(nanoseconds: 260_000_000)
                finishIfNeeded()

            case .paperCurtain:
                // Style C (~1.30s): Calm warm blossom + rotating star settling + gentle upward curtain lift
                iconScale = 0.68
                iconOffsetY = 14
                starRotation = -45
                starScale = 0.58
                dotOpacity = 0

                try? await Task.sleep(nanoseconds: 30_000_000)
                guard !Task.isCancelled else { return }
                withAnimation(.easeOut(duration: 0.62)) {
                    auraOpacity = 0.95
                    auraScale = 1.18
                }
                withAnimation(.spring(response: 0.52, dampingFraction: 0.84)) {
                    iconOpacity = 1
                    iconScale = 1.0
                    iconOffsetY = 0
                    starRotation = 0
                    starScale = 1.0
                }

                try? await Task.sleep(nanoseconds: 250_000_000)
                guard !Task.isCancelled else { return }
                withAnimation(.easeOut(duration: 0.28)) {
                    dotOpacity = 1
                }
                withAnimation(.easeOut(duration: 0.42)) {
                    titleOpacity = 1
                    titleOffsetY = 0
                    titleBlur = 0
                }

                try? await Task.sleep(nanoseconds: 160_000_000)
                guard !Task.isCancelled else { return }
                withAnimation(.easeOut(duration: 0.30)) {
                    versionOpacity = 0.85
                    versionOffsetY = 0
                }

                try? await Task.sleep(nanoseconds: 500_000_000)
                guard !Task.isCancelled else { return }
                withAnimation(.easeInOut(duration: 0.34)) {
                    overlayOpacity = 0
                    overlayOffsetY = -18
                    overlayScale = 1.02
                }
                try? await Task.sleep(nanoseconds: 350_000_000)
                finishIfNeeded()

            case .off:
                finishIfNeeded()
            }
        }
    }

    private func skipImmediately() {
        animationTask?.cancel()
        withAnimation(.easeOut(duration: 0.16)) {
            overlayOpacity = 0
        }
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 170_000_000)
            finishIfNeeded()
        }
    }

    private func finishIfNeeded() {
        guard !didComplete else { return }
        didComplete = true
        onFinished()
    }
}

private struct FourPointStarShape: Shape {
    func path(in rect: CGRect) -> Path {
        let cx = rect.midX
        let cy = rect.midY
        let outerR = min(rect.width, rect.height) * 0.5
        let innerR = outerR * 0.34

        var p = Path()
        p.move(to: CGPoint(x: cx, y: cy - outerR))
        p.addQuadCurve(to: CGPoint(x: cx + outerR, y: cy), control: CGPoint(x: cx + innerR, y: cy - innerR))
        p.addQuadCurve(to: CGPoint(x: cx, y: cy + outerR), control: CGPoint(x: cx + innerR, y: cy + innerR))
        p.addQuadCurve(to: CGPoint(x: cx - outerR, y: cy), control: CGPoint(x: cx - innerR, y: cy + innerR))
        p.addQuadCurve(to: CGPoint(x: cx, y: cy - outerR), control: CGPoint(x: cx - innerR, y: cy - innerR))
        p.closeSubpath()
        return p
    }
}
