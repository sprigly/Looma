import SwiftUI
import AppKit

// MARK: - Hex Color Helper

extension Color {
    init(hex: UInt32, alpha: Double = 1.0) {
        let r = Double((hex >> 16) & 0xFF) / 255.0
        let g = Double((hex >> 8) & 0xFF) / 255.0
        let b = Double(hex & 0xFF) / 255.0
        self.init(.sRGB, red: r, green: g, blue: b, opacity: alpha)
    }

    static func adaptive(light: UInt32, dark: UInt32, lightAlpha: Double = 1.0, darkAlpha: Double = 1.0) -> Color {
        let lr = CGFloat((light >> 16) & 0xFF) / 255.0
        let lg = CGFloat((light >> 8) & 0xFF) / 255.0
        let lb = CGFloat(light & 0xFF) / 255.0
        let dr = CGFloat((dark >> 16) & 0xFF) / 255.0
        let dg = CGFloat((dark >> 8) & 0xFF) / 255.0
        let db = CGFloat(dark & 0xFF) / 255.0

        let lightNS = NSColor(srgbRed: lr, green: lg, blue: lb, alpha: lightAlpha)
        let darkNS = NSColor(srgbRed: dr, green: dg, blue: db, alpha: darkAlpha)

        return Color(nsColor: NSColor(name: nil) { appearance in
            appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? darkNS : lightNS
        })
    }
}

// MARK: - Design Tokens

enum DS {
    // Surfaces
    static let canvas = Color.adaptive(light: 0xF6F5F0, dark: 0x131417)
    static let sidebarTint = Color.adaptive(light: 0xEFEDE7, dark: 0x181A1F, lightAlpha: 0.78, darkAlpha: 0.84)
    static let surface = Color.adaptive(light: 0xFFFFFF, dark: 0x1D1F25)
    static let surfaceElevated = Color.adaptive(light: 0xFFFFFF, dark: 0x23262E)
    static let surfaceMuted = Color.adaptive(light: 0xF0EEE8, dark: 0x191B20)
    static let surfaceHover = Color.adaptive(light: 0xFAF9F6, dark: 0x252831)

    // Borders
    static let borderSubtle = Color.adaptive(light: 0x1C1917, dark: 0xFFFFFF, lightAlpha: 0.075, darkAlpha: 0.08)
    static let borderMedium = Color.adaptive(light: 0x1C1917, dark: 0xFFFFFF, lightAlpha: 0.14, darkAlpha: 0.15)

    // Typography Ink
    static let inkPrimary = Color.adaptive(light: 0x1C1917, dark: 0xF4F3EE)
    static let inkSecondary = Color.adaptive(light: 0x57534E, dark: 0xA8A49E)
    static let inkTertiary = Color.adaptive(light: 0x8C857D, dark: 0x6E6C68)

    // Semantic Accents
    static let accent = Color.adaptive(light: 0x3B5BDB, dark: 0x748FFC)
    static let accentSoft = Color.adaptive(light: 0x3B5BDB, dark: 0x748FFC, lightAlpha: 0.10, darkAlpha: 0.16)

    static let warmAmber = Color.adaptive(light: 0xC26709, dark: 0xF59E0B)
    static let warmAmberSoft = Color.adaptive(light: 0xFEF3C7, dark: 0xF59E0B, lightAlpha: 0.85, darkAlpha: 0.15)
    static let warmAmberBorder = Color.adaptive(light: 0xF59E0B, dark: 0xF59E0B, lightAlpha: 0.28, darkAlpha: 0.30)

    static let sage = Color.adaptive(light: 0x15803D, dark: 0x34D399)
    static let sageSoft = Color.adaptive(light: 0xDCFCE7, dark: 0x34D399, lightAlpha: 0.80, darkAlpha: 0.15)

    static let aiIris = Color.adaptive(light: 0x6D28D9, dark: 0xA78BFA)
    static let aiIndigo = Color.adaptive(light: 0x4338CA, dark: 0x818CF8)
    static let aiSoft = Color.adaptive(light: 0x7C3AED, dark: 0xA78BFA, lightAlpha: 0.10, darkAlpha: 0.18)

    static let danger = Color.adaptive(light: 0xDC2626, dark: 0xF87171)
    static let dangerSoft = Color.adaptive(light: 0xFEE2E2, dark: 0xF87171, lightAlpha: 0.85, darkAlpha: 0.16)

    // Gradients
    static let aiGradient = LinearGradient(
        colors: [aiIris, aiIndigo, accent],
        startPoint: .topLeading,
        endPoint: .bottomTrailing
    )

    static let warmHandoffGradient = LinearGradient(
        colors: [
            Color.adaptive(light: 0xFFFBEB, dark: 0x262118),
            Color.adaptive(light: 0xFEF7E0, dark: 0x221E18)
        ],
        startPoint: .leading,
        endPoint: .trailing
    )

    // Motion Presets (Crisp, low-overshoot, 120fps-friendly)
    static let springSnappy = Animation.spring(response: 0.24, dampingFraction: 0.86)
    static let springFluid = Animation.spring(response: 0.34, dampingFraction: 0.86)
    static let springGentle = Animation.spring(response: 0.42, dampingFraction: 0.90)
    static let springBouncy = Animation.spring(response: 0.32, dampingFraction: 0.72)

    // Radii (Tightened for crisp desktop craft)
    static let radiusSmall: CGFloat = 7
    static let radiusMedium: CGFloat = 10
    static let radiusLarge: CGFloat = 13
    static let radiusXL: CGFloat = 16
}

// MARK: - Native macOS Glass Material

struct NativeGlassView: NSViewRepresentable {
    var material: NSVisualEffectView.Material = .sidebar
    var blendingMode: NSVisualEffectView.BlendingMode = .behindWindow
    var state: NSVisualEffectView.State = .followsWindowActiveState
    var isEmphasized: Bool = false

    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.material = material
        view.blendingMode = blendingMode
        view.state = state
        view.isEmphasized = isEmphasized
        view.wantsLayer = true
        return view
    }

    func updateNSView(_ nsView: NSVisualEffectView, context: Context) {
        if nsView.material != material { nsView.material = material }
        if nsView.blendingMode != blendingMode { nsView.blendingMode = blendingMode }
        if nsView.state != state { nsView.state = state }
        if nsView.isEmphasized != isEmphasized { nsView.isEmphasized = isEmphasized }
    }
}

// MARK: - Dedicated Top-Only Window Drag Handle (Prevents 3-finger drag anywhere else!)

struct WindowDragHandle: NSViewRepresentable {
    func makeNSView(context: Context) -> DragHandleNSView {
        DragHandleNSView()
    }

    func updateNSView(_ nsView: DragHandleNSView, context: Context) {}

    final class DragHandleNSView: NSView {
        override var mouseDownCanMoveWindow: Bool { true }

        override func mouseDown(with event: NSEvent) {
            window?.performDrag(with: event)
        }
    }
}

// MARK: - Hardware-Accelerated Craft Card Modifier
// Shadow is attached ONLY to the background shape (hardware shadowPath),
// eliminating offscreen alpha-channel compositing of text & subviews during scroll!

struct CraftCardModifier: ViewModifier {
    var cornerRadius: CGFloat = DS.radiusLarge
    var isHovered: Bool = false
    var isHighlighted: Bool = false
    var fill: Color = DS.surface

    func body(content: Content) -> some View {
        content
            .background(
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .fill(isHovered ? DS.surfaceHover : fill)
                    .shadow(color: Color.black.opacity(0.045), radius: 3, x: 0, y: 1.5)
            )
            .overlay(
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .strokeBorder(
                        isHighlighted ? DS.accent.opacity(0.55) : (isHovered ? DS.borderMedium : DS.borderSubtle),
                        lineWidth: isHighlighted ? 1.5 : 1
                    )
            )
    }
}

extension View {
    func craftCard(
        cornerRadius: CGFloat = DS.radiusLarge,
        isHovered: Bool = false,
        isHighlighted: Bool = false,
        fill: Color = DS.surface
    ) -> some View {
        modifier(CraftCardModifier(
            cornerRadius: cornerRadius,
            isHovered: isHovered,
            isHighlighted: isHighlighted,
            fill: fill
        ))
    }
}

// MARK: - Rock-Solid Centralized Pointing Hand Cursor (macOS SwiftUI onContinuousHover)

@MainActor
final class CursorManager {
    static let shared = CursorManager()
    private var activeTokens: Set<UUID> = []

    func enter(_ token: UUID) {
        activeTokens.insert(token)
        if NSCursor.current != .pointingHand {
            NSCursor.pointingHand.set()
        }
    }

    func leave(_ token: UUID) {
        guard activeTokens.remove(token) != nil else { return }
        if activeTokens.isEmpty {
            NSCursor.arrow.set()
        } else if NSCursor.current != .pointingHand {
            NSCursor.pointingHand.set()
        }
    }
}

struct PointingHandModifier: ViewModifier {
    var enabled: Bool = true
    @State private var token = UUID()

    func body(content: Content) -> some View {
        content
            .onContinuousHover(coordinateSpace: .local) { phase in
                guard enabled else { return }
                switch phase {
                case .active:
                    CursorManager.shared.enter(token)
                case .ended:
                    CursorManager.shared.leave(token)
                }
            }
            .onDisappear {
                CursorManager.shared.leave(token)
            }
    }
}

extension View {
    func pointingHand(_ enabled: Bool = true) -> some View {
        modifier(PointingHandModifier(enabled: enabled))
    }
}

// MARK: - Tactile Press Button Styles

struct TactileButtonStyle: ButtonStyle {
    var scale: CGFloat = 0.97

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? scale : 1.0)
            .opacity(configuration.isPressed ? 0.88 : 1.0)
            .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
            .pointingHand()
    }
}

struct PillActionButtonStyle: ButtonStyle {
    var foreground: Color = DS.inkPrimary
    var background: Color = DS.surfaceMuted
    var border: Color = DS.borderSubtle

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 11.5, weight: .medium))
            .foregroundStyle(foreground)
            .padding(.horizontal, 9)
            .padding(.vertical, 4.5)
            .background(
                Capsule(style: .continuous)
                    .fill(background)
            )
            .overlay(
                Capsule(style: .continuous)
                    .strokeBorder(border, lineWidth: 1)
            )
            .scaleEffect(configuration.isPressed ? 0.96 : 1.0)
            .animation(.easeOut(duration: 0.10), value: configuration.isPressed)
            .pointingHand()
    }
}

// MARK: - Cached Date Formatting Helpers (Zero per-frame DateFormatter allocation!)

enum DateHelper {
    private static let zhLocale = Locale(identifier: "zh_CN")
    private static let weekdays = ["周日", "周一", "周二", "周三", "周四", "周五", "周六"]

    private static let shortFmt: DateFormatter = {
        let f = DateFormatter()
        f.locale = zhLocale
        f.dateFormat = "M月d日"
        return f
    }()

    private static let dateTimeFmt: DateFormatter = {
        let f = DateFormatter()
        f.locale = zhLocale
        f.dateFormat = "M月d日 HH:mm"
        return f
    }()

    private static let fullDateFmt: DateFormatter = {
        let f = DateFormatter()
        f.locale = zhLocale
        f.dateFormat = "yyyy年M月d日"
        return f
    }()

    static func relativeFollowUpLabel(_ date: Date) -> (text: String, isUrgent: Bool) {
        let cal = Calendar.current
        let todayStart = cal.startOfDay(for: Date())
        let targetStart = cal.startOfDay(for: date)
        let diff = cal.dateComponents([.day], from: todayStart, to: targetStart).day ?? 0

        if diff < 0 {
            return ("待跟进 · \(-diff) 天前约", true)
        } else if diff == 0 {
            return ("今天跟进", true)
        } else if diff == 1 {
            return ("明天跟进", false)
        } else if diff <= 6 {
            let weekday = chineseWeekday(date)
            return ("\(weekday) (\(diff)天后)", false)
        } else {
            return (shortFmt.string(from: date), false)
        }
    }

    static func fullDateTime(_ date: Date) -> String {
        dateTimeFmt.string(from: date)
    }

    static func fullDateWithWeekday(_ date: Date) -> String {
        "\(fullDateFmt.string(from: date)) \(chineseWeekday(date))"
    }

    static func shortDate(_ date: Date) -> String {
        shortFmt.string(from: date)
    }

    static func chineseWeekday(_ date: Date) -> String {
        let idx = Calendar.current.component(.weekday, from: date) - 1
        return weekdays[max(0, min(6, idx))]
    }

    static func nextMonday(hour: Int = 9) -> Date {
        let cal = Calendar.current
        let today = Date()
        let weekday = cal.component(.weekday, from: today)
        let daysUntilMonday = (9 - weekday) % 7
        let offset = daysUntilMonday == 0 ? 7 : daysUntilMonday
        let target = cal.date(byAdding: .day, value: offset, to: cal.startOfDay(for: today)) ?? today
        return cal.date(bySettingHour: hour, minute: 0, second: 0, of: target) ?? target
    }

    static func nextFriday(hour: Int = 10) -> Date {
        let cal = Calendar.current
        let today = Date()
        let weekday = cal.component(.weekday, from: today)
        let daysUntilFriday = (13 - weekday) % 7
        let offset = daysUntilFriday == 0 ? 7 : daysUntilFriday
        let target = cal.date(byAdding: .day, value: offset, to: cal.startOfDay(for: today)) ?? today
        return cal.date(bySettingHour: hour, minute: 0, second: 0, of: target) ?? target
    }

    static func daysFromNow(_ days: Int, hour: Int = 9) -> Date {
        let cal = Calendar.current
        let target = cal.date(byAdding: .day, value: days, to: cal.startOfDay(for: Date())) ?? Date()
        return cal.date(bySettingHour: hour, minute: 0, second: 0, of: target) ?? target
    }
}
