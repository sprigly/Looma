import SwiftUI
import AppKit

struct AboutView: View {
    @EnvironmentObject var store: AppStore
    @ObservedObject private var updateManager = AppUpdateManager.shared
    var onSelectSettingsTab: (String) -> Void = { _ in }

    @State private var didCopyVersion: Bool = false
    @State private var expandedReleaseVersions: Set<String> = [AppVersionInfo.releaseHistory.first?.version ?? AppVersionInfo.displayVersion]
    @State private var showFullChangelogSheet: Bool = false
    @State private var changelogSearchQuery: String = ""

    private let inlineReleaseLimit: Int = 3

    private var activeTaskCount: Int {
        store.tasks.filter { !$0.isDeleted }.count
    }

    var body: some View {
        VStack(spacing: 14) {
            heroIdentityCard
            softwareUpdateCard
            philosophyPillarsRow
            workspaceAndRuntimeCard
            releaseTimelineCard
            quickAccessStrip
            colophonFooter
        }
        .sheet(isPresented: $showFullChangelogSheet) {
            fullChangelogSheetContent
        }
    }

    // MARK: - 1. Hero Identity Card

    private var heroIdentityCard: some View {
        HStack(alignment: .center, spacing: 20) {
            LoomaBrandIcon(size: 70, showAmbientGlow: true)
                .padding(.leading, 2)

            VStack(alignment: .leading, spacing: 5.5) {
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
                    .font(.system(size: 13))
                    .foregroundStyle(DS.inkSecondary)

                HStack(spacing: 6) {
                    Text(AppVersionInfo.displayVersion)
                        .font(.system(size: 11.5, weight: .bold, design: .monospaced))
                        .foregroundStyle(DS.accent)
                        .padding(.horizontal, 8.5)
                        .padding(.vertical, 3)
                        .background(Capsule().fill(DS.accentSoft))

                    Text("Build \(AppVersionInfo.buildNumber)")
                        .font(.system(size: 11, weight: .medium, design: .monospaced))
                        .foregroundStyle(DS.inkSecondary)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(Capsule().fill(DS.surfaceMuted))

                    HStack(spacing: 4) {
                        Image(systemName: "apple.logo")
                            .font(.system(size: 9.5, weight: .semibold))
                        Text("macOS 原生")
                            .font(.system(size: 11, weight: .medium))
                    }
                    .foregroundStyle(DS.sage)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(Capsule().fill(DS.sageSoft))
                }
                .padding(.top, 2)
            }

            Spacer(minLength: 12)

            VStack(alignment: .trailing, spacing: 8) {
                Button {
                    copyVersionSummary()
                } label: {
                    Label(
                        didCopyVersion ? "已复制版本信息" : "复制版本信息",
                        systemImage: didCopyVersion ? "checkmark.circle.fill" : "doc.on.doc"
                    )
                    .frame(minWidth: 116)
                }
                .buttonStyle(
                    PillActionButtonStyle(
                        foreground: didCopyVersion ? DS.sage : .white,
                        background: didCopyVersion ? DS.sageSoft : DS.accent,
                        border: didCopyVersion ? DS.sage.opacity(0.35) : .clear
                    )
                )

                Button {
                    NSWorkspace.shared.open(URL(fileURLWithPath: store.dataDirectoryPath))
                } label: {
                    Label("打开数据目录", systemImage: "folder")
                        .frame(minWidth: 116)
                }
                .buttonStyle(PillActionButtonStyle())
            }
        }
        .padding(.horizontal, 22)
        .padding(.vertical, 20)
        .background {
            ZStack {
                DS.surface
                RadialGradient(
                    colors: [DS.accent.opacity(0.09), .clear],
                    center: UnitPoint(x: 0.08, y: 0.15),
                    startRadius: 10,
                    endRadius: 240
                )
                RadialGradient(
                    colors: [DS.warmAmber.opacity(0.08), .clear],
                    center: UnitPoint(x: 0.94, y: 0.18),
                    startRadius: 10,
                    endRadius: 220
                )
            }
            .clipShape(RoundedRectangle(cornerRadius: DS.radiusXL, style: .continuous))
            .shadow(color: Color.black.opacity(0.045), radius: 3, x: 0, y: 1.5)
        }
        .overlay(
            RoundedRectangle(cornerRadius: DS.radiusXL, style: .continuous)
                .strokeBorder(DS.borderSubtle, lineWidth: 1)
                .allowsHitTesting(false)
        )
    }

    // MARK: - 1.5 Software Update Card (GitHub Releases)

    private var softwareUpdateCard: some View {
        let isChecking: Bool = {
            if case .checking = updateManager.status { return true }
            return false
        }()
        let skippedVer = store.settings.skippedUpdateVersion.trimmingCharacters(in: .whitespacesAndNewlines)

        return VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .center, spacing: 12) {
                ZStack {
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(updateStatusSoftTint)
                        .frame(width: 36, height: 36)
                    if isChecking {
                        ProgressView()
                            .controlSize(.small)
                            .scaleEffect(0.85)
                    } else {
                        Image(systemName: updateStatusIcon)
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(updateStatusTint)
                    }
                }

                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 7) {
                        Text("版本更新")
                            .font(.system(size: 14, weight: .bold))
                            .foregroundStyle(DS.inkPrimary)

                        Text(updateStatusBadgeText)
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(updateStatusTint)
                            .padding(.horizontal, 7.5)
                            .padding(.vertical, 2)
                            .background(Capsule().fill(updateStatusSoftTint))
                    }

                    Text(updateStatusDetailText)
                        .font(.system(size: 11.5))
                        .foregroundStyle(DS.inkSecondary)
                        .lineLimit(2)
                }

                Spacer(minLength: 8)

                HStack(spacing: 8) {
                    if updateManager.isReadyToRestart {
                        Button {
                            updateManager.restartAndApplyUpdate(store: store)
                        } label: {
                            Label("立即重启并更新", systemImage: "arrow.clockwise.circle.fill")
                        }
                        .buttonStyle(PillActionButtonStyle(foreground: .white, background: DS.sage, border: .clear))
                    } else if let release = updateManager.availableRelease {
                        if updateManager.isSkipped(release, in: store.settings) {
                            Button("恢复提醒") {
                                updateManager.clearSkippedVersion(store: store)
                            }
                            .buttonStyle(PillActionButtonStyle())
                        } else {
                            Button("跳过此版本") {
                                updateManager.skipRelease(release, store: store)
                            }
                            .buttonStyle(PillActionButtonStyle())
                        }

                        Button {
                            updateManager.downloadState = .idle
                            updateManager.presentedRelease = release
                        } label: {
                            Label("立即更新", systemImage: "arrow.down.circle.fill")
                        }
                        .buttonStyle(PillActionButtonStyle(foreground: .white, background: DS.accent, border: .clear))
                    }

                    Button {
                        Task {
                            await updateManager.checkForUpdates(store: store, manual: true)
                        }
                    } label: {
                        Label(isChecking ? "检查中…" : "检查更新", systemImage: "arrow.triangle.2.circlepath")
                    }
                    .buttonStyle(
                        PillActionButtonStyle(
                            foreground: updateManager.availableRelease == nil ? .white : DS.inkPrimary,
                            background: updateManager.availableRelease == nil ? DS.accent : DS.surfaceMuted,
                            border: updateManager.availableRelease == nil ? .clear : DS.borderSubtle
                        )
                    )
                    .disabled(isChecking)
                }
            }

            Divider().opacity(0.55)

            HStack(spacing: 12) {
                Toggle(isOn: Binding(
                    get: { store.settings.autoCheckUpdatesOnLaunch },
                    set: { store.updateUpdatePreferences(autoCheckOnLaunch: $0) }
                )) {
                    Text("启动时自动检查 GitHub 新版本")
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(DS.inkSecondary)
                }
                .toggleStyle(.switch)
                .controlSize(.small)
                .tint(DS.accent)

                if !skippedVer.isEmpty && updateManager.availableRelease == nil {
                    HStack(spacing: 5) {
                        Text("已跳过 v\(AppUpdateService.normalizeVersionTag(skippedVer))")
                            .font(.system(size: 10.5, weight: .medium, design: .monospaced))
                            .foregroundStyle(DS.warmAmber)
                        Button("取消") {
                            updateManager.clearSkippedVersion(store: store)
                        }
                        .buttonStyle(.plain)
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(DS.accent)
                        .pointingHand()
                    }
                    .padding(.horizontal, 8)
                    .padding(.vertical, 2.5)
                    .background(Capsule().fill(DS.warmAmberSoft.opacity(0.75)))
                }

                Spacer()

                Button {
                    NSWorkspace.shared.open(AppVersionInfo.githubReleasesURL)
                } label: {
                    HStack(spacing: 4) {
                        Text("GitHub Releases")
                        Image(systemName: "arrow.up.right")
                            .font(.system(size: 9.5, weight: .semibold))
                    }
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(DS.accent)
                }
                .buttonStyle(.plain)
                .pointingHand()
            }
        }
        .padding(16)
        .craftCard(cornerRadius: DS.radiusLarge)
    }

    private var updateStatusIcon: String {
        switch updateManager.status {
        case .available: return "arrow.down.circle.fill"
        case .upToDate: return "checkmark.seal.fill"
        case .failed: return "exclamationmark.triangle.fill"
        case .idle, .checking: return "arrow.triangle.2.circlepath"
        }
    }

    private var updateStatusTint: Color {
        switch updateManager.status {
        case .available: return DS.warmAmber
        case .upToDate: return DS.sage
        case .failed: return DS.danger
        case .idle, .checking: return DS.accent
        }
    }

    private var updateStatusSoftTint: Color {
        switch updateManager.status {
        case .available: return DS.warmAmberSoft
        case .upToDate: return DS.sageSoft
        case .failed: return DS.dangerSoft
        case .idle, .checking: return DS.accentSoft
        }
    }

    private var updateStatusBadgeText: String {
        switch updateManager.status {
        case .checking:
            return "正在检测"
        case .available(let release):
            return updateManager.isSkipped(release, in: store.settings)
                ? "新版本 \(release.displayVersion) · 已跳过"
                : "发现新版本 \(release.displayVersion)"
        case .upToDate:
            return "已是最新版本"
        case .failed:
            return "检查失败"
        case .idle:
            return AppVersionInfo.displayVersion
        }
    }

    private var updateStatusDetailText: String {
        switch updateManager.status {
        case .checking:
            return "正在连接 GitHub（\(AppVersionInfo.githubOwner)/\(AppVersionInfo.githubRepo)）获取最新发布版本…"
        case .available(let release):
            let datePart = release.publishedAt.map { " · 发布于 \(DateHelper.fullDateTime($0))" } ?? ""
            return "\(release.title)\(datePart)"
        case .upToDate(let checkedAt):
            return "当前 \(AppVersionInfo.displayVersion) 已是 GitHub 最新发布版本 · 上次检查 \(DateHelper.fullDateTime(checkedAt))"
        case .failed(let message):
            return message
        case .idle:
            if let last = store.settings.lastUpdateCheckAt {
                return "通过 GitHub Releases 检测更新 · 上次检查 \(DateHelper.fullDateTime(last))"
            }
            return "通过 GitHub Releases 检测新版本，支持一键下载安装包或跳过指定版本"
        }
    }

    // MARK: - 2. Craft & Philosophy Pillars

    private var philosophyPillarsRow: some View {
        HStack(alignment: .top, spacing: 12) {
            pillarCard(
                icon: "internaldrive.fill",
                tint: DS.sage,
                softTint: DS.sageSoft,
                title: "本地优先 · 开放明文",
                detail: "索引、Markdown 文档与会话分片直存本机，断网即用，数据完全自主可控。"
            )
            pillarCard(
                icon: "arrow.triangle.branch",
                tint: DS.warmAmber,
                softTint: DS.warmAmberSoft,
                title: "轻盈跟进 · 随时接续",
                detail: "从灵感到看板与时间线留痕，写下接续手记，隔周回来也能秒回心流。"
            )
            pillarCard(
                icon: "sparkles",
                tint: DS.aiIris,
                softTint: DS.aiSoft,
                title: "原生无扰 · 可逆护栏",
                detail: "零第三方依赖打造；全局浮窗随唤随走，所有变更均支持原子撤销。"
            )
        }
    }

    private func pillarCard(
        icon: String,
        tint: Color,
        softTint: Color,
        title: String,
        detail: String
    ) -> some View {
        VStack(alignment: .leading, spacing: 9) {
            ZStack {
                RoundedRectangle(cornerRadius: 8.5, style: .continuous)
                    .fill(softTint)
                    .frame(width: 30, height: 30)
                Image(systemName: icon)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(tint)
            }

            Text(title)
                .font(.system(size: 13, weight: .bold))
                .foregroundStyle(DS.inkPrimary)

            Text(detail)
                .font(.system(size: 11.5))
                .foregroundStyle(DS.inkSecondary)
                .lineSpacing(3)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(15)
        .frame(maxWidth: .infinity, minHeight: 124, alignment: .topLeading)
        .craftCard(cornerRadius: DS.radiusLarge)
    }

    // MARK: - 3. Workspace & Runtime Environment

    private var workspaceAndRuntimeCard: some View {
        HStack(alignment: .top, spacing: 0) {
            // Left: Live Workspace Snapshot
            VStack(alignment: .leading, spacing: 11) {
                HStack(spacing: 6) {
                    Image(systemName: "square.stack.3d.up.fill")
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(DS.accent)
                    Text("当前工作区")
                        .font(.system(size: 13, weight: .bold))
                        .foregroundStyle(DS.inkPrimary)
                }

                VStack(spacing: 0) {
                    infoRow(
                        label: "进行中项目",
                        value: store.archivedProjects.isEmpty
                            ? "\(store.activeProjects.count) 个"
                            : "\(store.activeProjects.count) 个（已归档 \(store.archivedProjects.count)）"
                    )
                    rowDivider
                    infoRow(label: "活跃任务卡片", value: "\(activeTaskCount) 条")
                    rowDivider
                    infoRow(label: "灵感想法", value: "\(store.ideas.filter { !$0.isDeleted }.count) 条")
                    rowDivider
                    infoRow(label: "Markdown 文档", value: "\(store.activeDocuments.count) 篇")
                }
            }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .topLeading)

            Rectangle()
                .fill(DS.borderSubtle)
                .frame(width: 1)
                .padding(.vertical, 14)

            // Right: Runtime & Storage Details
            VStack(alignment: .leading, spacing: 11) {
                HStack(spacing: 6) {
                    Image(systemName: "desktopcomputer")
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(DS.aiIris)
                    Text("运行与存储环境")
                        .font(.system(size: 13, weight: .bold))
                        .foregroundStyle(DS.inkPrimary)
                }

                VStack(spacing: 0) {
                    infoRow(label: "应用版本", value: "\(AppVersionInfo.displayVersion) (Build \(AppVersionInfo.buildNumber))", monospaced: true)
                    rowDivider
                    infoRow(label: "系统与架构", value: "\(AppVersionInfo.macOSVersionDisplay) · \(AppVersionInfo.architectureLabel)")
                    rowDivider
                    infoRow(label: "构建框架", value: "SwiftUI + AppKit · 零第三方依赖")
                    rowDivider
                    HStack(spacing: 8) {
                        Text("存储目录")
                            .font(.system(size: 12))
                            .foregroundStyle(DS.inkSecondary)
                        Spacer()
                        Button {
                            NSWorkspace.shared.open(URL(fileURLWithPath: store.dataDirectoryPath))
                        } label: {
                            HStack(spacing: 4) {
                                Text(abbreviatedPath(store.dataDirectoryPath))
                                    .font(.system(size: 11.5, weight: .medium, design: .monospaced))
                                    .foregroundStyle(DS.accent)
                                    .lineLimit(1)
                                    .truncationMode(.middle)
                                Image(systemName: "arrow.up.forward.square")
                                    .font(.system(size: 10, weight: .semibold))
                                    .foregroundStyle(DS.accent.opacity(0.8))
                            }
                        }
                        .buttonStyle(.plain)
                        .pointingHand()
                        .help(store.dataDirectoryPath)
                    }
                    .padding(.vertical, 7)
                }
            }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .topLeading)
        }
        .craftCard(cornerRadius: DS.radiusLarge)
    }

    private func infoRow(label: String, value: String, monospaced: Bool = false) -> some View {
        HStack(spacing: 8) {
            Text(label)
                .font(.system(size: 12))
                .foregroundStyle(DS.inkSecondary)
            Spacer()
            Text(value)
                .font(monospaced ? .system(size: 11.5, weight: .semibold, design: .monospaced) : .system(size: 12, weight: .medium))
                .monospacedDigit()
                .foregroundStyle(DS.inkPrimary)
                .lineLimit(1)
        }
        .padding(.vertical, 7)
    }

    private var rowDivider: some View {
        Rectangle()
            .fill(DS.borderSubtle.opacity(0.75))
            .frame(height: 1)
    }

    // MARK: - 3.5 Release History Timeline (Capped Inline + Searchable Full History Sheet)

    private var releaseTimelineCard: some View {
        let allReleases = AppVersionInfo.releaseHistory
        let visibleReleases = Array(allReleases.prefix(inlineReleaseLimit))
        let hiddenCount = max(0, allReleases.count - visibleReleases.count)

        return VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 8) {
                Image(systemName: "clock.arrow.circlepath")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(DS.warmAmber)
                Text("更新记录")
                    .font(.system(size: 13.5, weight: .bold))
                    .foregroundStyle(DS.inkPrimary)
                Text("共 \(allReleases.count) 个版本")
                    .font(.system(size: 11, weight: .medium))
                    .monospacedDigit()
                    .foregroundStyle(DS.inkTertiary)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 2)
                    .background(Capsule().fill(DS.surfaceMuted))
                Spacer()
                Button {
                    changelogSearchQuery = ""
                    showFullChangelogSheet = true
                } label: {
                    HStack(spacing: 4) {
                        Text("查看全部历史")
                        Image(systemName: "arrow.up.right")
                            .font(.system(size: 9.5, weight: .bold))
                    }
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(DS.accent)
                }
                .buttonStyle(.plain)
                .pointingHand()
            }

            VStack(alignment: .leading, spacing: 0) {
                ForEach(Array(visibleReleases.enumerated()), id: \.element.id) { index, note in
                    let isLatest = index == 0
                    let isLast = index == visibleReleases.count - 1
                    let isExpanded = expandedReleaseVersions.contains(note.version)

                    releaseTimelineRow(
                        note: note,
                        isLatest: isLatest,
                        isLast: isLast && hiddenCount == 0,
                        isExpanded: isExpanded
                    ) {
                        withAnimation(DS.springSnappy) {
                            if isExpanded {
                                expandedReleaseVersions.remove(note.version)
                            } else {
                                expandedReleaseVersions.insert(note.version)
                            }
                        }
                    }
                }

                if hiddenCount > 0 {
                    HStack(alignment: .center, spacing: 12) {
                        Circle()
                            .strokeBorder(DS.inkTertiary.opacity(0.45), lineWidth: 1.5)
                            .frame(width: 7, height: 7)
                            .frame(width: 18)

                        Button {
                            changelogSearchQuery = ""
                            showFullChangelogSheet = true
                        } label: {
                            HStack(spacing: 6) {
                                Text("还有 \(hiddenCount) 个更早历史版本（点击打开完整可搜索时间线）")
                                    .font(.system(size: 11.5, weight: .medium))
                                Spacer()
                                Image(systemName: "chevron.right")
                                    .font(.system(size: 9.5, weight: .bold))
                            }
                            .foregroundStyle(DS.inkSecondary)
                            .padding(.horizontal, 11)
                            .padding(.vertical, 7)
                            .background(RoundedRectangle(cornerRadius: 8.5, style: .continuous).fill(DS.surfaceMuted.opacity(0.75)))
                        }
                        .buttonStyle(.plain)
                        .pointingHand()
                    }
                    .padding(.top, 2)
                }
            }
        }
        .padding(16)
        .craftCard(cornerRadius: DS.radiusLarge)
    }

    private func releaseTimelineRow(
        note: AppReleaseNote,
        isLatest: Bool,
        isLast: Bool,
        isExpanded: Bool,
        onToggle: @escaping () -> Void
    ) -> some View {
        HStack(alignment: .top, spacing: 12) {
            VStack(spacing: 0) {
                ZStack {
                    if isLatest {
                        Circle()
                            .fill(DS.accent.opacity(0.20))
                            .frame(width: 18, height: 18)
                    }
                    Circle()
                        .fill(isLatest ? DS.accent : DS.inkTertiary.opacity(0.45))
                        .frame(width: isLatest ? 8.5 : 7, height: isLatest ? 8.5 : 7)
                }
                .frame(width: 18, height: 22)

                if !isLast {
                    Rectangle()
                        .fill(DS.borderSubtle)
                        .frame(width: 1.5)
                        .frame(maxHeight: .infinity)
                }
            }

            VStack(alignment: .leading, spacing: 6) {
                Button(action: onToggle) {
                    HStack(spacing: 7) {
                        Text(note.version)
                            .font(.system(size: 12, weight: .bold, design: .monospaced))
                            .foregroundStyle(isLatest ? DS.accent : DS.inkPrimary)
                            .padding(.horizontal, 7.5)
                            .padding(.vertical, 2)
                            .background(Capsule().fill(isLatest ? DS.accentSoft : DS.surfaceMuted))

                        if isLatest {
                            Text("当前版本")
                                .font(.system(size: 10, weight: .semibold))
                                .foregroundStyle(DS.sage)
                                .padding(.horizontal, 6.5)
                                .padding(.vertical, 2)
                                .background(Capsule().fill(DS.sageSoft))
                        } else {
                            Text(note.tag)
                                .font(.system(size: 10, weight: .medium))
                                .foregroundStyle(DS.inkTertiary)
                                .padding(.horizontal, 6.5)
                                .padding(.vertical, 2)
                                .background(Capsule().fill(DS.surfaceMuted.opacity(0.85)))
                        }

                        Text(note.title)
                            .font(.system(size: 12.5, weight: .semibold))
                            .foregroundStyle(DS.inkPrimary)
                            .lineLimit(1)

                        Spacer(minLength: 6)

                        Text(note.date)
                            .font(.system(size: 11, design: .monospaced))
                            .foregroundStyle(DS.inkTertiary)

                        Image(systemName: "chevron.right")
                            .font(.system(size: 9.5, weight: .semibold))
                            .foregroundStyle(DS.inkTertiary)
                            .rotationEffect(.degrees(isExpanded ? 90 : 0))
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .pointingHand()

                if isExpanded {
                    VStack(alignment: .leading, spacing: 5) {
                        ForEach(note.highlights, id: \.self) { item in
                            HStack(alignment: .top, spacing: 7) {
                                Circle()
                                    .fill(isLatest ? DS.accent.opacity(0.75) : DS.inkTertiary.opacity(0.55))
                                    .frame(width: 4.5, height: 4.5)
                                    .padding(.top, 6)
                                Text(item)
                                    .font(.system(size: 12))
                                    .foregroundStyle(DS.inkSecondary)
                                    .lineSpacing(3)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                        }
                    }
                    .padding(.top, 2)
                    .padding(.bottom, isLast ? 2 : 12)
                    .transition(.opacity.combined(with: .move(edge: .top)))
                } else {
                    Color.clear.frame(height: isLast ? 2 : 10)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private var fullChangelogSheetContent: some View {
        let q = changelogSearchQuery.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let filtered = AppVersionInfo.releaseHistory.filter { note in
            guard !q.isEmpty else { return true }
            return note.version.lowercased().contains(q)
                || note.title.lowercased().contains(q)
                || note.tag.lowercased().contains(q)
                || note.highlights.contains(where: { $0.lowercased().contains(q) })
        }

        return VStack(spacing: 0) {
            HStack(spacing: 10) {
                LoomaBrandIcon(size: 28)
                VStack(alignment: .leading, spacing: 1) {
                    Text("拾光 · Looma 完整更新记录")
                        .font(.system(size: 15, weight: .bold))
                        .foregroundStyle(DS.inkPrimary)
                    Text("共收录 \(AppVersionInfo.releaseHistory.count) 个发布版本，按时间倒序排列")
                        .font(.system(size: 11.5))
                        .foregroundStyle(DS.inkSecondary)
                }
                Spacer()
                Button("完成") {
                    showFullChangelogSheet = false
                }
                .buttonStyle(PillActionButtonStyle(foreground: .white, background: DS.accent, border: .clear))
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 14)

            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 12))
                    .foregroundStyle(DS.inkTertiary)
                TextField("搜索版本号或更新内容（如：v1.2、截图、分类、AI）…", text: $changelogSearchQuery)
                    .textFieldStyle(.plain)
                    .font(.system(size: 12.5))
                if !changelogSearchQuery.isEmpty {
                    Button {
                        changelogSearchQuery = ""
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.system(size: 12))
                            .foregroundStyle(DS.inkTertiary)
                    }
                    .buttonStyle(.plain)
                    .pointingHand()
                }
            }
            .padding(.horizontal, 11)
            .padding(.vertical, 7.5)
            .background(RoundedRectangle(cornerRadius: 9).fill(DS.surfaceMuted))
            .padding(.horizontal, 18)
            .padding(.bottom, 12)

            Rectangle().fill(DS.borderSubtle).frame(height: 1)

            ScrollView {
                if filtered.isEmpty {
                    VStack(spacing: 6) {
                        Image(systemName: "doc.text.magnifyingglass")
                            .font(.system(size: 22))
                            .foregroundStyle(DS.inkTertiary)
                        Text("未找到匹配的更新记录")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(DS.inkSecondary)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 48)
                } else {
                    VStack(alignment: .leading, spacing: 0) {
                        ForEach(Array(filtered.enumerated()), id: \.element.id) { idx, note in
                            releaseTimelineRow(
                                note: note,
                                isLatest: note.version == AppVersionInfo.releaseHistory.first?.version,
                                isLast: idx == filtered.count - 1,
                                isExpanded: true,
                                onToggle: {}
                            )
                        }
                    }
                    .padding(18)
                }
            }
        }
        .frame(width: 620, height: 520)
        .background(DS.canvas)
    }

    // MARK: - 4. Quick Access Strip & Colophon

    private var quickAccessStrip: some View {
        HStack(spacing: 12) {
            HStack(spacing: 14) {
                shortcutBadge(title: "全局 AI 副驾", keys: store.settings.aiGlobalShortcut.displayString)
                Rectangle()
                    .fill(DS.borderSubtle)
                    .frame(width: 1, height: 16)
                shortcutBadge(title: "快速记录想法", keys: store.settings.quickCaptureGlobalShortcut.displayString)
            }

            Spacer()

            HStack(spacing: 8) {
                Button {
                    onSelectSettingsTab("shortcuts")
                } label: {
                    Label("快捷键设置", systemImage: "command")
                }
                .buttonStyle(PillActionButtonStyle())

                Button {
                    onSelectSettingsTab("backup")
                } label: {
                    Label("云备份", systemImage: "icloud.and.arrow.up")
                }
                .buttonStyle(PillActionButtonStyle())
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .craftCard(cornerRadius: DS.radiusLarge)
    }

    private func shortcutBadge(title: String, keys: String) -> some View {
        HStack(spacing: 6) {
            Text(title)
                .font(.system(size: 11.5, weight: .medium))
                .foregroundStyle(DS.inkSecondary)
            Text(keys)
                .font(.system(size: 10.5, weight: .semibold, design: .monospaced))
                .foregroundStyle(DS.inkPrimary)
                .padding(.horizontal, 7)
                .padding(.vertical, 2.5)
                .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(DS.surfaceMuted))
                .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).strokeBorder(DS.borderSubtle, lineWidth: 1))
        }
    }

    private var colophonFooter: some View {
        HStack(spacing: 6) {
            Text("拾光 · Looma")
                .font(.system(size: 11.5, weight: .semibold))
                .foregroundStyle(DS.inkTertiary)
            Text("·")
                .foregroundStyle(DS.inkTertiary.opacity(0.6))
            Text("原生 macOS 本地优先应用")
                .font(.system(size: 11.5))
                .foregroundStyle(DS.inkTertiary)
            Text("·")
                .foregroundStyle(DS.inkTertiary.opacity(0.6))
            Button {
                NSWorkspace.shared.open(AppVersionInfo.githubRepositoryURL)
            } label: {
                Text("GitHub 开源（MIT）")
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(DS.accent)
            }
            .buttonStyle(.plain)
            .pointingHand()
        }
        .frame(maxWidth: .infinity)
        .padding(.top, 4)
    }

    // MARK: - Helpers

    private func copyVersionSummary() {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(AppVersionInfo.copyableSummary, forType: .string)
        store.showToast(message: "已复制版本信息", detail: AppVersionInfo.displayVersion, accent: .success)
        withAnimation(DS.springSnappy) {
            didCopyVersion = true
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.0) {
            withAnimation(DS.springSnappy) {
                didCopyVersion = false
            }
        }
    }

    private func abbreviatedPath(_ path: String) -> String {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        if path.hasPrefix(home) {
            return "~" + path.dropFirst(home.count)
        }
        return path
    }
}
