import Foundation
import SwiftUI
import AppKit

// MARK: - Looma Extension Protocol v1 Models

enum ExtensionPermission: String, Codable, Hashable, CaseIterable, Identifiable {
    case readWorkspace = "read:workspace"
    case writeIdeas = "write:ideas"
    case writeProjects = "write:projects"
    case writeDocuments = "write:documents"
    case screenCapture = "capture:screen"
    case clipboard = "read:clipboard"
    case shellExec = "exec:script"
    case network = "network"

    var id: String { rawValue }

    var label: String {
        switch self {
        case .readWorkspace: return "读取工作区"
        case .writeIdeas: return "写入想法库"
        case .writeProjects: return "写入项目/任务"
        case .writeDocuments: return "写入文档库"
        case .screenCapture: return "屏幕采集"
        case .clipboard: return "读取剪贴板"
        case .shellExec: return "本地脚本"
        case .network: return "访问网络"
        }
    }

    var isElevated: Bool {
        switch self {
        case .writeIdeas, .writeProjects, .writeDocuments, .screenCapture, .shellExec, .network:
            return true
        case .readWorkspace, .clipboard:
            return false
        }
    }
}

enum ExtensionHookEvent: String, Codable, CaseIterable, Identifiable {
    case ideaCreated = "idea.created"
    case taskCompleted = "task.completed"
    case projectCreated = "project.created"
    case projectArchived = "project.archived"

    var id: String { rawValue }

    var label: String {
        switch self {
        case .ideaCreated: return "新想法创建"
        case .taskCompleted: return "任务完成"
        case .projectCreated: return "项目创建"
        case .projectArchived: return "项目归档"
        }
    }
}

struct ExtensionCommandSpec: Codable, Identifiable, Equatable {
    var id: String
    var title: String
    var subtitle: String = ""
    var icon: String = "terminal"
    var entrypoint: String = ""
    var args: [String] = []
    var acceptsInput: Bool = false
    var inputPlaceholder: String = ""

    init(
        id: String,
        title: String,
        subtitle: String = "",
        icon: String = "terminal",
        entrypoint: String = "",
        args: [String] = [],
        acceptsInput: Bool = false,
        inputPlaceholder: String = ""
    ) {
        self.id = id
        self.title = title
        self.subtitle = subtitle
        self.icon = icon
        self.entrypoint = entrypoint
        self.args = args
        self.acceptsInput = acceptsInput
        self.inputPlaceholder = inputPlaceholder
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        title = try c.decode(String.self, forKey: .title)
        subtitle = (try? c.decode(String.self, forKey: .subtitle)) ?? ""
        icon = (try? c.decode(String.self, forKey: .icon)) ?? "terminal"
        entrypoint = (try? c.decode(String.self, forKey: .entrypoint)) ?? ""
        args = (try? c.decode([String].self, forKey: .args)) ?? []
        acceptsInput = (try? c.decode(Bool.self, forKey: .acceptsInput)) ?? false
        inputPlaceholder = (try? c.decode(String.self, forKey: .inputPlaceholder)) ?? ""
    }
}

struct ExtensionHookSpec: Codable, Identifiable, Equatable {
    var id: String { "\(event.rawValue):\(entrypoint)" }
    var event: ExtensionHookEvent
    var entrypoint: String
    var args: [String] = []

    init(event: ExtensionHookEvent, entrypoint: String, args: [String] = []) {
        self.event = event
        self.entrypoint = entrypoint
        self.args = args
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        event = try c.decode(ExtensionHookEvent.self, forKey: .event)
        entrypoint = try c.decode(String.self, forKey: .entrypoint)
        args = (try? c.decode([String].self, forKey: .args)) ?? []
    }
}

struct ExtensionManifest: Codable, Equatable {
    var id: String
    var name: String
    var version: String
    var author: String = "Community"
    var description: String = ""
    var icon: String = "puzzlepiece.extension.fill"
    var permissions: [ExtensionPermission] = []
    var timeoutSeconds: Int = 15
    var commands: [ExtensionCommandSpec] = []
    var hooks: [ExtensionHookSpec] = []

    init(
        id: String,
        name: String,
        version: String,
        author: String = "Community",
        description: String = "",
        icon: String = "puzzlepiece.extension.fill",
        permissions: [ExtensionPermission] = [],
        timeoutSeconds: Int = 15,
        commands: [ExtensionCommandSpec] = [],
        hooks: [ExtensionHookSpec] = []
    ) {
        self.id = id
        self.name = name
        self.version = version
        self.author = author
        self.description = description
        self.icon = icon
        self.permissions = permissions
        self.timeoutSeconds = timeoutSeconds
        self.commands = commands
        self.hooks = hooks
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        name = try c.decode(String.self, forKey: .name)
        version = (try? c.decode(String.self, forKey: .version)) ?? "1.0.0"
        author = (try? c.decode(String.self, forKey: .author)) ?? "Community"
        description = (try? c.decode(String.self, forKey: .description)) ?? ""
        icon = (try? c.decode(String.self, forKey: .icon)) ?? "puzzlepiece.extension.fill"
        permissions = (try? c.decode([ExtensionPermission].self, forKey: .permissions)) ?? []
        timeoutSeconds = (try? c.decode(Int.self, forKey: .timeoutSeconds)) ?? 15
        commands = (try? c.decode([ExtensionCommandSpec].self, forKey: .commands)) ?? []
        hooks = (try? c.decode([ExtensionHookSpec].self, forKey: .hooks)) ?? []
    }
}

struct LoadedExtension: Identifiable, Equatable {
    var id: String
    var manifest: ExtensionManifest
    var isBuiltIn: Bool
    var directoryPath: String?
    var loadError: String? = nil

    var isValid: Bool { loadError == nil }
}

struct ExtensionRunRecord: Identifiable, Equatable {
    var id: UUID = UUID()
    var extensionId: String
    var extensionName: String
    var commandTitle: String
    var timestamp: Date = Date()
    var ok: Bool
    var message: String
    var detail: String? = nil
    var outputFilePath: String? = nil
    var durationMs: Int = 0
}

struct ExtensionBridgeAction: Decodable {
    var type: String
    var content: String?
    var title: String?
    var tags: [String]?
    var projectName: String?
    var category: String?
    var summary: String?
    var target: String?
    var docTitle: String?
    var appendContent: String?

    enum CodingKeys: String, CodingKey {
        case type, content, title, tags, category, summary, target
        case projectName = "project_name"
        case docTitle = "doc_title"
        case appendContent = "append_content"
    }
}

struct ExtensionBridgeResponse: Decodable {
    var ok: Bool
    var message: String?
    var error: String?
    var actions: [ExtensionBridgeAction]?
}

// MARK: - Extension Manager (Built-in Native Modules + Isolated External Community Extensions)

@MainActor
final class ExtensionManager: ObservableObject {
    static let shared = ExtensionManager()

    @Published var builtInExtensions: [LoadedExtension] = []
    @Published var externalExtensions: [LoadedExtension] = []
    @Published var runningCommandKey: String? = nil
    @Published var recentRuns: [ExtensionRunRecord] = []
    @Published var hasScreenCapturePermission: Bool = CGPreflightScreenCaptureAccess()

    private weak var boundStore: AppStore?

    static let builtInScreenshotId = "looma.builtin.screenshot"
    static let builtInScreenRecordId = "looma.builtin.screenrecord"
    static let builtInClipboardId = "looma.builtin.clipboard"

    private static let assetTimestampFmt: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyyMMdd-HHmmss"
        return f
    }()

    init() {
        builtInExtensions = Self.makeBuiltInExtensions()
    }

    func bind(store: AppStore) {
        boundStore = store
        refreshScreenCapturePermission()
        reloadExternalExtensions(from: store.extensionsDirectoryURL)
        _ = store.syncGlobalHotkeys()
    }

    @discardableResult
    func refreshScreenCapturePermission() -> Bool {
        let granted = CGPreflightScreenCaptureAccess()
        if hasScreenCapturePermission != granted {
            hasScreenCapturePermission = granted
        }
        return granted
    }

    func requestAndOpenScreenCaptureSettings() {
        _ = CGRequestScreenCaptureAccess()
        openScreenCaptureSettings()
        refreshScreenCapturePermission()
    }

    func openScreenCaptureSettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture") {
            NSWorkspace.shared.open(url)
        }
    }

    func presentScreenCapturePermissionAlert(actionTitle: String) {
        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = "需要开启「屏幕录制」权限才能\(actionTitle)"
        alert.informativeText = """
        macOS 未授予「拾光 · Looma」屏幕录制权限时，系统会自动隐藏其他应用窗口（导致仅能截取桌面壁纸）。

        请前往「系统设置 → 隐私与安全性 → 屏幕录制」打开「拾光 · Looma」。
        如果刚更新过版本且列表中已存在旧项，请先选中它点左下角「−」移除，再点「+」重新添加后重启应用。
        """
        alert.addButton(withTitle: "打开屏幕录制设置")
        alert.addButton(withTitle: "稍后再说")
        if alert.runModal() == .alertFirstButtonReturn {
            openScreenCaptureSettings()
        }
        refreshScreenCapturePermission()
    }

    var allExtensions: [LoadedExtension] {
        builtInExtensions + externalExtensions
    }

    func isEnabled(_ ext: LoadedExtension, in store: AppStore) -> Bool {
        guard ext.isValid else { return false }
        return !store.settings.disabledExtensionIds.contains(ext.id)
    }

    func setEnabled(_ extensionId: String, enabled: Bool, in store: AppStore) {
        withAnimation(DS.springSnappy) {
            if enabled {
                store.settings.disabledExtensionIds.removeAll { $0 == extensionId }
            } else if !store.settings.disabledExtensionIds.contains(extensionId) {
                store.settings.disabledExtensionIds.append(extensionId)
            }
        }
        store.saveToDisk()
        _ = store.syncGlobalHotkeys()
    }

    func triggerGlobalScreenshot(in store: AppStore) {
        guard let ext = builtInExtensions.first(where: { $0.id == Self.builtInScreenshotId }),
              isEnabled(ext, in: store),
              let cmd = ext.manifest.commands.first(where: { $0.id == "capture_annotate" }) else { return }
        Task { @MainActor in
            _ = await runCommand(extensionItem: ext, command: cmd, in: store)
        }
    }

    func triggerGlobalScreenRecord(in store: AppStore) {
        guard let ext = builtInExtensions.first(where: { $0.id == Self.builtInScreenRecordId }),
              isEnabled(ext, in: store),
              let cmd = ext.manifest.commands.first(where: { $0.id == "record_video" }) else { return }
        Task { @MainActor in
            _ = await runCommand(extensionItem: ext, command: cmd, in: store)
        }
    }

    func triggerGlobalClipboard(in store: AppStore) {
        guard let ext = builtInExtensions.first(where: { $0.id == Self.builtInClipboardId }),
              isEnabled(ext, in: store),
              let cmd = ext.manifest.commands.first(where: { $0.id == "capture_clipboard" }) else { return }
        Task { @MainActor in
            _ = await runCommand(extensionItem: ext, command: cmd, in: store)
        }
    }

    func triggerScreenCaptureMode(_ mode: DirectCaptureMode, in store: AppStore) {
        guard let ext = builtInExtensions.first(where: { $0.id == Self.builtInScreenshotId }) else { return }
        switch mode {
        case .ocrToAIInput, .translateInAI:
            let title = mode == .translateInAI ? "框选截图直接翻译" : "框选提字填入 AI 聊天框"
            let syntheticCmd = ExtensionCommandSpec(
                id: mode == .translateInAI ? "screen_translate_ai" : "screen_ocr_ai_input",
                title: title,
                subtitle: "结果直接送入 AI 副驾聊天框",
                icon: mode.instructionIcon
            )
            Task { @MainActor in
                _ = await performInteractiveScreenshotAnnotator(
                    extensionItem: ext,
                    command: syntheticCmd,
                    directMode: mode,
                    in: store,
                    started: Date()
                )
            }
            return
        case .interactive, .askAI, .extractOCR, .pinToScreen:
            let cmdId: String
            switch mode {
            case .interactive: cmdId = "capture_annotate"
            case .askAI: cmdId = "screen_ask_ai"
            case .extractOCR: cmdId = "screen_ocr"
            case .pinToScreen: cmdId = "screen_pin"
            default: cmdId = "capture_annotate"
            }
            let cmd = ext.manifest.commands.first(where: { $0.id == cmdId }) ?? ext.manifest.commands[0]
            Task { @MainActor in
                _ = await runCommand(extensionItem: ext, command: cmd, in: store)
            }
        }
    }

    func enabledCommandPairs(in store: AppStore) -> [(extensionItem: LoadedExtension, command: ExtensionCommandSpec)] {
        var result: [(LoadedExtension, ExtensionCommandSpec)] = []
        for ext in allExtensions where isEnabled(ext, in: store) {
            for cmd in ext.manifest.commands {
                result.append((ext, cmd))
            }
        }
        return result
    }

    // MARK: - Built-in First-Party Native Extensions

    private static func makeBuiltInExtensions() -> [LoadedExtension] {
        let screenshot = LoadedExtension(
            id: builtInScreenshotId,
            manifest: ExtensionManifest(
                id: builtInScreenshotId,
                name: "屏幕截图与标注",
                version: AppVersionInfo.semanticVersion,
                author: "拾光 · Looma 内置",
                description: "框选区域后原地冻结锁定，并在选区下方直接弹出紧凑标注工具栏（画笔 / 框选 / 圆圈 / 箭头 / 荧光笔 / 马赛克 / 文字），支持一键「问 AI」、离线 Vision OCR 提字、多张桌面悬浮钉图与文件保存。",
                icon: "camera.viewfinder",
                permissions: [.screenCapture],
                timeoutSeconds: 120,
                commands: [
                    ExtensionCommandSpec(
                        id: "capture_annotate",
                        title: "框选截图（原地锁定标注）",
                        subtitle: "拖拽选区原地锁定，底部直接标注、问 AI、离线提字或钉在桌面",
                        icon: "crop"
                    ),
                    ExtensionCommandSpec(
                        id: "screen_ask_ai",
                        title: "框选截图问 AI",
                        subtitle: "框选画面直接送入 AI 副驾（多模态原图 + 离线 OCR 自动降级双轨）",
                        icon: "sparkles"
                    ),
                    ExtensionCommandSpec(
                        id: "screen_ocr",
                        title: "框选离线提字 (OCR)",
                        subtitle: "使用 macOS 原生 Vision 离线识别中英文文字并复制到剪贴板",
                        icon: "text.viewfinder"
                    ),
                    ExtensionCommandSpec(
                        id: "screen_pin",
                        title: "框选钉在桌面",
                        subtitle: "将截图置顶悬浮在桌面上方对照（支持多张钉图、滚轮缩放与半透明）",
                        icon: "pin.fill"
                    ),
                    ExtensionCommandSpec(
                        id: "annotate_clipboard_image",
                        title: "标注剪贴板中的图片",
                        subtitle: "把剪贴板图片直接导入标注器二次编辑",
                        icon: "paintbrush.pointed"
                    )
                ]
            ),
            isBuiltIn: true,
            directoryPath: nil
        )

        let screenRecord = LoadedExtension(
            id: builtInScreenRecordId,
            manifest: ExtensionManifest(
                id: builtInScreenRecordId,
                name: "屏幕录制（教程画笔版）",
                version: AppVersionInfo.semanticVersion,
                author: "拾光 · Looma 内置",
                description: "原生 ScreenCaptureKit 静音高清录屏（.mp4）：支持框选区域、指定应用窗口与全屏三种录制方式，录屏期间可随时切换画笔、马克笔、框选、箭头与橡皮擦实时批注讲解。",
                icon: "record.circle",
                permissions: [.screenCapture],
                timeoutSeconds: 600,
                commands: [
                    ExtensionCommandSpec(
                        id: "record_video",
                        title: "开始教程录屏（区域 / 窗口 / 全屏）",
                        subtitle: "静音高清 .mp4 · 支持录屏中实时画笔、马克笔与橡皮擦擦除",
                        icon: "video.badge.plus"
                    )
                ]
            ),
            isBuiltIn: true,
            directoryPath: nil
        )

        let clipboard = LoadedExtension(
            id: builtInClipboardId,
            manifest: ExtensionManifest(
                id: builtInClipboardId,
                name: "剪贴板快收",
                version: AppVersionInfo.semanticVersion,
                author: "拾光 · Looma 内置",
                description: "剪贴板为文字或链接时快速收纳进想法库；若为图片则直接打开标注编辑器供你复制或存为文件，不再往文档库塞空文档。",
                icon: "doc.on.clipboard.fill",
                permissions: [.clipboard, .writeIdeas],
                timeoutSeconds: 10,
                commands: [
                    ExtensionCommandSpec(
                        id: "capture_clipboard",
                        title: "收纳当前剪贴板",
                        subtitle: "文本/链接记入想法库，图片进入悬浮标注编辑器",
                        icon: "tray.and.arrow.down"
                    )
                ]
            ),
            isBuiltIn: true,
            directoryPath: nil
        )

        return [screenshot, screenRecord, clipboard]
    }

    // MARK: - Discovery & Loading of External Local Extensions

    func reloadExternalExtensions(from extensionsDir: URL) {
        let fm = FileManager.default
        guard fm.fileExists(atPath: extensionsDir.path),
              let entries = try? fm.contentsOfDirectory(
                at: extensionsDir,
                includingPropertiesForKeys: [.isDirectoryKey],
                options: [.skipsHiddenFiles]
              ) else {
            externalExtensions = []
            return
        }

        var loaded: [LoadedExtension] = []
        let decoder = JSONDecoder()

        for entry in entries.sorted(by: { $0.lastPathComponent.localizedCaseInsensitiveCompare($1.lastPathComponent) == .orderedAscending }) {
            let isDir = (try? entry.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) ?? false
            guard isDir else { continue }

            let manifestURL = entry.appendingPathComponent("manifest.json")
            guard fm.fileExists(atPath: manifestURL.path) else { continue }

            do {
                let data = try Data(contentsOf: manifestURL)
                let manifest = try decoder.decode(ExtensionManifest.self, from: data)
                let cleanId = manifest.id.trimmingCharacters(in: .whitespacesAndNewlines)
                let cleanName = manifest.name.trimmingCharacters(in: .whitespacesAndNewlines)
                if cleanId.isEmpty || cleanName.isEmpty {
                    throw NSError(domain: "LoomaExtension", code: 1, userInfo: [NSLocalizedDescriptionKey: "manifest.json 缺少有效的 id 或 name 字段"])
                }
                loaded.append(LoadedExtension(
                    id: cleanId,
                    manifest: manifest,
                    isBuiltIn: false,
                    directoryPath: entry.path,
                    loadError: nil
                ))
            } catch {
                let fallbackId = "invalid.\(entry.lastPathComponent)"
                let placeholderManifest = ExtensionManifest(
                    id: fallbackId,
                    name: entry.lastPathComponent,
                    version: "0.0.0",
                    author: "未知",
                    description: "manifest.json 解析失败",
                    icon: "exclamationmark.triangle.fill"
                )
                loaded.append(LoadedExtension(
                    id: fallbackId,
                    manifest: placeholderManifest,
                    isBuiltIn: false,
                    directoryPath: entry.path,
                    loadError: error.localizedDescription
                ))
            }
        }

        externalExtensions = loaded
    }

    // MARK: - Install, Sample Scaffold & Uninstall

    @discardableResult
    func installExternalExtension(from sourceFolder: URL, into store: AppStore) -> (ok: Bool, message: String) {
        let fm = FileManager.default
        let manifestURL = sourceFolder.appendingPathComponent("manifest.json")
        guard fm.fileExists(atPath: manifestURL.path) else {
            return (false, "所选文件夹内未找到 manifest.json")
        }

        do {
            let data = try Data(contentsOf: manifestURL)
            let manifest = try JSONDecoder().decode(ExtensionManifest.self, from: data)
            let safeFolderName = sanitizeFolderName(manifest.id)
            guard !safeFolderName.isEmpty else {
                return (false, "manifest.json 中的 id 格式无效")
            }

            let extRoot = store.extensionsDirectoryURL
            try fm.createDirectory(at: extRoot, withIntermediateDirectories: true)
            let destURL = extRoot.appendingPathComponent(safeFolderName, isDirectory: true)
            if sourceFolder.standardizedFileURL == destURL.standardizedFileURL {
                reloadExternalExtensions(from: extRoot)
                return (true, "扩展「\(manifest.name)」已在扩展目录中并重新加载")
            }
            if fm.fileExists(atPath: destURL.path) {
                try fm.removeItem(at: destURL)
            }
            try fm.copyItem(at: sourceFolder, to: destURL)
            reloadExternalExtensions(from: extRoot)
            _ = store.syncGlobalHotkeys()
            store.showToast(message: "已安装扩展「\(manifest.name)」", detail: "v\(manifest.version)", accent: .success)
            return (true, "已安装扩展「\(manifest.name)」v\(manifest.version)")
        } catch {
            return (false, "安装失败：\(error.localizedDescription)")
        }
    }

    @discardableResult
    func createSampleExtension(in store: AppStore) -> (ok: Bool, message: String) {
        let fm = FileManager.default
        let extRoot = store.extensionsDirectoryURL
        let sampleDir = extRoot.appendingPathComponent("looma-daily-digest", isDirectory: true)

        do {
            try fm.createDirectory(at: sampleDir, withIntermediateDirectories: true)

            let manifestJSON = """
            {
              "id": "community.looma.daily-digest",
              "name": "每日工作区简报（示例扩展）",
              "version": "1.0.0",
              "author": "Looma Open Source",
              "description": "开源社区扩展示例：读取当前工作区的待跟进任务、项目与想法，自动生成一篇结构化 Markdown 每日简报。",
              "icon": "doc.text.magnifyingglass",
              "permissions": ["read:workspace", "write:documents", "exec:script"],
              "timeoutSeconds": 15,
              "commands": [
                {
                  "id": "generate-digest",
                  "title": "生成今日工作区简报",
                  "subtitle": "汇总进行中项目、今日待跟进与待整理灵感至新文档",
                  "icon": "sparkles.rectangle.stack",
                  "entrypoint": "run.py",
                  "args": [],
                  "acceptsInput": true,
                  "inputPlaceholder": "可选：补充今日重点主题（留空自动生成）"
                }
              ],
              "hooks": []
            }
            """

            let pythonScript = """
            #!/usr/bin/env python3
            import datetime
            import json
            import sys


            def main():
                raw = sys.stdin.read().strip()
                payload = json.loads(raw) if raw else {}
                ctx = payload.get("context", {})
                ws = ctx.get("workspaceSummary", {})
                focus = (payload.get("input") or "").strip()

                today = datetime.date.today().strftime("%Y-%m-%d")
                projects = ws.get("activeProjects", [])
                followups = ws.get("todayFollowUps", [])
                ideas = ws.get("recentIdeas", [])

                lines = [
                    f"# 每日工作区简报 · {today}",
                    "",
                    f"> 由开源扩展示例 `community.looma.daily-digest` 自动生成。",
                ]
                if focus:
                    lines += ["", f"## 今日重点焦点", f"- {focus}"]

                lines += ["", f"## 今日待跟进 ({len(followups)})"]
                if followups:
                    for t in followups:
                        proj = t.get("projectName") or "未关联项目"
                        lines.append(f"- [ ] **{t.get('title', '')}**（{proj}）")
                else:
                    lines.append("- 今日暂无到期跟进项，节奏从容。")

                lines += ["", f"## 进行中的项目 ({len(projects)})"]
                if projects:
                    for p in projects:
                        cat = f" · {p['category']}" if p.get("category") else ""
                        lines.append(
                            f"- **{p.get('name', '')}**{cat}（已完成 {p.get('doneCount', 0)}/{p.get('totalCount', 0)}）"
                        )
                        if p.get("resumeNote"):
                            lines.append(f"  - 下次继续：{p['resumeNote']}")
                else:
                    lines.append("- 暂无进行中的项目。")

                lines += ["", f"## 待整理灵感 ({len(ideas)})"]
                if ideas:
                    for idea in ideas[:5]:
                        lines.append(f"- {idea.get('content', '')}")
                else:
                    lines.append("- 想法库当前清爽无积压。")

                response = {
                    "ok": True,
                    "message": f"已生成「每日工作区简报 · {today}」",
                    "actions": [
                        {
                            "type": "create_document",
                            "title": f"每日工作区简报 · {today}",
                            "content": "\\n".join(lines) + "\\n",
                        },
                        {
                            "type": "open_destination",
                            "target": "documents",
                        },
                    ],
                }
                sys.stdout.write(json.dumps(response, ensure_ascii=False))


            if __name__ == "__main__":
                main()
            """

            try manifestJSON.write(to: sampleDir.appendingPathComponent("manifest.json"), atomically: true, encoding: .utf8)
            let scriptURL = sampleDir.appendingPathComponent("run.py")
            try pythonScript.write(to: scriptURL, atomically: true, encoding: .utf8)
            try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: scriptURL.path)

            reloadExternalExtensions(from: extRoot)
            store.showToast(message: "已生成示例外部扩展", detail: "每日工作区简报 (run.py)", accent: .success)
            return (true, "已在 extensions/looma-daily-digest 生成示例扩展")
        } catch {
            return (false, "生成示例扩展失败：\(error.localizedDescription)")
        }
    }

    func uninstallExternalExtension(_ ext: LoadedExtension, from store: AppStore) {
        guard !ext.isBuiltIn, let path = ext.directoryPath else { return }
        let extRoot = store.extensionsDirectoryURL.standardizedFileURL.path
        let targetStd = URL(fileURLWithPath: path).standardizedFileURL
        guard targetStd.path.hasPrefix(extRoot + "/") else { return }
        try? FileManager.default.removeItem(at: targetStd)
        store.settings.disabledExtensionIds.removeAll { $0 == ext.id }
        let prefix = "\(ext.id)::"
        store.settings.externalExtensionShortcuts = store.settings.externalExtensionShortcuts.filter { !$0.key.hasPrefix(prefix) }
        store.saveToDisk()
        reloadExternalExtensions(from: store.extensionsDirectoryURL)
        _ = store.syncGlobalHotkeys()
        store.showToast(message: "已卸载扩展「\(ext.manifest.name)」", accent: .neutral)
    }

    // MARK: - Command Execution

    func runCommand(
        extensionItem: LoadedExtension,
        command: ExtensionCommandSpec,
        userInput: String = "",
        in store: AppStore
    ) async -> ExtensionRunRecord {
        let key = "\(extensionItem.id)::\(command.id)"
        runningCommandKey = key
        let started = Date()
        defer {
            if runningCommandKey == key {
                runningCommandKey = nil
            }
        }

        let record: ExtensionRunRecord
        if extensionItem.isBuiltIn {
            record = await runBuiltInCommand(
                extensionItem: extensionItem,
                command: command,
                in: store,
                started: started
            )
        } else {
            record = await runExternalCommand(
                extensionItem: extensionItem,
                command: command,
                userInput: userInput,
                in: store,
                started: started
            )
        }

        recentRuns.insert(record, at: 0)
        if recentRuns.count > 20 {
            recentRuns = Array(recentRuns.prefix(20))
        }
        return record
    }

    // MARK: - Built-in Native Commands Implementation

    private func runBuiltInCommand(
        extensionItem: LoadedExtension,
        command: ExtensionCommandSpec,
        in store: AppStore,
        started: Date
    ) async -> ExtensionRunRecord {
        switch (extensionItem.id, command.id) {
        case (Self.builtInScreenshotId, "capture_annotate"):
            return await performInteractiveScreenshotAnnotator(extensionItem: extensionItem, command: command, directMode: .interactive, in: store, started: started)

        case (Self.builtInScreenshotId, "screen_ask_ai"):
            return await performInteractiveScreenshotAnnotator(extensionItem: extensionItem, command: command, directMode: .askAI, in: store, started: started)

        case (Self.builtInScreenshotId, "screen_ocr"):
            return await performInteractiveScreenshotAnnotator(extensionItem: extensionItem, command: command, directMode: .extractOCR, in: store, started: started)

        case (Self.builtInScreenshotId, "screen_pin"):
            return await performInteractiveScreenshotAnnotator(extensionItem: extensionItem, command: command, directMode: .pinToScreen, in: store, started: started)

        case (Self.builtInScreenshotId, "annotate_clipboard_image"):
            return performAnnotateClipboardImage(extensionItem: extensionItem, command: command, in: store, started: started)

        case (Self.builtInScreenRecordId, "record_video"):
            return await performNativeScreenRecording(extensionItem: extensionItem, command: command, in: store, started: started)

        case (Self.builtInClipboardId, "capture_clipboard"):
            return performClipboardCapture(extensionItem: extensionItem, command: command, in: store, started: started)

        default:
            return ExtensionRunRecord(
                extensionId: extensionItem.id,
                extensionName: extensionItem.manifest.name,
                commandTitle: command.title,
                ok: false,
                message: "未知的内置扩展命令",
                durationMs: elapsedMs(since: started)
            )
        }
    }

    private func performInteractiveScreenshotAnnotator(
        extensionItem: LoadedExtension,
        command: ExtensionCommandSpec,
        directMode: DirectCaptureMode = .interactive,
        in store: AppStore,
        started: Date
    ) async -> ExtensionRunRecord {
        if LiveScreenCaptureController.shared.isPresenting {
            return ExtensionRunRecord(
                extensionId: extensionItem.id,
                extensionName: extensionItem.manifest.name,
                commandTitle: command.title,
                ok: true,
                message: "截图选区已在当前屏幕激活",
                durationMs: elapsedMs(since: started)
            )
        }

        // 1. Check macOS Screen Recording TCC permission upfront so screenshots NEVER silently fall back to wallpaper only
        if !refreshScreenCapturePermission() {
            _ = CGRequestScreenCaptureAccess()
            presentScreenCapturePermissionAlert(actionTitle: "完整截取所有应用窗口")
            return ExtensionRunRecord(
                extensionId: extensionItem.id,
                extensionName: extensionItem.manifest.name,
                commandTitle: command.title,
                ok: false,
                message: "尚未获得系统「屏幕录制」权限",
                detail: "请在「系统设置 → 隐私与安全性 → 屏幕录制」授权「拾光 · Looma」（更新版本后请移除旧项并重新添加）",
                durationMs: elapsedMs(since: started)
            )
        }

        // 2. Dismiss transient Looma floating panels synchronously so nothing obstructs drag selection or appears in the shot
        GlobalOverlayController.shared.hideAllOverlaysImmediately()
        store.isQuickSwitcherOpen = false
        store.isSpotlightOpen = false
        try? await Task.sleep(nanoseconds: 90_000_000)

        // 3. Capture full-Retina screen snapshot via ScreenCaptureKit & launch in-place locked overlay
        do {
            try await LiveScreenCaptureController.shared.startCapture(
                appearance: store.settings.appearance,
                directMode: directMode
            ) { [weak self] action, pngData in
                guard let self else { return }
                self.handleAnnotatorOutput(
                    action: action,
                    pngData: pngData,
                    extensionItem: extensionItem,
                    commandTitle: command.title,
                    in: store
                )
            }

            return ExtensionRunRecord(
                extensionId: extensionItem.id,
                extensionName: extensionItem.manifest.name,
                commandTitle: command.title,
                ok: true,
                message: "已进入原地框选截图（释放后锁定选区并弹出底部工具栏）",
                detail: "支持 Esc 随时取消 · 双击或按 ↩ 复制到剪贴板 · ⌘S 保存文件",
                durationMs: elapsedMs(since: started)
            )
        } catch LiveScreenCaptureController.CaptureLaunchError.permissionDenied {
            refreshScreenCapturePermission()
            presentScreenCapturePermissionAlert(actionTitle: "完整截取所有应用窗口")
            return ExtensionRunRecord(
                extensionId: extensionItem.id,
                extensionName: extensionItem.manifest.name,
                commandTitle: command.title,
                ok: false,
                message: "需要开启系统「屏幕录制」权限",
                detail: "请在系统设置授权后重试",
                durationMs: elapsedMs(since: started)
            )
        } catch {
            store.showToast(message: "启动截图失败", detail: error.localizedDescription, accent: .warning)
            return ExtensionRunRecord(
                extensionId: extensionItem.id,
                extensionName: extensionItem.manifest.name,
                commandTitle: command.title,
                ok: false,
                message: "截图启动失败：\(error.localizedDescription)",
                durationMs: elapsedMs(since: started)
            )
        }
    }

    private func performAnnotateClipboardImage(
        extensionItem: LoadedExtension,
        command: ExtensionCommandSpec,
        in store: AppStore,
        started: Date
    ) -> ExtensionRunRecord {
        guard let nsImage = NSImage(pasteboard: NSPasteboard.general),
              let cgImage = cgImageFrom(nsImage) else {
            store.showToast(message: "剪贴板中暂无图片", detail: "请先复制一张图片或直接使用框选截图", accent: .warning)
            return ExtensionRunRecord(
                extensionId: extensionItem.id,
                extensionName: extensionItem.manifest.name,
                commandTitle: command.title,
                ok: false,
                message: "当前剪贴板中未检测到图片",
                durationMs: elapsedMs(since: started)
            )
        }

        presentAnnotator(
            image: nsImage,
            cgImage: cgImage,
            extensionItem: extensionItem,
            commandTitle: command.title,
            in: store
        )

        return ExtensionRunRecord(
            extensionId: extensionItem.id,
            extensionName: extensionItem.manifest.name,
            commandTitle: command.title,
            ok: true,
            message: "已将剪贴板图片载入标注编辑器（\(cgImage.width) × \(cgImage.height) px）",
            durationMs: elapsedMs(since: started)
        )
    }

    private func presentAnnotator(
        image: NSImage,
        cgImage: CGImage,
        extensionItem: LoadedExtension,
        commandTitle: String,
        in store: AppStore
    ) {
        let saveDisplay = store.abbreviatedMediaSaveDisplay + "/screenshots"
        ScreenshotAnnotatorController.shared.present(
            image: image,
            cgImage: cgImage,
            defaultSaveDirDisplay: saveDisplay,
            appearance: store.settings.appearance
        ) { [weak self] action, pngData in
            guard let self else { return }
            self.handleAnnotatorOutput(
                action: action,
                pngData: pngData,
                extensionItem: extensionItem,
                commandTitle: commandTitle,
                in: store
            )
        }
    }

    private func handleAnnotatorOutput(
        action: ScreenshotOutputAction,
        pngData: Data?,
        extensionItem: LoadedExtension,
        commandTitle: String,
        in store: AppStore
    ) {
        switch action {
        case .cancel:
            return

        case .copyToClipboard:
            guard let pngData, copyPNGToClipboard(pngData) else { return }
            store.showToast(message: "已复制标注截图到剪贴板", detail: "可直接 ⌘V 粘贴到任意应用", accent: .success)
            appendRunRecord(ExtensionRunRecord(
                extensionId: extensionItem.id,
                extensionName: extensionItem.manifest.name,
                commandTitle: commandTitle,
                ok: true,
                message: "已复制到系统剪贴板"
            ))

        case .saveToDefaultFolder:
            guard let pngData, let savedURL = writeScreenshotToDefaultFolder(pngData, in: store) else { return }
            store.showToast(message: "截图已保存为本地文件", detail: savedURL.lastPathComponent, accent: .success)
            appendRunRecord(ExtensionRunRecord(
                extensionId: extensionItem.id,
                extensionName: extensionItem.manifest.name,
                commandTitle: commandTitle,
                ok: true,
                message: "已保存截图文件：\(savedURL.lastPathComponent)",
                detail: savedURL.path,
                outputFilePath: savedURL.path
            ))

        case .saveAndCopy:
            guard let pngData else { return }
            _ = copyPNGToClipboard(pngData)
            if let savedURL = writeScreenshotToDefaultFolder(pngData, in: store) {
                store.showToast(message: "已保存文件并复制到剪贴板", detail: savedURL.lastPathComponent, accent: .success)
                appendRunRecord(ExtensionRunRecord(
                    extensionId: extensionItem.id,
                    extensionName: extensionItem.manifest.name,
                    commandTitle: commandTitle,
                    ok: true,
                    message: "已保存并复制：\(savedURL.lastPathComponent)",
                    detail: savedURL.path,
                    outputFilePath: savedURL.path
                ))
            }

        case .saveAs(let targetURL):
            guard let pngData else { return }
            do {
                try pngData.write(to: targetURL, options: [.atomic])
                store.showToast(message: "截图已另存为", detail: targetURL.lastPathComponent, accent: .success)
                appendRunRecord(ExtensionRunRecord(
                    extensionId: extensionItem.id,
                    extensionName: extensionItem.manifest.name,
                    commandTitle: commandTitle,
                    ok: true,
                    message: "已另存为：\(targetURL.lastPathComponent)",
                    detail: targetURL.path,
                    outputFilePath: targetURL.path
                ))
            } catch {
                store.showToast(message: "保存截图失败", detail: error.localizedDescription, accent: .warning)
            }

        case .saveToIdea:
            guard let pngData, let savedURL = writeScreenshotToDefaultFolder(pngData, in: store) else { return }
            let timeLabel = DateHelper.fullDateTime(Date())
            let txId = store.beginTransaction()
            let portableRef: String = {
                let rootPath = URL(fileURLWithPath: store.dataDirectoryPath).standardizedFileURL.path
                let savedPath = savedURL.standardizedFileURL.path
                if savedPath.hasPrefix(rootPath + "/") {
                    return String(savedPath.dropFirst(rootPath.count + 1))
                }
                return savedPath
            }()
            if let idea = store.addQuickIdea("屏幕截图 · \(timeLabel)", recordUndo: false) {
                store.updateIdea(idea.id, notes: "本地截图：`\(portableRef)`", tags: ["截图"])
            }
            store.commitTransaction(txId)
            store.showToast(message: "截图已保存并附记到想法库", detail: savedURL.lastPathComponent, accent: .success, canUndo: true)
            appendRunRecord(ExtensionRunRecord(
                extensionId: extensionItem.id,
                extensionName: extensionItem.manifest.name,
                commandTitle: commandTitle,
                ok: true,
                message: "已保存截图并记入想法库",
                detail: portableRef,
                outputFilePath: savedURL.path
            ))

        case .askAI:
            guard let pngData else { return }
            AIEngine.shared.attachScreenshotAndOpen(pngData: pngData, label: "屏幕截图", store: store)
            appendRunRecord(ExtensionRunRecord(
                extensionId: extensionItem.id,
                extensionName: extensionItem.manifest.name,
                commandTitle: commandTitle,
                ok: true,
                message: "已将截图送入 AI 副驾（多模态 / 离线 OCR 双轨）"
            ))

        case .extractOCR:
            guard let pngData else { return }
            performOfflineOCROnImageData(pngData, extensionItem: extensionItem, commandTitle: commandTitle, in: store)

        case .ocrToAIInput:
            guard let pngData else { return }
            Task { @MainActor in
                do {
                    let result = try await OfflineOCRService.recognizeText(fromPNGData: pngData)
                    let cleaned = result.text.trimmingCharacters(in: .whitespacesAndNewlines)
                    if cleaned.isEmpty {
                        store.showToast(message: "未识别到清晰文字", detail: "已改为附带截图送入 AI 输入框", accent: .warning)
                        AIEngine.shared.attachScreenshotAndOpen(pngData: pngData, label: "屏幕截图", store: store)
                    } else {
                        AIEngine.shared.attachOCRTextToInputAndOpen(cleaned, store: store)
                    }
                } catch {
                    AIEngine.shared.attachScreenshotAndOpen(pngData: pngData, label: "屏幕截图", store: store)
                }
            }

        case .translateInAI:
            guard let pngData else { return }
            AIEngine.shared.attachScreenshotAndTranslateDirectly(pngData: pngData, store: store)

        case .pinToScreen(let screenRect):
            guard let pngData else { return }
            pinImageDataToScreen(pngData, initialScreenRect: screenRect, extensionItem: extensionItem, commandTitle: commandTitle, in: store)
        }
    }

    func performOfflineOCROnImageData(
        _ pngData: Data,
        extensionItem: LoadedExtension? = nil,
        commandTitle: String = "离线 OCR 提字",
        in store: AppStore
    ) {
        Task { @MainActor in
            do {
                let result = try await OfflineOCRService.recognizeText(fromPNGData: pngData)
                let cleaned = result.text.trimmingCharacters(in: .whitespacesAndNewlines)
                if cleaned.isEmpty {
                    store.showToast(message: "未识别到清晰文字", detail: "请尝试框选文字对比度更高的区域", accent: .warning)
                    return
                }
                let pb = NSPasteboard.general
                pb.clearContents()
                pb.setString(cleaned, forType: .string)
                let preview = cleaned.replacingOccurrences(of: "\n", with: " ")
                let snippet = preview.count > 42 ? String(preview.prefix(41)) + "…" : preview
                store.showToast(
                    message: "离线提字已复制（\(result.lineCount) 行 · \(result.elapsedMs)ms）",
                    detail: snippet,
                    accent: .success,
                    canUndo: false
                )
                if let ext = extensionItem {
                    self.appendRunRecord(ExtensionRunRecord(
                        extensionId: ext.id,
                        extensionName: ext.manifest.name,
                        commandTitle: commandTitle,
                        ok: true,
                        message: "已离线提取 \(result.lineCount) 行文字并复制到剪贴板（\(result.elapsedMs)ms）",
                        detail: snippet
                    ))
                }
            } catch {
                store.showToast(message: "离线文字识别失败", detail: error.localizedDescription, accent: .warning)
            }
        }
    }

    func pinImageDataToScreen(
        _ pngData: Data,
        initialScreenRect: NSRect? = nil,
        extensionItem: LoadedExtension? = nil,
        commandTitle: String = "钉在桌面",
        in store: AppStore
    ) {
        let pinId = PinnedImageOverlayManager.shared.pinImage(
            pngData: pngData,
            initialScreenRect: initialScreenRect,
            onAskAI: { data in
                AIEngine.shared.attachScreenshotAndOpen(pngData: data, label: "桌面钉图", store: store)
            },
            onExtractOCR: { [weak self] data in
                self?.performOfflineOCROnImageData(data, in: store)
            },
            onSaveFile: { [weak self] data in
                guard let self, let savedURL = self.writeScreenshotToDefaultFolder(data, in: store) else { return }
                store.showToast(message: "钉图已保存为本地文件", detail: savedURL.lastPathComponent, accent: .success)
            },
            onTranslateBlocks: { blocks in
                try await AIEngine.shared.translateOCRBlocks(blocks, store: store)
            }
        )
        guard pinId != nil else { return }
        let count = PinnedImageOverlayManager.shared.activeCount
        let isRoll = store.settings.pinMultiCardMode == .photoRoll && count > 1
        store.showToast(
            message: isRoll ? "已合入桌面相片卷（共 \(count) 张）" : "已按 1:1 原尺寸钉在桌面（共 \(count) 张）",
            detail: "拖四边/四角等比缩放 · 悬停显示控制条与缩略图 · 悬停或选中按 Esc / ⌫ 仅删此张",
            accent: .success,
            canUndo: false
        )
        if let ext = extensionItem {
            appendRunRecord(ExtensionRunRecord(
                extensionId: ext.id,
                extensionName: ext.manifest.name,
                commandTitle: commandTitle,
                ok: true,
                message: "已钉在桌面置顶悬浮（当前活跃 \(count) 张钉图）"
            ))
        }
    }

    private func writeScreenshotToDefaultFolder(_ pngData: Data, in store: AppStore) -> URL? {
        let dir = store.screenshotsDirectoryURL
        let stamp = Self.assetTimestampFmt.string(from: Date())
        let outURL = dir.appendingPathComponent("shot-\(stamp).png")
        do {
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            try pngData.write(to: outURL, options: [.atomic])
            return outURL
        } catch {
            store.showToast(message: "写入截图文件失败", detail: error.localizedDescription, accent: .warning)
            return nil
        }
    }

    private func copyPNGToClipboard(_ pngData: Data) -> Bool {
        let pb = NSPasteboard.general
        pb.clearContents()
        let ok = pb.setData(pngData, forType: .png)
        if let img = NSImage(data: pngData), let tiff = img.tiffRepresentation {
            pb.setData(tiff, forType: .tiff)
        }
        return ok
    }

    private func cgImageFrom(_ image: NSImage) -> CGImage? {
        if let tiff = image.tiffRepresentation,
           let rep = NSBitmapImageRep(data: tiff),
           let cg = rep.cgImage {
            return cg
        }
        var rect = NSRect(origin: .zero, size: image.size)
        return image.cgImage(forProposedRect: &rect, context: nil, hints: nil)
    }

    private func appendRunRecord(_ record: ExtensionRunRecord) {
        recentRuns.insert(record, at: 0)
        if recentRuns.count > 20 {
            recentRuns = Array(recentRuns.prefix(20))
        }
    }

    private func performNativeScreenRecording(
        extensionItem: LoadedExtension,
        command: ExtensionCommandSpec,
        in store: AppStore,
        started: Date
    ) async -> ExtensionRunRecord {
        // If already recording, invoking the command / hotkey again stops and saves cleanly!
        if LiveScreenRecorderController.shared.isRecordingNow {
            await LiveScreenRecorderController.shared.stopRecordingAndSave()
            return ExtensionRunRecord(
                extensionId: extensionItem.id,
                extensionName: extensionItem.manifest.name,
                commandTitle: command.title,
                ok: true,
                message: "正在结束录制并封装视频…",
                durationMs: elapsedMs(since: started)
            )
        }

        if !refreshScreenCapturePermission() {
            _ = CGRequestScreenCaptureAccess()
            presentScreenCapturePermissionAlert(actionTitle: "录制屏幕与应用窗口视频")
            return ExtensionRunRecord(
                extensionId: extensionItem.id,
                extensionName: extensionItem.manifest.name,
                commandTitle: command.title,
                ok: false,
                message: "尚未获得系统「屏幕录制」权限",
                detail: "请在「系统设置 → 隐私与安全性 → 屏幕录制」授权「拾光 · Looma」",
                durationMs: elapsedMs(since: started)
            )
        }

        GlobalOverlayController.shared.hideAllOverlaysImmediately()
        store.isQuickSwitcherOpen = false
        store.isSpotlightOpen = false
        try? await Task.sleep(nanoseconds: 90_000_000)

        let dir = store.recordingsDirectoryURL
        let stamp = Self.assetTimestampFmt.string(from: Date())
        let outURL = dir.appendingPathComponent("rec-\(stamp).mp4")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)

        await LiveScreenRecorderController.shared.startFlow(
            outputURL: outURL,
            appearance: store.settings.appearance
        ) { [weak self] outcome in
            guard let self else { return }
            switch outcome {
            case .saved(let savedURL, let durationSeconds, let targetSummary):
                let sizeBytes = (try? FileManager.default.attributesOfItem(atPath: savedURL.path)[.size] as? Int) ?? 0
                let sizeMB = String(format: "%.2f MB", Double(sizeBytes) / (1024.0 * 1024.0))
                store.showToast(
                    message: "教程录屏已保存（\(durationSeconds)秒 · \(sizeMB)）",
                    detail: savedURL.lastPathComponent,
                    accent: .success,
                    canUndo: false
                )
                self.appendRunRecord(ExtensionRunRecord(
                    extensionId: extensionItem.id,
                    extensionName: extensionItem.manifest.name,
                    commandTitle: command.title,
                    ok: true,
                    message: "已保存静音录屏（\(targetSummary) · \(durationSeconds)秒 · \(sizeMB)）",
                    detail: savedURL.path,
                    outputFilePath: savedURL.path
                ))

            case .cancelled:
                self.appendRunRecord(ExtensionRunRecord(
                    extensionId: extensionItem.id,
                    extensionName: extensionItem.manifest.name,
                    commandTitle: command.title,
                    ok: true,
                    message: "已取消屏幕录制"
                ))

            case .failed(let errMsg):
                store.showToast(message: "屏幕录制失败", detail: errMsg, accent: .warning)
                self.appendRunRecord(ExtensionRunRecord(
                    extensionId: extensionItem.id,
                    extensionName: extensionItem.manifest.name,
                    commandTitle: command.title,
                    ok: false,
                    message: "屏幕录制失败",
                    detail: errMsg
                ))
            }
        }

        return ExtensionRunRecord(
            extensionId: extensionItem.id,
            extensionName: extensionItem.manifest.name,
            commandTitle: command.title,
            ok: true,
            message: "已进入教程录屏模式（支持框选 / 应用窗口 / 全屏与实时画笔、马克笔、橡皮擦）",
            detail: "点击悬浮栏「停止」或顶部菜单栏红色计时即可结束并保存为 .mp4",
            durationMs: elapsedMs(since: started)
        )
    }

    private func performClipboardCapture(
        extensionItem: LoadedExtension,
        command: ExtensionCommandSpec,
        in store: AppStore,
        started: Date
    ) -> ExtensionRunRecord {
        let pb = NSPasteboard.general

        // 1. Clipboard holds an image -> open directly in Screenshot Annotator (never spam Documents!)
        if let image = NSImage(pasteboard: pb), let cgImage = cgImageFrom(image) {
            presentAnnotator(
                image: image,
                cgImage: cgImage,
                extensionItem: extensionItem,
                commandTitle: "标注剪贴板图片",
                in: store
            )
            return ExtensionRunRecord(
                extensionId: extensionItem.id,
                extensionName: extensionItem.manifest.name,
                commandTitle: command.title,
                ok: true,
                message: "检测到剪贴板图片，已打开悬浮标注编辑器",
                durationMs: elapsedMs(since: started)
            )
        }

        // 2. Clipboard holds text / URL -> save cleanly to Ideas
        let text = (pb.string(forType: .string) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else {
            store.showToast(message: "当前剪贴板为空", detail: "没有可收纳的文字、链接或图片", accent: .warning)
            return ExtensionRunRecord(
                extensionId: extensionItem.id,
                extensionName: extensionItem.manifest.name,
                commandTitle: command.title,
                ok: false,
                message: "当前剪贴板为空，没有可收纳的文字或图片",
                durationMs: elapsedMs(since: started)
            )
        }

        let lines = text.components(separatedBy: .newlines).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        let headline = lines.first ?? text
        let summaryTitle = headline.count > 90 ? String(headline.prefix(90)) + "…" : headline
        let extraNotes = text.count > summaryTitle.count ? text : ""
        let urls = extractURLs(from: text)

        let txId = store.beginTransaction()
        if let idea = store.addQuickIdea(summaryTitle, recordUndo: false) {
            store.updateIdea(idea.id, notes: extraNotes, tags: ["剪贴板"], links: urls)
        }
        store.commitTransaction(txId)
        store.showToast(message: "已收纳剪贴板内容到想法库", detail: summaryTitle, accent: .success, canUndo: true)

        return ExtensionRunRecord(
            extensionId: extensionItem.id,
            extensionName: extensionItem.manifest.name,
            commandTitle: command.title,
            ok: true,
            message: "已收纳为新想法",
            detail: summaryTitle,
            durationMs: elapsedMs(since: started)
        )
    }

    // MARK: - Isolated External Extension Execution (JSON-over-stdin / stdout)

    private func runExternalCommand(
        extensionItem: LoadedExtension,
        command: ExtensionCommandSpec,
        userInput: String,
        in store: AppStore,
        started: Date
    ) async -> ExtensionRunRecord {
        guard let dirPath = extensionItem.directoryPath else {
            return ExtensionRunRecord(
                extensionId: extensionItem.id,
                extensionName: extensionItem.manifest.name,
                commandTitle: command.title,
                ok: false,
                message: "扩展目录不存在",
                durationMs: elapsedMs(since: started)
            )
        }

        guard let entryURL = resolveSafeEntrypoint(command.entrypoint, inside: URL(fileURLWithPath: dirPath, isDirectory: true)) else {
            return ExtensionRunRecord(
                extensionId: extensionItem.id,
                extensionName: extensionItem.manifest.name,
                commandTitle: command.title,
                ok: false,
                message: "入口脚本无效或越界：\(command.entrypoint)",
                durationMs: elapsedMs(since: started)
            )
        }

        let payloadData = buildBridgeInputJSON(
            extensionItem: extensionItem,
            commandId: command.id,
            event: nil,
            userInput: userInput,
            eventPayload: nil,
            store: store
        )

        let (execPath, execArgs) = resolveExecutableAndArgs(for: entryURL, extraArgs: command.args)
        let timeout = max(2, min(60, extensionItem.manifest.timeoutSeconds))

        let result = await Self.runSubprocess(
            executable: execPath,
            arguments: execArgs,
            workingDirectory: dirPath,
            stdinData: payloadData,
            timeoutSeconds: timeout
        )

        if result.timedOut {
            return ExtensionRunRecord(
                extensionId: extensionItem.id,
                extensionName: extensionItem.manifest.name,
                commandTitle: command.title,
                ok: false,
                message: "扩展运行超时（超过 \(timeout) 秒已自动终止）",
                durationMs: elapsedMs(since: started)
            )
        }

        guard result.exitCode == 0 else {
            let errDetail = result.stderrText.isEmpty ? "退出码 \(result.exitCode)" : result.stderrText
            return ExtensionRunRecord(
                extensionId: extensionItem.id,
                extensionName: extensionItem.manifest.name,
                commandTitle: command.title,
                ok: false,
                message: "扩展运行失败",
                detail: String(errDetail.prefix(240)),
                durationMs: elapsedMs(since: started)
            )
        }

        return applyBridgeOutput(
            stdoutData: result.stdoutData,
            extensionItem: extensionItem,
            commandTitle: command.title,
            in: store,
            started: started
        )
    }

    // MARK: - Asynchronous Lifecycle Hook Dispatch

    func dispatchHook(_ event: ExtensionHookEvent, payload: [String: Any], in store: AppStore) {
        let subscribers = externalExtensions.filter { ext in
            isEnabled(ext, in: store) && ext.manifest.hooks.contains(where: { $0.event == event })
        }
        guard !subscribers.isEmpty else { return }

        for ext in subscribers {
            guard let dirPath = ext.directoryPath else { continue }
            for hook in ext.manifest.hooks where hook.event == event {
                guard let entryURL = resolveSafeEntrypoint(hook.entrypoint, inside: URL(fileURLWithPath: dirPath, isDirectory: true)) else {
                    continue
                }
                let stdinData = buildBridgeInputJSON(
                    extensionItem: ext,
                    commandId: nil,
                    event: event.rawValue,
                    userInput: "",
                    eventPayload: payload,
                    store: store
                )
                let (execPath, execArgs) = resolveExecutableAndArgs(for: entryURL, extraArgs: hook.args)
                let timeout = max(2, min(30, ext.manifest.timeoutSeconds))

                Task {
                    let res = await Self.runSubprocess(
                        executable: execPath,
                        arguments: execArgs,
                        workingDirectory: dirPath,
                        stdinData: stdinData,
                        timeoutSeconds: timeout
                    )
                    if res.exitCode == 0 && !res.stdoutData.isEmpty {
                        await MainActor.run {
                            _ = self.applyBridgeOutput(
                                stdoutData: res.stdoutData,
                                extensionItem: ext,
                                commandTitle: "钩子 · \(event.label)",
                                in: store,
                                started: Date(),
                                showSuccessToast: false
                            )
                        }
                    }
                }
            }
        }
    }

    // MARK: - Bridge Input / Output & Strict Permission Enforcement

    private func buildBridgeInputJSON(
        extensionItem: LoadedExtension,
        commandId: String?,
        event: String?,
        userInput: String,
        eventPayload: [String: Any]?,
        store: AppStore
    ) -> Data {
        var context: [String: Any] = [
            "currentDestination": store.selectedDestination.id
        ]

        if extensionItem.manifest.permissions.contains(.readWorkspace) {
            let activeProjects: [[String: Any]] = store.activeProjects.map { p in
                let stats = store.taskStats(for: p.id)
                return [
                    "id": p.id.uuidString,
                    "name": p.name,
                    "category": p.category,
                    "summary": p.summary,
                    "resumeNote": p.resumeNote,
                    "isPinned": p.isPinned,
                    "doneCount": stats.done,
                    "totalCount": stats.total
                ]
            }
            let followUps: [[String: Any]] = store.todayFollowUpTasks.map { t in
                [
                    "id": t.id.uuidString,
                    "title": t.title,
                    "projectName": store.project(for: t.projectId)?.name ?? "",
                    "waitingReason": t.waitingReason
                ]
            }
            let recentIdeas: [[String: Any]] = store.unconvertedIdeas.prefix(15).map { idea in
                [
                    "id": idea.id.uuidString,
                    "content": idea.content,
                    "tags": idea.tags
                ]
            }
            let recentDocs: [[String: Any]] = store.activeDocuments.prefix(15).map { doc in
                [
                    "id": doc.id.uuidString,
                    "title": doc.title,
                    "excerpt": doc.excerpt
                ]
            }
            context["workspaceSummary"] = [
                "activeProjects": activeProjects,
                "todayFollowUps": followUps,
                "recentIdeas": recentIdeas,
                "recentDocuments": recentDocs
            ]
        }

        var root: [String: Any] = [
            "protocolVersion": 1,
            "appVersion": AppVersionInfo.displayVersion,
            "input": userInput,
            "dataDirectory": store.dataDirectoryPath,
            "assetsDirectory": store.assetsDirectoryURL.path,
            "context": context
        ]
        if let commandId { root["commandId"] = commandId }
        if let event { root["event"] = event }
        if let eventPayload { root["eventPayload"] = eventPayload }

        return (try? JSONSerialization.data(withJSONObject: root, options: [])) ?? Data("{}".utf8)
    }

    private func applyBridgeOutput(
        stdoutData: Data,
        extensionItem: LoadedExtension,
        commandTitle: String,
        in store: AppStore,
        started: Date,
        showSuccessToast: Bool = true
    ) -> ExtensionRunRecord {
        let rawText = String(decoding: stdoutData, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !rawText.isEmpty else {
            return ExtensionRunRecord(
                extensionId: extensionItem.id,
                extensionName: extensionItem.manifest.name,
                commandTitle: commandTitle,
                ok: true,
                message: "执行完成（无输出）",
                durationMs: elapsedMs(since: started)
            )
        }

        guard let response = try? JSONDecoder().decode(ExtensionBridgeResponse.self, from: Data(rawText.utf8)) else {
            // Plain text fallback: treat non-JSON stdout as informative message without mutating workspace
            return ExtensionRunRecord(
                extensionId: extensionItem.id,
                extensionName: extensionItem.manifest.name,
                commandTitle: commandTitle,
                ok: true,
                message: String(rawText.prefix(160)),
                durationMs: elapsedMs(since: started)
            )
        }

        guard response.ok else {
            return ExtensionRunRecord(
                extensionId: extensionItem.id,
                extensionName: extensionItem.manifest.name,
                commandTitle: commandTitle,
                ok: false,
                message: response.error ?? response.message ?? "扩展返回失败状态",
                durationMs: elapsedMs(since: started)
            )
        }

        let actions = response.actions ?? []
        let perms = Set(extensionItem.manifest.permissions)
        var deniedPermissions: [String] = []
        var appliedCount = 0
        let hasWriteActions = actions.contains { $0.type != "open_destination" }
        let txId = hasWriteActions ? store.beginTransaction() : nil

        for action in actions {
            switch action.type {
            case "add_idea":
                guard perms.contains(.writeIdeas) else {
                    deniedPermissions.append(ExtensionPermission.writeIdeas.rawValue)
                    continue
                }
                let content = (action.content ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                guard !content.isEmpty else { continue }
                if let idea = store.addQuickIdea(content, recordUndo: false) {
                    if let tags = action.tags, !tags.isEmpty {
                        store.updateIdea(idea.id, tags: tags)
                    }
                    appliedCount += 1
                }

            case "create_document":
                guard perms.contains(.writeDocuments) else {
                    deniedPermissions.append(ExtensionPermission.writeDocuments.rawValue)
                    continue
                }
                let title = (action.title ?? "扩展生成文档").trimmingCharacters(in: .whitespacesAndNewlines)
                let content = action.content ?? ""
                let doc = store.createDocument(title: title.isEmpty ? "扩展生成文档" : title, content: content, recordUndo: false)
                store.selectedDocumentId = doc.id
                appliedCount += 1

            case "append_document":
                guard perms.contains(.writeDocuments) else {
                    deniedPermissions.append(ExtensionPermission.writeDocuments.rawValue)
                    continue
                }
                let key = (action.docTitle ?? action.title ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                let extra = action.appendContent ?? action.content ?? ""
                guard !key.isEmpty, !extra.isEmpty,
                      let doc = store.activeDocuments.first(where: { $0.title.localizedCaseInsensitiveContains(key) }) else {
                    continue
                }
                store.updateDocument(doc.id, content: doc.content + "\n\n" + extra)
                appliedCount += 1

            case "create_project":
                guard perms.contains(.writeProjects) else {
                    deniedPermissions.append(ExtensionPermission.writeProjects.rawValue)
                    continue
                }
                let name = (action.title ?? action.projectName ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                guard !name.isEmpty else { continue }
                let proj = store.createProject(name: name, category: action.category ?? "", recordUndo: false)
                if let summary = action.summary, !summary.isEmpty {
                    store.updateProject(proj.id, summary: summary)
                }
                appliedCount += 1

            case "add_task":
                guard perms.contains(.writeProjects) else {
                    deniedPermissions.append(ExtensionPermission.writeProjects.rawValue)
                    continue
                }
                let title = (action.title ?? action.content ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                let projKey = (action.projectName ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                guard !title.isEmpty,
                      let proj = store.activeProjects.first(where: { $0.name.localizedCaseInsensitiveContains(projKey) }) else {
                    continue
                }
                _ = store.addTask(projectId: proj.id, title: title)
                appliedCount += 1

            case "open_destination":
                let target = (action.target ?? "").lowercased()
                withAnimation(DS.springSnappy) {
                    switch target {
                    case "dashboard": store.selectedDestination = .dashboard
                    case "ideas": store.selectedDestination = .ideas
                    case "documents": store.selectedDestination = .documents
                    case "archived": store.selectedDestination = .archived
                    case "trash": store.selectedDestination = .trash
                    case "settings": store.selectedDestination = .settings
                    default: break
                    }
                }

            default:
                break
            }
        }

        if let txId {
            store.commitTransaction(txId)
        }

        if !deniedPermissions.isEmpty && appliedCount == 0 {
            let uniqueDenied = Array(Set(deniedPermissions)).sorted().joined(separator: ", ")
            return ExtensionRunRecord(
                extensionId: extensionItem.id,
                extensionName: extensionItem.manifest.name,
                commandTitle: commandTitle,
                ok: false,
                message: "权限拦截：扩展未声明所需写入权限",
                detail: "缺少权限：\(uniqueDenied)",
                durationMs: elapsedMs(since: started)
            )
        }

        let summaryMsg = response.message ?? "扩展执行成功"
        let detailMsg = deniedPermissions.isEmpty
            ? (appliedCount > 0 ? "已执行 \(appliedCount) 项本地写入（支持撤销）" : nil)
            : "部分动作被权限拦截：\(Array(Set(deniedPermissions)).joined(separator: ", "))"

        if showSuccessToast {
            store.showToast(
                message: summaryMsg,
                detail: detailMsg,
                accent: .success,
                canUndo: appliedCount > 0
            )
        }

        return ExtensionRunRecord(
            extensionId: extensionItem.id,
            extensionName: extensionItem.manifest.name,
            commandTitle: commandTitle,
            ok: true,
            message: summaryMsg,
            detail: detailMsg,
            durationMs: elapsedMs(since: started)
        )
    }

    // MARK: - Subprocess & Path Helpers

    func resolveSafeEntrypoint(_ relativePath: String, inside extensionDir: URL) -> URL? {
        let trimmed = relativePath.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !trimmed.hasPrefix("/") else { return nil }
        let baseStd = extensionDir.standardizedFileURL
        let candidate = baseStd.appendingPathComponent(trimmed).standardizedFileURL
        guard candidate.path.hasPrefix(baseStd.path + "/") else { return nil }
        guard FileManager.default.fileExists(atPath: candidate.path) else { return nil }
        return candidate
    }

    private func resolveExecutableAndArgs(for entryURL: URL, extraArgs: [String]) -> (String, [String]) {
        if FileManager.default.isExecutableFile(atPath: entryURL.path) {
            return (entryURL.path, extraArgs)
        }
        switch entryURL.pathExtension.lowercased() {
        case "py":
            return ("/usr/bin/env", ["python3", entryURL.path] + extraArgs)
        case "js", "mjs":
            return ("/usr/bin/env", ["node", entryURL.path] + extraArgs)
        case "sh", "zsh":
            return ("/bin/sh", [entryURL.path] + extraArgs)
        default:
            return (entryURL.path, extraArgs)
        }
    }

    private struct SubprocessResult: Sendable {
        let exitCode: Int32
        let stdoutData: Data
        let stderrText: String
        let timedOut: Bool
    }

    private nonisolated static func runSubprocess(
        executable: String,
        arguments: [String],
        workingDirectory: String,
        stdinData: Data?,
        timeoutSeconds: Int
    ) async -> SubprocessResult {
        await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                let proc = Process()
                proc.executableURL = URL(fileURLWithPath: executable)
                proc.arguments = arguments
                proc.currentDirectoryURL = URL(fileURLWithPath: workingDirectory, isDirectory: true)

                let stdoutPipe = Pipe()
                let stderrPipe = Pipe()
                proc.standardOutput = stdoutPipe
                proc.standardError = stderrPipe

                let stdinPipe = Pipe()
                if stdinData != nil {
                    proc.standardInput = stdinPipe
                }

                let lock = NSLock()
                var didTimeout = false
                var didResume = false

                let timer = DispatchSource.makeTimerSource(queue: DispatchQueue.global(qos: .utility))
                timer.schedule(deadline: .now() + .seconds(timeoutSeconds))
                timer.setEventHandler {
                    lock.lock()
                    didTimeout = true
                    lock.unlock()
                    if proc.isRunning {
                        proc.terminate()
                    }
                }
                timer.resume()

                do {
                    try proc.run()
                    if let stdinData {
                        stdinPipe.fileHandleForWriting.write(stdinData)
                        try? stdinPipe.fileHandleForWriting.close()
                    }
                    // Drain stdout & stderr concurrently so an extension writing >64 KiB to stderr
                    // can NEVER deadlock waiting on stdout EOF!
                    let pipeGroup = DispatchGroup()
                    var outData = Data()
                    var errData = Data()
                    pipeGroup.enter()
                    DispatchQueue.global(qos: .utility).async {
                        outData = stdoutPipe.fileHandleForReading.readDataToEndOfFile()
                        pipeGroup.leave()
                    }
                    pipeGroup.enter()
                    DispatchQueue.global(qos: .utility).async {
                        errData = stderrPipe.fileHandleForReading.readDataToEndOfFile()
                        pipeGroup.leave()
                    }
                    proc.waitUntilExit()
                    pipeGroup.wait()
                    timer.cancel()

                    lock.lock()
                    let timedOut = didTimeout
                    let shouldResume = !didResume
                    didResume = true
                    lock.unlock()

                    if shouldResume {
                        let errStr = String(decoding: errData, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
                        continuation.resume(returning: SubprocessResult(
                            exitCode: proc.terminationStatus,
                            stdoutData: outData,
                            stderrText: errStr,
                            timedOut: timedOut
                        ))
                    }
                } catch {
                    timer.cancel()
                    lock.lock()
                    let shouldResume = !didResume
                    didResume = true
                    lock.unlock()
                    if shouldResume {
                        continuation.resume(returning: SubprocessResult(
                            exitCode: -1,
                            stdoutData: Data(),
                            stderrText: error.localizedDescription,
                            timedOut: false
                        ))
                    }
                }
            }
        }
    }

    private func sanitizeFolderName(_ raw: String) -> String {
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "._-"))
        return raw
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .unicodeScalars
            .map { allowed.contains($0) ? Character($0) : "-" }
            .reduce(into: "") { $0.append($1) }
            .trimmingCharacters(in: CharacterSet(charactersIn: ".-"))
    }

    private func extractURLs(from text: String) -> [String] {
        guard let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue) else {
            return []
        }
        let range = NSRange(text.startIndex..<text.endIndex, in: text)
        return detector.matches(in: text, options: [], range: range)
            .compactMap { $0.url?.absoluteString }
    }

    private func elapsedMs(since date: Date) -> Int {
        max(1, Int(Date().timeIntervalSince(date) * 1000))
    }
}
