import Combine
import Foundation

/// Automatic, rule-based (NO AI) per-project document sync.
///
/// - Every project (active or archived) owns exactly ONE system-managed document (`autoProjectId`).
/// - Any add / update / delete of projects, tasks, ideas or linked documents re-renders it (debounced).
/// - Project moved to trash → its document follows into trash; restored → document restored;
///   permanently deleted → document permanently removed.
/// - Content below `## 我的笔记` is preserved verbatim across rewrites.
/// - Writes happen OUTSIDE undo transactions and never bump `mutationEpoch`, so undo stays precise.
extension AppStore {
    /// Active (non-deleted) auto document for a project, if any.
    func autoProjectDocument(for projectId: UUID) -> MarkdownDocument? {
        documents.first { $0.autoProjectId == projectId && !$0.isDeleted }
    }

    func startProjectDocAutoSync(debounceMilliseconds: Int = 800) {
        guard projectDocSyncCancellable == nil else { return }
        let settingsKey = $settings
            .map { s in "\(s.autoProjectDocsEnabled)|" + s.kanbanColumns.map { "\($0.kind.rawValue)=\($0.title)" }.joined(separator: ",") }
            .removeDuplicates()
        projectDocSyncCancellable = Publishers.CombineLatest4($projects, $tasks, $ideas, $documents)
            .map { _ in () }
            .combineLatest(settingsKey)
            .debounce(for: .milliseconds(debounceMilliseconds), scheduler: DispatchQueue.main)
            .sink { [weak self] _ in
                Task { @MainActor [weak self] in
                    self?.syncProjectDocuments()
                }
            }
    }

    func stopProjectDocAutoSync() {
        projectDocSyncCancellable?.cancel()
        projectDocSyncCancellable = nil
    }

    /// Brings every project's auto document in line with current data. Returns number of documents written/removed.
    @discardableResult
    func syncProjectDocuments(now: Date = Date()) -> Int {
        guard settings.autoProjectDocsEnabled, !isStorageWriteLocked else { return 0 }

        var docs = documents
        var dirty: [UUID] = []
        var removed: [UUID] = []

        let projectIds = Set(projects.map(\.id))
        var indexByProject: [UUID: Int] = [:]
        var duplicateIndices: [Int] = []
        for (i, d) in docs.enumerated() {
            guard let pid = d.autoProjectId else { continue }
            if indexByProject[pid] == nil {
                indexByProject[pid] = i
            } else {
                duplicateIndices.append(i)
            }
        }

        let docsById = Dictionary(docs.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        let liveTasksByProject = Dictionary(grouping: tasks.filter { !$0.isDeleted }, by: \.projectId)

        for p in projects {
            let existingIdx = indexByProject[p.id]

            if p.isDeleted {
                if let i = existingIdx, !docs[i].isDeleted {
                    docs[i].isDeleted = true
                    docs[i].deletedAt = p.deletedAt ?? now
                    dirty.append(docs[i].id)
                }
                continue
            }

            let idea = ideas.first { !$0.isDeleted && ($0.convertedProjectId == p.id || $0.id == p.originIdeaId) }
            let linked = p.linkedDocumentIds.compactMap { docsById[$0] }.filter { $0.autoProjectId == nil }
            let existingContent = existingIdx.map { docs[$0].content }
            let head = ProjectDocGenerator.renderHead(ProjectDocGenerator.Input(
                project: p,
                tasks: liveTasksByProject[p.id] ?? [],
                idea: idea,
                linkedDocuments: linked,
                columns: settings.kanbanColumns,
                now: now
            ))
            let title = ProjectDocGenerator.title(for: p)

            if let i = existingIdx {
                var touched = false
                if docs[i].isDeleted {
                    docs[i].isDeleted = false
                    docs[i].deletedAt = nil
                    touched = true
                }
                if docs[i].title != title {
                    docs[i].title = title
                    touched = true
                }
                if ProjectDocGenerator.existingHead(of: docs[i].content) != head {
                    docs[i].content = ProjectDocGenerator.compose(head: head, existing: existingContent)
                    touched = true
                }
                if touched {
                    docs[i].updatedAt = now
                    dirty.append(docs[i].id)
                }
            } else {
                let doc = MarkdownDocument(
                    title: title,
                    content: ProjectDocGenerator.compose(head: head, existing: nil),
                    createdAt: now,
                    updatedAt: now,
                    autoProjectId: p.id
                )
                docs.append(doc)
                dirty.append(doc.id)
            }
        }

        // Projects permanently removed (or stray duplicates) → drop their auto documents for good.
        var dropIndices = Set(duplicateIndices)
        for (i, d) in docs.enumerated() {
            if let pid = d.autoProjectId, !projectIds.contains(pid) { dropIndices.insert(i) }
        }
        if !dropIndices.isEmpty {
            removed = dropIndices.map { docs[$0].id }
            docs = docs.enumerated().filter { !dropIndices.contains($0.offset) }.map(\.element)
        }

        guard !dirty.isEmpty || !removed.isEmpty else { return 0 }

        documents = docs
        if let sel = selectedDocumentId, removed.contains(sel) || docs.first(where: { $0.id == sel })?.isDeleted == true {
            selectedDocumentId = activeDocuments.first?.id
        }
        let removedSet = Set(removed)
        for id in dirty where !removedSet.contains(id) { saveDocumentShard(id) }
        for id in removed { deleteDocumentShard(id) }
        if !settings.hasPendingChanges { settings.hasPendingChanges = true }
        return dirty.count + removed.count
    }
}
