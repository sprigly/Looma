import Foundation
import SwiftUI

// MARK: - App Semantic Version & Release History (Internal convention: vMAJOR.MINOR.PATCH)

struct AppReleaseNote: Identifiable, Equatable {
    let version: String
    let date: String
    let title: String
    let tag: String
    let highlights: [String]

    var id: String { version }
}

enum AppVersionInfo {
    /// Fallback semantic version when running outside an `.app` bundle (e.g., `swift run` / `swift test`).
    static let fallbackSemanticVersion = "2.0.5"
    static let fallbackBuildNumber = "38"

    /// Public GitHub repository for open-source Releases & update checks.
    static let githubOwner = "sprigly"
    static let githubRepo = "Looma"
    static let githubRepositoryURL = URL(string: "https://github.com/\(githubOwner)/\(githubRepo)")!
    static let githubReleasesURL = URL(string: "https://github.com/\(githubOwner)/\(githubRepo)/releases")!

    /// Curated user-facing release timeline shown in Settings -> About.
    static let releaseHistory: [AppReleaseNote] = [
        AppReleaseNote(
            version: "v2.0.5",
            date: "2026-12-13",
            title: "修复保存、备份恢复与 AI 权限等 12 项问题",
            tag: "重要修复",
            highlights: [
                "连续编辑多篇文档或多个会话时，保存队列会按顺序写入，避免遗漏先前的修改。",
                "保存失败时保留待写内容并显示重试入口。仍有内容未保存时，更新程序会取消自动重启。",
                "整库恢复失败时回滚到原来的文档、会话和附件。若回滚中断，下次打开时会继续恢复。",
                "同步项目文档时保留「我的笔记」中的手写内容。标题被改名、无法确定笔记位置时，会保留原文并提示。",
                "AI 周报、项目候选和任务操作遵守当前读取范围，确认操作时会重新检查挂载权限。",
                "关闭备份或切换到云端后，恢复前的安全快照不再写入旧的本地备份目录。",
                "单独保存 AI 会话或删除独立文档后，定时备份和退出备份都能识别这些更改。",
                "从备份恢复单个 AI 会话后，可撤销会话和附件的变更。后续手动编辑会受到保护。",
                "在撤销期限内恢复刚删除的 AI 会话时，原附件仍可用。",
                "迁移资料库时支持嵌套的附件目录和空目录，并保留未登记在索引中的文件。",
                "本轮 AI 请求会使用选区和附件的提取正文，同名文件分别保留。后续对话继续使用摘要。",
                "发现更新版本时会清理失效的暂存包。延后重启时会再次核对安装包版本，避免装错版本。"
            ]
        ),
        AppReleaseNote(
            version: "v2.0.4",
            date: "2026-12-05",
            title: "修复更新弹窗内「立即重启并更新」失效问题，新增 3 套可选原生启动开屏动画",
            tag: "体验升级",
            highlights: [
                "修复更新弹窗（模态 Sheet）内点击「立即重启并更新」被 AppKit 拦截导致无响应的问题：点击后先主动脱离模态 Sheet 再执行原子替换与重启，弹窗内外一键更新均稳定生效",
                "新增 3 套原生启动开屏动画（星芒揭幕 / 极光掠影 / 纸境展开，默认「星芒揭幕」），主界面在底层并行加载零卡顿，任意点击可跳过",
                "在「设置 → 通用与仪表盘」提供开屏风格切换、关闭选项与实时「预览效果」按钮"
            ]
        ),
        AppReleaseNote(
            version: "v2.0.3",
            date: "2026-12-05",
            title: "支持长期常驻后台时每 24 小时自动静默检查更新",
            tag: "体验优化",
            highlights: [
                "版本更新检查新增 24 小时后台定时复查：即使多天不关闭应用，也会在开启「启动时自动检查 GitHub 新版本」时静默检测新发布并及时提醒（已暂存待重启或已跳过的版本不会重复打扰）",
                "同步优化版本更新通知体验与发行校验流程"
            ]
        ),
        AppReleaseNote(
            version: "v2.0.2",
            date: "2026-12-05",
            title: "更新弹窗支持原生 Markdown 富文本渲染与 Codex 式「下载后直接重启更新」",
            tag: "体验升级",
            highlights: [
                "新版本更新弹窗接入原生 SwiftUI Markdown 渲染引擎，清晰排版标题、列表、加粗、行内代码与可点链接，彻底告别原始 `##`/`**` 纯文本",
                "升级为应用内无感更新流程：点击「立即更新」后自动下载 DMG、后台静默挂载校验签名并暂存新版应用，就绪后点击「立即重启并更新」即可原子替换并自动重启（替换失败自动回滚，无写入权限时自动回退打开 DMG）",
                "暂存就绪后若选择「稍后重启」，侧边栏版本号与「设置 → 关于」均会保留绿色「重启更新」快捷入口，随时一键完成升级"
            ]
        ),
        AppReleaseNote(
            version: "v2.0.1",
            date: "2026-12-05",
            title: "AI 默认开启原生联网搜索（适配主流模型接口 + 免密兜底）与浮窗工具栏统一收容按钮",
            tag: "功能更新",
            highlights: [
                "AI 副驾默认开启联网搜索（可在「设置 → 云端 AI」或浮窗「+」菜单内随时关闭）：自动透传通义千问 `enable_search`、智谱 GLM `web_search`、Claude `web_search_20250305`、Gemini `google_search`、OpenRouter `web` 插件及 OpenAI 搜索模型参数，并自动附带参考来源链接",
                "对不支持服务端原生搜索的接口（如 DeepSeek 标准对话、本地 Ollama 或自定义中转站）自动降级启用内置免密网页搜索与网页正文读取（含内网 SSRF 安全拦截），接口返回 400 不兼容参数时自动重试不中断",
                "重构 AI 浮窗底部操作栏：将「文件 / 图片 / 截图 / @ 挂载 / / 指令 / 联网搜索」统一收容至单个紧凑的「+」功能按钮中，大幅释放横向空间，浮窗更清爽不拥挤"
            ]
        ),
        AppReleaseNote(
            version: "v2.0.0",
            date: "2026-12-04",
            title: "正式开源发布：GitHub 版本检测与一键更新、侧边栏版本号直显与全量文案打磨",
            tag: "开源发布",
            highlights: [
                "新增基于 GitHub Releases 的原生版本检查与更新系统：支持启动时静默检测与「设置 → 关于」/ 菜单栏随时手动检查，发现新版本时展示完整更新日志，支持「立即更新」（直接下载 DMG 并自动打开安装包）、「跳过此版本」与「稍后提醒」",
                "侧边栏顶部「拾光 · Looma / 想法与项目跟进」下方直接显示当前版本号，点击可直达「关于」页；有未跳过的新版本时自动亮起轻量角标提醒",
                "全面精简应用内提示文案，移除开发过渡期冗长说明，并补齐中英双语开源说明文档与 MIT 许可证"
            ]
        ),
        AppReleaseNote(
            version: "v1.9.9",
            date: "2026-12-03",
            title: "彻底取消备份恢复密钥的系统钥匙串登录授权弹窗，改存本机 0600 私密目录",
            tag: "重要修复",
            highlights: [
                "将 `BackupDeviceKey` 从 macOS 系统钥匙串（`SecItem*`）整体迁移至本机私密目录 `~/Library/Application Support/Looma/backup-recovery-keys.json`（目录 `0700`、文件 `0600`，严格隔离于工作区与同步备份目录之外，永不随备份上传）",
                "彻底消除每次更新版本或点击「设置 → 云备份」时频繁弹出系统「登录钥匙串授权」密码框的问题，开源用户自行构建也能零弹窗无缝使用免密加密备份",
                "云备份加密卡支持旧版钥匙串升级引导：可一键导入已导出的恢复密钥解锁旧快照，或一键生成新本机私密密钥继续加密后续备份"
            ]
        ),
        AppReleaseNote(
            version: "v1.9.8",
            date: "2026-12-02",
            title: "安全与数据完整性加固：备份附件双向白名单、手动恢复端点保护、AI 文档写操作范围隔离与整库恢复写盘校验",
            tag: "安全加固",
            highlights: [
                "收紧备份附件双向读写边界至明确登记的附件目录：备份时仅允许打包工作区 `assets/` 内被引用且经真实路径校验的普通文件及已保存会话 `ai_sessions/attachments/<sessionId>/`，杜绝库外路径或符号链接随快照外泄；恢复外部快照时同样强制白名单与登记校验，彻底阻断向 `extensions/` 等工作区敏感目录写入文件",
                "统一手动恢复与 AI 恢复的凭据与权限保护策略：`restoreFromBackupSnapshot` 默认启用 `preserveLocalAuthority: true`（设置页手动恢复同步开启），恢复快照不再覆盖本机 AI 服务商、自定义 Base URL、模型、自定义请求头、MCP 服务、权限范围与云备份端点，防止本机密钥被重定向至快照中的第三方地址",
                "全面加固 AI 文档操作范围隔离：在「仅当前项目」或「仅手动挂载」读取范围下，即使开启全权模式，`update_document`、`link_document`、`unlink_document`、`soft_delete_document`、`export_markdown` 与 `navigate_to` 均严格限定在当前授权范围查找目标，未命中时绝不回传越界文档标题",
                "重构整库恢复为「暂存区全量严格写盘 + 回读校验后再提交内存」事务流：消除恢复写盘阶段的静默 `try?`，在写入附件与全部分片（`documents/`、`ai_sessions/`、`workspace.json`）并完成磁盘回读核验前绝不更新内存或提示成功，磁盘满或目录只读时精准报错且原工作区保持完整"
            ]
        ),
        AppReleaseNote(
            version: "v1.9.7",
            date: "2026-12-02",
            title: "修复 AI 假执行/历史回执污染、自动项目文档备注提取与云备份设置页卡顿美化",
            tag: "重要修复",
            highlights: [
                "彻底修复 AI 多轮对话“声称已执行实际未落库”与中途静默断开：根除将 `[本轮已执行本地操作：…]` 拼入 assistant 历史导致的上下文模仿污染（改为宿主侧系统回执注入并自动清洗旧会话伪造回执）；新增 `looma-action` 畸形/截断 JSON 自动修复与分批抢救续传、伪造回执与未履约意图自动拦截重试，严禁空口宣称已完成",
                "优化自动生成项目文档的备注提取与系统日志过滤：「最后一条备注」与第 4 节「任务详情与备注记录」同时纳入用户备注与 AI 进展记录，并彻底剔除「设为等待中」「恢复正常推进」「状态变更为「已完成」」「创建任务并放入」等系统状态日志，同时将等待状态切换改为 `.statusChange` 记录",
                "彻底消除「设置 → 云备份」点击卡顿及需多次点击问题并焕新界面：将快照列表与去重池扫描合并为轻量缓存探针并全量移至后台线程异步执行（0ms 阻塞主线程）；设置顶部标签栏移除多余横向嵌套滚动消除点击手势抢占；云备份页重构为自适应深浅色的苹果级「云端守护概览 + 加密策略 + 快照时间线」界面"
            ]
        ),
        AppReleaseNote(
            version: "v1.9.6",
            date: "2026-12-02",
            title: "AI 直接管理备份与恢复",
            tag: "功能更新",
            highlights: [
                "AI 可按路径导入 Markdown 和文本文件，也可将指定文档导出为 Markdown。",
                "AI 可按路径配置和测试备份、比较快照、导出和恢复数据。这些操作可在任意页面发起。",
                "备份配置按实际改动保存。恢复密钥可由本地文件导入或导出；整库恢复沿用高风险确认设置，并先生成安全快照。"
            ]
        ),
        AppReleaseNote(
            version: "v1.9.5",
            date: "2026-12-01",
            title: "版本化备份、免密码加密与进行中任务分组",
            tag: "功能更新",
            highlights: [
                "同步文件夹按内容去重，支持按时间点恢复和导出完整快照。开启备份加密后可使用本机钥匙串，换机时可导入恢复密钥。",
                "云备份设置新增「位置与计划」。可以先测试新连接，点「保存」后生效，点「取消」或按 Esc 可放弃修改。恢复前可对比当前资料库与快照。",
                "等待中的任务并入「进行中」，升级后保留等待原因和跟进日期。你可以在任务卡上暂停或恢复推进。",
                "在「设置 → 项目与看板」切换行内标签、双段按钮、暂停与恢复、列内分组。选择列内分组后，可拖动卡片在正常推进和等待中之间切换。",
                "AI 可按项目定位同名任务，切换看板样式、设置等待与跟进、删除列并迁移任务，也能直接打开指定任务。"
            ]
        ),
        AppReleaseNote(
            version: "v1.9.4",
            date: "2026-11-30",
            title: "自定义看板支持删除列与迁移任务",
            tag: "新功能",
            highlights: [
                "在「设置 → 项目与看板 → 自定义看板列」点击垃圾桶即可删除空列。有任务的列会先显示任务数量，并让你选择迁移到哪一列。",
                "删列对所有项目生效，归档项目和回收站中的任务也会随列迁移。点击「撤销」可同时恢复原列和任务位置。",
                "看板至少保留一列。删除「待做」后，新建任务和想法转项目的首张任务卡会进入现有列。"
            ]
        ),
        AppReleaseNote(
            version: "v1.9.3",
            date: "2026-11-30",
            title: "项目文档自动同步（纯本地规则引擎，无 AI 消耗）与通用设置开关",
            tag: "新功能",
            highlights: [
                "新增「项目文档自动同步」：纯本地确定性规则引擎（零 AI 调用），自动为每个项目维护 1 份「项目名 · 项目文档」，涵盖项目概述与来源想法、状态总览进度条、按列任务清单、可折叠任务完整时间线、按天汇总项目时间线、关联文档目录与清单进度，以及 7 类自动规则检查",
                "全生命周期无感同步且保护手写笔记：项目或任务每次新增、修改、归档、移入回收站、恢复或彻底删除时自动同步对应文档；正文末尾「## 我的笔记」下方所有手写内容始终原样保留，仅在结构数据实际变化时写入，绝不打断编辑或破坏原子撤销栈",
                "在「设置 → 通用与仪表盘」新增「自动为每个项目维护项目文档」开关（默认开启，关闭后仅暂停同步不删除已有文档）；项目看板关联文档栏直达展示自动项目文档芯片，文档库自动标识「自动同步」并关联所属项目，同时支持 AI 通过设置指令切换"
            ]
        ),
        AppReleaseNote(
            version: "v1.9.2",
            date: "2026-11-30",
            title: "紧急修复简洁输入框不可输入/打字不可见、收起后焦点丢失，并完整兼容 DeepSeek DSML 工具调用格式",
            tag: "热修复",
            highlights: [
                "彻底修复 AI 浮窗简洁（单行）输入框无法点击输入且键入文字不可见的缺陷：新增 `DockComposerScrollView` 在每次布局强制同步单行 `NSTextView` 非零高度与无限宽 `textContainer.containerSize`，确保点击任意位置即刻获焦、键入文字清晰可见并支持超长内容横向滚动",
                "修复 AI 浮窗手动点 `▾` 收起或待机唤醒后输入框失去焦点：显式收起后点击简洁输入框直接原地打字不再被强制弹开或丢焦；切换腔体/唤醒浮窗时自动将焦点与光标精准移至文末",
                "完整兼容 DeepSeek-V3.2 / R1 原生 DSML（`<｜DSML｜function_calls>` / `<｜｜DSML｜｜ calls>`）与 `<tool_call>` 工具调用语法：流式阶段即时遮罩绝不泄漏原始标签，结束后自动解析参数并真实执行对应本地动作；同时停止向 DeepSeek 模型发送不兼容的 `reasoning_effort` 参数以消除接口报错"
            ]
        ),
        AppReleaseNote(
            version: "v1.9.1",
            date: "2026-11-30",
            title: "Agent 级真实上下文压缩引擎（/compact + 8K–2M 自定义上限 + 90% 自动压缩）、AI 全权操作可靠性升级与浮窗收回帧级同步",
            tag: "重要升级",
            highlights: [
                "重构 AI 上下文记忆与真实压缩引擎：彻底移除旧版硬编码 12 条消息断崖与空转统计，改用按真实 Token 预算滑动的上下文窗口（默认 128K，支持 32K / 64K / 128K / 200K / 1M 快捷档及 8K–2M 任意自定义输入）；上传文件/划词/OCR 摘要与历史写操作回执持久写入上下文，多轮追问不再失忆",
                "上线 Agent 级 `/compact` 命令与 90% 自动压缩闭环：输入栏底栏右侧新增实时「上下文环形占用胶囊」，点击即可查看系统提示 / 压缩记忆 / 对话历史 / @挂载四段占比、自定义上限与 80/85/90/95% 阈值；触发 `/compact [重点]` 或达到阈值时自动调用当前云端模型（离线支持本地结构化提炼）将早期对话浓缩为 5 段持久化长期记忆，同时保留最近原文并在聊天流中插入可展开的记忆分割卡",
                "全面加固 AI 全权应用操作可靠性并瘦身系统提示词：精简每轮冗余的 40 项外观特效提示词（改按需 `all_settings` 查询），为写操作新增精准失败原因回传与 1 轮自动自纠（拒绝静默吞错或将未命中项目名的任务误塞入首个项目）；新增文档局部精准替换（`replace_old`/`replace_new`）、文档直达跳转、`backup_history` 真实磁盘快照与 `blobs/` 去重池检测、`clean_backup_blobs` 清理及全部 v1.9.x 设置项操控",
                "彻底修复 AI 浮窗自动收回/收缩时「内容先缩回、外框慢半拍跟上」的视觉脱节：将 `NativeGlassView` 毛玻璃底板、高光倒角、极光流光边框与环境光晕统一绑定至 120Hz `Animatable` 同步容器，并改用持久化 `paused TimelineView` 消除视图身份重建，收回与待机收缩全程帧级咬合如液态玻璃"
            ]
        ),
        AppReleaseNote(
            version: "v1.9.0",
            date: "2026-11-30",
            title: "文档库「沉浸杂志画卷」焕新（悬浮大纲 + 云端单篇版本切换）、附件去重池 blobs/ 与退出/快捷云备份",
            tag: "重磅升级",
            highlights: [
                "全新「方案 A · 沉浸杂志画卷」文档库：左侧文档列表收轻为可一键折叠的 252pt 抽屉并重构为极简两行扫描卡片；顶部收敛为单行极简导航条，将大标题、关联项目、云端版本数与阅读时长自然融入正文纸张顶部，阅读态自动去除与标题重复的首行 H1；支持阅读宽度（640 / 700 / 780px）与无衬线 / 书卷衬线随心切换",
                "新增「零挤压章节大纲」与直连云快照的「☁️ 云端版本」抽屉：正文右侧默认以极细悬浮书签刻度常驻（0px 挤压正文），鼠标划过即浮现章节目录并支持一键「📌 固定」与滚动联动高亮；「云端版本」直接读取云备份目录中的历史快照（自动去重本篇未变动快照，不在本地重复存副本），支持上一云端版/下一云端版切换、行级红绿 Diff 对比与「仅恢复本篇文档」",
                "云备份升级为「轻量完整快照 + blobs/ 附件去重池」架构：图片/PDF 在明文模式按 SHA-256、加密模式按口令派生 HMAC-SHA256 + AES-256-GCM 密文去重（同一附件跨 30 份快照仅存 1 份，体积暴降 95%）；新增「保留份数上限（含不限/永久保留）」与引用计数安全垃圾回收（含未解锁加密快照防误删熔断）",
                "打通全实体逐项精准恢复与无感备份触发：在「设置 → 云备份 → 对比与恢复」中支持对单个项目（含关联任务）、单条任务、单条想法、单篇文档或单个 AI 会话一键「仅恢复此项」；新增「关闭应用时有改动自动备份」与可自定义全局/菜单快捷备份（默认 ⌥ ⌘ B）"
            ]
        ),
        AppReleaseNote(
            version: "v1.8.9",
            date: "2026-11-30",
            title: "云备份完整三层回滚闭环（看/比/回）、文档库舒展排版升级与划词浮标跨应用增强+翻译避让",
            tag: "重要升级",
            highlights: [
                "打通云备份「看 · 比 · 回」三层安全闭环：在「设置 → 云备份」新增实时快照时间线（自动扫描阿里云盘/iCloud 同步目录与本地恢复保护快照，亦支持任选外部快照文件）；点击任意快照即可只读对比当前资料库差异（清晰列出将找回、将回退、快照后新增与一致数量，支持加密快照口令解锁）；执行回滚前强制自动生成并校验一份「恢复前安全快照」，且保留你的网盘目录配置与本机 MCP 凭据，支持随时反悔回滚",
                "全面舒展文档库信息密度与阅读排版：左侧文档列表拓宽至 274pt 并重构为「标题 → 单行摘要 → 日期/单关联徽标」三层清爽卡片，大幅提升扫视效率；右侧阅读视图正文收窄至 700px 黄金行宽（约 65–75 字符），增大页面留白、标题字号层级（H1 26px / H2 20px / H3 16.5px）、段落间距、引用/提示卡与表格单元格呼吸感",
                "强化跨应用划词唤醒并解决与翻译软件浮标重叠：按下鼠标时提前唤醒 Chrome / VS Code / Obsidian / Notion 等 Electron/Chromium 无障碍树，放开终端 ⌘C 安全兜底并加入 10ms 按键间隔提高无痕复制成功率；新增「与翻译工具共存模式」（智能避让 / 礼让翻译软件 / 始终贴近光标），通过原生窗口层探测 Bob / 沉浸式翻译 / PopClip 等悬浮图标并自动错开位置"
            ]
        ),
        AppReleaseNote(
            version: "v1.8.8",
            date: "2026-11-30",
            title: "集中清零问题池 4 项交互缺陷并大幅降低划词误触发：流式失焦收起、听写占位不重叠、单一完成提示与划词浮标精调",
            tag: "体验修复",
            highlights: [
                "修复 AI 流式输出期间点击浮窗外无法自动收起：流式生成时点击窗外同样平滑折叠至极简状态条/待机胶囊（「AI 生成中…」），后台流式输出与增量渲染完全不中断，点回即续看完整内容",
                "彻底修复系统语音听写（双击 fn）与中文输入法组合态时占位提示语重叠：将展开多行与收起单行输入框统一升级为原生自绘占位层，实时检测 `hasMarkedText()` 与 `string`，文字一上屏零延迟隐藏占位语",
                "修复 AI 执行完本地写操作后同时弹出两个完成提示：建立单通道通知路由并抑制批量子动作中间 Toast——AI 浮窗可见时仅显示浮窗顶部撤销条，浮窗收起后台完成时仅显示主窗口 Toast",
                "全面精修划词浮标视觉、定位与防误触：为透明浮标窗口预留 16pt 柔和阴影留白彻底消除矩形截断阴影；引入 activeAlways 追踪层让后台悬浮图标悬停稳定显示手型光标；默认精准定位光标右下方并支持贴右/贴底自动翻转；同时严格过滤双击误触、滚动屏幕后误触、垂直拖动滚动条与旧选区重复弹出"
            ]
        ),
        AppReleaseNote(
            version: "v1.8.7",
            date: "2026-11-30",
            title: "AI 浮窗升级「精致玻璃内嵌盒」满宽多行输入区、文件上传专属隔离目录，并全面修复跨应用与文档库划词浮标",
            tag: "体验升级",
            highlights: [
                "全新「风格 1 · 精致玻璃内嵌盒」AI 展开输入区：输入框独占全宽并支持 2～5 行弹性平滑撑高（原生 IME 安全 Enter 发送 / Shift+Enter 换行 / ⌘V 直接粘贴文件或图片），聚焦自带柔和极光呼吸光晕；彻底修复旧会话胶囊虚胖空白占位问题，老会话标题再长也不再挤压打字视野",
                "底栏工具区全面丰富且零抖动：集成「文件上传（PDF / Markdown / TXT / CSV / JSON / 代码，亦支持直接拖入浮窗）」「图片与截图菜单」「@ 挂载上下文」「/ 快捷指令」与常驻渐变发送钮，所有交互与附件卡片均配丝滑弹簧微动效",
                "AI 上传文件与图片专属目录隔离（ai_sessions/attachments/）：临时对话存入 temp/ 并在清空时自动清理，转存为永久会话自动迁移至对应 <session-id>/，删除会话同步连带清理且兼容含附件备份恢复，绝不散落污染桌面或文档库",
                "全面修复跨应用与文档库划词浮标：为 Chrome / Arc / 微信 / Electron / VS Code 补齐 AXManualAccessibility、参数化选区与无痕剪贴板兜底（严格跳过密码框与终端），新增拾光文档库内免辅助功能权限直出 ✨ 浮标，未展开时收紧窗口尺寸杜绝遮挡点击，并优化偏好设置权限自检提示"
            ]
        ),
        AppReleaseNote(
            version: "v1.8.6",
            date: "2026-11-30",
            title: "文档库全面升级为原生 WebKit 全规格 Markdown 排版引擎与阅读优先模式（彻底告别代码式展示与表格残缺）",
            tag: "体验升级",
            highlights: [
                "文档库预览引擎全面接入全规格原生 WebKit Markdown 引擎：彻底替换旧版精简预览器，现已完整支持所有形态表格（标准/无边框/对齐/中文全角竖线/合并单元格 HTML 表格/ASCII 字符表及一键复制）、多级标题（H1–H6 与锚点目录跳转）、无限嵌套列表、GitHub Callout 提示卡、代码语法高亮与一键复制、离线 LaTeX 数学公式、脚注、折叠详情块与 YAML Frontmatter 元数据胶囊",
                "文档库默认切换为「预览」阅读视图：打开任意文档即刻呈现清爽完整的富文本排版，不再一打开就被左侧等宽源码界面占据半屏；顶部「预览 / 分屏 / 编辑」与「编辑正文」一键切换，新建空白文档自动进入分屏实时预览，编辑工具栏新增「表格」快捷模板",
                "新增预览内交互式待办清单勾选与沙盒安全本地图片加载：在预览/分屏模式下可直接点击复选框同步写回文档源码；通过自研安全 URL Scheme 异步渲染本地相对路径/绝对路径截图附件，并提供「打开原图」快捷按钮与路径越界防护",
                "优化 AI 写入文档与侧栏摘要清洗：自动修复模型偶尔输出的单行转义换行或外层 markdown 代码块包裹，文档列表摘要自动跳过 YAML Frontmatter 与表格分隔符，侧栏展示更干净"
            ]
        ),
        AppReleaseNote(
            version: "v1.8.5",
            date: "2026-11-29",
            title: "AI 聊天引擎升级为原生 WebKit 增量流式渲染与全规格 GFM/扩展 Markdown 引擎（彻底告别卡顿与表格错乱）",
            tag: "重要升级",
            highlights: [
                "全新原生透明 WebKit 聊天渲染引擎（零第三方依赖）：将 AI 消息排版、表格布局、语法高亮与滚动完全卸载至独立 GPU WebContent 进程，并以块级增量 DOM 差量更新仅重绘末尾流式块（已输出段落/表格零重绘），彻底消除长文与多表格流式输出时的卡顿与掉帧",
                "流式期间彻底清零主线程 SwiftUI 动画风暴：展开对话时停用整窗 640×460 毛玻璃旋转模糊 TimelineView，将流光条、思考脉冲与光球全部重构为纯 CoreAnimation GPU 动画，并将流式长度检测升级为 O(1) UTF-8 字节计数与免扫描快路径",
                "完整支持全形态 Markdown 表格：覆盖标准管道表、无边框表、单列表、对齐语法（左/中/右）、转义竖线与行内代码内竖线、单元格多行 <br> 换行、宽表横向平滑滚动与一键复制表格，并支持带 colspan/rowspan 合并单元格的安全 HTML 表格与 ASCII 字符表",
                "补齐完整 GFM + 扩展 Markdown 生态：支持无限层级混合嵌套列表与任务清单、列表内嵌代码块/引用、GitHub Callout 提示卡（NOTE/TIP/WARNING/CAUTION）、代码语法高亮（Swift/Python/JS/JSON/SQL/Bash/Diff 等）、脚注、可折叠 details、定义列表、键盘键帽 kbd、高亮 mark、离线 LaTeX 数学公式渲染及严格 XSS 清洗防护"
            ]
        ),
        AppReleaseNote(
            version: "v1.8.4",
            date: "2026-11-29",
            title: "彻底修复 AI 流式卡顿、回复中途截断与 Markdown 排版混乱，并全面加固权限、备份、录屏与性能",
            tag: "重要修复",
            highlights: [
                "重构 AI 实时流式管线彻底告别「1秒1字符」卡顿：将流式文本隔离至独立轻量缓冲区（不再每帧写入 AppStore 设置或重绘历史消息与整个应用），并在后台线程非阻塞清洗合并，同时隔离鼠标高光与轻量化极光动画层",
                "彻底修复 AI 回复中途折断/截断：修复推理标签分离器在正文或代码块提及思考标签时误吞后文的问题；升级专属长连接流式会话、自动为思考模型补足最大输出长度预算、检测 token 上限与异常断流并在出错时完整保留已输出内容",
                "全面重构 AI Markdown 排版引擎：合并多行引用卡、支持多列表格自适应列宽与横向滚动（彻底告别单字竖排挤压）、支持加粗斜体/下划线/转义符/彩色行内代码胶囊/流式未闭合标记防闪烁，并消除长文本被裁切省略的问题",
                "安全与可靠性全面加固：AI 深读严格遵守「仅 @ 挂载 / 当前项目」隐私范围、修复同轮查询与写入混合动作丢失、AI 新增本地 stdio MCP 程序强制弹窗单独授权、明文备份脱敏 MCP 请求头与环境变量、开启含附件备份时真实打包并支持空目录一键恢复",
                "截图/录屏与性能升级：窗口模式改用单窗口独立采集过滤器（遮挡/移动窗口不串屏）、修复启动录屏后立即点击停止可能泄漏采集流的竞态、完整保留录屏末尾静止展示时长、并行读取扩展标准输出与错误流防死锁，并将 ⌘K 快速切换器进度统计与文档搜索提速百倍"
            ]
        ),
        AppReleaseNote(
            version: "v1.8.3",
            date: "2026-11-29",
            title: "AI 副驾全权读写能力彻底补齐：版本与完整更新历史感知、按需深读与全应用操控",
            tag: "功能更新",
            highlights: [
                "打通 AI 版本与更新历史感知：AI 副驾现可随时准确读取当前版本号与完整历史更新日志（含离线只读模式查询），不再出现无法识别近期更新的情况",
                "新增多轮按需深读工具（query_app_data，最高 5 轮闭环）：全权模式下 AI 可直接读取任意文档完整正文、项目任务完整时间线历史、历史 AI 会话记录、云备份快照历史、扩展运行日志、实时桌面钉图与全部非机密配置（同时严守本机 API 密钥隔离不泄露）",
                "彻底补齐 AI 全权操控动作清单：新增项目分类增改删、文档解除关联、任务清除跟进提醒、回收站一键全恢复、桌面钉图排版/合卷/收纳/关闭、MCP 服务增删启停与工具同步、AI 历史会话管理，以及启动截图/录屏/打开资料库与权限设置等原生动作",
                "补全 update_settings 全部新旧设置项：现可直接指挥 AI 切换多张钉图模式、跨应用划词浮标、默认识图策略、首页仪表盘模块、左侧主菜单外显、待机收缩与失焦收起等所有配置"
            ]
        ),
        AppReleaseNote(
            version: "v1.8.2",
            date: "2026-11-29",
            title: "截图三模式升级（区域/窗口/全屏）、录屏停止栏防启动栏遮挡与设置/归档/回收站界面全面美化",
            tag: "体验升级",
            highlights: [
                "原地截图全面对齐录屏三模式：顶部新增紧凑毛玻璃切换条，支持「框选区域 / 应用窗口 / 全屏截图」一键切换；窗口模式下光标悬停实时高亮并单击锁定，全屏模式自动弹出防遮挡标注工具栏且支持一键重选",
                "彻底修复录屏靠近屏幕底部时「开始录制」与录制中「停止」悬浮控制栏被 macOS 程序坞（启动栏 / Dock）遮挡导致无法点击的问题：严格避让可见区与自动隐藏 Dock 触发带，并将控制栏层级提升至 Dock 之上，始终清晰可点",
                "全面美化「偏好设置」界面：清理早期测试阶段文案，重构所有分页的图标徽标卡片层级；在「通用与仪表盘」推出 macOS 风格可视化浅色/深色/自动窗口主题预览卡与 2×2 仪表盘模块网格",
                "深度焕新「已归档项目」与「最近删除」页面：统一视觉页头与指标摘要条，为已归档新增排序与彩色顶部标识卡，为最近删除新增分类筛选、搜索、一键全部恢复与紧凑安全提示条"
            ]
        ),
        AppReleaseNote(
            version: "v1.8.1",
            date: "2026-11-29",
            title: "桌面钉图全面重构：8 方向贴边缩放、首击涂画修复、悬停毛玻璃相片卷与 Esc/Delete 删单张",
            tag: "体验升级",
            highlights: [
                "全新纯 AppKit 8 方向等比缩放：鼠标移至钉图四边与四角自动切换缩放光标，拖拽任意边角均可 120Hz 顺滑放大缩小，且始终保持清晰等比与对边锚定",
                "彻底修复钉图上「涂不动」的问题：改用原生 AppKit 首击直达绘制层，点开马克笔/画笔/矩形/箭头后第一笔即可顺滑涂画，缩放后矢量依然锐利不偏移",
                "推出微信/macOS 照片级「相片卷」并保留「多张独立悬浮」双方案：可在「扩展库 → 屏幕截图与标注」与设置中随心切换，支持拆出独立对照窗与一键收回相片卷",
                "全新分离式悬停毛玻璃控制条与智能居中缩略图卷轴：静置时 100% 纯图零占空间，鼠标悬停才柔和浮现；切换照片时缩略图自动平滑居中跟随，不再重头滚动",
                "防小图误触关闭：关闭按钮独立置于外置控制条，且支持悬停或选中钉图时直接按 Esc 或 Delete (⌫/⌦) 仅删除当前这一张，绝不误关其他钉图"
            ]
        ),
        AppReleaseNote(
            version: "v1.8.0",
            date: "2026-11-29",
            title: "钉图全能升级（1:1 原尺寸 / 触摸板防误触 / 原位画笔翻译 / 菜单栏收纳托盘）、划词浮标与多模态默认策略",
            tag: "体验升级",
            highlights: [
                "桌面钉图彻底重构：严格按屏幕 Retina 缩放 1:1 原始尺寸显示（告别放大失真）；触摸板改用双指捏合 / ⌘+滚动 / 四角拖拽自由缩放并屏蔽惯性滚轮，双击默认折叠为迷你贴图，彻底解决触摸板双指滑动时钉图意外消失的问题",
                "钉图现支持直接「原地标注」（画笔 / 荧光马克笔 / 矩形框 / 箭头 / 橡皮擦，缩放后依然高清不偏移）与「原位文字翻译覆盖」（离线 Vision 定位文字块并采样背景色，译文直接贴合覆盖在原文字上方，一键切换原文/译文）",
                "新增顶部菜单栏「📌 钉图收纳托盘」：多张钉图支持缩略图预览、网格整齐平铺、右侧停靠对齐、一键全部收纳/恢复，以及清晰区分的单张关闭与一键全部关闭",
                "新增跨应用「划词自动弹出悬浮图标」（类似划词翻译）：在其他应用选中文字后光标旁轻盈浮出 ✨ 图标，悬停展开「译 / 提炼 / 灵感 / 问 AI」一键动作（可在设置中随时开关）",
                "在「设置 → 云端 AI」新增默认图片识别策略（默认「优先多模态原图」，报错自动降级离线 OCR）；优化 AI 聊天框截图入口，使其发起的截图、翻译与提字均直接回到当前聊天框"
            ]
        ),
        AppReleaseNote(
            version: "v1.7.0",
            date: "2026-11-29",
            title: "截图问 AI（多模态 + 离线 OCR 双轨）、离线提字、无限多张桌面钉图、@扩展锁定与全局划词",
            tag: "功能更新",
            highlights: [
                "全新「截图即问 AI」视觉闭环：原地截图工具栏与 AI 浮窗支持一键框选、⌘V 贴图与拖图提问；兼容 OpenAI / Anthropic / Gemini 三协议多模态传图，对纯文本模型（如 DeepSeek）自动无缝降级为 macOS 原生 Vision 离线 OCR 提字，支持芯片一键切换「视觉原图 ↔ 离线 OCR」及接口报错自动降级重试",
                "新增 100% 离线「Vision OCR 提字」：原地截图工具栏或输入 /ocr 框选文字，毫秒级识别中英文并自动复制，零 API 费用",
                "新增 Snipaste 级「桌面悬浮钉图」：支持同时钉挂无限多张置顶参考图，自由拖动、滚轮无级缩放、⌥+滚轮调节透明度，右键支持「问 AI / 离线提字 / 复制 / 保存 / 关闭全部钉图」，双击或 Esc 即关",
                "全面升级 AI 副驾指令体系：输入 @ 除挂载项目与文档外，现可直接锁定扩展（@扩展）与 MCP 服务（@MCP）；输入 / 新增 /screen、/ocr、/pin 与 /weekly（近 7 天进展自动生成周报）",
                "新增「全局划词呼出 AI」快捷键（默认 ⌥ ⇧ E，支持自定义）：在任意应用选中文本即可携带选区唤起液态玻璃浮窗，一键翻译、提炼要点、存想法或拆任务"
            ]
        ),
        AppReleaseNote(
            version: "v1.6.3",
            date: "2026-11-29",
            title: "彻底修复教程录屏界面卡死、悬浮控制栏点击失灵与视频封装超时阻塞",
            tag: "问题修复",
            highlights: [
                "修复录屏准备浮层因全屏 .position + .onHover 叠加造成的点击拦截与光标悬停死循环，顶部模式切换栏与底部「开始录制」按钮改用精准紧凑热区，拖拽框选与窗口切换全程丝滑不卡顿",
                "重构录屏悬浮控制栏为可获焦面板并配备独立左侧拖动手柄，彻底解决此前「停止」「暂停」及画笔/马克笔/橡皮擦按钮点击易被窗口拖动吞掉的问题",
                "加固 ScreenCaptureKit + AVAssetWriter 管线：统一同快照 Display/Window 过滤、补齐 scalesToFit 整数选区对齐、按需延迟开帧并增加全阶段安全超时与静止画面尾帧保底，零帧或重复停止绝不假死"
            ]
        ),
        AppReleaseNote(
            version: "v1.6.2",
            date: "2026-11-29",
            title: "截图与教程录屏全链路十字准星光标修复",
            tag: "问题修复",
            highlights: [
                "引入 AppKit 级 CursorControlledHostingView 光标矩形与追踪区域管理：进入截图选区、教程录屏框选/选窗及实时画笔/马克笔/橡皮擦绘制时，鼠标指针始终稳定锁定为原生十字准星（+），移动或拖拽时不再闪回普通箭头",
                "悬停至底部快捷工具栏或顶部录制模式栏时自动恢复标准指针，交互指向清晰自然"
            ]
        ),
        AppReleaseNote(
            version: "v1.6.1",
            date: "2026-11-29",
            title: "扩展库 4 分栏重构、实时搜索筛选与头部减负",
            tag: "体验升级",
            highlights: [
                "将「扩展库」由单列长页面重构为顶部 4 分栏结构：「内置模块 / 外部扩展 / MCP 服务 / 运行记录」（附实时数量角标），无论安装多少扩展都可一屏直达、彻底告别长滚屏",
                "为「外部扩展」新增实时关键字搜索与「全部 / 已启用 / 已停用」筛选，为「MCP 服务」新增独立面板、工具检索与内置引擎分工说明",
                "屏幕录制权限提示条改为仅在未授权时展开提醒，已授权后自动收敛为页头右上角小绿标；同步收紧扩展卡片与媒体目录条，单屏信息密度更舒展"
            ]
        ),
        AppReleaseNote(
            version: "v1.6.0",
            date: "2026-11-29",
            title: "原生教程级静音录屏（实时马克笔/橡皮擦）、第三方扩展快捷键与原生 MCP 客户端",
            tag: "功能更新",
            highlights: [
                "全新原生 ScreenCaptureKit + AVAssetWriter 静音高清录屏（.mp4）：彻底修复旧版命令行录屏无法启动的问题，支持「框选区域 / 指定应用窗口 / 全屏录制」三种模式自由切换",
                "教程级实时录屏批注系统：录制期间可随时在「操作应用（鼠标穿透）」与「画笔 / 荧光马克笔 / 矩形框 / 箭头 / 橡皮擦 / 一键清空」之间切换，控制栏与红框自动从成片中排除，顶部菜单栏实时计时并支持一键停止",
                "第三方（外部社区）扩展现已开放按需录制全局快捷键（默认不设置，支持单键 F1–F19 与组合键，在扩展卡片上随设随清）",
                "打通 AI 副驾调用扩展（run_extension / toggle_extension）与原生内置 MCP（Model Context Protocol）客户端：支持本地 stdio 与远程 Streamable HTTP MCP 服务及 Claude/Cursor 格式 JSON 一键导入，AI 可多轮真实调用外部工具并自动汇总回复"
            ]
        ),
        AppReleaseNote(
            version: "v1.5.0",
            date: "2026-11-29",
            title: "原地锁定悬浮截图体验、单键 F2 快捷键、屏幕录制权限检测与 AI 回复纯净净化",
            tag: "体验升级",
            highlights: [
                "全新「原地锁定」原生截图架构（基于 ScreenCaptureKit）：框选释放后直接原地冻结锁定，紧贴选区下方弹出固定尺寸快捷标注工具栏，不再跳转独立新窗口，彻底消除首次截图失效与遮挡视图问题",
                "重构标注工具栏为严格定宽布局并升级 AppKit 键盘事件管线：切换荧光笔/马赛克不再引起窗口抖动或缩放，Esc 取消、↩ / 双击复制、⌘S 保存与 ⌘Z 撤销全程即时生效",
                "全局快捷键录制新增支持单键功能键（F1–F19，如 F2 / Fn+F2），并新增 macOS「屏幕录制」TCC 权限实时状态检测与一键直达系统设置引导",
                "全面加固多协议 AI 流式清洗与 Markdown 排版引擎：实时分离缺失开标签的推理思考段、屏蔽流式期残留动作指令与特殊控制符，并修复中文标点加粗与表格内联排版异常"
            ]
        ),
        AppReleaseNote(
            version: "v1.4.0",
            date: "2026-11-29",
            title: "原生截图悬浮标注编辑器、纯净媒体文件存储与扩展全局快捷键",
            tag: "功能更新",
            highlights: [
                "全新内置悬浮截图编辑器：框选后不再直接落盘或生成文档，支持画笔、矩形框、圆圈、箭头、荧光笔、真马赛克打码与文字标注，并支持撤销/重做与 6 色/3 粗细调节",
                "截图完成后可自由选择「复制到剪贴板 (↩)」「保存到文件 (⌘S)」或「另存为…」，默认不再向文档库写入多余文档",
                "屏幕录制仅保存为本地视频文件（支持自定义截图/录屏默认保存目录与 Finder 一键定位），剪贴板图片可直接进入标注编辑器",
                "为截图（⌥ ⇧ S）、录屏（⌥ ⇧ R）与剪贴板快收（⌥ ⇧ V）接入跨应用全局快捷键，在「扩展库」与「设置 → 快捷键与提醒」均可自由录制或清除"
            ]
        ),
        AppReleaseNote(
            version: "v1.3.0",
            date: "2026-11-29",
            title: "左侧「更多项」三字对称收纳、独立扩展库页面与自定义外显",
            tag: "体验升级",
            highlights: [
                "左侧主导航采用「仪表盘 / 想法库 / 文档库 / 更多项」三字对称排布，底部彻底减负、为项目列表释放更大纵向空间",
                "「扩展库」升级为左侧独立一级页面，与「已归档」「最近删除」默认优雅收纳在可折叠的「更多项」中",
                "在「设置 → 通用与仪表盘」新增「左侧菜单栏外显设置」（并支持侧边栏右键快捷切换），可按需将任意项常驻到外层菜单"
            ]
        ),
        AppReleaseNote(
            version: "v1.2.0",
            date: "2026-11-29",
            title: "扩展与插件系统底座、原生截图录屏、更新记录时间线",
            tag: "功能更新",
            highlights: [
                "新增「设置 → 扩展」管理中心与统一扩展架构，支持内置原生扩展与本地开源社区扩展（manifest.json）",
                "内置「屏幕截图采集」「屏幕录制采集」「剪贴板快收」，素材自动沉淀至本地 assets/ 并支持 Markdown 正文内联图片预览",
                "外部扩展支持跨语言子进程隔离、权限声明、事件钩子与原子撤销，所有扩展命令同步接入 ⌘K 快速跳转面板",
                "「设置 → 关于」新增版本更新记录时间线，便于随时回看每次演进内容"
            ]
        ),
        AppReleaseNote(
            version: "v1.1.0",
            date: "2026-11-29",
            title: "左侧项目分类折叠、全局 ⌘K 速跳、仪表盘空态占位与独立关于页",
            tag: "体验升级",
            highlights: [
                "重构左侧边栏视觉层级并加宽至 226pt，支持项目按分类折叠展示、轻量筛选、超量自动折叠与右键快捷归类",
                "新增全局 ⌘K 快速跳转面板，任意界面秒切项目、文档、灵感与功能页",
                "为仪表盘「最近想法」「最近文档」「进行中的项目」补齐虚线可交互空状态占位卡，双栏布局始终平衡",
                "全新设计独立的「设置 → 关于」页面，并接入系统菜单栏「关于 拾光 · Looma」与「设置… (⌘,)」"
            ]
        ),
        AppReleaseNote(
            version: "v1.0.0",
            date: "2026-11-29",
            title: "拾光 · Looma 首个原生 macOS 正式版",
            tag: "初始发布",
            highlights: [
                "100% 原生 SwiftUI + AppKit 打造，零第三方依赖，采用本地分片存储 v2 与损坏只读保护",
                "完整打通「灵感快记 → 项目 4 列看板与时间线 → 独立 .md 文档库 → 已归档与最近删除」工作流",
                "推出跨应用液态玻璃全局 AI 副驾浮窗，支持自由拖拽、待机灵动胶囊、@ 上下文挂载与实体级精准撤销",
                "内置引导式云备份（本地/iCloud、Cloudflare R2、S3、WebDAV）与 AES-256-GCM 端到端加密"
            ]
        )
    ]

    static var semanticVersion: String {
        let raw = (Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String)?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return normalizeSemVer(raw.isEmpty ? fallbackSemanticVersion : raw)
    }

    static var buildNumber: String {
        let raw = (Bundle.main.infoDictionary?["CFBundleVersion"] as? String)?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return raw.isEmpty ? fallbackBuildNumber : raw
    }

    /// Always formatted strictly as `vMAJOR.MINOR.PATCH`, e.g. `v1.0.0`.
    static var displayVersion: String {
        "v\(semanticVersion)"
    }

    static var macOSVersionDisplay: String {
        let v = ProcessInfo.processInfo.operatingSystemVersion
        if v.patchVersion > 0 {
            return "macOS \(v.majorVersion).\(v.minorVersion).\(v.patchVersion)"
        }
        return "macOS \(v.majorVersion).\(v.minorVersion)"
    }

    static var architectureLabel: String {
        #if arch(arm64)
        return "Apple Silicon"
        #elseif arch(x86_64)
        return "Intel"
        #else
        return "macOS"
        #endif
    }

    static var copyableSummary: String {
        "拾光 · Looma \(displayVersion) (Build \(buildNumber)) · \(macOSVersionDisplay) (\(architectureLabel))"
    }

    static func normalizeSemVer(_ input: String) -> String {
        let stripped = input.hasPrefix("v") || input.hasPrefix("V") ? String(input.dropFirst()) : input
        let parts = stripped.split(separator: ".").compactMap { Int($0) }
        switch parts.count {
        case 3:
            return "\(parts[0]).\(parts[1]).\(parts[2])"
        case 2:
            return "\(parts[0]).\(parts[1]).0"
        case 1:
            return "\(parts[0]).0.0"
        default:
            return fallbackSemanticVersion
        }
    }
}

// MARK: - Navigation

enum SidebarExtraItem: String, Codable, CaseIterable, Identifiable, Hashable {
    case extensions = "extensions"
    case archived = "archived"
    case trash = "trash"

    var id: String { rawValue }

    var title: String {
        switch self {
        case .extensions: return "扩展库"
        case .archived: return "已归档"
        case .trash: return "最近删除"
        }
    }

    var subtitle: String {
        switch self {
        case .extensions: return "管理内置截图/录屏采集模块与本地开源扩展"
        case .archived: return "查看已完成或暂缓推进的归档项目"
        case .trash: return "恢复或彻底清理近期删除的条目"
        }
    }

    var icon: String {
        switch self {
        case .extensions: return "puzzlepiece.extension.fill"
        case .archived: return "archivebox.fill"
        case .trash: return "trash.fill"
        }
    }

    var destination: SidebarDestination {
        switch self {
        case .extensions: return .extensions
        case .archived: return .archived
        case .trash: return .trash
        }
    }
}

enum SidebarDestination: Hashable, Identifiable {
    case dashboard
    case ideas
    case documents
    case extensions
    case archived
    case trash
    case settings
    case project(UUID)

    var id: String {
        switch self {
        case .dashboard: return "dashboard"
        case .ideas: return "ideas"
        case .documents: return "documents"
        case .extensions: return "extensions"
        case .archived: return "archived"
        case .trash: return "trash"
        case .settings: return "settings"
        case .project(let id): return "project-\(id.uuidString)"
        }
    }
}

// MARK: - Kanban Column & Task

enum TaskProgressStyle: String, Codable, CaseIterable {
    case chip, segmented, pauseResume, grouped

    var title: String {
        switch self {
        case .chip: return "行内标签"
        case .segmented: return "双段按钮"
        case .pauseResume: return "暂停与恢复"
        case .grouped: return "列内分组"
        }
    }
}

enum TaskColumnKind: String, Codable, CaseIterable, Identifiable {
    case todo
    case inProgress
    case done

    var id: String { rawValue }

    var defaultTitle: String {
        switch self {
        case .todo: return "待做"
        case .inProgress: return "进行中"
        case .done: return "已完成"
        }
    }

    var systemImage: String {
        switch self {
        case .todo: return "circle"
        case .inProgress: return "circle.lefthalf.filled"
        case .done: return "checkmark.circle.fill"
        }
    }
}

struct KanbanColumnConfig: Codable, Identifiable, Equatable {
    var id: String { kind.rawValue }
    var kind: TaskColumnKind
    var title: String
}

enum TimelineEntryKind: String, Codable {
    case note
    case statusChange
    case followUpChange
    case created
    case aiAction
}

struct TimelineEntry: Codable, Identifiable, Equatable {
    var id: UUID = UUID()
    var timestamp: Date = Date()
    var kind: TimelineEntryKind
    var content: String
    var detail: String? = nil
}

struct TaskCard: Codable, Identifiable, Equatable {
    var id: UUID = UUID()
    var projectId: UUID
    var title: String
    var column: TaskColumnKind = .todo
    var followUpDate: Date? = nil
    var isWaiting: Bool = false
    var waitingReason: String = ""
    var createdAt: Date = Date()
    var updatedAt: Date = Date()
    var timeline: [TimelineEntry] = []
    var linkedDocumentIds: [UUID] = []
    var isDeleted: Bool = false
    var deletedAt: Date? = nil
    /// Distinguishes tasks cascade-deleted alongside their parent project from tasks deleted individually beforehand.
    var deletedWithParentProject: Bool = false

    init(
        id: UUID = UUID(),
        projectId: UUID,
        title: String,
        column: TaskColumnKind = .todo,
        isWaiting: Bool = false,
        followUpDate: Date? = nil,
        waitingReason: String = "",
        createdAt: Date = Date(),
        updatedAt: Date = Date(),
        timeline: [TimelineEntry] = [],
        linkedDocumentIds: [UUID] = [],
        isDeleted: Bool = false,
        deletedAt: Date? = nil,
        deletedWithParentProject: Bool = false
    ) {
        self.id = id
        self.projectId = projectId
        self.title = title
        self.column = column
        self.isWaiting = column == .inProgress && isWaiting
        self.followUpDate = followUpDate
        self.waitingReason = waitingReason
        self.createdAt = createdAt
        self.updatedAt = updatedAt
        self.timeline = timeline
        self.linkedDocumentIds = linkedDocumentIds
        self.isDeleted = isDeleted
        self.deletedAt = deletedAt
        self.deletedWithParentProject = deletedWithParentProject
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = (try? c.decode(UUID.self, forKey: .id)) ?? UUID()
        projectId = try c.decode(UUID.self, forKey: .projectId)
        title = try c.decode(String.self, forKey: .title)
        let rawColumn = try? c.decode(String.self, forKey: .column)
        let legacyWaiting = rawColumn == "waiting"
        column = legacyWaiting ? .inProgress : (rawColumn.flatMap(TaskColumnKind.init(rawValue:)) ?? .todo)
        isWaiting = column == .inProgress && (legacyWaiting || ((try? c.decode(Bool.self, forKey: .isWaiting)) ?? false))
        followUpDate = try? c.decode(Date.self, forKey: .followUpDate)
        waitingReason = (try? c.decode(String.self, forKey: .waitingReason)) ?? ""
        createdAt = (try? c.decode(Date.self, forKey: .createdAt)) ?? Date()
        updatedAt = (try? c.decode(Date.self, forKey: .updatedAt)) ?? Date()
        timeline = (try? c.decode([TimelineEntry].self, forKey: .timeline)) ?? []
        linkedDocumentIds = (try? c.decode([UUID].self, forKey: .linkedDocumentIds)) ?? []
        isDeleted = (try? c.decode(Bool.self, forKey: .isDeleted)) ?? false
        deletedAt = try? c.decode(Date.self, forKey: .deletedAt)
        deletedWithParentProject = (try? c.decode(Bool.self, forKey: .deletedWithParentProject)) ?? false
    }

    var isDueOrOverdue: Bool {
        guard column != .done, let date = followUpDate else { return false }
        let endOfToday = Calendar.current.startOfDay(for: Date()).addingTimeInterval(86400 - 1)
        return date <= endOfToday
    }

    mutating func move(to destination: TaskColumnKind, settings: AppSettings, at date: Date) {
        let previous = column
        column = destination
        if destination != .inProgress { isWaiting = false }
        updatedAt = date
        if destination == .done { followUpDate = nil }
        if previous != destination {
            timeline.insert(TimelineEntry(
                timestamp: date,
                kind: .statusChange,
                content: "状态变更为「\(settings.columnTitle(for: destination))」",
                detail: "从「\(settings.columnTitle(for: previous))」移入"
            ), at: 0)
        }
    }

    var latestNote: String? {
        timeline.sorted(by: { $0.timestamp > $1.timestamp }).first?.content
    }
}

// MARK: - Project

enum ProjectColor: String, Codable, CaseIterable, Identifiable {
    case indigo
    case amber
    case emerald
    case coral
    case violet
    case teal

    var id: String { rawValue }

    var color: Color {
        switch self {
        case .indigo: return Color(hex: 0x3B5BDB)
        case .amber: return Color(hex: 0xD97706)
        case .emerald: return Color(hex: 0x15803D)
        case .coral: return Color(hex: 0xE11D48)
        case .violet: return Color(hex: 0x7C3AED)
        case .teal: return Color(hex: 0x0D9488)
        }
    }
}

struct Project: Codable, Identifiable, Equatable {
    var id: UUID = UUID()
    var name: String
    var summary: String = ""
    var resumeNote: String = "" // 「下次从这里继续」
    var category: String = ""   // 项目分类（空字符串表示未分类）
    var color: ProjectColor = .indigo
    var icon: String = "sparkles.rectangle.stack"
    var isPinned: Bool = false
    var pinnedAt: Date? = nil
    var isArchived: Bool = false
    var originIdeaId: UUID? = nil
    var linkedDocumentIds: [UUID] = []
    var createdAt: Date = Date()
    var updatedAt: Date = Date()
    var isDeleted: Bool = false
    var deletedAt: Date? = nil

    init(
        id: UUID = UUID(),
        name: String,
        summary: String = "",
        resumeNote: String = "",
        category: String = "",
        color: ProjectColor = .indigo,
        icon: String = "sparkles.rectangle.stack",
        isPinned: Bool = false,
        pinnedAt: Date? = nil,
        isArchived: Bool = false,
        originIdeaId: UUID? = nil,
        linkedDocumentIds: [UUID] = [],
        createdAt: Date = Date(),
        updatedAt: Date = Date(),
        isDeleted: Bool = false,
        deletedAt: Date? = nil
    ) {
        self.id = id
        self.name = name
        self.summary = summary
        self.resumeNote = resumeNote
        self.category = category
        self.color = color
        self.icon = icon
        self.isPinned = isPinned
        self.pinnedAt = pinnedAt
        self.isArchived = isArchived
        self.originIdeaId = originIdeaId
        self.linkedDocumentIds = linkedDocumentIds
        self.createdAt = createdAt
        self.updatedAt = updatedAt
        self.isDeleted = isDeleted
        self.deletedAt = deletedAt
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = (try? c.decode(UUID.self, forKey: .id)) ?? UUID()
        name = try c.decode(String.self, forKey: .name)
        summary = (try? c.decode(String.self, forKey: .summary)) ?? ""
        resumeNote = (try? c.decode(String.self, forKey: .resumeNote)) ?? ""
        category = (try? c.decode(String.self, forKey: .category)) ?? ""
        color = (try? c.decode(ProjectColor.self, forKey: .color)) ?? .indigo
        icon = (try? c.decode(String.self, forKey: .icon)) ?? "sparkles.rectangle.stack"
        isPinned = (try? c.decode(Bool.self, forKey: .isPinned)) ?? false
        pinnedAt = try? c.decode(Date.self, forKey: .pinnedAt)
        isArchived = (try? c.decode(Bool.self, forKey: .isArchived)) ?? false
        originIdeaId = try? c.decode(UUID.self, forKey: .originIdeaId)
        linkedDocumentIds = (try? c.decode([UUID].self, forKey: .linkedDocumentIds)) ?? []
        createdAt = (try? c.decode(Date.self, forKey: .createdAt)) ?? Date()
        updatedAt = (try? c.decode(Date.self, forKey: .updatedAt)) ?? Date()
        isDeleted = (try? c.decode(Bool.self, forKey: .isDeleted)) ?? false
        deletedAt = try? c.decode(Date.self, forKey: .deletedAt)
    }
}

// MARK: - Idea

struct Idea: Codable, Identifiable, Equatable {
    var id: UUID = UUID()
    var content: String
    var notes: String = ""
    var tags: [String] = []
    var links: [String] = []
    var linkedDocumentIds: [UUID] = []
    var convertedProjectId: UUID? = nil
    var createdAt: Date = Date()
    var updatedAt: Date = Date()
    var isDeleted: Bool = false
    var deletedAt: Date? = nil

    var isConverted: Bool { convertedProjectId != nil }
}

// MARK: - Markdown Document

struct MarkdownDocument: Codable, Identifiable, Equatable {
    var id: UUID = UUID()
    var title: String
    var content: String {
        didSet {
            if content != oldValue {
                cachedExcerpt = Self.computeExcerpt(from: content)
            }
        }
    }
    var createdAt: Date = Date()
    var updatedAt: Date = Date()
    var isDeleted: Bool = false
    var deletedAt: Date? = nil
    /// Non-nil when this document is the system-managed, rule-generated project document
    /// for the given project (one per project, auto-synced; see `ProjectDocGenerator`).
    var autoProjectId: UUID? = nil

    private var cachedExcerpt: String

    enum CodingKeys: String, CodingKey {
        case id, title, content, createdAt, updatedAt, isDeleted, deletedAt, autoProjectId
    }

    init(
        id: UUID = UUID(),
        title: String,
        content: String,
        createdAt: Date = Date(),
        updatedAt: Date = Date(),
        isDeleted: Bool = false,
        deletedAt: Date? = nil,
        autoProjectId: UUID? = nil
    ) {
        self.id = id
        self.title = title
        self.content = content
        self.createdAt = createdAt
        self.updatedAt = updatedAt
        self.isDeleted = isDeleted
        self.deletedAt = deletedAt
        self.autoProjectId = autoProjectId
        self.cachedExcerpt = Self.computeExcerpt(from: content)
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = (try? c.decode(UUID.self, forKey: .id)) ?? UUID()
        title = (try? c.decode(String.self, forKey: .title)) ?? ""
        content = (try? c.decode(String.self, forKey: .content)) ?? ""
        createdAt = (try? c.decode(Date.self, forKey: .createdAt)) ?? Date()
        updatedAt = (try? c.decode(Date.self, forKey: .updatedAt)) ?? Date()
        isDeleted = (try? c.decode(Bool.self, forKey: .isDeleted)) ?? false
        deletedAt = try? c.decode(Date.self, forKey: .deletedAt)
        autoProjectId = try? c.decodeIfPresent(UUID.self, forKey: .autoProjectId)
        cachedExcerpt = Self.computeExcerpt(from: content)
    }

    var excerpt: String { cachedExcerpt }

    /// Fast first-valid-line scanner that stops immediately on the first non-heading prose line
    /// instead of splitting the entire Markdown body into an array on every search keystroke.
    /// Automatically skips leading YAML frontmatter, code fences, dividers, and table separator lines.
    static func computeExcerpt(from content: String) -> String {
        var idx = content.startIndex
        let end = content.endIndex

        // 1. Skip optional leading YAML frontmatter (`---` ... `---` or `...`)
        if idx < end {
            let firstLineEnd = content[idx..<end].firstIndex(where: { $0 == "\n" || $0 == "\r" }) ?? end
            let firstTrim = content[idx..<firstLineEnd]
                .replacingOccurrences(of: "\u{FEFF}", with: "")
                .trimmingCharacters(in: .whitespaces)
            if firstTrim == "---", firstLineEnd < end {
                var scan = content.index(after: firstLineEnd)
                var scannedLines = 0
                var hasKV = false
                while scan < end && scannedLines < 48 {
                    let le = content[scan..<end].firstIndex(where: { $0 == "\n" || $0 == "\r" }) ?? end
                    let t = content[scan..<le].trimmingCharacters(in: .whitespaces)
                    if t == "---" || t == "..." {
                        if hasKV {
                            idx = le < end ? content.index(after: le) : end
                        }
                        break
                    }
                    if !t.isEmpty && !t.hasPrefix("#") && t.contains(":") {
                        hasKV = true
                    }
                    scannedLines += 1
                    scan = le < end ? content.index(after: le) : end
                }
            }
        }

        while idx < end {
            let lineEnd = content[idx..<end].firstIndex(where: { $0 == "\n" || $0 == "\r" }) ?? end
            let trimmed = content[idx..<lineEnd].trimmingCharacters(in: .whitespaces)
            let isDivider = trimmed.hasPrefix("---") || trimmed.hasPrefix("***") || trimmed.hasPrefix("___")
            let isFence = trimmed.hasPrefix("```") || trimmed.hasPrefix("~~~")
            let isTableSep = (trimmed.contains("|") || trimmed.contains("｜"))
                && trimmed.allSatisfy { "|｜:-—─ \t".contains($0) }
                && trimmed.contains(where: { $0 == "-" || $0 == "—" || $0 == "─" })
            if !trimmed.isEmpty && !trimmed.hasPrefix("#") && !isDivider && !isFence && !isTableSep {
                var first = trimmed
                for prefix in ["> ", "- [x] ", "- [X] ", "- [ ] ", "- ", "* "] {
                    if first.hasPrefix(prefix) {
                        first = String(first.dropFirst(prefix.count))
                        break
                    }
                }
                if first.hasPrefix("|") || first.hasPrefix("｜") {
                    let cells = first
                        .replacingOccurrences(of: "｜", with: "|")
                        .split(separator: "|")
                        .map { $0.trimmingCharacters(in: .whitespaces) }
                        .filter { !$0.isEmpty }
                    if !cells.isEmpty {
                        first = cells.joined(separator: " · ")
                    }
                }
                let cleaned = first
                    .replacingOccurrences(of: "**", with: "")
                    .replacingOccurrences(of: "~~", with: "")
                    .replacingOccurrences(of: "==", with: "")
                    .replacingOccurrences(of: "`", with: "")
                if !cleaned.trimmingCharacters(in: .whitespaces).isEmpty {
                    return cleaned
                }
            }
            if lineEnd < end {
                idx = content.index(after: lineEnd)
            } else {
                break
            }
        }
        return "空白文档"
    }

    var headings: [String] {
        content
            .components(separatedBy: .newlines)
            .filter { $0.trimmingCharacters(in: .whitespaces).hasPrefix("#") }
            .map { $0.trimmingCharacters(in: CharacterSet(charactersIn: "# ")) }
    }
}

// MARK: - Trash Wrapper

enum TrashItemKind: String, CaseIterable, Identifiable {
    case project = "项目"
    case task = "任务"
    case idea = "想法"
    case document = "文档"

    var id: String { rawValue }

    var icon: String {
        switch self {
        case .project: return "folder.fill"
        case .task: return "checkmark.square.fill"
        case .idea: return "lightbulb.fill"
        case .document: return "doc.text.fill"
        }
    }
}

struct TrashEntry: Identifiable {
    let id: UUID
    let kind: TrashItemKind
    let title: String
    let subtitle: String
    let deletedAt: Date
    let retentionDays: Int

    var daysRemaining: Int {
        let elapsed = Calendar.current.dateComponents([.day], from: deletedAt, to: Date()).day ?? 0
        return max(0, retentionDays - elapsed)
    }
}

// MARK: - Undo Transaction (Atomic Rollback)

struct AppSnapshot: Codable {
    var ideas: [Idea]
    var projects: [Project]
    var tasks: [TaskCard]
    var documents: [MarkdownDocument]
    var settings: AppSettings? = nil
}

enum TransactionRollbackStatus: Equatable {
    case reverted
    case partialConflict(revertedCount: Int, conflictedCount: Int)
    case blockedByConflict
    case notFound
}

struct UndoToastState: Identifiable, Equatable {
    let id: UUID = UUID()
    let message: String
    let detail: String?
    let accent: ToastAccent
    let canUndo: Bool
    let createdAt: Date = Date()

    enum ToastAccent: Equatable {
        case neutral
        case success
        case ai
        case warning
    }
}

// MARK: - Settings

enum LaunchSplashStyle: String, Codable, CaseIterable, Identifiable {
    case starlightReveal = "starlightReveal"
    case auroraSweep = "auroraSweep"
    case paperCurtain = "paperCurtain"
    case off = "off"

    var id: String { rawValue }

    var label: String {
        switch self {
        case .starlightReveal: return "星芒揭幕"
        case .auroraSweep: return "极光掠影"
        case .paperCurtain: return "纸境展开"
        case .off: return "关闭"
        }
    }

    var shortDesc: String {
        switch self {
        case .starlightReveal: return "默认 · 约 1.0s 星芒弹性浮现"
        case .auroraSweep: return "极速 · 约 0.8s 图标流光掠过"
        case .paperCurtain: return "温润 · 约 1.3s 暖光轻缓揭幕"
        case .off: return "零等待直接进入主界面"
        }
    }

    var icon: String {
        switch self {
        case .starlightReveal: return "sparkles"
        case .auroraSweep: return "wand.and.rays"
        case .paperCurtain: return "sun.horizon"
        case .off: return "bolt.slash"
        }
    }
}

enum DashboardModule: String, Codable, CaseIterable, Identifiable {
    case todayFollowUps
    case activeProjects
    case recentIdeas
    case recentDocuments
    case backupStatus

    var id: String { rawValue }

    var title: String {
        switch self {
        case .todayFollowUps: return "今天待跟进"
        case .activeProjects: return "进行中的项目"
        case .recentIdeas: return "最近想法"
        case .recentDocuments: return "最近文档"
        case .backupStatus: return "本地与备份状态"
        }
    }
}

enum AppAppearance: String, Codable, CaseIterable, Identifiable {
    case system
    case light
    case dark

    var id: String { rawValue }

    var label: String {
        switch self {
        case .system: return "跟随系统"
        case .light: return "浅色纸感"
        case .dark: return "深色墨韵"
        }
    }

    var colorScheme: ColorScheme? {
        switch self {
        case .system: return nil
        case .light: return .light
        case .dark: return .dark
        }
    }
}

enum BackupProviderPreset: String, Codable, CaseIterable, Identifiable {
    case localFolder = "同步文件夹 / iCloud"
    case cloudflareR2 = "Cloudflare R2"
    case webDAV = "WebDAV（坚果云 / NAS）"
    case s3Compatible = "S3 兼容（OSS / COS / MinIO）"

    var id: String { rawValue }

    var badge: String {
        switch self {
        case .localFolder: return "零门槛"
        case .cloudflareR2: return "10GB 免费"
        case .webDAV: return "最省心"
        case .s3Compatible: return "自托管"
        }
    }

    var shortDesc: String {
        switch self {
        case .localFolder: return "直接选一个 iCloud Drive、坚果云同步目录或移动硬盘文件夹，3 秒完成配置"
        case .cloudflareR2: return "兼容 S3 且免流量费，适合有 Cloudflare 账号的用户做长期多版本云灾备"
        case .webDAV: return "支持坚果云、群晖 NAS、Alist 等常见网盘，填网址与专用密码即可"
        case .s3Compatible: return "适配阿里云 OSS、腾讯云 COS、MinIO、Backblaze B2 等标准 S3 接口"
        }
    }

    var icon: String {
        switch self {
        case .localFolder: return "folder.badge.gearshape"
        case .cloudflareR2: return "cloud.fill"
        case .webDAV: return "externaldrive.connected.to.line.below.fill"
        case .s3Compatible: return "server.rack"
        }
    }
}

enum AIProtocolKind: String, Codable, CaseIterable, Identifiable {
    case openAICompatible = "OpenAI Chat 兼容 (/chat/completions)"
    case anthropicMessages = "Anthropic Messages (/messages)"
    case geminiNative = "Gemini 原生接口"

    var id: String { rawValue }

    var pathSuffix: String {
        switch self {
        case .openAICompatible: return "/chat/completions"
        case .anthropicMessages: return "/messages"
        case .geminiNative: return "/models/{model}:generateContent"
        }
    }
}

enum AIProviderPreset: String, Codable, CaseIterable, Identifiable {
    case deepseek = "DeepSeek"
    case openai = "OpenAI"
    case anthropic = "Claude (Anthropic)"
    case gemini = "Google Gemini"
    case qwen = "通义千问 (Qwen)"
    case zhipu = "智谱 GLM"
    case kimi = "Kimi (Moonshot)"
    case openRouter = "OpenRouter 聚合"
    case localOllama = "本地 Ollama"
    case customThirdParty = "自定义第三方接口"

    var id: String { rawValue }

    var defaultBaseURL: String {
        switch self {
        case .deepseek: return "https://api.deepseek.com/v1"
        case .openai: return "https://api.openai.com/v1"
        case .anthropic: return "https://api.anthropic.com/v1"
        case .gemini: return "https://generativelanguage.googleapis.com/v1beta/openai"
        case .qwen: return "https://dashscope.aliyuncs.com/compatible-mode/v1"
        case .zhipu: return "https://open.bigmodel.cn/api/paas/v4"
        case .kimi: return "https://api.moonshot.cn/v1"
        case .openRouter: return "https://openrouter.ai/api/v1"
        case .localOllama: return "http://localhost:11434/v1"
        case .customThirdParty: return "https://api.your-provider.com/v1"
        }
    }

    var defaultProtocol: AIProtocolKind {
        switch self {
        case .anthropic: return .anthropicMessages
        default: return .openAICompatible
        }
    }

    var recommendedModels: [String] {
        switch self {
        case .deepseek: return ["deepseek-chat", "deepseek-reasoner"]
        case .openai: return ["gpt-4.1", "gpt-4o", "o4-mini"]
        case .anthropic: return ["claude-sonnet-4-20250514", "claude-3-7-sonnet-latest"]
        case .gemini: return ["gemini-2.5-pro", "gemini-2.5-flash"]
        case .qwen: return ["qwen-max", "qwen-plus", "qwq-plus"]
        case .zhipu: return ["glm-4-plus", "glm-4-air"]
        case .kimi: return ["moonshot-v1-auto", "kimi-k2-0711-preview"]
        case .openRouter: return ["deepseek/deepseek-chat-v3-0324", "anthropic/claude-sonnet-4", "google/gemini-2.5-pro"]
        case .localOllama: return ["qwen2.5:14b", "deepseek-r1:14b", "llama3.3"]
        case .customThirdParty: return []
        }
    }

    var subtitle: String {
        switch self {
        case .deepseek: return "高性价比推理与对话，国内直连"
        case .openai: return "官方 GPT / o 系列标准接口"
        case .anthropic: return "擅长长文本拆解与文档润色"
        case .gemini: return "超大上下文窗口与快速响应"
        case .qwen: return "阿里云百炼 DashScope 兼容接口"
        case .zhipu: return "中文任务表现稳定，开箱即用"
        case .kimi: return "长文档阅读与多轮整理利器"
        case .openRouter: return "一把密钥按需调用全球主流模型"
        case .localOllama: return "100% 离线本地运行，零数据外传"
        case .customThirdParty: return "适配任意中转站、OneAPI / NewAPI 网关"
        }
    }

    var requiresAPIKey: Bool {
        self != .localOllama
    }
}

enum AIReadScope: String, Codable, CaseIterable, Identifiable {
    case fullLibraryIndex = "全库轻索引 + 按需工具读取（推荐）"
    case currentProjectOnly = "仅读取当前打开的项目与文档"
    case explicitMountOnly = "仅读取手动 @ 挂载的文档"

    var id: String { rawValue }
}

struct CustomHTTPHeader: Codable, Identifiable, Equatable {
    var id: UUID = UUID()
    var key: String
    var value: String
}

struct ShortcutBinding: Codable, Equatable {
    /// Carbon virtual keyCode (e.g. 0 = A, 45 = N, 40 = K)
    var keyCode: UInt32
    /// Carbon modifier flags (cmdKey=256, shiftKey=512, optionKey=2048, controlKey=4096)
    var carbonModifiers: UInt32
    var displayString: String

    // Default conflict-free global hotkeys:
    // Option (2048) + Shift (512) = 2560
    static let defaultGlobalAI = ShortcutBinding(keyCode: 0, carbonModifiers: 2560, displayString: "⌥ ⇧ A")
    static let defaultQuickCapture = ShortcutBinding(keyCode: 45, carbonModifiers: 2560, displayString: "⌥ ⇧ N")
    static let defaultScreenshot = ShortcutBinding(keyCode: 1, carbonModifiers: 2560, displayString: "⌥ ⇧ S")
    static let defaultScreenRecord = ShortcutBinding(keyCode: 15, carbonModifiers: 2560, displayString: "⌥ ⇧ R")
    static let defaultClipboard = ShortcutBinding(keyCode: 9, carbonModifiers: 2560, displayString: "⌥ ⇧ V")
    static let defaultSelectionAI = ShortcutBinding(keyCode: 14, carbonModifiers: 2560, displayString: "⌥ ⇧ E")
    /// Option (2048) + Command (256) = 2304, key B (11) -> ⌥ ⌘ B
    static let defaultBackupNow = ShortcutBinding(keyCode: 11, carbonModifiers: 2304, displayString: "⌥ ⌘ B")
}

enum DocumentOutlineDisplayMode: String, Codable, CaseIterable, Identifiable {
    case float = "float"
    case pinned = "pinned"
    case off = "off"

    var id: String { rawValue }

    var label: String {
        switch self {
        case .float: return "悬浮刻度"
        case .pinned: return "右侧固定"
        case .off: return "隐藏大纲"
        }
    }
}

enum DocumentReadingWidthPreset: String, Codable, CaseIterable, Identifiable {
    case compact = "compact"
    case standard = "standard"
    case wide = "wide"

    var id: String { rawValue }

    var label: String {
        switch self {
        case .compact: return "紧凑 640px"
        case .standard: return "标准 700px"
        case .wide: return "舒展 780px"
        }
    }

    var maxPixelWidth: Int {
        switch self {
        case .compact: return 640
        case .standard: return 700
        case .wide: return 780
        }
    }
}

struct BackupSnapshotRecord: Codable, Identifiable, Equatable {
    var id: UUID = UUID()
    var timestamp: Date = Date()
    var providerName: String
    var summary: String
    var filePath: String? = nil
    var byteCount: Int = 0
    var isEncrypted: Bool = false

    init(
        id: UUID = UUID(),
        timestamp: Date = Date(),
        providerName: String,
        summary: String,
        filePath: String? = nil,
        byteCount: Int = 0,
        isEncrypted: Bool = false
    ) {
        self.id = id
        self.timestamp = timestamp
        self.providerName = providerName
        self.summary = summary
        self.filePath = filePath
        self.byteCount = byteCount
        self.isEncrypted = isEncrypted
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = (try? c.decode(UUID.self, forKey: .id)) ?? UUID()
        timestamp = (try? c.decode(Date.self, forKey: .timestamp)) ?? Date()
        providerName = (try? c.decode(String.self, forKey: .providerName)) ?? ""
        summary = (try? c.decode(String.self, forKey: .summary)) ?? ""
        filePath = try? c.decode(String.self, forKey: .filePath)
        byteCount = (try? c.decode(Int.self, forKey: .byteCount)) ?? 0
        isEncrypted = (try? c.decode(Bool.self, forKey: .isEncrypted)) ?? false
    }
}

enum AIImageDefaultStrategy: String, Codable, CaseIterable, Identifiable {
    case preferVision
    case autoByModel
    case alwaysOfflineOCR

    var id: String { rawValue }

    var label: String {
        switch self {
        case .preferVision: return "优先多模态原图"
        case .autoByModel: return "按模型自动判断"
        case .alwaysOfflineOCR: return "始终离线 OCR"
        }
    }

    var shortDesc: String {
        switch self {
        case .preferVision: return "默认发原图，报错自动降级 OCR"
        case .autoByModel: return "识图模型发图，纯文本走 OCR"
        case .alwaysOfflineOCR: return "零图片额度，纯本地提字"
        }
    }
}

enum SelectionBubbleCoexistenceMode: String, Codable, CaseIterable, Identifiable {
    case avoid = "avoid"
    case yield = "yield"
    case direct = "direct"

    var id: String { rawValue }

    var label: String {
        switch self {
        case .avoid: return "智能避让（推荐）"
        case .yield: return "礼让翻译软件"
        case .direct: return "始终贴近光标"
        }
    }

    var detail: String {
        switch self {
        case .avoid: return "检测到 Bob / 沉浸式翻译 / PopClip 等悬浮图标时，自动错开约 36pt 互不重叠"
        case .yield: return "检测到光标旁已有翻译或划词浮标时，本轮静默不弹出，优先保留翻译工具"
        case .direct: return "不做碰撞避让，始终贴近光标右下方弹出（贴边仍自动翻转）"
        }
    }
}

enum PinMultiCardMode: String, Codable, CaseIterable, Identifiable {
    case photoRoll
    case independent

    var id: String { rawValue }

    var label: String {
        switch self {
        case .photoRoll: return "相片卷自动合卷（推荐）"
        case .independent: return "多张独立悬浮"
        }
    }

    var shortLabel: String {
        switch self {
        case .photoRoll: return "相片卷合卷"
        case .independent: return "多张独立悬浮"
        }
    }

    var detail: String {
        switch self {
        case .photoRoll: return "第 1 张独立显示，第 2 张起自动并入同一相片卷，支持 ← → 翻页与随时拆出对照"
        case .independent: return "每张钉图独立悬浮在各自位置，需要收拢时可一键合入相片卷"
        }
    }
}

enum PinDoubleClickAction: String, Codable, CaseIterable, Identifiable {
    case foldMiniPill
    case closePin
    case none

    var id: String { rawValue }

    var label: String {
        switch self {
        case .foldMiniPill: return "折叠为迷你贴图（防误关）"
        case .closePin: return "关闭当前这一张钉图"
        case .none: return "不做操作"
        }
    }
}

enum PinScrollZoomMode: String, Codable, CaseIterable, Identifiable {
    case trackpadSafe
    case directScroll

    var id: String { rawValue }

    var label: String {
        switch self {
        case .trackpadSafe: return "双指捏合 / ⌘+滚动（触摸板防误触）"
        case .directScroll: return "滚轮直接缩放（外接鼠标推荐）"
        }
    }
}

enum ThinkingEffort: String, Codable, CaseIterable, Identifiable {
    case off
    case low
    case medium
    case high

    var id: String { rawValue }

    var label: String {
        switch self {
        case .off: return "关闭"
        case .low: return "轻度"
        case .medium: return "均衡"
        case .high: return "深度"
        }
    }

    var shortDesc: String {
        switch self {
        case .off: return "极速直出"
        case .low: return "快速校核"
        case .medium: return "默认推荐"
        case .high: return "充分推理"
        }
    }

    var level: Int {
        switch self {
        case .off: return 0
        case .low: return 1
        case .medium: return 2
        case .high: return 3
        }
    }

    var anthropicBudgetTokens: Int {
        switch self {
        case .off: return 0
        case .low: return 1024
        case .medium: return 4096
        case .high: return 12000
        }
    }

    var geminiThinkingBudget: Int {
        switch self {
        case .off: return 0
        case .low: return 2048
        case .medium: return 8192
        case .high: return 24576
        }
    }
}

enum AISessionCategory: String, Codable, CaseIterable, Identifiable {
    case project
    case idea
    case general

    var id: String { rawValue }

    var label: String {
        switch self {
        case .project: return "项目"
        case .idea: return "灵感"
        case .general: return "日常"
        }
    }

    var color: Color {
        switch self {
        case .project: return Color(hex: 0x3B5BDB)
        case .idea: return Color(hex: 0xF59E0B)
        case .general: return Color(hex: 0x10B981)
        }
    }
}

struct SavedAISession: Codable, Identifiable, Equatable {
    var id: UUID = UUID()
    var title: String
    var category: AISessionCategory = .general
    var updatedAt: Date = Date()
    var messages: [AIMessage] = []
    /// Persistent structured long-term memory generated by `/compact` or 90% auto-compaction.
    var compactedMemorySummary: String = ""

    init(
        id: UUID = UUID(),
        title: String,
        category: AISessionCategory = .general,
        updatedAt: Date = Date(),
        messages: [AIMessage] = [],
        compactedMemorySummary: String = ""
    ) {
        self.id = id
        self.title = title
        self.category = category
        self.updatedAt = updatedAt
        self.messages = messages
        self.compactedMemorySummary = compactedMemorySummary
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = (try? c.decode(UUID.self, forKey: .id)) ?? UUID()
        title = (try? c.decode(String.self, forKey: .title)) ?? "未命名会话"
        category = (try? c.decode(AISessionCategory.self, forKey: .category)) ?? .general
        updatedAt = (try? c.decode(Date.self, forKey: .updatedAt)) ?? Date()
        messages = (try? c.decode([AIMessage].self, forKey: .messages)) ?? []
        compactedMemorySummary = (try? c.decode(String.self, forKey: .compactedMemorySummary)) ?? ""
    }
}

struct TempAIDraft: Codable, Identifiable, Equatable {
    var id: UUID = UUID()
    var title: String
    var createdAt: Date = Date()
    var messages: [AIMessage] = []
    var compactedMemorySummary: String = ""

    init(
        id: UUID = UUID(),
        title: String,
        createdAt: Date = Date(),
        messages: [AIMessage] = [],
        compactedMemorySummary: String = ""
    ) {
        self.id = id
        self.title = title
        self.createdAt = createdAt
        self.messages = messages
        self.compactedMemorySummary = compactedMemorySummary
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = (try? c.decode(UUID.self, forKey: .id)) ?? UUID()
        title = (try? c.decode(String.self, forKey: .title)) ?? "临时草稿"
        createdAt = (try? c.decode(Date.self, forKey: .createdAt)) ?? Date()
        messages = (try? c.decode([AIMessage].self, forKey: .messages)) ?? []
        compactedMemorySummary = (try? c.decode(String.self, forKey: .compactedMemorySummary)) ?? ""
    }
}

// MARK: - AI Agent Context Budget & Usage Models (v1.9.1)

struct ContextUsageBreakdown: Equatable {
    var systemTokens: Int = 1400
    var summaryTokens: Int = 0
    var historyTokens: Int = 0
    var mountedTokens: Int = 0
    var budgetTokens: Int = 128_000
    var thresholdPercent: Int = 90

    var totalTokens: Int {
        systemTokens + summaryTokens + historyTokens + mountedTokens
    }

    var usageRatio: Double {
        guard budgetTokens > 0 else { return 0 }
        return min(1.0, Double(totalTokens) / Double(budgetTokens))
    }

    var usagePercent: Int {
        guard budgetTokens > 0 else { return 0 }
        return min(100, Int(round(Double(totalTokens) * 100.0 / Double(budgetTokens))))
    }

    var isNearLimit: Bool { usagePercent >= 70 && usagePercent < thresholdPercent }
    var shouldAutoCompact: Bool { usagePercent >= thresholdPercent }
}

enum ContextBudgetParser {
    static let minTokens = 8_000
    static let maxTokens = 2_000_000
    static let quickPresets: [(label: String, tokens: Int)] = [
        ("32K", 32_000),
        ("64K", 64_000),
        ("128K", 128_000),
        ("200K", 200_000),
        ("1M", 1_000_000)
    ]

    /// Parses user input such as `"32K"`, `"256k"`, `"1M"`, `"1.5M"`, or `"262144"`,
    /// clamping cleanly to `8_000...2_000_000`.
    static func parse(_ raw: String) -> Int? {
        let cleaned = raw
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
            .replacingOccurrences(of: ",", with: "")
            .replacingOccurrences(of: "_", with: "")
            .replacingOccurrences(of: " ", with: "")
        guard !cleaned.isEmpty else { return nil }

        let multiplier: Double
        let numberPart: String
        if cleaned.hasSuffix("m") {
            multiplier = 1_000_000
            numberPart = String(cleaned.dropLast())
        } else if cleaned.hasSuffix("k") {
            multiplier = 1_000
            numberPart = String(cleaned.dropLast())
        } else {
            multiplier = 1
            numberPart = cleaned
        }

        guard let value = Double(numberPart), value.isFinite, value > 0 else { return nil }
        let scaled = value * multiplier
        guard scaled.isFinite else { return nil }
        return max(minTokens, min(maxTokens, Int(scaled.rounded())))
    }

    static func formatCompact(_ tokens: Int) -> String {
        if tokens >= 1_000_000 {
            let m = Double(tokens) / 1_000_000.0
            let s = String(format: "%.2f", m).replacingOccurrences(of: #"\.?0+$"#, with: "", options: .regularExpression)
            return "\(s)M"
        }
        if tokens >= 1_000 {
            let k = Double(tokens) / 1_000.0
            let s = String(format: "%.1f", k).replacingOccurrences(of: #"\.0$"#, with: "", options: .regularExpression)
            return "\(s)K"
        }
        return "\(max(0, tokens))"
    }

    /// CJK-aware lightweight token estimator (~1.15 tok per CJK ideograph, ~0.28 tok per ASCII char).
    static func estimateTokens(for text: String) -> Int {
        guard !text.isEmpty else { return 0 }
        var cjkCount = 0
        var otherCount = 0
        for scalar in text.unicodeScalars {
            let v = scalar.value
            if (0x4E00...0x9FFF).contains(v) || (0x3400...0x4DBF).contains(v) || (0x3000...0x303F).contains(v) || (0xFF00...0xFFEF).contains(v) {
                cjkCount += 1
            } else {
                otherCount += 1
            }
        }
        let est = Double(cjkCount) * 1.15 + Double(otherCount) * 0.28
        return max(1, Int(est.rounded(.up)))
    }
}

// MARK: - Native MCP (Model Context Protocol) Server Configuration

enum MCPTransportKind: String, Codable, CaseIterable, Identifiable {
    case stdio = "stdio"
    case http = "http"

    var id: String { rawValue }

    var label: String {
        switch self {
        case .stdio: return "本地命令 (stdio)"
        case .http: return "远程 HTTP (Streamable)"
        }
    }

    var shortBadge: String {
        switch self {
        case .stdio: return "stdio"
        case .http: return "HTTP"
        }
    }
}

struct MCPToolDescriptor: Codable, Identifiable, Equatable {
    var id: String { name }
    var name: String
    var description: String = ""
    var inputSchemaSummary: String = ""

    init(name: String, description: String = "", inputSchemaSummary: String = "") {
        self.name = name
        self.description = description
        self.inputSchemaSummary = inputSchemaSummary
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        name = try c.decode(String.self, forKey: .name)
        description = (try? c.decode(String.self, forKey: .description)) ?? ""
        inputSchemaSummary = (try? c.decode(String.self, forKey: .inputSchemaSummary)) ?? ""
    }
}

struct MCPServerConfig: Codable, Identifiable, Equatable {
    var id: UUID = UUID()
    var name: String
    var transport: MCPTransportKind = .stdio
    /// stdio executable command (e.g. "npx", "uvx", "python3", "/usr/local/bin/my-mcp")
    var command: String = ""
    var args: [String] = []
    var env: [String: String] = [:]
    /// Streamable HTTP / SSE MCP server URL (e.g. "https://mcp.example.com/mcp")
    var endpointURL: String = ""
    var headers: [CustomHTTPHeader] = []
    var isEnabled: Bool = true
    var cachedTools: [MCPToolDescriptor] = []
    var lastSyncedAt: Date? = nil
    var lastError: String? = nil

    init(
        id: UUID = UUID(),
        name: String,
        transport: MCPTransportKind = .stdio,
        command: String = "",
        args: [String] = [],
        env: [String: String] = [:],
        endpointURL: String = "",
        headers: [CustomHTTPHeader] = [],
        isEnabled: Bool = true,
        cachedTools: [MCPToolDescriptor] = [],
        lastSyncedAt: Date? = nil,
        lastError: String? = nil
    ) {
        self.id = id
        self.name = name
        self.transport = transport
        self.command = command
        self.args = args
        self.env = env
        self.endpointURL = endpointURL
        self.headers = headers
        self.isEnabled = isEnabled
        self.cachedTools = cachedTools
        self.lastSyncedAt = lastSyncedAt
        self.lastError = lastError
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = (try? c.decode(UUID.self, forKey: .id)) ?? UUID()
        name = (try? c.decode(String.self, forKey: .name)) ?? "MCP 服务"
        transport = (try? c.decode(MCPTransportKind.self, forKey: .transport)) ?? .stdio
        command = (try? c.decode(String.self, forKey: .command)) ?? ""
        args = (try? c.decode([String].self, forKey: .args)) ?? []
        env = (try? c.decode([String: String].self, forKey: .env)) ?? [:]
        endpointURL = (try? c.decode(String.self, forKey: .endpointURL)) ?? ""
        headers = (try? c.decode([CustomHTTPHeader].self, forKey: .headers)) ?? []
        isEnabled = (try? c.decode(Bool.self, forKey: .isEnabled)) ?? true
        cachedTools = (try? c.decode([MCPToolDescriptor].self, forKey: .cachedTools)) ?? []
        lastSyncedAt = try? c.decode(Date.self, forKey: .lastSyncedAt)
        lastError = try? c.decode(String.self, forKey: .lastError)
    }

    var connectionSummary: String {
        switch transport {
        case .stdio:
            let argStr = args.isEmpty ? "" : " " + args.joined(separator: " ")
            return "\(command)\(argStr)".trimmingCharacters(in: .whitespaces)
        case .http:
            return endpointURL
        }
    }
}

// MARK: - Floating AI Dock Visual & Motion Customization

enum DockGlassMaterial: String, Codable, CaseIterable, Identifiable {
    case liquidGlass
    case ultraFrosted
    case crystalDark
    case solidMinimal

    var id: String { rawValue }

    var label: String {
        switch self {
        case .liquidGlass: return "液态毛玻璃"
        case .ultraFrosted: return "高透冰霜"
        case .crystalDark: return "独立暗夜玻璃"
        case .solidMinimal: return "纯净微磨砂"
        }
    }

    var shortDesc: String {
        switch self {
        case .liquidGlass: return "macOS 原生强模糊 + 镜面折射（推荐）"
        case .ultraFrosted: return "极致通透，背景壁纸色彩清晰流转"
        case .crystalDark: return "无论浅/深主题，浮窗始终呈现暗夜液态玻璃"
        case .solidMinimal: return "更高底色不透明度，极端复杂背景下清晰度拉满"
        }
    }

    var defaultTintOpacity: Double {
        switch self {
        case .liquidGlass: return 0.34
        case .ultraFrosted: return 0.16
        case .crystalDark: return 0.42
        case .solidMinimal: return 0.78
        }
    }
}

enum DockAuroraTheme: String, Codable, CaseIterable, Identifiable {
    case applePrism
    case oceanCyan
    case sunsetAmber
    case emeraldMint
    case monochromeSilver

    var id: String { rawValue }

    var label: String {
        switch self {
        case .applePrism: return "星云虹彩"
        case .oceanCyan: return "冰川极光"
        case .sunsetAmber: return "落日琥珀"
        case .emeraldMint: return "翡翠森息"
        case .monochromeSilver: return "极简钛银"
        }
    }

    var colors: [Color] {
        switch self {
        case .applePrism:
            return [Color(hex: 0x7C3AED), Color(hex: 0x3B5BDB), Color(hex: 0x38BDF8), Color(hex: 0xF59E0B), Color(hex: 0xEC4899), Color(hex: 0x7C3AED)]
        case .oceanCyan:
            return [Color(hex: 0x06B6D4), Color(hex: 0x3B82F6), Color(hex: 0x6366F1), Color(hex: 0x2DD4BF), Color(hex: 0x38BDF8), Color(hex: 0x06B6D4)]
        case .sunsetAmber:
            return [Color(hex: 0xF59E0B), Color(hex: 0xF97316), Color(hex: 0xEC4899), Color(hex: 0xA855F7), Color(hex: 0xFBBF24), Color(hex: 0xF59E0B)]
        case .emeraldMint:
            return [Color(hex: 0x10B981), Color(hex: 0x14B8A6), Color(hex: 0x38BDF8), Color(hex: 0x34D399), Color(hex: 0x059669), Color(hex: 0x10B981)]
        case .monochromeSilver:
            return [Color(hex: 0xE2E8F0), Color(hex: 0x94A3B8), Color(hex: 0xF8FAFC), Color(hex: 0x64748B), Color(hex: 0xCBD5E1), Color(hex: 0xE2E8F0)]
        }
    }

    var primaryAccent: Color {
        colors.first ?? Color(hex: 0x7C3AED)
    }

    var primaryAccentHex: String {
        switch self {
        case .applePrism: return "#7C3AED"
        case .oceanCyan: return "#06B6D4"
        case .sunsetAmber: return "#F59E0B"
        case .emeraldMint: return "#10B981"
        case .monochromeSilver: return "#94A3B8"
        }
    }
}

enum DockGlowBehavior: String, Codable, CaseIterable, Identifiable {
    case alwaysOn
    case focusAndStream
    case streamOnly
    case off

    var id: String { rawValue }

    var label: String {
        switch self {
        case .alwaysOn: return "常驻流光"
        case .focusAndStream: return "聚焦/生成时"
        case .streamOnly: return "仅生成时"
        case .off: return "关闭"
        }
    }
}

enum DockAnimationStyle: String, Codable, CaseIterable, Identifiable {
    case fluidBounce
    case silkySmooth
    case snappyPro
    case reduced

    var id: String { rawValue }

    var label: String {
        switch self {
        case .fluidBounce: return "灵动弹性"
        case .silkySmooth: return "柔和丝滑"
        case .snappyPro: return "极速利落"
        case .reduced: return "减弱动态"
        }
    }

    var shortDesc: String {
        switch self {
        case .fluidBounce: return "对齐网页 V2.2 弹性变形"
        case .silkySmooth: return "优雅无过冲阻尼过渡"
        case .snappyPro: return "短时长高响应效率感"
        case .reduced: return "轻量淡入淡出最省电"
        }
    }

    var morphSpring: Animation {
        switch self {
        case .fluidBounce: return .spring(response: 0.36, dampingFraction: 0.78, blendDuration: 0.1)
        case .silkySmooth: return .spring(response: 0.42, dampingFraction: 0.90, blendDuration: 0.1)
        case .snappyPro: return .spring(response: 0.22, dampingFraction: 0.90, blendDuration: 0.05)
        case .reduced: return .easeOut(duration: 0.14)
        }
    }

    var microSpring: Animation {
        switch self {
        case .fluidBounce: return .spring(response: 0.26, dampingFraction: 0.72)
        case .silkySmooth: return .spring(response: 0.30, dampingFraction: 0.86)
        case .snappyPro: return .spring(response: 0.18, dampingFraction: 0.88)
        case .reduced: return .easeOut(duration: 0.10)
        }
    }
}

enum DockSizePreset: String, Codable, CaseIterable, Identifiable {
    case compact
    case standard
    case wide

    var id: String { rawValue }

    var label: String {
        switch self {
        case .compact: return "紧凑"
        case .standard: return "标准"
        case .wide: return "宽屏"
        }
    }

    var restingWidth: CGFloat {
        switch self {
        case .compact: return 524
        case .standard: return 572
        case .wide: return 636
        }
    }

    var expandedWidth: CGFloat {
        switch self {
        case .compact: return 588
        case .standard: return 640
        case .wide: return 704
        }
    }
}

enum DockIdleShrinkMode: String, Codable, CaseIterable, Identifiable {
    case hover
    case click
    case off

    var id: String { rawValue }

    var label: String {
        switch self {
        case .hover: return "鼠标触碰展开"
        case .click: return "点击后展开"
        case .off: return "保持展开"
        }
    }

    var shortDesc: String {
        switch self {
        case .hover: return "待机自动收缩为迷你胶囊，鼠标轻触即丝滑展开"
        case .click: return "待机自动收缩为迷你胶囊，点击展开避免误触"
        case .off: return "待机不收缩，始终保持完整输入框形态"
        }
    }
}

struct AppSettings: Codable, Equatable {
    // 通用与仪表盘（默认不包含云备份卡片，确保左右两栏严格对称；备份状态在侧边栏底部常驻显示）
    var appearance: AppAppearance = .light
    var visibleModules: [DashboardModule] = [.todayFollowUps, .activeProjects, .recentIdeas, .recentDocuments]
    var dashboardProjectLimit: Int = 3
    var trashRetentionDays: Int = 30

    // 快捷键与提醒（支持全局自定义录制，默认避开常见软件快捷键冲突）
    var aiGlobalShortcut: ShortcutBinding = .defaultGlobalAI
    var quickCaptureGlobalShortcut: ShortcutBinding = .defaultQuickCapture
    var hasConfiguredExtensionShortcuts: Bool = true
    var screenshotGlobalShortcut: ShortcutBinding? = .defaultScreenshot
    var screenRecordGlobalShortcut: ShortcutBinding? = .defaultScreenRecord
    var clipboardGlobalShortcut: ShortcutBinding? = .defaultClipboard
    var hasConfiguredSelectionShortcut: Bool = true
    var selectionAIGlobalShortcut: ShortcutBinding? = .defaultSelectionAI
    var hasConfiguredBackupShortcut: Bool = true
    var backupGlobalShortcut: ShortcutBinding? = .defaultBackupNow
    /// Auto-pop floating ✨ selection icon right next to cursor when user selects text in other apps.
    var selectionBubbleEnabled: Bool = true
    /// How Looma's floating selection icon coexists with third-party translation bubbles (Bob / PopClip / Immersive Translate).
    var selectionBubbleCoexistenceMode: SelectionBubbleCoexistenceMode = .avoid
    /// Pin-to-screen behavior preferences (tailored for MacBook Trackpad + high-frequency multi-pin workflows).
    var pinMultiCardMode: PinMultiCardMode = .photoRoll
    var pinDoubleClickAction: PinDoubleClickAction = .foldMiniPill
    var pinScrollZoomMode: PinScrollZoomMode = .trackpadSafe
    /// Optional user-assigned global shortcuts for third-party/external extensions (default empty — never pre-assigned).
    /// Key format: `"<extensionId>::<commandId>"`.
    var externalExtensionShortcuts: [String: ShortcutBinding] = [:]
    var mediaSaveDirectoryPath: String = ""
    var enableSystemNotifications: Bool = true
    var morningHour: Int = 9
    var afternoonHour: Int = 14

    // 项目与看板
    var kanbanColumns: [KanbanColumnConfig] = TaskColumnKind.allCases.map {
        KanbanColumnConfig(kind: $0, title: $0.defaultTitle)
    }
    var taskProgressStyle: TaskProgressStyle = .chip
    var waitingQuickDays: [Int] = [3, 7]
    var projectCategories: [String] = ["工作", "独立开发", "生活"]
    var collapsedProjectCategories: [String] = []
    var sidebarGroupProjectsByCategory: Bool = true
    /// Items pinned directly into the primary sidebar list instead of tucked inside 「更多项」.
    var sidebarPinnedExtras: [SidebarExtraItem] = []
    var isSidebarMoreExpanded: Bool = false
    var disabledExtensionIds: [String] = []
    /// Configured native MCP (Model Context Protocol) servers exposed to Looma AI.
    var mcpServers: [MCPServerConfig] = []

    // 云备份（引导式配置）
    var backupEnabled: Bool = false
    var backupProvider: BackupProviderPreset = .localFolder
    var localBackupFolderPath: String = ""
    var r2AccountId: String = ""
    var backupEndpoint: String = ""
    var backupBucket: String = "looma-backups"
    var s3Region: String = "auto"
    var s3UsePathStyle: Bool = true
    var backupPathPrefix: String = "snapshots/"
    var webdavUsername: String = ""
    var backupFrequencyHours: Int = 24
    var backupOnQuitEnabled: Bool = true
    var backupRetentionCount: Int = 30
    var includeAttachments: Bool = true
    var backupDeviceKeyID: String? = nil
    var backupEncryptionEnabled: Bool = false
    var lastBackupDate: Date? = nil
    var hasPendingChanges: Bool = true
    var backupHistory: [BackupSnapshotRecord] = []

    // 文档库阅读体验偏好（v1.9.0 沉浸杂志画卷）
    var documentOutlineMode: DocumentOutlineDisplayMode = .float
    var documentReadingWidth: DocumentReadingWidthPreset = .standard
    var documentUseSerifFont: Bool = false
    var isDocumentListCollapsed: Bool = false

    // 云端 AI（预设 + 第三方接口高级配置 + 思考强度 + 会话持久化）
    var aiEnabled: Bool = true
    var fullAIModeEnabled: Bool = true
    /// 手动开启后，AI 获得完整程序控制权限（可操作全部想法/项目/任务/文档/归档/回收站及应用设置配置）
    var aiFullAccessEnabled: Bool = false
    var skipHighRiskConfirmation: Bool = false
    var aiProvider: AIProviderPreset = .deepseek
    var aiProtocol: AIProtocolKind = .openAICompatible
    var aiCustomBaseURL: String = "https://api.deepseek.com/v1"
    var aiModelName: String = "deepseek-chat"
    var aiImageDefaultStrategy: AIImageDefaultStrategy = .preferVision
    var aiThinkingEffort: ThinkingEffort = .medium
    var aiTemperature: Double = 0.4
    var aiMaxTokens: Int = 8192
    var aiTimeoutSeconds: Int = 90
    var aiStreamEnabled: Bool = true
    /// 默认自动开启联网搜索：优先透传模型接口原生联网参数，不支持原生联网的接口自动启用内置免密检索兜底。
    var aiWebSearchEnabled: Bool = true
    var aiCustomHeaders: [CustomHTTPHeader] = []
    var aiSystemPromptExtra: String = ""
    var aiReadScope: AIReadScope = .fullLibraryIndex
    var hasCustomContextBudget: Bool = false
    var contextBudgetTokens: Int = 128_000
    var autoContextCompression: Bool = true
    var autoCompactThresholdPercent: Int = 90
    var cachedFetchedModels: [String] = []
    var savedAISessions: [SavedAISession] = []
    var tempAIDrafts: [TempAIDraft] = []

    // 全局 AI 浮窗外观、毛玻璃与动效自定义
    var dockGlassMaterial: DockGlassMaterial = .liquidGlass
    var dockGlassTintOpacity: Double = 0.34
    var dockSpecularBevel: Bool = true
    var dockAuroraTheme: DockAuroraTheme = .applePrism
    var dockGlowBehavior: DockGlowBehavior = .alwaysOn
    var dockAmbientHalo: Bool = true
    var dockHaloIntensity: Double = 0.78
    var dockCursorGlint: Bool = true
    var dockStreamBeamEnabled: Bool = true
    var dockAnimationStyle: DockAnimationStyle = .fluidBounce
    var dockSizePreset: DockSizePreset = .standard
    var dockCornerRadius: Double = 28
    var dockBottomMargin: Double = 24
    var dockAutoCollapseOnBlur: Bool = true
    /// 启动进入主界面前的开屏动画风格（默认「星芒揭幕」，可在「设置 → 通用与仪表盘」切换或关闭）。
    var launchSplashStyle: LaunchSplashStyle = .starlightReveal
    /// 自动为每个项目维护一份规则生成（不使用 AI）的项目文档，随项目/任务增删改实时同步。
    var autoProjectDocsEnabled: Bool = true
    /// 启动时自动通过 GitHub Releases 静默检查新版本。
    var autoCheckUpdatesOnLaunch: Bool = true
    /// 用户主动选择跳过的语义化版本号（如 `2.1.0`），更高版本仍会提醒。
    var skippedUpdateVersion: String = ""
    /// 最近一次完成版本检查的时间。
    var lastUpdateCheckAt: Date? = nil
    var dockIdleShrinkMode: DockIdleShrinkMode = .hover
    var dockIdleDelaySeconds: Double = 3.5

    func columnTitle(for kind: TaskColumnKind) -> String {
        kanbanColumns.first(where: { $0.kind == kind })?.title ?? kind.defaultTitle
    }

    func hasTaskColumn(_ kind: TaskColumnKind) -> Bool {
        kanbanColumns.contains { $0.kind == kind }
    }

    var defaultTaskColumn: TaskColumnKind {
        if hasTaskColumn(.todo) { return .todo }
        return kanbanColumns.first(where: { $0.kind != .done })?.kind ?? .done
    }

    var effectiveAIBaseURL: String {
        let trimmed = aiCustomBaseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        let base = trimmed.isEmpty ? aiProvider.defaultBaseURL : trimmed
        return base.hasSuffix("/") ? String(base.dropLast()) : base
    }

    var effectiveAIEndpointPreview: String {
        effectiveAIBaseURL + aiProtocol.pathSuffix.replacingOccurrences(of: "{model}", with: aiModelName)
    }

    var effectiveR2Endpoint: String {
        let acct = r2AccountId.trimmingCharacters(in: .whitespacesAndNewlines)
        return acct.isEmpty ? "https://<你的 Account ID>.r2.cloudflarestorage.com" : "https://\(acct).r2.cloudflarestorage.com"
    }

    /// Strict model list:
    /// - Once real models are fetched from the API (`/models`), show ONLY those real models (zero hardcoded extras!).
    /// - Before fetching, show official preset defaults (empty for custom third-party) plus current typed model if any.
    var selectableModels: [String] {
        if !cachedFetchedModels.isEmpty {
            return cachedFetchedModels
        }
        var defaults = aiProvider.recommendedModels
        let current = aiModelName.trimmingCharacters(in: .whitespacesAndNewlines)
        if !current.isEmpty && !defaults.contains(current) {
            defaults.insert(current, at: 0)
        }
        return defaults
    }

    static func modelSupportsThinking(_ modelId: String) -> Bool {
        let lower = modelId.lowercased()
        let hints = ["reasoner", "r1", "o1", "o3", "o4", "claude-3-7", "claude-sonnet-4", "claude-opus-4", "gemini-2.5", "gemini-3", "qwq", "thinking", "think"]
        return hints.contains(where: { lower.contains($0) })
    }

    /// Heuristic detection of multimodal vision-capable models.
    /// Text-only models (e.g. `deepseek-chat`, `deepseek-reasoner`) automatically route screenshots
    /// through Looma's native offline Apple Vision OCR engine instead of failing with image errors.
    static func modelSupportsVision(_ modelId: String) -> Bool {
        let lower = modelId.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !lower.isEmpty else { return false }

        // Explicit multimodal tokens always win (e.g. `deepseek-vl`, `qwen2.5-vl`, `glm-4v`, `llama-3.2-11b-vision`)
        let explicitVisionTokens = [
            "-vl", "_vl", "vl-", "vision", "qvq", "glm-4v", "glm-4.5v", "glm-4.6v",
            "internvl", "minicpm-v", "pixtral", "llava", "step-1v", "yi-vl", "kimi-vl", "janus"
        ]
        if explicitVisionTokens.contains(where: { lower.contains($0) }) {
            return true
        }

        // Known text-only families (must NOT send image payloads unless tagged vision/vl above)
        let explicitTextOnly = [
            "deepseek-chat", "deepseek-reasoner", "deepseek-r1", "deepseek-v3", "deepseek-coder",
            "gpt-3.5", "qwq", "qwen-turbo", "qwen-plus", "qwen-max", "qwen-coder",
            "text-embedding", "whisper", "tts-"
        ]
        if explicitTextOnly.contains(where: { lower.contains($0) }) {
            return false
        }

        // Natively multimodal frontier model families
        let nativeMultimodalFamilies = [
            "gpt-4o", "gpt-4.1", "gpt-4.5", "gpt-5", "gpt-4-turbo",
            "o1", "o3", "o4",
            "claude-3", "claude-4", "claude-sonnet-4", "claude-opus-4", "claude-haiku-4",
            "gemini-1.5", "gemini-2", "gemini-3", "gemini-flash", "gemini-pro",
            "llama-4", "grok-3", "grok-4", "kimi-latest"
        ]
        return nativeMultimodalFamilies.contains(where: { lower.contains($0) })
    }

    init() {}

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        appearance = (try? c.decode(AppAppearance.self, forKey: .appearance)) ?? .light
        if let decodedModules = try? c.decode([DashboardModule].self, forKey: .visibleModules) {
            visibleModules = decodedModules.filter { $0 != .backupStatus }
        }
        dashboardProjectLimit = (try? c.decode(Int.self, forKey: .dashboardProjectLimit)) ?? 3
        trashRetentionDays = (try? c.decode(Int.self, forKey: .trashRetentionDays)) ?? 30
        aiGlobalShortcut = (try? c.decode(ShortcutBinding.self, forKey: .aiGlobalShortcut)) ?? .defaultGlobalAI
        quickCaptureGlobalShortcut = (try? c.decode(ShortcutBinding.self, forKey: .quickCaptureGlobalShortcut)) ?? .defaultQuickCapture
        let alreadyConfiguredExtShortcuts = (try? c.decode(Bool.self, forKey: .hasConfiguredExtensionShortcuts)) ?? false
        hasConfiguredExtensionShortcuts = true
        if alreadyConfiguredExtShortcuts {
            screenshotGlobalShortcut = try? c.decodeIfPresent(ShortcutBinding.self, forKey: .screenshotGlobalShortcut)
            screenRecordGlobalShortcut = try? c.decodeIfPresent(ShortcutBinding.self, forKey: .screenRecordGlobalShortcut)
            clipboardGlobalShortcut = try? c.decodeIfPresent(ShortcutBinding.self, forKey: .clipboardGlobalShortcut)
        } else {
            screenshotGlobalShortcut = (try? c.decodeIfPresent(ShortcutBinding.self, forKey: .screenshotGlobalShortcut)) ?? .defaultScreenshot
            screenRecordGlobalShortcut = (try? c.decodeIfPresent(ShortcutBinding.self, forKey: .screenRecordGlobalShortcut)) ?? .defaultScreenRecord
            clipboardGlobalShortcut = (try? c.decodeIfPresent(ShortcutBinding.self, forKey: .clipboardGlobalShortcut)) ?? .defaultClipboard
        }
        let alreadyConfiguredSel = (try? c.decode(Bool.self, forKey: .hasConfiguredSelectionShortcut)) ?? false
        hasConfiguredSelectionShortcut = true
        if alreadyConfiguredSel {
            selectionAIGlobalShortcut = try? c.decodeIfPresent(ShortcutBinding.self, forKey: .selectionAIGlobalShortcut)
        } else {
            selectionAIGlobalShortcut = (try? c.decodeIfPresent(ShortcutBinding.self, forKey: .selectionAIGlobalShortcut)) ?? .defaultSelectionAI
        }
        let alreadyConfiguredBackupShortcut = (try? c.decode(Bool.self, forKey: .hasConfiguredBackupShortcut)) ?? false
        hasConfiguredBackupShortcut = true
        if alreadyConfiguredBackupShortcut {
            backupGlobalShortcut = try? c.decodeIfPresent(ShortcutBinding.self, forKey: .backupGlobalShortcut)
        } else {
            backupGlobalShortcut = (try? c.decodeIfPresent(ShortcutBinding.self, forKey: .backupGlobalShortcut)) ?? .defaultBackupNow
        }
        selectionBubbleEnabled = (try? c.decode(Bool.self, forKey: .selectionBubbleEnabled)) ?? true
        selectionBubbleCoexistenceMode = (try? c.decode(SelectionBubbleCoexistenceMode.self, forKey: .selectionBubbleCoexistenceMode)) ?? .avoid
        pinMultiCardMode = (try? c.decode(PinMultiCardMode.self, forKey: .pinMultiCardMode)) ?? .photoRoll
        pinDoubleClickAction = (try? c.decode(PinDoubleClickAction.self, forKey: .pinDoubleClickAction)) ?? .foldMiniPill
        pinScrollZoomMode = (try? c.decode(PinScrollZoomMode.self, forKey: .pinScrollZoomMode)) ?? .trackpadSafe
        externalExtensionShortcuts = (try? c.decode([String: ShortcutBinding].self, forKey: .externalExtensionShortcuts)) ?? [:]
        mediaSaveDirectoryPath = (try? c.decode(String.self, forKey: .mediaSaveDirectoryPath)) ?? ""
        enableSystemNotifications = (try? c.decode(Bool.self, forKey: .enableSystemNotifications)) ?? true
        morningHour = (try? c.decode(Int.self, forKey: .morningHour)) ?? 9
        afternoonHour = (try? c.decode(Int.self, forKey: .afternoonHour)) ?? 14
        struct SavedColumn: Decodable {
            var kind: String
            var title: String
        }
        if let columns = try? c.decode([SavedColumn].self, forKey: .kanbanColumns) {
            let hasProgress = columns.contains { $0.kind == TaskColumnKind.inProgress.rawValue }
            var seen = Set<TaskColumnKind>()
            let migrated = columns.compactMap { saved -> KanbanColumnConfig? in
                if saved.kind == "waiting" {
                    guard !hasProgress, seen.insert(.inProgress).inserted else { return nil }
                    return KanbanColumnConfig(kind: .inProgress, title: TaskColumnKind.inProgress.defaultTitle)
                }
                guard let kind = TaskColumnKind(rawValue: saved.kind), seen.insert(kind).inserted else { return nil }
                return KanbanColumnConfig(kind: kind, title: saved.title)
            }
            if !migrated.isEmpty { kanbanColumns = migrated }
        }
        taskProgressStyle = (try? c.decode(TaskProgressStyle.self, forKey: .taskProgressStyle)) ?? .chip
        waitingQuickDays = (try? c.decode([Int].self, forKey: .waitingQuickDays)) ?? [3, 7]
        projectCategories = (try? c.decode([String].self, forKey: .projectCategories)) ?? ["工作", "独立开发", "生活"]
        collapsedProjectCategories = (try? c.decode([String].self, forKey: .collapsedProjectCategories)) ?? []
        sidebarGroupProjectsByCategory = (try? c.decode(Bool.self, forKey: .sidebarGroupProjectsByCategory)) ?? true
        sidebarPinnedExtras = (try? c.decode([SidebarExtraItem].self, forKey: .sidebarPinnedExtras)) ?? []
        isSidebarMoreExpanded = (try? c.decode(Bool.self, forKey: .isSidebarMoreExpanded)) ?? false
        disabledExtensionIds = (try? c.decode([String].self, forKey: .disabledExtensionIds)) ?? []
        mcpServers = (try? c.decode([MCPServerConfig].self, forKey: .mcpServers)) ?? []
        backupEnabled = (try? c.decode(Bool.self, forKey: .backupEnabled)) ?? false
        backupProvider = (try? c.decode(BackupProviderPreset.self, forKey: .backupProvider)) ?? .localFolder
        localBackupFolderPath = (try? c.decode(String.self, forKey: .localBackupFolderPath)) ?? ""
        r2AccountId = (try? c.decode(String.self, forKey: .r2AccountId)) ?? ""
        backupEndpoint = (try? c.decode(String.self, forKey: .backupEndpoint)) ?? ""
        backupBucket = (try? c.decode(String.self, forKey: .backupBucket)) ?? "looma-backups"
        s3Region = (try? c.decode(String.self, forKey: .s3Region)) ?? "auto"
        s3UsePathStyle = (try? c.decode(Bool.self, forKey: .s3UsePathStyle)) ?? true
        backupPathPrefix = (try? c.decode(String.self, forKey: .backupPathPrefix)) ?? "snapshots/"
        webdavUsername = (try? c.decode(String.self, forKey: .webdavUsername)) ?? ""
        backupFrequencyHours = (try? c.decode(Int.self, forKey: .backupFrequencyHours)) ?? 24
        backupOnQuitEnabled = (try? c.decode(Bool.self, forKey: .backupOnQuitEnabled)) ?? true
        backupRetentionCount = (try? c.decode(Int.self, forKey: .backupRetentionCount)) ?? 30
        includeAttachments = (try? c.decode(Bool.self, forKey: .includeAttachments)) ?? true
        backupDeviceKeyID = try? c.decode(String.self, forKey: .backupDeviceKeyID)
        backupEncryptionEnabled = (try? c.decode(Bool.self, forKey: .backupEncryptionEnabled)) ?? false
        lastBackupDate = try? c.decode(Date.self, forKey: .lastBackupDate)
        hasPendingChanges = (try? c.decode(Bool.self, forKey: .hasPendingChanges)) ?? true
        backupHistory = (try? c.decode([BackupSnapshotRecord].self, forKey: .backupHistory)) ?? []
        documentOutlineMode = (try? c.decode(DocumentOutlineDisplayMode.self, forKey: .documentOutlineMode)) ?? .float
        documentReadingWidth = (try? c.decode(DocumentReadingWidthPreset.self, forKey: .documentReadingWidth)) ?? .standard
        documentUseSerifFont = (try? c.decode(Bool.self, forKey: .documentUseSerifFont)) ?? false
        isDocumentListCollapsed = (try? c.decode(Bool.self, forKey: .isDocumentListCollapsed)) ?? false

        aiEnabled = (try? c.decode(Bool.self, forKey: .aiEnabled)) ?? true
        fullAIModeEnabled = (try? c.decode(Bool.self, forKey: .fullAIModeEnabled)) ?? true
        aiFullAccessEnabled = (try? c.decode(Bool.self, forKey: .aiFullAccessEnabled)) ?? false
        skipHighRiskConfirmation = (try? c.decode(Bool.self, forKey: .skipHighRiskConfirmation)) ?? false
        aiProvider = (try? c.decode(AIProviderPreset.self, forKey: .aiProvider)) ?? .deepseek
        aiProtocol = (try? c.decode(AIProtocolKind.self, forKey: .aiProtocol)) ?? .openAICompatible
        aiCustomBaseURL = (try? c.decode(String.self, forKey: .aiCustomBaseURL)) ?? aiProvider.defaultBaseURL
        aiModelName = (try? c.decode(String.self, forKey: .aiModelName)) ?? (aiProvider.recommendedModels.first ?? "deepseek-chat")
        aiImageDefaultStrategy = (try? c.decode(AIImageDefaultStrategy.self, forKey: .aiImageDefaultStrategy)) ?? .preferVision
        aiThinkingEffort = (try? c.decode(ThinkingEffort.self, forKey: .aiThinkingEffort)) ?? .medium
        aiTemperature = (try? c.decode(Double.self, forKey: .aiTemperature)) ?? 0.4
        aiMaxTokens = (try? c.decode(Int.self, forKey: .aiMaxTokens)) ?? 4096
        aiTimeoutSeconds = (try? c.decode(Int.self, forKey: .aiTimeoutSeconds)) ?? 45
        aiStreamEnabled = (try? c.decode(Bool.self, forKey: .aiStreamEnabled)) ?? true
        aiWebSearchEnabled = (try? c.decode(Bool.self, forKey: .aiWebSearchEnabled)) ?? true
        aiCustomHeaders = (try? c.decode([CustomHTTPHeader].self, forKey: .aiCustomHeaders)) ?? []
        aiSystemPromptExtra = (try? c.decode(String.self, forKey: .aiSystemPromptExtra)) ?? ""
        aiReadScope = (try? c.decode(AIReadScope.self, forKey: .aiReadScope)) ?? .fullLibraryIndex
        let hadCustomBudget = (try? c.decode(Bool.self, forKey: .hasCustomContextBudget)) ?? false
        hasCustomContextBudget = hadCustomBudget
        if let savedBudget = try? c.decode(Int.self, forKey: .contextBudgetTokens) {
            // Upgrade untouched legacy 24K default to modern 128K window; preserve any user-chosen value!
            if !hadCustomBudget && savedBudget == 24000 {
                contextBudgetTokens = 128_000
            } else {
                contextBudgetTokens = max(ContextBudgetParser.minTokens, min(ContextBudgetParser.maxTokens, savedBudget))
            }
        } else {
            contextBudgetTokens = 128_000
        }
        autoContextCompression = (try? c.decode(Bool.self, forKey: .autoContextCompression)) ?? true
        let rawThreshold = (try? c.decode(Int.self, forKey: .autoCompactThresholdPercent)) ?? 90
        autoCompactThresholdPercent = max(50, min(98, rawThreshold))
        cachedFetchedModels = (try? c.decode([String].self, forKey: .cachedFetchedModels)) ?? []
        savedAISessions = (try? c.decode([SavedAISession].self, forKey: .savedAISessions)) ?? []
        // Automatically prune expired temp drafts older than 24 hours on load
        let rawDrafts = (try? c.decode([TempAIDraft].self, forKey: .tempAIDrafts)) ?? []
        let cutoff = Date().addingTimeInterval(-86400)
        tempAIDrafts = rawDrafts.filter { $0.createdAt >= cutoff }

        dockGlassMaterial = (try? c.decode(DockGlassMaterial.self, forKey: .dockGlassMaterial)) ?? .liquidGlass
        dockGlassTintOpacity = (try? c.decode(Double.self, forKey: .dockGlassTintOpacity)) ?? 0.34
        dockSpecularBevel = (try? c.decode(Bool.self, forKey: .dockSpecularBevel)) ?? true
        dockAuroraTheme = (try? c.decode(DockAuroraTheme.self, forKey: .dockAuroraTheme)) ?? .applePrism
        dockGlowBehavior = (try? c.decode(DockGlowBehavior.self, forKey: .dockGlowBehavior)) ?? .alwaysOn
        dockAmbientHalo = (try? c.decode(Bool.self, forKey: .dockAmbientHalo)) ?? true
        dockHaloIntensity = (try? c.decode(Double.self, forKey: .dockHaloIntensity)) ?? 0.78
        dockCursorGlint = (try? c.decode(Bool.self, forKey: .dockCursorGlint)) ?? true
        dockStreamBeamEnabled = (try? c.decode(Bool.self, forKey: .dockStreamBeamEnabled)) ?? true
        dockAnimationStyle = (try? c.decode(DockAnimationStyle.self, forKey: .dockAnimationStyle)) ?? .fluidBounce
        dockSizePreset = (try? c.decode(DockSizePreset.self, forKey: .dockSizePreset)) ?? .standard
        dockCornerRadius = (try? c.decode(Double.self, forKey: .dockCornerRadius)) ?? 28
        dockBottomMargin = (try? c.decode(Double.self, forKey: .dockBottomMargin)) ?? 24
        dockAutoCollapseOnBlur = (try? c.decode(Bool.self, forKey: .dockAutoCollapseOnBlur)) ?? true
        launchSplashStyle = (try? c.decode(LaunchSplashStyle.self, forKey: .launchSplashStyle)) ?? .starlightReveal
        autoProjectDocsEnabled = (try? c.decode(Bool.self, forKey: .autoProjectDocsEnabled)) ?? true
        autoCheckUpdatesOnLaunch = (try? c.decode(Bool.self, forKey: .autoCheckUpdatesOnLaunch)) ?? true
        skippedUpdateVersion = (try? c.decode(String.self, forKey: .skippedUpdateVersion)) ?? ""
        lastUpdateCheckAt = try? c.decodeIfPresent(Date.self, forKey: .lastUpdateCheckAt)
        dockIdleShrinkMode = (try? c.decode(DockIdleShrinkMode.self, forKey: .dockIdleShrinkMode)) ?? .hover
        dockIdleDelaySeconds = (try? c.decode(Double.self, forKey: .dockIdleDelaySeconds)) ?? 3.5
    }
}

struct LocalSecretsVault: Codable, Equatable {
    var aiAPIKey: String = ""
    var backupAccessKeyId: String = ""
    var backupSecretKey: String = ""
    var webdavPassword: String = ""
    var backupEncryptionPassphrase: String = ""
}

// MARK: - AI Panel Models

enum AIPanelMode: Equatable {
    case collapsed
    case quickCommand
    case extendedSession
}

enum AIExecutionPhase: Equatable {
    case idle
    case thinking(step: String)
    case awaitingConfirmation
    case completed
}

struct ProposedChangeItem: Identifiable, Equatable {
    let id: UUID = UUID()
    var summary: String
    var detail: String
    var isDestructive: Bool
    var isSelected: Bool = true
    var action: ProposedAction
}

enum ProposedAction: Equatable {
    case softDeleteProject(UUID)
    case softDeleteDocument(UUID)
    case softDeleteTasks([UUID])
    case permanentlyDeleteTrash(id: UUID, kind: TrashItemKind, title: String)
    case emptyTrash
    case restoreBackup(AIBackupRestore)
    case updateTaskFollowUp(taskId: UUID, date: Date, note: String)
    case moveTaskColumn(taskId: UUID, column: TaskColumnKind, note: String)
    case createTasks(projectId: UUID, titles: [String])
    case addMCPServer(MCPServerConfig)
}

enum AIDockCavity: Equatable {
    case none
    case vault
    case model
    case mention
    case slash
    case context
    case chat
}

struct AIMessage: Codable, Identifiable, Equatable {
    var id: UUID = UUID()
    var timestamp: Date = Date()
    var role: Role
    var content: String
    var reasoningContent: String = ""
    var isStreaming: Bool = false
    var modelName: String? = nil
    var effortLabel: String? = nil
    var mentionNames: [String] = []
    var attachmentSummary: String? = nil
    var executedActionsSummary: [String] = []
    var toolSummary: String? = nil
    var isToolCollapsed: Bool = false
    var parsedDateBadge: String? = nil
    var transactionId: UUID? = nil
    var isContextDivider: Bool = false
    /// Hidden per-turn context memory (extracted file text, screenshot OCR, selection snippet)
    /// persisted so follow-up turns remember attachments sent earlier without cluttering the chat bubble.
    var persistedContextAppendix: String? = nil

    enum Role: String, Codable, Equatable {
        case user
        case assistant
        case systemSummary
    }

    init(
        id: UUID = UUID(),
        timestamp: Date = Date(),
        role: Role,
        content: String,
        reasoningContent: String = "",
        isStreaming: Bool = false,
        modelName: String? = nil,
        effortLabel: String? = nil,
        mentionNames: [String] = [],
        attachmentSummary: String? = nil,
        executedActionsSummary: [String] = [],
        toolSummary: String? = nil,
        isToolCollapsed: Bool = false,
        parsedDateBadge: String? = nil,
        transactionId: UUID? = nil,
        isContextDivider: Bool = false,
        persistedContextAppendix: String? = nil
    ) {
        self.id = id
        self.timestamp = timestamp
        self.role = role
        self.content = content
        self.reasoningContent = reasoningContent
        self.isStreaming = isStreaming
        self.modelName = modelName
        self.effortLabel = effortLabel
        self.mentionNames = mentionNames
        self.attachmentSummary = attachmentSummary
        self.executedActionsSummary = executedActionsSummary
        self.toolSummary = toolSummary
        self.isToolCollapsed = isToolCollapsed
        self.parsedDateBadge = parsedDateBadge
        self.transactionId = transactionId
        self.isContextDivider = isContextDivider
        self.persistedContextAppendix = persistedContextAppendix
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = (try? c.decode(UUID.self, forKey: .id)) ?? UUID()
        timestamp = (try? c.decode(Date.self, forKey: .timestamp)) ?? Date()
        role = (try? c.decode(Role.self, forKey: .role)) ?? .assistant
        content = (try? c.decode(String.self, forKey: .content)) ?? ""
        reasoningContent = (try? c.decode(String.self, forKey: .reasoningContent)) ?? ""
        isStreaming = (try? c.decode(Bool.self, forKey: .isStreaming)) ?? false
        modelName = try? c.decode(String.self, forKey: .modelName)
        effortLabel = try? c.decode(String.self, forKey: .effortLabel)
        mentionNames = (try? c.decode([String].self, forKey: .mentionNames)) ?? []
        attachmentSummary = try? c.decode(String.self, forKey: .attachmentSummary)
        executedActionsSummary = (try? c.decode([String].self, forKey: .executedActionsSummary)) ?? []
        toolSummary = try? c.decode(String.self, forKey: .toolSummary)
        isToolCollapsed = (try? c.decode(Bool.self, forKey: .isToolCollapsed)) ?? false
        parsedDateBadge = try? c.decode(String.self, forKey: .parsedDateBadge)
        transactionId = try? c.decode(UUID.self, forKey: .transactionId)
        isContextDivider = (try? c.decode(Bool.self, forKey: .isContextDivider)) ?? false
        persistedContextAppendix = try? c.decode(String.self, forKey: .persistedContextAppendix)
    }
}

// MARK: - Persisted State Containers (Legacy v1 + Sharded v2)

struct PersistedDatabase: Codable {
    var version: Int = 1
    var ideas: [Idea]
    var projects: [Project]
    var tasks: [TaskCard]
    var documents: [MarkdownDocument]
    var settings: AppSettings
    /// Optional embedded local attachments (keyed by portable relative path like `assets/captures/foo.png`)
    /// used by remote single-file providers and legacy snapshots.
    var bundledAttachments: [String: Data]? = nil
    /// v1.9.0 content-addressed deduplicated attachment references (keyed by portable relative path
    /// -> blob file name inside `<backupFolder>/blobs/`, e.g. `<sha256>.blob` or `<hmac>.blob.enc`).
    var blobAttachmentRefs: [String: String]? = nil
}

/// Sharded v2 lightweight core file (`workspace.json`):
/// Strictly excludes heavy Markdown bodies (`documents/*.md`) and AI chat histories (`ai_sessions/*.json`).
struct ShardedWorkspaceFile: Codable {
    var version: Int = 2
    var ideas: [Idea]
    var projects: [Project]
    var tasks: [TaskCard]
    var settings: AppSettings
}

/// Lightweight metadata index for `documents/index.json`; full body lives in `documents/<id>.md`.
struct DocumentIndexEntry: Codable, Identifiable, Equatable {
    var id: UUID
    var title: String
    var createdAt: Date
    var updatedAt: Date
    var isDeleted: Bool
    var deletedAt: Date?
    /// Optional: present only for auto-generated project documents (backward compatible).
    var autoProjectId: UUID? = nil

    init(id: UUID, title: String, createdAt: Date, updatedAt: Date, isDeleted: Bool, deletedAt: Date?, autoProjectId: UUID? = nil) {
        self.id = id
        self.title = title
        self.createdAt = createdAt
        self.updatedAt = updatedAt
        self.isDeleted = isDeleted
        self.deletedAt = deletedAt
        self.autoProjectId = autoProjectId
    }

    init(_ doc: MarkdownDocument) {
        self.init(
            id: doc.id,
            title: doc.title,
            createdAt: doc.createdAt,
            updatedAt: doc.updatedAt,
            isDeleted: doc.isDeleted,
            deletedAt: doc.deletedAt,
            autoProjectId: doc.autoProjectId
        )
    }
}

/// Lightweight metadata index for `ai_sessions/index.json`; full messages live in `ai_sessions/<id>.json`.
struct AISessionIndexEntry: Codable, Identifiable, Equatable {
    var id: UUID
    var title: String
    var category: AISessionCategory
    var updatedAt: Date
    var messageCount: Int
}
