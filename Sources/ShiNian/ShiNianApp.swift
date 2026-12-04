import SwiftUI
import AppKit

// MARK: - Native macOS Window Styling & App Entry

final class AppDelegate: NSObject, NSApplicationDelegate {
    private var didConfigureWindow = false
    private var isFinishingQuitBackup = false

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)

        MainActor.assumeIsolated {
            let store = AppStore.shared
            let ai = AIEngine.shared

            GlobalOverlayController.shared.bind(store: store, ai: ai)
            GlobalSelectionBubbleController.shared.bind(store: store, ai: ai)
            GlobalHotkeyManager.shared.onToggleAI = {
                GlobalOverlayController.shared.toggleGlobalAI()
            }
            GlobalHotkeyManager.shared.onToggleQuickCapture = {
                GlobalOverlayController.shared.toggleGlobalQuickCapture()
            }
            GlobalHotkeyManager.shared.onTriggerScreenshot = {
                ExtensionManager.shared.triggerGlobalScreenshot(in: store)
            }
            GlobalHotkeyManager.shared.onTriggerScreenRecord = {
                ExtensionManager.shared.triggerGlobalScreenRecord(in: store)
            }
            GlobalHotkeyManager.shared.onTriggerClipboard = {
                ExtensionManager.shared.triggerGlobalClipboard(in: store)
            }
            GlobalHotkeyManager.shared.onTriggerSelectionAI = {
                GlobalOverlayController.shared.triggerGlobalSelectionAI()
            }
            GlobalHotkeyManager.shared.onTriggerBackupNow = {
                store.triggerQuickBackupFromShortcut()
            }
            _ = store.syncGlobalHotkeys()
            store.startBackupScheduler()
            store.startProjectDocAutoSync()
            store.syncProjectDocuments()
            FollowUpNotificationManager.shared.syncNotifications(for: store)
            ExtensionManager.shared.bind(store: store)
            AppUpdateManager.shared.scheduleLaunchCheckIfNeeded(store: store)
        }

        DispatchQueue.main.async {
            guard !self.didConfigureWindow, let window = NSApp.windows.first else { return }
            self.didConfigureWindow = true
            window.titleVisibility = .hidden
            window.titlebarAppearsTransparent = true
            // Disable full-window background drag so 3-finger trackpad gestures never drag the window
            window.isMovableByWindowBackground = false
            window.setContentSize(NSSize(width: 1120, height: 700))
            window.center()
        }
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        let isUpdateRestart = MainActor.assumeIsolated { AppUpdateManager.shared.isApplyingUpdateRestart }
        if isUpdateRestart {
            return .terminateNow
        }
        guard !isFinishingQuitBackup else { return .terminateLater }
        let needsQuitBackup = MainActor.assumeIsolated { () -> Bool in
            let store = AppStore.shared
            store.syncProjectDocuments()
            store.saveToDisk(immediate: true)
            store.saveSecretsToDisk(immediate: true)
            return store.shouldPerformQuitBackup
        }
        guard needsQuitBackup else { return .terminateNow }

        isFinishingQuitBackup = true
        Task { @MainActor in
            let store = AppStore.shared
            let timeoutNs: UInt64 = store.settings.backupProvider == .localFolder
                ? 3_500_000_000
                : 6_500_000_000

            await withTaskGroup(of: Void.self) { group in
                group.addTask { @MainActor in
                    _ = await store.performBackupBeforeQuitIfNeeded()
                }
                group.addTask {
                    try? await Task.sleep(nanoseconds: timeoutNs)
                }
                _ = await group.next()
                group.cancelAll()
            }
            sender.reply(toApplicationShouldTerminate: true)
        }
        return .terminateLater
    }

    func applicationWillTerminate(_ notification: Notification) {
        MainActor.assumeIsolated {
            GlobalHotkeyManager.shared.unregisterAll()
            AppStore.shared.stopBackupScheduler()
            AppStore.shared.stopProjectDocAutoSync()
            AppStore.shared.saveToDisk(immediate: true)
            AppStore.shared.saveSecretsToDisk(immediate: true)
        }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        true
    }
}

public enum LoomaEntryPoint {
    public static func run() {
        let args = CommandLine.arguments
        if let idx = args.firstIndex(of: "--render-previews"), idx + 1 < args.count {
            let outputDir = args[idx + 1]
            MainActor.assumeIsolated {
                PreviewSnapshotExporter.exportAll(to: outputDir)
            }
            return
        }
        LoomaApp.main()
    }
}

/// IMPORTANT: LoomaApp holds NO @StateObject / @ObservedObject so WindowGroup NEVER re-evaluates
/// when store or AI updates — completely eliminating window jumping & view flicker!
struct LoomaApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) var appDelegate

    var body: some Scene {
        WindowGroup("拾光 · Looma") {
            MainShellView()
                .environmentObject(AppStore.shared)
                .environmentObject(AIEngine.shared)
                .frame(minWidth: 880, minHeight: 560)
        }
        .defaultSize(width: 1120, height: 700)
        .windowStyle(.hiddenTitleBar)
        .commands {
            CommandGroup(replacing: .appInfo) {
                Button("关于 拾光 · Looma") {
                    Task { @MainActor in
                        withAnimation(DS.springSnappy) {
                            AppStore.shared.selectedSettingsTab = "about"
                            AppStore.shared.selectedDestination = .settings
                        }
                        NSApp.activate(ignoringOtherApps: true)
                    }
                }

                Button("检查更新…") {
                    Task { @MainActor in
                        withAnimation(DS.springSnappy) {
                            AppStore.shared.selectedSettingsTab = "about"
                            AppStore.shared.selectedDestination = .settings
                        }
                        NSApp.activate(ignoringOtherApps: true)
                        await AppUpdateManager.shared.checkForUpdates(store: AppStore.shared, manual: true)
                    }
                }
            }

            CommandGroup(replacing: .appSettings) {
                Button("设置…") {
                    Task { @MainActor in
                        withAnimation(DS.springSnappy) {
                            AppStore.shared.selectedDestination = .settings
                        }
                        NSApp.activate(ignoringOtherApps: true)
                    }
                }
                .keyboardShortcut(",", modifiers: [.command])
            }

            CommandMenu("快速操作") {
                Button("快速跳转项目 / 文档 / 页面") {
                    Task { @MainActor in
                        withAnimation(DS.springSnappy) {
                            AppStore.shared.isQuickSwitcherOpen.toggle()
                        }
                        NSApp.activate(ignoringOtherApps: true)
                    }
                }
                .keyboardShortcut("k", modifiers: [.command])

                Divider()

                Button("全局唤起 / 关闭 AI 副驾") {
                    Task { @MainActor in
                        GlobalOverlayController.shared.toggleGlobalAI()
                    }
                }

                Button("全局快速记录想法") {
                    Task { @MainActor in
                        GlobalOverlayController.shared.toggleGlobalQuickCapture()
                    }
                }

                Button("安全中止 AI 任务") {
                    Task { @MainActor in
                        AIEngine.shared.stopExecution(store: AppStore.shared)
                    }
                }
                .keyboardShortcut(".", modifiers: [.command])

                Divider()

                Button("立即云备份快照") {
                    Task { @MainActor in
                        AppStore.shared.triggerQuickBackupFromShortcut()
                    }
                }
                .keyboardShortcut("b", modifiers: [.command, .option])

                Button("原子撤销上次变更") {
                    Task { @MainActor in
                        AppStore.shared.rollbackTransaction()
                    }
                }
                .keyboardShortcut("z", modifiers: [.command, .shift])

                Button("切换侧边栏") {
                    Task { @MainActor in
                        withAnimation(DS.springFluid) {
                            AppStore.shared.isSidebarCollapsed.toggle()
                        }
                    }
                }
                .keyboardShortcut("s", modifiers: [.command, .control])
            }
        }
    }
}

// MARK: - Headless Retina Snapshot Exporter for Visual QA (Zero External Dependencies)

@MainActor
enum PreviewSnapshotExporter {
    static func exportAll(to dirPath: String) {
        let _ = NSApplication.shared
        let outDir = URL(fileURLWithPath: dirPath, isDirectory: true)
        try? FileManager.default.createDirectory(at: outDir, withIntermediateDirectories: true)

        let tempDB = outDir.appendingPathComponent(".temp_preview_db.json")
        try? FileManager.default.removeItem(at: tempDB)

        let store = AppStore(useSeedIfEmpty: true, customStorageURL: tempDB)
        let ai = AIEngine()

        // Seed 2 extra active projects so Dashboard clearly shows:
        // 1 pinned older project staying #1 + 2 newest added unpinned projects + 2 folded older projects!
        let older1 = Project(
            name: "周末播客剪辑工具链",
            summary: "批量去静音与自动字幕工作流",
            resumeNote: "待补测 Whisper 本地模型转写速度。",
            category: "独立开发",
            color: .teal,
            icon: "waveform",
            isPinned: false,
            createdAt: Date().addingTimeInterval(-86400 * 14)
        )
        let brandNew = Project(
            name: "Mac 菜单栏番茄钟微应用",
            summary: "刚刚新建的最新项目，应在置顶项目之后第一位展示",
            resumeNote: "刚创建完成，准备拆出第一批 3 个 MVP 任务。",
            category: "工作",
            color: .coral,
            icon: "timer",
            isPinned: false,
            createdAt: Date().addingTimeInterval(120)
        )
        let workProj2 = Project(
            name: "设计系统组件升级",
            summary: "统一团队按钮、卡片与暗黑模式 Token。",
            resumeNote: "已完成色彩映射，下一步同步给前端评审。",
            category: "工作",
            color: .violet,
            icon: "paintbrush.fill",
            isPinned: false,
            createdAt: Date().addingTimeInterval(-86400 * 3)
        )
        let uncatProj = Project(
            name: "年度阅读与书摘整理",
            summary: "整理今年读过的 12 本好书笔记。",
            resumeNote: "待补充下半年的书单清单。",
            category: "",
            color: .emerald,
            icon: "book.closed",
            isPinned: false,
            createdAt: Date().addingTimeInterval(-86400 * 6)
        )
        let archivedDemo1 = Project(
            name: "2026 春季个人摄影集排版",
            summary: "完成 48 张胶片扫图校色、排版与线下精装印制。",
            resumeNote: "已验收完样书并交付全部成片，安心归档留存。",
            category: "生活",
            color: .violet,
            icon: "camera.aperture",
            isPinned: false,
            isArchived: true,
            createdAt: Date().addingTimeInterval(-86400 * 35),
            updatedAt: Date().addingTimeInterval(-86400 * 5)
        )
        let archivedDemo2 = Project(
            name: "家庭路由 OpenWrt 透明代理重构",
            summary: "完成双 WAN 容灾与规则分流自动化脚本。",
            resumeNote: "稳定运行超过 30 天无掉线，配置已备份到文档库。",
            category: "生活",
            color: .emerald,
            icon: "wifi.router.fill",
            isPinned: false,
            isArchived: true,
            createdAt: Date().addingTimeInterval(-86400 * 50),
            updatedAt: Date().addingTimeInterval(-86400 * 12)
        )
        store.projects.append(contentsOf: [older1, brandNew, workProj2, uncatProj, archivedDemo1, archivedDemo2])

        // Seed sample fetched models, 1 protected temp draft, and 2 saved sessions for dock previews
        let sampleModels = ["deepseek-reasoner", "deepseek-chat", "claude-sonnet-4-20250514", "gpt-4.1", "o4-mini", "gemini-2.5-pro"]
        store.fetchedAIModels = sampleModels
        store.settings.cachedFetchedModels = sampleModels
        store.settings.aiModelName = "deepseek-reasoner"
        store.settings.aiThinkingEffort = .high
        store.settings.tempAIDrafts = [
            TempAIDraft(
                title: "帮我拆解微信小游戏提审前的 3 个风险点",
                createdAt: Date().addingTimeInterval(-1800),
                messages: [
                    AIMessage(role: .user, content: "帮我拆解微信小游戏提审前的 3 个风险点"),
                    AIMessage(role: .assistant, content: "1. 软著与类目资质校验\n2. 支付与防沉迷文案合规\n3. 首包体积 ≤ 4MB 限制")
                ]
            )
        ]

        // 1. Liquid Frosted-Glass Light Dock with Ambient Halo + Specular Bevel
        store.settings.appearance = .light
        store.settings.dockGlassMaterial = .liquidGlass
        store.settings.dockGlassTintOpacity = 0.34
        store.settings.dockAmbientHalo = true
        store.settings.dockHaloIntensity = 0.80
        if let firstProj = store.activeProjects.first {
            store.selectedDestination = .project(firstProj.id)
        }
        ai.panelMode = .quickCommand
        ai.isDockPresented = true
        ai.cavity = .none
        ai.activeSessionId = nil
        ai.tempMessages = []
        render(view: MainShellView(previewInlineBottomAI: true).environmentObject(store).environmentObject(ai),
               to: outDir.appendingPathComponent("01_dock_liquid_glass_light.png"),
               appearance: .aqua)

        // 2. Crystal Dark Liquid-Glass Dock (Expanded Chat w/ Cleaned Markdown, CJK Bold & Table!)
        store.settings.dockGlassMaterial = .crystalDark
        store.settings.dockGlassTintOpacity = 0.44
        ai.cavity = .chat
        ai.phase = .thinking(step: "实时流式输出中…")
        ai.tempMessages = [
            AIMessage(role: .user, content: "帮我梳理下「个人独立博客改版」今天的下一步", mentionNames: ["@个人独立博客改版"]),
            AIMessage(
                role: .assistant,
                content: """
                ### 建议优先推进这两步
                > 已读取 `@个人独立博客改版` 的 3 条任务卡与最新接续备注。

                | 任务项 | 当前状态 | 今日建议 |
                | --- | --- | --- |
                | **「域名 DNS 与 HTTPS」** | 等待中 · 今日到期 | 先在 Cloudflare 核查证书签发<br>确认后立即切主站 |
                | **「RSS 全文与归档」** | 进行中 | 跑完中文摘要转义单测后合并 |

                #### 补充提醒
                - 已自动过滤模型控制符与动作 JSON，确保对话排版始终清爽
                ```looma-action
                {"type":"add_idea","content":"never-show-raw-json"}
                """,
                reasoningContent: "检查挂载项目「个人独立博客改版」，发现有 1 条今日待跟进与 1 条进行中任务。",
                isStreaming: true,
                modelName: "deepseek-reasoner",
                effortLabel: "思考·深度"
            )
        ]
        render(view: MainShellView(previewInlineBottomAI: true).environmentObject(store).environmentObject(ai),
               to: outDir.appendingPathComponent("02_dock_crystal_dark_glass.png"),
               appearance: .aqua)

        // 3. New Settings -> 「浮窗与特效」 Live Studio Preview
        store.settings.dockGlassMaterial = .liquidGlass
        store.settings.dockGlassTintOpacity = 0.34
        store.selectedDestination = .settings
        store.selectedSettingsTab = "dockEffects"
        render(view: MainShellView(previewInlineBottomAI: false).environmentObject(store).environmentObject(ai),
               to: outDir.appendingPathComponent("03_settings_dock_effects.png"),
               appearance: .aqua)

        // 4. Dedicated 「已归档项目」 View
        store.selectedDestination = .archived
        render(view: MainShellView(previewInlineBottomAI: false).environmentObject(store).environmentObject(ai),
               to: outDir.appendingPathComponent("04_archived_projects.png"),
               appearance: .aqua)

        // 5. Dashboard with Decluttered Sidebar (Light)
        store.settings.appearance = .light
        store.selectedDestination = .dashboard
        render(view: MainShellView(previewInlineBottomAI: false).environmentObject(store).environmentObject(ai),
               to: outDir.appendingPathComponent("05_dashboard_sidebar_light.png"),
               appearance: .aqua)

        // 6. Dedicated 「关于」 Page in Settings (Light)
        store.settings.appearance = .light
        store.selectedDestination = .settings
        store.selectedSettingsTab = "about"
        render(view: MainShellView(previewInlineBottomAI: false).environmentObject(store).environmentObject(ai),
               to: outDir.appendingPathComponent("06_settings_about_light.png"),
               appearance: .aqua)

        // 7. Dedicated 「关于」 Page & Sidebar (Dark)
        store.settings.appearance = .dark
        store.selectedDestination = .settings
        store.selectedSettingsTab = "about"
        render(view: MainShellView(previewInlineBottomAI: false).environmentObject(store).environmentObject(ai),
               to: outDir.appendingPathComponent("07_settings_about_dark.png"),
               appearance: .darkAqua)

        // 8. Settings -> 「项目与看板」 Category Manager (Light)
        store.settings.appearance = .light
        store.selectedDestination = .settings
        store.selectedSettingsTab = "board"
        render(view: MainShellView(previewInlineBottomAI: false).environmentObject(store).environmentObject(ai),
               to: outDir.appendingPathComponent("08_settings_categories.png"),
               appearance: .aqua)

        // 9. Global ⌘K Quick Switcher Overlay (includes Built-in + Sample Extension commands!)
        _ = ExtensionManager.shared.createSampleExtension(in: store)
        store.selectedDestination = .dashboard
        store.isQuickSwitcherOpen = true
        render(view: MainShellView(previewInlineBottomAI: false).environmentObject(store).environmentObject(ai),
               to: outDir.appendingPathComponent("09_quick_switcher.png"),
               appearance: .aqua)
        store.isQuickSwitcherOpen = false

        // 12. Dedicated Sidebar 「扩展库」 Page with 「更多项」 Expanded + Sample MCP Server (Light & Dark)
        store.settings.mcpServers = [
            MCPServerConfig(
                name: "filesystem",
                transport: .stdio,
                command: "npx",
                args: ["-y", "@modelcontextprotocol/server-filesystem", "~/Documents"],
                isEnabled: true,
                cachedTools: [
                    MCPToolDescriptor(name: "read_file", description: "读取本地文本文件", inputSchemaSummary: "path*:string"),
                    MCPToolDescriptor(name: "list_directory", description: "列出目录内容", inputSchemaSummary: "path*:string"),
                    MCPToolDescriptor(name: "search_files", description: "按关键字搜索文件", inputSchemaSummary: "path*:string, pattern*:string")
                ],
                lastSyncedAt: Date()
            )
        ]
        store.settings.appearance = .light
        store.settings.isSidebarMoreExpanded = true
        store.selectedDestination = .extensions
        render(view: MainShellView(previewInlineBottomAI: false).environmentObject(store).environmentObject(ai),
               to: outDir.appendingPathComponent("12_sidebar_more_expanded_extensions_light.png"),
               appearance: .aqua)

        store.settings.appearance = .dark
        store.selectedDestination = .extensions
        render(view: MainShellView(previewInlineBottomAI: false).environmentObject(store).environmentObject(ai),
               to: outDir.appendingPathComponent("13_sidebar_more_expanded_extensions_dark.png"),
               appearance: .darkAqua)

        // 13b & 13c. Tabbed Extensions Hub -> 「外部扩展」 & 「MCP 服务」 direct preview
        store.settings.appearance = .light
        render(view: ExtensionsView(initialTab: .external).environmentObject(store),
               to: outDir.appendingPathComponent("13b_extensions_tab_external_light.png"),
               appearance: .aqua)
        render(view: ExtensionsView(initialTab: .mcp).environmentObject(store),
               to: outDir.appendingPathComponent("13c_extensions_tab_mcp_light.png"),
               appearance: .aqua)

        // 14. Settings -> 「通用与仪表盘」 showing 「左侧菜单栏外显设置」
        store.settings.appearance = .light
        store.settings.isSidebarMoreExpanded = false
        store.selectedDestination = .settings
        store.selectedSettingsTab = "general"
        render(view: MainShellView(previewInlineBottomAI: false).environmentObject(store).environmentObject(ai),
               to: outDir.appendingPathComponent("14_settings_general_sidebar_toggles.png"),
               appearance: .aqua)

        // 15. Settings -> 「快捷键与提醒」 showing all 5 Global Hotkeys
        store.selectedSettingsTab = "shortcuts"
        render(view: MainShellView(previewInlineBottomAI: false).environmentObject(store).environmentObject(ai),
               to: outDir.appendingPathComponent("15_settings_shortcuts_v140.png"),
               appearance: .aqua)

        // 16. Native Screenshot Annotator Window Preview (using rendered Dashboard as captured screenshot!)
        let dashShotURL = outDir.appendingPathComponent("05_dashboard_sidebar_light.png")
        if let sampleNS = NSImage(contentsOf: dashShotURL),
           let tiff = sampleNS.tiffRepresentation,
           let rep = NSBitmapImageRep(data: tiff),
           let sampleCG = rep.cgImage {
            let sampleAnnotations: [ScreenshotAnnotation] = [
                ScreenshotAnnotation(kind: .rectangle(start: CGPoint(x: 0.23, y: 0.27), end: CGPoint(x: 0.71, y: 0.54)), color: .crimson, stroke: .medium),
                ScreenshotAnnotation(kind: .ellipse(start: CGPoint(x: 0.74, y: 0.27), end: CGPoint(x: 0.97, y: 0.43)), color: .emerald, stroke: .medium),
                ScreenshotAnnotation(kind: .arrow(start: CGPoint(x: 0.56, y: 0.67), end: CGPoint(x: 0.47, y: 0.55)), color: .amber, stroke: .bold),
                ScreenshotAnnotation(kind: .mosaic(start: CGPoint(x: 0.26, y: 0.72), end: CGPoint(x: 0.58, y: 0.80)), color: .ink, stroke: .medium),
                ScreenshotAnnotation(kind: .text(origin: CGPoint(x: 0.56, y: 0.66), content: "优先跟进这两项"), color: .crimson, stroke: .medium)
            ]
            render(
                view: ScreenshotAnnotatorView(
                    image: sampleNS,
                    cgImage: sampleCG,
                    defaultSaveDirDisplay: "~/Documents/Looma/assets/screenshots",
                    initialAnnotations: sampleAnnotations,
                    onFinish: { _, _ in }
                ),
                to: outDir.appendingPathComponent("16_screenshot_annotator_studio.png"),
                appearance: .aqua
            )

            // 17. Brand-new In-Place Locked Fullscreen Screenshot Overlay (WeChat / Snipaste style!)
            let liveSession = LiveCaptureSessionState(
                fullCGImage: sampleCG,
                overlaySize: CGSize(width: 1120, height: 700),
                backingScale: 2.0,
                initialSelectionRect: CGRect(x: 248, y: 124, width: 616, height: 372),
                initialLocked: true,
                initialTool: .rectangle,
                initialAnnotations: [
                    ScreenshotAnnotation(kind: .rectangle(start: CGPoint(x: 0.05, y: 0.14), end: CGPoint(x: 0.62, y: 0.56)), color: .crimson, stroke: .medium),
                    ScreenshotAnnotation(kind: .arrow(start: CGPoint(x: 0.78, y: 0.72), end: CGPoint(x: 0.64, y: 0.54)), color: .amber, stroke: .bold),
                    ScreenshotAnnotation(kind: .mosaic(start: CGPoint(x: 0.06, y: 0.74), end: CGPoint(x: 0.42, y: 0.88)), color: .ink, stroke: .medium),
                    ScreenshotAnnotation(kind: .text(origin: CGPoint(x: 0.68, y: 0.72), content: "原地锁定标注"), color: .crimson, stroke: .medium)
                ]
            )
            render(
                view: LiveScreenCaptureOverlayView(session: liveSession),
                to: outDir.appendingPathComponent("17_inplace_locked_screenshot_overlay.png"),
                appearance: .aqua
            )

            // 18. Native Tutorial Screen Recorder Setup Overlay (Region / App Window / Full Screen)
            let recSetupState = RecorderSetupState(
                fullCGImage: sampleCG,
                overlaySize: CGSize(width: 1120, height: 700),
                availableWindows: [
                    SelectableCaptureWindow(id: 101, appName: "拾光 · Looma", windowTitle: "仪表盘工作区", overlayRect: CGRect(x: 226, y: 88, width: 860, height: 530)),
                    SelectableCaptureWindow(id: 102, appName: "Safari", windowTitle: "Cloudflare DNS 控制台", overlayRect: CGRect(x: 120, y: 72, width: 820, height: 540)),
                    SelectableCaptureWindow(id: 103, appName: "Terminal", windowTitle: "swift test — zsh", overlayRect: CGRect(x: 260, y: 120, width: 640, height: 420))
                ],
                initialMode: .window,
                initialSelectionRect: CGRect(x: 226, y: 88, width: 860, height: 510),
                initialLocked: true
            )
            recSetupState.selectedWindowId = 101
            render(
                view: RecorderSetupOverlayView(state: recSetupState),
                to: outDir.appendingPathComponent("18_tutorial_recorder_setup.png"),
                appearance: .aqua
            )

            // 19. Live Tutorial Recording Canvas + Highlighter/Pen/Arrow + Floating Excluded Control Bar
            let liveRecState = LiveTutorialRecordingState(
                targetSummary: "拾光 · Looma · 仪表盘工作区",
                canvasSize: CGSize(width: 1120, height: 700),
                initialTool: .highlighter,
                initialStrokes: [
                    TutorialStroke(
                        kind: .freehand(
                            points: [
                                CGPoint(x: 268, y: 215), CGPoint(x: 340, y: 213), CGPoint(x: 430, y: 215), CGPoint(x: 520, y: 214)
                            ],
                            isHighlighter: true
                        ),
                        color: .amber,
                        stroke: .bold
                    ),
                    TutorialStroke(
                        kind: .rectangle(start: CGPoint(x: 256, y: 280), end: CGPoint(x: 780, y: 392)),
                        color: .crimson,
                        stroke: .medium
                    ),
                    TutorialStroke(
                        kind: .arrow(start: CGPoint(x: 690, y: 492), end: CGPoint(x: 590, y: 400)),
                        color: .emerald,
                        stroke: .bold
                    )
                ],
                initialElapsedSeconds: 27
            )
            render(
                view: ZStack(alignment: .bottom) {
                    Image(nsImage: sampleNS)
                        .resizable()
                        .frame(width: 1120, height: 700)
                    TutorialDrawingCanvasView(state: liveRecState)
                        .frame(width: 1120, height: 700)
                    LiveRecordingControlBarView(state: liveRecState)
                        .padding(.bottom, 22)
                },
                to: outDir.appendingPathComponent("19_tutorial_recorder_live_canvas.png"),
                appearance: .aqua
            )
        }

        // 10. Dashboard with Empty Ideas & Empty Documents (Right Column Placeholders!)
        let emptyRightDir = outDir.appendingPathComponent(".temp_empty_right_ws", isDirectory: true)
        try? FileManager.default.removeItem(at: emptyRightDir)
        let emptyIdeasDocsStore = AppStore(useSeedIfEmpty: true, customStorageURL: emptyRightDir.appendingPathComponent("database.json"))
        emptyIdeasDocsStore.ideas = []
        emptyIdeasDocsStore.documents = []
        emptyIdeasDocsStore.selectedDestination = .dashboard
        render(view: MainShellView(previewInlineBottomAI: false).environmentObject(emptyIdeasDocsStore).environmentObject(ai),
               to: outDir.appendingPathComponent("10_dashboard_empty_ideas_docs_light.png"),
               appearance: .aqua)

        // 11. Completely Empty Workspace Dashboard (Dark Mode!)
        let fullyEmptyDir = outDir.appendingPathComponent(".temp_fully_empty_ws", isDirectory: true)
        try? FileManager.default.removeItem(at: fullyEmptyDir)
        let fullyEmptyStore = AppStore(useSeedIfEmpty: false, customStorageURL: fullyEmptyDir.appendingPathComponent("database.json"))
        fullyEmptyStore.settings.appearance = .dark
        fullyEmptyStore.selectedDestination = .dashboard
        render(view: MainShellView(previewInlineBottomAI: false).environmentObject(fullyEmptyStore).environmentObject(ai),
               to: outDir.appendingPathComponent("11_dashboard_fully_empty_dark.png"),
               appearance: .darkAqua)

        try? FileManager.default.removeItem(at: emptyRightDir)
        try? FileManager.default.removeItem(at: fullyEmptyDir)
        try? FileManager.default.removeItem(at: tempDB)
        print("Exported all visual QA previews to \(dirPath)")
    }

    private static func render<V: View>(view: V, to url: URL, appearance: NSAppearance.Name) {
        let size = NSSize(width: 1120, height: 700)
        let framed = view
            .frame(width: size.width, height: size.height)
            .environment(\.colorScheme, appearance == .darkAqua ? .dark : .light)

        let window = NSWindow(
            contentRect: NSRect(origin: NSPoint(x: -5000, y: -5000), size: size),
            styleMask: [.titled, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        window.appearance = NSAppearance(named: appearance)
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.isReleasedWhenClosed = false

        let hosting = NSHostingView(rootView: framed)
        hosting.frame = NSRect(origin: .zero, size: size)
        window.contentView = hosting
        window.orderBack(nil)
        window.displayIfNeeded()

        RunLoop.current.run(until: Date().addingTimeInterval(0.16))
        hosting.layoutSubtreeIfNeeded()
        window.displayIfNeeded()

        let scale: CGFloat = 2.0
        guard let rep = NSBitmapImageRep(
            bitmapDataPlanes: nil,
            pixelsWide: Int(size.width * scale),
            pixelsHigh: Int(size.height * scale),
            bitsPerSample: 8,
            samplesPerPixel: 4,
            hasAlpha: true,
            isPlanar: false,
            colorSpaceName: .deviceRGB,
            bytesPerRow: 0,
            bitsPerPixel: 0
        ) else {
            window.close()
            return
        }
        rep.size = size
        hosting.cacheDisplay(in: hosting.bounds, to: rep)

        if let pngData = rep.representation(using: .png, properties: [:]) {
            try? pngData.write(to: url)
        }
        window.close()
    }
}
