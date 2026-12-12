import SwiftUI

struct MainShellView: View {
    @EnvironmentObject var store: AppStore
    @EnvironmentObject var ai: AIEngine
    @ObservedObject private var extensions = ExtensionManager.shared
    @ObservedObject private var updateManager = AppUpdateManager.shared

    @State private var showNewProjectPopover: Bool = false
    @State private var newProjectName: String = ""
    @State private var newProjectCategory: String = ""
    @State private var customCategoryDraft: String = ""
    @State private var newProjectColor: ProjectColor = .indigo
    @State private var isProjectSearchVisible: Bool = false
    @State private var projectSearchQuery: String = ""
    @State private var showAllFlatProjects: Bool = false
    @State private var hoveredSidebarKey: String? = nil
    @State private var newCategoryTargetProjectId: UUID? = nil
    @State private var newCategoryAlertName: String = ""
    @State private var showNewCategoryAlert: Bool = false
    @State private var activeSplashStyle: LaunchSplashStyle? = nil
    @State private var activeSplashRunId: UUID = UUID()
    @State private var didRunInitialSplash: Bool = false
    @FocusState private var isProjectSearchFocused: Bool
    @Namespace private var navNS

    /// Used only in headless snapshot exporter to preview the global bottom-center AI dock inline
    var previewInlineBottomAI: Bool = false

    var body: some View {
        ZStack {
            HStack(spacing: 0) {
                if !store.isSidebarCollapsed {
                    sidebarView
                        .frame(width: 226)
                        // Sidebar starts at the true window top (under the hidden title bar);
                        // brand header padding alone keeps it clear of the traffic lights.
                        .ignoresSafeArea(.container, edges: .top)
                        .transition(.move(edge: .leading).combined(with: .opacity))
                }

                // Main Content Stage (no forced full-tree teardown animation = instant zero-lag switching)
                VStack(spacing: 0) {
                    if let loadError = store.storageLoadError ?? store.storageWriteError {
                        let readOnly = store.isStorageWriteLocked
                        HStack(spacing: 10) {
                            Image(systemName: "exclamationmark.shield.fill")
                                .font(.system(size: 14, weight: .semibold))
                                .foregroundStyle(DS.danger)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(readOnly ? "本地工作区已进入只读保护模式" : "部分更改尚未保存，请检查磁盘空间和目录权限")
                                    .font(.system(size: 12, weight: .bold))
                                    .foregroundStyle(DS.danger)
                                Text(loadError)
                                    .font(.system(size: 11))
                                    .foregroundStyle(DS.inkSecondary)
                                    .lineLimit(2)
                            }
                            Spacer()
                            Button("打开数据目录") {
                                NSWorkspace.shared.open(URL(fileURLWithPath: store.dataDirectoryPath))
                            }
                            .buttonStyle(PillActionButtonStyle())
                            Button(readOnly ? "重新读取" : "重试保存") {
                                if readOnly {
                                    store.reloadFromDisk()
                                } else {
                                    store.flushPendingWritesSync()
                                }
                            }
                            .buttonStyle(PillActionButtonStyle(foreground: .white, background: DS.danger, border: .clear))
                        }
                        .padding(.horizontal, 16)
                        .padding(.top, 28)
                        .padding(.bottom, 10)
                        .background(DS.dangerSoft.opacity(0.65))
                        .overlay(alignment: .bottom) {
                            Rectangle().fill(DS.danger.opacity(0.28)).frame(height: 1)
                        }
                    }

                    mainContent
                        .accessibilityElement(children: .contain)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }

            // Dedicated slim top-edge window drag bar (allows dragging window ONLY from top 24pt strip,
            // so 3-finger trackpad gestures in content NEVER drag the window!)
            VStack {
                WindowDragHandle()
                    .frame(height: 24)
                    .padding(.leading, 76) // keep traffic lights unobstructed
                Spacer()
            }
            .zIndex(5)

            // Bottom-Center Atomic Undo Toast
            if let toast = store.activeToast {
                VStack {
                    Spacer()
                    UndoToastBar(
                        toast: toast,
                        onUndo: { store.rollbackTransaction() },
                        onDismiss: { store.dismissToast() }
                    )
                    .padding(.bottom, 16)
                }
                .transition(.move(edge: .bottom).combined(with: .opacity))
                .zIndex(30)
            }

            // Global Bottom-Center AI Dock Preview (for snapshots) / Background Capsule ONLY
            // (Dashboard/Main Window floating AI button removed per user request — summon anytime via global hotkey!)
            if store.settings.aiEnabled {
                if previewInlineBottomAI {
                    VStack {
                        Spacer()
                        GlobalBottomAIDockView(onClose: {}, isPresentedOverride: true)
                    }
                    .zIndex(28)
                } else if ai.hasBackgroundBadge {
                    VStack {
                        Spacer()
                        AIBackgroundCapsule()
                            .padding(.bottom, 18)
                    }
                    .transition(.move(edge: .bottom).combined(with: .opacity))
                    .zIndex(25)
                }
            }

            // Top-Center Quick Capture Spotlight Overlay
            if store.isSpotlightOpen {
                SpotlightQuickCaptureOverlay()
                    .zIndex(40)
            }

            // Global ⌘K Quick Switcher Overlay
            if store.isQuickSwitcherOpen {
                QuickSwitcherOverlay()
                    .zIndex(45)
            }

            // Native Launch Splash Overlay (runs once on launch or on Settings preview; click anywhere to skip)
            if let splashStyle = activeSplashStyle, splashStyle != .off {
                LaunchSplashOverlay(style: splashStyle) {
                    activeSplashStyle = nil
                }
                .id(activeSplashRunId)
                .zIndex(60)
            }
        }
        .onAppear {
            if !didRunInitialSplash {
                didRunInitialSplash = true
                if !previewInlineBottomAI && store.settings.launchSplashStyle != .off {
                    activeSplashRunId = UUID()
                    activeSplashStyle = store.settings.launchSplashStyle
                }
            }
        }
        .onChange(of: store.splashPreviewTick) { _, _ in
            let style = store.settings.launchSplashStyle
            guard style != .off else { return }
            activeSplashRunId = UUID()
            activeSplashStyle = style
        }
        .preferredColorScheme(store.settings.appearance.colorScheme)
        .onKeyPress(.escape) {
            if store.isQuickSwitcherOpen {
                withAnimation(DS.springSnappy) { store.isQuickSwitcherOpen = false }
                return .handled
            }
            if store.isSpotlightOpen {
                withAnimation(DS.springSnappy) { store.isSpotlightOpen = false }
                return .handled
            }
            if ai.panelMode != .collapsed {
                ai.handleEscape(store: store)
                return .handled
            }
            return .ignored
        }
        .alert("新建分类并移入项目", isPresented: $showNewCategoryAlert) {
            TextField("输入分类名称（如：工作、副业）", text: $newCategoryAlertName)
            Button("取消", role: .cancel) {
                newCategoryAlertName = ""
                newCategoryTargetProjectId = nil
            }
            Button("确定") {
                let name = newCategoryAlertName.trimmingCharacters(in: .whitespacesAndNewlines)
                if !name.isEmpty, let pid = newCategoryTargetProjectId {
                    store.setProjectCategory(pid, category: name)
                }
                newCategoryAlertName = ""
                newCategoryTargetProjectId = nil
            }
        } message: {
            Text("创建新分类后，该项目会自动归入并在左侧边栏按分类展示。")
        }
        .sheet(item: $updateManager.presentedRelease) { release in
            UpdateAvailableSheet(updateManager: updateManager, release: release)
                .environmentObject(store)
        }
    }

    // MARK: - Sidebar

    private var sidebarView: some View {
        ZStack {
            NativeGlassView(material: .sidebar, blendingMode: .behindWindow)
            DS.sidebarTint

            VStack(alignment: .leading, spacing: 0) {
                // Brand Header (generous breathing room below macOS traffic lights)
                HStack(alignment: .center, spacing: 10) {
                    LoomaBrandIcon(size: 28)

                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 4) {
                            Text("拾光")
                                .font(.system(size: 14, weight: .bold))
                                .foregroundStyle(DS.inkPrimary)
                            Text("·")
                                .font(.system(size: 13.5, weight: .bold))
                                .foregroundStyle(DS.warmAmber)
                            Text("Looma")
                                .font(.system(size: 12.5, weight: .semibold, design: .rounded))
                                .foregroundStyle(DS.inkSecondary)
                        }
                        Text("想法与项目跟进")
                            .font(.system(size: 10, weight: .medium))
                            .foregroundStyle(DS.inkTertiary)
                            .lineLimit(1)
                        Button {
                            if updateManager.isReadyToRestart {
                                if let release = updateManager.availableRelease {
                                    updateManager.presentedRelease = release
                                } else {
                                    updateManager.restartAndApplyUpdate(store: store)
                                }
                            } else if updateManager.hasUnignoredUpdate(in: store.settings),
                               let release = updateManager.availableRelease {
                                updateManager.presentedRelease = release
                            } else {
                                withAnimation(DS.springSnappy) {
                                    store.selectedSettingsTab = "about"
                                    store.selectedDestination = .settings
                                }
                            }
                        } label: {
                            HStack(spacing: 4) {
                                Text(AppVersionInfo.displayVersion)
                                    .font(.system(size: 9.5, weight: .semibold, design: .monospaced))
                                    .foregroundStyle(DS.inkTertiary)
                                if updateManager.isReadyToRestart {
                                    Circle()
                                        .fill(DS.sage)
                                        .frame(width: 5, height: 5)
                                    Text("重启更新")
                                        .font(.system(size: 9, weight: .semibold))
                                        .foregroundStyle(DS.sage)
                                } else if updateManager.hasUnignoredUpdate(in: store.settings) {
                                    Circle()
                                        .fill(DS.warmAmber)
                                        .frame(width: 5, height: 5)
                                    Text("有更新")
                                        .font(.system(size: 9, weight: .semibold))
                                        .foregroundStyle(DS.warmAmber)
                                }
                            }
                            .padding(.horizontal, 6)
                            .padding(.vertical, 1.5)
                            .background(Capsule().fill(DS.surfaceMuted.opacity(0.85)))
                        }
                        .buttonStyle(.plain)
                        .pointingHand()
                        .help("查看版本信息与检查更新")
                        .padding(.top, 1)
                    }
                    .layoutPriority(1)

                    Spacer(minLength: 6)

                    Button {
                        withAnimation(DS.springSnappy) {
                            store.spotlightInitialAIMode = false
                            store.isSpotlightOpen = true
                        }
                    } label: {
                        Image(systemName: "bolt.fill")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(DS.warmAmber)
                            .frame(width: 26, height: 26)
                            .background(Circle().fill(DS.surface.opacity(0.88)))
                            .overlay(Circle().strokeBorder(DS.borderSubtle, lineWidth: 1))
                    }
                    .buttonStyle(TactileButtonStyle())
                    .help("快速记录想法 (\(store.settings.quickCaptureGlobalShortcut.displayString))")
                }
                .padding(.horizontal, 14)
                .padding(.top, 42)
                .padding(.bottom, 16)

                // Tier 1: Core Daily Workspaces (Symmetric 3-char layout: 仪表盘 / 想法库 / 文档库 / 更多项)
                VStack(spacing: 3) {
                    sidebarRow(
                        destination: .dashboard,
                        icon: "square.grid.2x2.fill",
                        title: "仪表盘",
                        badge: store.todayFollowUpTasks.count,
                        accentBadge: true
                    )
                    sidebarRow(
                        destination: .ideas,
                        icon: "lightbulb.fill",
                        title: "想法库",
                        badge: store.unconvertedIdeas.count
                    )
                    sidebarRow(
                        destination: .documents,
                        icon: "doc.text.fill",
                        title: "文档库",
                        badge: store.activeDocuments.count
                    )

                    // Any extra items the user chose to pin directly outside 「更多项」
                    ForEach(store.pinnedSidebarExtras) { extra in
                        sidebarRow(
                            destination: extra.destination,
                            icon: extra.icon,
                            title: extra.title,
                            badge: badgeCount(for: extra)
                        )
                        .contextMenu {
                            Button("收纳回「更多项」") {
                                store.setSidebarExtraPinned(extra, pinned: false)
                            }
                            Button("侧边栏外显设置…") {
                                withAnimation(DS.springSnappy) {
                                    store.selectedSettingsTab = "general"
                                    store.selectedDestination = .settings
                                }
                            }
                        }
                    }

                    // Foldable 「更多项」 container (auto-hides if all 3 extras are pinned outside)
                    if !store.tuckedSidebarExtras.isEmpty {
                        sidebarMoreFolderSection
                    }
                }
                .padding(.horizontal, 12)

                // Tier 2: Active Projects (Categorized, Collapsible & Filterable)
                HStack(spacing: 5) {
                    Text("进行中的项目")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(DS.inkTertiary)
                    if !store.activeProjects.isEmpty {
                        Text("\(store.activeProjects.count)")
                            .font(.system(size: 10.5, weight: .medium))
                            .monospacedDigit()
                            .foregroundStyle(DS.inkTertiary.opacity(0.75))
                    }
                    Spacer()

                    if store.activeProjects.count >= 5 || isProjectSearchVisible {
                        Button {
                            withAnimation(DS.springSnappy) {
                                isProjectSearchVisible.toggle()
                                if !isProjectSearchVisible {
                                    projectSearchQuery = ""
                                } else {
                                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) {
                                        isProjectSearchFocused = true
                                    }
                                }
                            }
                        } label: {
                            Image(systemName: "magnifyingglass")
                                .font(.system(size: 10, weight: .semibold))
                                .foregroundStyle(isProjectSearchVisible ? DS.accent : DS.inkTertiary)
                                .frame(width: 20, height: 20)
                                .background(Circle().fill(isProjectSearchVisible ? DS.accentSoft : Color.clear))
                        }
                        .buttonStyle(.plain)
                        .pointingHand()
                        .help("筛选项目（或按 ⌘K 全局速跳）")
                    }

                    Menu {
                        Button {
                            withAnimation(DS.springSnappy) {
                                store.settings.sidebarGroupProjectsByCategory.toggle()
                                store.saveToDisk()
                            }
                        } label: {
                            Label(
                                store.settings.sidebarGroupProjectsByCategory ? "切换为平铺列表" : "按分类折叠显示",
                                systemImage: store.settings.sidebarGroupProjectsByCategory ? "list.bullet" : "folder"
                            )
                        }

                        if store.settings.sidebarGroupProjectsByCategory && store.hasCategorizedActiveProjects {
                            Divider()
                            Button("展开全部分类") {
                                withAnimation(DS.springSnappy) {
                                    store.settings.collapsedProjectCategories = []
                                    store.saveToDisk()
                                }
                            }
                            Button("折叠全部分类") {
                                withAnimation(DS.springSnappy) {
                                    let allKeys = store.groupedActiveProjects().map(\.category)
                                    store.settings.collapsedProjectCategories = allKeys
                                    store.saveToDisk()
                                }
                            }
                        }

                        Divider()

                        Button {
                            withAnimation(DS.springSnappy) {
                                isProjectSearchVisible = true
                            }
                            DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) {
                                isProjectSearchFocused = true
                            }
                        } label: {
                            Label("筛选侧边栏项目", systemImage: "magnifyingglass")
                        }

                        Button {
                            withAnimation(DS.springSnappy) {
                                store.isQuickSwitcherOpen = true
                            }
                        } label: {
                            Label("全局快速跳转 (⌘K)", systemImage: "command")
                        }

                        Button {
                            withAnimation(DS.springSnappy) {
                                store.selectedSettingsTab = "board"
                                store.selectedDestination = .settings
                            }
                        } label: {
                            Label("管理项目分类…", systemImage: "slider.horizontal.3")
                        }
                    } label: {
                        Image(systemName: "ellipsis")
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(DS.inkTertiary)
                            .frame(width: 20, height: 20)
                            .contentShape(Circle())
                    }
                    .menuStyle(.borderlessButton)
                    .menuIndicator(.hidden)
                    .frame(width: 20, height: 20)
                    .pointingHand()
                    .help("项目分组与视图选项")

                    Button {
                        newProjectCategory = ""
                        customCategoryDraft = ""
                        showNewProjectPopover = true
                    } label: {
                        Image(systemName: "plus")
                            .font(.system(size: 10.5, weight: .bold))
                            .foregroundStyle(DS.inkSecondary)
                            .frame(width: 22, height: 22)
                            .background(Circle().fill(DS.surface.opacity(0.72)))
                            .overlay(Circle().strokeBorder(DS.borderSubtle, lineWidth: 0.8))
                    }
                    .buttonStyle(TactileButtonStyle())
                    .help("新建项目")
                    .popover(isPresented: $showNewProjectPopover, arrowEdge: .trailing) {
                        newProjectPopoverContent
                    }
                }
                .padding(.leading, 18)
                .padding(.trailing, 14)
                .padding(.top, 18)
                .padding(.bottom, 7)

                if isProjectSearchVisible {
                    HStack(spacing: 6) {
                        Image(systemName: "magnifyingglass")
                            .font(.system(size: 10, weight: .medium))
                            .foregroundStyle(DS.inkTertiary)
                        TextField("筛选项目或分类…", text: $projectSearchQuery)
                            .textFieldStyle(.plain)
                            .font(.system(size: 11.5))
                            .foregroundStyle(DS.inkPrimary)
                            .focused($isProjectSearchFocused)
                        if !projectSearchQuery.isEmpty {
                            Button {
                                projectSearchQuery = ""
                            } label: {
                                Image(systemName: "xmark.circle.fill")
                                    .font(.system(size: 10.5))
                                    .foregroundStyle(DS.inkTertiary)
                            }
                            .buttonStyle(.plain)
                            .pointingHand()
                        }
                    }
                    .padding(.horizontal, 9)
                    .padding(.vertical, 5.5)
                    .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(DS.surface.opacity(0.75)))
                    .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(DS.borderSubtle, lineWidth: 1))
                    .padding(.horizontal, 12)
                    .padding(.bottom, 7)
                    .transition(.move(edge: .top).combined(with: .opacity))
                }

                ScrollView(.vertical, showsIndicators: false) {
                    sidebarProjectsListContent
                        .padding(.horizontal, 12)
                        .padding(.bottom, 8)
                }

                Spacer(minLength: 8)

                // Tier 3: Clean Bottom Utility Dock (Backup Status + Settings & Theme)
                Rectangle()
                    .fill(DS.borderSubtle)
                    .frame(height: 1)
                    .padding(.horizontal, 16)
                    .padding(.bottom, 8)

                // Subtle Backup Status Link (Always visible, low visual weight)
                sidebarBackupPill
                    .padding(.horizontal, 12)
                    .padding(.bottom, 6)

                // Bottom Footer: Settings + Quick Theme Switcher
                HStack(spacing: 8) {
                    Button {
                        withAnimation(DS.springSnappy) {
                            store.selectedSettingsTab = "general"
                            store.selectedDestination = .settings
                        }
                    } label: {
                        let isSettingsActive = store.selectedDestination == .settings
                        let isHovered = hoveredSidebarKey == "footer-settings"
                        HStack(spacing: 7) {
                            Image(systemName: "gearshape.fill")
                                .font(.system(size: 12))
                            Text("设置")
                                .font(.system(size: 12.5, weight: isSettingsActive ? .semibold : .medium))
                        }
                        .foregroundStyle(isSettingsActive ? DS.accent : DS.inkSecondary)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6.5)
                        .background(
                            RoundedRectangle(cornerRadius: 9, style: .continuous)
                                .fill(isSettingsActive ? DS.accentSoft : (isHovered ? DS.surface.opacity(0.55) : Color.clear))
                        )
                    }
                    .buttonStyle(.plain)
                    .pointingHand()
                    .onHover { hovering in
                        hoveredSidebarKey = hovering ? "footer-settings" : (hoveredSidebarKey == "footer-settings" ? nil : hoveredSidebarKey)
                    }

                    Spacer()

                    Button {
                        withAnimation(DS.springSnappy) {
                            store.settings.appearance = store.settings.appearance == .dark ? .light : .dark
                            store.saveToDisk()
                        }
                    } label: {
                        Image(systemName: store.settings.appearance == .dark ? "sun.max.fill" : "moon.fill")
                            .font(.system(size: 11.5))
                            .foregroundStyle(DS.inkSecondary)
                            .frame(width: 28, height: 28)
                            .background(Circle().fill(DS.surface.opacity(0.75)))
                            .overlay(Circle().strokeBorder(DS.borderSubtle, lineWidth: 0.8))
                    }
                    .buttonStyle(TactileButtonStyle())
                    .help("切换浅色纸感 / 深色墨韵")
                }
                .padding(.horizontal, 12)
                .padding(.bottom, 12)
                .padding(.top, 2)
            }
        }
        .overlay(alignment: .trailing) {
            Rectangle().fill(DS.borderSubtle).frame(width: 1)
        }
    }

    private var sidebarBackupPill: some View {
        let dotColor: Color = {
            if !store.settings.backupEnabled { return DS.inkTertiary.opacity(0.7) }
            return store.settings.hasPendingChanges ? DS.warmAmber : DS.sage
        }()

        let statusText: String = {
            if !store.settings.backupEnabled { return "本地已保存 · 配置云备份" }
            if let last = store.settings.lastBackupDate {
                return store.settings.hasPendingChanges
                    ? "待备份 · 上次 \(DateHelper.shortDate(last))"
                    : "已备份 · \(DateHelper.shortDate(last))"
            }
            return "云备份待首次运行"
        }()

        let isHovered = hoveredSidebarKey == "footer-backup"

        return Button {
            withAnimation(DS.springSnappy) {
                store.openBackupSettings()
            }
        } label: {
            HStack(spacing: 7) {
                Circle()
                    .fill(dotColor)
                    .frame(width: 6, height: 6)
                Text(statusText)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(isHovered ? DS.inkPrimary : DS.inkTertiary)
                    .lineLimit(1)
                Spacer()
                Image(systemName: "chevron.right")
                    .font(.system(size: 8.5, weight: .semibold))
                    .foregroundStyle(DS.inkTertiary.opacity(isHovered ? 0.9 : 0.55))
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(isHovered ? DS.surface.opacity(0.72) : DS.surface.opacity(0.35))
            )
            .contentShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        }
        .buttonStyle(.plain)
        .pointingHand()
        .onHover { hovering in
            hoveredSidebarKey = hovering ? "footer-backup" : (hoveredSidebarKey == "footer-backup" ? nil : hoveredSidebarKey)
        }
        .help("点击进入云备份配置")
    }

    private func badgeCount(for extra: SidebarExtraItem) -> Int {
        switch extra {
        case .extensions:
            return extensions.allExtensions.filter { extensions.isEnabled($0, in: store) }.count
        case .archived:
            return store.archivedProjects.count
        case .trash:
            return store.trashEntries.count
        }
    }

    private var sidebarMoreFolderSection: some View {
        let tucked = store.tuckedSidebarExtras
        let isExpanded = store.settings.isSidebarMoreExpanded
        let containsActiveDestination = tucked.contains { $0.destination == store.selectedDestination }
        let hoverKey = "nav-more-folder"
        let isHovered = hoveredSidebarKey == hoverKey

        return VStack(spacing: 2) {
            Button {
                store.toggleSidebarMoreExpanded()
            } label: {
                HStack(spacing: 9) {
                    Image(systemName: "ellipsis.circle.fill")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle((containsActiveDestination && !isExpanded) ? DS.accent : DS.inkSecondary)
                        .frame(width: 18)
                    Text("更多项")
                        .font(.system(size: 13, weight: (containsActiveDestination && !isExpanded) ? .semibold : .medium))
                        .foregroundStyle((containsActiveDestination && !isExpanded) ? DS.inkPrimary : DS.inkSecondary)
                    Spacer()
                    if containsActiveDestination && !isExpanded {
                        Circle()
                            .fill(DS.accent)
                            .frame(width: 5.5, height: 5.5)
                    }
                    Image(systemName: "chevron.right")
                        .font(.system(size: 9.5, weight: .semibold))
                        .foregroundStyle(DS.inkTertiary)
                        .rotationEffect(.degrees(isExpanded ? 90 : 0))
                        .padding(.trailing, 2)
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 7.5)
                .background {
                    if containsActiveDestination && !isExpanded {
                        RoundedRectangle(cornerRadius: 9.5, style: .continuous)
                            .fill(DS.surface)
                            .shadow(color: Color.black.opacity(0.05), radius: 4, y: 1)
                            .matchedGeometryEffect(id: "sidebar-active-bg", in: navNS)
                    } else if isHovered {
                        RoundedRectangle(cornerRadius: 9.5, style: .continuous)
                            .fill(DS.surface.opacity(0.5))
                    }
                }
                .contentShape(RoundedRectangle(cornerRadius: 9.5, style: .continuous))
            }
            .buttonStyle(.plain)
            .pointingHand()
            .onHover { hovering in
                hoveredSidebarKey = hovering ? hoverKey : (hoveredSidebarKey == hoverKey ? nil : hoveredSidebarKey)
            }
            .contextMenu {
                Button(isExpanded ? "收起「更多项」" : "展开「更多项」") {
                    store.toggleSidebarMoreExpanded()
                }
                Divider()
                Button("在设置中自定义外显项…") {
                    withAnimation(DS.springSnappy) {
                        store.selectedSettingsTab = "general"
                        store.selectedDestination = .settings
                    }
                }
            }

            if isExpanded {
                VStack(spacing: 2) {
                    ForEach(tucked) { extra in
                        sidebarRow(
                            destination: extra.destination,
                            icon: extra.icon,
                            title: extra.title,
                            badge: badgeCount(for: extra),
                            secondary: true,
                            indented: true
                        )
                        .contextMenu {
                            Button("外显到左侧主菜单") {
                                store.setSidebarExtraPinned(extra, pinned: true)
                            }
                            Button("侧边栏外显设置…") {
                                withAnimation(DS.springSnappy) {
                                    store.selectedSettingsTab = "general"
                                    store.selectedDestination = .settings
                                }
                            }
                        }
                    }
                }
                .padding(.top, 1)
                .transition(.opacity.combined(with: .move(edge: .top)))
            }
        }
    }

    private func sidebarRow(
        destination: SidebarDestination,
        icon: String,
        title: String,
        badge: Int,
        accentBadge: Bool = false,
        secondary: Bool = false,
        indented: Bool = false
    ) -> some View {
        let active = store.selectedDestination == destination
        let hoverKey = "nav-\(destination.id)"
        let isHovered = hoveredSidebarKey == hoverKey

        return Button {
            withAnimation(DS.springSnappy) {
                store.selectedDestination = destination
            }
        } label: {
            HStack(spacing: 9) {
                Image(systemName: icon)
                    .font(.system(size: secondary ? 11.5 : 13, weight: secondary ? .medium : .semibold))
                    .foregroundStyle(active ? DS.accent : (secondary ? DS.inkTertiary : DS.inkSecondary))
                    .frame(width: 18)
                Text(title)
                    .font(.system(size: secondary ? 12 : 13, weight: active ? .semibold : .medium))
                    .foregroundStyle(active ? DS.inkPrimary : DS.inkSecondary)
                Spacer()
                if badge > 0 {
                    if accentBadge {
                        Text("\(badge)")
                            .font(.system(size: 10.5, weight: .bold))
                            .monospacedDigit()
                            .foregroundStyle(DS.warmAmber)
                            .padding(.horizontal, 6.5)
                            .padding(.vertical, 2)
                            .background(Capsule().fill(DS.warmAmberSoft))
                            .contentTransition(.numericText())
                    } else {
                        Text("\(badge)")
                            .font(.system(size: secondary ? 10.5 : 11, weight: active ? .semibold : .medium))
                            .monospacedDigit()
                            .foregroundStyle(active ? DS.inkSecondary : DS.inkTertiary)
                            .padding(.trailing, 2)
                            .contentTransition(.numericText())
                    }
                }
            }
            .padding(.leading, indented ? 20 : 10)
            .padding(.trailing, 10)
            .padding(.vertical, secondary ? 5.5 : 7.5)
            .background {
                if active {
                    RoundedRectangle(cornerRadius: 9.5, style: .continuous)
                        .fill(DS.surface)
                        .shadow(color: Color.black.opacity(0.05), radius: 4, y: 1)
                        .matchedGeometryEffect(id: "sidebar-active-bg", in: navNS)
                } else if isHovered {
                    RoundedRectangle(cornerRadius: 9.5, style: .continuous)
                        .fill(DS.surface.opacity(0.5))
                }
            }
            .contentShape(RoundedRectangle(cornerRadius: 9.5, style: .continuous))
        }
        .buttonStyle(.plain)
        .pointingHand()
        .onHover { hovering in
            hoveredSidebarKey = hovering ? hoverKey : (hoveredSidebarKey == hoverKey ? nil : hoveredSidebarKey)
        }
    }

    // MARK: - Sidebar Projects Content (Categorized / Flat + Overflow)

    @ViewBuilder
    private var sidebarProjectsListContent: some View {
        let trimmedQuery = isProjectSearchVisible ? projectSearchQuery.trimmingCharacters(in: .whitespacesAndNewlines) : ""
        let isSearching = !trimmedQuery.isEmpty
        let shouldGroup = store.settings.sidebarGroupProjectsByCategory && store.hasCategorizedActiveProjects

        if store.activeProjects.isEmpty {
            Button {
                newProjectCategory = ""
                customCategoryDraft = ""
                showNewProjectPopover = true
            } label: {
                HStack(spacing: 7) {
                    Image(systemName: "plus.circle.dashed")
                        .font(.system(size: 12))
                        .foregroundStyle(DS.inkTertiary)
                    Text("新建第一个项目")
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(DS.inkTertiary)
                    Spacer()
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 9)
                .background(
                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                        .strokeBorder(DS.borderSubtle, style: StrokeStyle(lineWidth: 1, dash: [3.5, 3]))
                )
            }
            .buttonStyle(.plain)
            .pointingHand()
        } else if shouldGroup {
            let groups = store.groupedActiveProjects(matching: trimmedQuery)
            if groups.isEmpty {
                Text("未找到匹配「\(trimmedQuery)」的项目")
                    .font(.system(size: 11.5))
                    .foregroundStyle(DS.inkTertiary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 8)
            } else {
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(groups, id: \.category) { group in
                        let isCollapsed = !isSearching && store.isSidebarCategoryCollapsed(group.category)
                        VStack(alignment: .leading, spacing: 2) {
                            sidebarCategoryHeader(
                                category: group.category,
                                count: group.projects.count,
                                isCollapsed: isCollapsed
                            )

                            if !isCollapsed {
                                ForEach(group.projects) { project in
                                    projectSidebarRow(project, indented: true)
                                }
                            }
                        }
                    }
                }
            }
        } else {
            let q = trimmedQuery.lowercased()
            let matching = store.activeProjects.filter { project in
                guard !q.isEmpty else { return true }
                return project.name.lowercased().contains(q)
                    || project.category.lowercased().contains(q)
                    || project.summary.lowercased().contains(q)
            }

            if matching.isEmpty {
                Text("未找到匹配「\(trimmedQuery)」的项目")
                    .font(.system(size: 11.5))
                    .foregroundStyle(DS.inkTertiary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 8)
            } else {
                let pinned = matching.filter(\.isPinned)
                let unpinned = matching.filter { !$0.isPinned }
                let foldCap = 6
                let shouldFold = !isSearching && !showAllFlatProjects && unpinned.count > foldCap
                let visibleList = shouldFold ? (pinned + Array(unpinned.prefix(foldCap))) : matching
                let hiddenCount = shouldFold ? (unpinned.count - foldCap) : 0

                VStack(spacing: 3) {
                    ForEach(visibleList) { project in
                        projectSidebarRow(project, indented: false)
                    }

                    if hiddenCount > 0 {
                        Button {
                            withAnimation(DS.springSnappy) {
                                showAllFlatProjects = true
                            }
                        } label: {
                            HStack(spacing: 5) {
                                Image(systemName: "chevron.down")
                                    .font(.system(size: 9, weight: .bold))
                                Text("展开其余 \(hiddenCount) 个项目")
                                    .font(.system(size: 11, weight: .medium))
                                Spacer()
                            }
                            .foregroundStyle(DS.inkTertiary)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                        }
                        .buttonStyle(.plain)
                        .pointingHand()
                    } else if showAllFlatProjects && !isSearching && unpinned.count > foldCap {
                        Button {
                            withAnimation(DS.springSnappy) {
                                showAllFlatProjects = false
                            }
                        } label: {
                            HStack(spacing: 5) {
                                Image(systemName: "chevron.up")
                                    .font(.system(size: 9, weight: .bold))
                                Text("收起较早项目")
                                    .font(.system(size: 11, weight: .medium))
                                Spacer()
                            }
                            .foregroundStyle(DS.inkTertiary)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 5)
                        }
                        .buttonStyle(.plain)
                        .pointingHand()
                    }
                }
            }
        }
    }

    private func sidebarCategoryHeader(category: String, count: Int, isCollapsed: Bool) -> some View {
        let hoverKey = "cat-\(category.isEmpty ? "_uncat" : category)"
        let isHovered = hoveredSidebarKey == hoverKey
        let displayTitle = category.isEmpty ? "未分类" : category

        return HStack(spacing: 5) {
            Button {
                store.toggleSidebarCategoryCollapsed(category)
            } label: {
                HStack(spacing: 5) {
                    Image(systemName: "chevron.right")
                        .font(.system(size: 8.5, weight: .bold))
                        .foregroundStyle(DS.inkTertiary.opacity(0.8))
                        .rotationEffect(.degrees(isCollapsed ? 0 : 90))
                        .frame(width: 10)
                    Text(displayTitle)
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(category.isEmpty ? DS.inkTertiary : DS.inkSecondary)
                        .lineLimit(1)
                    Text("\(count)")
                        .font(.system(size: 10, weight: .medium))
                        .monospacedDigit()
                        .foregroundStyle(DS.inkTertiary.opacity(0.75))
                    Spacer(minLength: 4)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .pointingHand()

            if isHovered {
                Button {
                    newProjectCategory = category
                    customCategoryDraft = ""
                    showNewProjectPopover = true
                } label: {
                    Image(systemName: "plus")
                        .font(.system(size: 9.5, weight: .bold))
                        .foregroundStyle(DS.inkTertiary)
                        .frame(width: 18, height: 18)
                        .background(Circle().fill(DS.surface.opacity(0.8)))
                }
                .buttonStyle(.plain)
                .pointingHand()
                .help("在「\(displayTitle)」下新建项目")
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
        .background(
            RoundedRectangle(cornerRadius: 7, style: .continuous)
                .fill(isHovered ? DS.surface.opacity(0.38) : Color.clear)
        )
        .onHover { hovering in
            hoveredSidebarKey = hovering ? hoverKey : (hoveredSidebarKey == hoverKey ? nil : hoveredSidebarKey)
        }
        .contextMenu {
            Button("在此分类新建项目") {
                newProjectCategory = category
                customCategoryDraft = ""
                showNewProjectPopover = true
            }
            Button(isCollapsed ? "展开此分类" : "折叠此分类") {
                store.toggleSidebarCategoryCollapsed(category)
            }
            if !category.isEmpty {
                Divider()
                Button("重命名或管理分类…") {
                    withAnimation(DS.springSnappy) {
                        store.selectedSettingsTab = "board"
                        store.selectedDestination = .settings
                    }
                }
                Button("移除此分类（保留项目）", role: .destructive) {
                    store.removeProjectCategory(category)
                }
            }
        }
    }

    private func projectSidebarRow(_ project: Project, indented: Bool = false) -> some View {
        let active = store.selectedDestination == .project(project.id)
        let hoverKey = "proj-\(project.id.uuidString)"
        let isHovered = hoveredSidebarKey == hoverKey
        let stats = store.taskStats(for: project.id)
        let progress = stats.total == 0 ? 0 : Double(stats.done) / Double(stats.total)

        return Button {
            withAnimation(DS.springSnappy) {
                store.selectedDestination = .project(project.id)
            }
        } label: {
            HStack(spacing: 8.5) {
                Circle()
                    .fill(project.color.color)
                    .frame(width: 7.5, height: 7.5)
                Text(project.name)
                    .font(.system(size: 12.5, weight: active ? .semibold : .medium))
                    .foregroundStyle(active ? DS.inkPrimary : DS.inkSecondary)
                    .lineLimit(1)
                Spacer(minLength: 6)
                if project.isPinned {
                    Image(systemName: "pin.fill")
                        .font(.system(size: 8.5))
                        .foregroundStyle(DS.warmAmber)
                }
                CircularProgressRing(progress: progress, color: project.color.color, lineWidth: 2, size: 14)
            }
            .padding(.leading, indented ? 16 : 10)
            .padding(.trailing, 10)
            .padding(.vertical, 6.5)
            .background {
                if active {
                    RoundedRectangle(cornerRadius: 9.5, style: .continuous)
                        .fill(DS.surface)
                        .shadow(color: Color.black.opacity(0.05), radius: 4, y: 1)
                        .matchedGeometryEffect(id: "sidebar-active-bg", in: navNS)
                } else if isHovered {
                    RoundedRectangle(cornerRadius: 9.5, style: .continuous)
                        .fill(DS.surface.opacity(0.5))
                }
            }
            .contentShape(RoundedRectangle(cornerRadius: 9.5, style: .continuous))
        }
        .buttonStyle(.plain)
        .pointingHand()
        .onHover { hovering in
            hoveredSidebarKey = hovering ? hoverKey : (hoveredSidebarKey == hoverKey ? nil : hoveredSidebarKey)
        }
        .contextMenu {
            Button(project.isPinned ? "取消置顶" : "置顶项目") {
                store.togglePinProject(project.id)
            }

            Menu("移至分类") {
                Button {
                    store.setProjectCategory(project.id, category: "")
                } label: {
                    if project.category.isEmpty {
                        Label("未分类", systemImage: "checkmark")
                    } else {
                        Text("未分类")
                    }
                }

                if !store.availableProjectCategories.isEmpty {
                    Divider()
                    ForEach(store.availableProjectCategories, id: \.self) { cat in
                        Button {
                            store.setProjectCategory(project.id, category: cat)
                        } label: {
                            if project.category == cat {
                                Label(cat, systemImage: "checkmark")
                            } else {
                                Text(cat)
                            }
                        }
                    }
                }

                Divider()
                Button("新建分类并移入…") {
                    newCategoryTargetProjectId = project.id
                    newCategoryAlertName = ""
                    showNewCategoryAlert = true
                }
            }

            Divider()

            Button("归档项目") {
                store.archiveProject(project.id)
            }
            Button("移入最近删除", role: .destructive) {
                store.softDeleteProject(project.id)
            }
        }
    }

    private var newProjectPopoverContent: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("新建项目")
                .font(.system(size: 13.5, weight: .bold))
                .foregroundStyle(DS.inkPrimary)

            TextField("项目名称（如：制作微信小游戏）", text: $newProjectName)
                .textFieldStyle(.plain)
                .font(.system(size: 13))
                .padding(.horizontal, 10)
                .padding(.vertical, 8)
                .background(RoundedRectangle(cornerRadius: 8).fill(DS.surfaceMuted))
                .onSubmit(createNewProject)

            // Category Selection
            VStack(alignment: .leading, spacing: 6) {
                Text("所属分类（可选）")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(DS.inkTertiary)

                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        categoryChoiceChip(title: "未分类", value: "")
                        ForEach(store.availableProjectCategories, id: \.self) { cat in
                            categoryChoiceChip(title: cat, value: cat)
                        }
                    }
                }

                HStack(spacing: 6) {
                    TextField("或输入新分类名…", text: $customCategoryDraft)
                        .textFieldStyle(.plain)
                        .font(.system(size: 11.5))
                        .padding(.horizontal, 8)
                        .padding(.vertical, 5)
                        .background(RoundedRectangle(cornerRadius: 7).fill(DS.surfaceMuted))
                        .onSubmit {
                            let c = customCategoryDraft.trimmingCharacters(in: .whitespacesAndNewlines)
                            if !c.isEmpty {
                                store.addProjectCategory(c)
                                newProjectCategory = c
                                customCategoryDraft = ""
                            }
                        }
                    if !customCategoryDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        Button("添加") {
                            let c = customCategoryDraft.trimmingCharacters(in: .whitespacesAndNewlines)
                            if !c.isEmpty {
                                store.addProjectCategory(c)
                                newProjectCategory = c
                                customCategoryDraft = ""
                            }
                        }
                        .buttonStyle(PillActionButtonStyle(foreground: DS.accent, background: DS.accentSoft, border: .clear))
                    }
                }
            }

            HStack(spacing: 8) {
                ForEach(ProjectColor.allCases) { color in
                    Circle()
                        .fill(color.color)
                        .frame(width: 20, height: 20)
                        .overlay(
                            Circle()
                                .strokeBorder(.white, lineWidth: newProjectColor == color ? 2.5 : 0)
                        )
                        .shadow(color: color.color.opacity(newProjectColor == color ? 0.5 : 0), radius: 4)
                        .pointingHand()
                        .onTapGesture { newProjectColor = color }
                }
            }

            HStack {
                Spacer()
                Button("创建并进入看板", action: createNewProject)
                    .buttonStyle(PillActionButtonStyle(foreground: .white, background: DS.accent, border: .clear))
                    .disabled(newProjectName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
        .padding(14)
        .frame(width: 280)
    }

    private func categoryChoiceChip(title: String, value: String) -> some View {
        let selected = newProjectCategory == value
        return Button {
            withAnimation(DS.springSnappy) {
                newProjectCategory = value
            }
        } label: {
            Text(title)
                .font(.system(size: 11, weight: selected ? .semibold : .medium))
                .foregroundStyle(selected ? DS.accent : DS.inkSecondary)
                .padding(.horizontal, 9)
                .padding(.vertical, 4)
                .background(Capsule().fill(selected ? DS.accentSoft : DS.surfaceMuted))
                .overlay(Capsule().strokeBorder(selected ? DS.accent.opacity(0.4) : DS.borderSubtle, lineWidth: 1))
        }
        .buttonStyle(.plain)
        .pointingHand()
    }

    private func createNewProject() {
        let name = newProjectName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return }
        let pendingCat = customCategoryDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        let chosenCategory = !pendingCat.isEmpty ? pendingCat : newProjectCategory
        _ = store.createProject(name: name, category: chosenCategory, color: newProjectColor)
        newProjectName = ""
        newProjectCategory = ""
        customCategoryDraft = ""
        showNewProjectPopover = false
    }

    // MARK: - Main Content Switcher

    @ViewBuilder
    private var mainContent: some View {
        switch store.selectedDestination {
        case .dashboard:
            DashboardView()
        case .ideas:
            IdeasView()
        case .documents:
            DocumentsView()
        case .extensions:
            ExtensionsView()
        case .archived:
            ArchivedProjectsView()
        case .trash:
            TrashView()
        case .settings:
            SettingsView()
        case .project(let id):
            ProjectBoardView(projectId: id)
        }
    }
}
