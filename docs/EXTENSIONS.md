# 拾光 · Looma 扩展开发指南（Extension Protocol v1）

**拾光 · Looma** 采用**「目录即扩展 + 独立子进程隔离 + 最小权限声明 + 原子撤销」**的开放扩展架构。无论你擅长 Python、Node.js、Shell、Swift 还是 Go，无需任何 SDK 编译依赖，只需一个 `manifest.json` 和入口脚本即可为 Looma 添加新能力。

---

## 1. 扩展存放位置与目录结构

所有本地外部扩展均存放在工作区下的 `extensions/` 目录（默认 `~/Documents/Looma/extensions/`），迁移数据目录时会自动随工作区完整迁移：

```text
~/Documents/Looma/
├── assets/                     # 扩展采集的图片、录屏等本地素材
│   ├── screenshots/
│   ├── recordings/
│   └── clipboard/
└── extensions/
    └── my-extension/
        ├── manifest.json       # 必需：扩展元数据、权限、命令与钩子声明
        └── run.py              # 入口脚本（支持 .py / .sh / .js 或可执行二进制）
```

> 快捷体验：打开 **设置 → 扩展**，点击 **「生成示例扩展 (Python)」** 即可自动生成一份完整可运行的每日简报扩展源码供参考。

---

## 2. `manifest.json` 规范

```json
{
  "id": "community.yourname.daily-digest",
  "name": "每日工作区简报",
  "version": "1.0.0",
  "author": "Your Name",
  "description": "读取当前工作区待跟进与项目，生成一篇结构化 Markdown 简报。",
  "icon": "doc.text.magnifyingglass",
  "permissions": ["read:workspace", "write:documents", "exec:script"],
  "timeoutSeconds": 15,
  "commands": [
    {
      "id": "generate-digest",
      "title": "生成今日工作区简报",
      "subtitle": "汇总进行中项目、今日待跟进与想法",
      "icon": "sparkles.rectangle.stack",
      "entrypoint": "run.py",
      "args": [],
      "acceptsInput": true,
      "inputPlaceholder": "可选：补充今日重点焦点"
    }
  ],
  "hooks": [
    {
      "event": "task.completed",
      "entrypoint": "on_task_done.sh",
      "args": []
    }
  ]
}
```

### 支持的权限列表（`permissions`）

Looma 会在**上下文注入**和**返回动作执行**两个阶段严格校验权限；未声明的写入动作会被自动拦截：

| 权限值 | 说明 |
| :--- | :--- |
| `read:workspace` | 允许在 `stdin` 中读取当前工作区概览（进行中项目、今日待跟进、最近想法与文档索引） |
| `write:ideas` | 允许通过 `add_idea` 动作写入想法库 |
| `write:projects` | 允许通过 `create_project` / `add_task` 动作创建项目或任务 |
| `write:documents` | 允许通过 `create_document` / `append_document` 动作创建或追加 Markdown 文档 |
| `capture:screen` | 声明屏幕截图 / 录屏采集能力 |
| `read:clipboard` | 声明读取剪贴板能力 |
| `exec:script` | 声明运行本地脚本 |
| `network` | 声明对外网请求（如 Webhook / 第三方同步） |

---

## 3. 通信协议（JSON over `stdin` / `stdout`）

### 3.1 Looma 传入扩展的 `stdin` JSON

```json
{
  "protocolVersion": 1,
  "appVersion": "v1.2.0",
  "commandId": "generate-digest",
  "input": "用户输入的可选参数",
  "dataDirectory": "/Users/you/Documents/Looma",
  "assetsDirectory": "/Users/you/Documents/Looma/assets",
  "context": {
    "currentDestination": "dashboard",
    "workspaceSummary": {
      "activeProjects": [],
      "todayFollowUps": [],
      "recentIdeas": [],
      "recentDocuments": []
    }
  }
}
```

> 注：只有声明了 `read:workspace` 权限的扩展才会收到 `workspaceSummary` 字段；事件钩子调用时还会附带 `event`（如 `"idea.created"`）和 `eventPayload`。

### 3.2 扩展返回给 Looma 的 `stdout` JSON

```json
{
  "ok": true,
  "message": "已生成今日工作区简报",
  "actions": [
    {
      "type": "create_document",
      "title": "每日工作区简报 · 2026-11-29",
      "content": "# 每日简报\n\n- 已完成梳理"
    },
    {
      "type": "open_destination",
      "target": "documents"
    }
  ]
}
```

### 支持的返回动作（`actions`）

| `type` | 所需权限 | 字段说明 |
| :--- | :--- | :--- |
| `add_idea` | `write:ideas` | `content`（必填）、`tags`（可选字符串数组） |
| `create_document` | `write:documents` | `title`、`content`（Markdown 正文，支持 `![描述](assets/...)` 相对路径内联图片） |
| `append_document` | `write:documents` | `doc_title`（按标题关键字匹配）、`append_content` |
| `create_project` | `write:projects` | `title`、`category`（可选）、`summary`（可选） |
| `add_task` | `write:projects` | `project_name`（按项目名匹配）、`title` |
| `open_destination` | 无需写权限 | `target`：`dashboard` / `ideas` / `documents` / `archived` / `trash` / `settings` |

---

## 4. 生命周期事件钩子（`hooks`）

扩展可以订阅以下事件，在独立后台子进程中异步响应（不会阻塞 UI）：

- `idea.created` — 新想法保存时触发（`eventPayload`: `id`, `content`, `tags`）
- `task.completed` — 任务移入「已完成」时触发（`eventPayload`: `id`, `title`, `projectName`）
- `project.created` — 新项目创建时触发（`eventPayload`: `id`, `name`, `category`）
- `project.archived` — 项目归档时触发（`eventPayload`: `id`, `name`）

---

## 5. 安全护栏

1. **路径防穿越校验**：`entrypoint` 严禁跳出当前扩展目录（拦截绝对路径与 `../`）。
2. **进程隔离与超时**：外部扩展在独立子进程中运行，超时（默认 15s，上限 60s）自动终止，崩溃绝不影响主应用。
3. **统一原子撤销**：单次扩展命令产生的所有本地写入全部纳入同一原子事务，底部弹出 Toast 支持一键撤销（`⌘ ⇧ Z`）。
