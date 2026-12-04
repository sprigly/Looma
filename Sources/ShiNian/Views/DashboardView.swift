import SwiftUI
import AppKit
import UniformTypeIdentifiers

struct DashboardView: View {
    @EnvironmentObject var store: AppStore
    @EnvironmentObject var ai: AIEngine

    @State private var rescheduleTaskId: UUID? = nil
    @State private var quickNoteTaskId: UUID? = nil
    @State private var quickNoteText: String = ""
    @State private var showAllDashboardProjects: Bool = false
    @State private var showQuickNewProjectPopover: Bool = false
    @State private var quickNewProjectName: String = ""
    @State private var quickNewProjectCategory: String = ""
    @State private var quickNewProjectColor: ProjectColor = .indigo

    private var greetingText: String {
        let hour = Calendar.current.component(.hour, from: Date())
        switch hour {
        case 5..<12: return "早上好，按自己的节奏推进"
        case 12..<18: return "下午好，看看今天从哪里继续"
        default: return "晚上好，记下灵感或留好下一步"
        }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                // Editorial Header
                headerSection

                // Hero Zero-Latency Quick Capture Bar
                QuickCaptureBar()

                // Two-Column Adaptive Bento Grid
                HStack(alignment: .top, spacing: 16) {
                    // Left Main Column (Follow-ups + Active Projects)
                    VStack(alignment: .leading, spacing: 18) {
                        if store.settings.visibleModules.contains(.todayFollowUps) {
                            todayFollowUpsSection
                        }
                        if store.settings.visibleModules.contains(.activeProjects) {
                            activeProjectsSection
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .topLeading)

                    // Right Secondary Column (Recent Ideas + Docs — symmetrically balanced with Left!)
                    VStack(alignment: .leading, spacing: 16) {
                        if store.settings.visibleModules.contains(.recentIdeas) {
                            recentIdeasSection
                        }
                        if store.settings.visibleModules.contains(.recentDocuments) {
                            recentDocumentsSection
                        }
                    }
                    .frame(width: 280, alignment: .topLeading)
                }
            }
            .padding(.horizontal, 22)
            .padding(.top, 22)
            .padding(.bottom, 74)
            .frame(maxWidth: 1060)
            .frame(maxWidth: .infinity)
        }
        .background(DS.canvas)
    }

    // MARK: - Header

    private var headerSection: some View {
        HStack(alignment: .bottom) {
            VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: 8) {
                    Text(DateHelper.fullDateWithWeekday(Date()))
                        .font(.system(size: 12, weight: .semibold))
                        .monospacedDigit()
                        .foregroundStyle(DS.warmAmber)
                        .padding(.horizontal, 9)
                        .padding(.vertical, 3.5)
                        .background(Capsule().fill(DS.warmAmberSoft))

                    Text("离线可用 · 本地优先")
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(DS.inkTertiary)
                }
                Text(greetingText)
                    .font(.system(size: 20, weight: .bold))
                    .foregroundStyle(DS.inkPrimary)
            }

            Spacer()

            HStack(spacing: 7) {
                metricPill(
                    icon: "bell.badge.fill",
                    tint: store.todayFollowUpTasks.isEmpty ? DS.sage : DS.warmAmber,
                    value: "\(store.todayFollowUpTasks.count)",
                    label: "待跟进"
                )
                metricPill(
                    icon: "square.stack.3d.up.fill",
                    tint: DS.accent,
                    value: "\(store.activeProjects.count)",
                    label: "进行中"
                )
                metricPill(
                    icon: "lightbulb.fill",
                    tint: DS.aiIris,
                    value: "\(store.unconvertedIdeas.count)",
                    label: "想法"
                )
            }
        }
    }

    private func metricPill(icon: String, tint: Color, value: String, label: String) -> some View {
        HStack(spacing: 5) {
            Image(systemName: icon)
                .font(.system(size: 10.5, weight: .semibold))
                .foregroundStyle(tint)
            Text(value)
                .font(.system(size: 12.5, weight: .bold))
                .monospacedDigit()
                .foregroundStyle(DS.inkPrimary)
                .contentTransition(.numericText())
            Text(label)
                .font(.system(size: 11))
                .foregroundStyle(DS.inkSecondary)
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 5)
        .background(Capsule().fill(DS.surface))
        .overlay(Capsule().strokeBorder(DS.borderSubtle, lineWidth: 1))
    }

    // MARK: - Today Follow-Ups

    private var todayFollowUpsSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            EditorialSectionHeader(
                title: "今天待跟进",
                subtitle: "柔和提醒，随时改约下次再看",
                icon: "clock.badge.exclamationmark",
                count: store.todayFollowUpTasks.count
            ) {
                if !store.upcomingFollowUpTasks.isEmpty {
                    Text("另有 \(store.upcomingFollowUpTasks.count) 项后续约定")
                        .font(.system(size: 11.5))
                        .foregroundStyle(DS.inkTertiary)
                }
            }

            if store.todayFollowUpTasks.isEmpty {
                HStack(spacing: 12) {
                    ZStack {
                        Circle().fill(DS.sageSoft).frame(width: 36, height: 36)
                        Image(systemName: "checkmark")
                            .font(.system(size: 14, weight: .bold))
                            .foregroundStyle(DS.sage)
                    }
                    VStack(alignment: .leading, spacing: 2) {
                        Text("今天的跟进项已全部处理")
                            .font(.system(size: 13.5, weight: .semibold))
                            .foregroundStyle(DS.inkPrimary)
                        Text("没有任何逾期压迫感，可以专注推进项目或整理想法。")
                            .font(.system(size: 12))
                            .foregroundStyle(DS.inkSecondary)
                    }
                    Spacer()
                }
                .padding(16)
                .craftCard(cornerRadius: DS.radiusLarge)
            } else {
                VStack(spacing: 10) {
                    ForEach(store.todayFollowUpTasks) { task in
                        FollowUpTaskRow(
                            task: task,
                            project: store.project(for: task.projectId),
                            canComplete: store.settings.hasTaskColumn(.done),
                            isRescheduleOpen: Binding(
                                get: { rescheduleTaskId == task.id },
                                set: { rescheduleTaskId = $0 ? task.id : nil }
                            ),
                            isQuickNoteOpen: quickNoteTaskId == task.id,
                            quickNoteText: $quickNoteText,
                            onToggleQuickNote: {
                                withAnimation(DS.springFluid) {
                                    if quickNoteTaskId == task.id {
                                        quickNoteTaskId = nil
                                    } else {
                                        quickNoteTaskId = task.id
                                        quickNoteText = ""
                                    }
                                }
                            },
                            onSubmitQuickNote: {
                                store.appendTaskNote(task.id, note: quickNoteText)
                                withAnimation(DS.springSnappy) {
                                    quickNoteText = ""
                                    quickNoteTaskId = nil
                                }
                                store.showToast(message: "已追加进展记录", detail: task.title, accent: .success)
                            },
                            onReschedule: { date, note in
                                store.setTaskFollowUp(task.id, date: date, note: note.isEmpty ? "仍在跟进，改约下次再看" : note)
                                rescheduleTaskId = nil
                            },
                            onResumeProgress: {
                                store.setTaskWaiting(task.id, false)
                            },
                            onComplete: {
                                store.moveTask(task.id, to: .done, note: "跟进完成，关闭任务")
                            },
                            onOpenTask: {
                                withAnimation(DS.springFluid) {
                                    store.selectedDestination = .project(task.projectId)
                                    store.selectedTaskId = task.id
                                }
                            }
                        )
                        .transition(.asymmetric(
                            insertion: .opacity.combined(with: .move(edge: .top)),
                            removal: .opacity.combined(with: .scale(scale: 0.96))
                        ))
                    }
                }
            }
        }
    }

    // MARK: - Active Projects (Pinned Always Visible + Latest Added Capped)

    private var activeProjectsSection: some View {
        let slice = store.dashboardProjects(showAll: showAllDashboardProjects)
        let totalActive = store.activeProjects.count
        let pinnedCount = store.pinnedActiveProjects.count

        return VStack(alignment: .leading, spacing: 12) {
            EditorialSectionHeader(
                title: "进行中的项目",
                subtitle: pinnedCount > 0 ? "置顶常驻 · 其余按最新添加精选展示" : "按最新添加精选展示，保持仪表盘清爽",
                icon: "rectangle.3.group.fill",
                count: totalActive
            ) {
                if slice.hiddenCount > 0 || showAllDashboardProjects {
                    Button {
                        withAnimation(DS.springFluid) {
                            showAllDashboardProjects.toggle()
                        }
                    } label: {
                        HStack(spacing: 4) {
                            Text(showAllDashboardProjects ? "收起较早项目" : "展开全部 (\(totalActive))")
                            Image(systemName: showAllDashboardProjects ? "chevron.up" : "chevron.down")
                                .font(.system(size: 9.5, weight: .bold))
                        }
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(DS.accent)
                    }
                    .buttonStyle(.plain)
                    .pointingHand()
                }
            }

            if store.activeProjects.isEmpty {
                dashboardEmptyPlaceholderCard(
                    icon: "rectangle.3.group.fill",
                    tint: DS.accent,
                    softTint: DS.accentSoft,
                    title: "还没有进行中的项目",
                    subtitle: "新建一个项目看板，或从想法库挑一条成熟的灵感一键启动。",
                    minHeight: 144
                ) {
                    HStack(spacing: 8) {
                        Button {
                            quickNewProjectName = ""
                            quickNewProjectCategory = ""
                            showQuickNewProjectPopover = true
                        } label: {
                            Label("新建项目", systemImage: "plus")
                        }
                        .buttonStyle(PillActionButtonStyle(foreground: .white, background: DS.accent, border: .clear))
                        .popover(isPresented: $showQuickNewProjectPopover, arrowEdge: .bottom) {
                            quickNewProjectPopoverContent
                        }

                        if !store.unconvertedIdeas.isEmpty {
                            Button {
                                withAnimation(DS.springSnappy) {
                                    store.selectedDestination = .ideas
                                }
                            } label: {
                                Label("从想法库挑选", systemImage: "lightbulb")
                            }
                            .buttonStyle(PillActionButtonStyle())
                        }
                    }
                }
            } else {
                VStack(spacing: 12) {
                    ForEach(slice.visible) { project in
                        ProjectDashboardCard(
                            project: project,
                            stats: store.taskStats(for: project.id),
                            waitingCount: store.tasks(for: project.id, column: .inProgress).filter(\.isWaiting).count,
                            docCount: store.documents(for: project).count,
                            onOpen: {
                                withAnimation(DS.springFluid) {
                                    store.selectedDestination = .project(project.id)
                                }
                            },
                            onTogglePin: {
                                store.togglePinProject(project.id)
                            }
                        )
                    }

                    // Clean Compact Footer Pill when older unpinned projects are folded
                    if slice.hiddenCount > 0 {
                        Button {
                            withAnimation(DS.springFluid) {
                                showAllDashboardProjects = true
                            }
                        } label: {
                            HStack(spacing: 6) {
                                Image(systemName: "square.stack.3d.down.right")
                                    .font(.system(size: 11, weight: .semibold))
                                Text("还有 \(slice.hiddenCount) 个较早添加的项目已收纳（点击展开，或从左侧栏直达）")
                                    .font(.system(size: 11.5, weight: .medium))
                                Spacer()
                                Image(systemName: "chevron.down")
                                    .font(.system(size: 10, weight: .bold))
                            }
                            .foregroundStyle(DS.inkSecondary)
                            .padding(.horizontal, 13)
                            .padding(.vertical, 9)
                            .frame(maxWidth: .infinity)
                            .background(RoundedRectangle(cornerRadius: 11, style: .continuous).fill(DS.surfaceMuted.opacity(0.75)))
                            .overlay(RoundedRectangle(cornerRadius: 11, style: .continuous).strokeBorder(DS.borderSubtle, lineWidth: 1))
                        }
                        .buttonStyle(TactileButtonStyle(scale: 0.99))
                    } else if showAllDashboardProjects && totalActive > store.settings.dashboardProjectLimit {
                        Button {
                            withAnimation(DS.springFluid) {
                                showAllDashboardProjects = false
                            }
                        } label: {
                            HStack(spacing: 5) {
                                Text("收起较早项目，仅保留置顶与最新添加")
                                    .font(.system(size: 11.5, weight: .medium))
                                Image(systemName: "chevron.up")
                                    .font(.system(size: 9.5, weight: .bold))
                            }
                            .foregroundStyle(DS.inkTertiary)
                            .padding(.vertical, 6)
                            .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.plain)
                        .pointingHand()
                    }
                }
            }
        }
    }

    // MARK: - Recent Ideas

    private var recentIdeasSection: some View {
        let convertedCount = store.activeIdeas.filter(\.isConverted).count

        return VStack(alignment: .leading, spacing: 11) {
            EditorialSectionHeader(
                title: "最近想法",
                icon: "lightbulb",
                count: store.unconvertedIdeas.count
            ) {
                Button("查看全部") {
                    withAnimation(DS.springSnappy) {
                        store.selectedDestination = .ideas
                    }
                }
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(DS.accent)
                .buttonStyle(.plain)
                .pointingHand()
            }

            if store.unconvertedIdeas.isEmpty {
                dashboardEmptyPlaceholderCard(
                    icon: "lightbulb.fill",
                    tint: DS.aiIris,
                    softTint: DS.aiSoft,
                    title: "还没有待整理的灵感",
                    subtitle: convertedCount > 0
                        ? "已有 \(convertedCount) 条灵感启动为项目；按 \(store.settings.quickCaptureGlobalShortcut.displayString) 可随时快记新灵感。"
                        : "按 \(store.settings.quickCaptureGlobalShortcut.displayString) 随时全局快记，或在顶部输入框随手记一句。",
                    minHeight: 152
                ) {
                    Button {
                        withAnimation(DS.springSnappy) {
                            store.spotlightInitialAIMode = false
                            store.isSpotlightOpen = true
                        }
                    } label: {
                        Label("记一条想法", systemImage: "bolt.fill")
                    }
                    .buttonStyle(PillActionButtonStyle(foreground: DS.aiIris, background: DS.aiSoft, border: DS.aiIris.opacity(0.24)))
                }
            } else {
                VStack(spacing: 8) {
                    ForEach(store.unconvertedIdeas.prefix(3)) { idea in
                        RecentIdeaMiniCard(
                            idea: idea,
                            aiEnabled: store.settings.aiEnabled,
                            onOpen: {
                                withAnimation(DS.springSnappy) {
                                    store.selectedIdeaId = idea.id
                                    store.selectedDestination = .ideas
                                }
                            },
                            onBrainstorm: {
                                ai.startBrainstormForIdea(idea, store: store)
                            },
                            onStartProject: {
                                _ = store.convertIdeaToProject(idea.id)
                            }
                        )
                    }
                }
            }
        }
    }

    // MARK: - Recent Documents

    private var recentDocumentsSection: some View {
        VStack(alignment: .leading, spacing: 11) {
            EditorialSectionHeader(
                title: "最近文档",
                icon: "doc.richtext",
                count: store.activeDocuments.count
            ) {
                Button("文档库") {
                    withAnimation(DS.springSnappy) {
                        store.selectedDestination = .documents
                    }
                }
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(DS.accent)
                .buttonStyle(.plain)
                .pointingHand()
            }

            if store.activeDocuments.isEmpty {
                dashboardEmptyPlaceholderCard(
                    icon: "doc.text.fill",
                    tint: DS.accent,
                    softTint: DS.accentSoft,
                    title: "还没有 Markdown 文档",
                    subtitle: "每篇笔记以独立 .md 文件本地保存，支持与项目或想法双向关联。",
                    minHeight: 152
                ) {
                    HStack(spacing: 7) {
                        Button {
                            let doc = store.createDocument(title: "未命名笔记", content: "# 未命名笔记\n\n")
                            withAnimation(DS.springSnappy) {
                                store.selectedDocumentId = doc.id
                                store.selectedDestination = .documents
                            }
                        } label: {
                            Label("新建文档", systemImage: "doc.badge.plus")
                        }
                        .buttonStyle(PillActionButtonStyle(foreground: DS.accent, background: DS.accentSoft, border: DS.accent.opacity(0.24)))

                        Button {
                            importMarkdownFromDashboard()
                        } label: {
                            Label("导入 .md", systemImage: "square.and.arrow.down")
                        }
                        .buttonStyle(PillActionButtonStyle())
                    }
                }
            } else {
                VStack(spacing: 8) {
                    ForEach(store.activeDocuments.prefix(3)) { doc in
                        let links = store.linkedEntities(for: doc.id)
                        Button {
                            withAnimation(DS.springSnappy) {
                                store.selectedDocumentId = doc.id
                                store.selectedDestination = .documents
                            }
                        } label: {
                            VStack(alignment: .leading, spacing: 6) {
                                HStack {
                                    Image(systemName: "doc.text.fill")
                                        .font(.system(size: 12))
                                        .foregroundStyle(DS.accent)
                                    Text(doc.title)
                                        .font(.system(size: 13, weight: .semibold))
                                        .foregroundStyle(DS.inkPrimary)
                                        .lineLimit(1)
                                    Spacer()
                                    Text(DateHelper.shortDate(doc.updatedAt))
                                        .font(.system(size: 11))
                                        .monospacedDigit()
                                        .foregroundStyle(DS.inkTertiary)
                                }
                                Text(doc.excerpt)
                                    .font(.system(size: 12))
                                    .foregroundStyle(DS.inkSecondary)
                                    .lineLimit(2)
                                    .multilineTextAlignment(.leading)

                                if !links.isEmpty {
                                    HStack(spacing: 5) {
                                        ForEach(links.prefix(2), id: \.id) { entity in
                                            Text(entity.isProject ? "项目 · \(entity.title)" : "想法 · \(entity.title)")
                                                .font(.system(size: 10.5, weight: .medium))
                                                .foregroundStyle(DS.inkSecondary)
                                                .padding(.horizontal, 7)
                                                .padding(.vertical, 2.5)
                                                .background(Capsule().fill(DS.surfaceMuted))
                                        }
                                    }
                                }
                            }
                            .padding(12)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .craftCard(cornerRadius: DS.radiusMedium)
                        }
                        .buttonStyle(TactileButtonStyle(scale: 0.985))
                    }
                }
            }
        }
    }

    // MARK: - Editorial Empty-State Placeholder Card

    private func dashboardEmptyPlaceholderCard<Actions: View>(
        icon: String,
        tint: Color,
        softTint: Color,
        title: String,
        subtitle: String,
        minHeight: CGFloat,
        @ViewBuilder actions: () -> Actions
    ) -> some View {
        VStack(spacing: 10) {
            ZStack {
                Circle()
                    .fill(softTint)
                    .frame(width: 36, height: 36)
                Image(systemName: icon)
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(tint)
            }

            VStack(spacing: 4) {
                Text(title)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(DS.inkPrimary)
                Text(subtitle)
                    .font(.system(size: 11.5))
                    .foregroundStyle(DS.inkTertiary)
                    .multilineTextAlignment(.center)
                    .lineSpacing(3)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.horizontal, 6)

            actions()
                .padding(.top, 2)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 20)
        .frame(maxWidth: .infinity, minHeight: minHeight)
        .background(
            RoundedRectangle(cornerRadius: DS.radiusLarge, style: .continuous)
                .fill(DS.surface.opacity(0.55))
        )
        .overlay(
            RoundedRectangle(cornerRadius: DS.radiusLarge, style: .continuous)
                .strokeBorder(
                    DS.borderMedium.opacity(0.75),
                    style: StrokeStyle(lineWidth: 1, dash: [4.5, 4])
                )
        )
    }

    private var quickNewProjectPopoverContent: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("新建项目")
                .font(.system(size: 13.5, weight: .bold))
                .foregroundStyle(DS.inkPrimary)

            TextField("项目名称（如：制作微信小游戏）", text: $quickNewProjectName)
                .textFieldStyle(.plain)
                .font(.system(size: 13))
                .padding(.horizontal, 10)
                .padding(.vertical, 8)
                .background(RoundedRectangle(cornerRadius: 8).fill(DS.surfaceMuted))
                .onSubmit(submitQuickNewProject)

            if !store.availableProjectCategories.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        quickCategoryChip(title: "未分类", value: "")
                        ForEach(store.availableProjectCategories, id: \.self) { cat in
                            quickCategoryChip(title: cat, value: cat)
                        }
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
                                .strokeBorder(.white, lineWidth: quickNewProjectColor == color ? 2.5 : 0)
                        )
                        .pointingHand()
                        .onTapGesture { quickNewProjectColor = color }
                }
            }

            HStack {
                Spacer()
                Button("创建并进入看板", action: submitQuickNewProject)
                    .buttonStyle(PillActionButtonStyle(foreground: .white, background: DS.accent, border: .clear))
                    .disabled(quickNewProjectName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
        .padding(14)
        .frame(width: 270)
    }

    private func quickCategoryChip(title: String, value: String) -> some View {
        let selected = quickNewProjectCategory == value
        return Button {
            quickNewProjectCategory = value
        } label: {
            Text(title)
                .font(.system(size: 11, weight: selected ? .semibold : .medium))
                .foregroundStyle(selected ? DS.accent : DS.inkSecondary)
                .padding(.horizontal, 9)
                .padding(.vertical, 4)
                .background(Capsule().fill(selected ? DS.accentSoft : DS.surfaceMuted))
        }
        .buttonStyle(.plain)
        .pointingHand()
    }

    private func submitQuickNewProject() {
        let name = quickNewProjectName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return }
        _ = store.createProject(name: name, category: quickNewProjectCategory, color: quickNewProjectColor)
        quickNewProjectName = ""
        quickNewProjectCategory = ""
        showQuickNewProjectPopover = false
    }

    private func importMarkdownFromDashboard() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = true
        panel.prompt = "导入到文档库"
        panel.message = "选择一个或多个本地 Markdown (.md / .markdown) 文档导入"
        var types: [UTType] = [.plainText]
        if let md = UTType(filenameExtension: "md") { types.insert(md, at: 0) }
        if let markdown = UTType(filenameExtension: "markdown") { types.insert(markdown, at: 0) }
        panel.allowedContentTypes = types

        panel.begin { response in
            guard response == .OK, !panel.urls.isEmpty else { return }
            Task { @MainActor in
                let imported = store.importMarkdownFiles(from: panel.urls)
                if let first = imported.first {
                    withAnimation(DS.springSnappy) {
                        store.selectedDocumentId = first.id
                        store.selectedDestination = .documents
                    }
                }
            }
        }
    }

    // MARK: - Backup Status Card

    private var backupStatusCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                ZStack {
                    Circle()
                        .fill(store.settings.backupEnabled ? DS.sageSoft : DS.surfaceMuted)
                        .frame(width: 28, height: 28)
                    Image(systemName: store.settings.backupEnabled ? "icloud.and.arrow.up.fill" : "internaldrive.fill")
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundStyle(store.settings.backupEnabled ? DS.sage : DS.inkSecondary)
                }

                VStack(alignment: .leading, spacing: 1.5) {
                    Text(store.settings.backupEnabled ? "云端多版本备份已开启" : "纯本地模式 · 数据实时落盘")
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundStyle(DS.inkPrimary)

                    if store.settings.backupEnabled {
                        if let last = store.settings.lastBackupDate {
                            Text("上次成功：\(DateHelper.fullDateTime(last))\(store.settings.hasPendingChanges ? " · 有待备份修改" : " · 已同步")")
                                .font(.system(size: 11))
                                .foregroundStyle(store.settings.hasPendingChanges ? DS.warmAmber : DS.inkTertiary)
                        } else {
                            Text("\(store.settings.backupProvider.rawValue) · 等待首次备份")
                                .font(.system(size: 11))
                                .foregroundStyle(DS.warmAmber)
                        }
                    } else {
                        Text("云备份为可选项，可在设置中随时接入 R2 / S3 / WebDAV")
                            .font(.system(size: 11))
                            .foregroundStyle(DS.inkTertiary)
                    }
                }
                Spacer()
            }

            HStack(spacing: 8) {
                if store.settings.backupEnabled {
                    Button {
                        store.createManualBackupSnapshot()
                    } label: {
                        Label("立即备份快照", systemImage: "arrow.triangle.2.circlepath")
                    }
                    .buttonStyle(PillActionButtonStyle(foreground: DS.accent, background: DS.accentSoft, border: DS.accent.opacity(0.22)))
                }

                Button {
                    withAnimation(DS.springSnappy) {
                        store.selectedDestination = .settings
                    }
                } label: {
                    Text(store.settings.backupEnabled ? "管理版本" : "配置云备份")
                }
                .buttonStyle(PillActionButtonStyle())
            }
        }
        .padding(14)
        .craftCard(cornerRadius: DS.radiusMedium)
    }
}

// MARK: - Follow-Up Row Component

private struct FollowUpTaskRow: View {
    let task: TaskCard
    let project: Project?
    let canComplete: Bool
    @Binding var isRescheduleOpen: Bool
    let isQuickNoteOpen: Bool
    @Binding var quickNoteText: String
    let onToggleQuickNote: () -> Void
    let onSubmitQuickNote: () -> Void
    let onReschedule: (Date?, String) -> Void
    let onResumeProgress: () -> Void
    let onComplete: () -> Void
    let onOpenTask: () -> Void

    @State private var isHovered = false

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top, spacing: 12) {
                if canComplete {
                    Button(action: onComplete) {
                        ZStack {
                            Circle()
                                .strokeBorder(DS.warmAmber.opacity(0.65), lineWidth: 1.7)
                                .frame(width: 20, height: 20)
                            if isHovered {
                                Image(systemName: "checkmark")
                                    .font(.system(size: 10, weight: .bold))
                                    .foregroundStyle(DS.warmAmber)
                            }
                        }
                        .padding(.top, 2)
                    }
                    .buttonStyle(.plain)
                    .pointingHand()
                    .help("完成任务并清除后续提醒")
                }

                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 8) {
                        Button(action: onOpenTask) {
                            Text(task.title)
                                .font(.system(size: 14, weight: .semibold))
                                .foregroundStyle(DS.inkPrimary)
                        }
                        .buttonStyle(.plain)
                        .pointingHand()

                        if let project {
                            ProjectBadge(project: project)
                        }

                        Spacer()

                        if let date = task.followUpDate {
                            FollowUpChip(date: date)
                        }
                    }

                    if !task.waitingReason.isEmpty {
                        HStack(spacing: 5) {
                            Image(systemName: "hourglass")
                                .font(.system(size: 10.5))
                                .foregroundStyle(DS.warmAmber)
                            Text(task.waitingReason)
                                .font(.system(size: 12.5))
                                .foregroundStyle(DS.inkSecondary)
                                .lineLimit(2)
                        }
                    } else if let latest = task.latestNote {
                        Text(latest)
                            .font(.system(size: 12.5))
                            .foregroundStyle(DS.inkSecondary)
                            .lineLimit(1)
                    }

                    // Inline quick action strip
                    HStack(spacing: 7) {
                        Button {
                            isRescheduleOpen = true
                        } label: {
                            Label("仍在审核 / 改约", systemImage: "calendar.badge.plus")
                        }
                        .buttonStyle(PillActionButtonStyle(foreground: DS.warmAmber, background: DS.warmAmberSoft, border: DS.warmAmberBorder))
                        .popover(isPresented: $isRescheduleOpen, arrowEdge: .bottom) {
                            FollowUpPopoverContent(currentDate: task.followUpDate, onSelectDate: onReschedule)
                        }

                        Button(action: onToggleQuickNote) {
                            Label("记进展", systemImage: "text.badge.plus")
                        }
                        .buttonStyle(PillActionButtonStyle())

                        if task.isWaiting {
                            Button(action: onResumeProgress) {
                                Label("恢复推进", systemImage: "arrow.uturn.left")
                            }
                            .buttonStyle(PillActionButtonStyle())
                        }

                        Spacer()

                        Button(action: onOpenTask) {
                            HStack(spacing: 3) {
                                Text("时间线 (\(task.timeline.count))")
                                Image(systemName: "chevron.right")
                                    .font(.system(size: 9, weight: .bold))
                            }
                            .font(.system(size: 11.5, weight: .medium))
                            .foregroundStyle(DS.inkTertiary)
                        }
                        .buttonStyle(.plain)
                        .pointingHand()
                    }
                    .padding(.top, 2)
                }
            }

            // Expandable inline progress note box
            if isQuickNoteOpen {
                HStack(spacing: 8) {
                    TextField("记一条最新查看结果（自动写入时间线）…", text: $quickNoteText)
                        .textFieldStyle(.plain)
                        .font(.system(size: 12.5))
                        .onSubmit(onSubmitQuickNote)
                    Button("追加", action: onSubmitQuickNote)
                        .buttonStyle(PillActionButtonStyle(foreground: .white, background: DS.accent, border: .clear))
                        .disabled(quickNoteText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
                .padding(.horizontal, 11)
                .padding(.vertical, 8)
                .background(RoundedRectangle(cornerRadius: 10).fill(DS.surfaceMuted))
                .padding(.leading, 32)
                .transition(.move(edge: .top).combined(with: .opacity))
            }
        }
        .padding(12)
        .craftCard(cornerRadius: DS.radiusLarge, isHovered: isHovered)
        .onHover { isHovered = $0 }
    }
}

// MARK: - Project Dashboard Card

private struct ProjectDashboardCard: View {
    let project: Project
    let stats: (done: Int, total: Int)
    let waitingCount: Int
    let docCount: Int
    let onOpen: () -> Void
    let onTogglePin: () -> Void

    @State private var isHovered = false

    private var progress: Double {
        stats.total == 0 ? 0 : Double(stats.done) / Double(stats.total)
    }

    var body: some View {
        Button(action: onOpen) {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 11) {
                    ZStack {
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .fill(project.color.color.opacity(0.13))
                            .frame(width: 36, height: 36)
                        Image(systemName: project.icon)
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(project.color.color)
                    }

                    VStack(alignment: .leading, spacing: 2.5) {
                        HStack(spacing: 6) {
                            Text(project.name)
                                .font(.system(size: 15, weight: .bold))
                                .foregroundStyle(DS.inkPrimary)
                            if project.isPinned {
                                Image(systemName: "pin.fill")
                                    .font(.system(size: 10))
                                    .foregroundStyle(DS.warmAmber)
                            }
                            if !project.category.isEmpty {
                                Text(project.category)
                                    .font(.system(size: 10, weight: .medium))
                                    .foregroundStyle(DS.inkSecondary)
                                    .padding(.horizontal, 6.5)
                                    .padding(.vertical, 2)
                                    .background(Capsule().fill(DS.surfaceMuted))
                            }
                        }
                        HStack(spacing: 10) {
                            Text("已完成 \(stats.done) / \(stats.total)")
                                .font(.system(size: 11.5, weight: .medium))
                                .monospacedDigit()
                                .foregroundStyle(DS.inkSecondary)
                            if waitingCount > 0 {
                                Text("等待中 \(waitingCount)")
                                    .font(.system(size: 11.5, weight: .medium))
                                    .foregroundStyle(DS.warmAmber)
                            }
                            if docCount > 0 {
                                Label("\(docCount) 篇文档", systemImage: "doc.text")
                                    .font(.system(size: 11.5))
                                    .foregroundStyle(DS.inkTertiary)
                            }
                        }
                    }

                    Spacer()

                    HStack(spacing: 8) {
                        Button {
                            onTogglePin()
                        } label: {
                            Image(systemName: project.isPinned ? "pin.slash" : "pin")
                                .font(.system(size: 11.5))
                                .foregroundStyle(DS.inkTertiary)
                                .frame(width: 26, height: 26)
                                .background(Circle().fill(DS.surfaceMuted.opacity(isHovered ? 1 : 0)))
                        }
                        .buttonStyle(.plain)
                        .pointingHand()
                        .help(project.isPinned ? "取消置顶" : "置顶项目")

                        CircularProgressRing(progress: progress, color: project.color.color, lineWidth: 3, size: 26)
                    }
                }

                // 「下次从这里继续」 Handoff Strip
                if !project.resumeNote.isEmpty {
                    HStack(alignment: .top, spacing: 9) {
                        Image(systemName: "arrow.turn.down.right")
                            .font(.system(size: 11.5, weight: .bold))
                            .foregroundStyle(DS.warmAmber)
                            .padding(.top, 2)
                        VStack(alignment: .leading, spacing: 2) {
                            Text("下次从这里继续")
                                .font(.system(size: 10.5, weight: .bold))
                                .foregroundStyle(DS.warmAmber)
                            Text(project.resumeNote)
                                .font(.system(size: 12.5))
                                .foregroundStyle(DS.inkPrimary)
                                .lineSpacing(3)
                                .multilineTextAlignment(.leading)
                        }
                        Spacer(minLength: 0)
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 9.5)
                    .background(
                        RoundedRectangle(cornerRadius: 11, style: .continuous)
                            .fill(DS.warmHandoffGradient)
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 11, style: .continuous)
                            .strokeBorder(DS.warmAmberBorder.opacity(0.65), lineWidth: 1)
                    )
                }
            }
            .padding(13)
            .frame(maxWidth: .infinity, alignment: .leading)
            .craftCard(cornerRadius: DS.radiusLarge, isHovered: isHovered)
        }
        .buttonStyle(TactileButtonStyle(scale: 0.99))
        .onHover { isHovered = $0 }
    }
}

// MARK: - Recent Idea Mini Card

private struct RecentIdeaMiniCard: View {
    let idea: Idea
    let aiEnabled: Bool
    let onOpen: () -> Void
    let onBrainstorm: () -> Void
    let onStartProject: () -> Void

    @State private var isHovered = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Button(action: onOpen) {
                Text(idea.content)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(DS.inkPrimary)
                    .lineSpacing(3)
                    .multilineTextAlignment(.leading)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .buttonStyle(.plain)
            .pointingHand()

            HStack(spacing: 6) {
                HStack(spacing: 5) {
                    ForEach(idea.tags.prefix(2), id: \.self) { tag in
                        Text("#\(tag)")
                            .font(.system(size: 10.5, weight: .medium))
                            .foregroundStyle(DS.inkTertiary)
                            .lineLimit(1)
                    }
                }
                .layoutPriority(-1)

                Spacer(minLength: 4)

                if aiEnabled {
                    Button(action: onBrainstorm) {
                        Label("一起想想", systemImage: "sparkles")
                            .lineLimit(1)
                    }
                    .buttonStyle(PillActionButtonStyle(foreground: DS.aiIris, background: DS.aiSoft, border: DS.aiIris.opacity(0.22)))
                    .fixedSize()
                }

                Button(action: onStartProject) {
                    Text("开始做")
                        .lineLimit(1)
                }
                .buttonStyle(PillActionButtonStyle(foreground: DS.accent, background: DS.accentSoft, border: DS.accent.opacity(0.22)))
                .fixedSize()
            }
        }
        .padding(12)
        .craftCard(cornerRadius: DS.radiusMedium, isHovered: isHovered)
        .onHover { isHovered = $0 }
    }
}
