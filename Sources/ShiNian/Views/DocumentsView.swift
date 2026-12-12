import SwiftUI
import AppKit
import UniformTypeIdentifiers

/// Pure draft-sync state guard ensuring external mutations (e.g. AI `update_document` append or Undo)
/// immediately sync into the editor without ever being overwritten by stale SwiftUI draft state.
struct DocumentEditorDraftState: Equatable {
    var syncedDocId: UUID? = nil
    var lastSyncedTitle: String = ""
    var lastSyncedContent: String = ""
    var titleDraft: String = ""
    var contentDraft: String = ""

    mutating func syncFromStore(_ doc: MarkdownDocument) {
        syncedDocId = doc.id
        lastSyncedTitle = doc.title
        lastSyncedContent = doc.content
        titleDraft = doc.title
        contentDraft = doc.content
    }

    /// Returns updated title to persist ONLY if this is a genuine local user edit on the currently synced doc.
    mutating func handleLocalTitleEdit(_ newVal: String, storeDoc: MarkdownDocument) -> String? {
        guard syncedDocId == storeDoc.id, newVal != lastSyncedTitle, newVal != storeDoc.title else {
            return nil
        }
        lastSyncedTitle = newVal
        titleDraft = newVal
        return newVal
    }

    /// Returns updated content to persist ONLY if this is a genuine local user edit on the currently synced doc.
    mutating func handleLocalContentEdit(_ newVal: String, storeDoc: MarkdownDocument) -> String? {
        guard syncedDocId == storeDoc.id, newVal != lastSyncedContent, newVal != storeDoc.content else {
            return nil
        }
        lastSyncedContent = newVal
        contentDraft = newVal
        return newVal
    }
}

struct DocumentsView: View {
    @EnvironmentObject var store: AppStore

    enum EditorLayout: String, CaseIterable, Identifiable {
        case preview = "阅读"
        case split = "分屏"
        case edit = "源码"
        var id: String { rawValue }
    }

    enum RightDrawerKind: Equatable {
        case none
        case outline
        case cloudVersions
    }

    @State private var searchText: String = ""
    @State private var layout: EditorLayout = .preview
    @State private var draft = DocumentEditorDraftState()
    @State private var isDropTargeted: Bool = false
    @Namespace private var layoutNS

    // Outline & ScrollSpy State
    @State private var outlineHeadings: [DocumentOutlineHeading] = []
    @State private var activeHeadingId: String = ""
    @State private var scrollToHeadingId: String? = nil
    @State private var scrollTriggerToken: Int = 0
    @State private var isHoveringFloatOutline: Bool = false

    // Mutually-exclusive Right Drawer (Outline OR Cloud Versions — never both at once)
    @State private var rightDrawer: RightDrawerKind = .none

    // Cloud Version Time-Travel State (reads directly from cloud backup snapshots — zero duplicate local copies!)
    @State private var cloudScan: DocumentCloudVersionScanResult = DocumentCloudVersionScanResult(
        versions: [],
        lockedEncryptedSnapshotCount: 0,
        scannedSnapshotCount: 0
    )
    @State private var isScanningCloudVersions: Bool = false
    @State private var previewingCloudVersion: DocumentCloudVersion? = nil
    @State private var showCloudDiff: Bool = false
    @State private var cloudPassphraseOverride: String = ""
    @State private var cloudRestoreError: String? = nil

    private var filteredDocs: [MarkdownDocument] {
        let q = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return store.activeDocuments }
        return store.activeDocuments.filter {
            $0.title.localizedCaseInsensitiveContains(q) ||
            $0.content.localizedCaseInsensitiveContains(q)
        }
    }

    private var activeDoc: MarkdownDocument? {
        if let id = store.selectedDocumentId, let doc = store.activeDocuments.first(where: { $0.id == id }) {
            return doc
        }
        return filteredDocs.first
    }

    var body: some View {
        HStack(spacing: 0) {
            // Collapsible Left Document List (Scheme A: quiet, lightweight 252pt drawer)
            if !store.settings.isDocumentListCollapsed {
                leftDocumentDrawer
                    .transition(.move(edge: .leading).combined(with: .opacity))
            }

            // Right Editorial Workspace
            if let doc = activeDoc {
                documentWorkspace(doc)
            } else {
                emptyWorkspacePlaceholder
            }
        }
        .background(DS.surface)
        .onAppear {
            if store.settings.documentOutlineMode == .pinned {
                rightDrawer = .outline
            }
            if let doc = activeDoc {
                store.selectedDocumentId = doc.id
                syncFrom(doc)
                refreshCloudVersions(for: doc.id)
            }
        }
        .onChange(of: store.selectedDocumentId) { _, _ in
            if let doc = activeDoc {
                switchToDocument(doc)
            }
        }
        .onChange(of: activeDoc?.id) { _, _ in
            if let doc = activeDoc, doc.id != draft.syncedDocId {
                switchToDocument(doc)
            }
        }
        .onChange(of: activeDoc?.title) { _, newStoreTitle in
            guard let doc = activeDoc, let newStoreTitle, newStoreTitle != draft.titleDraft else { return }
            syncFrom(doc)
        }
        .onChange(of: activeDoc?.content) { _, newStoreContent in
            guard let doc = activeDoc, let newStoreContent, newStoreContent != draft.contentDraft else { return }
            syncFrom(doc)
        }
        .onChange(of: store.settings.lastBackupDate) { _, _ in
            if let doc = activeDoc {
                refreshCloudVersions(for: doc.id)
            }
        }
    }

    // MARK: - Left Lightweight Collapsible Drawer

    private var leftDocumentDrawer: some View {
        VStack(spacing: 0) {
            // Compact Top Header
            HStack(spacing: 8) {
                Text("文档库")
                    .font(.system(size: 15, weight: .bold))
                    .foregroundStyle(DS.inkPrimary)

                Text("\(store.activeDocuments.count)")
                    .font(.system(size: 10.5, weight: .semibold))
                    .monospacedDigit()
                    .foregroundStyle(DS.inkTertiary)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 2)
                    .background(Capsule().fill(DS.surfaceMuted))

                Spacer()

                Button {
                    importMarkdownFiles()
                } label: {
                    Image(systemName: "square.and.arrow.down")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(DS.inkSecondary)
                        .frame(width: 26, height: 26)
                        .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(DS.surfaceMuted.opacity(0.7)))
                }
                .buttonStyle(TactileButtonStyle())
                .help("导入本地 .md 文档（支持多选，也可直接拖入列表）")

                Button {
                    let doc = store.createDocument(title: "未命名文档 \(store.activeDocuments.count + 1)")
                    switchToDocument(doc)
                    if layout == .preview {
                        withAnimation(DS.springSnappy) { layout = .split }
                    }
                } label: {
                    Image(systemName: "plus")
                        .font(.system(size: 12.5, weight: .bold))
                        .foregroundStyle(DS.accent)
                        .frame(width: 26, height: 26)
                        .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(DS.accentSoft))
                }
                .buttonStyle(TactileButtonStyle())
                .help("新建 Markdown 文档")
            }
            .padding(.horizontal, 14)
            .padding(.top, 26)
            .padding(.bottom, 10)

            // Quiet Search Field
            HStack(spacing: 7) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 11.5))
                    .foregroundStyle(DS.inkTertiary)
                TextField("搜索文档…", text: $searchText)
                    .textFieldStyle(.plain)
                    .font(.system(size: 12))
                if !searchText.isEmpty {
                    Button {
                        searchText = ""
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.system(size: 11))
                            .foregroundStyle(DS.inkTertiary)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(DS.surfaceMuted))
            .padding(.horizontal, 12)
            .padding(.bottom, 10)

            ScrollView {
                LazyVStack(spacing: 4) {
                    if filteredDocs.isEmpty {
                        Text(searchText.isEmpty ? "拖入 .md 文件或点击右上角新建" : "未找到匹配文档")
                            .font(.system(size: 11.5))
                            .foregroundStyle(DS.inkTertiary)
                            .padding(.top, 36)
                    } else {
                        ForEach(filteredDocs) { doc in
                            docListRow(doc, isSelected: activeDoc?.id == doc.id)
                        }
                    }
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
            }
        }
        .frame(width: 252)
        .background(DS.canvas.opacity(0.62))
        .overlay {
            if isDropTargeted {
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(DS.accent, style: StrokeStyle(lineWidth: 2, dash: [5, 4]))
                    .padding(6)
                    .allowsHitTesting(false)
            }
        }
        .overlay(alignment: .trailing) {
            Rectangle().fill(DS.borderSubtle).frame(width: 1)
        }
        .onDrop(of: [UTType.fileURL], isTargeted: $isDropTargeted) { providers in
            handleDroppedMarkdownProviders(providers)
        }
    }

    private func docListRow(_ doc: MarkdownDocument, isSelected: Bool) -> some View {
        let links = store.linkedEntities(for: doc.id)
        return Button {
            withAnimation(DS.springSnappy) {
                store.selectedDocumentId = doc.id
                switchToDocument(doc)
            }
        } label: {
            HStack(spacing: 0) {
                // Crisp vertical accent bar on active doc (Scheme A signature)
                RoundedRectangle(cornerRadius: 2, style: .continuous)
                    .fill(isSelected ? DS.accent : Color.clear)
                    .frame(width: 3, height: 26)
                    .padding(.trailing, 9)

                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 5) {
                        Text(doc.title)
                            .font(.system(size: 13, weight: isSelected ? .semibold : .medium))
                            .foregroundStyle(DS.inkPrimary)
                            .lineLimit(1)
                        if doc.autoProjectId != nil {
                            Text("自动")
                                .font(.system(size: 9.5, weight: .semibold))
                                .foregroundStyle(store.settings.autoProjectDocsEnabled ? DS.sage : DS.inkTertiary)
                                .padding(.horizontal, 5)
                                .padding(.vertical, 1)
                                .background(Capsule().fill(store.settings.autoProjectDocsEnabled ? DS.sageSoft : DS.surfaceMuted))
                                .fixedSize()
                        }
                    }

                    HStack(spacing: 5) {
                        Text(DateHelper.shortDate(doc.updatedAt))
                            .font(.system(size: 10.5))
                            .monospacedDigit()
                            .foregroundStyle(DS.inkTertiary)

                        if let firstLink = links.first {
                            Text("·")
                                .font(.system(size: 10))
                                .foregroundStyle(DS.inkTertiary.opacity(0.55))
                            Text(links.count > 1 ? "\(firstLink.title) +\(links.count - 1)" : firstLink.title)
                                .font(.system(size: 10.5, weight: .medium))
                                .foregroundStyle(DS.accent.opacity(0.88))
                                .lineLimit(1)
                        }
                        Spacer(minLength: 0)
                    }
                }
            }
            .padding(.leading, 5)
            .padding(.trailing, 10)
            .padding(.vertical, 9)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(isSelected ? DS.surface : Color.clear)
                    .shadow(color: isSelected ? Color.black.opacity(0.045) : .clear, radius: 4, y: 1)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(isSelected ? DS.borderSubtle : Color.clear, lineWidth: 1)
            )
        }
        .buttonStyle(.plain)
        .pointingHand()
    }

    private var emptyWorkspacePlaceholder: some View {
        VStack(spacing: 12) {
            Image(systemName: "doc.text")
                .font(.system(size: 32))
                .foregroundStyle(DS.inkTertiary)
            Text("选择、新建或拖入 Markdown 文档")
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(DS.inkSecondary)
            HStack(spacing: 10) {
                Button("新建文档") {
                    let doc = store.createDocument(title: "新文档")
                    switchToDocument(doc)
                    layout = .split
                }
                .buttonStyle(PillActionButtonStyle(foreground: .white, background: DS.accent, border: .clear))

                Button {
                    importMarkdownFiles()
                } label: {
                    Label("导入 .md 文档", systemImage: "square.and.arrow.down")
                }
                .buttonStyle(PillActionButtonStyle())
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(DS.surface)
    }

    // MARK: - Scheme A Editorial Workspace

    private func documentWorkspace(_ doc: MarkdownDocument) -> some View {
        let links = store.linkedEntities(for: doc.id)
        let displayedContent = previewingCloudVersion?.content ?? draft.contentDraft
        let displayedTitle = previewingCloudVersion?.title ?? draft.titleDraft
        let previewMarkdownForWeb = MarkdownDocumentTitleHelper.strippingDuplicateLeadingH1(
            from: displayedContent,
            matching: displayedTitle
        )
        let readingMaxWidth = store.settings.documentReadingWidth.maxPixelWidth
        let showSourcePane = (previewingCloudVersion == nil) && (layout == .split || layout == .edit)
        let showPreviewPane = (previewingCloudVersion != nil) || (layout == .preview || layout == .split)

        return VStack(spacing: 0) {
            // 1. Minimal Single-Row Top Navigation Strip (46pt)
            minimalTopBar(doc: doc, links: links)

            // 2. Optional Cloud History Preview Banner
            if let pv = previewingCloudVersion {
                cloudVersionPreviewBanner(doc: doc, version: pv)
            }

            // 3. Body + Floating Minimap Outline + Mutually Exclusive Right Drawer
            GeometryReader { geo in
                let shouldOverlayRightDrawer = geo.size.width < 780
                ZStack(alignment: .trailing) {
                    HStack(spacing: 0) {
                        if showSourcePane {
                            sourceEditorPane(doc: doc)
                        }

                        if showSourcePane && showPreviewPane {
                            Rectangle().fill(DS.borderSubtle).frame(width: 1)
                        }

                        if showPreviewPane {
                            ZStack(alignment: .trailing) {
                                VStack(spacing: 0) {
                                    // Unified Editorial Hero Header inside the paper canvas (no duplicate H1!)
                                    if layout != .split || previewingCloudVersion != nil {
                                        editorialHeroHeader(
                                            doc: doc,
                                            links: links,
                                            displayedContent: displayedContent,
                                            maxWidth: CGFloat(readingMaxWidth)
                                        )
                                    }

                                    // Reading Surface OR Line-Level Red/Green Diff View
                                    if let pv = previewingCloudVersion, showCloudDiff {
                                        cloudDiffScrollView(
                                            currentContent: doc.content,
                                            targetVersion: pv,
                                            maxWidth: CGFloat(readingMaxWidth)
                                        )
                                    } else {
                                        MarkdownPreviewView(
                                            markdown: previewMarkdownForWeb,
                                            documentId: doc.id,
                                            baseDirectoryPath: store.dataDirectoryPath,
                                            isCompactPane: layout == .split && previewingCloudVersion == nil,
                                            readingMaxWidth: readingMaxWidth,
                                            useSerifFont: store.settings.documentUseSerifFont,
                                            scrollToHeadingId: scrollToHeadingId,
                                            scrollTriggerToken: scrollTriggerToken,
                                            onToggleTask: previewingCloudVersion == nil ? { taskIndex in
                                                // Map index back cleanly if leading H1 was stripped
                                                if let toggled = MarkdownTaskToggler.toggleCheckbox(in: draft.contentDraft, at: taskIndex) {
                                                    draft.contentDraft = toggled
                                                    if let contentToSave = draft.handleLocalContentEdit(toggled, storeDoc: doc) {
                                                        store.updateDocument(doc.id, content: contentToSave)
                                                    }
                                                }
                                            } : nil,
                                            onRequestEdit: previewingCloudVersion == nil ? {
                                                withAnimation(DS.springSnappy) { layout = .split }
                                            } : nil,
                                            onHeadingsChanged: { headings in
                                                outlineHeadings = headings
                                                if activeHeadingId.isEmpty, let first = headings.first {
                                                    activeHeadingId = first.id
                                                }
                                            },
                                            onActiveHeadingChanged: { hid in
                                                activeHeadingId = hid
                                            }
                                        )
                                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                                    }
                                }
                                .frame(maxWidth: .infinity, maxHeight: .infinity)
                                .background(DS.surface)

                                // Zero-Crowding Floating Bookmark-Tick Outline (0px stolen from prose!)
                                if rightDrawer == .none,
                                   store.settings.documentOutlineMode == .float,
                                   !outlineHeadings.isEmpty,
                                   !(previewingCloudVersion != nil && showCloudDiff),
                                   layout == .preview || previewingCloudVersion != nil {
                                    floatingOutlineOverlay
                                }
                            }
                        }

                        // Docked Right Drawer on wide screens (mutually exclusive: Outline OR Cloud Versions)
                        if rightDrawer != .none && !shouldOverlayRightDrawer {
                            rightInspectorDrawer(doc: doc)
                                .transition(.move(edge: .trailing).combined(with: .opacity))
                        }
                    }

                    // Overlay Right Drawer on narrower windows so prose is NEVER squeezed!
                    if rightDrawer != .none && shouldOverlayRightDrawer {
                        rightInspectorDrawer(doc: doc)
                            .shadow(color: Color.black.opacity(0.14), radius: 18, x: -6, y: 0)
                            .transition(.move(edge: .trailing).combined(with: .opacity))
                    }
                }
            }
        }
        .background(DS.surface)
    }

    // MARK: - Minimal Single-Row Top Bar

    private func minimalTopBar(doc: MarkdownDocument, links: [(title: String, isProject: Bool, id: UUID)]) -> some View {
        HStack(spacing: 10) {
            // Left: Collapse/Expand Document List + Quiet Breadcrumb
            Button {
                withAnimation(DS.springSnappy) {
                    store.settings.isDocumentListCollapsed.toggle()
                }
            } label: {
                Image(systemName: "sidebar.left")
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(store.settings.isDocumentListCollapsed ? DS.accent : DS.inkSecondary)
                    .frame(width: 28, height: 28)
                    .background(
                        RoundedRectangle(cornerRadius: 7, style: .continuous)
                            .fill(store.settings.isDocumentListCollapsed ? DS.accentSoft : Color.clear)
                    )
            }
            .buttonStyle(.plain)
            .pointingHand()
            .help(store.settings.isDocumentListCollapsed ? "展开文档列表" : "收起文档列表，获得更大沉浸视野")

            HStack(spacing: 5) {
                Text(links.first?.title ?? "文档库")
                    .font(.system(size: 11.5))
                    .foregroundStyle(DS.inkTertiary)
                    .lineLimit(1)
                Text("/")
                    .font(.system(size: 11))
                    .foregroundStyle(DS.inkTertiary.opacity(0.45))
                Text(doc.title)
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(DS.inkSecondary)
                    .lineLimit(1)
            }
            .frame(maxWidth: 230, alignment: .leading)

            Spacer(minLength: 8)

            // Center: Preview / Split / Edit Segmented Switch
            HStack(spacing: 2) {
                ForEach(EditorLayout.allCases) { mode in
                    Button {
                        withAnimation(DS.springSnappy) {
                            if mode != .preview && previewingCloudVersion != nil {
                                exitCloudVersionPreview()
                            }
                            layout = mode
                        }
                    } label: {
                        Text(mode.rawValue)
                            .font(.system(size: 11.5, weight: layout == mode ? .semibold : .medium))
                            .foregroundStyle(layout == mode ? DS.inkPrimary : DS.inkSecondary)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 4)
                            .background {
                                if layout == mode {
                                    Capsule().fill(DS.surfaceElevated)
                                        .shadow(color: Color.black.opacity(0.06), radius: 2, y: 1)
                                        .matchedGeometryEffect(id: "doc-layout-pill", in: layoutNS)
                                }
                            }
                    }
                    .buttonStyle(.plain)
                    .pointingHand()
                }
            }
            .padding(3)
            .background(Capsule().fill(DS.surfaceMuted))

            Spacer(minLength: 8)

            // Right: Outline + Cloud Versions + Quiet Aa/More Menu
            HStack(spacing: 5) {
                Button {
                    withAnimation(DS.springSnappy) {
                        if rightDrawer == .outline {
                            rightDrawer = .none
                            store.settings.documentOutlineMode = .float
                        } else {
                            rightDrawer = .outline
                            store.settings.documentOutlineMode = .pinned
                        }
                    }
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "list.bullet.indent")
                            .font(.system(size: 11.5, weight: .medium))
                        Text("大纲")
                            .font(.system(size: 11.5, weight: rightDrawer == .outline ? .semibold : .medium))
                    }
                    .foregroundStyle(rightDrawer == .outline ? DS.accent : DS.inkSecondary)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 5)
                    .background(
                        RoundedRectangle(cornerRadius: 7, style: .continuous)
                            .fill(rightDrawer == .outline ? DS.accentSoft : Color.clear)
                    )
                }
                .buttonStyle(.plain)
                .pointingHand()
                .help("展开/收起右侧章节大纲（收起后自动切回零挤压悬浮刻度）")

                Button {
                    withAnimation(DS.springSnappy) {
                        if rightDrawer == .cloudVersions {
                            rightDrawer = .none
                        } else {
                            rightDrawer = .cloudVersions
                            refreshCloudVersions(for: doc.id)
                        }
                    }
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "icloud.and.arrow.down")
                            .font(.system(size: 11.5, weight: .medium))
                        Text(previewingCloudVersion != nil ? "历史预览" : "云端版本")
                            .font(.system(size: 11.5, weight: (rightDrawer == .cloudVersions || previewingCloudVersion != nil) ? .semibold : .medium))
                    }
                    .foregroundStyle(previewingCloudVersion != nil ? DS.warmAmber : (rightDrawer == .cloudVersions ? DS.accent : DS.inkSecondary))
                    .padding(.horizontal, 8)
                    .padding(.vertical, 5)
                    .background(
                        RoundedRectangle(cornerRadius: 7, style: .continuous)
                            .fill(previewingCloudVersion != nil ? DS.warmAmberSoft : (rightDrawer == .cloudVersions ? DS.accentSoft : Color.clear))
                    )
                }
                .buttonStyle(.plain)
                .pointingHand()
                .help("直接从云端备份快照切换本篇文档的历史版本与对比差异")

                Menu {
                    Section("阅读宽度") {
                        ForEach(DocumentReadingWidthPreset.allCases) { preset in
                            Button {
                                store.settings.documentReadingWidth = preset
                            } label: {
                                Label(
                                    preset.label,
                                    systemImage: store.settings.documentReadingWidth == preset ? "checkmark" : "arrow.left.and.right"
                                )
                            }
                        }
                    }

                    Section("字体与大纲") {
                        Button {
                            store.settings.documentUseSerifFont.toggle()
                        } label: {
                            Label(
                                store.settings.documentUseSerifFont ? "切换为无衬线正文" : "切换为书卷衬线正文",
                                systemImage: "textformat"
                            )
                        }

                        ForEach(DocumentOutlineDisplayMode.allCases) { mode in
                            Button {
                                withAnimation(DS.springSnappy) {
                                    store.settings.documentOutlineMode = mode
                                    if mode == .pinned {
                                        rightDrawer = .outline
                                    } else if rightDrawer == .outline {
                                        rightDrawer = .none
                                    }
                                }
                            } label: {
                                Label(
                                    "大纲：\(mode.label)",
                                    systemImage: store.settings.documentOutlineMode == mode ? "checkmark" : "list.bullet"
                                )
                            }
                        }
                    }

                    Divider()

                    Button {
                        exportMarkdown(doc)
                    } label: {
                        Label("导出为 .md 文件…", systemImage: "square.and.arrow.up")
                    }

                    if doc.autoProjectId != nil && store.settings.autoProjectDocsEnabled {
                        Button {} label: {
                            Label("随项目删除自动移入回收站", systemImage: "arrow.triangle.2.circlepath")
                        }
                        .disabled(true)
                    } else {
                        Button(role: .destructive) {
                            store.softDeleteDocument(doc.id)
                        } label: {
                            Label("移入最近删除", systemImage: "trash")
                        }
                    }
                } label: {
                    Image(systemName: "ellipsis.circle")
                        .font(.system(size: 13.5, weight: .medium))
                        .foregroundStyle(DS.inkSecondary)
                        .frame(width: 28, height: 28)
                }
                .menuStyle(.borderlessButton)
                .fixedSize()
                .help("排版偏好、导出与更多操作")
            }
        }
        .padding(.horizontal, 16)
        .padding(.top, 24)
        .padding(.bottom, 10)
        .background(DS.surface)
        .overlay(alignment: .bottom) {
            Rectangle().fill(DS.borderSubtle.opacity(0.65)).frame(height: 1)
        }
    }

    // MARK: - Unified Editorial Hero Header (Integrated with Paper Canvas)

    private func editorialHeroHeader(
        doc: MarkdownDocument,
        links: [(title: String, isProject: Bool, id: UUID)],
        displayedContent: String,
        maxWidth: CGFloat
    ) -> some View {
        let readingMinutes = max(1, Int(round(Double(displayedContent.count) / 320.0)))
        let cloudCount = cloudScan.versions.count
        let isAutoManaged = (doc.autoProjectId != nil && store.settings.autoProjectDocsEnabled)

        return VStack(alignment: .leading, spacing: 10) {
            if let pv = previewingCloudVersion {
                Text(pv.title)
                    .font(.system(size: 26, weight: .bold))
                    .foregroundStyle(DS.inkPrimary)
                    .frame(maxWidth: .infinity, alignment: .leading)
            } else if isAutoManaged {
                Text(doc.title)
                    .font(.system(size: 26, weight: .bold))
                    .foregroundStyle(DS.inkPrimary)
                    .frame(maxWidth: .infinity, alignment: .leading)
            } else {
                TextField("输入文档标题…", text: $draft.titleDraft)
                    .textFieldStyle(.plain)
                    .font(.system(size: 26, weight: .bold))
                    .foregroundStyle(DS.inkPrimary)
                    .onChange(of: draft.titleDraft) { _, newVal in
                        if let titleToSave = draft.handleLocalTitleEdit(newVal, storeDoc: doc) {
                            store.updateDocument(doc.id, title: titleToSave)
                        }
                    }
            }

            HStack(spacing: 8) {
                if isAutoManaged {
                    HStack(spacing: 4) {
                        Image(systemName: "arrow.triangle.2.circlepath")
                            .font(.system(size: 9.5, weight: .semibold))
                        Text("自动同步")
                            .font(.system(size: 11, weight: .semibold))
                    }
                    .foregroundStyle(DS.sage)
                    .padding(.horizontal, 9)
                    .padding(.vertical, 3)
                    .background(Capsule().fill(DS.sageSoft))
                    .help("纯本地规则自动同步（不使用 AI）；底部「## 我的笔记」下方内容始终原样保留")
                }

                ForEach(links, id: \.id) { entity in
                    Button {
                        withAnimation(DS.springFluid) {
                            if entity.isProject {
                                store.selectedDestination = .project(entity.id)
                            } else {
                                store.selectedIdeaId = entity.id
                                store.selectedDestination = .ideas
                            }
                        }
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: entity.isProject ? "folder.fill" : "lightbulb.fill")
                                .font(.system(size: 9.5))
                            Text(entity.title)
                                .font(.system(size: 11, weight: .medium))
                        }
                        .foregroundStyle(entity.isProject ? DS.accent : DS.warmAmber)
                        .padding(.horizontal, 9)
                        .padding(.vertical, 3)
                        .background(Capsule().fill(entity.isProject ? DS.accentSoft : DS.warmAmberSoft))
                    }
                    .buttonStyle(.plain)
                    .pointingHand()
                }

                // Cloud Version Quick Pill right in hero metadata
                Button {
                    withAnimation(DS.springSnappy) {
                        rightDrawer = .cloudVersions
                        refreshCloudVersions(for: doc.id)
                    }
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "icloud")
                            .font(.system(size: 10))
                        if let pv = previewingCloudVersion {
                            Text("云端预览 · \(DateHelper.shortDate(pv.snapshot.timestamp))")
                                .font(.system(size: 11, weight: .semibold))
                        } else if cloudCount > 0 {
                            Text("云端 \(cloudCount) 个快照版本")
                                .font(.system(size: 11, weight: .medium))
                        } else {
                            Text("查看云端版本")
                                .font(.system(size: 11, weight: .medium))
                        }
                    }
                    .foregroundStyle(previewingCloudVersion != nil ? DS.warmAmber : DS.inkSecondary)
                    .padding(.horizontal, 9)
                    .padding(.vertical, 3)
                    .background(Capsule().fill(previewingCloudVersion != nil ? DS.warmAmberSoft : DS.surfaceMuted))
                }
                .buttonStyle(.plain)
                .pointingHand()

                Text("更新于 \(DateHelper.fullDateTime(previewingCloudVersion?.snapshot.timestamp ?? doc.updatedAt))")
                    .font(.system(size: 11.5))
                    .monospacedDigit()
                    .foregroundStyle(DS.inkTertiary)

                Text("· \(displayedContent.count) 字 · 约 \(readingMinutes) 分钟")
                    .font(.system(size: 11.5))
                    .monospacedDigit()
                    .foregroundStyle(DS.inkTertiary)

                Spacer(minLength: 0)
            }

            Rectangle()
                .fill(DS.borderSubtle)
                .frame(height: 1)
                .padding(.top, 4)
        }
        .frame(maxWidth: maxWidth)
        .padding(.horizontal, 44)
        .padding(.top, 24)
        .padding(.bottom, 4)
        .frame(maxWidth: .infinity)
    }

    // MARK: - Cloud Version Preview Banner & Line-Level Diff

    private func cloudVersionPreviewBanner(doc: MarkdownDocument, version: DocumentCloudVersion) -> some View {
        let versions = cloudScan.versions
        let curIdx = versions.firstIndex(where: { $0.id == version.id }) ?? 0
        let hasOlder = curIdx + 1 < versions.count

        return HStack(spacing: 8) {
            Image(systemName: "icloud.and.arrow.down.fill")
                .font(.system(size: 12.5))
                .foregroundStyle(DS.warmAmber)

            Text("正在预览云端版本（\(DateHelper.fullDateTime(version.snapshot.timestamp))）")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(DS.warmAmber)
                .lineLimit(1)

            Spacer(minLength: 6)

            Button {
                if hasOlder {
                    previewingCloudVersion = versions[curIdx + 1]
                }
            } label: {
                Text("← 上一云端版")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(hasOlder ? DS.inkPrimary : DS.inkTertiary)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(RoundedRectangle(cornerRadius: 6).fill(DS.surface))
            }
            .buttonStyle(.plain)
            .disabled(!hasOlder)

            Button {
                if curIdx > 0 {
                    previewingCloudVersion = versions[curIdx - 1]
                } else {
                    exitCloudVersionPreview()
                }
            } label: {
                Text(curIdx > 0 ? "下一云端版 →" : "返回最新 →")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(DS.inkPrimary)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(RoundedRectangle(cornerRadius: 6).fill(DS.surface))
            }
            .buttonStyle(.plain)

            Button {
                withAnimation(DS.springSnappy) {
                    showCloudDiff.toggle()
                }
            } label: {
                Text(showCloudDiff ? "✓ 正在看差异" : "对比红绿差异")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(showCloudDiff ? .white : DS.accent)
                    .padding(.horizontal, 9)
                    .padding(.vertical, 4)
                    .background(RoundedRectangle(cornerRadius: 6).fill(showCloudDiff ? DS.accent : DS.surface))
            }
            .buttonStyle(.plain)
            .pointingHand()

            Button {
                restoreSingleDocumentFromCloud(doc: doc, version: version)
            } label: {
                Text("仅恢复本篇")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 4)
                    .background(RoundedRectangle(cornerRadius: 6).fill(DS.warmAmber))
            }
            .buttonStyle(.plain)
            .pointingHand()

            Button("退出") {
                exitCloudVersionPreview()
            }
            .buttonStyle(.plain)
            .font(.system(size: 11, weight: .medium))
            .foregroundStyle(DS.inkSecondary)
            .padding(.horizontal, 6)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
        .background(DS.warmAmberSoft)
        .overlay(alignment: .bottom) {
            Rectangle().fill(DS.warmAmberBorder).frame(height: 1)
        }
    }

    private func cloudDiffScrollView(
        currentContent: String,
        targetVersion: DocumentCloudVersion,
        maxWidth: CGFloat
    ) -> some View {
        let diffLines = MarkdownLineDiff.compute(current: currentContent, target: targetVersion.content)
        let added = diffLines.filter { $0.kind == .added }.count
        let removed = diffLines.filter { $0.kind == .removed }.count

        return ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                HStack {
                    Text("行级差异对比（若恢复至此云端版本：绿色行将找回，红色行将回退）")
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(DS.inkSecondary)
                    Spacer()
                    Text("+\(added) 找回")
                        .font(.system(size: 11, weight: .semibold))
                        .monospacedDigit()
                        .foregroundStyle(DS.sage)
                    Text("-\(removed) 回退")
                        .font(.system(size: 11, weight: .semibold))
                        .monospacedDigit()
                        .foregroundStyle(DS.danger)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
                .background(DS.surfaceMuted)

                Divider()

                LazyVStack(alignment: .leading, spacing: 0) {
                    ForEach(diffLines) { line in
                        HStack(alignment: .top, spacing: 10) {
                            Text(line.kind == .added ? "+" : (line.kind == .removed ? "−" : " "))
                                .font(.system(size: 12, weight: .bold, design: .monospaced))
                                .foregroundStyle(line.kind == .added ? DS.sage : (line.kind == .removed ? DS.danger : DS.inkTertiary))
                                .frame(width: 12, alignment: .center)

                            Text(line.text.isEmpty ? " " : line.text)
                                .font(.system(size: 12.5, design: .monospaced))
                                .foregroundStyle(line.kind == .added ? DS.sage : (line.kind == .removed ? DS.danger : DS.inkPrimary))
                                .strikethrough(line.kind == .removed)
                                .textSelection(.enabled)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        .padding(.horizontal, 14)
                        .padding(.vertical, 3)
                        .background(
                            line.kind == .added
                                ? DS.sageSoft.opacity(0.45)
                                : (line.kind == .removed ? DS.dangerSoft.opacity(0.42) : Color.clear)
                        )
                    }
                }
                .padding(.vertical, 6)
            }
            .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(DS.surface))
            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(DS.borderSubtle, lineWidth: 1))
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            .frame(maxWidth: maxWidth)
            .padding(.horizontal, 44)
            .padding(.vertical, 18)
            .frame(maxWidth: .infinity)
        }
    }

    // MARK: - Zero-Crowding Floating Bookmark-Tick Outline (Notion / Craft Style)

    private var floatingOutlineOverlay: some View {
        HStack(spacing: 0) {
            if isHoveringFloatOutline {
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text("章节大纲（\(outlineHeadings.count)）")
                            .font(.system(size: 11, weight: .bold))
                            .foregroundStyle(DS.inkSecondary)
                        Spacer()
                        Button {
                            withAnimation(DS.springSnappy) {
                                isHoveringFloatOutline = false
                                store.settings.documentOutlineMode = .pinned
                                rightDrawer = .outline
                            }
                        } label: {
                            HStack(spacing: 3) {
                                Image(systemName: "pin")
                                    .font(.system(size: 9.5))
                                Text("固定")
                                    .font(.system(size: 10.5, weight: .medium))
                            }
                            .foregroundStyle(DS.accent)
                            .padding(.horizontal, 7)
                            .padding(.vertical, 3)
                            .background(Capsule().fill(DS.accentSoft))
                        }
                        .buttonStyle(.plain)
                        .pointingHand()
                    }
                    .padding(.horizontal, 8)
                    .padding(.bottom, 4)

                    Divider().opacity(0.6)

                    ScrollView {
                        VStack(alignment: .leading, spacing: 2) {
                            ForEach(outlineHeadings) { item in
                                outlineRowButton(item)
                            }
                        }
                    }
                    .frame(maxHeight: 340)
                }
                .padding(10)
                .frame(width: 232)
                .background(
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .fill(DS.surfaceElevated.opacity(0.96))
                        .shadow(color: Color.black.opacity(0.14), radius: 18, x: 0, y: 6)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .strokeBorder(DS.borderSubtle, lineWidth: 1)
                )
                .padding(.trailing, 8)
                .transition(.opacity.combined(with: .scale(scale: 0.96, anchor: .trailing)))
            }

            // Minimal right-edge bookmark ticks (0px stolen from prose!)
            VStack(alignment: .trailing, spacing: 7) {
                ForEach(outlineHeadings.prefix(26)) { item in
                    let isActive = item.id == activeHeadingId
                    Capsule()
                        .fill(isActive ? DS.accent : DS.inkTertiary.opacity(isHoveringFloatOutline ? 0.55 : 0.34))
                        .frame(width: isActive ? 22 : (item.level <= 2 ? 16 : 10), height: 2.5)
                        .animation(DS.springSnappy, value: isActive)
                }
            }
            .padding(.vertical, 14)
            .padding(.leading, 12)
            .padding(.trailing, 10)
            .contentShape(Rectangle())
        }
        .padding(.trailing, 4)
        .onHover { hovering in
            withAnimation(DS.springSnappy) {
                isHoveringFloatOutline = hovering
            }
        }
    }

    // MARK: - Unified Right Inspector Drawer (Outline OR Cloud Versions)

    private func rightInspectorDrawer(doc: MarkdownDocument) -> some View {
        VStack(spacing: 0) {
            if rightDrawer == .outline {
                outlineDrawerContent
            } else if rightDrawer == .cloudVersions {
                cloudVersionsDrawerContent(doc: doc)
            }
        }
        .frame(width: rightDrawer == .cloudVersions ? 276 : 244)
        .background(DS.canvas.opacity(0.88))
        .overlay(alignment: .leading) {
            Rectangle().fill(DS.borderSubtle).frame(width: 1)
        }
    }

    private var outlineDrawerContent: some View {
        VStack(spacing: 0) {
            HStack(spacing: 6) {
                Image(systemName: "list.bullet.indent")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(DS.accent)
                Text("章节大纲")
                    .font(.system(size: 12.5, weight: .bold))
                    .foregroundStyle(DS.inkPrimary)
                Text("\(outlineHeadings.count)")
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(DS.inkTertiary)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 1)
                    .background(Capsule().fill(DS.surfaceMuted))

                Spacer()

                Button("悬浮化") {
                    withAnimation(DS.springSnappy) {
                        store.settings.documentOutlineMode = .float
                        rightDrawer = .none
                    }
                }
                .buttonStyle(.plain)
                .font(.system(size: 10.5, weight: .medium))
                .foregroundStyle(DS.accent)
                .padding(.horizontal, 7)
                .padding(.vertical, 3)
                .background(Capsule().fill(DS.accentSoft))
                .pointingHand()

                Button {
                    withAnimation(DS.springSnappy) {
                        store.settings.documentOutlineMode = .float
                        rightDrawer = .none
                    }
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(DS.inkTertiary)
                        .frame(width: 22, height: 22)
                }
                .buttonStyle(.plain)
                .pointingHand()
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 11)

            Divider().opacity(0.65)

            if outlineHeadings.isEmpty {
                VStack(spacing: 8) {
                    Image(systemName: "text.alignleft")
                        .font(.system(size: 20))
                        .foregroundStyle(DS.inkTertiary)
                    Text("文档中还没有 ## / ### 标题")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(DS.inkSecondary)
                    Text("添加 Markdown 章节标题后，这里会自动生成可跳转大纲。")
                        .font(.system(size: 11))
                        .foregroundStyle(DS.inkTertiary)
                        .multilineTextAlignment(.center)
                }
                .padding(24)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 2) {
                        ForEach(outlineHeadings) { item in
                            outlineRowButton(item)
                        }
                    }
                    .padding(10)
                }
            }
        }
    }

    private func outlineRowButton(_ item: DocumentOutlineHeading) -> some View {
        let isActive = item.id == activeHeadingId
        return Button {
            activeHeadingId = item.id
            scrollToHeadingId = item.id
            scrollTriggerToken &+= 1
        } label: {
            Text(item.text)
                .font(.system(size: item.level >= 3 ? 11.5 : 12, weight: isActive ? .semibold : .regular))
                .foregroundStyle(isActive ? DS.accent : (item.level >= 3 ? DS.inkTertiary : DS.inkSecondary))
                .lineLimit(1)
                .padding(.leading, item.level >= 3 ? 20 : 10)
                .padding(.trailing, 8)
                .padding(.vertical, 6)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .fill(isActive ? DS.accentSoft : Color.clear)
                )
        }
        .buttonStyle(.plain)
        .pointingHand()
    }

    private func cloudVersionsDrawerContent(doc: MarkdownDocument) -> some View {
        VStack(spacing: 0) {
            HStack(spacing: 6) {
                Image(systemName: "icloud.and.arrow.down")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(DS.accent)
                Text("云端版本")
                    .font(.system(size: 12.5, weight: .bold))
                    .foregroundStyle(DS.inkPrimary)

                Spacer()

                Button {
                    Task {
                        _ = await store.performBackupSnapshot(isAutomatic: false)
                        refreshCloudVersions(for: doc.id)
                    }
                } label: {
                    HStack(spacing: 3) {
                        Image(systemName: "arrow.triangle.2.circlepath")
                            .font(.system(size: 9.5, weight: .semibold))
                        Text("立即整库云备份")
                            .font(.system(size: 10.5, weight: .semibold))
                    }
                    .foregroundStyle(DS.accent)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 3)
                    .background(Capsule().fill(DS.accentSoft))
                }
                .buttonStyle(.plain)
                .pointingHand()
                .disabled(store.isBackupRunning)

                Button {
                    withAnimation(DS.springSnappy) { rightDrawer = .none }
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(DS.inkTertiary)
                        .frame(width: 22, height: 22)
                }
                .buttonStyle(.plain)
                .pointingHand()
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 11)

            Divider().opacity(0.65)

            Text("直接读取云备份目录中的完整快照（自动过滤本篇未改动的快照）；恢复时仅替换本篇文档，不影响其他项目与任务。")
                .font(.system(size: 10.8))
                .foregroundStyle(DS.inkTertiary)
                .lineSpacing(2.5)
                .padding(.horizontal, 12)
                .padding(.vertical, 9)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(DS.surfaceMuted.opacity(0.45))

            Divider().opacity(0.5)

            ScrollView {
                VStack(alignment: .leading, spacing: 8) {
                    if let err = cloudRestoreError {
                        Text(err)
                            .font(.system(size: 11))
                            .foregroundStyle(DS.danger)
                            .padding(8)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(RoundedRectangle(cornerRadius: 8).fill(DS.dangerSoft))
                    }

                    // Inline passphrase unlock if locked encrypted cloud snapshots were found
                    if cloudScan.lockedEncryptedSnapshotCount > 0 {
                        VStack(alignment: .leading, spacing: 6) {
                            Text("检测到 \(cloudScan.lockedEncryptedSnapshotCount) 份加密云快照未解锁")
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundStyle(DS.warmAmber)
                            HStack(spacing: 6) {
                                SecureField("输入加密口令解锁…", text: $cloudPassphraseOverride)
                                    .textFieldStyle(.roundedBorder)
                                    .font(.system(size: 11))
                                Button("解锁") {
                                    refreshCloudVersions(for: doc.id)
                                }
                                .buttonStyle(.borderedProminent)
                                .controlSize(.small)
                            }
                        }
                        .padding(9)
                        .background(RoundedRectangle(cornerRadius: 9).fill(DS.warmAmberSoft))
                    }

                    // Current live version card
                    Button {
                        exitCloudVersionPreview()
                    } label: {
                        VStack(alignment: .leading, spacing: 4) {
                            HStack {
                                Text("当前编辑稿")
                                    .font(.system(size: 12, weight: .bold))
                                    .foregroundStyle(DS.inkPrimary)
                                Spacer()
                                Text(cloudScan.versions.first?.matchesCurrent == true ? "与最新云快照一致" : "工作区实时")
                                    .font(.system(size: 9.5, weight: .semibold))
                                    .foregroundStyle(DS.sage)
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 2)
                                    .background(Capsule().fill(DS.sageSoft))
                            }
                            Text("更新于 \(DateHelper.fullDateTime(doc.updatedAt)) · \(doc.content.count) 字")
                                .font(.system(size: 10.5))
                                .monospacedDigit()
                                .foregroundStyle(DS.inkTertiary)
                        }
                        .padding(10)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(
                            RoundedRectangle(cornerRadius: 10, style: .continuous)
                                .fill(previewingCloudVersion == nil ? DS.surface : Color.clear)
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 10, style: .continuous)
                                .strokeBorder(previewingCloudVersion == nil ? DS.accent.opacity(0.35) : DS.borderSubtle, lineWidth: 1)
                        )
                    }
                    .buttonStyle(.plain)
                    .pointingHand()

                    if isScanningCloudVersions {
                        HStack(spacing: 8) {
                            ProgressView().controlSize(.small)
                            Text("正在扫描云端快照…")
                                .font(.system(size: 11.5))
                                .foregroundStyle(DS.inkTertiary)
                        }
                        .padding(.vertical, 16)
                        .frame(maxWidth: .infinity)
                    } else if cloudScan.versions.isEmpty {
                        VStack(spacing: 7) {
                            Image(systemName: "icloud.slash")
                                .font(.system(size: 20))
                                .foregroundStyle(DS.inkTertiary)
                            Text(store.settings.localBackupFolderPath.isEmpty ? "尚未配置云备份同步目录" : "暂无包含此文档的历史云快照")
                                .font(.system(size: 11.5, weight: .medium))
                                .foregroundStyle(DS.inkSecondary)
                                .multilineTextAlignment(.center)
                            Text("可点击上方「立即整库云备份」或前往「设置 → 云备份」配置阿里云盘/同步目录。")
                                .font(.system(size: 10.5))
                                .foregroundStyle(DS.inkTertiary)
                                .multilineTextAlignment(.center)
                        }
                        .padding(18)
                        .frame(maxWidth: .infinity)
                    } else {
                        ForEach(Array(cloudScan.versions.enumerated()), id: \.element.id) { idx, ver in
                            let isPreviewing = previewingCloudVersion?.id == ver.id
                            Button {
                                withAnimation(DS.springSnappy) {
                                    previewingCloudVersion = ver
                                    cloudRestoreError = nil
                                }
                            } label: {
                                VStack(alignment: .leading, spacing: 4) {
                                    HStack(spacing: 5) {
                                        Text("云端版本 #\(cloudScan.versions.count - idx)")
                                            .font(.system(size: 12, weight: .semibold))
                                            .foregroundStyle(DS.inkPrimary)
                                        Spacer()
                                        if ver.snapshot.isPreRestoreSafety {
                                            Text("恢复前留底")
                                                .font(.system(size: 9.5, weight: .semibold))
                                                .foregroundStyle(DS.warmAmber)
                                                .padding(.horizontal, 6)
                                                .padding(.vertical, 2)
                                                .background(Capsule().fill(DS.warmAmberSoft))
                                        } else {
                                            Text(ver.snapshot.isEncrypted ? "🔒 云快照" : "☁️ 云快照")
                                                .font(.system(size: 9.5, weight: .medium))
                                                .foregroundStyle(DS.accent)
                                                .padding(.horizontal, 6)
                                                .padding(.vertical, 2)
                                                .background(Capsule().fill(DS.accentSoft))
                                        }
                                    }

                                    Text(ver.snapshot.fileName)
                                        .font(.system(size: 10, design: .monospaced))
                                        .foregroundStyle(DS.inkTertiary)
                                        .lineLimit(1)

                                    HStack {
                                        Text(DateHelper.fullDateTime(ver.snapshot.timestamp))
                                            .font(.system(size: 10.5))
                                            .monospacedDigit()
                                            .foregroundStyle(DS.inkSecondary)
                                        Spacer()
                                        if let delta = ver.charDeltaFromPrevious {
                                            Text(delta >= 0 ? "+\(delta) 字" : "\(delta) 字")
                                                .font(.system(size: 10.5, weight: .medium))
                                                .monospacedDigit()
                                                .foregroundStyle(delta >= 0 ? DS.sage : DS.warmAmber)
                                        } else {
                                            Text("\(ver.content.count) 字")
                                                .font(.system(size: 10.5))
                                                .monospacedDigit()
                                                .foregroundStyle(DS.inkTertiary)
                                        }
                                    }
                                }
                                .padding(10)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .background(
                                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                                        .fill(isPreviewing ? DS.warmAmberSoft : DS.surface.opacity(0.72))
                                )
                                .overlay(
                                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                                        .strokeBorder(isPreviewing ? DS.warmAmberBorder : DS.borderSubtle, lineWidth: 1)
                                )
                            }
                            .buttonStyle(.plain)
                            .pointingHand()
                        }
                    }

                    // Footer jump to Full-Workspace Backup Settings
                    Button {
                        withAnimation(DS.springSnappy) {
                            store.selectedSettingsTab = "backup"
                            store.selectedDestination = .settings
                        }
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: "externaldrive.badge.icloud")
                                .font(.system(size: 11))
                            Text("前往「设置 → 云备份」执行整库或项目回滚 →")
                                .font(.system(size: 10.8, weight: .medium))
                        }
                        .foregroundStyle(DS.accent)
                        .padding(10)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(RoundedRectangle(cornerRadius: 9).fill(DS.accentSoft.opacity(0.65)))
                    }
                    .buttonStyle(.plain)
                    .pointingHand()
                    .padding(.top, 4)
                }
                .padding(10)
            }
        }
    }

    // MARK: - Source Editor Pane (Split / Edit Mode)

    private func sourceEditorPane(doc: MarkdownDocument) -> some View {
        let isAutoManaged = (doc.autoProjectId != nil && store.settings.autoProjectDocsEnabled)
        return VStack(spacing: 0) {
            HStack(spacing: 4) {
                formatSnippetBtn("H2", snippet: "\n## 新章节\n")
                formatSnippetBtn("表格", snippet: "\n| 列 1 | 列 2 | 列 3 |\n| --- | :---: | ---: |\n| 内容 | 内容 | 内容 |\n")
                formatSnippetBtn("清单", snippet: "\n- [ ] 待办事项")
                formatSnippetBtn("引用", snippet: "\n> 关键结论：")
                formatSnippetBtn("提示卡", snippet: "\n> [!TIP] 提示\n> ")
                formatSnippetBtn("代码", snippet: "\n```swift\n\n```")
                Spacer()
                if isAutoManaged && ProjectDocGenerator.existingHead(of: doc.content) == nil {
                    Text("未识别笔记分隔行，已暂停自动更新")
                        .font(.system(size: 10.5))
                        .foregroundStyle(DS.warmAmber)
                        .help("请在自动检查末尾恢复分隔线 --- 和标题 ## 我的笔记。原文已保留。")
                } else {
                    Text(isAutoManaged ? "仅保留「## 我的笔记」下方手写内容" : "实时自动保存")
                        .font(.system(size: 10.5))
                        .foregroundStyle(isAutoManaged ? DS.sage : DS.inkTertiary)
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 7)
            .background(DS.canvas.opacity(0.48))
            .overlay(alignment: .bottom) {
                Rectangle().fill(DS.borderSubtle).frame(height: 1)
            }

            if layout == .edit {
                if isAutoManaged {
                    Text(doc.title)
                        .font(.system(size: 20, weight: .bold))
                        .foregroundStyle(DS.inkPrimary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 24)
                        .padding(.top, 18)
                        .padding(.bottom, 6)
                } else {
                    // Editable title bar at top of pure Source mode
                    TextField("文档标题", text: $draft.titleDraft)
                        .textFieldStyle(.plain)
                        .font(.system(size: 20, weight: .bold))
                        .foregroundStyle(DS.inkPrimary)
                        .padding(.horizontal, 24)
                        .padding(.top, 18)
                        .padding(.bottom, 6)
                        .onChange(of: draft.titleDraft) { _, newVal in
                            if let titleToSave = draft.handleLocalTitleEdit(newVal, storeDoc: doc) {
                                store.updateDocument(doc.id, title: titleToSave)
                            }
                        }
                }
            }

            TextEditor(text: $draft.contentDraft)
                .font(.system(size: 13.5, design: .monospaced))
                .lineSpacing(5.5)
                .scrollContentBackground(.hidden)
                .padding(.horizontal, 20)
                .padding(.vertical, 16)
                .background(DS.surface)
                .onChange(of: draft.contentDraft) { _, newVal in
                    if let contentToSave = draft.handleLocalContentEdit(newVal, storeDoc: doc) {
                        store.updateDocument(doc.id, content: contentToSave)
                    }
                }
        }
    }

    private func formatSnippetBtn(_ label: String, snippet: String) -> some View {
        Button {
            draft.contentDraft += snippet
        } label: {
            Text(label)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(DS.inkSecondary)
                .padding(.horizontal, 7)
                .padding(.vertical, 3)
                .background(RoundedRectangle(cornerRadius: 6).fill(DS.surfaceMuted))
        }
        .buttonStyle(TactileButtonStyle())
        .pointingHand()
    }

    // MARK: - State Sync & Cloud Version Helpers

    private func syncFrom(_ doc: MarkdownDocument) {
        draft.syncFromStore(doc)
        let previewBody = MarkdownDocumentTitleHelper.strippingDuplicateLeadingH1(from: doc.content, matching: doc.title)
        outlineHeadings = MarkdownDocumentTitleHelper.extractOutlineHeadings(from: previewBody)
        if activeHeadingId.isEmpty || !outlineHeadings.contains(where: { $0.id == activeHeadingId }) {
            activeHeadingId = outlineHeadings.first?.id ?? ""
        }
    }

    private func switchToDocument(_ doc: MarkdownDocument) {
        previewingCloudVersion = nil
        showCloudDiff = false
        cloudRestoreError = nil
        syncFrom(doc)
        refreshCloudVersions(for: doc.id)
    }

    private func exitCloudVersionPreview() {
        withAnimation(DS.springSnappy) {
            previewingCloudVersion = nil
            showCloudDiff = false
            cloudRestoreError = nil
        }
    }

    private func refreshCloudVersions(for docId: UUID) {
        let folder = store.settings.localBackupFolderPath
        let preDir = store.preRestoreSnapshotsDirectoryURL
        let pass = cloudPassphraseOverride.isEmpty ? store.secrets.backupEncryptionPassphrase : cloudPassphraseOverride
        let curTitle = store.document(for: docId)?.title ?? ""
        let curContent = store.document(for: docId)?.content ?? ""
        isScanningCloudVersions = true

        Task.detached(priority: .userInitiated) {
            let result = BackupService.listDocumentCloudVersions(
                for: docId,
                currentTitle: curTitle,
                currentContent: curContent,
                in: folder,
                preRestoreDirectoryURL: preDir,
                passphrase: pass
            )
            await MainActor.run {
                if self.activeDoc?.id == docId {
                    self.cloudScan = result
                }
                self.isScanningCloudVersions = false
            }
        }
    }

    private func restoreSingleDocumentFromCloud(doc: MarkdownDocument, version: DocumentCloudVersion) {
        let pass = cloudPassphraseOverride.isEmpty ? store.secrets.backupEncryptionPassphrase : cloudPassphraseOverride
        do {
            let snapDB = try BackupService.inspectSnapshot(at: version.snapshot.fileURL, passphrase: pass)
            _ = try store.restoreSingleEntityFromSnapshot(
                kind: .document,
                entityId: doc.id,
                from: snapDB,
                snapshotURL: version.snapshot.fileURL,
                passphrase: pass
            )
            if let updated = store.document(for: doc.id) {
                syncFrom(updated)
            }
            exitCloudVersionPreview()
            refreshCloudVersions(for: doc.id)
        } catch {
            cloudRestoreError = error.localizedDescription
        }
    }

    // MARK: - Import / Export Helpers

    private func importMarkdownFiles() {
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
                importMarkdownURLs(panel.urls)
            }
        }
    }

    private func handleDroppedMarkdownProviders(_ providers: [NSItemProvider]) -> Bool {
        let matchingProviders = providers.filter {
            $0.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier)
        }
        guard !matchingProviders.isEmpty else { return false }

        // Gather ALL dropped file URLs first, then import as ONE atomic undoable batch transaction!
        let group = DispatchGroup()
        let lock = NSLock()
        var collectedURLs: [URL] = []

        for provider in matchingProviders {
            group.enter()
            provider.loadItem(forTypeIdentifier: UTType.fileURL.identifier, options: nil) { item, _ in
                defer { group.leave() }
                var resolvedURL: URL? = nil
                if let data = item as? Data {
                    resolvedURL = URL(dataRepresentation: data, relativeTo: nil)
                } else if let url = item as? URL {
                    resolvedURL = url
                }
                guard let url = resolvedURL else { return }
                let ext = url.pathExtension.lowercased()
                guard ["md", "markdown", "mdown", "mkd", "txt"].contains(ext) else { return }
                lock.lock()
                collectedURLs.append(url)
                lock.unlock()
            }
        }

        group.notify(queue: .main) {
            Task { @MainActor in
                importMarkdownURLs(collectedURLs)
            }
        }
        return true
    }

    private func importMarkdownURLs(_ urls: [URL]) {
        let imported = store.importMarkdownFiles(from: urls)
        if let latest = imported.last {
            switchToDocument(latest)
        }
    }

    private func exportMarkdown(_ doc: MarkdownDocument) {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [UTType(filenameExtension: "md") ?? .plainText]
        panel.nameFieldStringValue = "\(doc.title).md"
        panel.begin { response in
            if response == .OK, let url = panel.url {
                Task { @MainActor in
                    do {
                        try store.exportMarkdown(doc, to: url, replacing: true)
                        store.showToast(message: "已导出 Markdown 文件", detail: url.lastPathComponent, accent: .success)
                    } catch {
                        store.showToast(message: "导出失败", detail: error.localizedDescription, accent: .warning)
                    }
                }
            }
        }
    }
}
