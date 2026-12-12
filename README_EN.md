<div align="center">

# 拾光 · Looma

**Capture sparks, move what matters forward calmly.**

A **100% native macOS**, **zero-dependency**, **local-first** workspace combining rapid idea capture, low-friction project tracking, plain-text Markdown knowledge management, and a cross-app Liquid Glass AI copilot.

[![macOS 14+](https://img.shields.io/badge/macOS-14.0%2B-000000?logo=apple&logoColor=white)](https://github.com/sprigly/Looma/releases)
[![Swift 6.0+](https://img.shields.io/badge/Swift-6.0%2B-F05138?logo=swift&logoColor=white)](Package.swift)
[![Zero Dependencies](https://img.shields.io/badge/Dependencies-0-16A34A)](#2-why-looma-key-advantages)
[![License: MIT](https://img.shields.io/badge/License-MIT-3B82F6)](LICENSE)
[![GitHub Release](https://img.shields.io/github/v/release/sprigly/Looma?color=6366F1)](https://github.com/sprigly/Looma/releases)

[中文](README.md) | **English**

<br />

<img src="docs/images/01-dashboard-light.png" alt="Looma Light Paper Dashboard" width="920" />

</div>

---

## Table of Contents

- [Screenshots](#screenshots)
- [1. Problems Looma Solves](#1-problems-looma-solves)
- [2. Why Looma? Key Advantages](#2-why-looma-key-advantages)
- [3. Installation & Building from Source](#3-installation--building-from-source)
- [4. Feature Overview](#4-feature-overview)
  - [4.1 Dashboard & Command Palette](#41-dashboard--command-palette)
  - [4.2 Idea Inbox & Global Quick Capture](#42-idea-inbox--global-quick-capture)
  - [4.3 Project Board, Follow-Ups & Auto Project Docs](#43-project-board-follow-ups--auto-project-docs)
  - [4.4 Markdown Library & Per-Document Cloud Versions](#44-markdown-library--per-document-cloud-versions)
  - [4.5 Cross-App Liquid Glass AI Copilot & MCP](#45-cross-app-liquid-glass-ai-copilot--mcp)
  - [4.6 Built-In Capture Suite & Open Extensions](#46-built-in-capture-suite--open-extensions)
  - [4.7 End-to-End Encrypted Cloud Backups](#47-end-to-end-encrypted-cloud-backups)
  - [4.8 GitHub Release Update Checker](#48-github-release-update-checker)
- [5. Architecture, Local-First Storage & Privacy](#5-architecture-local-first-storage--privacy)
- [6. Keyboard Shortcuts](#6-keyboard-shortcuts)
- [7. FAQ](#7-faq)
- [8. Developer Docs & License](#8-developer-docs--license)

---

## Screenshots

> Native 2x Retina macOS screenshots rendered with synthetic demo data:

<table>
  <tr>
    <td width="50%" align="center">
      <img src="docs/images/02-project-board-ai-dock.png" alt="Project Board and Liquid Glass AI Copilot" /><br />
      <sub><b>Project Kanban + "Resume From Here" + Liquid Glass AI Copilot</b></sub>
    </td>
    <td width="50%" align="center">
      <img src="docs/images/03-documents-markdown.png" alt="Editorial Markdown Document Library" /><br />
      <sub><b>Editorial Markdown Library + Auto-Synced Project Docs + Outline</b></sub>
    </td>
  </tr>
  <tr>
    <td width="50%" align="center">
      <img src="docs/images/04-ideas-inbox.png" alt="Idea Inbox and Detail Drawer" /><br />
      <sub><b>Idea Inbox · Tags, Rich Notes & One-Click Convert to Project</b></sub>
    </td>
    <td width="50%" align="center">
      <img src="docs/images/05-dashboard-dark.png" alt="Ink Dark Mode Dashboard" /><br />
      <sub><b>Low-Glare Ink Dark Mode · Calm Late-Night Focus</b></sub>
    </td>
  </tr>
  <tr>
    <td width="50%" align="center">
      <img src="docs/images/06-cloud-backup.png" alt="End-to-End Encrypted Cloud Backup" /><br />
      <sub><b>Encrypted Cloud Backups · Passwordless Local Key & Snapshot Diffs</b></sub>
    </td>
    <td width="50%" align="center">
      <img src="docs/images/07-dock-effects-studio.png" alt="Liquid Glass Dock Effects Studio" /><br />
      <sub><b>Floating Dock Effects Studio · 4 Glass Materials & 5 Aurora Themes</b></sub>
    </td>
  </tr>
  <tr>
    <td colspan="2" align="center">
      <img src="docs/images/08-screenshot-annotation.png" alt="Native In-Place Screenshot Annotation Overlay" width="760" /><br />
      <sub><b>Built-In Capture Suite · In-Place Locked Screenshot Annotation, Mosaic, Pin & Ask AI</b></sub>
    </td>
  </tr>
</table>

---

## 1. Problems Looma Solves

When juggling multiple side projects, workstreams, or research threads, six daily friction points show up everywhere:

| Daily Pain Point | Why Typical Tools Fall Short | How Looma Solves It |
| :--- | :--- | :--- |
| **1. Ideas vanish after you jot them down** | Notes buried in chat self-messages or generic note apps never resurface or graduate into action. | Press `⌥ ⇧ N` from any app to capture instantly. Enrich ideas with tags, links, and docs, rediscover them randomly, and **promote any idea into a tracked project** in one click while keeping full lineage. |
| **2. Losing context when returning to a project a week later** | To-do lists lack narrative context; enterprise trackers (Jira/Linear) feel heavier than the actual work. | Every project has a pinned **"Resume from here"** note, tasks support **Waiting reason + follow-up dates** with an automatic chronological timeline, and due follow-ups surface automatically on your Dashboard and macOS notifications. |
| **3. Docs and task progress drift out of sync** | Writing lives in Notion/Obsidian while tasks live elsewhere—status docs are stale the moment you write them. | Every document is a real `.md` single source of truth shared across multiple projects. A **deterministic local rule engine** automatically maintains a living overview document for each project (zero AI tokens used, while preserving your handwritten `## My Notes` section untouched). |
| **4. AI assistants break your flow and can't safely act** | Copy-pasting project context into a browser tab ruins focus, and autonomous agents feel risky without undo. | Press `⌥ ⇧ A` anywhere to summon a **native Liquid Glass floating AI dock** without leaving your current app. Attach projects, docs, PDFs, or screenshots, connect external **MCP** servers, optionally let AI execute workspace actions, and undo any multi-step AI batch atomically with `⌘ ⇧ Z`. |
| **5. Bloated Electron apps & cloud lock-in** | Cross-platform shells eat hundreds of MBs of RAM, and SaaS tools trap your writing behind proprietary formats. | **100% native SwiftUI + AppKit with zero third-party packages** (~7 MB DMG). Everything lives locally as clean sharded JSON + standard `.md` files in `~/Documents/Looma/` and works completely offline. |
| **6. Too many separate desktop utilities** | Running separate apps for screenshots, screen recording, image pinning, clipboard capture, and backups causes hotkey clashes and clutter. | Built-in **annotated screenshots**, **desktop pin cards & photo rolls**, **tutorial-grade drawing screen recorder**, **clipboard capture**, and **AES-256-GCM deduplicated cloud backups**—all unified under one lightweight native app. |

---

## 2. Why Looma? Key Advantages

1. **Pure Native macOS Craft — Zero External Dependencies**
   - Built solely on Apple system frameworks (`SwiftUI`, `AppKit`, `CryptoKit`, `Vision`, `ScreenCaptureKit`, `UserNotifications`). No Electron, no embedded browser, no background telemetry, instant launch, and minimal memory footprint.
2. **True Local-First Ownership & Corruption Protection**
   - Open sharded storage on your disk (`~/Documents/Looma/`). Every Markdown note is an ordinary `.md` file you can read, edit, or version-control with any tool.
   - If a corrupted disk index is ever detected on startup, Looma automatically enters **read-only protection mode** and preserves a backup copy (`.corrupted-*`)—it never overwrites your data with an empty database.
3. **Practical, Privacy-Scoped, Reversible AI Copilot**
   - **Bring any model**: Built-in presets for DeepSeek, OpenAI, Claude, Google Gemini, Qwen, GLM, Kimi, OpenRouter, local **Ollama** (fully offline, no API key), and custom gateways (OpenAI, Anthropic, and Gemini protocols + DeepSeek DSML tool calls).
   - **Real Token-Budget Context Compression**: Configurable `8K–2M` token context budget with automatic 90% summarization and manual `/compact`, keeping long sessions sharp.
   - **Three Strict Read Scopes**: Choose *Full Library Light Index*, *Current Project & Doc Only*, or *Manual `@` Attachments Only*—enforced consistently across both reads and writes so out-of-scope documents are never leaked.
   - **Entity-Level Atomic Undo**: Multi-action AI batches commit as one reversible transaction (`⌘ ⇧ Z`) while preserving subsequent independent manual edits.
4. **Hardened End-to-End Encrypted Backups**
   - Supports **Sync Folders (iCloud Drive, Dropbox, etc.)**, **WebDAV**, **Cloudflare R2**, and **S3-compatible object storage** (native `CryptoKit` AWS SigV4 signing).
   - **AES-256-GCM** encryption with either a passwordless local device key (stored in a private `0600` local vault outside your workspace/sync folders—zero macOS Keychain prompts) or a custom passphrase.
   - **Strict attachment allowlist + staged read-back verification**: Prevents out-of-workspace files from leaking into snapshots, blocks external snapshots from overwriting sensitive directories or hijacking local AI endpoints, and verifies every written shard on disk before switching live state.
5. **Zero-Cost Auto-Synced Project Documentation**
   - A fast, deterministic local engine keeps a clean Markdown overview document in sync with each project's status, tasks, substantive remarks, timelines, and health checks—consuming zero AI quota.
6. **Extensible & Auditable**
   - Drop any local script (`Python`, `Shell`, `Node.js`, `Swift`) with a `manifest.json` into `extensions/` to add custom commands and hotkeys, or connect external **MCP** servers (`stdio` & `Streamable HTTP`). Run the regression suite locally with Swift Testing.

---

## 3. Installation & Building from Source

- **Requirements**: macOS 14.0 (Sonoma) or newer (Apple Silicon & Intel supported).

### Option A: Download Prebuilt DMG (Recommended)

1. Download the latest `拾光 · Looma v*.dmg` from [GitHub Releases](https://github.com/sprigly/Looma/releases).
2. Open the DMG and drag **拾光 · Looma.app** into **Applications**.
3. Future releases are automatically detected via Looma's built-in **GitHub Release updater**.

> **First Launch Note**: Community builds are ad-hoc signed. If macOS Gatekeeper warns on first launch, **right-click `拾光 · Looma.app` in Applications → Open**, or allow it once in *System Settings → Privacy & Security*.

### Option B: Build, Test, and Package Locally

Use the Swift 6.0 or newer toolchain. The targets use Swift 5 language mode.

```bash
# 1. Clone the repository
git clone https://github.com/sprigly/Looma.git
cd Looma

# 2. Run the full automated safety & regression test suite
swift test

# 3. Build the Release .app bundle (outputs build/拾光 · Looma.app)
./scripts/build_app.sh

# 4. Package a distributable DMG (outputs build/拾光 · Looma v*.dmg)
./scripts/package_dmg.sh

# 5. Optional: Install into /Applications
rm -rf "/Applications/拾光 · Looma.app"
cp -R "build/拾光 · Looma.app" "/Applications/拾光 · Looma.app"
```

---

## 4. Feature Overview

### 4.1 Dashboard & Command Palette
- Dual-mode top capture bar: write to your Idea Inbox instantly, or press `Tab` / type `/` to switch straight into AI command mode.
- **Due Today**: Aggregates overdue and due-today follow-ups across all active projects for one-click completion or rescheduling.
- **Pinned + Recent Projects** with collapsible sidebar categories, a live version badge directly beneath the sidebar brand header, and `⌘ K` global fuzzy quick-switcher.

### 4.2 Idea Inbox & Global Quick Capture
- Press `⌥ ⇧ N` in any macOS app to capture an idea without switching windows.
- Organize with notes, tags, reference links, linked Markdown documents, and random rediscovery.
- Convert mature ideas into full project boards in one click while keeping bidirectional links.

### 4.3 Project Board, Follow-Ups & Auto Project Docs
- **"Resume from here"** banner at the top of every project so restarting after days away takes seconds.
- Customizable Kanban columns (rename, reorder, or safely delete columns with guided task migration) and 4 in-progress/waiting display styles.
- Chronological task timelines recording status transitions, waiting reasons, follow-up dates, manual notes, and AI actions.
- Automatic local project overview Markdown docs synced across the entire project lifecycle while protecting your handwritten `## 我的笔记` section.

### 4.4 Markdown Library & Per-Document Cloud Versions
- Split / Edit / Preview modes with full-spec Markdown rendering (tables, nested lists, callouts, math, footnotes, inline local images, interactive checklists) and a floating editorial outline.
- Drag-and-drop multi-file `.md / .txt` import (wrapped in a single atomic undo transaction) and one-click Markdown export.
- Browse and compare historical versions of a single document directly from your cloud backup snapshots and restore just that one document without touching other projects.

### 4.5 Cross-App Liquid Glass AI Copilot & MCP
- Summon globally with `⌥ ⇧ A` without activating the main window; drag anywhere across displays, auto-collapse on outside click, or shrink into a compact idle pill.
- Attach projects and docs via `@`, drop PDFs or text files, and analyze screenshots (native multimodal upload for vision models, automatic offline Apple Vision OCR fallback for text-only models); **web search is enabled by default** (passing native provider search parameters first with a zero-key built-in fallback, toggleable in *Settings → Cloud AI* or inside the dock's compact `+` menu).
- Slash commands: `/model` (`⌘ M`), `/sessions` (`⌘ J`, with 24-hour auto-protected temporary drafts), `/compact`, `/followup`, `/idea`, `/save`.
- Standard Safe Mode by default, plus an opt-in **Full Local Access Mode** and external **MCP** (`stdio` / `Streamable HTTP`) tool integration.

### 4.6 Built-In Capture Suite & Open Extensions
- **Screenshot & Annotate (`⌥ ⇧ S`)**: Region capture with instant in-place annotations, floating desktop pin cards, multi-pin decks, and one-click *Ask AI*.
- **Screen Recorder (`⌥ ⇧ R`)**: Region, window, or full-screen silent `.mp4` recording with live drawing tools (pen, highlighter, boxes, arrows).
- **Clipboard Capture (`⌥ ⇧ V`)**: Saves text/URLs straight to Ideas and opens images in the annotator.
- **Open Local Extensions**: Install cross-language extensions via `manifest.json` with custom hotkeys and permission scopes (see [docs/EXTENSIONS.md](docs/EXTENSIONS.md)).

### 4.7 End-to-End Encrypted Cloud Backups
- Supports Sync Folders / iCloud, WebDAV, Cloudflare R2, and S3-compatible buckets with scheduled backups, configurable retention limits, quit-time incremental backup, and `⌥ ⌘ B` quick backup.
- Deduplicated `blobs/` attachment pool slashes backup size by storing shared images/PDFs once across snapshots.
- Visual pre-restore diff inspector, automatic pre-restore safety snapshots, and verified atomic disk writes before updating live memory.

### 4.8 GitHub Release Update Checker
- View fixes for the installed version in **Settings → About → Update History** or see the [changelog in Chinese](CHANGELOG.md).
- Automatically checks GitHub Releases on launch (toggleable in **Settings → About**) or manually anytime from **Settings → About**, the sidebar version badge, or the macOS menu bar (*Looma → Check for Updates…*).
- When a new version is found, review Markdown-rendered release notes and choose **Update Now** (downloads and silently verifies/stages the new app bundle so clicking **Restart & Update** atomically replaces and relaunches Looma—falling back cleanly to opening the DMG if the install folder isn't writable), **Skip This Version**, or **Remind Later**.

---

## 5. Architecture, Local-First Storage & Privacy

### System Architecture

```mermaid
flowchart TD
    Entry["LoomaApp + AppDelegate"] --> MainWin["MainShellView (Dashboard / Board / Docs / Ideas)"]
    Entry --> Hotkey["GlobalHotkeyManager (Carbon Global Hotkeys)"]
    Entry --> Overlay["GlobalOverlayController (Non-Activating Floating Panels)"]
    Entry --> Updater["AppUpdateManager (GitHub Releases Restart-to-Update)"]

    Hotkey -->|"⌥⇧A / ⌥⇧N / ⌥⇧S / ⌥⇧R"| Overlay
    Overlay --> AIDock["Liquid Glass Floating AI Copilot"]
    Overlay --> Capture["Quick Capture / Annotated Screenshot / Screen Recorder"]

    MainWin <--> Store["AppStore.shared (Single Source of Truth + Atomic Undo)"]
    AIDock <--> Store
    AIDock <--> AI["AIEngine.shared (Multi-Protocol Streaming + Native Web Search + MCP)"]

    Store -->|"Serial IO Queue + Read-Only Corruption Lock"| Disk["Sharded Local Storage v2 (~/Documents/Looma/)"]
    Store -->|"AES-256-GCM + blobs/ Deduplication"| Cloud["iCloud / WebDAV / Cloudflare R2 / S3"]
    AI -->|"OpenAI / Anthropic / Gemini / Ollama"| LLM["Cloud or Local LLMs"]
```

### Sharded Local Storage Layout

```text
~/Documents/Looma/
├── workspace.json          # Core lightweight index (ideas, projects, tasks, timelines, settings)
├── .secrets.json           # Isolated local credentials (POSIX 0600, redacted from plaintext backups)
├── documents/
│   ├── index.json          # Document metadata index
│   └── <UUID>.md           # Standard UTF-8 Markdown files
├── ai_sessions/
│   ├── index.json          # Saved session index
│   ├── <UUID>.json         # Per-session shards
│   ├── drafts.json         # Protected 24-hour temporary drafts
│   └── attachments/        # Isolated AI chat attachments
├── assets/                 # Screenshots, recordings, and inline document images
└── extensions/             # Local community extensions
```

- **Isolated Local Recovery Keys**: Passwordless backup encryption keys live at `~/Library/Application Support/Looma/backup-recovery-keys.json` (`0700` dir / `0600` file), separated from both your workspace and synced backup folders, and can be exported as `.txt` for migrating to a new Mac.
- **Zero Telemetry & No Accounts**: Looma makes zero hidden network calls—only the AI providers, backup destinations, and GitHub Release checks you explicitly enable.

---

## 6. Keyboard Shortcuts

### Global Shortcuts (Work Across All macOS Apps; Fully Customizable Including `F1–F19`)

| Default Shortcut | Action |
| :--- | :--- |
| `⌥ ⇧ A` | Toggle Floating Liquid Glass AI Copilot |
| `⌥ ⇧ N` | Toggle Global Quick Idea Capture |
| `⌥ ⇧ S` | Region Screenshot, Annotate & Pin |
| `⌥ ⇧ R` | Screen Recorder with Live Annotation |
| `⌥ ⇧ V` | Quick Clipboard Capture |
| `⌥ ⌘ B` | Trigger Immediate Cloud Backup Snapshot |

### In-App Shortcuts

| Shortcut | Action |
| :--- | :--- |
| `⌘ K` | Global Quick Switcher (projects, docs, ideas, views, extensions) |
| `⌘ ,` | Open Settings |
| `⌘ ⇧ Z` | Atomic Undo (including multi-step AI batches & imports) |
| `⌘ .` | Stop Running AI Task |
| `⌃ ⌘ S` | Toggle Sidebar |
| `⌘ M` / `⌘ J` | Switch Model & Thinking Effort / Open AI Sessions & Drafts |

---

## 7. FAQ

**Q: How do I migrate Looma to a new Mac?**  
A: Either restore from your encrypted cloud backup using your exported recovery key `.txt` in *Settings → Cloud Backup*, or simply copy `~/Documents/Looma/` to the new Mac.

**Q: What if AI makes an unwanted change to my tasks or settings?**  
A: Press `⌘ ⇧ Z` or click Undo on the AI receipt banner to revert the entire AI batch cleanly while preserving your chat history and later manual edits.

**Q: Can I use Looma completely offline with local LLMs?**  
A: Yes. Select **Ollama** in *Settings → Cloud AI*, leave the API key blank, fetch your local models, and run 100% offline.

**Q: How do I point the built-in updater to my own fork?**  
A: Update `AppVersionInfo.githubOwner` and `AppVersionInfo.githubRepo` in [Sources/ShiNian/Models/Models.swift](Sources/ShiNian/Models/Models.swift).

---

## 8. Developer Docs & License

- [Technical Architecture & Development Guide (`docs/TECHNICAL.md`)](docs/TECHNICAL.md)
- [Extension Authoring Guide (`docs/EXTENSIONS.md`)](docs/EXTENSIONS.md)
- **License**: Released under the [MIT License](LICENSE). Stars, issues, and pull requests are warmly welcome!
