import SwiftUI

struct IdeasView: View {
    @EnvironmentObject var store: AppStore
    @EnvironmentObject var ai: AIEngine

    enum IdeaFilter: String, CaseIterable, Identifiable {
        case unconverted = "尚未转为项目"
        case all = "全部想法"
        case converted = "已启动项目"
        var id: String { rawValue }
    }

    @State private var filter: IdeaFilter = .unconverted
    @State private var quickText: String = ""
    @State private var randomSpotlightIdea: Idea? = nil
    @State private var shuffleRotation: Double = 0
    @Namespace private var filterNS

    private var filteredIdeas: [Idea] {
        switch filter {
        case .unconverted: return store.unconvertedIdeas
        case .all: return store.activeIdeas
        case .converted: return store.activeIdeas.filter(\.isConverted)
        }
    }

    private var selectedIdea: Idea? {
        guard let id = store.selectedIdeaId else { return nil }
        return store.activeIdeas.first(where: { $0.id == id })
    }

    var body: some View {
        ZStack {
            HStack(spacing: 0) {
                // Main Ideas List & Grid
                ScrollView {
                    VStack(alignment: .leading, spacing: 20) {
                        topHeader

                        // Instant local capture strip
                        HStack(spacing: 10) {
                            Image(systemName: "plus.circle.fill")
                                .font(.system(size: 17))
                                .foregroundStyle(DS.warmAmber)
                            TextField("记录一个新想法，标题和细节可以以后再补…", text: $quickText)
                                .textFieldStyle(.plain)
                                .font(.system(size: 14))
                                .onSubmit(addIdea)
                            Button("保存想法", action: addIdea)
                                .buttonStyle(PillActionButtonStyle(foreground: .white, background: DS.inkPrimary, border: .clear))
                                .disabled(quickText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                        }
                        .padding(.horizontal, 14)
                        .padding(.vertical, 11)
                        .craftCard(cornerRadius: DS.radiusLarge)

                        // Cards Grid
                        if filteredIdeas.isEmpty {
                            emptyState
                        } else {
                            LazyVGrid(columns: [GridItem(.adaptive(minimum: 220), spacing: 12)], spacing: 12) {
                                ForEach(filteredIdeas) { idea in
                                    IdeaGridCard(
                                        idea: idea,
                                        isSelected: store.selectedIdeaId == idea.id,
                                        docCount: store.documents(for: idea).count,
                                        aiEnabled: store.settings.aiEnabled,
                                        onSelect: {
                                            withAnimation(DS.springFluid) {
                                                store.selectedIdeaId = idea.id
                                            }
                                        },
                                        onBrainstorm: {
                                            ai.startBrainstormForIdea(idea, store: store)
                                        },
                                        onConvert: {
                                            _ = store.convertIdeaToProject(idea.id)
                                        },
                                        onJumpProject: {
                                            if let pid = idea.convertedProjectId {
                                                withAnimation(DS.springFluid) {
                                                    store.selectedDestination = .project(pid)
                                                }
                                            }
                                        }
                                    )
                                }
                            }
                        }
                    }
                    .padding(.horizontal, 22)
                    .padding(.top, 26)
                    .padding(.bottom, 64)
                }
                .background(DS.canvas)

                // Slide-over Detail Drawer
                if let idea = selectedIdea {
                    IdeaDetailDrawer(
                        idea: idea,
                        onClose: {
                            withAnimation(DS.springFluid) {
                                store.selectedIdeaId = nil
                            }
                        }
                    )
                    .frame(width: 320)
                    .transition(.move(edge: .trailing).combined(with: .opacity))
                }
            }

            // 「随机翻看」 Spotlight Card Overlay (PRD §3.5)
            if let spotlight = randomSpotlightIdea {
                randomRediscoverModal(spotlight)
                    .transition(.opacity.combined(with: .scale(scale: 0.95)))
            }
        }
        .animation(DS.springFluid, value: store.selectedIdeaId)
        .animation(DS.springFluid, value: randomSpotlightIdea?.id)
    }

    private var topHeader: some View {
        HStack(alignment: .center) {
            VStack(alignment: .leading, spacing: 4) {
                Text("想法库")
                    .font(.system(size: 24, weight: .bold))
                    .foregroundStyle(DS.inkPrimary)
                Text("先随手记下来，按自己的节奏慢慢展开或启动为项目")
                    .font(.system(size: 12.5))
                    .foregroundStyle(DS.inkSecondary)
            }

            Spacer()

            // Filter Segmented Control
            HStack(spacing: 3) {
                ForEach(IdeaFilter.allCases) { item in
                    Button {
                        withAnimation(DS.springSnappy) { filter = item }
                    } label: {
                        Text(item.rawValue)
                            .font(.system(size: 12, weight: filter == item ? .semibold : .medium))
                            .foregroundStyle(filter == item ? DS.inkPrimary : DS.inkSecondary)
                            .padding(.horizontal, 11)
                            .padding(.vertical, 6)
                            .background {
                                if filter == item {
                                    Capsule(style: .continuous)
                                        .fill(DS.surfaceElevated)
                                        .shadow(color: Color.black.opacity(0.06), radius: 3, y: 1)
                                        .matchedGeometryEffect(id: "idea-filter-pill", in: filterNS)
                                }
                            }
                    }
                    .buttonStyle(.plain)
                    .pointingHand()
                }
            }
            .padding(3)
            .background(Capsule().fill(DS.surfaceMuted))

            // Random Rediscover Button (PRD §3.5)
            Button {
                pickRandomIdea()
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "shuffle")
                        .font(.system(size: 12, weight: .semibold))
                        .rotationEffect(.degrees(shuffleRotation))
                    Text("随机翻看")
                        .font(.system(size: 12.5, weight: .semibold))
                }
                .foregroundStyle(DS.warmAmber)
                .padding(.horizontal, 12)
                .padding(.vertical, 7)
                .background(Capsule().fill(DS.warmAmberSoft))
                .overlay(Capsule().strokeBorder(DS.warmAmberBorder, lineWidth: 1))
            }
            .buttonStyle(TactileButtonStyle())
            .disabled(store.unconvertedIdeas.isEmpty)
        }
    }

    private var emptyState: some View {
        VStack(spacing: 10) {
            Image(systemName: "sparkles")
                .font(.system(size: 28))
                .foregroundStyle(DS.inkTertiary)
            Text("这个分类下暂时没有想法")
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(DS.inkPrimary)
            Text("在上方输入框记一句话，立刻零延迟保存在本地。")
                .font(.system(size: 12.5))
                .foregroundStyle(DS.inkSecondary)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 64)
        .craftCard(cornerRadius: DS.radiusLarge)
    }

    private func randomRediscoverModal(_ idea: Idea) -> some View {
        ZStack {
            Color.black.opacity(0.28)
                .ignoresSafeArea()
                .onTapGesture {
                    withAnimation(DS.springSnappy) { randomSpotlightIdea = nil }
                }

            VStack(alignment: .leading, spacing: 18) {
                HStack {
                    Label("随机翻看 · 唤醒沉睡灵感", systemImage: "sparkle.magnifyingglass")
                        .font(.system(size: 12.5, weight: .bold))
                        .foregroundStyle(DS.warmAmber)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 4.5)
                        .background(Capsule().fill(DS.warmAmberSoft))
                    Spacer()
                    Button {
                        withAnimation(DS.springSnappy) { randomSpotlightIdea = nil }
                    } label: {
                        Image(systemName: "xmark")
                            .font(.system(size: 11, weight: .bold))
                            .foregroundStyle(DS.inkSecondary)
                            .frame(width: 26, height: 26)
                            .background(Circle().fill(DS.surfaceMuted))
                    }
                    .buttonStyle(.plain)
                }

                Text(idea.content)
                    .font(.system(size: 19, weight: .bold))
                    .foregroundStyle(DS.inkPrimary)
                    .lineSpacing(4)

                if !idea.notes.isEmpty {
                    Text(idea.notes)
                        .font(.system(size: 13.5))
                        .foregroundStyle(DS.inkSecondary)
                        .lineSpacing(5)
                }

                HStack(spacing: 8) {
                    Text("记录于 \(DateHelper.fullDateWithWeekday(idea.createdAt))")
                        .font(.system(size: 11.5))
                        .foregroundStyle(DS.inkTertiary)
                    ForEach(idea.tags, id: \.self) { tag in
                        Text("#\(tag)")
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(DS.accent)
                            .padding(.horizontal, 7)
                            .padding(.vertical, 2)
                            .background(Capsule().fill(DS.accentSoft))
                    }
                }

                Divider()

                HStack(spacing: 10) {
                    Button {
                        pickRandomIdea(excluding: idea.id)
                    } label: {
                        Label("换一条翻看", systemImage: "shuffle")
                    }
                    .buttonStyle(PillActionButtonStyle())

                    if store.settings.aiEnabled {
                        Button {
                            randomSpotlightIdea = nil
                            ai.startBrainstormForIdea(idea, store: store)
                        } label: {
                            Label("一起想想", systemImage: "sparkles")
                        }
                        .buttonStyle(PillActionButtonStyle(foreground: DS.aiIris, background: DS.aiSoft, border: DS.aiIris.opacity(0.25)))
                    }

                    Spacer()

                    Button {
                        randomSpotlightIdea = nil
                        _ = store.convertIdeaToProject(idea.id)
                    } label: {
                        Label("现在开始做", systemImage: "play.fill")
                    }
                    .buttonStyle(PillActionButtonStyle(foreground: .white, background: DS.accent, border: .clear))
                }
            }
            .padding(24)
            .frame(width: 490)
            .craftCard(cornerRadius: DS.radiusXL, fill: DS.surfaceElevated)
            .shadow(color: Color.black.opacity(0.18), radius: 36, y: 16)
        }
    }

    private func addIdea() {
        _ = store.addQuickIdea(quickText)
        quickText = ""
    }

    private func pickRandomIdea(excluding excludedId: UUID? = nil) {
        let pool = store.unconvertedIdeas.filter { $0.id != excludedId }
        let candidate = pool.randomElement() ?? store.unconvertedIdeas.randomElement()
        withAnimation(DS.springBouncy) {
            shuffleRotation += 180
            randomSpotlightIdea = candidate
        }
    }
}

// MARK: - Idea Grid Card

private struct IdeaGridCard: View {
    let idea: Idea
    let isSelected: Bool
    let docCount: Int
    let aiEnabled: Bool
    let onSelect: () -> Void
    let onBrainstorm: () -> Void
    let onConvert: () -> Void
    let onJumpProject: () -> Void

    @State private var isHovered = false

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top) {
                Text(DateHelper.shortDate(idea.createdAt))
                    .font(.system(size: 11, weight: .medium))
                    .monospacedDigit()
                    .foregroundStyle(DS.inkTertiary)
                Spacer()
                if idea.isConverted {
                    Label("已转为项目", systemImage: "checkmark.seal.fill")
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(DS.sage)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 2.5)
                        .background(Capsule().fill(DS.sageSoft))
                } else if docCount > 0 {
                    Label("\(docCount) 文档", systemImage: "doc.text")
                        .font(.system(size: 10.5))
                        .foregroundStyle(DS.inkSecondary)
                }
            }

            Text(idea.content)
                .font(.system(size: 14.5, weight: .semibold))
                .foregroundStyle(DS.inkPrimary)
                .lineSpacing(3.5)
                .fixedSize(horizontal: false, vertical: true)

            if !idea.notes.isEmpty {
                Text(idea.notes)
                    .font(.system(size: 12.5))
                    .foregroundStyle(DS.inkSecondary)
                    .lineLimit(3)
                    .lineSpacing(3)
            }

            if !idea.tags.isEmpty {
                HStack(spacing: 5) {
                    ForEach(idea.tags, id: \.self) { tag in
                        Text("#\(tag)")
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(DS.inkSecondary)
                            .padding(.horizontal, 7)
                            .padding(.vertical, 2.5)
                            .background(Capsule().fill(DS.surfaceMuted))
                    }
                }
            }

            Spacer(minLength: 4)

            HStack(spacing: 7) {
                if idea.isConverted {
                    Button(action: onJumpProject) {
                        Label("进入项目看板", systemImage: "arrow.right")
                    }
                    .buttonStyle(PillActionButtonStyle(foreground: DS.accent, background: DS.accentSoft, border: DS.accent.opacity(0.25)))
                } else {
                    if aiEnabled {
                        Button(action: onBrainstorm) {
                            Label("一起想想", systemImage: "sparkles")
                        }
                        .buttonStyle(PillActionButtonStyle(foreground: DS.aiIris, background: DS.aiSoft, border: DS.aiIris.opacity(0.22)))
                    }
                    Button(action: onConvert) {
                        Label("开始做", systemImage: "play.fill")
                    }
                    .buttonStyle(PillActionButtonStyle(foreground: DS.accent, background: DS.accentSoft, border: DS.accent.opacity(0.22)))
                }
                Spacer()
            }
        }
        .padding(16)
        .frame(minHeight: 168, alignment: .topLeading)
        .craftCard(cornerRadius: DS.radiusLarge, isHovered: isHovered, isHighlighted: isSelected)
        .contentShape(RoundedRectangle(cornerRadius: DS.radiusLarge))
        .pointingHand()
        .onTapGesture(perform: onSelect)
        .onHover { isHovered = $0 }
    }
}

// MARK: - Idea Detail Drawer

private struct IdeaDetailDrawer: View {
    @EnvironmentObject var store: AppStore
    @EnvironmentObject var ai: AIEngine

    let idea: Idea
    let onClose: () -> Void

    @State private var content: String = ""
    @State private var notes: String = ""
    @State private var newTag: String = ""
    @State private var firstStep: String = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            // Drawer Header
            HStack {
                Label("展开想法", systemImage: "lightbulb.fill")
                    .font(.system(size: 13.5, weight: .bold))
                    .foregroundStyle(DS.warmAmber)
                Spacer()
                Button(role: .destructive) {
                    store.softDeleteIdea(idea.id)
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
                VStack(alignment: .leading, spacing: 16) {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("核心想法")
                            .font(.system(size: 11.5, weight: .semibold))
                            .foregroundStyle(DS.inkTertiary)
                        TextEditor(text: $content)
                            .font(.system(size: 15, weight: .semibold))
                            .scrollContentBackground(.hidden)
                            .frame(minHeight: 58)
                            .padding(10)
                            .background(RoundedRectangle(cornerRadius: 10).fill(DS.canvas))
                            .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(DS.borderSubtle, lineWidth: 1))
                    }

                    VStack(alignment: .leading, spacing: 6) {
                        Text("补充细节与链接")
                            .font(.system(size: 11.5, weight: .semibold))
                            .foregroundStyle(DS.inkTertiary)
                        TextEditor(text: $notes)
                            .font(.system(size: 13))
                            .scrollContentBackground(.hidden)
                            .frame(minHeight: 110)
                            .padding(10)
                            .background(RoundedRectangle(cornerRadius: 10).fill(DS.canvas))
                            .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(DS.borderSubtle, lineWidth: 1))
                    }

                    // Tags
                    VStack(alignment: .leading, spacing: 8) {
                        Text("标签")
                            .font(.system(size: 11.5, weight: .semibold))
                            .foregroundStyle(DS.inkTertiary)
                        HStack(spacing: 6) {
                            ForEach(idea.tags, id: \.self) { tag in
                                HStack(spacing: 4) {
                                    Text("#\(tag)")
                                    Button {
                                        var updated = idea
                                        updated.tags.removeAll { $0 == tag }
                                        store.updateIdea(updated)
                                    } label: {
                                        Image(systemName: "xmark").font(.system(size: 8.5, weight: .bold))
                                    }
                                    .buttonStyle(.plain)
                                }
                                .font(.system(size: 11.5, weight: .medium))
                                .foregroundStyle(DS.inkPrimary)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 4)
                                .background(Capsule().fill(DS.surfaceMuted))
                            }
                        }
                        HStack {
                            TextField("添加标签后回车…", text: $newTag)
                                .textFieldStyle(.plain)
                                .font(.system(size: 12.5))
                                .padding(.horizontal, 10)
                                .padding(.vertical, 6)
                                .background(RoundedRectangle(cornerRadius: 8).fill(DS.surfaceMuted))
                                .onSubmit {
                                    let t = newTag.trimmingCharacters(in: .whitespacesAndNewlines)
                                    guard !t.isEmpty else { return }
                                    var updated = idea
                                    if !updated.tags.contains(t) { updated.tags.append(t) }
                                    store.updateIdea(updated)
                                    newTag = ""
                                }
                        }
                    }

                    // Linked Docs
                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            Text("关联文档（单一数据源）")
                                .font(.system(size: 11.5, weight: .semibold))
                                .foregroundStyle(DS.inkTertiary)
                            Spacer()
                            Button("+ 新建草案") {
                                let doc = store.createDocument(
                                    title: String(idea.content.prefix(14)) + " · 草案",
                                    content: "# \(idea.content)\n\n\(idea.notes)\n",
                                    linkToIdeaId: idea.id
                                )
                                store.selectedDocumentId = doc.id
                                store.selectedDestination = .documents
                            }
                            .font(.system(size: 11.5, weight: .medium))
                            .foregroundStyle(DS.accent)
                            .buttonStyle(.plain)
                        }

                        let docs = store.documents(for: idea)
                        if docs.isEmpty {
                            Text("暂未关联 Markdown 文档，转为项目后关联也会自动带过去。")
                                .font(.system(size: 12))
                                .foregroundStyle(DS.inkTertiary)
                        } else {
                            ForEach(docs) { doc in
                                Button {
                                    store.selectedDocumentId = doc.id
                                    store.selectedDestination = .documents
                                } label: {
                                    HStack {
                                        Image(systemName: "doc.text.fill").foregroundStyle(DS.accent)
                                        Text(doc.title).font(.system(size: 12.5, weight: .medium))
                                        Spacer()
                                        Image(systemName: "arrow.up.right").font(.system(size: 10)).foregroundStyle(DS.inkTertiary)
                                    }
                                    .padding(9)
                                    .background(RoundedRectangle(cornerRadius: 9).fill(DS.surfaceMuted))
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }

                    // Convert to Project Box
                    if !idea.isConverted {
                        VStack(alignment: .leading, spacing: 10) {
                            Text("准备好启动为项目了吗？")
                                .font(.system(size: 12.5, weight: .bold))
                                .foregroundStyle(DS.inkPrimary)
                            TextField("可选：写下你的第一步任务（如：注册小程序）", text: $firstStep)
                                .textFieldStyle(.plain)
                                .font(.system(size: 12.5))
                                .padding(.horizontal, 10)
                                .padding(.vertical, 8)
                                .background(RoundedRectangle(cornerRadius: 8).fill(DS.surface))
                                .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(DS.borderSubtle, lineWidth: 1))

                            HStack(spacing: 8) {
                                if store.settings.aiEnabled {
                                    Button {
                                        ai.startBrainstormForIdea(idea, store: store)
                                    } label: {
                                        Label("一起想想", systemImage: "sparkles")
                                            .frame(maxWidth: .infinity)
                                    }
                                    .buttonStyle(PillActionButtonStyle(foreground: DS.aiIris, background: DS.aiSoft, border: DS.aiIris.opacity(0.25)))
                                }

                                Button {
                                    saveEdits()
                                    _ = store.convertIdeaToProject(idea.id, firstStepTitle: firstStep)
                                } label: {
                                    Label("转为项目", systemImage: "play.fill")
                                        .frame(maxWidth: .infinity)
                                }
                                .buttonStyle(PillActionButtonStyle(foreground: .white, background: DS.accent, border: .clear))
                            }
                        }
                        .padding(14)
                        .background(RoundedRectangle(cornerRadius: 14).fill(DS.accentSoft.opacity(0.65)))
                    }
                }
                .padding(16)
            }
        }
        .background(DS.surface)
        .overlay(alignment: .leading) {
            Rectangle().fill(DS.borderSubtle).frame(width: 1)
        }
        .onAppear { syncFromIdea() }
        .onChange(of: idea.id) { _, _ in syncFromIdea() }
        .onChange(of: content) { _, _ in saveEdits() }
        .onChange(of: notes) { _, _ in saveEdits() }
    }

    private func syncFromIdea() {
        content = idea.content
        notes = idea.notes
        firstStep = ""
    }

    private func saveEdits() {
        guard content != idea.content || notes != idea.notes else { return }
        var updated = idea
        updated.content = content
        updated.notes = notes
        store.updateIdea(updated)
    }
}
