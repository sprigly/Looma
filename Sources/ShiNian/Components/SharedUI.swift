import SwiftUI
import AppKit

// MARK: - Bespoke Looma Brand Emblem (Matches Native macOS AppIcon.icns)

struct LoomaStarShape: Shape {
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

struct LoomaBrandIcon: View {
    var size: CGFloat = 28
    var showAmbientGlow: Bool = false

    private var cornerRadius: CGFloat {
        size * 0.245
    }

    var body: some View {
        ZStack {
            LinearGradient(
                colors: [
                    Color(red: 0.16, green: 0.22, blue: 0.54),
                    Color(red: 0.29, green: 0.34, blue: 0.85),
                    Color(red: 0.48, green: 0.28, blue: 0.86)
                ],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )

            RadialGradient(
                colors: [
                    Color(red: 0.99, green: 0.78, blue: 0.42).opacity(0.46),
                    Color(red: 0.99, green: 0.78, blue: 0.42).opacity(0.0)
                ],
                center: UnitPoint(x: 0.84, y: 0.16),
                startRadius: 0,
                endRadius: size * 0.72
            )

            LoomaStarShape()
                .fill(Color(red: 1.0, green: 0.99, blue: 0.96).opacity(0.97))
                .frame(width: size * 0.62, height: size * 0.62)
                .shadow(color: Color.black.opacity(0.24), radius: size * 0.06, y: size * 0.02)

            Circle()
                .fill(Color(red: 0.99, green: 0.80, blue: 0.38))
                .frame(width: size * 0.115, height: size * 0.115)
                .offset(x: size * 0.215, y: -size * 0.21)
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                .strokeBorder(
                    LinearGradient(
                        colors: [Color.white.opacity(0.38), Color.white.opacity(0.10)],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    ),
                    lineWidth: max(0.8, size * 0.016)
                )
        )
        .shadow(
            color: Color(red: 0.28, green: 0.30, blue: 0.78).opacity(showAmbientGlow ? 0.32 : 0.15),
            radius: showAmbientGlow ? size * 0.22 : 3,
            y: showAmbientGlow ? size * 0.10 : 1.5
        )
    }
}

// MARK: - Circular Progress Ring

struct CircularProgressRing: View {
    let progress: Double
    var color: Color = DS.accent
    var lineWidth: CGFloat = 2.5
    var size: CGFloat = 18

    var body: some View {
        ZStack {
            Circle()
                .stroke(color.opacity(0.18), lineWidth: lineWidth)
            Circle()
                .trim(from: 0, to: max(0.03, min(1.0, progress)))
                .stroke(color, style: StrokeStyle(lineWidth: lineWidth, lineCap: .round))
                .rotationEffect(.degrees(-90))
                .animation(DS.springGentle, value: progress)
        }
        .frame(width: size, height: size)
    }
}

// MARK: - Follow-Up Date Chip

struct FollowUpChip: View {
    let date: Date
    var compact: Bool = false

    var body: some View {
        let info = DateHelper.relativeFollowUpLabel(date)
        HStack(spacing: 4) {
            Image(systemName: info.isUrgent ? "bell.badge.fill" : "calendar.badge.clock")
                .font(.system(size: compact ? 9.5 : 10.5, weight: .semibold))
            Text(info.text)
                .font(.system(size: compact ? 10.5 : 11.5, weight: .medium))
                .monospacedDigit()
        }
        .foregroundStyle(info.isUrgent ? DS.warmAmber : DS.inkSecondary)
        .padding(.horizontal, compact ? 7 : 8)
        .padding(.vertical, compact ? 3 : 4)
        .background(
            Capsule(style: .continuous)
                .fill(info.isUrgent ? DS.warmAmberSoft : DS.surfaceMuted)
        )
        .overlay(
            Capsule(style: .continuous)
                .strokeBorder(info.isUrgent ? DS.warmAmberBorder : DS.borderSubtle, lineWidth: 1)
        )
    }
}

// MARK: - Project Badge

struct ProjectBadge: View {
    let project: Project

    var body: some View {
        HStack(spacing: 5) {
            Circle()
                .fill(project.color.color)
                .frame(width: 6.5, height: 6.5)
            Text(project.name)
                .font(.system(size: 11.5, weight: .medium))
                .foregroundStyle(DS.inkSecondary)
                .lineLimit(1)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 3)
        .background(
            Capsule(style: .continuous)
                .fill(project.color.color.opacity(0.09))
        )
    }
}

// MARK: - Section Header

struct EditorialSectionHeader<Trailing: View>: View {
    let title: String
    var subtitle: String? = nil
    var icon: String? = nil
    var count: Int? = nil
    @ViewBuilder var trailing: () -> Trailing

    init(
        title: String,
        subtitle: String? = nil,
        icon: String? = nil,
        count: Int? = nil,
        @ViewBuilder trailing: @escaping () -> Trailing = { EmptyView() }
    ) {
        self.title = title
        self.subtitle = subtitle
        self.icon = icon
        self.count = count
        self.trailing = trailing
    }

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            if let icon {
                Image(systemName: icon)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(DS.inkSecondary)
            }
            Text(title)
                .font(.system(size: 14.5, weight: .semibold))
                .foregroundStyle(DS.inkPrimary)

            if let count {
                Text("\(count)")
                    .font(.system(size: 11.5, weight: .semibold))
                    .monospacedDigit()
                    .foregroundStyle(DS.inkSecondary)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 2)
                    .background(Capsule().fill(DS.surfaceMuted))
                    .contentTransition(.numericText())
            }

            if let subtitle {
                Text(subtitle)
                    .font(.system(size: 12))
                    .foregroundStyle(DS.inkTertiary)
            }

            Spacer()
            trailing()
        }
    }
}

// MARK: - Atomic Undo Toast Bar

struct UndoToastBar: View {
    let toast: UndoToastState
    let onUndo: () -> Void
    let onDismiss: () -> Void

    private var iconName: String {
        switch toast.accent {
        case .neutral: return "checkmark.circle.fill"
        case .success: return "checkmark.circle.fill"
        case .ai: return "sparkles"
        case .warning: return "tray.and.arrow.down.fill"
        }
    }

    private var accentColor: Color {
        switch toast.accent {
        case .neutral: return DS.inkSecondary
        case .success: return DS.sage
        case .ai: return DS.aiIris
        case .warning: return DS.warmAmber
        }
    }

    var body: some View {
        HStack(spacing: 12) {
            ZStack {
                Circle()
                    .fill(accentColor.opacity(0.16))
                    .frame(width: 28, height: 28)
                Image(systemName: iconName)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(accentColor)
            }

            VStack(alignment: .leading, spacing: 1.5) {
                Text(toast.message)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(DS.inkPrimary)
                    .lineLimit(1)
                if let detail = toast.detail, !detail.isEmpty {
                    Text(detail)
                        .font(.system(size: 11.5))
                        .foregroundStyle(DS.inkSecondary)
                        .lineLimit(1)
                }
            }

            if toast.canUndo {
                Button(action: onUndo) {
                    HStack(spacing: 4) {
                        Image(systemName: "arrow.uturn.backward")
                            .font(.system(size: 11, weight: .semibold))
                        Text("撤销")
                            .font(.system(size: 12, weight: .semibold))
                    }
                    .foregroundStyle(.white)
                    .padding(.horizontal, 11)
                    .padding(.vertical, 5.5)
                    .background(
                        Capsule(style: .continuous)
                            .fill(toast.accent == .ai ? AnyShapeStyle(DS.aiGradient) : AnyShapeStyle(DS.inkPrimary))
                    )
                }
                .buttonStyle(TactileButtonStyle())
            }

            Button(action: onDismiss) {
                Image(systemName: "xmark")
                    .font(.system(size: 10, weight: .bold))
                    .foregroundStyle(DS.inkTertiary)
                    .frame(width: 22, height: 22)
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .pointingHand()
        }
        .padding(.leading, 11)
        .padding(.trailing, 9)
        .padding(.vertical, 8)
        .background(
            Capsule(style: .continuous)
                .fill(DS.surfaceElevated)
                .shadow(color: Color.black.opacity(0.14), radius: 14, x: 0, y: 6)
        )
        .overlay(
            Capsule(style: .continuous)
                .strokeBorder(toast.accent == .ai ? DS.aiIris.opacity(0.38) : DS.borderMedium, lineWidth: 1)
        )
    }
}

// MARK: - Follow-Up Quick Reschedule Popover

struct FollowUpPopoverContent: View {
    let currentDate: Date?
    let morningHour: Int
    let onSelectDate: (Date?, String) -> Void

    @State private var customDate: Date
    @State private var noteText: String = ""

    init(currentDate: Date?, morningHour: Int = 9, onSelectDate: @escaping (Date?, String) -> Void) {
        self.currentDate = currentDate
        self.morningHour = morningHour
        self.onSelectDate = onSelectDate
        _customDate = State(initialValue: currentDate ?? DateHelper.daysFromNow(3, hour: morningHour))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("约定下次跟进时间")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(DS.inkPrimary)

            TextField("可选备注（如：仍在审核，周一再看）", text: $noteText)
                .textFieldStyle(.plain)
                .font(.system(size: 12.5))
                .padding(.horizontal, 10)
                .padding(.vertical, 7)
                .background(RoundedRectangle(cornerRadius: 8).fill(DS.surfaceMuted))
                .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(DS.borderSubtle, lineWidth: 1))

            HStack(spacing: 6) {
                quickChip("明天", date: DateHelper.daysFromNow(1, hour: morningHour))
                quickChip("3 天后", date: DateHelper.daysFromNow(3, hour: morningHour))
                quickChip("周五", date: DateHelper.nextFriday(hour: morningHour))
                quickChip("下周一", date: DateHelper.nextMonday(hour: morningHour))
            }

            Divider()

            HStack {
                DatePicker("自选日期", selection: $customDate, displayedComponents: [.date])
                    .labelsHidden()
                    .datePickerStyle(.compact)
                Spacer()
                if currentDate != nil {
                    Button("清除提醒") {
                        onSelectDate(nil, noteText)
                    }
                    .font(.system(size: 12))
                    .foregroundStyle(DS.inkTertiary)
                    .buttonStyle(.plain)
                    .pointingHand()
                }
                Button("确定") {
                    onSelectDate(customDate, noteText)
                }
                .buttonStyle(PillActionButtonStyle(foreground: .white, background: DS.accent, border: .clear))
            }
        }
        .padding(14)
        .frame(width: 295)
    }

    private func quickChip(_ label: String, date: Date) -> some View {
        Button {
            onSelectDate(date, noteText)
        } label: {
            Text(label)
                .font(.system(size: 11.5, weight: .medium))
                .foregroundStyle(DS.inkPrimary)
                .padding(.horizontal, 9)
                .padding(.vertical, 5)
                .background(RoundedRectangle(cornerRadius: 7).fill(DS.surfaceMuted))
                .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(DS.borderSubtle, lineWidth: 1))
        }
        .buttonStyle(TactileButtonStyle())
    }
}

// MARK: - Rich Native Full-Spec Markdown Preview (Unified WebKit Engine)

struct MarkdownPreviewView: View {
    let markdown: String
    var documentId: UUID? = nil
    var baseDirectoryPath: String? = nil
    var isCompactPane: Bool = false
    var readingMaxWidth: Int = 700
    var useSerifFont: Bool = false
    var scrollToHeadingId: String? = nil
    var scrollTriggerToken: Int = 0
    var onToggleTask: ((Int) -> Void)? = nil
    var onRequestEdit: (() -> Void)? = nil
    var onHeadingsChanged: (([DocumentOutlineHeading]) -> Void)? = nil
    var onActiveHeadingChanged: ((String) -> Void)? = nil

    var body: some View {
        DocumentMarkdownWebView(
            markdown: markdown,
            documentId: documentId,
            baseDirectoryPath: baseDirectoryPath,
            isCompactPane: isCompactPane,
            readingMaxWidth: readingMaxWidth,
            useSerifFont: useSerifFont,
            scrollToHeadingId: scrollToHeadingId,
            scrollTriggerToken: scrollTriggerToken,
            onToggleTask: onToggleTask,
            onRequestEdit: onRequestEdit,
            onHeadingsChanged: onHeadingsChanged,
            onActiveHeadingChanged: onActiveHeadingChanged
        )
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

// MARK: - Reusable Optional Global Shortcut Recorder Pill (Supports Record & Clear)

struct OptionalShortcutRecorderPill: View {
    @Binding var binding: ShortcutBinding?
    var placeholder: String = "点击录制快捷键"
    var onUpdated: () -> Void

    @State private var isRecording: Bool = false
    @State private var monitor: Any? = nil

    var body: some View {
        HStack(spacing: 4) {
            Button {
                if isRecording {
                    stopRecording()
                    onUpdated()
                } else {
                    startRecording()
                }
            } label: {
                HStack(spacing: 5) {
                    if isRecording {
                        Circle().fill(DS.aiIris).frame(width: 6, height: 6)
                        Text("按下组合键或 F1–F12… (Esc 取消)")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(DS.aiIris)
                    } else if let current = binding {
                        Text(current.displayString)
                            .font(.system(size: 11.5, weight: .bold, design: .monospaced))
                            .foregroundStyle(DS.inkPrimary)
                        Image(systemName: "pencil")
                            .font(.system(size: 9))
                            .foregroundStyle(DS.inkTertiary)
                    } else {
                        Image(systemName: "keyboard")
                            .font(.system(size: 10))
                            .foregroundStyle(DS.inkTertiary)
                        Text(placeholder)
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(DS.inkTertiary)
                    }
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .background(RoundedRectangle(cornerRadius: 7.5, style: .continuous).fill(isRecording ? DS.aiSoft : DS.surfaceMuted))
                .overlay(RoundedRectangle(cornerRadius: 7.5, style: .continuous).strokeBorder(isRecording ? DS.aiIris : DS.borderMedium, lineWidth: isRecording ? 1.4 : 1))
            }
            .buttonStyle(.plain)
            .pointingHand()

            if binding != nil && !isRecording {
                Button {
                    binding = nil
                    onUpdated()
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 12))
                        .foregroundStyle(DS.inkTertiary.opacity(0.75))
                }
                .buttonStyle(.plain)
                .pointingHand()
                .help("清除此全局快捷键")
            }
        }
        .onDisappear { stopRecording() }
    }

    private func startRecording() {
        stopRecording()
        isRecording = true
        GlobalHotkeyManager.shared.unregisterAll()

        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            if event.keyCode == 53 { // Esc cancels
                stopRecording()
                onUpdated()
                return nil
            }
            let code = UInt32(event.keyCode)
            let carbonMods = GlobalHotkeyManager.carbonModifiers(from: event.modifierFlags)
            guard GlobalHotkeyManager.isValidGlobalShortcut(keyCode: code, carbonModifiers: carbonMods) else {
                NSSound.beep()
                return nil
            }
            let display = GlobalHotkeyManager.formatShortcut(keyCode: code, carbonModifiers: carbonMods)
            binding = ShortcutBinding(keyCode: code, carbonModifiers: carbonMods, displayString: display)
            stopRecording()
            onUpdated()
            return nil
        }
    }

    private func stopRecording() {
        isRecording = false
        if let m = monitor {
            NSEvent.removeMonitor(m)
            monitor = nil
        }
    }
}
