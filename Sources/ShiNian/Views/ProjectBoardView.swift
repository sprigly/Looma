import SwiftUI

struct ProjectBoardView: View {
    @EnvironmentObject var store: AppStore
    @EnvironmentObject var ai: AIEngine

    let projectId: UUID

    @State private var isEditingResumeNote: Bool = false
    @State private var resumeDraft: String = ""
    @State private var addingColumn: TaskColumnKind? = nil
    @State private var newTaskTitle: String = ""
    @State private var targetedWaitingGroup: Bool?
    @State private var draggedOverColumn: TaskColumnKind? = nil
    @State private var showDocPicker: Bool = false
    @State private var showCategoryPicker: Bool = false
    @State private var newCategoryInput: String = ""

    private var project: Project? {
        store.project(for: projectId)
    }

    private var selectedTask: TaskCard? {
        guard let tid = store.selectedTaskId else { return nil }
        return store.tasks.first(where: { $0.id == tid && !$0.isDeleted && $0.projectId == projectId })
    }

    var body: some View {
        if let project {
            HStack(spacing: 0) {
                VStack(alignment: .leading, spacing: 12) {
                    projectHeader(project)
                    resumeHandoffBanner(project)
                    kanbanBoard(project)
                }
                .padding(.horizontal, 18)
                .padding(.top, 26)
                .padding(.bottom, 12)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .background(DS.canvas)

                if let task = selectedTask {
                    TaskInspectorDrawer(
                        task: task,
                        project: project,
                        onClose: {
                            withAnimation(DS.springFluid) {
                                store.selectedTaskId = nil
                            }
                        }
                    )
                    .frame(width: 324)
                    .transition(.move(edge: .trailing).combined(with: .opacity))
                }
            }
            .animation(DS.springFluid, value: store.selectedTaskId)
        } else {
            VStack(spacing: 10) {
                Text("项目不存在或已移入最近删除")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(DS.inkSecondary)
                Button("返回仪表盘") {
                    store.selectedDestination = .dashboard
                }
                .buttonStyle(PillActionButtonStyle(foreground: .white, background: DS.accent, border: .clear))
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(DS.canvas)
        }
    }

    // MARK: - Project Header

    private func projectHeader(_ project: Project) -> some View {
        let stats = store.taskStats(for: project.id)
        let autoDoc = store.autoProjectDocument(for: project.id)
        let docs = store.documents(for: project).filter { $0.autoProjectId == nil }

        return VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 12) {
                ZStack {
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill(project.color.color.opacity(0.14))
                        .frame(width: 40, height: 40)
                    Image(systemName: project.icon)
                        .font(.system(size: 17, weight: .semibold))
                        .foregroundStyle(project.color.color)
                }

                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 8) {
                        Text(project.name)
                            .font(.system(size: 21, weight: .bold))
                            .foregroundStyle(DS.inkPrimary)

                        Text("\(stats.done) / \(stats.total) 已完成")
                            .font(.system(size: 11.5, weight: .semibold))
                            .monospacedDigit()
                            .foregroundStyle(project.color.color)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 3)
                            .background(Capsule().fill(project.color.color.opacity(0.11)))
                            .contentTransition(.numericText())

                        Button {
                            newCategoryInput = ""
                            showCategoryPicker = true
                        } label: {
                            HStack(spacing: 4) {
                                Image(systemName: project.category.isEmpty ? "folder.badge.plus" : "folder")
                                    .font(.system(size: 10, weight: .semibold))
                                Text(project.category.isEmpty ? "添加分类" : project.category)
                                    .font(.system(size: 11, weight: .medium))
                            }
                            .foregroundStyle(project.category.isEmpty ? DS.inkTertiary : DS.inkSecondary)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 3)
                            .background(Capsule().fill(DS.surfaceMuted))
                            .overlay(Capsule().strokeBorder(DS.borderSubtle, lineWidth: 0.8))
                        }
                        .buttonStyle(.plain)
                        .pointingHand()
                        .help("设置或更改项目分类")
                        .popover(isPresented: $showCategoryPicker, arrowEdge: .bottom) {
                            projectCategoryPopover(project)
                        }

                        if project.isArchived {
                            Button {
                                store.archiveProject(project.id)
                            } label: {
                                Label("已归档 · 点击恢复进行中", systemImage: "arrow.uturn.left.circle.fill")
                            }
                            .buttonStyle(PillActionButtonStyle(foreground: DS.warmAmber, background: DS.warmAmberSoft, border: DS.warmAmberBorder))
                        }
                    }

                    if !project.summary.isEmpty {
                        Text(project.summary)
                            .font(.system(size: 12.5))
                            .foregroundStyle(DS.inkSecondary)
                            .lineLimit(1)
                    }
                }

                Spacer()

                HStack(spacing: 8) {
                    if store.settings.aiEnabled {
                        Button {
                            ai.openQuickCommand(scopedProject: project.id)
                        } label: {
                            Label("AI 协助", systemImage: "sparkles")
                        }
                        .buttonStyle(PillActionButtonStyle(foreground: DS.aiIris, background: DS.aiSoft, border: DS.aiIris.opacity(0.25)))
                    }

                    Button {
                        store.togglePinProject(project.id)
                    } label: {
                        Image(systemName: project.isPinned ? "pin.fill" : "pin")
                            .font(.system(size: 12))
                            .foregroundStyle(project.isPinned ? DS.warmAmber : DS.inkSecondary)
                            .frame(width: 30, height: 30)
                            .background(Circle().fill(DS.surface))
                            .overlay(Circle().strokeBorder(DS.borderSubtle, lineWidth: 1))
                    }
                    .buttonStyle(TactileButtonStyle())
                    .help(project.isPinned ? "取消置顶" : "置顶到首页")

                    Menu {
                        Button("设置项目分类…") {
                            newCategoryInput = ""
                            showCategoryPicker = true
                        }
                        Button("新建关联 Markdown 文档") {
                            let doc = store.createDocument(title: "\(project.name) · 笔记", linkToProjectId: project.id)
                            store.selectedDocumentId = doc.id
                            store.selectedDestination = .documents
                        }
                        Button(project.isArchived ? "取消归档" : "归档项目") {
                            store.archiveProject(project.id)
                        }
                        Button("从云端快照恢复此项目…") {
                            withAnimation(DS.springSnappy) {
                                store.selectedSettingsTab = "backup"
                                store.selectedDestination = .settings
                            }
                        }
                        Divider()
                        Button("移入最近删除", role: .destructive) {
                            store.softDeleteProject(project.id)
                        }
                    } label: {
                        Image(systemName: "ellipsis")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(DS.inkSecondary)
                            .frame(width: 30, height: 30)
                            .background(Circle().fill(DS.surface))
                            .overlay(Circle().strokeBorder(DS.borderSubtle, lineWidth: 1))
                    }
                    .menuStyle(.borderlessButton)
                    .menuIndicator(.hidden)
                    .frame(width: 30, height: 30)
                    .pointingHand()
                }
            }

            // Linked Markdown Documents Strip (Single Source of Truth)
            HStack(spacing: 7) {
                Image(systemName: "link")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(DS.inkTertiary)
                Text("关联文档：")
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(DS.inkTertiary)

                if let autoDoc {
                    Button {
                        withAnimation(DS.springSnappy) {
                            store.selectedDocumentId = autoDoc.id
                            store.selectedDestination = .documents
                        }
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: "doc.text.magnifyingglass")
                                .font(.system(size: 10.5, weight: .semibold))
                                .foregroundStyle(DS.accent)
                            Text("项目文档")
                                .font(.system(size: 11.5, weight: .semibold))
                                .foregroundStyle(DS.inkPrimary)
                            if store.settings.autoProjectDocsEnabled {
                                Text("自动")
                                    .font(.system(size: 9.5, weight: .semibold))
                                    .foregroundStyle(DS.sage)
                                    .padding(.horizontal, 5)
                                    .padding(.vertical, 1)
                                    .background(Capsule().fill(DS.sageSoft))
                            }
                        }
                        .padding(.horizontal, 9)
                        .padding(.vertical, 4)
                        .background(Capsule().fill(DS.accentSoft.opacity(0.65)))
                        .overlay(Capsule().strokeBorder(DS.accent.opacity(0.28), lineWidth: 1))
                    }
                    .buttonStyle(TactileButtonStyle())
                    .help(store.settings.autoProjectDocsEnabled
                          ? "打开自动同步的项目文档（\(autoDoc.title)）"
                          : "打开项目文档（当前已在通用设置中暂停自动同步）")
                }

                ForEach(docs) { doc in
                    Button {
                        withAnimation(DS.springSnappy) {
                            store.selectedDocumentId = doc.id
                            store.selectedDestination = .documents
                        }
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: "doc.text.fill")
                                .font(.system(size: 10.5))
                                .foregroundStyle(DS.accent)
                            Text(doc.title)
                                .font(.system(size: 11.5, weight: .medium))
                                .foregroundStyle(DS.inkPrimary)
                        }
                        .padding(.horizontal, 9)
                        .padding(.vertical, 4)
                        .background(Capsule().fill(DS.surface))
                        .overlay(Capsule().strokeBorder(DS.borderSubtle, lineWidth: 1))
                    }
                    .buttonStyle(TactileButtonStyle())
                }

                Button {
                    showDocPicker = true
                } label: {
                    Label("关联 / 新建", systemImage: "plus")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(DS.inkSecondary)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(Capsule().fill(DS.surfaceMuted))
                }
                .buttonStyle(.plain)
                .popover(isPresented: $showDocPicker, arrowEdge: .bottom) {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("关联已有 Markdown 文档")
                            .font(.system(size: 12, weight: .bold))
                            .foregroundStyle(DS.inkPrimary)
                        let linkableDocs = store.activeDocuments.filter { $0.autoProjectId == nil }
                        if linkableDocs.isEmpty {
                            Text("暂无可手动关联的文档")
                                .font(.system(size: 11.5))
                                .foregroundStyle(DS.inkTertiary)
                                .padding(.vertical, 4)
                        } else {
                            ForEach(linkableDocs) { doc in
                                let linked = project.linkedDocumentIds.contains(doc.id)
                                Button {
                                    store.toggleDocumentLink(docId: doc.id, projectId: project.id)
                                } label: {
                                    HStack {
                                        Image(systemName: linked ? "checkmark.circle.fill" : "circle")
                                            .foregroundStyle(linked ? DS.accent : DS.inkTertiary)
                                        Text(doc.title)
                                            .font(.system(size: 12.5))
                                            .foregroundStyle(DS.inkPrimary)
                                        Spacer()
                                    }
                                    .padding(.vertical, 3)
                                }
                                .buttonStyle(.plain)
                            }
                        }
                        Divider()
                        Button {
                            showDocPicker = false
                            let doc = store.createDocument(title: "\(project.name) · 新文档", linkToProjectId: project.id)
                            store.selectedDocumentId = doc.id
                            store.selectedDestination = .documents
                        } label: {
                            Label("新建并关联文档", systemImage: "doc.badge.plus")
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundStyle(DS.accent)
                        }
                        .buttonStyle(.plain)
                    }
                    .padding(12)
                    .frame(width: 240)
                }
            }
        }
    }

    private func projectCategoryPopover(_ project: Project) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("选择项目分类")
                .font(.system(size: 12.5, weight: .bold))
                .foregroundStyle(DS.inkPrimary)

            VStack(spacing: 3) {
                categoryPickerOptionRow(title: "未分类", isSelected: project.category.isEmpty) {
                    store.setProjectCategory(project.id, category: "")
                    showCategoryPicker = false
                }
                ForEach(store.availableProjectCategories, id: \.self) { cat in
                    categoryPickerOptionRow(title: cat, isSelected: project.category == cat) {
                        store.setProjectCategory(project.id, category: cat)
                        showCategoryPicker = false
                    }
                }
            }

            Divider().opacity(0.6)

            HStack(spacing: 6) {
                TextField("新建分类名…", text: $newCategoryInput)
                    .textFieldStyle(.plain)
                    .font(.system(size: 12))
                    .padding(.horizontal, 8)
                    .padding(.vertical, 5.5)
                    .background(RoundedRectangle(cornerRadius: 7).fill(DS.surfaceMuted))
                    .onSubmit {
                        applyNewCategory(for: project.id)
                    }
                Button("创建") {
                    applyNewCategory(for: project.id)
                }
                .buttonStyle(PillActionButtonStyle(foreground: .white, background: DS.accent, border: .clear))
                .disabled(newCategoryInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
        .padding(12)
        .frame(width: 232)
    }

    private func categoryPickerOptionRow(title: String, isSelected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 7) {
                Image(systemName: isSelected ? "checkmark.circle.fill" : "folder")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(isSelected ? DS.accent : DS.inkTertiary)
                Text(title)
                    .font(.system(size: 12, weight: isSelected ? .semibold : .medium))
                    .foregroundStyle(isSelected ? DS.inkPrimary : DS.inkSecondary)
                Spacer()
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 6)
            .background(RoundedRectangle(cornerRadius: 7).fill(isSelected ? DS.accentSoft : Color.clear))
            .contentShape(RoundedRectangle(cornerRadius: 7))
        }
        .buttonStyle(.plain)
        .pointingHand()
    }

    private func applyNewCategory(for projectId: UUID) {
        let name = newCategoryInput.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return }
        store.setProjectCategory(projectId, category: name)
        newCategoryInput = ""
        showCategoryPicker = false
    }

    // MARK: - 「下次从这里继续」 Banner

    private func resumeHandoffBanner(_ project: Project) -> some View {
        HStack(alignment: .center, spacing: 11) {
            ZStack {
                Circle()
                    .fill(DS.warmAmber.opacity(0.15))
                    .frame(width: 28, height: 28)
                Image(systemName: "arrow.turn.down.right")
                    .font(.system(size: 12, weight: .bold))
                    .foregroundStyle(DS.warmAmber)
            }

            VStack(alignment: .leading, spacing: 2) {
                Text("下次从这里继续")
                    .font(.system(size: 11, weight: .bold))
                    .foregroundStyle(DS.warmAmber)

                if isEditingResumeNote {
                    HStack(spacing: 8) {
                        TextField("暂停前留一句话，方便下次秒回状态…", text: $resumeDraft)
                            .textFieldStyle(.plain)
                            .font(.system(size: 13))
                            .onSubmit { saveResumeNote(project.id) }
                        Button("保存") { saveResumeNote(project.id) }
                            .buttonStyle(PillActionButtonStyle(foreground: .white, background: DS.warmAmber, border: .clear))
                        Button("取消") {
                            withAnimation(DS.springSnappy) { isEditingResumeNote = false }
                        }
                        .font(.system(size: 11.5))
                        .foregroundStyle(DS.inkSecondary)
                        .buttonStyle(.plain)
                    }
                } else {
                    Text(project.resumeNote.isEmpty ? "点击这里留一句「下次从这里继续」，降低隔几天重启项目的心理阻力…" : project.resumeNote)
                        .font(.system(size: 13))
                        .foregroundStyle(project.resumeNote.isEmpty ? DS.inkTertiary : DS.inkPrimary)
                        .lineLimit(2)
                }
            }

            Spacer()

            if !isEditingResumeNote {
                Button {
                    resumeDraft = project.resumeNote
                    withAnimation(DS.springSnappy) { isEditingResumeNote = true }
                } label: {
                    Label("编辑接续", systemImage: "pencil")
                }
                .buttonStyle(PillActionButtonStyle(foreground: DS.warmAmber, background: DS.surface.opacity(0.8), border: DS.warmAmberBorder))
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 11)
        .background(
            RoundedRectangle(cornerRadius: DS.radiusMedium, style: .continuous)
                .fill(DS.warmHandoffGradient)
        )
        .overlay(
            RoundedRectangle(cornerRadius: DS.radiusMedium, style: .continuous)
                .strokeBorder(DS.warmAmberBorder, lineWidth: 1)
        )
        .onTapGesture {
            if !isEditingResumeNote {
                resumeDraft = project.resumeNote
                withAnimation(DS.springSnappy) { isEditingResumeNote = true }
            }
        }
    }

    private func saveResumeNote(_ pid: UUID) {
        store.updateProjectResumeNote(pid, note: resumeDraft.trimmingCharacters(in: .whitespacesAndNewlines))
        withAnimation(DS.springSnappy) { isEditingResumeNote = false }
    }

    // MARK: - Kanban Board

    private func kanbanBoard(_ project: Project) -> some View {
        GeometryReader { geo in
            let count = max(1, store.settings.kanbanColumns.count)
            let spacing: CGFloat = 10
            let idealFillWidth = floor((geo.size.width - spacing * CGFloat(count - 1)) / CGFloat(count))
            let columnWidth = max(196, idealFillWidth)

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(alignment: .top, spacing: spacing) {
                    ForEach(store.settings.kanbanColumns) { colConfig in
                        let colTasks = store.tasks(for: project.id, column: colConfig.kind)
                        kanbanColumn(colConfig, tasks: colTasks, project: project, width: columnWidth)
                    }
                }
                .padding(.bottom, 54)
                .frame(minHeight: geo.size.height, alignment: .top)
            }
        }
        .frame(maxHeight: .infinity)
    }

    @ViewBuilder
    private func kanbanColumn(_ config: KanbanColumnConfig, tasks: [TaskCard], project: Project, width: CGFloat) -> some View {
        let isDropTarget = draggedOverColumn == config.kind

        let grouped = config.kind == .inProgress && store.settings.taskProgressStyle == .grouped
        let column = VStack(alignment: .leading, spacing: 10) {
            // Column Header
            HStack(spacing: 7) {
                Image(systemName: config.kind.systemImage)
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(columnAccent(config.kind))
                Text(config.title)
                    .font(.system(size: 13.5, weight: .bold))
                    .foregroundStyle(DS.inkPrimary)
                Text("\(tasks.count)")
                    .font(.system(size: 11, weight: .semibold))
                    .monospacedDigit()
                    .foregroundStyle(DS.inkSecondary)
                    .padding(.horizontal, 6.5)
                    .padding(.vertical, 1.5)
                    .background(Capsule().fill(DS.surface))
                    .contentTransition(.numericText())

                Spacer()

                Button {
                    withAnimation(DS.springFluid) {
                        addingColumn = addingColumn == config.kind ? nil : config.kind
                        newTaskTitle = ""
                    }
                } label: {
                    Image(systemName: "plus")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(DS.inkSecondary)
                        .frame(width: 24, height: 24)
                        .background(Circle().fill(DS.surface.opacity(0.85)))
                }
                .buttonStyle(TactileButtonStyle())
                .help("添加任务到「\(config.title)」")
            }
            .padding(.horizontal, 4)

            // Inline Quick Task Composer
            if addingColumn == config.kind {
                VStack(alignment: .leading, spacing: 8) {
                    TextField("输入任务名称后回车…", text: $newTaskTitle)
                        .textFieldStyle(.plain)
                        .font(.system(size: 13))
                        .onSubmit { commitAddTask(project: project, column: config.kind) }
                    HStack {
                        Button("取消") {
                            withAnimation(DS.springSnappy) { addingColumn = nil }
                        }
                        .font(.system(size: 11.5))
                        .foregroundStyle(DS.inkTertiary)
                        .buttonStyle(.plain)
                        Spacer()
                        Button("添加") { commitAddTask(project: project, column: config.kind) }
                            .buttonStyle(PillActionButtonStyle(foreground: .white, background: columnAccent(config.kind), border: .clear))
                            .disabled(newTaskTitle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    }
                }
                .padding(11)
                .craftCard(cornerRadius: DS.radiusMedium, isHighlighted: true)
                .transition(.move(edge: .top).combined(with: .opacity))
            }

            // Task Cards List
            ScrollView(.vertical, showsIndicators: false) {
                VStack(spacing: 10) {
                    if grouped {
                        if width >= 450 {
                            HStack(alignment: .top, spacing: 8) { progressGroups(tasks, project: project) }
                        } else {
                            VStack(spacing: 10) { progressGroups(tasks, project: project) }
                        }
                    } else {
                        ForEach(tasks) { task in taskCard(task) }
                    }

                    if !grouped && tasks.isEmpty && addingColumn != config.kind {
                        VStack(spacing: 5) {
                            Text("拖放卡片到此列")
                                .font(.system(size: 11.5))
                                .foregroundStyle(DS.inkTertiary)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 28)
                        .background(
                            RoundedRectangle(cornerRadius: DS.radiusMedium, style: .continuous)
                                .strokeBorder(style: StrokeStyle(lineWidth: 1, dash: [4, 4]))
                                .foregroundStyle(isDropTarget ? columnAccent(config.kind) : DS.borderSubtle)
                        )
                    }
                }
                .padding(.vertical, 2)
            }
        }
        .padding(12)
        .frame(width: width)
        .frame(maxHeight: .infinity, alignment: .top)
        .background(
            RoundedRectangle(cornerRadius: DS.radiusLarge, style: .continuous)
                .fill(isDropTarget ? columnAccent(config.kind).opacity(0.08) : DS.surfaceMuted.opacity(0.82))
        )
        .overlay(
            RoundedRectangle(cornerRadius: DS.radiusLarge, style: .continuous)
                .strokeBorder(isDropTarget ? columnAccent(config.kind).opacity(0.55) : DS.borderSubtle, lineWidth: isDropTarget ? 1.8 : 1)
        )
        .animation(DS.springSnappy, value: isDropTarget)
        if grouped {
            column
        } else {
            column.dropDestination(for: String.self) { items, _ in
                dropTask(items, projectId: project.id, column: config.kind)
            } isTargeted: { targeted in
                draggedOverColumn = targeted ? config.kind : (draggedOverColumn == config.kind ? nil : draggedOverColumn)
            }
        }
    }

    private func dropTask(_ items: [String], projectId: UUID, column: TaskColumnKind, waiting: Bool? = nil) -> Bool {
        guard let item = items.first, let id = UUID(uuidString: item),
              let task = store.task(for: id), task.projectId == projectId, !task.isDeleted else { return false }
        store.moveTask(id, to: column, isWaiting: waiting)
        return true
    }

    private func progressGroups(_ tasks: [TaskCard], project: Project) -> some View {
        ForEach([false, true], id: \.self) { waiting in
            let members = tasks.filter { $0.isWaiting == waiting }
            let color = waiting ? DS.warmAmber : DS.accent
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 5) {
                    Label(waiting ? "等待中" : "正常推进", systemImage: waiting ? "clock" : "arrow.right")
                    Text("\(members.count)").monospacedDigit()
                }
                .font(.system(size: 11.5, weight: .semibold))
                .foregroundStyle(color)
                ForEach(members) { task in taskCard(task) }
                if members.isEmpty {
                    Text("拖到这里")
                        .font(.system(size: 11.5))
                        .foregroundStyle(DS.inkSecondary)
                        .frame(maxWidth: .infinity, minHeight: 40)
                }
            }
            .padding(8)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(color.opacity(targetedWaitingGroup == waiting ? 0.14 : 0.04),
                        in: RoundedRectangle(cornerRadius: 10))
            .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(color.opacity(0.18)).allowsHitTesting(false))
            .contentShape(Rectangle())
            .dropDestination(for: String.self) { items, _ in
                dropTask(items, projectId: project.id, column: .inProgress, waiting: waiting)
            } isTargeted: { over in
                if over { targetedWaitingGroup = waiting }
                else if targetedWaitingGroup == waiting { targetedWaitingGroup = nil }
            }
        }
    }

    private func taskCard(_ task: TaskCard) -> some View {
        KanbanTaskCard(
            task: task,
            isSelected: store.selectedTaskId == task.id,
            showWaitingPrompt: store.waitingPromptTaskId == task.id,
            columnConfigs: store.settings.kanbanColumns,
            morningHour: store.settings.morningHour,
            onSelect: {
                withAnimation(DS.springFluid) {
                    store.selectedTaskId = task.id
                }
            },
            onMove: { target in
                store.moveTask(task.id, to: target)
            },
            onQuickSetFollowUp: { date in
                store.setTaskFollowUp(task.id, date: date, note: date == nil ? "暂不设置跟进日期" : "为等待中的任务设置跟进日期")
            },
            onDismissWaitingPrompt: {
                withAnimation(DS.springSnappy) { store.waitingPromptTaskId = nil }
            }
        )
        .draggable(task.id.uuidString)
    }

    private func commitAddTask(project: Project, column: TaskColumnKind) {
        if store.addTask(projectId: project.id, title: newTaskTitle, column: column) != nil {
            withAnimation(DS.springSnappy) {
                newTaskTitle = ""
                addingColumn = nil
            }
        }
    }

    private func columnAccent(_ kind: TaskColumnKind) -> Color {
        switch kind {
        case .todo: return DS.inkSecondary
        case .inProgress: return DS.accent
        case .done: return DS.sage
        }
    }
}

// MARK: - Kanban Card Component

private struct KanbanTaskCard: View {
    @EnvironmentObject var store: AppStore
    let task: TaskCard
    let isSelected: Bool
    let showWaitingPrompt: Bool
    let columnConfigs: [KanbanColumnConfig]
    let morningHour: Int
    let onSelect: () -> Void
    let onMove: (TaskColumnKind) -> Void
    let onQuickSetFollowUp: (Date?) -> Void
    let onDismissWaitingPrompt: () -> Void

    @State private var isHovered = false

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack(alignment: .top, spacing: 6) {
                Text(task.title)
                    .font(.system(size: 13.5, weight: .semibold))
                    .foregroundStyle(task.column == .done ? DS.inkTertiary : DS.inkPrimary)
                    .strikethrough(task.column == .done, color: DS.inkTertiary)
                    .lineSpacing(2.5)
                    .fixedSize(horizontal: false, vertical: true)

                Spacer(minLength: 4)

                if task.column == .inProgress && store.settings.taskProgressStyle == .pauseResume {
                    TaskProgressControl(task: task, style: .pauseResume)
                }
                // Quick Status Menu on hover
                Menu {
                    ForEach(columnConfigs) { col in
                        Button {
                            onMove(col.kind)
                        } label: {
                            Label(col.title, systemImage: col.kind.systemImage)
                        }
                    }
                } label: {
                    Image(systemName: "arrow.left.arrow.right")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(DS.inkTertiary)
                        .frame(width: 22, height: 22)
                        .background(Circle().fill(DS.surfaceMuted))
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .frame(width: 22, height: 22)
                .opacity(isHovered || isSelected ? 1 : 0)
            }

            if task.column == .inProgress {
                switch store.settings.taskProgressStyle {
                case .chip, .segmented:
                    TaskProgressControl(task: task, style: store.settings.taskProgressStyle)
                case .pauseResume:
                    Label(task.isWaiting ? "等待中" : "正常推进", systemImage: task.isWaiting ? "clock" : "arrow.right")
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(task.isWaiting ? DS.warmAmber : DS.accent)
                case .grouped:
                    EmptyView()
                }
            }

            if !task.waitingReason.isEmpty && task.isWaiting {
                Text(task.waitingReason)
                    .font(.system(size: 11.5))
                    .foregroundStyle(DS.warmAmber)
                    .lineLimit(2)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 5)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(RoundedRectangle(cornerRadius: 7).fill(DS.warmAmberSoft.opacity(0.65)))
            } else if let latest = task.latestNote {
                Text(latest)
                    .font(.system(size: 11.5))
                    .foregroundStyle(DS.inkSecondary)
                    .lineLimit(2)
            }

            HStack(spacing: 6) {
                if let date = task.followUpDate, task.column != .done {
                    FollowUpChip(date: date, compact: true)
                }
                Spacer()
                HStack(spacing: 3) {
                    Image(systemName: "clock.arrow.circlepath")
                        .font(.system(size: 9.5))
                    Text("\(task.timeline.count)")
                        .font(.system(size: 10.5, weight: .medium))
                        .monospacedDigit()
                }
                .foregroundStyle(DS.inkTertiary)
            }

            // PRD §4 Signature UX: Waiting Anti-Loss Quick Follow-up Suggestion
            if task.isWaiting && showWaitingPrompt {
                VStack(alignment: .leading, spacing: 7) {
                    HStack(spacing: 5) {
                        Image(systemName: "bell.badge.fill")
                            .font(.system(size: 10.5))
                            .foregroundStyle(DS.warmAmber)
                        Text("防失联建议：约个日期再看一眼？")
                            .font(.system(size: 11, weight: .bold))
                            .foregroundStyle(DS.warmAmber)
                    }
                    HStack(spacing: 5) {
                        waitingDateBtn("3 天后") {
                            onQuickSetFollowUp(DateHelper.daysFromNow(3, hour: morningHour))
                        }
                        waitingDateBtn("周五") {
                            onQuickSetFollowUp(DateHelper.nextFriday(hour: morningHour))
                        }
                        waitingDateBtn("下周一") {
                            onQuickSetFollowUp(DateHelper.nextMonday(hour: morningHour))
                        }
                        Spacer()
                        Button("暂不") { onDismissWaitingPrompt() }
                            .font(.system(size: 10.5))
                            .foregroundStyle(DS.inkTertiary)
                            .buttonStyle(.plain)
                    }
                }
                .padding(9)
                .background(RoundedRectangle(cornerRadius: 9).fill(DS.warmAmberSoft))
                .overlay(RoundedRectangle(cornerRadius: 9).strokeBorder(DS.warmAmberBorder, lineWidth: 1))
                .transition(.move(edge: .top).combined(with: .opacity))
            }
        }
        .padding(12)
        .craftCard(cornerRadius: DS.radiusMedium, isHovered: isHovered, isHighlighted: isSelected)
        .contentShape(RoundedRectangle(cornerRadius: DS.radiusMedium))
        .pointingHand()
        .overlay(alignment: .leading) {
            if task.column == .inProgress && store.settings.taskProgressStyle == .pauseResume {
                Capsule().fill(task.isWaiting ? DS.warmAmber : DS.accent)
                    .frame(width: 3).padding(.vertical, 10).allowsHitTesting(false)
            }
        }
        .contextMenu {
            if task.column == .inProgress {
                Button(task.isWaiting ? "恢复正常推进" : "设为等待中") { store.setTaskWaiting(task.id, !task.isWaiting) }
            }
        }
        .onTapGesture(perform: onSelect)
        .onHover { isHovered = $0 }
    }

    private func waitingDateBtn(_ title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 10.5, weight: .semibold))
                .foregroundStyle(DS.inkPrimary)
                .padding(.horizontal, 7)
                .padding(.vertical, 3.5)
                .background(RoundedRectangle(cornerRadius: 6).fill(DS.surfaceElevated))
        }
        .buttonStyle(TactileButtonStyle())
    }
}

private struct TaskProgressControl: View {
    @EnvironmentObject var store: AppStore
    let task: TaskCard
    let style: TaskProgressStyle

    private var status: String { task.isWaiting ? "等待中" : "正常推进" }
    private var action: String { task.isWaiting ? "恢复正常推进" : "设为等待中" }
    private var color: Color { task.isWaiting ? DS.warmAmber : DS.accent }

    var body: some View {
        switch style {
        case .chip:
            Button { store.setTaskWaiting(task.id, !task.isWaiting) } label: {
                HStack(spacing: 5) {
                    Circle().fill(color).frame(width: 6, height: 6)
                    Text(status).font(.system(size: 12, weight: .medium))
                }
                .padding(.horizontal, 9).padding(.vertical, 4)
                .foregroundStyle(color).background(color.opacity(0.09), in: Capsule())
            }
            .buttonStyle(.plain)
            .help(action)
        case .pauseResume:
            Button { store.setTaskWaiting(task.id, !task.isWaiting) } label: {
                Image(systemName: task.isWaiting ? "play.circle" : "pause.circle")
                    .font(.system(size: 19)).foregroundStyle(color)
                    .frame(width: 25, height: 24)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(action)
            .help(action)
        case .segmented, .grouped:
            HStack(spacing: 1) {
                ForEach([false, true], id: \.self) { waiting in
                    let selected = task.isWaiting == waiting
                    Button { store.setTaskWaiting(task.id, waiting) } label: {
                        Text(waiting ? "等待中" : "正常推进")
                            .font(.system(size: 12, weight: selected ? .semibold : .regular))
                            .foregroundStyle(selected ? color : DS.inkSecondary)
                            .padding(.horizontal, 9).padding(.vertical, 4)
                            .background(selected ? DS.surface : .clear, in: RoundedRectangle(cornerRadius: 6))
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(selected ? .isSelected : [])
                }
            }
            .padding(2).background(DS.surfaceMuted, in: RoundedRectangle(cornerRadius: 8))
        }
    }
}

// MARK: - Task Detail & Unified Timeline Inspector Drawer

private struct TaskInspectorDrawer: View {
    @EnvironmentObject var store: AppStore

    let task: TaskCard
    let project: Project
    let onClose: () -> Void

    @State private var titleDraft: String = ""
    @State private var waitingReasonDraft: String = ""
    @State private var newTimelineNote: String = ""
    @State private var showDatePopover: Bool = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            // Top bar
            HStack {
                ProjectBadge(project: project)
                Spacer()
                Button {
                    store.softDeleteTask(task.id)
                } label: {
                    Image(systemName: "trash")
                        .font(.system(size: 12))
                        .foregroundStyle(DS.inkTertiary)
                }
                .buttonStyle(.plain)
                .help("移入最近删除")

                Button(action: onClose) {
                    Image(systemName: "xmark")
                        .font(.system(size: 11, weight: .bold))
                        .foregroundStyle(DS.inkSecondary)
                        .frame(width: 24, height: 24)
                        .background(Circle().fill(DS.surfaceMuted))
                }
                .buttonStyle(.plain)
            }
            .padding(16)

            Divider()

            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    // Editable Title
                    TextField("任务标题", text: $titleDraft)
                        .textFieldStyle(.plain)
                        .font(.system(size: 17, weight: .bold))
                        .foregroundStyle(DS.inkPrimary)
                        .onSubmit { store.updateTaskTitle(task.id, title: titleDraft) }

                    // Status Switcher
                    VStack(alignment: .leading, spacing: 7) {
                        Text("当前阶段")
                            .font(.system(size: 11.5, weight: .semibold))
                            .foregroundStyle(DS.inkTertiary)
                        HStack(spacing: 6) {
                            ForEach(store.settings.kanbanColumns) { col in
                                let active = task.column == col.kind
                                Button {
                                    store.moveTask(task.id, to: col.kind)
                                } label: {
                                    Text(col.title)
                                        .font(.system(size: 11.5, weight: active ? .semibold : .medium))
                                        .foregroundStyle(active ? .white : DS.inkSecondary)
                                        .padding(.horizontal, 10)
                                        .padding(.vertical, 5.5)
                                        .background(
                                            Capsule().fill(active ? statusColor(col.kind) : DS.surfaceMuted)
                                        )
                                }
                                .buttonStyle(TactileButtonStyle())
                            }
                        }
                    }

                    if task.column == .inProgress {
                        TaskProgressControl(task: task, style: store.settings.taskProgressStyle)
                    }

                    // Follow-Up Date
                    VStack(alignment: .leading, spacing: 7) {
                        Text("下次跟进日期")
                            .font(.system(size: 11.5, weight: .semibold))
                            .foregroundStyle(DS.inkTertiary)

                        HStack(spacing: 8) {
                            if let date = task.followUpDate {
                                FollowUpChip(date: date)
                            } else {
                                Text("未设置跟进提醒")
                                    .font(.system(size: 12.5))
                                    .foregroundStyle(DS.inkTertiary)
                            }
                            Spacer()
                            Button(task.followUpDate == nil ? "约定日期" : "改约") {
                                showDatePopover = true
                            }
                            .buttonStyle(PillActionButtonStyle(foreground: DS.warmAmber, background: DS.warmAmberSoft, border: DS.warmAmberBorder))
                            .popover(isPresented: $showDatePopover, arrowEdge: .bottom) {
                                FollowUpPopoverContent(
                                    currentDate: task.followUpDate,
                                    morningHour: store.settings.morningHour
                                ) { date, note in
                                    store.setTaskFollowUp(task.id, date: date, note: note)
                                    showDatePopover = false
                                }
                            }
                        }
                    }

                    // Waiting Reason
                    if task.isWaiting {
                        VStack(alignment: .leading, spacing: 6) {
                            Text("等待说明")
                                .font(.system(size: 11.5, weight: .semibold))
                                .foregroundStyle(DS.warmAmber)
                            TextField("例如：已提交资料，等待微信官方审核…", text: $waitingReasonDraft)
                                .textFieldStyle(.plain)
                                .font(.system(size: 12.5))
                                .padding(10)
                                .background(RoundedRectangle(cornerRadius: 9).fill(DS.warmAmberSoft.opacity(0.55)))
                                .overlay(RoundedRectangle(cornerRadius: 9).strokeBorder(DS.warmAmberBorder, lineWidth: 1))
                                .onSubmit { store.updateTaskWaitingReason(task.id, reason: waitingReasonDraft) }
                        }
                        .transition(.opacity.combined(with: .move(edge: .top)))
                    }

                    Divider()

                    // Unified Timeline (Status Changes + Handwritten Notes)
                    VStack(alignment: .leading, spacing: 12) {
                        HStack {
                            Text("进展时间线")
                                .font(.system(size: 12.5, weight: .bold))
                                .foregroundStyle(DS.inkPrimary)
                            Spacer()
                            Text("状态变动与手写记录统一留痕")
                                .font(.system(size: 11))
                                .foregroundStyle(DS.inkTertiary)
                        }

                        VStack(alignment: .leading, spacing: 0) {
                            ForEach(Array(task.timeline.enumerated()), id: \.element.id) { index, entry in
                                HStack(alignment: .top, spacing: 11) {
                                    VStack(spacing: 0) {
                                        Circle()
                                            .fill(timelineDotColor(entry.kind))
                                            .frame(width: 8, height: 8)
                                            .padding(.top, 5)
                                        if index < task.timeline.count - 1 {
                                            Rectangle()
                                                .fill(DS.borderSubtle)
                                                .frame(width: 1.5)
                                                .frame(minHeight: 28)
                                        }
                                    }

                                    VStack(alignment: .leading, spacing: 3) {
                                        HStack(spacing: 6) {
                                            Text(DateHelper.fullDateTime(entry.timestamp))
                                                .font(.system(size: 10.5, weight: .medium))
                                                .monospacedDigit()
                                                .foregroundStyle(DS.inkTertiary)
                                            if entry.kind == .aiAction {
                                                Text("AI 副驾")
                                                    .font(.system(size: 9.5, weight: .bold))
                                                    .foregroundStyle(DS.aiIris)
                                                    .padding(.horizontal, 5)
                                                    .padding(.vertical, 1)
                                                    .background(Capsule().fill(DS.aiSoft))
                                            }
                                        }
                                        Text(entry.content)
                                            .font(.system(size: 12.5))
                                            .foregroundStyle(DS.inkPrimary)
                                            .lineSpacing(3)
                                        if let detail = entry.detail, !detail.isEmpty {
                                            Text(detail)
                                                .font(.system(size: 11))
                                                .foregroundStyle(DS.inkSecondary)
                                        }
                                    }
                                    .padding(.bottom, 14)
                                }
                            }
                        }
                    }
                }
                .padding(18)
            }

            Divider()

            // Quick Log Entry Composer
            HStack(spacing: 8) {
                TextField("记录一条新进展或审核反馈，回车追加…", text: $newTimelineNote)
                    .textFieldStyle(.plain)
                    .font(.system(size: 12.5))
                    .onSubmit(appendNote)
                Button("记录", action: appendNote)
                    .buttonStyle(PillActionButtonStyle(foreground: .white, background: DS.inkPrimary, border: .clear))
                    .disabled(newTimelineNote.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
            .padding(12)
            .background(DS.surfaceMuted.opacity(0.65))
        }
        .background(DS.surface)
        .overlay(alignment: .leading) {
            Rectangle().fill(DS.borderSubtle).frame(width: 1)
        }
        .onAppear { sync() }
        .onChange(of: task.id) { _, _ in sync() }
        .onChange(of: titleDraft) { _, newVal in
            if newVal != task.title { store.updateTaskTitle(task.id, title: newVal) }
        }
        .onChange(of: waitingReasonDraft) { _, newVal in
            if newVal != task.waitingReason { store.updateTaskWaitingReason(task.id, reason: newVal) }
        }
    }

    private func sync() {
        titleDraft = task.title
        waitingReasonDraft = task.waitingReason
        newTimelineNote = ""
    }

    private func appendNote() {
        store.appendTaskNote(task.id, note: newTimelineNote)
        newTimelineNote = ""
    }

    private func statusColor(_ kind: TaskColumnKind) -> Color {
        switch kind {
        case .todo: return DS.inkSecondary
        case .inProgress: return DS.accent
        case .done: return DS.sage
        }
    }

    private func timelineDotColor(_ kind: TimelineEntryKind) -> Color {
        switch kind {
        case .note: return DS.accent
        case .statusChange: return DS.sage
        case .followUpChange: return DS.warmAmber
        case .created: return DS.inkTertiary
        case .aiAction: return DS.aiIris
        }
    }
}
