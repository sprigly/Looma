import SwiftUI
import AppKit
import ApplicationServices

struct SettingsView: View {
    @EnvironmentObject var store: AppStore

    enum SettingsTab: String, CaseIterable, Identifiable {
        case general = "general"
        case dockEffects = "dockEffects"
        case shortcuts = "shortcuts"
        case board = "board"
        case backup = "backup"
        case ai = "ai"
        case about = "about"

        var id: String { rawValue }

        var title: String {
            switch self {
            case .general: return "通用与仪表盘"
            case .dockEffects: return "浮窗与特效"
            case .shortcuts: return "快捷键与提醒"
            case .board: return "项目与看板"
            case .backup: return "云备份"
            case .ai: return "云端 AI"
            case .about: return "关于"
            }
        }

        var icon: String {
            switch self {
            case .general: return "slider.horizontal.3"
            case .dockEffects: return "wand.and.stars"
            case .shortcuts: return "command"
            case .board: return "rectangle.3.group"
            case .backup: return "icloud.and.arrow.up"
            case .ai: return "sparkles"
            case .about: return "info.circle"
            }
        }
    }

    @State private var selectedTab: SettingsTab = .general
    @State private var showAIAdvanced: Bool = true
    @State private var accessibilityTrusted: Bool = AXIsProcessTrusted()
    @State private var discoveredSnapshots: [BackupSnapshotItem] = []
    @State private var inspectingSnapshot: BackupSnapshotItem? = nil
    @State private var blobPoolStats: BackupBlobPoolStats? = nil
    @State private var isLoadingBackupOverview: Bool = false
    @State private var isCleaningBlobs: Bool = false
    @State private var backupRefreshTask: Task<Void, Never>? = nil
    @State private var gcFeedbackMessage: String? = nil
    @State private var showBackupGuide = false
    @State private var showBackupPreferences = false
    @State private var editingBackupSchedule = false
    @State private var backupDraft = BackupPreferencesDraft()
    @State private var backupTestTask: Task<Void, Never>?
    @State private var showAllBackupHistory = false
    @State private var isTestingAI: Bool = false
    @State private var aiTestResult: (ok: Bool, message: String)? = nil
    @State private var isFetchingModels: Bool = false
    @State private var modelFetchMessage: (ok: Bool, message: String)? = nil
    @State private var modelSearchQuery: String = ""
    @State private var showModelDropdown: Bool = false
    @State private var onlyThinkingDropdownModels: Bool = false
    @State private var showFullAccessConfirmAlert: Bool = false
    @State private var isTestingBackup: Bool = false
    @State private var backupTestResult: (ok: Bool, message: String)? = nil
    @State private var shortcutStatusMsg: String? = nil
    @State private var newProjectCategoryDraft: String = ""
    @State private var renamingCategoryOld: String? = nil
    @State private var renamingCategoryDraft: String = ""
    @State private var columnPendingRemoval: TaskColumnKind?
    @State private var customContextBudgetInput: String = ""
    @State private var customContextBudgetHint: String? = nil
    @Namespace private var tabNS

    private var dashboardEditableModules: [DashboardModule] {
        [.todayFollowUps, .activeProjects, .recentIdeas, .recentDocuments]
    }

    private var settingsTabBarContent: some View {
        HStack(spacing: 2) {
            ForEach(SettingsTab.allCases) { tab in
                let isSel = selectedTab == tab
                Button {
                    guard selectedTab != tab else { return }
                    withAnimation(DS.springSnappy) {
                        selectedTab = tab
                    }
                    if store.selectedSettingsTab != tab.rawValue {
                        store.selectedSettingsTab = tab.rawValue
                    }
                } label: {
                    HStack(spacing: 4.5) {
                        Image(systemName: tab.icon)
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(isSel ? DS.accent : DS.inkTertiary)
                        Text(tab.title)
                            .font(.system(size: 11.5, weight: isSel ? .semibold : .medium))
                            .foregroundStyle(isSel ? DS.inkPrimary : DS.inkSecondary)
                            .fixedSize(horizontal: true, vertical: false)
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 7)
                    .background {
                        if isSel {
                            Capsule()
                                .fill(DS.surfaceElevated)
                                .overlay(
                                    Capsule()
                                        .strokeBorder(DS.borderSubtle, lineWidth: 0.8)
                                        .allowsHitTesting(false)
                                )
                                .shadow(color: Color.black.opacity(0.06), radius: 4, y: 1.5)
                                .matchedGeometryEffect(id: "settings-tab-pill", in: tabNS)
                                .allowsHitTesting(false)
                        }
                    }
                    .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .pointingHand()
            }
        }
        .padding(4)
        .background {
            Capsule()
                .fill(DS.surfaceMuted)
                .overlay(Capsule().strokeBorder(DS.borderSubtle, lineWidth: 0.8))
                .allowsHitTesting(false)
        }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                // Elevated Settings Hero Header
                HStack(alignment: .center, spacing: 12) {
                    ZStack {
                        RoundedRectangle(cornerRadius: 11, style: .continuous)
                            .fill(DS.accentSoft)
                            .frame(width: 38, height: 38)
                        Image(systemName: "gearshape.2.fill")
                            .font(.system(size: 16, weight: .semibold))
                            .foregroundStyle(DS.accent)
                    }

                    VStack(alignment: .leading, spacing: 2.5) {
                        HStack(spacing: 8) {
                            Text("偏好设置")
                                .font(.system(size: 20, weight: .bold))
                                .foregroundStyle(DS.inkPrimary)
                            if selectedTab != .about {
                                Button {
                                    withAnimation(DS.springSnappy) {
                                        selectedTab = .about
                                        store.selectedSettingsTab = SettingsTab.about.rawValue
                                    }
                                } label: {
                                    Text(AppVersionInfo.displayVersion)
                                        .font(.system(size: 10.5, weight: .semibold, design: .monospaced))
                                        .foregroundStyle(DS.accent)
                                        .padding(.horizontal, 8)
                                        .padding(.vertical, 2.5)
                                        .background(Capsule().fill(DS.accentSoft))
                                }
                                .buttonStyle(.plain)
                                .pointingHand()
                                .help("查看版本更新记录与关于页")
                            }
                        }
                        Text("按需定制界面主题、全局快捷键、桌面浮窗特效、云备份与 AI 副驾")
                            .font(.system(size: 12))
                            .foregroundStyle(DS.inkSecondary)
                    }

                    Spacer()
                }

                // Refined Segmented Category Tabs (direct HStack with zero ViewThatFits/overlay hit-test interference!)
                settingsTabBarContent

                // Active Tab Content
                Group {
                    switch selectedTab {
                    case .general: generalTab
                    case .dockEffects: dockEffectsTab
                    case .shortcuts: shortcutsTab
                    case .board: boardTab
                    case .backup: backupTab
                    case .ai: aiTab
                    case .about:
                        AboutView { tabRaw in
                            if let target = SettingsTab(rawValue: tabRaw) {
                                withAnimation(DS.springSnappy) {
                                    selectedTab = target
                                    store.selectedSettingsTab = target.rawValue
                                }
                            }
                        }
                    }
                }
            }
            .padding(.horizontal, 22)
            .padding(.top, 26)
            .padding(.bottom, 64)
            .frame(maxWidth: 820)
            .frame(maxWidth: .infinity)
        }
        .background(DS.canvas)
        .onAppear {
            if let tab = SettingsTab(rawValue: store.selectedSettingsTab) {
                selectedTab = tab
            }
        }
        .onChange(of: store.selectedSettingsTab) { _, val in
            if let tab = SettingsTab(rawValue: val), tab != selectedTab {
                selectedTab = tab
            }
        }
        .onChange(of: store.settings) { _, _ in
            store.saveToDisk()
        }
        .onChange(of: store.settings.backupEnabled) { _, _ in
            store.rescheduleBackupTimer()
        }
        .onChange(of: store.settings.backupFrequencyHours) { _, _ in
            store.rescheduleBackupTimer()
        }
        .onChange(of: store.settings.autoProjectDocsEnabled) { _, enabled in
            if enabled {
                store.syncProjectDocuments()
            }
        }
        .onChange(of: store.settings.enableSystemNotifications) { _, _ in
            store.syncFollowUpNotifications()
        }
        .onChange(of: store.settings.morningHour) { _, _ in
            store.syncFollowUpNotifications()
        }
        .onChange(of: store.settings.afternoonHour) { _, _ in
            store.syncFollowUpNotifications()
        }
        .onChange(of: store.secrets) { _, _ in
            store.saveSecretsToDisk()
        }
    }

    // MARK: - 1. General (Refined Apple Sequoia / Craft Studio Aesthetic)

    private var generalTab: some View {
        VStack(spacing: 16) {
            // 1. Visual Theme Preview Cards (Mini macOS Window Mockups)
            settingsCard(
                title: "外观主题",
                subtitle: "为长时间写作与整理打造的暖纸感浅色与低眩光墨韵深色",
                icon: "paintbrush.fill",
                tint: DS.accent
            ) {
                HStack(spacing: 12) {
                    ForEach(AppAppearance.allCases) { mode in
                        appearancePreviewCard(for: mode)
                    }
                }
            }

            // 1.5 Launch Splash Animation Style Picker + Live Preview
            settingsCard(
                title: "启动开屏动画",
                subtitle: "打开应用时的轻盈品牌揭幕动效（主界面在底层并行加载，任意点击即可跳过）",
                icon: "sparkles",
                tint: DS.warmAmber
            ) {
                VStack(spacing: 12) {
                    LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)], spacing: 10) {
                        ForEach(LaunchSplashStyle.allCases) { style in
                            let selected = store.settings.launchSplashStyle == style
                            Button {
                                withAnimation(DS.springSnappy) {
                                    store.settings.launchSplashStyle = style
                                    store.saveToDisk()
                                }
                            } label: {
                                HStack(spacing: 10) {
                                    ZStack {
                                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                                            .fill(selected ? DS.warmAmberSoft : DS.surfaceMuted)
                                            .frame(width: 30, height: 30)
                                        Image(systemName: style.icon)
                                            .font(.system(size: 13, weight: .semibold))
                                            .foregroundStyle(selected ? DS.warmAmber : DS.inkTertiary)
                                    }

                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(style.label)
                                            .font(.system(size: 12.5, weight: .semibold))
                                            .foregroundStyle(selected ? DS.inkPrimary : DS.inkSecondary)
                                        Text(style.shortDesc)
                                            .font(.system(size: 10.5))
                                            .foregroundStyle(DS.inkTertiary)
                                            .lineLimit(1)
                                    }

                                    Spacer(minLength: 4)

                                    Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                                        .font(.system(size: 15))
                                        .foregroundStyle(selected ? DS.warmAmber : DS.borderMedium)
                                }
                                .padding(.horizontal, 12)
                                .padding(.vertical, 10)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .background(
                                    RoundedRectangle(cornerRadius: 11, style: .continuous)
                                        .fill(selected ? DS.warmAmberSoft.opacity(0.45) : DS.surfaceMuted.opacity(0.55))
                                )
                                .overlay(
                                    RoundedRectangle(cornerRadius: 11, style: .continuous)
                                        .strokeBorder(selected ? DS.warmAmberBorder : DS.borderSubtle, lineWidth: selected ? 1.2 : 1)
                                        .allowsHitTesting(false)
                                )
                                .contentShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
                            }
                            .buttonStyle(TactileButtonStyle(scale: 0.985))
                        }
                    }

                    HStack(spacing: 10) {
                        Text(store.settings.launchSplashStyle == .off
                             ? "已关闭开屏动画，启动时将直接进入主界面"
                             : "当前风格：\(store.settings.launchSplashStyle.label)（\(store.settings.launchSplashStyle.shortDesc)）")
                            .font(.system(size: 11))
                            .foregroundStyle(DS.inkTertiary)
                        Spacer()
                        Button {
                            store.splashPreviewTick &+= 1
                        } label: {
                            Label("预览效果", systemImage: "play.fill")
                        }
                        .buttonStyle(PillActionButtonStyle(foreground: DS.warmAmber, background: DS.warmAmberSoft, border: DS.warmAmberBorder))
                        .disabled(store.settings.launchSplashStyle == .off)
                    }
                }
            }

            // 2. Dashboard Modules 2x2 Visual Grid + Project Limit
            settingsCard(
                title: "首页仪表盘模块",
                subtitle: "自由勾选首页需要呈现的卡片模块，点击卡片即可即时显示或隐藏",
                icon: "square.grid.2x2.fill",
                tint: DS.aiIris
            ) {
                VStack(spacing: 12) {
                    LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)], spacing: 10) {
                        ForEach(dashboardEditableModules) { module in
                            let isVisible = store.settings.visibleModules.contains(module)
                            let meta = dashboardModuleMeta(module)
                            Button {
                                withAnimation(DS.springSnappy) {
                                    if isVisible {
                                        store.settings.visibleModules.removeAll { $0 == module }
                                    } else {
                                        store.settings.visibleModules.append(module)
                                    }
                                }
                            } label: {
                                HStack(spacing: 10) {
                                    ZStack {
                                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                                            .fill(isVisible ? meta.tint.opacity(0.14) : DS.surfaceMuted)
                                            .frame(width: 30, height: 30)
                                        Image(systemName: meta.icon)
                                            .font(.system(size: 13, weight: .semibold))
                                            .foregroundStyle(isVisible ? meta.tint : DS.inkTertiary)
                                    }

                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(module.title)
                                            .font(.system(size: 12.5, weight: .semibold))
                                            .foregroundStyle(isVisible ? DS.inkPrimary : DS.inkSecondary)
                                        Text(meta.desc)
                                            .font(.system(size: 10.5))
                                            .foregroundStyle(DS.inkTertiary)
                                            .lineLimit(1)
                                    }

                                    Spacer(minLength: 4)

                                    Image(systemName: isVisible ? "checkmark.circle.fill" : "circle")
                                        .font(.system(size: 15))
                                        .foregroundStyle(isVisible ? DS.accent : DS.borderMedium)
                                }
                                .padding(.horizontal, 12)
                                .padding(.vertical, 10)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .background(
                                    RoundedRectangle(cornerRadius: 11, style: .continuous)
                                        .fill(isVisible ? DS.accentSoft.opacity(0.45) : DS.surfaceMuted.opacity(0.55))
                                )
                                .overlay(
                                    RoundedRectangle(cornerRadius: 11, style: .continuous)
                                        .strokeBorder(isVisible ? DS.accent.opacity(0.38) : DS.borderSubtle, lineWidth: isVisible ? 1.2 : 1)
                                )
                            }
                            .buttonStyle(TactileButtonStyle(scale: 0.985))
                        }
                    }

                    Divider().opacity(0.5)

                    HStack(spacing: 12) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("仪表盘展示进行中项目数量")
                                .font(.system(size: 12.5, weight: .semibold))
                                .foregroundStyle(DS.inkPrimary)
                            Text("置顶项目始终优先展示，其余按最近活跃顺序自动精选")
                                .font(.system(size: 11))
                                .foregroundStyle(DS.inkTertiary)
                        }
                        Spacer()
                        HStack(spacing: 8) {
                            Text("\(store.settings.dashboardProjectLimit) 个")
                                .font(.system(size: 12, weight: .bold, design: .monospaced))
                                .foregroundStyle(DS.accent)
                                .padding(.horizontal, 10)
                                .padding(.vertical, 4)
                                .background(Capsule().fill(DS.accentSoft))
                            Stepper("", value: $store.settings.dashboardProjectLimit, in: 2...8, step: 1)
                                .labelsHidden()
                        }
                    }
                    .padding(.top, 2)
                }
            }

            // 3. Sidebar Navigation Shortcuts
            settingsCard(
                title: "左侧导航外显入口",
                subtitle: "开启后将对应入口直接常驻在左侧主菜单；关闭则优雅收纳于「更多项」内",
                icon: "sidebar.left",
                tint: DS.sage
            ) {
                VStack(spacing: 0) {
                    ForEach(Array(SidebarExtraItem.allCases.enumerated()), id: \.element.id) { index, item in
                        let isPinned = store.isSidebarExtraPinned(item)
                        HStack(spacing: 11) {
                            ZStack {
                                RoundedRectangle(cornerRadius: 8, style: .continuous)
                                    .fill(isPinned ? DS.sageSoft : DS.surfaceMuted)
                                    .frame(width: 28, height: 28)
                                Image(systemName: item.icon)
                                    .font(.system(size: 12, weight: .semibold))
                                    .foregroundStyle(isPinned ? DS.sage : DS.inkTertiary)
                            }
                            VStack(alignment: .leading, spacing: 2) {
                                HStack(spacing: 6) {
                                    Text(item.title)
                                        .font(.system(size: 12.5, weight: .semibold))
                                        .foregroundStyle(DS.inkPrimary)
                                    Text(isPinned ? "主菜单常驻" : "收纳在更多项")
                                        .font(.system(size: 10, weight: .semibold))
                                        .foregroundStyle(isPinned ? DS.sage : DS.inkTertiary)
                                        .padding(.horizontal, 6.5)
                                        .padding(.vertical, 1.5)
                                        .background(Capsule().fill(isPinned ? DS.sageSoft : DS.surfaceMuted))
                                }
                                Text(item.subtitle)
                                    .font(.system(size: 11))
                                    .foregroundStyle(DS.inkTertiary)
                            }
                            Spacer()
                            customSwitch(isOn: Binding(
                                get: { isPinned },
                                set: { pinned in
                                    store.setSidebarExtraPinned(item, pinned: pinned)
                                }
                            ))
                        }
                        .padding(.vertical, 8)

                        if index < SidebarExtraItem.allCases.count - 1 {
                            Divider().opacity(0.5)
                        }
                    }
                }
            }

            // 3.5 Automatic Rule-Based Project Documents
            settingsCard(
                title: "项目文档自动同步",
                subtitle: "纯本地自动生成，项目与任务变动时实时同步到对应文档",
                icon: "doc.text.magnifyingglass",
                tint: DS.accent
            ) {
                HStack(spacing: 12) {
                    ZStack {
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .fill(store.settings.autoProjectDocsEnabled ? DS.accentSoft : DS.surfaceMuted)
                            .frame(width: 30, height: 30)
                        Image(systemName: "arrow.triangle.2.circlepath")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(store.settings.autoProjectDocsEnabled ? DS.accent : DS.inkTertiary)
                    }
                    VStack(alignment: .leading, spacing: 3) {
                        HStack(spacing: 6) {
                            Text("自动为每个项目维护项目文档")
                                .font(.system(size: 12.5, weight: .semibold))
                                .foregroundStyle(DS.inkPrimary)
                            Text(store.settings.autoProjectDocsEnabled ? "已开启 · 自动同步" : "已暂停")
                                .font(.system(size: 10, weight: .semibold))
                                .foregroundStyle(store.settings.autoProjectDocsEnabled ? DS.sage : DS.inkTertiary)
                                .padding(.horizontal, 6.5)
                                .padding(.vertical, 1.5)
                                .background(Capsule().fill(store.settings.autoProjectDocsEnabled ? DS.sageSoft : DS.surfaceMuted))
                        }
                        Text("自动汇总状态总览、按列任务、项目时间线、关联文档与规则检查；文末「## 我的笔记」下方手写内容始终原样保留。关闭后仅暂停同步，不会删除已有文档。")
                            .font(.system(size: 11))
                            .foregroundStyle(DS.inkTertiary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 8)
                    customSwitch(isOn: $store.settings.autoProjectDocsEnabled)
                }
                .padding(.vertical, 2)
            }

            // 4. Local Data Directory & Trash Retention
            settingsCard(
                title: "本地资料库位置与保留周期",
                subtitle: "全部想法、项目与 Markdown 文档均以明文文件安全保存在本机，随时可迁移或离线备份",
                icon: "externaldrive.fill",
                tint: DS.warmAmber
            ) {
                VStack(alignment: .leading, spacing: 12) {
                    HStack(spacing: 10) {
                        ZStack {
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .fill(DS.accentSoft)
                                .frame(width: 30, height: 30)
                            Image(systemName: "folder.fill")
                                .font(.system(size: 13))
                                .foregroundStyle(DS.accent)
                        }
                        VStack(alignment: .leading, spacing: 2) {
                            Text(store.dataDirectoryPath)
                                .font(.system(size: 12, weight: .medium, design: .monospaced))
                                .foregroundStyle(DS.inkPrimary)
                                .lineLimit(1)
                                .truncationMode(.middle)
                            Text(store.storageBreakdownSummary)
                                .font(.system(size: 11))
                                .foregroundStyle(DS.inkTertiary)
                        }
                        Spacer(minLength: 8)
                        if store.isUsingDefaultDataDirectory {
                            Text("默认文稿目录")
                                .font(.system(size: 10, weight: .semibold))
                                .foregroundStyle(DS.sage)
                                .padding(.horizontal, 7.5)
                                .padding(.vertical, 3)
                                .background(Capsule().fill(DS.sageSoft))
                        }
                    }
                    .padding(11)
                    .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(DS.surfaceMuted.opacity(0.75)))
                    .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(DS.borderSubtle, lineWidth: 1))

                    HStack(spacing: 8) {
                        Button {
                            chooseAndMigrateDataFolder()
                        } label: {
                            Label("更改目录并迁移…", systemImage: "folder.badge.gearshape")
                        }
                        .buttonStyle(PillActionButtonStyle(foreground: .white, background: DS.accent, border: .clear))

                        Button {
                            NSWorkspace.shared.open(URL(fileURLWithPath: store.dataDirectoryPath))
                        } label: {
                            Label("在 Finder 中打开", systemImage: "arrow.up.forward.square")
                        }
                        .buttonStyle(PillActionButtonStyle())

                        if !store.isUsingDefaultDataDirectory {
                            Button("恢复默认位置") {
                                store.migrateDataDirectory(to: AppStore.defaultDataDirectoryURL)
                            }
                            .buttonStyle(PillActionButtonStyle())
                        }

                        Spacer()
                    }

                    Divider().opacity(0.5)

                    HStack(spacing: 12) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("「最近删除」自动保留时长")
                                .font(.system(size: 12.5, weight: .semibold))
                                .foregroundStyle(DS.inkPrimary)
                            Text("被删除的内容将在回收站安全留存指定天数，期间可随时一键无损还原")
                                .font(.system(size: 11))
                                .foregroundStyle(DS.inkTertiary)
                        }
                        Spacer()
                        HStack(spacing: 8) {
                            Text("\(store.settings.trashRetentionDays) 天")
                                .font(.system(size: 12, weight: .bold, design: .monospaced))
                                .foregroundStyle(DS.warmAmber)
                                .padding(.horizontal, 10)
                                .padding(.vertical, 4)
                                .background(Capsule().fill(DS.warmAmberSoft))
                            Stepper("", value: $store.settings.trashRetentionDays, in: 7...90, step: 5)
                                .labelsHidden()
                        }
                    }
                }
            }
        }
    }

    private func appearancePreviewCard(for mode: AppAppearance) -> some View {
        let active = store.settings.appearance == mode
        let desc: String = {
            switch mode {
            case .system: return "随 macOS 自动切换"
            case .light: return "温润宣纸 · 护眼清晰"
            case .dark: return "低眩墨韵 · 专注沉浸"
            }
        }()

        return Button {
            withAnimation(DS.springSnappy) {
                store.settings.appearance = mode
            }
        } label: {
            VStack(alignment: .leading, spacing: 9) {
                // Miniature macOS Window Visual Thumbnail
                ZStack {
                    switch mode {
                    case .light:
                        miniWindowMockup(isDark: false)
                    case .dark:
                        miniWindowMockup(isDark: true)
                    case .system:
                        GeometryReader { g in
                            ZStack {
                                miniWindowMockup(isDark: false)
                                miniWindowMockup(isDark: true)
                                    .mask(
                                        HStack(spacing: 0) {
                                            Color.clear.frame(width: g.size.width * 0.5)
                                            Color.black
                                        }
                                    )
                                Rectangle()
                                    .fill(Color.white.opacity(0.45))
                                    .frame(width: 1)
                            }
                        }
                    }
                }
                .frame(height: 68)
                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .strokeBorder(active ? DS.accent.opacity(0.65) : DS.borderMedium.opacity(0.65), lineWidth: active ? 1.6 : 0.9)
                )

                HStack(spacing: 6) {
                    VStack(alignment: .leading, spacing: 1.5) {
                        Text(mode.label)
                            .font(.system(size: 12.5, weight: .bold))
                            .foregroundStyle(active ? DS.accent : DS.inkPrimary)
                        Text(desc)
                            .font(.system(size: 10.5))
                            .foregroundStyle(DS.inkTertiary)
                            .lineLimit(1)
                    }
                    Spacer()
                    Image(systemName: active ? "checkmark.circle.fill" : "circle")
                        .font(.system(size: 14.5))
                        .foregroundStyle(active ? DS.accent : DS.borderMedium)
                }
            }
            .padding(10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(active ? DS.accentSoft.opacity(0.55) : DS.surfaceMuted.opacity(0.55))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(active ? DS.accent.opacity(0.50) : DS.borderSubtle, lineWidth: active ? 1.4 : 1)
            )
        }
        .buttonStyle(TactileButtonStyle(scale: 0.985))
    }

    private func miniWindowMockup(isDark: Bool) -> some View {
        let bg = isDark ? Color(hex: 0x15171D) : Color(hex: 0xF7F5F0)
        let side = isDark ? Color(hex: 0x1D2028) : Color(hex: 0xECE9E1)
        let card = isDark ? Color(hex: 0x232732) : Color.white
        let line = isDark ? Color.white.opacity(0.16) : Color.black.opacity(0.10)
        let accent = isDark ? Color(hex: 0x748FFC) : Color(hex: 0x3B5BDB)

        return HStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: 3) {
                    Circle().fill(Color(hex: 0xFF5F57)).frame(width: 4.5, height: 4.5)
                    Circle().fill(Color(hex: 0xFEBC2E)).frame(width: 4.5, height: 4.5)
                    Circle().fill(Color(hex: 0x28C840)).frame(width: 4.5, height: 4.5)
                }
                RoundedRectangle(cornerRadius: 2).fill(accent.opacity(0.75)).frame(width: 24, height: 5)
                RoundedRectangle(cornerRadius: 2).fill(line).frame(width: 20, height: 4)
                RoundedRectangle(cornerRadius: 2).fill(line).frame(width: 22, height: 4)
                Spacer()
            }
            .padding(6)
            .frame(width: 42)
            .background(side)

            VStack(alignment: .leading, spacing: 5) {
                RoundedRectangle(cornerRadius: 2).fill(line).frame(width: 48, height: 5)
                HStack(spacing: 5) {
                    RoundedRectangle(cornerRadius: 4).fill(card).frame(height: 22)
                        .overlay(
                            VStack(alignment: .leading, spacing: 3) {
                                RoundedRectangle(cornerRadius: 1.5).fill(accent.opacity(0.65)).frame(width: 18, height: 3)
                                RoundedRectangle(cornerRadius: 1.5).fill(line).frame(width: 26, height: 3)
                            }.padding(4),
                            alignment: .topLeading
                        )
                    RoundedRectangle(cornerRadius: 4).fill(card).frame(height: 22)
                        .overlay(
                            VStack(alignment: .leading, spacing: 3) {
                                RoundedRectangle(cornerRadius: 1.5).fill(Color(hex: 0x34D399).opacity(0.7)).frame(width: 16, height: 3)
                                RoundedRectangle(cornerRadius: 1.5).fill(line).frame(width: 24, height: 3)
                            }.padding(4),
                            alignment: .topLeading
                        )
                }
                RoundedRectangle(cornerRadius: 4).fill(card).frame(height: 14)
                Spacer(minLength: 0)
            }
            .padding(7)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(bg)
        }
    }

    private func dashboardModuleMeta(_ module: DashboardModule) -> (icon: String, tint: Color, desc: String) {
        switch module {
        case .todayFollowUps: return ("bell.badge.fill", DS.warmAmber, "今日到期与待跟进事项")
        case .activeProjects: return ("rectangle.stack.fill", DS.accent, "重点推进中的项目进度")
        case .recentIdeas: return ("lightbulb.fill", DS.aiIris, "最新随手记下的灵感卡片")
        case .recentDocuments: return ("doc.text.fill", DS.sage, "近期编辑的 Markdown 文档")
        case .backupStatus: return ("icloud.fill", DS.accent, "本地数据与云备份概览")
        }
    }

    private func chooseAndMigrateDataFolder() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        panel.prompt = "迁移至此文件夹"
        panel.message = "选择新的本地数据存放位置（将在所选位置创建专属 Looma 数据目录，迁移后自动清理旧目录）"
        panel.begin { response in
            guard response == .OK, let url = panel.url else { return }
            Task { @MainActor in
                store.migrateDataDirectory(to: url)
            }
        }
    }

    // MARK: - 1.5 Floating Dock Glass, Aurora & Motion Customization

    private var dockEffectsTab: some View {
        VStack(spacing: 14) {
            dockLivePreviewCard
            dockGlassMaterialCard
            dockAuroraEffectsCard
            dockMotionAndGeometryCard
        }
    }

    private var dockLivePreviewCard: some View {
        let s = store.settings
        let isDarkPreview = s.dockGlassMaterial == .crystalDark || s.appearance == .dark
        let radius = CGFloat(s.dockCornerRadius)
        let theme = s.dockAuroraTheme

        return VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 10) {
                ZStack {
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(DS.aiSoft)
                        .frame(width: 28, height: 28)
                    Image(systemName: "wand.and.stars")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(DS.aiIris)
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text("实时毛玻璃与流光预览")
                        .font(.system(size: 13.5, weight: .bold))
                        .foregroundStyle(DS.inkPrimary)
                    Text("下方任意参数调整都会即时同步至桌面 AI 浮窗，所见即所得")
                        .font(.system(size: 11.5))
                        .foregroundStyle(DS.inkSecondary)
                }
                Spacer()
                Button {
                    GlobalOverlayController.shared.toggleGlobalAI()
                } label: {
                    Label("唤起 / 收起真实浮窗", systemImage: "sparkles")
                }
                .buttonStyle(PillActionButtonStyle(foreground: .white, background: theme.primaryAccent, border: .clear))
            }

            // Colorful Wallpaper Backdrop showing real glass translucency + rotating aurora halo
            ZStack {
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill(
                        LinearGradient(
                            colors: isDarkPreview
                                ? [Color(hex: 0x17153B), Color(hex: 0x2E236C), Color(hex: 0x0F172A)]
                                : [Color(hex: 0xE0E7FF), Color(hex: 0xF3E8FF), Color(hex: 0xFEF3C7)],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
                    .overlay {
                        ZStack {
                            Circle()
                                .fill(Color(hex: 0x7C3AED).opacity(isDarkPreview ? 0.50 : 0.30))
                                .frame(width: 170, height: 170)
                                .blur(radius: 36)
                                .offset(x: -160, y: -25)
                            Circle()
                                .fill(Color(hex: 0x38BDF8).opacity(isDarkPreview ? 0.45 : 0.30))
                                .frame(width: 160, height: 160)
                                .blur(radius: 36)
                                .offset(x: 150, y: -10)
                            Circle()
                                .fill(Color(hex: 0xF59E0B).opacity(isDarkPreview ? 0.35 : 0.30))
                                .frame(width: 140, height: 140)
                                .blur(radius: 32)
                                .offset(x: 20, y: 38)
                        }
                    }
                    .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))

                TimelineView(.animation(minimumInterval: 1.0 / 30.0, paused: s.dockGlowBehavior == .off)) { tl in
                    let angle = (tl.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 5.0) / 5.0) * 360.0
                    let ring = AngularGradient(colors: theme.colors, center: .center, angle: .degrees(angle))

                    ZStack {
                        if s.dockAmbientHalo && s.dockGlowBehavior != .off {
                            RoundedRectangle(cornerRadius: radius + 6, style: .continuous)
                                .fill(ring)
                                .frame(width: 472, height: 58)
                                .blur(radius: 22)
                                .opacity(0.62 * s.dockHaloIntensity)
                        }

                        HStack(spacing: 8) {
                            Circle()
                                .fill(ring)
                                .frame(width: 26, height: 26)
                                .overlay(Image(systemName: "sparkles").font(.system(size: 11, weight: .bold)).foregroundStyle(.white))

                            Image(systemName: "clock.arrow.circlepath")
                                .font(.system(size: 11.5, weight: .semibold))
                                .foregroundStyle(isDarkPreview ? Color.white.opacity(0.75) : DS.inkSecondary)
                                .frame(width: 26, height: 26)
                                .background(Circle().fill(isDarkPreview ? Color.white.opacity(0.10) : Color.black.opacity(0.06)))

                            Text("提问或推进项目，输入 @ 引用项目…")
                                .font(.system(size: 12.5))
                                .foregroundStyle(isDarkPreview ? Color.white.opacity(0.70) : DS.inkSecondary)
                                .lineLimit(1)
                                .truncationMode(.tail)

                            Spacer()

                            HStack(spacing: 4) {
                                Text(s.aiModelName.isEmpty ? "deepseek-reasoner" : s.aiModelName)
                                    .font(.system(size: 10, weight: .semibold, design: .monospaced))
                                    .foregroundStyle(isDarkPreview ? Color.white.opacity(0.82) : DS.inkSecondary)
                                    .lineLimit(1)
                                    .frame(maxWidth: 110)
                                EffortSignalBars(effort: s.aiThinkingEffort, activeColor: theme.primaryAccent)
                            }
                            .padding(.horizontal, 8)
                            .padding(.vertical, 4)
                            .background(Capsule().fill(isDarkPreview ? Color.white.opacity(0.10) : Color.black.opacity(0.06)))

                            Image(systemName: "xmark")
                                .font(.system(size: 9, weight: .bold))
                                .foregroundStyle(isDarkPreview ? Color.white.opacity(0.65) : DS.inkTertiary)
                                .frame(width: 24, height: 24)
                                .background(Circle().fill(isDarkPreview ? Color.white.opacity(0.09) : Color.black.opacity(0.055)))
                        }
                        .padding(.horizontal, 12)
                        .frame(width: 468, height: 50)
                        .background(
                            RoundedRectangle(cornerRadius: radius, style: .continuous)
                                .fill(isDarkPreview ? Color(hex: 0x161822).opacity(s.dockGlassTintOpacity) : Color.white.opacity(s.dockGlassTintOpacity))
                                .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: radius, style: .continuous))
                        )
                        .overlay {
                            if s.dockSpecularBevel {
                                RoundedRectangle(cornerRadius: radius, style: .continuous)
                                    .strokeBorder(
                                        LinearGradient(
                                            colors: [Color.white.opacity(isDarkPreview ? 0.30 : 0.92), Color.white.opacity(0.08), Color.clear],
                                            startPoint: .top,
                                            endPoint: .bottom
                                        ),
                                        lineWidth: 1
                                    )
                                    .padding(1)
                            }
                        }
                        .overlay(
                            RoundedRectangle(cornerRadius: radius, style: .continuous)
                                .strokeBorder(
                                    s.dockGlowBehavior == .off
                                        ? AnyShapeStyle(Color.white.opacity(isDarkPreview ? 0.18 : 0.65))
                                        : AnyShapeStyle(ring),
                                    lineWidth: s.dockGlowBehavior == .off ? 1 : 1.7
                                )
                        )
                    }
                }
            }
            .frame(height: 122)
        }
        .padding(16)
        .craftCard(cornerRadius: DS.radiusLarge)
    }

    private var dockGlassMaterialCard: some View {
        settingsCard(
            title: "毛玻璃材质与通透度",
            subtitle: "跨应用非激活浮窗默认启用原生实时桌面模糊，文字清晰易读",
            icon: "square.on.square.intersection.dashed",
            tint: DS.aiIris
        ) {
            VStack(alignment: .leading, spacing: 12) {
                LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)], spacing: 10) {
                    ForEach(DockGlassMaterial.allCases) { mat in
                        let selected = store.settings.dockGlassMaterial == mat
                        Button {
                            withAnimation(DS.springSnappy) {
                                store.settings.dockGlassMaterial = mat
                                store.settings.dockGlassTintOpacity = mat.defaultTintOpacity
                            }
                        } label: {
                            VStack(alignment: .leading, spacing: 4) {
                                HStack {
                                    Circle()
                                        .fill(selected ? store.settings.dockAuroraTheme.primaryAccent : DS.inkTertiary.opacity(0.35))
                                        .frame(width: 7, height: 7)
                                    Text(mat.label)
                                        .font(.system(size: 12.5, weight: .bold))
                                        .foregroundStyle(DS.inkPrimary)
                                    Spacer()
                                    if selected {
                                        Image(systemName: "checkmark.circle.fill")
                                            .font(.system(size: 12))
                                            .foregroundStyle(store.settings.dockAuroraTheme.primaryAccent)
                                    }
                                }
                                Text(mat.shortDesc)
                                    .font(.system(size: 11))
                                    .foregroundStyle(DS.inkSecondary)
                                    .lineSpacing(2)
                                    .multilineTextAlignment(.leading)
                            }
                            .padding(11)
                            .frame(maxWidth: .infinity, alignment: .topLeading)
                            .background(RoundedRectangle(cornerRadius: 10).fill(selected ? DS.aiSoft : DS.surfaceMuted.opacity(0.65)))
                            .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(selected ? DS.aiIris.opacity(0.55) : DS.borderSubtle, lineWidth: selected ? 1.4 : 1))
                        }
                        .buttonStyle(TactileButtonStyle(scale: 0.985))
                    }
                }

                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Text("毛玻璃底色浓度（越低越通透，越高文字对比度越强）")
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(DS.inkPrimary)
                        Spacer()
                        Text("\(Int(round(store.settings.dockGlassTintOpacity * 100)))%")
                            .font(.system(size: 12, weight: .bold, design: .monospaced))
                            .foregroundStyle(DS.aiIris)
                    }
                    Slider(value: $store.settings.dockGlassTintOpacity, in: 0.12...0.85)
                }

                Divider().opacity(0.5)

                settingsToggleRow(
                    title: "顶部镜面高光折射描边（Liquid Glass Bevel）",
                    subtitle: "在玻璃边缘叠加 1pt 顶部漫反射高光与微暗倒角，呈现真实立体玻璃厚度",
                    isOn: $store.settings.dockSpecularBevel
                )
            }
        }
    }

    private var dockAuroraEffectsCard: some View {
        settingsCard(
            title: "极光边框、底盘光晕与交互光效",
            subtitle: "自定义虹彩流光边框、底盘漫射光晕、鼠标折射高光与流式输出扫光",
            icon: "sparkle",
            tint: DS.aiIris
        ) {
            VStack(alignment: .leading, spacing: 12) {
                VStack(alignment: .leading, spacing: 6) {
                    Text("极光配色主题")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(DS.inkSecondary)

                    HStack(spacing: 8) {
                        ForEach(DockAuroraTheme.allCases) { theme in
                            let selected = store.settings.dockAuroraTheme == theme
                            Button {
                                withAnimation(DS.springSnappy) {
                                    store.settings.dockAuroraTheme = theme
                                }
                            } label: {
                                VStack(spacing: 6) {
                                    Circle()
                                        .fill(AngularGradient(colors: theme.colors, center: .center))
                                        .frame(width: 24, height: 24)
                                        .overlay(
                                            Circle()
                                                .strokeBorder(.white, lineWidth: selected ? 2.2 : 0)
                                        )
                                        .shadow(color: theme.primaryAccent.opacity(selected ? 0.55 : 0.2), radius: 5)
                                    Text(theme.label)
                                        .font(.system(size: 11, weight: selected ? .bold : .medium))
                                        .foregroundStyle(selected ? DS.inkPrimary : DS.inkSecondary)
                                }
                                .padding(.vertical, 8)
                                .frame(maxWidth: .infinity)
                                .background(RoundedRectangle(cornerRadius: 10).fill(selected ? theme.primaryAccent.opacity(0.12) : DS.surfaceMuted.opacity(0.65)))
                                .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(selected ? theme.primaryAccent.opacity(0.55) : DS.borderSubtle, lineWidth: selected ? 1.3 : 1))
                            }
                            .buttonStyle(TactileButtonStyle(scale: 0.97))
                        }
                    }
                }

                HStack {
                    Text("流光边框触发时机")
                        .font(.system(size: 12.5, weight: .medium))
                        .foregroundStyle(DS.inkPrimary)
                    Spacer()
                    HStack(spacing: 4) {
                        ForEach(DockGlowBehavior.allCases) { mode in
                            let active = store.settings.dockGlowBehavior == mode
                            Button(mode.label) {
                                withAnimation(DS.springSnappy) {
                                    store.settings.dockGlowBehavior = mode
                                }
                            }
                            .font(.system(size: 11.5, weight: active ? .semibold : .medium))
                            .foregroundStyle(active ? DS.aiIris : DS.inkSecondary)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 5)
                            .background(Capsule().fill(active ? DS.aiSoft : DS.surfaceMuted))
                            .buttonStyle(.plain)
                            .pointingHand()
                        }
                    }
                }

                Divider().opacity(0.5)

                settingsToggleRow(
                    title: "底盘极光漫射光晕（Ambient Halo）",
                    subtitle: "在浮窗背后透出一层柔和旋转的漫射光晕，流式生成时自动增强呼吸感",
                    isOn: $store.settings.dockAmbientHalo
                )

                if store.settings.dockAmbientHalo {
                    HStack(spacing: 10) {
                        Text("光晕强度")
                            .font(.system(size: 11.5))
                            .foregroundStyle(DS.inkSecondary)
                        Slider(value: $store.settings.dockHaloIntensity, in: 0.15...1.0)
                        Text("\(Int(round(store.settings.dockHaloIntensity * 100)))%")
                            .font(.system(size: 11.5, weight: .bold, design: .monospaced))
                            .foregroundStyle(DS.aiIris)
                            .frame(width: 38, alignment: .trailing)
                    }
                }

                Divider().opacity(0.5)

                settingsToggleRow(
                    title: "鼠标跟随玻璃高光（Cursor Glint）",
                    subtitle: "光标划过毛玻璃表面时实时产生 240pt 柔光折射光斑",
                    isOn: $store.settings.dockCursorGlint
                )

                Divider().opacity(0.5)

                settingsToggleRow(
                    title: "流式输出 2px 流动光束与呼吸脉冲光球",
                    subtitle: "AI 生成回复时顶部呈现连续扫光极光条，左侧星芒光球律动脉冲",
                    isOn: $store.settings.dockStreamBeamEnabled
                )
            }
        }
    }

    private var dockMotionAndGeometryCard: some View {
        settingsCard(
            title: "动效曲线、尺寸与屏幕位置",
            subtitle: "原生物理弹性变形与待机自动收缩配置，让浮窗常驻却不遮挡视野",
            icon: "move.3d",
            tint: DS.accent
        ) {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 8) {
                    ForEach(DockAnimationStyle.allCases) { style in
                        let selected = store.settings.dockAnimationStyle == style
                        Button {
                            withAnimation(style.morphSpring) {
                                store.settings.dockAnimationStyle = style
                            }
                        } label: {
                            VStack(alignment: .leading, spacing: 3) {
                                Text(style.label)
                                    .font(.system(size: 12, weight: .bold))
                                    .foregroundStyle(selected ? DS.aiIris : DS.inkPrimary)
                                Text(style.shortDesc)
                                    .font(.system(size: 10))
                                    .foregroundStyle(DS.inkTertiary)
                                    .lineLimit(2)
                                    .multilineTextAlignment(.leading)
                            }
                            .padding(9)
                            .frame(maxWidth: .infinity, minHeight: 54, alignment: .topLeading)
                            .background(RoundedRectangle(cornerRadius: 9).fill(selected ? DS.aiSoft : DS.surfaceMuted.opacity(0.65)))
                            .overlay(RoundedRectangle(cornerRadius: 9).strokeBorder(selected ? DS.aiIris.opacity(0.5) : DS.borderSubtle, lineWidth: selected ? 1.3 : 1))
                        }
                        .buttonStyle(TactileButtonStyle(scale: 0.98))
                    }
                }

                HStack {
                    Text("胶囊宽度预设")
                        .font(.system(size: 12.5, weight: .medium))
                        .foregroundStyle(DS.inkPrimary)
                    Spacer()
                    HStack(spacing: 5) {
                        ForEach(DockSizePreset.allCases) { preset in
                            let active = store.settings.dockSizePreset == preset
                            Button("\(preset.label) (\(Int(preset.restingWidth))pt)") {
                                withAnimation(DS.springSnappy) {
                                    store.settings.dockSizePreset = preset
                                }
                            }
                            .font(.system(size: 11.5, weight: active ? .semibold : .medium))
                            .foregroundStyle(active ? DS.accent : DS.inkSecondary)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 5)
                            .background(Capsule().fill(active ? DS.accentSoft : DS.surfaceMuted))
                            .buttonStyle(.plain)
                            .pointingHand()
                        }
                    }
                }

                HStack(spacing: 18) {
                    VStack(alignment: .leading, spacing: 4) {
                        HStack {
                            Text("胶囊圆角弧度").font(.system(size: 11.5)).foregroundStyle(DS.inkSecondary)
                            Spacer()
                            Text("\(Int(store.settings.dockCornerRadius)) pt")
                                .font(.system(size: 11.5, weight: .bold, design: .monospaced))
                        }
                        Slider(value: $store.settings.dockCornerRadius, in: 14...30)
                    }

                    VStack(alignment: .leading, spacing: 4) {
                        HStack {
                            Text("距屏幕底部高度").font(.system(size: 11.5)).foregroundStyle(DS.inkSecondary)
                            Spacer()
                            Text("\(Int(store.settings.dockBottomMargin)) pt")
                                .font(.system(size: 11.5, weight: .bold, design: .monospaced))
                        }
                        Slider(value: $store.settings.dockBottomMargin, in: 12...96)
                    }
                }

                Divider().opacity(0.5)

                settingsToggleRow(
                    title: "点击外部自动隐藏聊天区，点击输入框重新展开",
                    subtitle: "切去操作其他应用或看主界面时自动折叠成底部极简胶囊不遮挡视野，点回输入框无缝续聊",
                    isOn: $store.settings.dockAutoCollapseOnBlur
                )

                Divider().opacity(0.5)

                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("待机自动收缩成迷你灵动胶囊")
                                .font(.system(size: 12.5, weight: .medium))
                                .foregroundStyle(DS.inkPrimary)
                            Text(store.settings.dockIdleShrinkMode.shortDesc)
                                .font(.system(size: 11))
                                .foregroundStyle(DS.inkTertiary)
                        }
                        Spacer()
                        HStack(spacing: 4) {
                            ForEach(DockIdleShrinkMode.allCases) { mode in
                                let active = store.settings.dockIdleShrinkMode == mode
                                Button(mode.label) {
                                    withAnimation(DS.springSnappy) {
                                        store.settings.dockIdleShrinkMode = mode
                                    }
                                }
                                .font(.system(size: 11.5, weight: active ? .semibold : .medium))
                                .foregroundStyle(active ? DS.aiIris : DS.inkSecondary)
                                .padding(.horizontal, 10)
                                .padding(.vertical, 5)
                                .background(Capsule().fill(active ? DS.aiSoft : DS.surfaceMuted))
                                .buttonStyle(.plain)
                                .pointingHand()
                            }
                        }
                    }

                    if store.settings.dockIdleShrinkMode != .off {
                        HStack(spacing: 10) {
                            Text("无操作多久后自动收缩")
                                .font(.system(size: 11.5))
                                .foregroundStyle(DS.inkSecondary)
                            Slider(value: $store.settings.dockIdleDelaySeconds, in: 1.5...15.0)
                            Text(String(format: "%.1f 秒", store.settings.dockIdleDelaySeconds))
                                .font(.system(size: 11.5, weight: .bold, design: .monospaced))
                                .foregroundStyle(DS.aiIris)
                                .frame(width: 46, alignment: .trailing)
                        }
                    }
                }

                HStack(spacing: 8) {
                    Text("提示：按住浮窗左侧星芒光球或顶部抓手可任意拖动位置，双击光球可归位")
                        .font(.system(size: 11))
                        .foregroundStyle(DS.inkTertiary)
                    Spacer()
                    Button("归位底部居中") {
                        GlobalOverlayController.shared.resetDockPositionToCenter()
                    }
                    .buttonStyle(PillActionButtonStyle())
                    Button("恢复默认推荐特效") {
                        withAnimation(DS.springSnappy) {
                            store.settings.dockGlassMaterial = .liquidGlass
                            store.settings.dockGlassTintOpacity = 0.34
                            store.settings.dockSpecularBevel = true
                            store.settings.dockAuroraTheme = .applePrism
                            store.settings.dockGlowBehavior = .alwaysOn
                            store.settings.dockAmbientHalo = true
                            store.settings.dockHaloIntensity = 0.78
                            store.settings.dockCursorGlint = true
                            store.settings.dockStreamBeamEnabled = true
                            store.settings.dockAnimationStyle = .fluidBounce
                            store.settings.dockSizePreset = .standard
                            store.settings.dockCornerRadius = 28
                            store.settings.dockBottomMargin = 24
                        }
                    }
                    .buttonStyle(PillActionButtonStyle())
                }
            }
        }
    }

    // MARK: - 2. Shortcuts & Reminders (With Real Custom Hotkey Recorder!)

    private var shortcutsTab: some View {
        VStack(spacing: 16) {
            settingsCard(
                title: "全局自定义快捷键（跨应用生效）",
                subtitle: "点击右侧按键框直接录制组合键或 F1–F19 功能键，再按一次即可关闭浮窗",
                icon: "keyboard.fill",
                tint: DS.accent
            ) {
                VStack(spacing: 10) {
                    ShortcutRecorderRow(
                        title: "全局唤起 / 关闭 AI 副驾（底部居中浮窗）",
                        subtitle: "在任意应用中呼出底部居中 AI 浮窗，再按一次相同组合键或点 ✕ 关闭",
                        binding: $store.settings.aiGlobalShortcut,
                        onUpdated: { reregisterHotkeys() }
                    )

                    Divider().opacity(0.6)

                    ShortcutRecorderRow(
                        title: "全局快速记录本地想法",
                        subtitle: "在浏览器或聊天软件中零延迟记一句灵感，回车即落盘",
                        binding: $store.settings.quickCaptureGlobalShortcut,
                        onUpdated: { reregisterHotkeys() }
                    )

                    Divider().opacity(0.6)

                    optionalShortcutRow(
                        title: "全局框选截图与悬浮标注",
                        subtitle: "选中屏幕区域后弹出标注编辑器（画笔 / 框选 / 圆圈 / 箭头 / 马赛克），可自由复制或存文件",
                        binding: $store.settings.screenshotGlobalShortcut
                    )

                    Divider().opacity(0.6)

                    optionalShortcutRow(
                        title: "全局框选录制屏幕视频",
                        subtitle: "原生 ScreenCaptureKit 静音高清 .mp4 教程录屏，支持画笔、马克笔与橡皮擦实时批注",
                        binding: $store.settings.screenRecordGlobalShortcut
                    )

                    Divider().opacity(0.6)

                    optionalShortcutRow(
                        title: "全局剪贴板快收",
                        subtitle: "文字与链接入想法库，图片直接载入悬浮标注编辑器",
                        binding: $store.settings.clipboardGlobalShortcut
                    )

                    Divider().opacity(0.6)

                    HStack(spacing: 12) {
                        VStack(alignment: .leading, spacing: 2) {
                            HStack(spacing: 6) {
                                Text("全局划词呼出 AI 副驾")
                                    .font(.system(size: 12.5, weight: .semibold))
                                    .foregroundStyle(DS.inkPrimary)
                                Button("辅助功能授权") {
                                    GlobalSelectionCaptureService.openAccessibilitySettings()
                                }
                                .buttonStyle(.plain)
                                .font(.system(size: 10.5, weight: .semibold))
                                .foregroundStyle(DS.accent)
                                .pointingHand()
                                .help("前往 macOS 系统设置 → 隐私与安全性 → 辅助功能，授权后可在任意应用中直接划词提问")
                            }
                            Text("在浏览器、PDF 或聊天软件中选中文字后一键携带选区唤起 AI（翻译 / 提炼 / 存想法 / 拆任务）")
                                .font(.system(size: 11))
                                .foregroundStyle(DS.inkTertiary)
                        }
                        Spacer()
                        OptionalShortcutRecorderPill(binding: $store.settings.selectionAIGlobalShortcut) {
                            reregisterHotkeys()
                        }
                    }

                    Divider().opacity(0.5)

                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("快捷云备份快照")
                                .font(.system(size: 12.5, weight: .medium))
                                .foregroundStyle(DS.inkPrimary)
                            Text("随时一按立即增量落盘一份完整云端快照（支持附件去重，通常毫秒级完成）")
                                .font(.system(size: 11))
                                .foregroundStyle(DS.inkTertiary)
                        }
                        Spacer()
                        OptionalShortcutRecorderPill(binding: $store.settings.backupGlobalShortcut) {
                            reregisterHotkeys()
                        }
                    }

                    if let msg = shortcutStatusMsg {
                        HStack(spacing: 6) {
                            Image(systemName: msg.contains("冲突") ? "exclamationmark.triangle.fill" : "checkmark.circle.fill")
                                .foregroundStyle(msg.contains("冲突") ? DS.warmAmber : DS.sage)
                            Text(msg)
                                .font(.system(size: 11.5, weight: .medium))
                                .foregroundStyle(DS.inkSecondary)
                            Spacer()
                        }
                        .padding(9)
                        .background(RoundedRectangle(cornerRadius: 8).fill(DS.surfaceMuted))
                    }

                    HStack {
                        Text("提示：建议包含 ⌥ (Option) 或 ⌃ (Control) 以避免与浏览器 / IDE 常用键冲突")
                            .font(.system(size: 11))
                            .foregroundStyle(DS.inkTertiary)
                        Spacer()
                        Button("恢复默认无冲突快捷键") {
                            store.settings.aiGlobalShortcut = .defaultGlobalAI
                            store.settings.quickCaptureGlobalShortcut = .defaultQuickCapture
                            store.settings.screenshotGlobalShortcut = .defaultScreenshot
                            store.settings.screenRecordGlobalShortcut = .defaultScreenRecord
                            store.settings.clipboardGlobalShortcut = .defaultClipboard
                            store.settings.selectionAIGlobalShortcut = .defaultSelectionAI
                            store.settings.backupGlobalShortcut = .defaultBackupNow
                            reregisterHotkeys()
                        }
                        .buttonStyle(PillActionButtonStyle())
                    }
                    .padding(.top, 2)
                }
            }

            settingsCard(
                title: "桌面钉图与跨应用划词浮标",
                subtitle: "静置纯图零占空间，悬停浮出毛玻璃控制条；四边四角等比缩放，悬停或选中按 Esc / ⌫ 仅删单张",
                icon: "pin.fill",
                tint: DS.aiIris
            ) {
                VStack(spacing: 10) {
                    HStack(spacing: 12) {
                        VStack(alignment: .leading, spacing: 2) {
                            HStack(spacing: 6) {
                                Text("跨应用划词自动弹出悬浮图标（类似划词翻译）")
                                    .font(.system(size: 12.5, weight: .semibold))
                                    .foregroundStyle(DS.inkPrimary)
                                if accessibilityTrusted {
                                    HStack(spacing: 4) {
                                        Circle().fill(DS.sage).frame(width: 6, height: 6)
                                        Text("辅助功能已授权")
                                            .font(.system(size: 10, weight: .semibold))
                                            .foregroundStyle(DS.sage)
                                    }
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 2)
                                    .background(Capsule().fill(DS.sageSoft))
                                } else {
                                    Button("前往辅助功能授权") {
                                        GlobalSelectionCaptureService.openAccessibilitySettings()
                                    }
                                    .buttonStyle(.plain)
                                    .font(.system(size: 10.5, weight: .semibold))
                                    .foregroundStyle(DS.warmAmber)
                                    .padding(.horizontal, 7)
                                    .padding(.vertical, 2)
                                    .background(Capsule().fill(DS.warmAmberSoft))
                                    .pointingHand()
                                }
                            }
                            Text(accessibilityTrusted
                                ? "在浏览器、微信、文档库或任意软件中划选文字，光标旁自动弹出 ✨ 图标（悬停展开 问 AI / 译 / 提炼 / 灵感）"
                                : "拾光文档库内立即可用；跨应用划词需在系统「辅助功能」中授权「拾光 · Looma」（更新版本后请先关闭再重开一次开关）")
                                .font(.system(size: 11))
                                .foregroundStyle(accessibilityTrusted ? DS.inkTertiary : DS.warmAmber)
                        }
                        .onAppear { accessibilityTrusted = AXIsProcessTrusted() }
                        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
                            accessibilityTrusted = AXIsProcessTrusted()
                        }
                        Spacer()
                        Toggle("", isOn: $store.settings.selectionBubbleEnabled)
                            .labelsHidden()
                            .toggleStyle(.switch)
                            .onChange(of: store.settings.selectionBubbleEnabled) { _, enabled in
                                GlobalSelectionBubbleController.shared.setEnabled(enabled)
                                store.saveToDisk()
                            }
                    }

                    if store.settings.selectionBubbleEnabled {
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("与翻译工具（Bob / 沉浸式翻译 / PopClip）共存模式")
                                    .font(.system(size: 12, weight: .semibold))
                                    .foregroundStyle(DS.inkPrimary)
                                Text(store.settings.selectionBubbleCoexistenceMode.detail)
                                    .font(.system(size: 11))
                                    .foregroundStyle(DS.inkTertiary)
                            }
                            Spacer()
                            Picker("", selection: $store.settings.selectionBubbleCoexistenceMode) {
                                ForEach(SelectionBubbleCoexistenceMode.allCases) { mode in
                                    Text(mode.label).tag(mode)
                                }
                            }
                            .frame(width: 170)
                            .onChange(of: store.settings.selectionBubbleCoexistenceMode) { _, _ in
                                store.saveToDisk()
                            }
                        }
                        .padding(.leading, 10)
                    }

                    Divider().opacity(0.6)

                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("多张桌面钉图默认显示方式")
                                .font(.system(size: 12.5, weight: .semibold))
                                .foregroundStyle(DS.inkPrimary)
                            Text(store.settings.pinMultiCardMode.detail)
                                .font(.system(size: 11))
                                .foregroundStyle(DS.inkTertiary)
                        }
                        Spacer()
                        Picker("", selection: $store.settings.pinMultiCardMode) {
                            ForEach(PinMultiCardMode.allCases) { mode in
                                Text(mode.label).tag(mode)
                            }
                        }
                        .frame(width: 220)
                    }

                    Divider().opacity(0.6)

                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("双击桌面钉图行为")
                                .font(.system(size: 12.5, weight: .semibold))
                                .foregroundStyle(DS.inkPrimary)
                            Text("默认折叠为迷你胶囊防止误关；关闭请悬停点外置 ×，或悬停/选中后按 Esc / Delete 仅删当前一张")
                                .font(.system(size: 11))
                                .foregroundStyle(DS.inkTertiary)
                        }
                        Spacer()
                        Picker("", selection: $store.settings.pinDoubleClickAction) {
                            ForEach(PinDoubleClickAction.allCases) { mode in
                                Text(mode.label).tag(mode)
                            }
                        }
                        .frame(width: 220)
                    }

                    Divider().opacity(0.6)

                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("桌面钉图缩放手势")
                                .font(.system(size: 12.5, weight: .semibold))
                                .foregroundStyle(DS.inkPrimary)
                            Text("触摸板推荐开启防误触模式：双指捏合、⌘+滚动或拖拽四角边缘自由调整大小，普通双指滑动绝不误触")
                                .font(.system(size: 11))
                                .foregroundStyle(DS.inkTertiary)
                        }
                        Spacer()
                        Picker("", selection: $store.settings.pinScrollZoomMode) {
                            ForEach(PinScrollZoomMode.allCases) { mode in
                                Text(mode.label).tag(mode)
                            }
                        }
                        .frame(width: 220)
                    }
                }
            }

            settingsCard(
                title: "应用内快捷操作",
                subtitle: "固定交互手势，随时安全撤回或中止",
                icon: "command.square.fill",
                tint: DS.sage
            ) {
                VStack(spacing: 9) {
                    shortcutStaticRow(label: "全局快速跳转项目 / 扩展 / 文档", shortcut: "⌘ K")
                    Divider().opacity(0.6)
                    shortcutStaticRow(label: "AI 运行中按 Esc 收起至后台胶囊（不杀任务）", shortcut: "Esc")
                    Divider().opacity(0.6)
                    shortcutStaticRow(label: "安全中止 AI 任务（丢弃未提交事务）", shortcut: "⌘ .")
                    Divider().opacity(0.6)
                    shortcutStaticRow(label: "一键原子撤销上次写操作", shortcut: "⌘ ⇧ Z")
                }
            }

            settingsCard(
                title: "跟进提醒偏好",
                subtitle: "自然语言中的「上午」「下午」将按此时刻解析",
                icon: "bell.badge.fill",
                tint: DS.warmAmber
            ) {
                VStack(spacing: 8) {
                    settingsToggleRow(title: "开启 macOS 系统跟进通知", isOn: $store.settings.enableSystemNotifications)
                    Divider().opacity(0.6)
                    HStack {
                        Text("「上午」默认提醒时刻").font(.system(size: 12.5))
                        Spacer()
                        Picker("", selection: $store.settings.morningHour) {
                            ForEach(7...11, id: \.self) { h in Text(String(format: "%02d:00", h)).tag(h) }
                        }
                        .frame(width: 96)
                    }
                    HStack {
                        Text("「下午」默认提醒时刻").font(.system(size: 12.5))
                        Spacer()
                        Picker("", selection: $store.settings.afternoonHour) {
                            ForEach(13...18, id: \.self) { h in Text(String(format: "%02d:00", h)).tag(h) }
                        }
                        .frame(width: 96)
                    }
                }
            }
        }
    }

    private func optionalShortcutRow(title: String, subtitle: String, binding: Binding<ShortcutBinding?>) -> some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(DS.inkPrimary)
                Text(subtitle)
                    .font(.system(size: 11))
                    .foregroundStyle(DS.inkTertiary)
            }
            Spacer()
            OptionalShortcutRecorderPill(binding: binding) {
                reregisterHotkeys()
            }
        }
    }

    private func reregisterHotkeys() {
        let res = store.syncGlobalHotkeys()
        store.saveToDisk(immediate: true)
        if res.failedLabels.isEmpty {
            let shotStr = store.settings.screenshotGlobalShortcut?.displayString ?? "未设置"
            let recStr = store.settings.screenRecordGlobalShortcut?.displayString ?? "未设置"
            shortcutStatusMsg = "全局快捷键已生效：AI (\(store.settings.aiGlobalShortcut.displayString)) · 快记 (\(store.settings.quickCaptureGlobalShortcut.displayString)) · 截图 (\(shotStr)) · 录屏 (\(recStr))"
        } else {
            shortcutStatusMsg = "以下快捷键可能与系统或其他应用冲突：\(res.failedLabels.joined(separator: "、"))，建议换一组含 ⌥ / ⌃ 的组合键"
        }
    }

    // MARK: - 3. Kanban Board & Project Categories

    private var boardTab: some View {
        VStack(spacing: 16) {
            settingsCard(
                title: "进行中任务的状态样式",
                subtitle: "适用于所有项目。列内分组支持拖动任务，也可右键切换状态。",
                icon: "rectangle.3.group",
                tint: DS.accent
            ) {
                Picker("状态样式", selection: $store.settings.taskProgressStyle) {
                    ForEach(TaskProgressStyle.allCases, id: \.self) { style in
                        Text(style.title).tag(style)
                    }
                }
                .labelsHidden()
                .pickerStyle(.segmented)
            }

            settingsCard(
                title: "项目分类与侧边栏分组",
                subtitle: "项目较多时可在左侧边栏按分类折叠展示；移除分类不会删除项目，原项目会保留在「未分类」中",
                icon: "folder.badge.gearshape",
                tint: DS.accent
            ) {
                VStack(alignment: .leading, spacing: 11) {
                    settingsToggleRow(
                        title: "左侧边栏按分类折叠展示项目",
                        subtitle: "当存在已分类项目时自动分组展示，支持单类折叠、轻量筛选与右键快捷移动",
                        isOn: $store.settings.sidebarGroupProjectsByCategory
                    )

                    Divider().opacity(0.6)

                    // Add new category row
                    HStack(spacing: 8) {
                        TextField("新增分类名称（如：工作、独立开发、学习、生活）", text: $newProjectCategoryDraft)
                            .textFieldStyle(.plain)
                            .font(.system(size: 12.5))
                            .padding(.horizontal, 10)
                            .padding(.vertical, 7)
                            .background(RoundedRectangle(cornerRadius: 8).fill(DS.surfaceMuted))
                            .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(DS.borderSubtle, lineWidth: 1))
                            .onSubmit(commitNewCategory)

                        Button("添加分类", action: commitNewCategory)
                            .buttonStyle(PillActionButtonStyle(foreground: .white, background: DS.accent, border: .clear))
                            .disabled(newProjectCategoryDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    }

                    if store.availableProjectCategories.isEmpty {
                        Text("暂未创建任何分类，可在上方输入名称添加。")
                            .font(.system(size: 11.5))
                            .foregroundStyle(DS.inkTertiary)
                            .padding(.vertical, 4)
                    } else {
                        VStack(spacing: 6) {
                            ForEach(Array(store.availableProjectCategories.enumerated()), id: \.element) { index, category in
                                let count = store.activeProjects.filter { $0.category == category }.count
                                HStack(spacing: 8) {
                                    Image(systemName: "folder.fill")
                                        .font(.system(size: 11.5))
                                        .foregroundStyle(DS.accent.opacity(0.85))
                                        .frame(width: 16)

                                    if renamingCategoryOld == category {
                                        TextField("输入新名称", text: $renamingCategoryDraft)
                                            .textFieldStyle(.plain)
                                            .font(.system(size: 12.5, weight: .medium))
                                            .padding(.horizontal, 8)
                                            .padding(.vertical, 4.5)
                                            .background(RoundedRectangle(cornerRadius: 7).fill(DS.surface))
                                            .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(DS.accent.opacity(0.5), lineWidth: 1))
                                            .onSubmit {
                                                store.renameProjectCategory(from: category, to: renamingCategoryDraft)
                                                renamingCategoryOld = nil
                                                renamingCategoryDraft = ""
                                            }

                                        Button("保存") {
                                            store.renameProjectCategory(from: category, to: renamingCategoryDraft)
                                            renamingCategoryOld = nil
                                            renamingCategoryDraft = ""
                                        }
                                        .buttonStyle(PillActionButtonStyle(foreground: .white, background: DS.accent, border: .clear))

                                        Button("取消") {
                                            renamingCategoryOld = nil
                                            renamingCategoryDraft = ""
                                        }
                                        .buttonStyle(PillActionButtonStyle())
                                    } else {
                                        Text(category)
                                            .font(.system(size: 12.5, weight: .semibold))
                                            .foregroundStyle(DS.inkPrimary)

                                        Text("\(count) 个进行中项目")
                                            .font(.system(size: 11))
                                            .monospacedDigit()
                                            .foregroundStyle(DS.inkTertiary)

                                        Spacer()

                                        Button {
                                            moveProjectCategory(at: index, offset: -1)
                                        } label: {
                                            Image(systemName: "arrow.up").font(.system(size: 10, weight: .semibold))
                                        }
                                        .buttonStyle(PillActionButtonStyle())
                                        .disabled(index == 0)

                                        Button {
                                            moveProjectCategory(at: index, offset: 1)
                                        } label: {
                                            Image(systemName: "arrow.down").font(.system(size: 10, weight: .semibold))
                                        }
                                        .buttonStyle(PillActionButtonStyle())
                                        .disabled(index >= store.availableProjectCategories.count - 1)

                                        Button("重命名") {
                                            renamingCategoryOld = category
                                            renamingCategoryDraft = category
                                        }
                                        .buttonStyle(PillActionButtonStyle())

                                        Button {
                                            store.removeProjectCategory(category)
                                        } label: {
                                            Image(systemName: "trash")
                                                .font(.system(size: 10.5))
                                        }
                                        .buttonStyle(PillActionButtonStyle(foreground: DS.danger, background: DS.dangerSoft.opacity(0.65), border: .clear))
                                        .help("移除此分类（项目保留为未分类）")
                                    }
                                }
                                .padding(.horizontal, 10)
                                .padding(.vertical, 7)
                                .background(RoundedRectangle(cornerRadius: 9).fill(DS.surfaceMuted.opacity(0.75)))
                            }
                        }
                    }
                }
            }

            settingsCard(
                title: "自定义看板列",
                subtitle: "修改后所有项目看板立刻同步生效",
                icon: "rectangle.3.group.fill",
                tint: DS.aiIris
            ) {
                VStack(spacing: 9) {
                    ForEach(store.settings.kanbanColumns) { col in
                        HStack(spacing: 9) {
                            Image(systemName: col.kind.systemImage)
                                .foregroundStyle(DS.inkSecondary)
                                .frame(width: 18)
                            TextField("列名", text: Binding(
                                get: { store.settings.columnTitle(for: col.kind) },
                                set: { title in
                                    guard let index = store.settings.kanbanColumns.firstIndex(where: { $0.kind == col.kind }) else { return }
                                    store.settings.kanbanColumns[index].title = title
                                }
                            ))
                            .textFieldStyle(.plain)
                            .font(.system(size: 12.5, weight: .medium))
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                            .background(RoundedRectangle(cornerRadius: 8).fill(DS.surfaceMuted))

                            Button {
                                moveKanbanColumn(col.kind, by: -1)
                            } label: {
                                Image(systemName: "arrow.up").font(.system(size: 10.5, weight: .semibold))
                            }
                            .buttonStyle(PillActionButtonStyle())
                            .disabled(store.settings.kanbanColumns.first?.kind == col.kind)

                            Button {
                                moveKanbanColumn(col.kind, by: 1)
                            } label: {
                                Image(systemName: "arrow.down").font(.system(size: 10.5, weight: .semibold))
                            }
                            .buttonStyle(PillActionButtonStyle())
                            .disabled(store.settings.kanbanColumns.last?.kind == col.kind)

                            Button {
                                guard let destination = store.settings.kanbanColumns.first(where: { $0.kind != col.kind }) else { return }
                                if store.tasks.contains(where: { $0.column == col.kind }) {
                                    columnPendingRemoval = col.kind
                                } else {
                                    store.removeKanbanColumn(col.kind, movingTasksTo: destination.kind)
                                }
                            } label: {
                                Image(systemName: "trash").font(.system(size: 10.5))
                            }
                            .buttonStyle(PillActionButtonStyle(foreground: DS.danger, background: DS.dangerSoft.opacity(0.65), border: .clear))
                            .accessibilityLabel("删除「\(col.title)」列")
                            .disabled(store.settings.kanbanColumns.count <= 1)
                            .help(store.settings.kanbanColumns.count <= 1 ? "看板至少保留一列" : "从所有项目看板删除此列")
                        }
                    }

                    HStack {
                        if store.settings.kanbanColumns.count == 1 {
                            Text("看板至少保留一列")
                                .font(.system(size: 11.5))
                                .foregroundStyle(DS.inkSecondary)
                        }
                        Spacer()
                        Button("恢复默认列") {
                            withAnimation(DS.springSnappy) {
                                store.settings.kanbanColumns = TaskColumnKind.allCases.map {
                                    KanbanColumnConfig(kind: $0, title: $0.defaultTitle)
                                }
                            }
                        }
                        .buttonStyle(PillActionButtonStyle())
                    }
                    .padding(.top, 2)
                }
            }
        }
        .sheet(item: $columnPendingRemoval) { kind in
            let taskCount = store.tasks.lazy.filter { $0.column == kind }.count
            VStack(alignment: .leading, spacing: 12) {
                Text("删除「\(store.settings.columnTitle(for: kind))」列")
                    .font(.headline)
                Text("此列将从所有项目看板中删除。请选择这 \(taskCount) 张任务卡的新列，计数包含已归档项目和回收站中的任务。")
                    .fixedSize(horizontal: false, vertical: true)
                ForEach(store.settings.kanbanColumns.filter { $0.kind != kind }) { destination in
                    Button("移至「\(destination.title)」并删除列") {
                        store.removeKanbanColumn(kind, movingTasksTo: destination.kind)
                        columnPendingRemoval = nil
                    }
                }
                HStack {
                    Spacer()
                    Button("取消", role: .cancel) { columnPendingRemoval = nil }
                        .keyboardShortcut(.cancelAction)
                }
            }
            .padding(20)
            .frame(width: 360)
        }
    }

    private func moveKanbanColumn(_ kind: TaskColumnKind, by offset: Int) {
        guard let index = store.settings.kanbanColumns.firstIndex(where: { $0.kind == kind }),
              store.settings.kanbanColumns.indices.contains(index + offset) else { return }
        withAnimation(DS.springSnappy) {
            store.settings.kanbanColumns.swapAt(index, index + offset)
        }
    }

    private func commitNewCategory() {
        let name = newProjectCategoryDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return }
        store.addProjectCategory(name)
        newProjectCategoryDraft = ""
    }

    private func moveProjectCategory(at index: Int, offset: Int) {
        var list = store.availableProjectCategories
        let target = index + offset
        guard list.indices.contains(index), list.indices.contains(target) else { return }
        withAnimation(DS.springSnappy) {
            list.swapAt(index, target)
            store.settings.projectCategories = list
            store.saveToDisk()
        }
    }

    // MARK: - 4. Guided Cloud Backup Wizard

    private var backupTab: some View {
        VStack(alignment: .leading, spacing: 16) {
            backupOverview
            BackupEncryptionControls { refreshDiscoveredSnapshots() }
            backupHistory
        }
        .onAppear { refreshDiscoveredSnapshots() }
        .onDisappear { backupRefreshTask?.cancel() }
        .onChange(of: store.settings.localBackupFolderPath) { _, _ in refreshDiscoveredSnapshots() }
        .onChange(of: store.settings.lastBackupDate) { _, _ in refreshDiscoveredSnapshots() }
        .sheet(isPresented: $showBackupPreferences, onDismiss: discardBackupPreferences) { backupPreferences }
        .sheet(item: $inspectingSnapshot) { snap in
            BackupSnapshotInspectorSheet(snapshot: snap) { refreshDiscoveredSnapshots() }
                .environmentObject(store)
        }
    }

    private var backupScheduleSummaryText: String {
        guard store.settings.backupEnabled else { return "自动计划已关闭" }
        switch store.settings.backupFrequencyHours {
        case 0: return "仅手动 / 退出时"
        case 24: return "每天自动备份"
        default: return "每 \(store.settings.backupFrequencyHours) 小时自动"
        }
    }

    private var totalLocalSnapshotBytes: Int64 {
        discoveredSnapshots.reduce(Int64(0)) { $0 + Int64($1.byteCount) }
    }

    private var backupOverview: some View {
        let isConfigured = store.isBackupDestinationConfigured
        let isGuarding = isConfigured && store.settings.backupEnabled
        return VStack(alignment: .leading, spacing: 16) {
            HStack(alignment: .center, spacing: 14) {
                ZStack {
                    RoundedRectangle(cornerRadius: 13, style: .continuous)
                        .fill(
                            LinearGradient(
                                colors: [DS.sage.opacity(0.22), DS.accent.opacity(0.14)],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            )
                        )
                        .frame(width: 46, height: 46)
                        .overlay(
                            RoundedRectangle(cornerRadius: 13, style: .continuous)
                                .strokeBorder(DS.sage.opacity(0.26), lineWidth: 1)
                        )
                    Image(systemName: isConfigured ? "icloud.and.arrow.up.fill" : "externaldrive.badge.plus")
                        .font(.system(size: 19, weight: .semibold))
                        .foregroundStyle(DS.sage)
                }

                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 8) {
                        Text("云端备份与版本守护")
                            .font(.system(size: 16.5, weight: .bold))
                            .foregroundStyle(DS.inkPrimary)

                        HStack(spacing: 4.5) {
                            Circle()
                                .fill(isGuarding ? DS.sage : (isConfigured ? DS.warmAmber : DS.inkTertiary))
                                .frame(width: 6, height: 6)
                            Text(isGuarding ? "自动守护中" : (isConfigured ? "手动模式" : "待配置"))
                                .font(.system(size: 10.5, weight: .semibold))
                                .foregroundStyle(isGuarding ? DS.sage : (isConfigured ? DS.warmAmber : DS.inkSecondary))
                        }
                        .padding(.horizontal, 8)
                        .padding(.vertical, 2.5)
                        .background(
                            Capsule().fill(isGuarding ? DS.sageSoft : (isConfigured ? DS.warmAmberSoft : DS.surfaceMuted))
                        )
                    }

                    HStack(spacing: 6) {
                        Image(systemName: store.settings.backupProvider.icon)
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(DS.inkTertiary)
                        Text(backupDestinationLabel(store.settings))
                            .font(.system(size: 12))
                            .foregroundStyle(DS.inkSecondary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }
                }

                Spacer(minLength: 8)

                HStack(spacing: 8) {
                    Button { showBackupPreferences = true } label: {
                        Label("位置与计划", systemImage: "slider.horizontal.3")
                    }
                    .buttonStyle(PillActionButtonStyle(foreground: DS.inkPrimary, background: DS.surfaceMuted, border: DS.borderSubtle))

                    Button {
                        if isConfigured { store.createManualBackupSnapshot() }
                        else { showBackupPreferences = true }
                    } label: {
                        HStack(spacing: 6) {
                            if store.isBackupRunning {
                                ProgressView()
                                    .controlSize(.small)
                                    .scaleEffect(0.75)
                            } else {
                                Image(systemName: isConfigured ? "arrow.up.circle.fill" : "plus.circle.fill")
                                    .font(.system(size: 12, weight: .semibold))
                            }
                            Text(store.isBackupRunning ? "正在备份…" : (isConfigured ? "立即备份" : "配置备份"))
                                .font(.system(size: 12, weight: .semibold))
                        }
                        .foregroundStyle(.white)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 7)
                        .background(Capsule().fill(DS.sage))
                        .shadow(color: DS.sage.opacity(0.28), radius: 6, y: 2)
                    }
                    .buttonStyle(TactileButtonStyle())
                    .disabled(store.isBackupRunning)
                }
            }

            // Clean 3-column live vault status strip
            HStack(spacing: 0) {
                backupMetricTile(
                    icon: "clock.arrow.circlepath",
                    tint: DS.accent,
                    label: "本地版本快照",
                    value: isLoadingBackupOverview && discoveredSnapshots.isEmpty
                        ? "扫描中…"
                        : "\(discoveredSnapshots.count) 份",
                    detail: discoveredSnapshots.isEmpty
                        ? "支持导入或对比恢复"
                        : "共 \(ByteCountFormatter.string(fromByteCount: totalLocalSnapshotBytes, countStyle: .file))"
                )

                Divider().frame(height: 34).opacity(0.5)

                backupMetricTile(
                    icon: "calendar.badge.clock",
                    tint: DS.sage,
                    label: "最近备份时间",
                    value: store.settings.lastBackupDate.map { DateHelper.shortDate($0) } ?? "尚未备份",
                    detail: store.settings.hasPendingChanges ? "有新改动待备份" : "与本地数据一致"
                )

                Divider().frame(height: 34).opacity(0.5)

                backupMetricTile(
                    icon: "repeat.circle",
                    tint: DS.aiIris,
                    label: "自动同步策略",
                    value: backupScheduleSummaryText,
                    detail: store.settings.backupOnQuitEnabled ? "退出时有改动自动备份" : "退出时不自动备份"
                )
            }
            .padding(.vertical, 10)
            .background(
                RoundedRectangle(cornerRadius: 11, style: .continuous)
                    .fill(DS.surfaceMuted.opacity(0.55))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 11, style: .continuous)
                    .strokeBorder(DS.borderSubtle, lineWidth: 0.8)
                    .allowsHitTesting(false)
            )
        }
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background {
            ZStack(alignment: .topLeading) {
                RoundedRectangle(cornerRadius: DS.radiusLarge, style: .continuous)
                    .fill(DS.surfaceElevated)
                LinearGradient(
                    colors: [DS.sage.opacity(0.11), DS.accent.opacity(0.04), Color.clear],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
                .clipShape(RoundedRectangle(cornerRadius: DS.radiusLarge, style: .continuous))
            }
            .allowsHitTesting(false)
        }
        .overlay(
            RoundedRectangle(cornerRadius: DS.radiusLarge, style: .continuous)
                .strokeBorder(DS.borderSubtle, lineWidth: 1)
                .allowsHitTesting(false)
        )
        .shadow(color: Color.black.opacity(0.04), radius: 10, y: 3)
    }

    private func backupMetricTile(icon: String, tint: Color, label: String, value: String, detail: String) -> some View {
        HStack(spacing: 9) {
            ZStack {
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(tint.opacity(0.12))
                    .frame(width: 26, height: 26)
                Image(systemName: icon)
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(tint)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(label)
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundStyle(DS.inkTertiary)
                Text(value)
                    .font(.system(size: 12.5, weight: .bold))
                    .foregroundStyle(DS.inkPrimary)
                    .monospacedDigit()
                    .lineLimit(1)
                Text(detail)
                    .font(.system(size: 10.5))
                    .foregroundStyle(DS.inkSecondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 12)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func backupDestinationLabel(_ s: AppSettings) -> String {
        switch s.backupProvider {
        case .localFolder:
            return s.localBackupFolderPath.isEmpty ? "尚未选择备份文件夹" : "同步文件夹  /  " + URL(fileURLWithPath: s.localBackupFolderPath).lastPathComponent
        case .webDAV: return "WebDAV  /  " + (URL(string: s.backupEndpoint)?.host ?? "待配置")
        case .s3Compatible: return "S3  /  " + (s.backupBucket.isEmpty ? "待配置" : s.backupBucket)
        case .cloudflareR2: return "Cloudflare R2  /  " + (s.backupBucket.isEmpty ? "待配置" : s.backupBucket)
        }
    }

    private var backupPreferences: some View {
        VStack(spacing: 0) {
            BackupSheetHeading(title: "备份位置与计划", detail: backupDestinationLabel(backupDraft.settings), icon: "slider.horizontal.3")
            HStack {
                Picker("设置内容", selection: $editingBackupSchedule) {
                    Text("存储位置").tag(false)
                    Text("自动计划").tag(true)
                }
                .pickerStyle(.segmented).labelsHidden().frame(width: 212)
                Spacer()
            }.padding(.horizontal, 24).padding(.top, 20)
            ScrollView {
                VStack(alignment: .leading, spacing: 15) {
                    if editingBackupSchedule {
                        HStack {
                            Label("自动备份", systemImage: "clock.arrow.circlepath")
                            Spacer()
                            Toggle("启用备份计划", isOn: $backupDraft.settings.backupEnabled)
                                .labelsHidden().toggleStyle(.switch).tint(DS.sage)
                        }
                        Divider()
                        LabeledContent("备份频率") {
                            Picker("备份频率", selection: $backupDraft.settings.backupFrequencyHours) {
                                Text("每 6 小时").tag(6)
                                Text("每 12 小时").tag(12)
                                Text("每天一次").tag(24)
                                Text("仅手动 / 退出时").tag(0)
                            }.labelsHidden().fixedSize()
                        }
                        LabeledContent("本地保留历史") {
                            Picker("保留历史", selection: $backupDraft.settings.backupRetentionCount) {
                                ForEach(Array(Set([10, 20, 30, 50, 100, backupDraft.settings.backupRetentionCount])).filter { $0 > 0 }.sorted(), id: \.self) { count in
                                    Text("最近 \(count) 份").tag(count)
                                }
                                Text("永久保留").tag(0)
                            }.labelsHidden().fixedSize()
                        }
                        Toggle("退出时备份有改动的数据", isOn: $backupDraft.settings.backupOnQuitEnabled)
                        Divider()
                        LabeledContent("手动备份快捷键") {
                            OptionalShortcutRecorderPill(binding: $backupDraft.settings.backupGlobalShortcut) {}
                        }
                    } else {
                        LabeledContent {
                            Picker("备份位置", selection: $backupDraft.settings.backupProvider) {
                                ForEach(BackupProviderPreset.allCases) { Text($0.rawValue).tag($0) }
                            }.labelsHidden().fixedSize()
                            .onChange(of: backupDraft.settings.backupProvider) { _, _ in backupTestResult = nil }
                        } label: {
                            Label("存储服务", systemImage: backupDraft.settings.backupProvider.icon)
                        }
                        Divider()
                        switch backupDraft.settings.backupProvider {
                        case .localFolder: localFolderBackupFields
                        case .cloudflareR2: r2BackupFields
                        case .webDAV: webdavBackupFields
                        case .s3Compatible: s3BackupFields
                        }
                        if backupDraft.settings.backupProvider != .localFolder {
                            Text("每次上传完整快照。云端历史的保留期限由存储服务管理。")
                                .font(.caption).foregroundStyle(DS.inkSecondary)
                        }
                        HStack(spacing: 14) {
                            Button(isTestingBackup ? "正在检测…" : "测试连接") { runBackupTest() }
                                .disabled(isTestingBackup)
                            if backupDraft.settings.backupProvider == .localFolder && !backupDraft.settings.localBackupFolderPath.isEmpty {
                                Button("打开目录") { NSWorkspace.shared.open(URL(fileURLWithPath: backupDraft.settings.localBackupFolderPath)) }
                            }
                        }.buttonStyle(.borderless)
                        if let result = backupTestResult { diagnosticBanner(ok: result.ok, text: result.message) }
                        Divider()
                        backupGuideBox(for: backupDraft.settings.backupProvider)
                    }
                }
                .padding(18).frame(maxWidth: .infinity, alignment: .leading)
                .background(RoundedRectangle(cornerRadius: 12).fill(DS.surface))
                .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(DS.borderSubtle))
                .padding(.horizontal, 24).padding(.vertical, 14)
            }
            Divider()
            HStack {
                Spacer()
                Button("取消") { showBackupPreferences = false }
                    .keyboardShortcut(.cancelAction)
                Button("保存", action: saveBackupPreferences)
                    .keyboardShortcut(.defaultAction).buttonStyle(.borderedProminent).tint(DS.sage)
            }.padding(.horizontal, 24).padding(.vertical, 13).background(DS.surface)
        }
        .frame(width: 584, height: 480)
        .background(DS.canvas)
        .onAppear {
            backupDraft = BackupPreferencesDraft(settings: store.settings, secrets: store.secrets)
        }
    }

    private var backupHistory: some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 0) {
                // Header strip inside unified craft card
                HStack(spacing: 9) {
                    ZStack {
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .fill(DS.accentSoft)
                            .frame(width: 28, height: 28)
                        Image(systemName: "clock.arrow.circlepath")
                            .font(.system(size: 12.5, weight: .semibold))
                            .foregroundStyle(DS.accent)
                    }

                    VStack(alignment: .leading, spacing: 1.5) {
                        HStack(spacing: 6) {
                            Text("本地快照历史")
                                .font(.system(size: 14, weight: .bold))
                                .foregroundStyle(DS.inkPrimary)
                            Text("\(discoveredSnapshots.count) 份")
                                .font(.system(size: 10.5, weight: .semibold))
                                .monospacedDigit()
                                .foregroundStyle(DS.accent)
                                .padding(.horizontal, 7)
                                .padding(.vertical, 1.5)
                                .background(Capsule().fill(DS.accentSoft))
                            if isLoadingBackupOverview {
                                HStack(spacing: 4) {
                                    ProgressView()
                                        .controlSize(.small)
                                        .scaleEffect(0.65)
                                    Text("后台扫描中")
                                        .font(.system(size: 10.5))
                                        .foregroundStyle(DS.inkTertiary)
                                }
                            }
                        }
                        Text("任选一份快照均可先预览差异，再逐项或整库无损恢复")
                            .font(.system(size: 11))
                            .foregroundStyle(DS.inkTertiary)
                    }

                    Spacer(minLength: 6)

                    Button { pickExternalSnapshotToInspect() } label: {
                        Label("导入快照", systemImage: "square.and.arrow.down")
                    }
                    .buttonStyle(PillActionButtonStyle(foreground: DS.inkSecondary, background: DS.surfaceMuted, border: DS.borderSubtle))

                    Button { refreshDiscoveredSnapshots() } label: {
                        Image(systemName: "arrow.clockwise")
                            .font(.system(size: 11.5, weight: .semibold))
                            .foregroundStyle(DS.inkSecondary)
                            .frame(width: 28, height: 28)
                            .background(Circle().fill(DS.surfaceMuted))
                            .overlay(Circle().strokeBorder(DS.borderSubtle, lineWidth: 0.8))
                    }
                    .buttonStyle(TactileButtonStyle())
                    .disabled(isLoadingBackupOverview)
                    .accessibilityLabel("刷新快照列表")
                    .help("刷新快照列表")
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 14)

                Divider().opacity(0.55)

                if isLoadingBackupOverview && discoveredSnapshots.isEmpty {
                    HStack(spacing: 10) {
                        ProgressView().controlSize(.small)
                        Text("正在后台读取备份目录快照摘要…")
                            .font(.system(size: 12))
                            .foregroundStyle(DS.inkSecondary)
                    }
                    .padding(.horizontal, 18)
                    .padding(.vertical, 22)
                    .frame(maxWidth: .infinity, alignment: .leading)
                } else if discoveredSnapshots.isEmpty {
                    HStack(spacing: 11) {
                        ZStack {
                            RoundedRectangle(cornerRadius: 9, style: .continuous)
                                .fill(DS.surfaceMuted)
                                .frame(width: 34, height: 34)
                            Image(systemName: "tray")
                                .font(.system(size: 14))
                                .foregroundStyle(DS.inkTertiary)
                        }
                        VStack(alignment: .leading, spacing: 2) {
                            Text("尚无本地快照")
                                .font(.system(size: 12.5, weight: .semibold))
                                .foregroundStyle(DS.inkPrimary)
                            Text("点击上方「立即备份」生成首份快照，或点击右上角「导入快照」检查外部备份文件。")
                                .font(.system(size: 11))
                                .foregroundStyle(DS.inkTertiary)
                        }
                    }
                    .padding(18)
                    .frame(maxWidth: .infinity, alignment: .leading)
                } else {
                    ForEach(discoveredSnapshots.prefix(showAllBackupHistory ? discoveredSnapshots.count : 5)) { snap in
                        if snap.id != discoveredSnapshots.first?.id {
                            Divider().opacity(0.5).padding(.leading, 58)
                        }
                        backupHistoryRow(snap)
                    }
                    if discoveredSnapshots.count > 5 {
                        Divider().opacity(0.55)
                        Button {
                            withAnimation(DS.springSnappy) {
                                showAllBackupHistory.toggle()
                            }
                        } label: {
                            HStack(spacing: 5) {
                                Text(showAllBackupHistory ? "收起历史快照" : "展开全部 \(discoveredSnapshots.count) 份快照")
                                    .font(.system(size: 11.5, weight: .semibold))
                                Image(systemName: showAllBackupHistory ? "chevron.up" : "chevron.down")
                                    .font(.system(size: 10, weight: .semibold))
                            }
                            .foregroundStyle(DS.accent)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 10)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .pointingHand()
                    }
                }

                // Deduplicated attachment blob pool footer strip
                if let pool = blobPoolStats, pool.totalBlobCount > 0 || pool.unreadableEncryptedSnapshots > 0 {
                    Divider().opacity(0.55)
                    HStack(spacing: 8) {
                        Image(systemName: "paperclip.circle.fill")
                            .font(.system(size: 13))
                            .foregroundStyle(DS.accent)
                        Text("附件去重池：\(pool.totalBlobCount) 个文件 · \(ByteCountFormatter.string(fromByteCount: pool.totalBytes, countStyle: .file))")
                            .font(.system(size: 11.5, weight: .medium))
                            .foregroundStyle(DS.inkSecondary)
                        Spacer()
                        if pool.unreadableEncryptedSnapshots > 0 {
                            Text("有 \(pool.unreadableEncryptedSnapshots) 份加密快照未解锁，暂不清理旧附件")
                                .font(.system(size: 11))
                                .foregroundStyle(DS.warmAmber)
                        } else if pool.orphanBlobCount > 0 {
                            Button {
                                runAsyncBlobCleanup()
                            } label: {
                                HStack(spacing: 4) {
                                    if isCleaningBlobs {
                                        ProgressView().controlSize(.small).scaleEffect(0.65)
                                    }
                                    Text(isCleaningBlobs ? "清理中…" : "清理 \(pool.orphanBlobCount) 个未引用附件")
                                }
                            }
                            .buttonStyle(PillActionButtonStyle(foreground: DS.accent, background: DS.accentSoft, border: DS.accent.opacity(0.25)))
                            .disabled(isCleaningBlobs)
                        } else {
                            Text("无冗余附件")
                                .font(.system(size: 11))
                                .foregroundStyle(DS.sage)
                        }
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 10)
                    .background(DS.surfaceMuted.opacity(0.35))
                }
            }
            .craftCard(cornerRadius: DS.radiusLarge)

            if let gcFeedbackMessage {
                HStack(spacing: 6) {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.system(size: 11))
                        .foregroundStyle(DS.sage)
                    Text(gcFeedbackMessage)
                        .font(.system(size: 11.5))
                        .foregroundStyle(DS.inkSecondary)
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 7)
                .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(DS.sageSoft.opacity(0.6)))
            }

            let remoteRecords = store.settings.backupHistory.filter { $0.filePath == nil }
            if !remoteRecords.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 6) {
                        Image(systemName: "icloud.fill")
                            .font(.system(size: 12))
                            .foregroundStyle(DS.accent)
                        Text("远程上传记录")
                            .font(.system(size: 13, weight: .bold))
                            .foregroundStyle(DS.inkPrimary)
                    }
                    VStack(spacing: 0) {
                        ForEach(Array(remoteRecords.prefix(5).enumerated()), id: \.element.id) { idx, record in
                            if idx > 0 { Divider().opacity(0.45) }
                            HStack(spacing: 10) {
                                Text(record.providerName)
                                    .font(.system(size: 12, weight: .medium))
                                    .foregroundStyle(DS.inkPrimary)
                                Spacer()
                                Text(DateHelper.fullDateTime(record.timestamp))
                                    .font(.system(size: 11.5))
                                    .monospacedDigit()
                                    .foregroundStyle(DS.inkSecondary)
                                Text(ByteCountFormatter.string(fromByteCount: Int64(record.byteCount), countStyle: .file))
                                    .font(.system(size: 11, design: .monospaced))
                                    .foregroundStyle(DS.inkTertiary)
                            }
                            .padding(.horizontal, 14)
                            .padding(.vertical, 9)
                        }
                    }
                    .craftCard(cornerRadius: DS.radiusMedium)
                }
            }
        }
        .foregroundStyle(DS.inkPrimary)
    }

    private func backupHistoryRow(_ snap: BackupSnapshotItem) -> some View {
        HStack(spacing: 12) {
            ZStack {
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .fill(snap.isPreRestoreSafety ? DS.warmAmberSoft : DS.accentSoft)
                    .frame(width: 32, height: 32)
                Image(systemName: snap.isPreRestoreSafety ? "shield.lefthalf.filled" : "doc.zipper")
                    .font(.system(size: 13.5, weight: .semibold))
                    .foregroundStyle(snap.isPreRestoreSafety ? DS.warmAmber : DS.accent)
            }

            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(DateHelper.fullDateTime(snap.timestamp))
                        .font(.system(size: 12.5, weight: .semibold))
                        .monospacedDigit()
                        .foregroundStyle(DS.inkPrimary)
                    Text(ByteCountFormatter.string(fromByteCount: Int64(snap.byteCount), countStyle: .file))
                        .font(.system(size: 10.5, design: .monospaced))
                        .foregroundStyle(DS.inkTertiary)
                    if snap.isPreRestoreSafety {
                        Text("恢复前保护")
                            .font(.system(size: 9.5, weight: .semibold))
                            .foregroundStyle(DS.warmAmber)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 1.5)
                            .background(Capsule().fill(DS.warmAmberSoft))
                    }
                }
                Text(snap.summary ?? snap.fileName)
                    .font(.system(size: 11))
                    .foregroundStyle(DS.inkSecondary)
                    .lineLimit(1)
            }

            Spacer(minLength: 6)

            HStack(spacing: 4) {
                Image(systemName: snap.isEncrypted ? "lock.fill" : "lock.open")
                    .font(.system(size: 9.5, weight: .semibold))
                Text(snap.isEncrypted ? "已加密" : "明文")
                    .font(.system(size: 10.5, weight: .medium))
            }
            .foregroundStyle(snap.isEncrypted ? DS.sage : DS.inkTertiary)
            .padding(.horizontal, 7.5)
            .padding(.vertical, 3)
            .background(Capsule().fill(snap.isEncrypted ? DS.sageSoft : DS.surfaceMuted))

            Button {
                inspectingSnapshot = snap
            } label: {
                Text("对比与恢复")
            }
            .buttonStyle(PillActionButtonStyle(foreground: DS.accent, background: DS.accentSoft, border: DS.accent.opacity(0.22)))

            Button {
                NSWorkspace.shared.activateFileViewerSelecting([snap.fileURL])
            } label: {
                Image(systemName: "folder")
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(DS.inkSecondary)
                    .frame(width: 26, height: 26)
                    .background(Circle().fill(DS.surfaceMuted.opacity(0.75)))
            }
            .buttonStyle(TactileButtonStyle())
            .accessibilityLabel("在 Finder 中定位")
            .help("在 Finder 中定位：\(snap.fileName)")
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 11)
        .help("\(snap.fileName) · \(ByteCountFormatter.string(fromByteCount: Int64(snap.byteCount), countStyle: .file))")
    }

    private func refreshDiscoveredSnapshots() {
        backupRefreshTask?.cancel()
        let folderPath = store.settings.localBackupFolderPath
        let safetyDir = store.preRestoreSnapshotsDirectoryURL
        let passphrase = store.secrets.backupEncryptionPassphrase
        isLoadingBackupOverview = true
        backupRefreshTask = Task {
            let result = await Task.detached(priority: .userInitiated) {
                BackupService.scanLocalBackupOverview(
                    in: folderPath,
                    preRestoreDirectoryURL: safetyDir,
                    passphrase: passphrase
                )
            }.value
            guard !Task.isCancelled else { return }
            discoveredSnapshots = result.snapshots
            blobPoolStats = result.blobPool
            isLoadingBackupOverview = false
        }
    }

    private func runAsyncBlobCleanup() {
        guard !isCleaningBlobs else { return }
        let syncPath = store.settings.localBackupFolderPath.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !syncPath.isEmpty else { return }
        let root = URL(fileURLWithPath: syncPath, isDirectory: true)
        let safetyDir = store.preRestoreSnapshotsDirectoryURL
        let passphrase = store.secrets.backupEncryptionPassphrase
        isCleaningBlobs = true
        Task {
            let res: (removedCount: Int, freedBytes: Int64, skippedDueToLockedSnapshots: Bool) = await Task.detached(priority: .userInitiated) {
                (try? VersionedBackup.withLock(root: root) {
                    BackupService.collectOrphanedBlobs(
                        in: root,
                        preRestoreDirectoryURL: safetyDir,
                        passphrase: passphrase,
                        minOrphanAgeSeconds: 0
                    )
                }) ?? (removedCount: 0, freedBytes: 0, skippedDueToLockedSnapshots: false)
            }.value
            isCleaningBlobs = false
            gcFeedbackMessage = res.skippedDueToLockedSnapshots
                ? "部分快照未解锁，已跳过清理以保护加密附件"
                : "已清理 \(res.removedCount) 个未引用附件（释放 \(ByteCountFormatter.string(fromByteCount: res.freedBytes, countStyle: .file))）"
            refreshDiscoveredSnapshots()
        }
    }

    private func pickExternalSnapshotToInspect() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.prompt = "预览并恢复"
        panel.message = "选择一个拾光备份快照文件（.json 或 .looma.enc）"
        if panel.runModal() == .OK, let url = panel.url {
            let rv = try? url.resourceValues(forKeys: [.contentModificationDateKey, .fileSizeKey])
            let item = BackupSnapshotItem(
                id: url.standardizedFileURL.path,
                fileURL: url,
                fileName: url.lastPathComponent,
                timestamp: rv?.contentModificationDate ?? Date(),
                byteCount: rv?.fileSize ?? 0,
                isEncrypted: BackupService.isEncryptedSnapshot(at: url),
                isPreRestoreSafety: url.lastPathComponent.hasPrefix("looma-pre-restore-"),
                summary: nil,
                sourceLabel: "外部快照"
            )
            inspectingSnapshot = item
        }
    }

    private func backupGuideBox(for provider: BackupProviderPreset) -> some View {
        let steps: [String] = {
            switch provider {
            case .localFolder:
                return [
                    "1. 点击「选择文件夹」，选一个位于 iCloud 云盘、坚果云同步目录或移动硬盘里的文件夹。",
                    "2. 点击「测试连接」确认可写，返回云备份页面后点「立即备份」。",
                    "3. 系统自带的 iCloud / 网盘客户端会自动帮你同步到云端，无需填写任何密钥。"
                ]
            case .cloudflareR2:
                return [
                    "1. 登录 dash.cloudflare.com → 左侧进入「R2 对象存储」→ 创建一个 Bucket（如 looma-backups）。",
                    "2. 在 R2 概览页右侧复制 32 位 Account ID 填到下方，应用会自动为你拼好专用 Endpoint 地址。",
                    "3. 点击「管理 R2 API 令牌」→ 创建令牌（权限选对象读和写），复制 Access Key ID 与 Secret Access Key 填入即可。"
                ]
            case .webDAV:
                return [
                    "1. 以坚果云为例：网页登录坚果云 → 右上角「账户信息」→「安全选项」→「第三方应用管理」。",
                    "2. 点击「添加应用」（名称填 Looma），复制生成的「应用专用密码」（注意不是你的登录密码）。",
                    "3. 点击下方「一键填入坚果云模板」，填上你的邮箱和刚生成的应用密码，点「测试连接」验证。"
                ]
            case .s3Compatible:
                return [
                    "1. 在阿里云 OSS / 腾讯云 COS / MinIO 控制台新建私有存储桶（Bucket），记下区域 Region 与外网 Endpoint。",
                    "2. 为该存储桶创建独立子账号 AccessKey（仅授予该桶读写权限更安全）。",
                    "3. 依次填入下方参数后点击「测试连接」确认节点可达。"
                ]
            }
        }()

        return DisclosureGroup("连接配置说明", isExpanded: $showBackupGuide) {
            VStack(alignment: .leading, spacing: 6) {
                ForEach(steps, id: \.self) { step in Text(step) }
            }.font(.system(size: 12)).foregroundStyle(DS.inkSecondary)
                .frame(maxWidth: .infinity, alignment: .leading).padding(.top, 6)
        }
    }

    private var localFolderBackupFields: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("备份目标文件夹")
                .font(.system(size: 11.5, weight: .semibold))
                .foregroundStyle(DS.inkSecondary)

            HStack(spacing: 8) {
                Text(backupDraft.settings.localBackupFolderPath.isEmpty ? "尚未选择文件夹（推荐选 iCloud 云盘内的目录）" : backupDraft.settings.localBackupFolderPath)
                    .font(.system(size: 12, design: .monospaced))
                    .foregroundStyle(backupDraft.settings.localBackupFolderPath.isEmpty ? DS.inkTertiary : DS.inkPrimary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 8)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(RoundedRectangle(cornerRadius: 8).fill(DS.surfaceMuted))

                Button("选择文件夹…") {
                    chooseLocalBackupFolder()
                }
                .buttonStyle(.bordered)

                Button("定位 iCloud 云盘") {
                    let icloud = FileManager.default.homeDirectoryForCurrentUser
                        .appendingPathComponent("Library/Mobile Documents/com~apple~CloudDocs/LoomaBackups")
                    backupDraft.directoryToCreate = icloud
                    backupDraft.settings.localBackupFolderPath = icloud.path
                    backupTestResult = (true, "保存后使用 iCloud 云盘目录 LoomaBackups")
                }
                .buttonStyle(.bordered)
            }
        }
    }

    private var r2BackupFields: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                labeledTextField(label: "Cloudflare Account ID", placeholder: "例如 8a9f2c...（32 位字符）", text: $backupDraft.settings.r2AccountId)
                labeledTextField(label: "存储桶名称 (Bucket)", placeholder: "looma-backups", text: $backupDraft.settings.backupBucket)
            }
            HStack(spacing: 6) {
                Text("自动拼接的 Endpoint：")
                    .font(.system(size: 11))
                    .foregroundStyle(DS.inkTertiary)
                Text(backupDraft.settings.effectiveR2Endpoint)
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundStyle(DS.accent)
                    .lineLimit(1)
            }
            HStack(spacing: 10) {
                labeledTextField(label: "Access Key ID", placeholder: "R2 令牌 Access Key ID", text: $backupDraft.secrets.backupAccessKeyId)
                labeledSecureField(label: "Secret Access Key", placeholder: "R2 令牌 Secret Key", text: $backupDraft.secrets.backupSecretKey)
            }
            labeledTextField(label: "备份目录前缀（可选）", placeholder: "snapshots/", text: $backupDraft.settings.backupPathPrefix)
        }
    }

    private var webdavBackupFields: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("快捷预设：")
                    .font(.system(size: 11.5))
                    .foregroundStyle(DS.inkTertiary)
                Button("一键填入坚果云模板") {
                    backupDraft.settings.backupEndpoint = "https://dav.jianguoyun.com/dav/LoomaBackups/"
                    backupDraft.settings.backupPathPrefix = "snapshots/"
                }
                .buttonStyle(PillActionButtonStyle(foreground: DS.accent, background: DS.accentSoft, border: DS.accent.opacity(0.25)))
                Button("群晖 NAS / Alist 模板") {
                    backupDraft.settings.backupEndpoint = "https://nas.example.com:5006/LoomaBackups/"
                }
                .buttonStyle(PillActionButtonStyle())
                Spacer()
            }

            labeledTextField(label: "WebDAV 服务器地址", placeholder: "https://dav.jianguoyun.com/dav/LoomaBackups/", text: $backupDraft.settings.backupEndpoint)
            HStack(spacing: 10) {
                labeledTextField(label: "账号 / 登录邮箱", placeholder: "name@example.com", text: $backupDraft.settings.webdavUsername)
                labeledSecureField(label: "应用专用密码（非登录密码）", placeholder: "在网盘安全设置中生成", text: $backupDraft.secrets.webdavPassword)
            }
        }
    }

    private var s3BackupFields: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                labeledTextField(label: "Endpoint 地址", placeholder: "https://oss-cn-hangzhou.aliyuncs.com", text: $backupDraft.settings.backupEndpoint)
                labeledTextField(label: "Region 区域", placeholder: "cn-hangzhou / auto", text: $backupDraft.settings.s3Region)
            }
            HStack(spacing: 10) {
                labeledTextField(label: "Bucket 存储桶名", placeholder: "looma-backups", text: $backupDraft.settings.backupBucket)
                labeledTextField(label: "目录前缀", placeholder: "snapshots/", text: $backupDraft.settings.backupPathPrefix)
            }
            HStack(spacing: 10) {
                labeledTextField(label: "Access Key ID", placeholder: "AKIA...", text: $backupDraft.secrets.backupAccessKeyId)
                labeledSecureField(label: "Secret Access Key", placeholder: "输入 Secret Key", text: $backupDraft.secrets.backupSecretKey)
            }
            settingsToggleRow(
                title: "使用 Path-Style 路径寻址（MinIO / 自建 S3 建议开启）",
                isOn: $backupDraft.settings.s3UsePathStyle
            )
        }
    }

    private func chooseLocalBackupFolder() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        panel.prompt = "选为备份目录"
        if panel.runModal() == .OK, let url = panel.url {
            backupDraft.directoryToCreate = nil
            backupDraft.settings.localBackupFolderPath = url.path
            backupTestResult = (true, "已选择备份目录：\(url.lastPathComponent)")
        }
    }

    private func discardBackupPreferences() {
        backupTestTask?.cancel()
        backupTestTask = nil
        backupTestResult = nil
        isTestingBackup = false
        editingBackupSchedule = false
        showBackupGuide = false
        backupDraft = BackupPreferencesDraft()
    }

    private func saveBackupPreferences() {
        do {
            try store.commitBackupPreferences(backupDraft)
            showBackupPreferences = false
        } catch {
            editingBackupSchedule = false
            backupTestResult = (false, error.localizedDescription)
        }
    }

    private func runBackupTest() {
        if let directory = backupDraft.pendingDirectory, !FileManager.default.fileExists(atPath: directory.path) {
            backupTestResult = (false, "保存时将创建此目录，之后可测试连接。")
            return
        }
        isTestingBackup = true
        backupTestResult = nil
        let settings = backupDraft.settings
        let secrets = backupDraft.secrets
        backupTestTask = Task {
            let result = await store.testBackupConnection(settings: settings, secrets: secrets)
            guard !Task.isCancelled else { return }
            isTestingBackup = false
            if showBackupPreferences && backupDraft.settings == settings && backupDraft.secrets == secrets {
                backupTestResult = result
            }
        }
    }

    // MARK: - 5. Detailed Cloud AI & Third-Party API Settings

    private var aiTab: some View {
        VStack(spacing: 14) {
            aiProviderCard
            aiPermissionsCard
            aiAdvancedCard
        }
        .alert("确认开启「AI 完全控制权限」？", isPresented: $showFullAccessConfirmAlert) {
            Button("保持标准安全模式", role: .cancel) {}
            Button("确认开启全权模式", role: .destructive) {
                withAnimation(DS.springSnappy) {
                    store.settings.aiFullAccessEnabled = true
                    store.saveToDisk(immediate: true)
                }
                store.showToast(
                    message: "已开启 AI 完全控制权限",
                    detail: "AI 可在当前读取范围内操作数据和应用配置",
                    accent: .warning,
                    canUndo: false
                )
            }
        } message: {
            Text("开启后，AI 可直接编辑项目、任务、想法与文档，调整应用设置，并按你的指令执行备份与恢复。\n\n整库恢复会先保存安全快照。高风险确认方式可在设置中调整。")
        }
    }

    private var aiPermissionsCard: some View {
        let enabled = store.settings.aiFullAccessEnabled

        return settingsCard(
            title: "AI 操作权限控制",
            subtitle: "开启全权模式后，AI 可在授权范围内直接调用应用的数据与设置服务",
            icon: enabled ? "bolt.shield.fill" : "shield.lefthalf.filled",
            tint: enabled ? DS.warmAmber : DS.accent
        ) {
            VStack(alignment: .leading, spacing: 11) {
                HStack(alignment: .center, spacing: 12) {
                    ZStack {
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .fill(enabled ? DS.warmAmberSoft : DS.surfaceMuted)
                            .frame(width: 36, height: 36)
                        Image(systemName: enabled ? "bolt.shield.fill" : "shield.lefthalf.filled")
                            .font(.system(size: 16, weight: .semibold))
                            .foregroundStyle(enabled ? DS.warmAmber : DS.inkSecondary)
                    }

                    VStack(alignment: .leading, spacing: 2.5) {
                        HStack(spacing: 7) {
                            Text("开启 AI 完整程序控制权限（全权模式）")
                                .font(.system(size: 13, weight: .bold))
                                .foregroundStyle(DS.inkPrimary)
                            Text(enabled ? "已手动开启" : "默认关闭")
                                .font(.system(size: 10, weight: .bold))
                                .foregroundStyle(enabled ? DS.warmAmber : DS.inkSecondary)
                                .padding(.horizontal, 7)
                                .padding(.vertical, 2)
                                .background(Capsule().fill(enabled ? DS.warmAmberSoft : DS.surfaceMuted))
                        }
                        Text("AI 可修改想法、项目、看板和设置，按路径导入导出文档，并管理备份与恢复。资料库备份需要全库读取权限。")
                            .font(.system(size: 11.5))
                            .foregroundStyle(DS.inkSecondary)
                            .lineSpacing(2)
                    }

                    Spacer()

                    Button {
                        if enabled {
                            withAnimation(DS.springSnappy) {
                                store.settings.aiFullAccessEnabled = false
                                store.saveToDisk(immediate: true)
                            }
                        } else {
                            showFullAccessConfirmAlert = true
                        }
                    } label: {
                        ZStack(alignment: enabled ? .trailing : .leading) {
                            Capsule(style: .continuous)
                                .fill(enabled ? DS.warmAmber : DS.surfaceMuted)
                                .frame(width: 42, height: 23)
                                .overlay(
                                    Capsule(style: .continuous)
                                        .strokeBorder(enabled ? DS.warmAmber : DS.borderMedium, lineWidth: 1)
                                )
                            Circle()
                                .fill(.white)
                                .frame(width: 19, height: 19)
                                .shadow(color: Color.black.opacity(0.15), radius: 2, y: 1)
                                .padding(2)
                        }
                    }
                    .buttonStyle(.plain)
                    .pointingHand()
                }

                // Explicit Risk Reminder & Safety Guarantee Banner
                HStack(alignment: .top, spacing: 9) {
                    Image(systemName: enabled ? "exclamationmark.triangle.fill" : "info.circle.fill")
                        .font(.system(size: 13))
                        .foregroundStyle(enabled ? DS.warmAmber : DS.accent)
                        .padding(.top, 1)

                    VStack(alignment: .leading, spacing: 3) {
                        Text(enabled
                             ? "高权限提醒：AI 当前拥有完整程序控制权"
                             : "权限说明与安全保障（手动开启前保持保守模式）")
                            .font(.system(size: 11.5, weight: .bold))
                            .foregroundStyle(enabled ? DS.warmAmber : DS.inkPrimary)

                        Text(enabled
                             ? "你可以直接对 AI 说「新建项目并拆 5 张任务、写好文档关联过去」「把界面调成深色 + 暗夜毛玻璃 + 冰川极光」「把旧项目归档」等任意指令。每次执行都会在浮窗展示操作明细，并保留 ⌘⇧Z 一键原子回滚（同时还原数据与设置）；API 密钥仍隔离在本机凭据库中不对外暴露。"
                             : "关闭状态下 AI 仅能执行记想法、建任务、改约跟进等基础操作；手动打开并确认后，AI 将可直接代办项目管理、文档编排、外观特效、云备份及回收站等完整操作，并全程保留 ⌘⇧Z 一键原子撤销。")
                            .font(.system(size: 11))
                            .foregroundStyle(DS.inkSecondary)
                            .lineSpacing(2.5)
                    }
                    Spacer(minLength: 0)
                }
                .padding(10)
                .background(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(enabled ? DS.warmHandoffGradient : LinearGradient(colors: [DS.surfaceMuted.opacity(0.65), DS.surfaceMuted.opacity(0.65)], startPoint: .leading, endPoint: .trailing))
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .strokeBorder(enabled ? DS.warmAmberBorder : DS.borderSubtle, lineWidth: 1)
                )
            }
        }
    }

    private var aiProviderCard: some View {
        settingsCard(
            title: "服务商预设与模型连接",
            subtitle: "支持 DeepSeek、OpenAI、Claude、Gemini、通义千问、智谱、Kimi、OpenRouter 及自定义中转站",
            icon: "sparkles",
            tint: DS.aiIris
        ) {
            VStack(alignment: .leading, spacing: 12) {
                settingsToggleRow(
                    title: "启用 AI 副驾与全局底部居中浮窗（\(store.settings.aiGlobalShortcut.displayString)）",
                    isOn: $store.settings.aiEnabled
                )

                aiPresetGrid

                Divider().opacity(0.6)

                aiModelSelectorSection

                HStack(alignment: .bottom, spacing: 10) {
                    labeledSecureField(
                        label: store.settings.aiProvider.requiresAPIKey ? "API Key" : "API Key（本地 Ollama 可留空）",
                        placeholder: "sk-...",
                        text: $store.secrets.aiAPIKey
                    )

                    Button {
                        runAITest()
                    } label: {
                        HStack(spacing: 5) {
                            if isTestingAI {
                                ProgressView().controlSize(.small)
                            } else {
                                Image(systemName: "bolt.horizontal.circle.fill")
                            }
                            Text(isTestingAI ? "测速中…" : "测试连接")
                        }
                        .padding(.vertical, 3)
                    }
                    .buttonStyle(PillActionButtonStyle(foreground: .white, background: DS.aiIris, border: .clear))
                    .disabled(isTestingAI)
                }

                if let res = aiTestResult {
                    diagnosticBanner(ok: res.ok, text: res.message)
                }
            }
        }
    }

    private var aiPresetGrid: some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 5), spacing: 8) {
            ForEach(AIProviderPreset.allCases) { preset in
                let selected = store.settings.aiProvider == preset
                Button {
                    withAnimation(DS.springSnappy) {
                        store.applyAIProviderPreset(preset)
                        aiTestResult = nil
                    }
                } label: {
                    VStack(alignment: .leading, spacing: 3) {
                        HStack(spacing: 5) {
                            Circle()
                                .fill(selected ? DS.aiIris : DS.inkTertiary.opacity(0.4))
                                .frame(width: 6, height: 6)
                            Text(preset.rawValue)
                                .font(.system(size: 12, weight: .bold))
                                .foregroundStyle(DS.inkPrimary)
                                .lineLimit(1)
                        }
                        Text(preset.subtitle)
                            .font(.system(size: 10))
                            .foregroundStyle(DS.inkSecondary)
                            .lineLimit(2)
                            .multilineTextAlignment(.leading)
                    }
                    .padding(9)
                    .frame(maxWidth: .infinity, minHeight: 54, alignment: .topLeading)
                    .background(RoundedRectangle(cornerRadius: 10).fill(selected ? DS.aiSoft : DS.surfaceMuted.opacity(0.6)))
                    .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(selected ? DS.aiIris.opacity(0.55) : DS.borderSubtle, lineWidth: selected ? 1.4 : 1))
                }
                .buttonStyle(TactileButtonStyle(scale: 0.98))
            }
        }
    }

    private var aiModelSelectorSection: some View {
        let allModels = store.settings.selectableModels
        let fetchedCount = store.fetchedAIModels.count

        return VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Text("模型 ID（可直接输入，或点右侧「获取模型」后通过 ▾ 下拉选择）")
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(DS.inkSecondary)
                Spacer()
                if fetchedCount > 0 {
                    Text("已同步 \(fetchedCount) 个接口模型")
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(DS.sage)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 2)
                        .background(Capsule().fill(DS.sageSoft))
                }
            }

            // Preset Recommended Models Quick Chips (ONLY before real models are fetched, never for custom third-party)
            if fetchedCount == 0 && !store.settings.aiProvider.recommendedModels.isEmpty {
                HStack(spacing: 6) {
                    Text("官方参考：")
                        .font(.system(size: 10.5))
                        .foregroundStyle(DS.inkTertiary)
                    ForEach(store.settings.aiProvider.recommendedModels, id: \.self) { m in
                        let active = store.settings.aiModelName == m
                        Button {
                            store.settings.aiModelName = m
                        } label: {
                            Text(m)
                                .font(.system(size: 11, weight: active ? .semibold : .medium, design: .monospaced))
                                .foregroundStyle(active ? DS.aiIris : DS.inkSecondary)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 3.5)
                                .background(Capsule().fill(active ? DS.aiSoft : DS.surfaceMuted))
                                .overlay(Capsule().strokeBorder(active ? DS.aiIris.opacity(0.4) : DS.borderSubtle, lineWidth: 1))
                        }
                        .buttonStyle(.plain)
                        .pointingHand()
                    }
                }
            }

            // Unified Model ID Input + Integrated Dropdown Chevron (▾) + Trailing 「获取模型」 Button
            HStack(spacing: 8) {
                HStack(spacing: 0) {
                    TextField("输入或点击右侧 ▾ 选择模型 ID，如 deepseek-chat", text: $store.settings.aiModelName)
                        .textFieldStyle(.plain)
                        .font(.system(size: 12.5, design: .monospaced))
                        .padding(.leading, 10)
                        .padding(.trailing, 6)
                        .padding(.vertical, 7.5)

                    Rectangle()
                        .fill(DS.borderSubtle)
                        .frame(width: 1, height: 18)

                    Button {
                        showModelDropdown.toggle()
                    } label: {
                        HStack(spacing: 4) {
                            if fetchedCount > 0 {
                                Text("\(allModels.count)")
                                    .font(.system(size: 10, weight: .semibold, design: .monospaced))
                                    .foregroundStyle(DS.aiIris)
                            }
                            Image(systemName: "chevron.down")
                                .font(.system(size: 10, weight: .bold))
                                .foregroundStyle(showModelDropdown ? DS.aiIris : DS.inkSecondary)
                                .rotationEffect(.degrees(showModelDropdown ? 180 : 0))
                        }
                        .padding(.horizontal, 10)
                        .frame(height: 32)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .pointingHand()
                    .help("展开可选模型下拉列表（共 \(allModels.count) 个）")
                    .popover(isPresented: $showModelDropdown, arrowEdge: .bottom) {
                        modelDropdownPopover(models: allModels)
                    }
                }
                .background(RoundedRectangle(cornerRadius: 8).fill(DS.surfaceMuted))
                .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(showModelDropdown ? DS.aiIris.opacity(0.5) : DS.borderSubtle, lineWidth: 1))

                // 「获取模型」 button directly after the model input box
                Button {
                    runFetchModels()
                } label: {
                    HStack(spacing: 5) {
                        if isFetchingModels {
                            ProgressView().controlSize(.small)
                        } else {
                            Image(systemName: "arrow.triangle.2.circlepath")
                                .font(.system(size: 11, weight: .semibold))
                        }
                        Text(isFetchingModels ? "获取中…" : "获取模型")
                            .font(.system(size: 12, weight: .semibold))
                    }
                    .foregroundStyle(DS.aiIris)
                    .padding(.horizontal, 12)
                    .frame(height: 34)
                    .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(DS.aiSoft))
                    .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(DS.aiIris.opacity(0.32), lineWidth: 1))
                }
                .buttonStyle(TactileButtonStyle(scale: 0.97))
                .disabled(isFetchingModels)
                .help("从当前接口的 /models 端点拉取可用模型列表")
            }

            if let msg = modelFetchMessage {
                diagnosticBanner(ok: msg.ok, text: msg.message)
            }

            // Default 4-Level Thinking Effort Selector (synced with bottom floating AI dock)
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text("默认思考强度（与底部浮窗 ⌘M 实时同步）")
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(DS.inkSecondary)
                    Spacer()
                    Text(AppSettings.modelSupportsThinking(store.settings.aiModelName)
                         ? "当前模型支持原生推理强度"
                         : "切换到推理模型时自动生效")
                        .font(.system(size: 10.5))
                        .foregroundStyle(DS.inkTertiary)
                }

                HStack(spacing: 8) {
                    ForEach(ThinkingEffort.allCases) { effort in
                        let selected = store.settings.aiThinkingEffort == effort
                        Button {
                            withAnimation(DS.springSnappy) {
                                store.settings.aiThinkingEffort = effort
                            }
                        } label: {
                            HStack(spacing: 7) {
                                EffortSignalBars(
                                    effort: effort,
                                    activeColor: selected ? DS.aiIris : DS.inkSecondary
                                )
                                VStack(alignment: .leading, spacing: 1) {
                                    Text(effort.label)
                                        .font(.system(size: 12, weight: .bold))
                                        .foregroundStyle(selected ? DS.aiIris : DS.inkPrimary)
                                    Text(effort.shortDesc)
                                        .font(.system(size: 10))
                                        .foregroundStyle(DS.inkTertiary)
                                }
                                Spacer(minLength: 0)
                            }
                            .padding(.horizontal, 10)
                            .padding(.vertical, 7.5)
                            .frame(maxWidth: .infinity)
                            .background(RoundedRectangle(cornerRadius: 9).fill(selected ? DS.aiSoft : DS.surfaceMuted.opacity(0.65)))
                            .overlay(RoundedRectangle(cornerRadius: 9).strokeBorder(selected ? DS.aiIris.opacity(0.5) : DS.borderSubtle, lineWidth: selected ? 1.3 : 1))
                        }
                        .buttonStyle(TactileButtonStyle(scale: 0.98))
                    }
                }
            }
            // Default Screenshot / Image Vision vs Offline OCR Strategy
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text("截图与图片默认识别策略（问 AI / 贴图 / 拖图）")
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(DS.inkSecondary)
                    Spacer()
                    Text("单张图片仍可在输入框芯片上随时点击切换")
                        .font(.system(size: 10.5))
                        .foregroundStyle(DS.inkTertiary)
                }

                HStack(spacing: 8) {
                    ForEach(AIImageDefaultStrategy.allCases) { strat in
                        let selected = store.settings.aiImageDefaultStrategy == strat
                        Button {
                            withAnimation(DS.springSnappy) {
                                store.settings.aiImageDefaultStrategy = strat
                                store.saveToDisk()
                            }
                        } label: {
                            VStack(alignment: .leading, spacing: 2) {
                                HStack(spacing: 5) {
                                    Image(systemName: strat == .alwaysOfflineOCR ? "text.viewfinder" : (strat == .preferVision ? "eye.fill" : "sparkles"))
                                        .font(.system(size: 10.5, weight: .semibold))
                                        .foregroundStyle(selected ? DS.aiIris : DS.inkSecondary)
                                    Text(strat.label)
                                        .font(.system(size: 12, weight: .bold))
                                        .foregroundStyle(selected ? DS.aiIris : DS.inkPrimary)
                                }
                                Text(strat.shortDesc)
                                    .font(.system(size: 10))
                                    .foregroundStyle(DS.inkTertiary)
                                    .lineLimit(1)
                            }
                            .padding(.horizontal, 10)
                            .padding(.vertical, 7.5)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(RoundedRectangle(cornerRadius: 9).fill(selected ? DS.aiSoft : DS.surfaceMuted.opacity(0.65)))
                            .overlay(RoundedRectangle(cornerRadius: 9).strokeBorder(selected ? DS.aiIris.opacity(0.5) : DS.borderSubtle, lineWidth: selected ? 1.3 : 1))
                        }
                        .buttonStyle(TactileButtonStyle(scale: 0.98))
                    }
                }
            }
            .padding(.top, 4)

            // Default Web Search (Native Provider Search + Zero-Key Fallback)
            let activeSearchMode = AIWebSearchService.resolveMode(for: store.settings)
            HStack(alignment: .center, spacing: 12) {
                ZStack {
                    RoundedRectangle(cornerRadius: 8.5, style: .continuous)
                        .fill(store.settings.aiWebSearchEnabled ? DS.aiSoft : DS.surfaceMuted)
                        .frame(width: 30, height: 30)
                    Image(systemName: "globe")
                        .font(.system(size: 13.5, weight: .semibold))
                        .foregroundStyle(store.settings.aiWebSearchEnabled ? DS.aiIris : DS.inkTertiary)
                }

                VStack(alignment: .leading, spacing: 2.5) {
                    HStack(spacing: 6) {
                        Text("自动启用联网搜索")
                            .font(.system(size: 12.5, weight: .bold))
                            .foregroundStyle(DS.inkPrimary)
                        if store.settings.aiWebSearchEnabled {
                            Text(activeSearchMode.shortLabel)
                                .font(.system(size: 10, weight: .semibold))
                                .foregroundStyle(DS.aiIris)
                                .padding(.horizontal, 6.5)
                                .padding(.vertical, 1.5)
                                .background(Capsule().fill(DS.aiSoft))
                        }
                    }
                    Text("优先透传模型接口原生联网参数，不支持原生参数的接口自动启用免密网页检索；关闭后绝不发起网页请求。")
                        .font(.system(size: 11))
                        .foregroundStyle(DS.inkSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }

                Spacer(minLength: 8)

                Toggle("自动启用联网搜索", isOn: Binding(
                    get: { store.settings.aiWebSearchEnabled },
                    set: { enabled in
                        store.settings.aiWebSearchEnabled = enabled
                        store.saveToDisk()
                    }
                ))
                .labelsHidden()
                .toggleStyle(.switch)
                .tint(DS.aiIris)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
            .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(DS.surfaceMuted.opacity(0.55)))
            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(DS.borderSubtle, lineWidth: 0.9).allowsHitTesting(false))
            .padding(.top, 4)
        }
    }

    private func modelDropdownPopover(models: [String]) -> some View {
        let filtered = models.filter { m in
            if onlyThinkingDropdownModels && !AppSettings.modelSupportsThinking(m) { return false }
            let q = modelSearchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
            return q.isEmpty || m.localizedCaseInsensitiveContains(q)
        }

        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 7) {
                HStack(spacing: 5) {
                    Image(systemName: "magnifyingglass")
                        .font(.system(size: 11))
                        .foregroundStyle(DS.inkTertiary)
                    TextField("搜索 \(models.count) 个可选模型…", text: $modelSearchQuery)
                        .textFieldStyle(.plain)
                        .font(.system(size: 12))
                    if !modelSearchQuery.isEmpty {
                        Button { modelSearchQuery = "" } label: {
                            Image(systemName: "xmark.circle.fill")
                                .font(.system(size: 11))
                                .foregroundStyle(DS.inkTertiary)
                        }
                        .buttonStyle(.plain)
                        .pointingHand()
                    }
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 6)
                .background(RoundedRectangle(cornerRadius: 7).fill(DS.surfaceMuted))

                Button {
                    onlyThinkingDropdownModels.toggle()
                } label: {
                    Text("仅思考")
                        .font(.system(size: 11, weight: onlyThinkingDropdownModels ? .semibold : .medium))
                        .foregroundStyle(onlyThinkingDropdownModels ? DS.aiIris : DS.inkSecondary)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 5)
                        .background(Capsule().fill(onlyThinkingDropdownModels ? DS.aiSoft : DS.surfaceMuted))
                }
                .buttonStyle(.plain)
                .pointingHand()
            }

            Divider().opacity(0.5)

            ScrollView {
                if filtered.isEmpty {
                    VStack(spacing: 6) {
                        Image(systemName: "tray")
                            .font(.system(size: 18))
                            .foregroundStyle(DS.inkTertiary.opacity(0.6))
                        Text(models.isEmpty ? "尚未拉取到模型列表" : "没有匹配的模型")
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(DS.inkSecondary)
                        if models.isEmpty {
                            Text("请点击输入框右侧的「获取模型」从当前接口实时拉取")
                                .font(.system(size: 11))
                                .foregroundStyle(DS.inkTertiary)
                                .multilineTextAlignment(.center)
                        }
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 48)
                } else {
                    LazyVStack(alignment: .leading, spacing: 3) {
                        ForEach(filtered, id: \.self) { modelId in
                            let isSelected = store.settings.aiModelName == modelId
                            let supports = AppSettings.modelSupportsThinking(modelId)
                            Button {
                                store.settings.aiModelName = modelId
                                showModelDropdown = false
                            } label: {
                                HStack(spacing: 8) {
                                    Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                                        .font(.system(size: 12))
                                        .foregroundStyle(isSelected ? DS.aiIris : DS.inkTertiary.opacity(0.6))
                                    Text(modelId)
                                        .font(.system(size: 12, weight: isSelected ? .semibold : .regular, design: .monospaced))
                                        .foregroundStyle(isSelected ? DS.aiIris : DS.inkPrimary)
                                        .lineLimit(1)
                                    Spacer()
                                    if supports {
                                        Text("支持思考")
                                            .font(.system(size: 9.5, weight: .semibold))
                                            .foregroundStyle(DS.aiIris)
                                            .padding(.horizontal, 6)
                                            .padding(.vertical, 2)
                                            .background(Capsule().fill(DS.aiSoft))
                                    }
                                }
                                .padding(.horizontal, 8)
                                .padding(.vertical, 6)
                                .background(RoundedRectangle(cornerRadius: 7).fill(isSelected ? DS.aiSoft : Color.clear))
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .pointingHand()
                        }
                    }
                }
            }
            .frame(height: 220)
        }
        .padding(12)
        .frame(width: 368)
    }

    private func runFetchModels() {
        isFetchingModels = true
        modelFetchMessage = nil
        Task {
            let result = await store.fetchAvailableModels()
            await MainActor.run {
                isFetchingModels = false
                modelFetchMessage = (result.ok, result.ok ? "\(result.message)，点击输入框右侧 ▾ 下拉选择" : result.message)
                if result.ok && !store.fetchedAIModels.isEmpty {
                    showModelDropdown = true
                }
            }
        }
    }

    private var aiAdvancedCard: some View {
        settingsCard(
            title: "高级配置 · 第三方网关与推理参数",
            subtitle: "兼容 OneAPI、NewAPI 与企业代理网关，支持自定义请求头与流式防护",
            icon: "slider.horizontal.below.rectangle",
            tint: DS.aiIris
        ) {
            VStack(alignment: .leading, spacing: 12) {
                Button {
                    withAnimation(DS.springSnappy) { showAIAdvanced.toggle() }
                } label: {
                    HStack {
                        Label(showAIAdvanced ? "收起高级参数" : "展开第三方接口与高级参数", systemImage: "wrench.and.screwdriver.fill")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(DS.aiIris)
                        Spacer()
                        Image(systemName: showAIAdvanced ? "chevron.up" : "chevron.down")
                            .font(.system(size: 10, weight: .bold))
                            .foregroundStyle(DS.inkTertiary)
                    }
                }
                .buttonStyle(.plain)
                .pointingHand()

                if showAIAdvanced {
                    aiEndpointConfigSection
                    aiCustomHeadersSection
                    Divider().opacity(0.6)
                    aiInferenceParamsSection
                    Divider().opacity(0.6)
                    aiGuardrailsSection
                }
            }
        }
    }

    private var aiEndpointConfigSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("接口协议格式")
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(DS.inkSecondary)
                    Picker("", selection: $store.settings.aiProtocol) {
                        ForEach(AIProtocolKind.allCases) { p in
                            Text(p.rawValue).tag(p)
                        }
                    }
                    .labelsHidden()
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                VStack(alignment: .leading, spacing: 4) {
                    Text("默认读取范围")
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(DS.inkSecondary)
                    Picker("", selection: $store.settings.aiReadScope) {
                        ForEach(AIReadScope.allCases) { s in
                            Text(s.rawValue).tag(s)
                        }
                    }
                    .labelsHidden()
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }

            labeledTextField(
                label: "自定义 API Base URL（第三方代理地址）",
                placeholder: "https://api.deepseek.com/v1",
                text: $store.settings.aiCustomBaseURL
            )

            HStack(spacing: 6) {
                Text("最终请求预览：")
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(DS.inkTertiary)
                Text("POST \(store.settings.effectiveAIEndpointPreview)")
                    .font(.system(size: 10.5, design: .monospaced))
                    .foregroundStyle(DS.aiIris)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            .padding(.horizontal, 9)
            .padding(.vertical, 5)
            .background(RoundedRectangle(cornerRadius: 7).fill(DS.aiSoft.opacity(0.55)))
        }
    }

    private var aiCustomHeadersSection: some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack {
                Text("自定义 HTTP 请求头（Headers，可选）")
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(DS.inkSecondary)
                Spacer()
                Button {
                    withAnimation(DS.springSnappy) {
                        store.settings.aiCustomHeaders.append(CustomHTTPHeader(key: "", value: ""))
                    }
                } label: {
                    Label("添加 Header", systemImage: "plus")
                }
                .buttonStyle(PillActionButtonStyle(foreground: DS.aiIris, background: DS.aiSoft, border: DS.aiIris.opacity(0.25)))
            }

            if store.settings.aiCustomHeaders.isEmpty {
                Text("例如 OpenRouter 的 HTTP-Referer / X-Title，或第三方网关所需的自定义鉴权头。")
                    .font(.system(size: 11))
                    .foregroundStyle(DS.inkTertiary)
            } else {
                ForEach($store.settings.aiCustomHeaders) { $header in
                    HStack(spacing: 6) {
                        TextField("Header Name (如 X-Title)", text: $header.key)
                            .textFieldStyle(.plain)
                            .font(.system(size: 12, design: .monospaced))
                            .padding(7)
                            .background(RoundedRectangle(cornerRadius: 7).fill(DS.surfaceMuted))
                        TextField("Value", text: $header.value)
                            .textFieldStyle(.plain)
                            .font(.system(size: 12, design: .monospaced))
                            .padding(7)
                            .background(RoundedRectangle(cornerRadius: 7).fill(DS.surfaceMuted))
                        Button {
                            let targetId = header.id
                            withAnimation(DS.springSnappy) {
                                store.settings.aiCustomHeaders.removeAll { $0.id == targetId }
                            }
                        } label: {
                            Image(systemName: "trash").font(.system(size: 11)).foregroundStyle(DS.danger)
                        }
                        .buttonStyle(.plain)
                        .pointingHand()
                    }
                }
            }
        }
    }

    private var aiInferenceParamsSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 16) {
                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Text("Temperature（创造性）").font(.system(size: 11.5)).foregroundStyle(DS.inkSecondary)
                        Spacer()
                        Text(String(format: "%.2f", store.settings.aiTemperature))
                            .font(.system(size: 11.5, weight: .bold, design: .monospaced))
                            .foregroundStyle(DS.inkPrimary)
                    }
                    Slider(value: $store.settings.aiTemperature, in: 0.0...1.5, step: 0.05)
                }

                VStack(alignment: .leading, spacing: 4) {
                    Text("单次最大输出 Tokens").font(.system(size: 11.5)).foregroundStyle(DS.inkSecondary)
                    Stepper("\(store.settings.aiMaxTokens)", value: $store.settings.aiMaxTokens, in: 512...32768, step: 512)
                        .font(.system(size: 12, design: .monospaced))
                }

                VStack(alignment: .leading, spacing: 4) {
                    Text("请求超时").font(.system(size: 11.5)).foregroundStyle(DS.inkSecondary)
                    Stepper("\(store.settings.aiTimeoutSeconds) 秒", value: $store.settings.aiTimeoutSeconds, in: 10...180, step: 5)
                        .font(.system(size: 12, design: .monospaced))
                }
            }

            labeledTextField(
                label: "附加系统提示词偏好（可选）",
                placeholder: "例如：回复请尽量简洁直接，优先给我分步骤的下一步动作…",
                text: $store.settings.aiSystemPromptExtra
            )
        }
    }

    private var aiGuardrailsSection: some View {
        VStack(spacing: 0) {
            settingsToggleRow(title: "启用流式输出（Streaming）", isOn: $store.settings.aiStreamEnabled)
            Divider().opacity(0.5)
            settingsToggleRow(
                title: "高风险写操作前强制展示预览确认卡",
                subtitle: "删除项目/文档、跨项目批量改动前先审批，AI 永远不具备物理删除权限",
                isOn: Binding(
                    get: { !store.settings.skipHighRiskConfirmation },
                    set: { store.settings.skipHighRiskConfirmation = !$0 }
                )
            )
            Divider().opacity(0.5)
            settingsToggleRow(
                title: "达到阈值时自动压缩早期上下文（上限 \(ContextBudgetParser.formatCompact(store.settings.contextBudgetTokens)) · 阈值 \(store.settings.autoCompactThresholdPercent)%）",
                subtitle: "使用当前云端模型提炼结构化 5 段记忆并保留最近原文；支持在聊天框随时输入 /compact 手动压缩",
                isOn: $store.settings.autoContextCompression
            )

            // Context Window Budget Presets (32K - 1M) + Custom Input (8K - 2M) + Auto-Compact Threshold
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 8) {
                    Text("上下文窗口上限")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(DS.inkSecondary)

                    HStack(spacing: 5) {
                        ForEach(ContextBudgetParser.quickPresets, id: \.tokens) { preset in
                            let active = store.settings.contextBudgetTokens == preset.tokens
                            Button {
                                store.settings.contextBudgetTokens = preset.tokens
                                store.settings.hasCustomContextBudget = true
                                customContextBudgetHint = nil
                                store.saveToDisk()
                            } label: {
                                Text(preset.label)
                                    .font(.system(size: 11, weight: active ? .bold : .medium, design: .monospaced))
                                    .foregroundStyle(active ? .white : DS.inkPrimary)
                                    .padding(.horizontal, 9)
                                    .padding(.vertical, 4)
                                    .background(Capsule().fill(active ? DS.aiIris : DS.surfaceMuted))
                            }
                            .buttonStyle(.plain)
                            .pointingHand()
                        }
                    }

                    Spacer(minLength: 6)

                    HStack(spacing: 5) {
                        TextField("自定义 如 256K / 1.5M", text: $customContextBudgetInput)
                            .textFieldStyle(.roundedBorder)
                            .font(.system(size: 11.5, design: .monospaced))
                            .frame(width: 136)
                            .onSubmit { applySettingsCustomContextBudget() }

                        Button("应用") { applySettingsCustomContextBudget() }
                            .buttonStyle(PillActionButtonStyle(foreground: DS.aiIris, background: DS.aiIris.opacity(0.12), border: DS.aiIris.opacity(0.28)))
                    }
                }

                HStack(spacing: 8) {
                    Text("自动压缩触发阈值")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(DS.inkSecondary)

                    HStack(spacing: 5) {
                        ForEach([80, 85, 90, 95], id: \.self) { pct in
                            let active = store.settings.autoCompactThresholdPercent == pct
                            Button {
                                store.settings.autoCompactThresholdPercent = pct
                                store.saveToDisk()
                            } label: {
                                Text("\(pct)%")
                                    .font(.system(size: 11, weight: active ? .bold : .medium, design: .monospaced))
                                    .foregroundStyle(active ? .white : DS.inkPrimary)
                                    .padding(.horizontal, 9)
                                    .padding(.vertical, 4)
                                    .background(Capsule().fill(active ? DS.warmAmber : DS.surfaceMuted))
                            }
                            .buttonStyle(.plain)
                            .pointingHand()
                        }
                    }
                    .opacity(store.settings.autoContextCompression ? 1.0 : 0.45)
                    .disabled(!store.settings.autoContextCompression)

                    Spacer()

                    Text(customContextBudgetHint ?? "支持 8K – 2M 自由设定，也可在 AI 浮窗右下角环形胶囊随时调节")
                        .font(.system(size: 10.5))
                        .foregroundStyle(DS.inkTertiary)
                }
            }
            .padding(.top, 10)
            .padding(.bottom, 4)
        }
    }

    private func applySettingsCustomContextBudget() {
        let raw = customContextBudgetInput.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !raw.isEmpty else { return }
        if let parsed = ContextBudgetParser.parse(raw) {
            store.settings.contextBudgetTokens = parsed
            store.settings.hasCustomContextBudget = true
            store.saveToDisk()
            customContextBudgetHint = "已更新上下文上限为 \(ContextBudgetParser.formatCompact(parsed)) tokens"
            customContextBudgetInput = ""
        } else {
            customContextBudgetHint = "请输入有效数值，如 64K、256K、1M、1.5M 或 8000–2000000"
        }
    }

    private func runAITest() {
        isTestingAI = true
        aiTestResult = nil
        Task {
            let result = await store.testAIConnection()
            await MainActor.run {
                isTestingAI = false
                aiTestResult = result
            }
        }
    }

    // MARK: - Shared Form Primitives

    private func settingsCard<Content: View>(
        title: String,
        subtitle: String,
        icon: String? = nil,
        tint: Color = DS.accent,
        @ViewBuilder content: () -> Content
    ) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .center, spacing: 10) {
                if let icon {
                    ZStack {
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .fill(tint.opacity(0.13))
                            .frame(width: 28, height: 28)
                        Image(systemName: icon)
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(tint)
                    }
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(.system(size: 13.5, weight: .bold))
                        .foregroundStyle(DS.inkPrimary)
                    Text(subtitle)
                        .font(.system(size: 11.5))
                        .foregroundStyle(DS.inkSecondary)
                }
            }
            content()
        }
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .craftCard(cornerRadius: DS.radiusLarge)
    }

    private func customSwitch(isOn: Binding<Bool>) -> some View {
        Button {
            withAnimation(DS.springSnappy) {
                isOn.wrappedValue.toggle()
            }
        } label: {
            ZStack(alignment: isOn.wrappedValue ? .trailing : .leading) {
                Capsule(style: .continuous)
                    .fill(isOn.wrappedValue ? DS.accent : DS.surfaceMuted)
                    .frame(width: 38, height: 21)
                    .overlay(
                        Capsule(style: .continuous)
                            .strokeBorder(isOn.wrappedValue ? DS.accent : DS.borderMedium, lineWidth: 1)
                    )
                Circle()
                    .fill(.white)
                    .frame(width: 17, height: 17)
                    .shadow(color: Color.black.opacity(0.14), radius: 2, y: 1)
                    .padding(2)
            }
        }
        .buttonStyle(.plain)
        .pointingHand()
    }

    private func settingsToggleRow(title: String, subtitle: String? = nil, isOn: Binding<Bool>) -> some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.system(size: 12.5, weight: .medium))
                    .foregroundStyle(DS.inkPrimary)
                if let subtitle {
                    Text(subtitle)
                        .font(.system(size: 11))
                        .foregroundStyle(DS.inkTertiary)
                }
            }
            Spacer()
            customSwitch(isOn: isOn)
        }
        .padding(.vertical, 7)
    }

    private func labeledTextField(label: String, placeholder: String, text: Binding<String>) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(label)
                .font(.system(size: 11.5, weight: .semibold))
                .foregroundStyle(DS.inkSecondary)
            TextField(placeholder, text: text)
                .textFieldStyle(.plain)
                .font(.system(size: 12.5))
                .padding(.horizontal, 10)
                .padding(.vertical, 7.5)
                .background(RoundedRectangle(cornerRadius: 8).fill(DS.surfaceMuted))
                .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(DS.borderSubtle, lineWidth: 1))
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func labeledSecureField(label: String, placeholder: String, text: Binding<String>) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(label)
                .font(.system(size: 11.5, weight: .semibold))
                .foregroundStyle(DS.inkSecondary)
            SecureField(placeholder, text: text)
                .textFieldStyle(.plain)
                .font(.system(size: 12.5))
                .padding(.horizontal, 10)
                .padding(.vertical, 7.5)
                .background(RoundedRectangle(cornerRadius: 8).fill(DS.surfaceMuted))
                .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(DS.borderSubtle, lineWidth: 1))
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func diagnosticBanner(ok: Bool, text: String) -> some View {
        HStack(spacing: 7) {
            Image(systemName: ok ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                .foregroundStyle(ok ? DS.sage : DS.danger)
            Text(text)
                .font(.system(size: 11.5, weight: .medium))
                .foregroundStyle(DS.inkPrimary)
            Spacer()
        }
        .padding(10)
        .background(RoundedRectangle(cornerRadius: 9).fill(ok ? DS.sageSoft.opacity(0.65) : DS.dangerSoft.opacity(0.65)))
    }

    private func shortcutStaticRow(label: String, shortcut: String) -> some View {
        HStack {
            Text(label)
                .font(.system(size: 12.5))
                .foregroundStyle(DS.inkPrimary)
            Spacer()
            Text(shortcut)
                .font(.system(size: 11, weight: .semibold, design: .monospaced))
                .foregroundStyle(DS.inkSecondary)
                .padding(.horizontal, 9)
                .padding(.vertical, 4)
                .background(RoundedRectangle(cornerRadius: 7).fill(DS.surfaceMuted))
                .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(DS.borderSubtle, lineWidth: 1))
        }
    }
}

// MARK: - Interactive Shortcut Recorder Row (Raycast-style press-to-record)

private struct ShortcutRecorderRow: View {
    let title: String
    let subtitle: String
    @Binding var binding: ShortcutBinding
    var onUpdated: () -> Void

    @State private var isRecording: Bool = false
    @State private var monitor: Any? = nil

    var body: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(DS.inkPrimary)
                Text(subtitle)
                    .font(.system(size: 11))
                    .foregroundStyle(DS.inkTertiary)
            }
            Spacer()

            Button {
                if isRecording {
                    stopRecording()
                } else {
                    startRecording()
                }
            } label: {
                HStack(spacing: 6) {
                    if isRecording {
                        Circle().fill(DS.aiIris).frame(width: 6, height: 6)
                        Text("按下组合键或 F1–F12… (Esc 取消)")
                            .font(.system(size: 11.5, weight: .semibold))
                            .foregroundStyle(DS.aiIris)
                    } else {
                        Text(binding.displayString)
                            .font(.system(size: 12, weight: .bold, design: .monospaced))
                            .foregroundStyle(DS.inkPrimary)
                        Image(systemName: "pencil")
                            .font(.system(size: 9.5))
                            .foregroundStyle(DS.inkTertiary)
                    }
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .background(RoundedRectangle(cornerRadius: 8).fill(isRecording ? DS.aiSoft : DS.surfaceMuted))
                .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(isRecording ? DS.aiIris : DS.borderMedium, lineWidth: isRecording ? 1.5 : 1))
            }
            .buttonStyle(.plain)
            .pointingHand()
        }
        .onDisappear { stopRecording() }
    }

    private func startRecording() {
        stopRecording()
        isRecording = true
        // Temporarily unregister global hotkeys while recording so pressing current shortcut doesn't trigger panel
        GlobalHotkeyManager.shared.unregisterAll()

        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            // Esc cancels recording
            if event.keyCode == 53 {
                stopRecording()
                onUpdated()
                return nil
            }
            let code = UInt32(event.keyCode)
            let carbonMods = GlobalHotkeyManager.carbonModifiers(from: event.modifierFlags)
            // Require at least one modifier key (Cmd/Opt/Ctrl/Shift) OR a standalone function key (F1-F19, e.g. F2 / Fn+F2)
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
