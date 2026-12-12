# 拾光 · Looma — 技术架构与开发文档

本文档面向维护者与开发者，系统梳理 **拾光 · Looma v2.0**（macOS 原生桌面端）的工程结构、核心子系统实现原理、数据分片协议、多协议 AI 流式净化与原生 MCP 客户端引擎、GitHub Releases 更新系统、ScreenCaptureKit 原地截图与教程录屏架构以及构建打包流程。

> 产品功能与终端用户使用指南请参阅 [README.md](../README.md) / [README_EN.md](../README_EN.md)。

---

## 目录

- [1. 技术栈与工程概览](#1-技术栈与工程概览)
- [2. 目录结构与模块职责](#2-目录结构与模块职责)
- [3. 系统整体架构](#3-系统整体架构)
- [4. 核心子系统实现详解](#4-核心子系统实现详解)
  - [4.1 应用入口与零闪烁窗口管理](#41-应用入口与零闪烁窗口管理)
  - [4.2 数据模型与分片 v2 增量持久化引擎](#42-数据模型与分片-v2-增量持久化引擎)
  - [4.3 原子事务与安全回滚机制](#43-原子事务与安全回滚机制)
  - [4.4 全局快捷键与非激活浮窗物理引擎](#44-全局快捷键与非激活浮窗物理引擎)
  - [4.5 液态毛玻璃与 120Hz GPU 隔离渲染架构](#45-液态毛玻璃与-120hz-gpu-隔离渲染架构)
  - [4.6 多协议流式 AI 引擎与 26 动作全权执行管线](#46-多协议流式-ai-引擎与-26-动作全权执行管线)
- [5. 构建、图标生成、签名与打包流程](#5-构建图标生成签名与打包流程)
- [6. 视觉 QA 无头快照导出器](#6-视觉-qa-无头快照导出器)
- [7. 二次开发与维护规范](#7-二次开发与维护规范)

---

## 1. 技术栈与工程概览

| 维度 | 规格说明 |
| :--- | :--- |
| **开发语言与工具链** | SwiftPM (`swift-tools-version: 6.0`)，target 编译语言模式 `.swiftLanguageMode(.v5)` |
| **最低部署目标** | macOS 14.0+ (`platforms: [.macOS(.v14)]`) |
| **系统框架（零第三方依赖）** | `SwiftUI`、`AppKit`、`Carbon`、`ScreenCaptureKit`、`AVFoundation`、`CoreMedia`、`Combine`、`CryptoKit`、`Security`、`UserNotifications`、`Foundation`、`CoreGraphics`、`UniformTypeIdentifiers` |
| **SwiftPM Target 结构** | `LoomaCore`（核心库）+ `Looma`（可执行入口 `Sources/LoomaMain`）+ `LoomaTests`（Swift Testing 安全与回归测试） |
| **Bundle 标识与产物** | `CFBundleIdentifier: com.looma.macos` · 可执行文件 `Looma` · 应用名 `拾光 · Looma.app` |

---

## 2. 目录结构与模块职责

```text
Looma/
├── Package.swift                                  # SwiftPM 清单（executableTarget: Looma）
├── README.md                                      # 产品说明与用户使用文档
├── docs/
│   └── TECHNICAL.md                               # 本技术文档
├── prototypes/
│   └── looma-ai-dock-prototype.html               # V2.2 液态玻璃 AI 浮窗交互原型
├── scripts/
│   ├── build_app.sh                               # Release 编译 + CoreGraphics 图标生成 + 组装 .app + 临时签名
│   └── package_dmg.sh                             # 基于 hdiutil 打包压缩版拖拽安装 .dmg
├── build/                                         # 本地构建产物目录（.app 与 .dmg）
├── Sources/
│   ├── LoomaMain/
│   │   └── LoomaEntry.swift                      # @main 极简入口，转调 LoomaCore.LoomaEntryPoint.run()
│   └── ShiNian/                                  # LoomaCore 库目标源码根目录
│       ├── ShiNianApp.swift                      # LoomaEntryPoint、AppDelegate、菜单快捷键、无头截图导出器
│       ├── Models/
│       │   └── Models.swift                      # 全部领域模型、枚举、AppSettings、TransactionRollbackStatus、v1/v2 结构
│       ├── Store/
│       │   ├── AppStore.swift                    # 全局状态中心、串行化分片持久化、只读损坏保护、3-Way 精准撤销、定时备份
│       │   └── AIEngine.swift                    # 浮窗状态机、AIReadScope 严格隔离、三协议流式引擎、26 动作执行器
│       ├── Services/
│       │   ├── BackupService.swift               # PBKDF2+AES-256-GCM 端到端加密、本地验真、WebDAV PUT、S3/R2 SigV4 签名上传
│       │   ├── FollowUpNotificationManager.swift # 原生 UserNotifications 跟进提醒规划与授权调度
│       │   ├── GlobalHotkeyManager.swift         # Carbon RegisterEventHotKey 系统级全局热键管理
│       │   └── GlobalOverlayController.swift     # KeyableFloatingPanel 生命周期、拖拽限幅、粘性边缘展开、外部点击监听
│       ├── Theme/
│       │   └── DesignSystem.swift                # 自适应色彩 Token、NativeGlassView、WindowDragHandle、CursorManager、DateHelper
│       ├── Components/
│       │   ├── FloatingAIPanel.swift             # V2.2 液态玻璃浮窗、GPU 隔离极光叶子视图、5 腔体 UI、Markdown 渲染
│       │   ├── QuickCaptureBar.swift             # 顶部快记条与居中 Spotlight 覆盖层
│       │   └── SharedUI.swift                    # 进度环、Markdown 预览、UndoToastBar 等通用控件
│       └── Views/
│           ├── MainShellView.swift               # 侧边栏与主舞台容器、只读损坏警告条、顶部拖拽条、Toast/后台胶囊挂载
│           ├── DashboardView.swift               # 仪表盘（待跟进、置顶+最新项目限流、最近想法/文档）
│           ├── IdeasView.swift                   # 想法库网格、筛选、随机重温、详情抽屉与转项目
│           ├── ProjectBoardView.swift            # 项目看板、接续横幅、任务拖拽、统一时间线详情抽屉
│           ├── DocumentsView.swift               # Markdown 三态编辑器、DocumentEditorDraftState 实时防覆盖同步、批量拖入导入
│           ├── ArchivedProjectsView.swift        # 已归档项目独立检索与恢复视图
│           ├── TrashView.swift                   # 软删除缓冲回收站（区分随项目级联删除与独立删除任务）
│           └── SettingsView.swift                # 6 分页设置中心（含浮窗特效实时工作室与热键录制器）
└── Tests/
    └── LoomaTests/
        └── LoomaRegressionTests.swift            # Swift Testing 回归测试（持久化/迁移/并发写/撤销/加密/隐私/通知）
```

---

## 3. 系统整体架构

应用采用 **单向状态流 + 双 `@MainActor` 单例 Store (`AppStore.shared` / `AIEngine.shared`)** 架构，主窗口与全局浮窗共享同一份内存状态，磁盘持久化与网络流式解析均下沉至后台并发队列或 Swift Concurrency `Task` 中执行。

```mermaid
flowchart TD
    Entry["LoomaEntry (@main)"] -->|"正常启动"| App["LoomaApp + AppDelegate"]
    Entry -->|"--render-previews"| QA["PreviewSnapshotExporter (2x Retina)"]

    App --> MainWin["MainShellView (主窗口)"]
    App --> Hotkey["GlobalHotkeyManager (Carbon)"]
    App --> Overlay["GlobalOverlayController"]

    Hotkey -->|"⌥⇧A / ⌥⇧N"| Overlay
    Overlay --> AIPanel["KeyableFloatingPanel (GlobalBottomAIDockView)"]
    Overlay --> CapPanel["KeyableFloatingPanel (GlobalQuickCapturePanelView)"]

    MainWin <--> Store["AppStore.shared (@MainActor)"]
    AIPanel <--> Store
    AIPanel <--> AI["AIEngine.shared (@MainActor)"]
    CapPanel <--> Store

    Store -->|"串行队列 ioQueue + 防抖"| Disk["分片磁盘存储 v2 (workspace.json / documents/*.md / ai_sessions/*.json / .secrets.json)"]
    AI -->|"URLSession.bytes (SSE / JSON)"| Cloud["OpenAI / Anthropic / Gemini / Ollama"]
    AI -->|"looma-action 原子事务"| Store
```

---

## 4. 核心子系统实现详解

### 4.1 应用入口与零闪烁窗口管理

关键文件：`Sources/ShiNian/ShiNianApp.swift`、`Theme/DesignSystem.swift`

1. **避免 `WindowGroup` 重建闪烁**：`LoomaApp` 本身不声明任何 `@StateObject` 或 `@ObservedObject`，仅在闭包内通过 `.environmentObject(AppStore.shared)` 和 `.environmentObject(AIEngine.shared)` 注入单例。由此彻底杜绝任意业务状态变更触发 `Scene` 重算导致的窗口跳动或重建。
2. **自定义顶部拖拽与三指手势保护**：`AppDelegate` 将主窗口设为 `window.titleVisibility = .hidden`、`window.titlebarAppearsTransparent = true` 且 `window.isMovableByWindowBackground = false`；由 `MainShellView` 顶部嵌入仅 24pt 高的 `WindowDragHandle`（左侧 `.padding(.leading, 76)` 避让红绿灯），确保内容区触控板三指拖拽/选词绝不误拖窗口。
3. **退出强刷保障**：`applicationWillTerminate` 同步注销所有 Carbon 热键，并调用 `AppStore.shared.saveToDisk(immediate: true)` 与 `saveSecretsToDisk()`，确保防抖队列中的未落盘数据在退出前 100% 写入磁盘。

---

### 4.2 数据模型与分片 v2 增量持久化引擎

关键文件：`Sources/ShiNian/Models/Models.swift`、`Sources/ShiNian/Store/AppStore.swift`

#### 磁盘布局（Sharded v2）

为避免单文件 JSON 随 Markdown 长文和 AI 多轮对话膨胀造成启动/保存卡顿，v2 将冷热与大体积数据解耦：

| 文件 / 目录 | 对应模型 | 读写特征 |
| :--- | :--- | :--- |
| `workspace.json` | `ShardedWorkspaceFile` (`version = 2`) | 仅存 `ideas`、`projects`、`tasks` 与剥离会话后的轻量 `settings`（通常几十 KB） |
| `documents/index.json` | `[DocumentIndexEntry]` | 仅存文档 `id / title / 时间戳 / 删除标记` |
| `documents/<UUID>.md` | 纯文本 UTF-8 Markdown | 按文档 ID 独立保存，外部工具可直接读写 |
| `ai_sessions/index.json` | `[AISessionIndexEntry]` | 会话标题、分类、更新时间与消息数 |
| `ai_sessions/<UUID>.json` | `SavedAISession` | 单个永久会话完整消息列表 |
| `ai_sessions/drafts.json` | `[TempAIDraft]` | 24h 临时对话草稿（加载时按 `-86400s` 自动裁剪过期项，最多留 5 条） |
| `.secrets.json` | `LocalSecretsVault` | 独立存储 API Key / WebDAV 密码 / 备份密钥，写入后强制 POSIX `0600` |

#### 串行写入、失败重试与损坏只读保护

- **写入顺序**　异步保存和同步保存都经由同一串行队列按提交顺序执行。只有与最新批次匹配的成功回调才能清除待写记录，较早的回调不能覆盖之后的编辑状态。
- **写入失败**　保留待写的文档、会话、删除记录和草稿。主界面会显示错误并提供重试。退出、更新和恢复前通过 `flushPendingWritesSync()` 检查保存结果。
- **分片成本**　先写正文，再发布索引，最后清理已删除的分片。全量写入仅清理旧索引中登记且新索引已删除的 ID。若该类索引有 n 项，本批正文和索引共 b 字节，常规批次的时间复杂度为 O(n + b)，额外空间用于索引、待写记录与编码缓冲区。
- **损坏只读保护模式 (`DiskLoadOutcome`)**：`loadFromDisk()` 严格区分 `.loaded`、`.emptyDirectory` 与 `.corrupted(String)`。只要存在已有的 `workspace.json`、`database.json`、`documents/index.json`、`ai_sessions/index.json`、`drafts.json`、缺失/不可读 `.md` 分片或孤立分片而无法完整解码，立即保留 `.corrupted-<ts>.*` 副本、置 `isStorageWriteLocked = true` 锁定全部写入路径并在主界面展示恢复提示条，**严禁以空数据覆盖原盘**。

#### 完整分片验真、非破坏性迁移与级联删除区分

1. **旧版 v1 → v2 升级**：解码 `database.json` 并写出全部分片后，调用 `verifyShardedDirectory` 逐项验证 `workspace.json` 计数、`documents/index.json` 与**每篇 `<UUID>.md` 正文精确相等**、`ai_sessions/index.json` 与每个会话消息数以及 `drafts.json`。仅当 100% 校验通过后才将 `database.json` 移入 `legacy_backup/database.v1.<ts>.json` 归档；校验失败则保留原 `database.json` 并进入只读保护。
2. **用户自定义目录迁移 (`migrateDataDirectory(to:)`)**：先检查目标目录是否为空（忽略 `.DS_Store`）——若目标目录已存在任何文件或工作区，**立即中止**绝不覆盖；对空白目标执行非破坏性复制（不调用目标 `removeItem`）与全分片逐字节 + 反序列化验真，验真通过后切换指针并在系统敏感目录保护白名单下清理旧目录。
3. **级联删除与独立删除分离**：`TaskCard.deletedWithParentProject` 记录任务是否随父项目一起被软删除。`softDeleteProject` 仅对当前活跃任务置 `deletedWithParentProject = true`；`restoreTrashEntry(.project)` 仅恢复 `deletedWithParentProject == true` 的任务，避免复活此前已单独删除的任务。

---

### 4.3 3-Way 实体级精准原子撤销机制

关键文件：`Sources/ShiNian/Models/Models.swift` (`AppSnapshot`, `TransactionRollbackStatus`)、`Sources/ShiNian/Store/AppStore.swift`

- `beginTransaction()` 捕获变更前 `before` 快照，`commitTransaction(txId)` 捕获提交后 `after` 快照并递增 `mutationEpoch`；AI 多动作执行与多文件拖入导入（`importMarkdownFiles`）均合并在单次外层事务中提交。
- `rollbackTransaction(txId)` 对 `ideas`、`projects`（忽略纯 `updatedAt` 抖动）、`tasks`、`documents` 与归一化 `settings` 执行 **3-Way 实体级对比 `(before, after, current)`**：
  - 未被该事务触碰的实体（含该事务之后用户新增/修改的任意独立文档、任务或想法）**100% 保持原样**；
  - 仅撤销该事务实际新增/修改/删除且之后未被再次改动的实体；
  - 从备份恢复单个会话时，按会话 ID 比较恢复前、恢复后与当前状态，撤销时一并恢复对应附件。普通会话删除会保留附件，直到撤销窗口结束且删除已保存。
  - 若目标实体在事务之后又被用户手动修改，检测为冲突并返回 `.blockedByConflict` 或 `.partialConflict`，保护用户的最新编辑不被旧 AI 消息撤销抹掉。

---

### 4.3.5 端到端加密备份、多协议真实上传与定时/通知调度

关键文件：`Sources/ShiNian/Services/BackupService.swift`、`Sources/ShiNian/Services/FollowUpNotificationManager.swift`

- **恢复前快照**　先在资料库的 `pre_restore_snapshots` 下保存并校验副本。仅在启用备份且当前目标为本地文件夹时，才将副本同步到该目录。
- **整库恢复**　`WorkspaceRestoreTransaction` 在暂存区校验后，用 `.looma-restore-pending` 记录替换计划并保留原文件。正式目录复核失败时按逆序回滚。若回滚中断，启动时先重试，无法恢复则进入只读保护。
- **真实加密与隐私脱敏**：开启端到端加密时强制要求 ≥8 位口令（否则拒绝写入明文），使用纯原生 `CryptoKit` 实现 **RFC 2898 PBKDF2-HMAC-SHA256**（100,000 轮 + 16 字节随机盐）派生 256 位密钥，采用 **AES-256-GCM** 输出 `looma-e2ee-v1` 信封（`.looma.enc`）并在落盘/上传前做自解密闭环验真；导出快照前自动脱敏 `aiCustomHeaders` 中包含 `auth/key/token/secret/cookie/pass/bearer` 的鉴权头。
- **真实传输与严格状态判定**：本地目录原子写出（`0600` 权限）后回读校验并按 `backupRetentionCount` 清理旧快照；WebDAV 执行真实 Basic Auth `MKCOL` + `PUT`；Cloudflare R2 / S3 兼容执行真实 **AWS Signature Version 4 (`AWS4-HMAC-SHA256`)** 签名 `PUT` 与 `HEAD` 桶鉴权测试。任何失败均保留 `hasPendingChanges = true` 且绝不伪造成功记录。
- **定时备份与系统通知**：`AppStore.startBackupScheduler()` 按 `backupFrequencyHours`（`6 / 12 / 24` 小时）轮询检查 `isScheduledBackupDue()` 自动执行备份；`FollowUpNotificationManager` 通过原生 `UserNotifications` 请求授权并按任务跟进日期注册 `UNCalendarNotificationTrigger`（非 `.app` 运行环境如 `swift test` 下自动安全降级，并通过 `buildSchedule` 提供纯函数单元测试）。

---

### 4.4 全局快捷键与非激活浮窗物理引擎

关键文件：`Sources/ShiNian/Services/GlobalHotkeyManager.swift`、`Sources/ShiNian/Services/GlobalOverlayController.swift`

#### Carbon 全局热键

- 使用 `InstallEventHandler(GetApplicationEventTarget(), ...)` 注册键盘热键事件回调，Signature 固定为 `'LOOM'` (`0x4C4F4F4D`)，AI 副驾 `id = 1`（默认 `⌥ ⇧ A`，keyCode `0`、modifiers `2560`），快记浮窗 `id = 2`（默认 `⌥ ⇧ N`，keyCode `45`、modifiers `2560`）。
- 设置页 `ShortcutRecorderRow` 捕获 `NSEvent` 后经 `GlobalHotkeyManager.carbonModifiers(from:)` 转换为 Carbon 掩码，调用 `register(ai:quickCapture:)` 热注销并重新绑定，同时返回 `(aiOK, captureOK)` 提示系统冲突。

#### 非激活浮窗与精准可见卡片拖拽限幅

- **非激活窗体**：`KeyableFloatingPanel` 继承 `NSPanel`，`styleMask = [.borderless, .nonactivatingPanel, .fullSizeContentView]`，`level = .floating`，`collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]`，覆写 `canBecomeKey = true`、`canBecomeMain = false`，实现跨全屏空间接受键盘输入而不抢占/激活主窗口。
- **消除透明画布撞墙（核心技巧）**：
  - 为给 120Hz 弹性展开和环境光晕预留渲染空间，`aiPanel` 自身是一个固定的透明外画布（宽 `expandedWidth + 96`，高 `564pt`，底部留白 `bottomCanvasPadding = 28pt`）。
  - 若使用默认 AppKit 限幅，透明画布顶部会提前撞击菜单栏导致浮窗拖不到屏幕上半区、左右侧会留出巨大隐形墙。
  - 因此 `KeyableFloatingPanel` 覆写 `constrainFrameRect(_:to:)` 原样返回 `frameRect`，完全交由 `GlobalOverlayController` 计算当前形态的**实际可见卡片尺寸 `currentVisibleCardSize()`**（待机胶囊 `122/148 × 40`、静息输入条 `restingWidth × 56/94`、各腔体展开尺寸 `expandedWidth × 324..454`），严格在 `screen.visibleFrame` 内保留 `12pt` 边距做屏幕坐标限幅。
- **120Hz 屏幕空间拖拽与粘性边缘停靠 (`HorizontalEdgeSnap`)**：
  - `DockPanelDragHandle` (`NSViewRepresentable`) 直接响应 `mouseDown` / `mouseDragged` / `mouseUp`，通过 `NSEvent.mouseLocation` 计算屏幕位移并驱动 `panel.setFrameOrigin(clamped)`（彻底绕开 SwiftUI `DragGesture` 与窗口移动坐标系互锁抖动）。
  - 拖拽结束（`endUserDrag`）检测可见卡片距屏幕左/右可用边界是否 `≤ 28pt`，记录 `.left` 或 `.right` 粘性锚点；当 Combine 监听到 `($isIdleShrunk, $cavity, $mountedProjectIds)` 变化时，`adjustVisibleDockWithinScreen(animated: true)` 自动以 `0.24s` 动画将卡片顺滑向屏内平移，确保从边缘展开大面板时 **0px 裁切**。
- **三层外部点击监听**：组合 `NSWindow.didResignKeyNotification`、`NSEvent.addLocalMonitorForEvents`（捕获点击拾光主窗）与 `NSEvent.addGlobalMonitorForEvents`（捕获点击其他应用/桌面），统一触发 `ai.collapseCavityOnOutsideClick(store:)` 完成折叠与快速待机收缩调度。

---

### 4.5 液态毛玻璃与 120Hz GPU 隔离渲染架构

关键文件：`Sources/ShiNian/Components/FloatingAIPanel.swift`、`Sources/ShiNian/Theme/DesignSystem.swift`

1. **非激活态常亮毛玻璃**：`NSVisualEffectView` 在 `.nonactivatingPanel` 上默认 `state = .followsWindowActiveState` 会退化为纯灰底色。浮窗内通过 `NativeGlassView(..., state: .active)` 强制维持实时背景模糊，并根据 `DockGlassMaterial` 映射到 `.hudWindow` / `.underWindowBackground` / `.popover`，叠加可调不透明度底色层与 1pt 顶部镜面高光边。
2. **暗夜玻璃墨色隔离**：选择 `.crystalDark` 时，`GlobalOverlayController.syncPanelAppearance` 将 `aiPanel.appearance` 设为 `.darkAqua`，且 `GlobalBottomAIDockView` 显式提供 `dockPrimaryInk` / `dockSecondaryInk` / `dockTertiaryInk` 与 `AIMarkdownView(isDarkSurface:)` 参数，避免浅色主题下出现低对比度文字。
3. **60fps 动效叶子隔离（消除流式白屏与滚动打断）**：
   - 将所有高频 `TimelineView(.animation(minimumInterval: 1/60))` 严格隔离进 4 个纯视觉叶子组件：`AuroraHaloLayer`、`AuroraBorderOverlay`、`LuminousSparkOrb`、`LiquidStreamBeam`（以及 30fps 的 `StreamingWaveBadge`）。
   - 主消息列表（`AIDockChatCavity`）完全不包裹在任何 `TimelineView` 内，并刻意使用急切布局 `VStack`（**严禁使用 `LazyVStack`**，避免 macOS SwiftUI 对流式动态增高气泡错误裁切导致白屏），通过 `liveScrollFingerprint`（追踪消息数、尾消息 ID、正文长度、推理长度、流式标记与提案态）驱动 `ScrollViewReader` 稳定贴底滚动。
4. **光标引用计数管理 (`CursorManager`)**：多个嵌套可点击区域共享 `.pointingHand()` 修饰符，每个视图持有一个唯一 `UUID` token，在 `onContinuousHover` 与 `onDisappear` 中维护 `activeTokens: Set<UUID>`，仅当集合清空时才恢复 `NSCursor.arrow`，解决 macOS SwiftUI 经典的手型光标闪烁 bug。

---

### 4.6 多协议流式 AI 引擎与 26 动作全权执行管线

关键文件：`Sources/ShiNian/Store/AIEngine.swift`

#### 上下文装配、读取范围隔离与历史裁剪

- `buildSystemPrompt(store:)` 严格按 `store.settings.aiReadScope` 控制发往云端的数据边界：
  - `.explicitMountOnly`：仅发送显式 `@` 挂载的项目与文档，不附带任何未挂载工作区条目；
  - `.currentProjectOnly`：仅发送当前打开的项目（及关联文档）或当前打开的文档 + 显式 `@` 挂载条目；
  - `.fullLibraryIndex`：发送活跃项目、今日跟进、未转想法与文档标题轻索引；标准安全模式下不发送归档项目与回收站内容（仅开启全权模式时附带）。
- 显式 `@` 挂载的 L1/L2 上下文最多附带 20 条任务明细或文档前 3,200 字符；结束或关闭临时对话时自动清空旧挂载列表防止跨会话泄露。
- `DocumentsView` 通过 `DocumentEditorDraftState` 双向追踪 `syncedDocId` / `lastSyncedTitle` / `lastSyncedContent` 并监听 `activeDoc?.content` 变化，确保 AI `update_document` 追加的正文实时同步入编辑器且绝不被旧草稿覆写。
- 周报、候选项目、任务操作和确认后的执行都按当前范围过滤。涉及全库的操作需要全库范围。
- `buildConversationHistoryForAPI` 按消息 ID 将本轮选区和附件提取正文加入请求，历史轮次使用保存的摘要。同名附件分别保留。最近一次上下文分隔符之后的历史按估算 token 预算从新到旧选取，最近两条消息始终保留，因此预算不是请求长度的硬上限。

#### 三协议统一流式引擎 (`streamLLMAPI`)

| 协议 (`AIProtocolKind`) | 请求端点 | 鉴权头 | 思考强度参数映射 | 推理流提取字段 |
| :--- | :--- | :--- | :--- | :--- |
| `.openAICompatible` | `{base}/chat/completions` | `Authorization: Bearer <key>` | `reasoning_effort` (`low/medium/high`，自动跳过 `deepseek-reasoner` 及 o 系列 `temperature`) | `delta.reasoning_content` / `delta.reasoning` + `<think>...</think>` 状态机 |
| `.anthropicMessages` | `{base}/messages` | `x-api-key` + `anthropic-version: 2023-06-01` | `thinking: {type: "enabled", budget_tokens: 1024/4096/12000}`（自动提升 `max_tokens`） | `content_block_delta.delta.thinking` |
| `.geminiNative` | `{base}/models/{model}:streamGenerateContent?alt=sse` | `x-goog-api-key` | `generationConfig.thinkingConfig.thinkingBudget` (`0/2048/8192/24576`) | `candidates[0].content.parts[*]` 中 `thought == true` 的 `text` |

**流式可靠性保障措施**：
- **32ms 合并缓冲 + 串行 `MainActor` 投递**：网络层每 32ms 合并一次 delta，并通过 `await MainActor.run` 串行交付，兼顾丝滑帧率、严格保序与零并发竞态。
- **跨分片 `<think>...</think>` 路由**：针对 OneAPI / Ollama / 第三方中转站把思维链直接内嵌在 `content` 中的情况，内置带前缀截断缓冲的状态机自动将 `<think>` 内部文字分流至 `reasoningContent`。
- **异常网关兜底**：支持数组结构 `delta.content`（`[{type:"text", text:"..."}]`）；当服务器忽略 `stream: true` 返回纯 JSON（无论 `Content-Type` 是 `application/json` 还是误标为文本）时自动回退至非流式 JSON 解析；自动检测 HTTP 200 载荷内嵌的 `error` 字段并抛出明确提示；若正文为空绝不渲染白屏气泡，自动回退展示已执行动作清单或思考超限提示。

#### `looma-action` 26 动作全权执行协议

流式完成后，`finalizeStreamedReply` 通过 `extractActionBlocks` 提取并剥离回复中全部 ` ```looma-action ... ``` ` 代码块（兼容单 JSON 对象 `{...}` 与批量 JSON 数组 `[{...}, ...]`），按当前权限校验后合并至同一次 `store.beginTransaction()` 原子事务依次执行：

| 模块 | Action `type` 清单 | 权限要求 |
| :--- | :--- | :--- |
| **想法库 (4)** | `add_idea`、`update_idea`、`convert_idea_to_project`、`soft_delete_idea` | `add_idea` 标准可用；其余需全权模式 |
| **项目与归档 (5)** | `create_project`、`update_project`、`pin_project`、`archive_project`、`soft_delete_project` | `soft_delete_project` 标准模式走确认卡；其余需全权模式 |
| **任务与时间线 (7)** | `add_task`、`update_task`、`move_task`、`append_task_note`、`reschedule_task`、`complete_task`、`soft_delete_task` | `add_task` / `reschedule_task` / `complete_task` 标准可用；其余需全权模式 |
| **Markdown 文档 (4)** | `create_document`、`update_document`、`link_document`、`soft_delete_document` | 全权模式 |
| **最近删除 (3)** | `restore_trash`、`permanently_delete_trash`、`empty_trash` | 全权模式 |
| **设置、备份与导航 (3)** | `update_settings`（覆盖外观、看板列名、全部浮窗毛玻璃/极光/动效/待机收缩、模型/思考强度/采样参数、备份开关与侧边栏）、`trigger_backup`、`navigate_to` | 全权模式 |

> 注：未配置 API Key 时自动切换至 `evaluateOfflinePrompt` / `runOfflineStreamingFallback`：对所有只读查询（含问号或查询关键词）严格只读汇报且不修改任何数据；`findMatchingTask` 仅匹配真实任务标题（不回退至无关待跟进任务），仅在明确下达完成/改约指令且命中具体任务名时执行可撤销写入。

---

## 5. 构建、图标生成、签名与打包流程

- **版本与更新记录**　[VERSION](../VERSION) 保存三段式版本号。发版时同步更新 `AppVersionInfo.fallbackSemanticVersion`、`releaseHistory` 首条记录和[更新记录](../CHANGELOG.md)。侧边栏和「设置 → 关于」从应用包的 `CFBundleShortVersionString` 读取版本。
- **构建号**　`scripts/build_app.sh` 将 `APP_BUILD` 写入 `CFBundleVersion`。更新默认构建号时，同步更新 `AppVersionInfo.fallbackBuildNumber`，用于在应用包外运行的场景。
- **扩展协议 (`ExtensionManager`)**：完整协议、权限模型、生命周期钩子与跨语言示例请查阅 [扩展开发指南](EXTENSIONS.md)。

### 1. 应用编译与组装 (`scripts/build_app.sh`)

执行步骤：
1. 运行 `swift build -c release` 生成优化后的原生二进制文件 `Looma`；
2. 清理并重建 `build/拾光 · Looma.app/Contents/{MacOS,Resources}`；
3. 运行内联 Swift + CoreGraphics 脚本动态矢量绘制 10 档（`16px` 至 `1024px`，含 `@2x`）应用图标至临时 `AppIcon.iconset`，随后调用 macOS 内置 `iconutil -c icns` 生成 `Contents/Resources/AppIcon.icns`；
4. 写入 `Contents/Info.plist`（配置 `LSMinimumSystemVersion = 14.0`、`NSHighResolutionCapable = true`、`NSSupportsAutomaticGraphicsSwitching = true`）；
5. 执行本地临时签名并校验应用包完整性，签名或校验失败时终止构建。

### 2. DMG 安装包制作 (`scripts/package_dmg.sh`)

执行步骤：
1. 应用包缺失或版本与 `VERSION` 不一致时，先运行 `build_app.sh`。打包前校验版本和签名。若同一版本内修改了源码或构建号，请先重新构建应用包。
2. 在 `build/.dmg_staging` 拷贝 `.app` 并创建指向 `/Applications` 的符号链接；
3. 调用 `hdiutil create -volname "拾光 · Looma" -format UDZO -imagekey zlib-level=9` 生成压缩镜像 `build/拾光 · Looma v<版本号>.dmg` 并清理暂存目录。

### 常用开发与验证命令

```bash
# 运行全部 Swift Testing 回归测试
swift test

# 快速语法检查与 Debug 编译
swift build

# Release 编译并生成 .app
./scripts/build_app.sh

# 一键打包 DMG 安装镜像
./scripts/package_dmg.sh

# 校验签名与 DMG 完整性
codesign --verify --deep --strict "build/拾光 · Looma.app"
hdiutil verify "build/拾光 · Looma v$(cat VERSION).dmg"
```

安装到本机前，先正常退出应用并保留上一版应用包。替换后在「设置 → 关于」核对版本号、构建号和最新一条更新记录。

---

## 6. 视觉 QA 无头快照导出器

`ShiNianApp.swift` 内置零依赖的 `PreviewSnapshotExporter`，可在不触碰用户真实数据的前提下（使用临时隔离目录 + `useSeedIfEmpty: true` 演示数据）离屏渲染 2x Retina (`2240×1400`) PNG 视觉回归截图：

```bash
"build/拾光 · Looma.app/Contents/MacOS/Looma" --render-previews /tmp/looma-qa-previews
```

默认输出 4 张关键状态截图：
1. `01_dock_liquid_glass_light.png`：浅色液态毛玻璃静息态浮窗
2. `02_dock_crystal_dark_glass.png`：独立暗夜玻璃展开态对话与 2px 流式扫光条
3. `03_settings_dock_effects.png`：「设置 → 浮窗与特效」实时壁纸预览工作室
4. `04_archived_projects.png`：「已归档项目」独立视图

---

## 7. 二次开发与维护规范

1. **新增持久化设置项（强约束）**：
   - 在 `Models.swift` 的 `AppSettings` 添加属性及默认值后，**必须**同步在自定义 `init(from decoder: Decoder)` 中以 `(try? c.decode(...)) ?? defaultValue` 形式解码，确保老用户的 `workspace.json` 零崩溃平滑升级。
   - 若希望全权模式 AI 也能修改该设置，同步补充 `AIEngine.swift` 中 `buildSystemPrompt` 的协议说明与 `executeSingleAction("update_settings")` 的解析分支。
2. **新增 AI Action 规范**：
   - 在 `AIEngine.buildSystemPrompt` 注册清晰 JSON Schema 与示例；
   - 在 `executeSingleAction` 实现对应分支，避免在单条动作内重复调用 `beginTransaction()`（由 `finalizeStreamedReply` 统一包裹批量事务）；
   - 非基础动作自动受 `aiFullAccessEnabled` 保护。
3. **SwiftUI / AppKit 避坑清单**：
   - **严禁**在 `LoomaApp` 根 Scene 持有 `@ObservedObject` / `@StateObject`；
   - **严禁**在浮窗流式聊天区使用 `LazyVStack` 或将 `ScrollView` 包在 `TimelineView` 中；
   - 新增浮窗腔体形态或尺寸变化时，**必须**同步更新 `GlobalOverlayController.currentVisibleCardSize()` 与 Combine 监听流，确保屏幕边缘展开零裁切；
   - 所有新增可交互按钮或热区需保留 `.pointingHand()`（或使用内置 `TactileButtonStyle` / `PillActionButtonStyle`）以维持一致的桌面端交互手感；
   - 调试或自动化测试时务必传入 `customStorageURL` 隔离存储，切勿直接读写用户真实的 `~/Documents/Looma/`。
