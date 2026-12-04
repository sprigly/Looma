import SwiftUI

struct QuickSwitcherOverlay: View {
    @EnvironmentObject var store: AppStore
    @ObservedObject private var extensions = ExtensionManager.shared

    @State private var query: String = ""
    @State private var selectedIndex: Int = 0
    @FocusState private var isFocused: Bool

    private enum SwitcherItemKind {
        case project(Project)
        case extensionCommand(LoadedExtension, ExtensionCommandSpec)
        case document(MarkdownDocument)
        case idea(Idea)
        case destination(SidebarDestination, icon: String, title: String, subtitle: String)
    }

    private struct SwitcherItem: Identifiable {
        let id: String
        let kind: SwitcherItemKind
        let title: String
        let subtitle: String
        let badge: String?
        let accentColor: Color
    }

    private var filteredItems: [SwitcherItem] {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        var items: [SwitcherItem] = []

        // 1. Active Projects (Always top priority) — single-pass O(T + P) task stats!
        let statsByProject = store.allProjectTaskStats()
        for proj in store.activeProjects {
            if q.isEmpty
                || proj.name.lowercased().contains(q)
                || proj.category.lowercased().contains(q)
                || proj.summary.lowercased().contains(q) {
                let stats = statsByProject[proj.id] ?? (0, 0)
                items.append(SwitcherItem(
                    id: "proj-\(proj.id.uuidString)",
                    kind: .project(proj),
                    title: proj.name,
                    subtitle: proj.summary.isEmpty ? "已完成 \(stats.done)/\(stats.total)" : proj.summary,
                    badge: proj.category.isEmpty ? nil : proj.category,
                    accentColor: proj.color.color
                ))
            }
        }

        // 2. Enabled Extension Commands (Screenshot, Screen Record, Clipboard & Community Extensions)
        let extCommands = extensions.enabledCommandPairs(in: store)
        for pair in extCommands {
            let ext = pair.extensionItem
            let cmd = pair.command
            if q.isEmpty
                || cmd.title.lowercased().contains(q)
                || cmd.subtitle.lowercased().contains(q)
                || ext.manifest.name.lowercased().contains(q)
                || "扩展".contains(q)
                || "插件".contains(q) {
                items.append(SwitcherItem(
                    id: "ext-\(ext.id)-\(cmd.id)",
                    kind: .extensionCommand(ext, cmd),
                    title: cmd.title,
                    subtitle: cmd.subtitle.isEmpty ? ext.manifest.name : "\(ext.manifest.name) · \(cmd.subtitle)",
                    badge: ext.isBuiltIn ? "内置扩展" : "扩展",
                    accentColor: DS.warmAmber
                ))
            }
        }

        // 3. Documents
        let docsToScan = q.isEmpty ? Array(store.activeDocuments.prefix(3)) : store.activeDocuments
        for doc in docsToScan {
            if q.isEmpty
                || doc.title.lowercased().contains(q)
                || doc.excerpt.lowercased().contains(q) {
                items.append(SwitcherItem(
                    id: "doc-\(doc.id.uuidString)",
                    kind: .document(doc),
                    title: doc.title,
                    subtitle: doc.excerpt,
                    badge: "文档",
                    accentColor: DS.accent
                ))
            }
        }

        // 3. Ideas (when typing)
        if !q.isEmpty {
            for idea in store.unconvertedIdeas {
                if idea.content.lowercased().contains(q)
                    || idea.tags.contains(where: { $0.lowercased().contains(q) }) {
                    items.append(SwitcherItem(
                        id: "idea-\(idea.id.uuidString)",
                        kind: .idea(idea),
                        title: idea.content,
                        subtitle: idea.tags.isEmpty ? "想法库" : idea.tags.map { "#\($0)" }.joined(separator: " "),
                        badge: "想法",
                        accentColor: DS.aiIris
                    ))
                }
            }
        }

        // 4. Core Views
        let navTargets: [(SidebarDestination, String, String, String)] = [
            (.dashboard, "square.grid.2x2.fill", "仪表盘", "今日待跟进与精选项目"),
            (.ideas, "lightbulb.fill", "想法库", "收集与重温灵感"),
            (.documents, "doc.text.fill", "文档库", "本地 Markdown 知识库"),
            (.extensions, "puzzlepiece.extension.fill", "扩展库", "原生截图/录屏与开源本地扩展"),
            (.archived, "archivebox", "已归档", "查看已归档项目"),
            (.trash, "trash", "最近删除", "恢复或清理删除项"),
            (.settings, "gearshape.fill", "设置", "外观、分类、快捷键、备份与 AI")
        ]
        for (dest, icon, title, sub) in navTargets {
            if q.isEmpty || title.lowercased().contains(q) || sub.lowercased().contains(q) {
                items.append(SwitcherItem(
                    id: "nav-\(dest.id)",
                    kind: .destination(dest, icon: icon, title: title, subtitle: sub),
                    title: title,
                    subtitle: sub,
                    badge: nil,
                    accentColor: DS.inkSecondary
                ))
            }
        }

        return Array(items.prefix(12))
    }

    var body: some View {
        ZStack(alignment: .top) {
            Color.black.opacity(0.18)
                .ignoresSafeArea()
                .onTapGesture {
                    dismiss()
                }

            VStack(spacing: 0) {
                // Search Input Bar
                HStack(spacing: 10) {
                    Image(systemName: "magnifyingglass")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(DS.accent)

                    TextField("搜索项目、分类、扩展命令、文档或页面…", text: $query)
                        .textFieldStyle(.plain)
                        .font(.system(size: 14.5))
                        .foregroundStyle(DS.inkPrimary)
                        .focused($isFocused)
                        .onSubmit {
                            activateCurrentSelection()
                        }

                    if !query.isEmpty {
                        Button {
                            query = ""
                            selectedIndex = 0
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                                .font(.system(size: 13))
                                .foregroundStyle(DS.inkTertiary)
                        }
                        .buttonStyle(.plain)
                        .pointingHand()
                    }

                    Text("ESC")
                        .font(.system(size: 9.5, weight: .semibold, design: .monospaced))
                        .foregroundStyle(DS.inkTertiary)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2.5)
                        .background(RoundedRectangle(cornerRadius: 5).fill(DS.surfaceMuted))
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 13)

                Rectangle()
                    .fill(DS.borderSubtle)
                    .frame(height: 1)

                // Results List
                if filteredItems.isEmpty {
                    VStack(spacing: 6) {
                        Image(systemName: "sparkle.magnifyingglass")
                            .font(.system(size: 20))
                            .foregroundStyle(DS.inkTertiary)
                        Text("未找到匹配项")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(DS.inkSecondary)
                        Text("换个关键词，或按 Esc 关闭")
                            .font(.system(size: 11.5))
                            .foregroundStyle(DS.inkTertiary)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 34)
                } else {
                    ScrollView(.vertical, showsIndicators: false) {
                        VStack(spacing: 2) {
                            ForEach(Array(filteredItems.enumerated()), id: \.element.id) { idx, item in
                                switcherRow(item: item, isSelected: idx == selectedIndex)
                                    .onTapGesture {
                                        selectedIndex = idx
                                        activate(item)
                                    }
                            }
                        }
                        .padding(8)
                    }
                    .frame(maxHeight: 340)
                }

                // Footer Key Hints
                HStack(spacing: 12) {
                    keyHint("↑ ↓", label: "选择")
                    keyHint("↩", label: "前往")
                    Spacer()
                    Text("⌘ K 快速切换")
                        .font(.system(size: 10.5, weight: .medium, design: .monospaced))
                        .foregroundStyle(DS.inkTertiary)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 8)
                .background(DS.surfaceMuted.opacity(0.6))
                .overlay(alignment: .top) {
                    Rectangle().fill(DS.borderSubtle).frame(height: 1)
                }
            }
            .frame(width: 520)
            .background(
                RoundedRectangle(cornerRadius: 15, style: .continuous)
                    .fill(DS.surfaceElevated)
                    .shadow(color: Color.black.opacity(0.22), radius: 28, y: 12)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 15, style: .continuous)
                    .strokeBorder(DS.borderMedium, lineWidth: 1)
            )
            .clipShape(RoundedRectangle(cornerRadius: 15, style: .continuous))
            .padding(.top, 84)
            .onKeyPress(.upArrow) {
                guard !filteredItems.isEmpty else { return .ignored }
                selectedIndex = (selectedIndex - 1 + filteredItems.count) % filteredItems.count
                return .handled
            }
            .onKeyPress(.downArrow) {
                guard !filteredItems.isEmpty else { return .ignored }
                selectedIndex = (selectedIndex + 1) % filteredItems.count
                return .handled
            }
        }
        .onAppear {
            selectedIndex = 0
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.04) {
                isFocused = true
            }
        }
        .onChange(of: query) { _, _ in
            selectedIndex = 0
        }
    }

    private func switcherRow(item: SwitcherItem, isSelected: Bool) -> some View {
        HStack(spacing: 10) {
            rowLeadingIcon(item)
                .frame(width: 24, height: 24)

            VStack(alignment: .leading, spacing: 1.5) {
                Text(item.title)
                    .font(.system(size: 13, weight: isSelected ? .semibold : .medium))
                    .foregroundStyle(DS.inkPrimary)
                    .lineLimit(1)
                Text(item.subtitle)
                    .font(.system(size: 11))
                    .foregroundStyle(DS.inkTertiary)
                    .lineLimit(1)
            }

            Spacer(minLength: 8)

            if let badge = item.badge, !badge.isEmpty {
                Text(badge)
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundStyle(DS.inkSecondary)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 2.5)
                    .background(Capsule().fill(DS.surfaceMuted))
            }

            if isSelected {
                Image(systemName: "return")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(DS.accent)
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .background(
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .fill(isSelected ? DS.accentSoft.opacity(0.85) : Color.clear)
        )
        .contentShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
        .pointingHand()
    }

    @ViewBuilder
    private func rowLeadingIcon(_ item: SwitcherItem) -> some View {
        switch item.kind {
        case .project(let proj):
            ZStack {
                RoundedRectangle(cornerRadius: 6.5, style: .continuous)
                    .fill(proj.color.color.opacity(0.15))
                Circle()
                    .fill(proj.color.color)
                    .frame(width: 8, height: 8)
            }
        case .extensionCommand(_, let cmd):
            ZStack {
                RoundedRectangle(cornerRadius: 6.5, style: .continuous)
                    .fill(DS.warmAmberSoft)
                Image(systemName: cmd.icon)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(DS.warmAmber)
            }
        case .document:
            ZStack {
                RoundedRectangle(cornerRadius: 6.5, style: .continuous)
                    .fill(DS.accentSoft)
                Image(systemName: "doc.text.fill")
                    .font(.system(size: 11))
                    .foregroundStyle(DS.accent)
            }
        case .idea:
            ZStack {
                RoundedRectangle(cornerRadius: 6.5, style: .continuous)
                    .fill(DS.aiSoft)
                Image(systemName: "lightbulb.fill")
                    .font(.system(size: 11))
                    .foregroundStyle(DS.aiIris)
            }
        case .destination(_, let icon, _, _):
            ZStack {
                RoundedRectangle(cornerRadius: 6.5, style: .continuous)
                    .fill(DS.surfaceMuted)
                Image(systemName: icon)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(DS.inkSecondary)
            }
        }
    }

    private func keyHint(_ key: String, label: String) -> some View {
        HStack(spacing: 4) {
            Text(key)
                .font(.system(size: 10, weight: .semibold, design: .monospaced))
                .foregroundStyle(DS.inkSecondary)
                .padding(.horizontal, 5)
                .padding(.vertical, 1.5)
                .background(RoundedRectangle(cornerRadius: 4).fill(DS.surface))
                .overlay(RoundedRectangle(cornerRadius: 4).strokeBorder(DS.borderSubtle, lineWidth: 0.8))
            Text(label)
                .font(.system(size: 10.5))
                .foregroundStyle(DS.inkTertiary)
        }
    }

    private func activateCurrentSelection() {
        let items = filteredItems
        guard !items.isEmpty else { return }
        let idx = max(0, min(selectedIndex, items.count - 1))
        activate(items[idx])
    }

    private func activate(_ item: SwitcherItem) {
        withAnimation(DS.springSnappy) {
            store.isQuickSwitcherOpen = false
        }
        switch item.kind {
        case .project(let proj):
            withAnimation(DS.springSnappy) {
                store.selectedDestination = .project(proj.id)
            }
        case .extensionCommand(let ext, let cmd):
            Task { @MainActor in
                _ = await extensions.runCommand(extensionItem: ext, command: cmd, in: store)
            }
        case .document(let doc):
            withAnimation(DS.springSnappy) {
                store.selectedDocumentId = doc.id
                store.selectedDestination = .documents
            }
        case .idea(let idea):
            withAnimation(DS.springSnappy) {
                store.selectedIdeaId = idea.id
                store.selectedDestination = .ideas
            }
        case .destination(let dest, _, _, _):
            withAnimation(DS.springSnappy) {
                store.selectedDestination = dest
            }
        }
    }

    private func dismiss() {
        withAnimation(DS.springSnappy) {
            store.isQuickSwitcherOpen = false
        }
    }
}
