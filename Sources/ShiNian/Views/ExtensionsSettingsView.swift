import SwiftUI
import AppKit

enum ExtensionsHubTab: String, CaseIterable, Identifiable {
    case builtIn
    case external
    case mcp
    case logs

    var id: String { rawValue }

    var label: String {
        switch self {
        case .builtIn: return "内置模块"
        case .external: return "外部扩展"
        case .mcp: return "MCP 服务"
        case .logs: return "运行记录"
        }
    }

    var icon: String {
        switch self {
        case .builtIn: return "square.grid.2x2"
        case .external: return "shippingbox"
        case .mcp: return "server.rack"
        case .logs: return "terminal"
        }
    }
}

struct ExtensionsSettingsView: View {
    @EnvironmentObject var store: AppStore
    @ObservedObject private var extensions = ExtensionManager.shared
    @ObservedObject private var mcp = MCPClientManager.shared

    var showOverviewHeading: Bool = true
    @State private var activeTab: ExtensionsHubTab

    private enum ExternalFilter: String, CaseIterable, Identifiable {
        case all = "全部"
        case enabled = "已启用"
        case disabled = "已停用"
        var id: String { rawValue }
    }

    @State private var statusBanner: (ok: Bool, message: String)? = nil
    @State private var inputPromptKey: String? = nil
    @State private var commandInputText: String = ""

    // External extensions search & status filter
    @State private var externalSearch: String = ""
    @State private var externalFilter: ExternalFilter = .all

    // MCP search & inline editor / JSON importer states
    @State private var mcpSearch: String = ""
    @State private var showAddMCPForm: Bool = false
    @State private var showImportMCPJSON: Bool = false
    @State private var draftMCPName: String = ""
    @State private var draftMCPTransport: MCPTransportKind = .stdio
    @State private var draftMCPCommand: String = "npx"
    @State private var draftMCPArgs: String = ""
    @State private var draftMCPEndpoint: String = ""
    @State private var draftMCPAuthHeader: String = ""
    @State private var importMCPJSONText: String = ""

    init(showOverviewHeading: Bool = true, initialTab: ExtensionsHubTab = .builtIn) {
        self.showOverviewHeading = showOverviewHeading
        _activeTab = State(initialValue: initialTab)
    }

    private var filteredExternalExtensions: [LoadedExtension] {
        let q = externalSearch.trimmingCharacters(in: .whitespacesAndNewlines)
        return extensions.externalExtensions.filter { ext in
            let isOn = extensions.isEnabled(ext, in: store)
            switch externalFilter {
            case .all: break
            case .enabled: if !isOn { return false }
            case .disabled: if isOn { return false }
            }
            if q.isEmpty { return true }
            if ext.manifest.name.localizedCaseInsensitiveContains(q) { return true }
            if ext.manifest.description.localizedCaseInsensitiveContains(q) { return true }
            if ext.manifest.author.localizedCaseInsensitiveContains(q) { return true }
            return ext.manifest.commands.contains {
                $0.title.localizedCaseInsensitiveContains(q) || $0.subtitle.localizedCaseInsensitiveContains(q)
            }
        }
    }

    private var filteredMCPServers: [MCPServerConfig] {
        let q = mcpSearch.trimmingCharacters(in: .whitespacesAndNewlines)
        return store.settings.mcpServers.filter { srv in
            if q.isEmpty { return true }
            if srv.name.localizedCaseInsensitiveContains(q) { return true }
            if srv.connectionSummary.localizedCaseInsensitiveContains(q) { return true }
            return srv.cachedTools.contains {
                $0.name.localizedCaseInsensitiveContains(q) || $0.description.localizedCaseInsensitiveContains(q)
            }
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            // 1. Clean 4-Tab Segmented Switcher (Always pinned at top — zero scrolling to jump to MCP / Logs!)
            hubTabBar

            // 2. Dismissible Feedback Banner
            if let banner = statusBanner {
                statusBannerStrip(banner)
            }

            // 3. Active Tab Content
            switch activeTab {
            case .builtIn:
                builtInTabContent
            case .external:
                externalTabContent
            case .mcp:
                mcpTabContent
            case .logs:
                logsTabContent
            }
        }
        .onAppear {
            extensions.refreshScreenCapturePermission()
            extensions.reloadExternalExtensions(from: store.extensionsDirectoryURL)
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            extensions.refreshScreenCapturePermission()
        }
    }

    // MARK: - Top 4-Tab Segmented Bar (Matches SettingsView Craft Aesthetic)

    private var hubTabBar: some View {
        HStack(spacing: 4) {
            ForEach(ExtensionsHubTab.allCases) { tab in
                let selected = activeTab == tab
                let count = badgeCount(for: tab)

                Button {
                    withAnimation(DS.springSnappy) {
                        activeTab = tab
                    }
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: tab.icon)
                            .font(.system(size: 11.5, weight: .semibold))
                        Text(tab.label)
                            .font(.system(size: 12, weight: selected ? .semibold : .medium))
                        Text("\(count)")
                            .font(.system(size: 10, weight: .bold, design: .monospaced))
                            .foregroundStyle(selected ? DS.accent : DS.inkTertiary)
                            .padding(.horizontal, 5.5)
                            .padding(.vertical, 1)
                            .background(
                                Capsule().fill(selected ? DS.accentSoft : DS.surface.opacity(0.65))
                            )
                    }
                    .foregroundStyle(selected ? DS.inkPrimary : DS.inkSecondary)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 7)
                    .background(
                        RoundedRectangle(cornerRadius: 8.5, style: .continuous)
                            .fill(selected ? DS.surface : Color.clear)
                            .shadow(color: selected ? Color.black.opacity(0.06) : .clear, radius: 3, y: 1)
                    )
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .pointingHand()
            }

            Spacer(minLength: 4)
        }
        .padding(4)
        .background(
            RoundedRectangle(cornerRadius: 11.5, style: .continuous)
                .fill(DS.surfaceMuted.opacity(0.85))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 11.5, style: .continuous)
                .strokeBorder(DS.borderSubtle, lineWidth: 0.9)
        )
    }

    private func badgeCount(for tab: ExtensionsHubTab) -> Int {
        switch tab {
        case .builtIn: return extensions.builtInExtensions.count
        case .external: return extensions.externalExtensions.count
        case .mcp: return store.settings.mcpServers.count
        case .logs: return extensions.recentRuns.count
        }
    }

    private func statusBannerStrip(_ banner: (ok: Bool, message: String)) -> some View {
        HStack(spacing: 7) {
            Image(systemName: banner.ok ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                .font(.system(size: 12))
                .foregroundStyle(banner.ok ? DS.sage : DS.danger)
            Text(banner.message)
                .font(.system(size: 11.5, weight: .medium))
                .foregroundStyle(DS.inkPrimary)
            Spacer()
            Button {
                statusBanner = nil
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 9.5, weight: .bold))
                    .foregroundStyle(DS.inkTertiary)
            }
            .buttonStyle(.plain)
            .pointingHand()
        }
        .padding(.horizontal, 11)
        .padding(.vertical, 8)
        .background(RoundedRectangle(cornerRadius: 9).fill(banner.ok ? DS.sageSoft.opacity(0.65) : DS.dangerSoft.opacity(0.65)))
    }

    // MARK: - Tab 1: Built-in Native Modules (Fits Cleanly in 1 Screen!)

    private var builtInTabContent: some View {
        VStack(alignment: .leading, spacing: 10) {
            // Show prominent Screen Recording TCC alert ONLY when permission is missing!
            if !extensions.hasScreenCapturePermission {
                screenCaptureMissingBanner
            }

            // Slim 1-line media folder bar
            compactMediaStorageStrip

            VStack(spacing: 9) {
                ForEach(extensions.builtInExtensions) { ext in
                    extensionCard(ext)
                }
            }
        }
    }

    private var screenCaptureMissingBanner: some View {
        HStack(spacing: 11) {
            Image(systemName: "exclamationmark.shield.fill")
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(DS.warmAmber)

            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text("尚未授予 macOS「屏幕录制」权限")
                        .font(.system(size: 12.5, weight: .bold))
                        .foregroundStyle(DS.inkPrimary)
                    Text("未授权时截图仅显示桌面壁纸、录屏无法采集窗口")
                        .font(.system(size: 10.5, weight: .medium))
                        .foregroundStyle(DS.warmAmber)
                }
                Text("请在「系统设置 → 隐私与安全性 → 屏幕录制」授权「拾光 · Looma」；更新后如已勾选但无效，请先点「−」移除再点「+」重新添加并重启。")
                    .font(.system(size: 11))
                    .foregroundStyle(DS.inkSecondary)
            }

            Spacer(minLength: 6)

            HStack(spacing: 6) {
                Button {
                    let ok = extensions.refreshScreenCapturePermission()
                    statusBanner = (ok, ok ? "屏幕录制权限已生效，可以完整截取与录制所有窗口" : "系统仍显示未授权，请在系统设置开启后重启应用")
                } label: {
                    Label("刷新", systemImage: "arrow.clockwise")
                }
                .buttonStyle(PillActionButtonStyle())

                Button {
                    extensions.requestAndOpenScreenCaptureSettings()
                } label: {
                    Label("去开启权限", systemImage: "lock.open.display")
                }
                .buttonStyle(PillActionButtonStyle(foreground: .white, background: DS.warmAmber, border: .clear))
            }
        }
        .padding(.horizontal, 13)
        .padding(.vertical, 10)
        .background(RoundedRectangle(cornerRadius: DS.radiusLarge, style: .continuous).fill(DS.warmAmberSoft.opacity(0.45)))
        .overlay(RoundedRectangle(cornerRadius: DS.radiusLarge, style: .continuous).strokeBorder(DS.warmAmberBorder, lineWidth: 1))
    }

    private var compactMediaStorageStrip: some View {
        HStack(spacing: 10) {
            Image(systemName: "folder.fill")
                .font(.system(size: 12.5, weight: .semibold))
                .foregroundStyle(DS.accent)

            Text("媒体保存目录")
                .font(.system(size: 11.5, weight: .semibold))
                .foregroundStyle(DS.inkPrimary)

            Text(store.abbreviatedMediaSaveDisplay)
                .font(.system(size: 11, weight: .medium, design: .monospaced))
                .foregroundStyle(DS.inkSecondary)
                .lineLimit(1)
                .truncationMode(.middle)

            Spacer(minLength: 8)

            HStack(spacing: 5) {
                Button {
                    chooseMediaSaveFolder()
                } label: {
                    Label("更改…", systemImage: "folder.badge.gearshape")
                }
                .buttonStyle(PillActionButtonStyle())

                if !store.settings.mediaSaveDirectoryPath.isEmpty {
                    Button("恢复默认") {
                        store.settings.mediaSaveDirectoryPath = ""
                        store.saveToDisk()
                        statusBanner = (true, "已恢复默认媒体目录：\(store.abbreviatedMediaSaveDisplay)")
                    }
                    .buttonStyle(PillActionButtonStyle())
                }

                Button {
                    openAssetsFolder()
                } label: {
                    Label("打开", systemImage: "arrow.up.forward.square")
                }
                .buttonStyle(PillActionButtonStyle())
            }
        }
        .padding(.horizontal, 13)
        .padding(.vertical, 9)
        .craftCard(cornerRadius: DS.radiusMedium)
    }

    // MARK: - Tab 2: External / Community Extensions (Searchable & Filterable!)

    private var externalTabContent: some View {
        VStack(alignment: .leading, spacing: 10) {
            // Action + Live Search + Status Filter Toolbar
            HStack(spacing: 8) {
                HStack(spacing: 6) {
                    Image(systemName: "magnifyingglass")
                        .font(.system(size: 11))
                        .foregroundStyle(DS.inkTertiary)
                    TextField("搜索外部扩展、命令或描述…", text: $externalSearch)
                        .textFieldStyle(.plain)
                        .font(.system(size: 12))
                    if !externalSearch.isEmpty {
                        Button { externalSearch = "" } label: {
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
                .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(DS.surface))
                .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(DS.borderSubtle, lineWidth: 1))
                .frame(minWidth: 190, maxWidth: 260)

                // Compact status filter pills
                HStack(spacing: 3) {
                    ForEach(ExternalFilter.allCases) { f in
                        let sel = externalFilter == f
                        Button(f.rawValue) {
                            withAnimation(DS.springSnappy) { externalFilter = f }
                        }
                        .font(.system(size: 11, weight: sel ? .semibold : .medium))
                        .foregroundStyle(sel ? DS.accent : DS.inkSecondary)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4.5)
                        .background(Capsule().fill(sel ? DS.accentSoft : DS.surfaceMuted.opacity(0.75)))
                        .buttonStyle(.plain)
                        .pointingHand()
                    }
                }

                Spacer(minLength: 4)

                HStack(spacing: 6) {
                    Button {
                        installExtensionViaPanel()
                    } label: {
                        Label("安装扩展…", systemImage: "folder.badge.plus")
                    }
                    .buttonStyle(PillActionButtonStyle(foreground: .white, background: DS.accent, border: .clear))

                    Button {
                        let res = extensions.createSampleExtension(in: store)
                        statusBanner = res
                    } label: {
                        Label("示例扩展", systemImage: "wand.and.stars")
                    }
                    .buttonStyle(PillActionButtonStyle(foreground: DS.aiIris, background: DS.aiSoft, border: DS.aiIris.opacity(0.24)))

                    Button {
                        openExtensionsFolder()
                    } label: {
                        Image(systemName: "folder")
                            .font(.system(size: 11.5, weight: .semibold))
                            .foregroundStyle(DS.inkSecondary)
                            .frame(width: 28, height: 26)
                            .background(RoundedRectangle(cornerRadius: 7).fill(DS.surfaceMuted))
                    }
                    .buttonStyle(.plain)
                    .pointingHand()
                    .help("打开 extensions/ 目录")

                    Button {
                        extensions.reloadExternalExtensions(from: store.extensionsDirectoryURL)
                        _ = store.syncGlobalHotkeys()
                        statusBanner = (true, "已重新扫描 extensions/，当前发现 \(extensions.externalExtensions.count) 个外部扩展")
                    } label: {
                        Image(systemName: "arrow.clockwise")
                            .font(.system(size: 11.5, weight: .semibold))
                            .foregroundStyle(DS.inkSecondary)
                            .frame(width: 28, height: 26)
                            .background(RoundedRectangle(cornerRadius: 7).fill(DS.surfaceMuted))
                    }
                    .buttonStyle(.plain)
                    .pointingHand()
                    .help("重新扫描外部扩展")
                }
            }

            if extensions.externalExtensions.isEmpty {
                emptyExternalPlaceholder
            } else if filteredExternalExtensions.isEmpty {
                VStack(spacing: 6) {
                    Text("没有匹配当前筛选条件的外部扩展")
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundStyle(DS.inkSecondary)
                    Button("清除筛选") {
                        externalSearch = ""
                        externalFilter = .all
                    }
                    .buttonStyle(PillActionButtonStyle())
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 36)
                .craftCard(cornerRadius: DS.radiusLarge)
            } else {
                VStack(spacing: 9) {
                    ForEach(filteredExternalExtensions) { ext in
                        extensionCard(ext)
                    }
                }
            }
        }
    }

    private var emptyExternalPlaceholder: some View {
        VStack(spacing: 10) {
            ZStack {
                Circle()
                    .fill(DS.surfaceMuted)
                    .frame(width: 38, height: 38)
                Image(systemName: "shippingbox")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(DS.inkTertiary)
            }
            VStack(spacing: 3) {
                Text("还没有安装外部社区扩展")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(DS.inkPrimary)
                Text("任何包含 manifest.json 的 Python / Shell / Node.js / Swift 文件夹均可安装运行，支持按需自定义全局快捷键（默认不设置）并可由拾光 AI 直接调用。")
                    .font(.system(size: 11.5))
                    .foregroundStyle(DS.inkTertiary)
                    .multilineTextAlignment(.center)
                    .lineSpacing(3)
            }
            .frame(maxWidth: 500)

            HStack(spacing: 8) {
                Button {
                    let res = extensions.createSampleExtension(in: store)
                    statusBanner = res
                } label: {
                    Label("一键生成示例扩展（每日简报）", systemImage: "wand.and.stars")
                }
                .buttonStyle(PillActionButtonStyle(foreground: DS.aiIris, background: DS.aiSoft, border: DS.aiIris.opacity(0.24)))

                Button {
                    installExtensionViaPanel()
                } label: {
                    Label("选择本地扩展目录…", systemImage: "folder.badge.plus")
                }
                .buttonStyle(PillActionButtonStyle())
            }
            .padding(.top, 2)
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 26)
        .frame(maxWidth: .infinity)
        .background(RoundedRectangle(cornerRadius: DS.radiusLarge, style: .continuous).fill(DS.surface.opacity(0.55)))
        .overlay(
            RoundedRectangle(cornerRadius: DS.radiusLarge, style: .continuous)
                .strokeBorder(DS.borderMedium.opacity(0.75), style: StrokeStyle(lineWidth: 1, dash: [4.5, 4]))
        )
    }

    // MARK: - Tab 3: Native MCP Servers (For Looma AI External Tools)

    private var mcpTabContent: some View {
        VStack(alignment: .leading, spacing: 10) {
            // Concise architecture clarifier strip
            HStack(spacing: 8) {
                Image(systemName: "sparkles")
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(DS.aiIris)
                Text("拾光内部 29 项数据操作已由原生引擎内置（零延迟 + 支持一键撤销）；此处用于给拾光 AI 接入外部 MCP 服务（如文件系统、GitHub、网页搜索等）。")
                    .font(.system(size: 11))
                    .foregroundStyle(DS.inkSecondary)
                Spacer()
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(DS.aiSoft.opacity(0.45)))
            .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).strokeBorder(DS.aiIris.opacity(0.18), lineWidth: 0.9))

            // Search + MCP Action Toolbar
            HStack(spacing: 8) {
                HStack(spacing: 6) {
                    Image(systemName: "magnifyingglass")
                        .font(.system(size: 11))
                        .foregroundStyle(DS.inkTertiary)
                    TextField("搜索 MCP 服务名或工具名…", text: $mcpSearch)
                        .textFieldStyle(.plain)
                        .font(.system(size: 12))
                    if !mcpSearch.isEmpty {
                        Button { mcpSearch = "" } label: {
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
                .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(DS.surface))
                .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(DS.borderSubtle, lineWidth: 1))
                .frame(minWidth: 190, maxWidth: 280)

                Spacer()

                HStack(spacing: 6) {
                    if !store.settings.mcpServers.isEmpty {
                        Button {
                            Task { @MainActor in
                                let res = await mcp.syncAllEnabledServers(in: store)
                                statusBanner = (res.failCount == 0, "MCP 工具刷新完成：成功 \(res.okCount) 个，失败 \(res.failCount) 个")
                            }
                        } label: {
                            Label("全部拉取工具", systemImage: "arrow.triangle.2.circlepath")
                        }
                        .buttonStyle(PillActionButtonStyle())
                    }

                    Button {
                        withAnimation(DS.springSnappy) {
                            showImportMCPJSON.toggle()
                            if showImportMCPJSON { showAddMCPForm = false }
                        }
                    } label: {
                        Label("导入 JSON", systemImage: "curlybraces")
                    }
                    .buttonStyle(PillActionButtonStyle())

                    Button {
                        withAnimation(DS.springSnappy) {
                            showAddMCPForm.toggle()
                            if showAddMCPForm { showImportMCPJSON = false }
                        }
                    } label: {
                        Label("添加 MCP 服务", systemImage: "plus")
                    }
                    .buttonStyle(PillActionButtonStyle(foreground: .white, background: DS.aiIris, border: .clear))
                }
            }

            if showAddMCPForm {
                addMCPServerInlineCard
            }

            if showImportMCPJSON {
                importMCPJSONInlineCard
            }

            if store.settings.mcpServers.isEmpty {
                VStack(spacing: 9) {
                    ZStack {
                        Circle()
                            .fill(DS.aiSoft)
                            .frame(width: 38, height: 38)
                        Image(systemName: "server.rack")
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(DS.aiIris)
                    }
                    VStack(spacing: 3) {
                        Text("还没有接入外部 MCP 工具服务")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(DS.inkPrimary)
                        Text("支持本地 stdio（npx / uvx / python3 / node）与远程 Streamable HTTP，接入并拉取工具后，拾光 AI 浮窗即可在对话中自动多轮调用。")
                            .font(.system(size: 11.5))
                            .foregroundStyle(DS.inkTertiary)
                            .multilineTextAlignment(.center)
                            .lineSpacing(3)
                    }
                    .frame(maxWidth: 500)

                    HStack(spacing: 8) {
                        Button {
                            withAnimation(DS.springSnappy) {
                                showAddMCPForm = true
                                showImportMCPJSON = false
                            }
                        } label: {
                            Label("手动配置 MCP 服务", systemImage: "plus.circle")
                        }
                        .buttonStyle(PillActionButtonStyle(foreground: DS.aiIris, background: DS.aiSoft, border: DS.aiIris.opacity(0.26)))

                        Button {
                            withAnimation(DS.springSnappy) {
                                showImportMCPJSON = true
                                showAddMCPForm = false
                            }
                        } label: {
                            Label("粘贴 mcpServers JSON 导入", systemImage: "curlybraces")
                        }
                        .buttonStyle(PillActionButtonStyle())
                    }
                }
                .padding(.horizontal, 20)
                .padding(.vertical, 24)
                .frame(maxWidth: .infinity)
                .background(RoundedRectangle(cornerRadius: DS.radiusLarge, style: .continuous).fill(DS.surface.opacity(0.55)))
                .overlay(
                    RoundedRectangle(cornerRadius: DS.radiusLarge, style: .continuous)
                        .strokeBorder(DS.borderMedium.opacity(0.75), style: StrokeStyle(lineWidth: 1, dash: [4.5, 4]))
                )
            } else if filteredMCPServers.isEmpty {
                VStack(spacing: 6) {
                    Text("没有匹配「\(mcpSearch)」的 MCP 服务或工具")
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundStyle(DS.inkSecondary)
                    Button("清除搜索") { mcpSearch = "" }
                        .buttonStyle(PillActionButtonStyle())
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 34)
                .craftCard(cornerRadius: DS.radiusLarge)
            } else {
                VStack(spacing: 9) {
                    ForEach(filteredMCPServers) { srv in
                        mcpServerCard(srv)
                    }
                }
            }
        }
    }

    // MARK: - Tab 4: Recent Execution Logs (Dedicated, Zero Scrolling Past Extensions!)

    private var logsTabContent: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("最近扩展与采集运行记录")
                    .font(.system(size: 12.5, weight: .bold))
                    .foregroundStyle(DS.inkPrimary)
                Spacer()
                if !extensions.recentRuns.isEmpty {
                    Button {
                        extensions.recentRuns = []
                    } label: {
                        Label("清空记录", systemImage: "trash")
                    }
                    .buttonStyle(PillActionButtonStyle())
                }
            }

            if extensions.recentRuns.isEmpty {
                VStack(spacing: 8) {
                    Image(systemName: "terminal")
                        .font(.system(size: 20))
                        .foregroundStyle(DS.inkTertiary.opacity(0.65))
                    Text("暂无运行记录")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(DS.inkSecondary)
                    Text("运行截图、教程录屏、剪贴板快收或外部扩展后，结果与文件快捷定位入口会汇总在这里。")
                        .font(.system(size: 11.5))
                        .foregroundStyle(DS.inkTertiary)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 40)
                .craftCard(cornerRadius: DS.radiusLarge)
            } else {
                VStack(spacing: 7) {
                    ForEach(extensions.recentRuns) { run in
                        HStack(spacing: 9) {
                            Circle()
                                .fill(run.ok ? DS.sage : DS.danger)
                                .frame(width: 7, height: 7)
                            VStack(alignment: .leading, spacing: 2) {
                                HStack(spacing: 6) {
                                    Text("\(run.extensionName) · \(run.commandTitle)")
                                        .font(.system(size: 12, weight: .semibold))
                                        .foregroundStyle(DS.inkPrimary)
                                    Text("\(run.durationMs) ms")
                                        .font(.system(size: 10, design: .monospaced))
                                        .foregroundStyle(DS.inkTertiary)
                                }
                                Text(run.detail.map { "\(run.message) — \($0)" } ?? run.message)
                                    .font(.system(size: 11))
                                    .foregroundStyle(run.ok ? DS.inkSecondary : DS.danger)
                                    .lineLimit(2)
                            }
                            Spacer()

                            if let filePath = run.outputFilePath, FileManager.default.fileExists(atPath: filePath) {
                                let fileURL = URL(fileURLWithPath: filePath)
                                HStack(spacing: 5) {
                                    Button("打开") {
                                        NSWorkspace.shared.open(fileURL)
                                    }
                                    .buttonStyle(PillActionButtonStyle(foreground: DS.accent, background: DS.accentSoft, border: .clear))

                                    Button("Finder") {
                                        NSWorkspace.shared.activateFileViewerSelecting([fileURL])
                                    }
                                    .buttonStyle(PillActionButtonStyle())
                                }
                            }

                            Text(DateHelper.fullDateTime(run.timestamp))
                                .font(.system(size: 10.5, design: .monospaced))
                                .foregroundStyle(DS.inkTertiary)
                        }
                        .padding(.horizontal, 12)
                        .padding(.vertical, 9)
                        .craftCard(cornerRadius: DS.radiusMedium)
                    }
                }
            }
        }
    }

    // MARK: - Compact Extension Item Card

    private func extensionCard(_ ext: LoadedExtension) -> some View {
        let enabled = extensions.isEnabled(ext, in: store)

        return VStack(alignment: .leading, spacing: 9) {
            HStack(alignment: .top, spacing: 11) {
                ZStack {
                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                        .fill(!ext.isValid ? DS.dangerSoft : (ext.isBuiltIn ? DS.accentSoft : DS.aiSoft))
                        .frame(width: 34, height: 34)
                    Image(systemName: ext.manifest.icon)
                        .font(.system(size: 14.5, weight: .semibold))
                        .foregroundStyle(!ext.isValid ? DS.danger : (ext.isBuiltIn ? DS.accent : DS.aiIris))
                }

                VStack(alignment: .leading, spacing: 2.5) {
                    HStack(spacing: 6) {
                        Text(ext.manifest.name)
                            .font(.system(size: 13, weight: .bold))
                            .foregroundStyle(DS.inkPrimary)
                        Text("v\(ext.manifest.version)")
                            .font(.system(size: 10, weight: .semibold, design: .monospaced))
                            .foregroundStyle(DS.inkTertiary)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 1)
                            .background(Capsule().fill(DS.surfaceMuted))
                        Text(ext.isBuiltIn ? "官方内置" : ext.manifest.author)
                            .font(.system(size: 10, weight: .medium))
                            .foregroundStyle(ext.isBuiltIn ? DS.sage : DS.inkTertiary)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 1)
                            .background(Capsule().fill(ext.isBuiltIn ? DS.sageSoft : DS.surfaceMuted))
                    }

                    Text(ext.loadError ?? ext.manifest.description)
                        .font(.system(size: 11.5))
                        .foregroundStyle(ext.loadError != nil ? DS.danger : DS.inkSecondary)
                        .lineSpacing(2)
                        .lineLimit(2)
                }

                Spacer(minLength: 10)

                if ext.isValid {
                    HStack(spacing: 9) {
                        if let shortcutBinding = primaryShortcutBinding(for: ext) {
                            HStack(spacing: 5) {
                                Text("快捷键")
                                    .font(.system(size: 10.5, weight: .medium))
                                    .foregroundStyle(DS.inkTertiary)
                                OptionalShortcutRecorderPill(
                                    binding: shortcutBinding,
                                    placeholder: ext.isBuiltIn ? "点击录制快捷键" : "未设置（点击录制）"
                                ) {
                                    let res = store.syncGlobalHotkeys()
                                    store.saveToDisk(immediate: true)
                                    if res.failedLabels.isEmpty {
                                        statusBanner = (true, "「\(ext.manifest.name)」全局快捷键已更新并生效")
                                    } else {
                                        statusBanner = (false, "快捷键可能存在冲突：\(res.failedLabels.joined(separator: "、"))")
                                    }
                                }
                            }
                        }

                        extensionToggleSwitch(
                            isOn: Binding(
                                get: { enabled },
                                set: { extensions.setEnabled(ext.id, enabled: $0, in: store) }
                            )
                        )
                    }
                }
            }

            // Combined Commands + Permissions + Management Row (saves vertical height!)
            HStack(spacing: 7) {
                if ext.isValid && enabled {
                    ForEach(ext.manifest.commands) { cmd in
                        let runKey = "\(ext.id)::\(cmd.id)"
                        let isRunning = extensions.runningCommandKey == runKey

                        if cmd.acceptsInput {
                            Button {
                                commandInputText = ""
                                inputPromptKey = runKey
                            } label: {
                                HStack(spacing: 5) {
                                    if isRunning {
                                        ProgressView().controlSize(.mini)
                                    } else {
                                        Image(systemName: cmd.icon).font(.system(size: 10.5, weight: .semibold))
                                    }
                                    Text(cmd.title)
                                }
                            }
                            .buttonStyle(PillActionButtonStyle(foreground: DS.accent, background: DS.accentSoft, border: DS.accent.opacity(0.24)))
                            .disabled(extensions.runningCommandKey != nil)
                            .popover(
                                isPresented: Binding(
                                    get: { inputPromptKey == runKey },
                                    set: { if !$0 { inputPromptKey = nil } }
                                ),
                                arrowEdge: .bottom
                            ) {
                                commandInputPopover(ext: ext, cmd: cmd)
                            }
                        } else {
                            Button {
                                executeCommand(ext: ext, cmd: cmd, input: "")
                            } label: {
                                HStack(spacing: 5) {
                                    if isRunning {
                                        ProgressView().controlSize(.mini)
                                    } else {
                                        Image(systemName: cmd.icon).font(.system(size: 10.5, weight: .semibold))
                                    }
                                    Text(cmd.title)
                                }
                            }
                            .buttonStyle(PillActionButtonStyle(foreground: DS.accent, background: DS.accentSoft, border: DS.accent.opacity(0.24)))
                            .disabled(extensions.runningCommandKey != nil)
                        }
                    }
                } else if ext.isValid {
                    Text("已停用 — 开启右侧开关即可运行并在 ⌘K 中可见")
                        .font(.system(size: 11))
                        .foregroundStyle(DS.inkTertiary)
                }

                Spacer(minLength: 6)

                // Compact permission badges right-aligned on same row
                if ext.isValid && !ext.manifest.permissions.isEmpty {
                    HStack(spacing: 4) {
                        ForEach(ext.manifest.permissions.prefix(3)) { perm in
                            Text(perm.label)
                                .font(.system(size: 9.5, weight: .medium))
                                .foregroundStyle(perm.isElevated ? DS.warmAmber : DS.inkTertiary)
                                .padding(.horizontal, 6.5)
                                .padding(.vertical, 2)
                                .background(Capsule().fill(perm.isElevated ? DS.warmAmberSoft.opacity(0.65) : DS.surfaceMuted))
                        }
                    }
                }

                if !ext.isBuiltIn, let dir = ext.directoryPath {
                    Button {
                        NSWorkspace.shared.open(URL(fileURLWithPath: dir))
                    } label: {
                        Label("目录", systemImage: "folder")
                    }
                    .buttonStyle(PillActionButtonStyle())

                    Button {
                        extensions.uninstallExternalExtension(ext, from: store)
                        statusBanner = (true, "已卸载扩展「\(ext.manifest.name)」")
                    } label: {
                        Label("卸载", systemImage: "trash")
                    }
                    .buttonStyle(PillActionButtonStyle(foreground: DS.danger, background: DS.dangerSoft.opacity(0.65), border: .clear))
                }
            }

            // Built-in Screenshot Extension: Multi-Pin Display Strategy Switcher (Photo Roll vs Independent)
            if ext.id == ExtensionManager.builtInScreenshotId && ext.isValid && enabled {
                HStack(spacing: 10) {
                    Image(systemName: "photo.on.rectangle.angled")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(DS.accent)
                    VStack(alignment: .leading, spacing: 1) {
                        Text("多张桌面钉图方式")
                            .font(.system(size: 11.5, weight: .semibold))
                            .foregroundStyle(DS.inkPrimary)
                        Text("悬停浮出毛玻璃控制条与缩略图 · 选中或悬停按 Esc / Delete 单独删当前图")
                            .font(.system(size: 10.5))
                            .foregroundStyle(DS.inkTertiary)
                    }
                    Spacer(minLength: 6)
                    HStack(spacing: 3) {
                        ForEach(PinMultiCardMode.allCases) { mode in
                            let sel = store.settings.pinMultiCardMode == mode
                            Button {
                                withAnimation(DS.springSnappy) {
                                    store.settings.pinMultiCardMode = mode
                                    store.saveToDisk()
                                }
                            } label: {
                                Text(mode.shortLabel)
                                    .font(.system(size: 11, weight: sel ? .semibold : .medium))
                                    .foregroundStyle(sel ? .white : DS.inkSecondary)
                                    .padding(.horizontal, 9)
                                    .padding(.vertical, 4)
                                    .background(
                                        Capsule(style: .continuous)
                                            .fill(sel ? DS.accent : Color.clear)
                                    )
                            }
                            .buttonStyle(.plain)
                            .pointingHand()
                        }
                    }
                    .padding(2.5)
                    .background(Capsule().fill(DS.surfaceMuted))
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 7)
                .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(DS.surfaceMuted.opacity(0.45)))
            }

            // Per-command optional global shortcuts when a third-party extension exposes 2+ commands
            if !ext.isBuiltIn && ext.isValid && enabled && ext.manifest.commands.count > 1 {
                VStack(alignment: .leading, spacing: 5) {
                    ForEach(ext.manifest.commands) { cmd in
                        let key = "\(ext.id)::\(cmd.id)"
                        HStack(spacing: 8) {
                            Image(systemName: cmd.icon)
                                .font(.system(size: 10))
                                .foregroundStyle(DS.inkTertiary)
                            Text(cmd.title)
                                .font(.system(size: 11, weight: .medium))
                                .foregroundStyle(DS.inkSecondary)
                            Spacer()
                            OptionalShortcutRecorderPill(
                                binding: externalShortcutBinding(forKey: key),
                                placeholder: "未设置"
                            ) {
                                let res = store.syncGlobalHotkeys()
                                store.saveToDisk(immediate: true)
                                if res.failedLabels.isEmpty {
                                    statusBanner = (true, "「\(cmd.title)」全局快捷键已更新")
                                } else {
                                    statusBanner = (false, "快捷键冲突：\(res.failedLabels.joined(separator: "、"))")
                                }
                            }
                        }
                        .padding(.horizontal, 9)
                        .padding(.vertical, 4.5)
                        .background(RoundedRectangle(cornerRadius: 7).fill(DS.surfaceMuted.opacity(0.55)))
                    }
                }
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .craftCard(cornerRadius: DS.radiusLarge)
        .opacity(ext.isValid && !enabled ? 0.72 : 1.0)
    }

    // MARK: - MCP Inline Add Form, JSON Importer & Server Cards

    private var addMCPServerInlineCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("新增原生 MCP 服务")
                    .font(.system(size: 12.5, weight: .bold))
                    .foregroundStyle(DS.inkPrimary)
                Spacer()
                Picker("", selection: $draftMCPTransport) {
                    ForEach(MCPTransportKind.allCases) { kind in
                        Text(kind.label).tag(kind)
                    }
                }
                .pickerStyle(.segmented)
                .frame(width: 240)
            }

            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("服务名称")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(DS.inkSecondary)
                    TextField("例如：filesystem / github / fetch", text: $draftMCPName)
                        .textFieldStyle(.plain)
                        .font(.system(size: 12))
                        .padding(.horizontal, 9)
                        .padding(.vertical, 6.5)
                        .background(RoundedRectangle(cornerRadius: 8).fill(DS.surfaceMuted))
                }
                .frame(width: 200)

                if draftMCPTransport == .stdio {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("启动命令")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(DS.inkSecondary)
                        TextField("npx / uvx / python3 / 路径", text: $draftMCPCommand)
                            .textFieldStyle(.plain)
                            .font(.system(size: 12, design: .monospaced))
                            .padding(.horizontal, 9)
                            .padding(.vertical, 6.5)
                            .background(RoundedRectangle(cornerRadius: 8).fill(DS.surfaceMuted))
                    }
                    .frame(width: 160)

                    VStack(alignment: .leading, spacing: 4) {
                        Text("参数（空格分隔）")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(DS.inkSecondary)
                        TextField("-y @modelcontextprotocol/server-filesystem ~/Documents", text: $draftMCPArgs)
                            .textFieldStyle(.plain)
                            .font(.system(size: 12, design: .monospaced))
                            .padding(.horizontal, 9)
                            .padding(.vertical, 6.5)
                            .background(RoundedRectangle(cornerRadius: 8).fill(DS.surfaceMuted))
                    }
                } else {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("HTTP Endpoint URL")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(DS.inkSecondary)
                        TextField("https://mcp.example.com/mcp", text: $draftMCPEndpoint)
                            .textFieldStyle(.plain)
                            .font(.system(size: 12, design: .monospaced))
                            .padding(.horizontal, 9)
                            .padding(.vertical, 6.5)
                            .background(RoundedRectangle(cornerRadius: 8).fill(DS.surfaceMuted))
                    }

                    VStack(alignment: .leading, spacing: 4) {
                        Text("Bearer Token（可选）")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(DS.inkSecondary)
                        SecureField("留空则不附带 Authorization 头", text: $draftMCPAuthHeader)
                            .textFieldStyle(.plain)
                            .font(.system(size: 12))
                            .padding(.horizontal, 9)
                            .padding(.vertical, 6.5)
                            .background(RoundedRectangle(cornerRadius: 8).fill(DS.surfaceMuted))
                    }
                    .frame(width: 210)
                }
            }

            HStack {
                Spacer()
                Button("取消") {
                    withAnimation(DS.springSnappy) { showAddMCPForm = false }
                }
                .buttonStyle(PillActionButtonStyle())

                Button("保存并拉取工具") {
                    saveNewMCPServer()
                }
                .buttonStyle(PillActionButtonStyle(foreground: .white, background: DS.aiIris, border: .clear))
            }
        }
        .padding(14)
        .craftCard(cornerRadius: DS.radiusLarge)
    }

    private var importMCPJSONInlineCard: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack {
                Text("粘贴 Claude Desktop / Cursor 格式的 mcpServers JSON")
                    .font(.system(size: 12.5, weight: .bold))
                    .foregroundStyle(DS.inkPrimary)
                Spacer()
                Text("自动识别 stdio 与 HTTP")
                    .font(.system(size: 10.5))
                    .foregroundStyle(DS.inkTertiary)
            }

            TextEditor(text: $importMCPJSONText)
                .font(.system(size: 11.5, design: .monospaced))
                .frame(height: 104)
                .padding(6)
                .background(RoundedRectangle(cornerRadius: 8).fill(DS.surfaceMuted))
                .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(DS.borderSubtle, lineWidth: 1))

            HStack {
                Text("示例：{\"mcpServers\":{\"fs\":{\"command\":\"npx\",\"args\":[\"-y\",\"@modelcontextprotocol/server-filesystem\",\"/tmp\"]}}}")
                    .font(.system(size: 10, design: .monospaced))
                    .foregroundStyle(DS.inkTertiary)
                    .lineLimit(1)
                Spacer()
                Button("取消") {
                    withAnimation(DS.springSnappy) { showImportMCPJSON = false }
                }
                .buttonStyle(PillActionButtonStyle())

                Button("导入配置") {
                    let res = mcp.importFromJSON(importMCPJSONText, into: store)
                    statusBanner = (res.ok, res.message)
                    if res.ok {
                        importMCPJSONText = ""
                        withAnimation(DS.springSnappy) { showImportMCPJSON = false }
                    }
                }
                .buttonStyle(PillActionButtonStyle(foreground: .white, background: DS.aiIris, border: .clear))
            }
        }
        .padding(14)
        .craftCard(cornerRadius: DS.radiusLarge)
    }

    private func mcpServerCard(_ srv: MCPServerConfig) -> some View {
        let isSyncing = mcp.syncingServerIds.contains(srv.id)

        return VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .top, spacing: 11) {
                ZStack {
                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                        .fill(DS.aiSoft)
                        .frame(width: 34, height: 34)
                    Image(systemName: "server.rack")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(DS.aiIris)
                }

                VStack(alignment: .leading, spacing: 2.5) {
                    HStack(spacing: 6) {
                        Text(srv.name)
                            .font(.system(size: 13, weight: .bold))
                            .foregroundStyle(DS.inkPrimary)
                        Text(srv.transport.shortBadge)
                            .font(.system(size: 10, weight: .bold, design: .monospaced))
                            .foregroundStyle(DS.aiIris)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 1)
                            .background(Capsule().fill(DS.aiSoft))
                        Text("已发现 \(srv.cachedTools.count) 个工具")
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(srv.cachedTools.isEmpty ? DS.inkTertiary : DS.sage)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 1)
                            .background(Capsule().fill(srv.cachedTools.isEmpty ? DS.surfaceMuted : DS.sageSoft))
                    }

                    Text(srv.connectionSummary)
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundStyle(DS.inkSecondary)
                        .lineLimit(1)
                        .truncationMode(.middle)

                    if let err = srv.lastError, !err.isEmpty {
                        Text("上次连接失败：\(err)")
                            .font(.system(size: 10.5))
                            .foregroundStyle(DS.danger)
                            .lineLimit(2)
                    }
                }

                Spacer(minLength: 8)

                HStack(spacing: 8) {
                    Button {
                        Task { @MainActor in
                            let res = await mcp.syncTools(for: srv.id, in: store)
                            statusBanner = res
                        }
                    } label: {
                        HStack(spacing: 4) {
                            if isSyncing {
                                ProgressView().controlSize(.mini)
                            } else {
                                Image(systemName: "arrow.triangle.2.circlepath")
                                    .font(.system(size: 10, weight: .semibold))
                            }
                            Text(isSyncing ? "连接中" : "测试并拉取")
                        }
                    }
                    .buttonStyle(PillActionButtonStyle(foreground: DS.aiIris, background: DS.aiSoft, border: DS.aiIris.opacity(0.24)))
                    .disabled(isSyncing)

                    extensionToggleSwitch(
                        isOn: Binding(
                            get: { srv.isEnabled },
                            set: { newVal in
                                if let idx = store.settings.mcpServers.firstIndex(where: { $0.id == srv.id }) {
                                    store.settings.mcpServers[idx].isEnabled = newVal
                                    store.saveToDisk()
                                }
                            }
                        )
                    )

                    Button {
                        store.settings.mcpServers.removeAll { $0.id == srv.id }
                        store.saveToDisk(immediate: true)
                        statusBanner = (true, "已移除 MCP 服务「\(srv.name)」")
                    } label: {
                        Image(systemName: "trash")
                            .font(.system(size: 11))
                            .foregroundStyle(DS.danger)
                            .frame(width: 26, height: 26)
                            .background(Circle().fill(DS.dangerSoft.opacity(0.65)))
                    }
                    .buttonStyle(.plain)
                    .pointingHand()
                    .help("移除此 MCP 服务")
                }
            }

            if !srv.cachedTools.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 5) {
                        ForEach(srv.cachedTools) { tool in
                            HStack(spacing: 4) {
                                Image(systemName: "wrench.and.screwdriver")
                                    .font(.system(size: 9))
                                    .foregroundStyle(DS.aiIris)
                                Text(tool.name)
                                    .font(.system(size: 10.5, weight: .semibold, design: .monospaced))
                                    .foregroundStyle(DS.inkPrimary)
                            }
                            .padding(.horizontal, 8)
                            .padding(.vertical, 3.5)
                            .background(Capsule().fill(DS.surfaceMuted))
                            .overlay(Capsule().strokeBorder(DS.borderSubtle, lineWidth: 0.8))
                            .help(tool.description.isEmpty ? tool.inputSchemaSummary : "\(tool.description)\(tool.inputSchemaSummary.isEmpty ? "" : "\n参数：\(tool.inputSchemaSummary)")")
                        }
                    }
                }
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .craftCard(cornerRadius: DS.radiusLarge)
        .opacity(srv.isEnabled ? 1.0 : 0.68)
    }

    private func commandInputPopover(ext: LoadedExtension, cmd: ExtensionCommandSpec) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(cmd.title)
                .font(.system(size: 13, weight: .bold))
                .foregroundStyle(DS.inkPrimary)

            if !cmd.subtitle.isEmpty {
                Text(cmd.subtitle)
                    .font(.system(size: 11))
                    .foregroundStyle(DS.inkSecondary)
            }

            TextField(cmd.inputPlaceholder.isEmpty ? "输入参数（可选）" : cmd.inputPlaceholder, text: $commandInputText)
                .textFieldStyle(.plain)
                .font(.system(size: 12.5))
                .padding(.horizontal, 9)
                .padding(.vertical, 7)
                .background(RoundedRectangle(cornerRadius: 8).fill(DS.surfaceMuted))
                .onSubmit {
                    let text = commandInputText
                    inputPromptKey = nil
                    executeCommand(ext: ext, cmd: cmd, input: text)
                }

            HStack {
                Spacer()
                Button("取消") {
                    inputPromptKey = nil
                }
                .buttonStyle(PillActionButtonStyle())
                Button("运行扩展") {
                    let text = commandInputText
                    inputPromptKey = nil
                    executeCommand(ext: ext, cmd: cmd, input: text)
                }
                .buttonStyle(PillActionButtonStyle(foreground: .white, background: DS.accent, border: .clear))
            }
        }
        .padding(14)
        .frame(width: 310)
    }

    // MARK: - Helpers

    private func saveNewMCPServer() {
        let name = draftMCPName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else {
            statusBanner = (false, "请填写 MCP 服务名称")
            return
        }

        let newServer: MCPServerConfig
        switch draftMCPTransport {
        case .stdio:
            let cmd = draftMCPCommand.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !cmd.isEmpty else {
                statusBanner = (false, "请填写 stdio 启动命令（如 npx / uvx / python3）")
                return
            }
            let args = draftMCPArgs
                .trimmingCharacters(in: .whitespacesAndNewlines)
                .split(whereSeparator: { $0.isWhitespace })
                .map(String.init)
            newServer = MCPServerConfig(name: name, transport: .stdio, command: cmd, args: args, isEnabled: true)

        case .http:
            let ep = draftMCPEndpoint.trimmingCharacters(in: .whitespacesAndNewlines)
            guard ep.hasPrefix("http://") || ep.hasPrefix("https://") else {
                statusBanner = (false, "请填写有效的 http:// 或 https:// MCP Endpoint URL")
                return
            }
            let token = draftMCPAuthHeader.trimmingCharacters(in: .whitespacesAndNewlines)
            let hdrs = token.isEmpty ? [] : [CustomHTTPHeader(key: "Authorization", value: token.hasPrefix("Bearer ") ? token : "Bearer \(token)")]
            newServer = MCPServerConfig(name: name, transport: .http, endpointURL: ep, headers: hdrs, isEnabled: true)
        }

        store.settings.mcpServers.append(newServer)
        store.saveToDisk(immediate: true)
        draftMCPName = ""
        draftMCPArgs = ""
        draftMCPEndpoint = ""
        draftMCPAuthHeader = ""
        withAnimation(DS.springSnappy) { showAddMCPForm = false }

        Task { @MainActor in
            let res = await mcp.syncTools(for: newServer.id, in: store)
            statusBanner = res
        }
    }

    private func executeCommand(ext: LoadedExtension, cmd: ExtensionCommandSpec, input: String) {
        Task { @MainActor in
            let res = await extensions.runCommand(extensionItem: ext, command: cmd, userInput: input, in: store)
            statusBanner = (res.ok, res.detail.map { "\(res.message)（\($0)）" } ?? res.message)
        }
    }

    private func installExtensionViaPanel() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        panel.prompt = "安装扩展"
        panel.message = "选择包含 manifest.json 的本地扩展文件夹"
        panel.begin { response in
            guard response == .OK, let url = panel.url else { return }
            Task { @MainActor in
                statusBanner = extensions.installExternalExtension(from: url, into: store)
            }
        }
    }

    private func openExtensionsFolder() {
        let dir = store.extensionsDirectoryURL
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        NSWorkspace.shared.open(dir)
    }

    private func openAssetsFolder() {
        let dir = store.mediaSaveRootURL
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        NSWorkspace.shared.open(dir)
    }

    private func chooseMediaSaveFolder() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        panel.prompt = "设为默认保存目录"
        panel.message = "选择截图与屏幕录制文件的默认保存目录（其下会自动区分 screenshots/ 与 recordings/）"
        panel.begin { response in
            guard response == .OK, let url = panel.url else { return }
            Task { @MainActor in
                store.settings.mediaSaveDirectoryPath = url.path
                store.saveToDisk()
                statusBanner = (true, "已更新媒体保存目录：\(store.abbreviatedMediaSaveDisplay)")
            }
        }
    }

    private func primaryShortcutBinding(for ext: LoadedExtension) -> Binding<ShortcutBinding?>? {
        if ext.isBuiltIn {
            switch ext.id {
            case ExtensionManager.builtInScreenshotId:
                return $store.settings.screenshotGlobalShortcut
            case ExtensionManager.builtInScreenRecordId:
                return $store.settings.screenRecordGlobalShortcut
            case ExtensionManager.builtInClipboardId:
                return $store.settings.clipboardGlobalShortcut
            default:
                return nil
            }
        }
        // Single-command third-party extensions show their opt-in shortcut pill right in the card header (default nil)
        if ext.manifest.commands.count == 1, let cmd = ext.manifest.commands.first {
            return externalShortcutBinding(forKey: "\(ext.id)::\(cmd.id)")
        }
        return nil
    }

    private func externalShortcutBinding(forKey key: String) -> Binding<ShortcutBinding?> {
        Binding(
            get: { store.settings.externalExtensionShortcuts[key] },
            set: { newValue in
                if let newValue {
                    store.settings.externalExtensionShortcuts[key] = newValue
                } else {
                    store.settings.externalExtensionShortcuts.removeValue(forKey: key)
                }
            }
        )
    }

    private func extensionToggleSwitch(isOn: Binding<Bool>) -> some View {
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
}
