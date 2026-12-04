import SwiftUI

struct ArchivedProjectsView: View {
    @EnvironmentObject var store: AppStore

    enum ArchiveSortOrder: String, CaseIterable, Identifiable {
        case recent = "最近更新"
        case progress = "完成度"
        case name = "名称"

        var id: String { rawValue }
    }

    @State private var searchText: String = ""
    @State private var sortOrder: ArchiveSortOrder = .recent

    private var filteredArchived: [Project] {
        let q = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        let matched = store.archivedProjects.filter { p in
            if q.isEmpty { return true }
            return p.name.localizedCaseInsensitiveContains(q)
                || p.summary.localizedCaseInsensitiveContains(q)
                || p.resumeNote.localizedCaseInsensitiveContains(q)
                || p.category.localizedCaseInsensitiveContains(q)
        }
        switch sortOrder {
        case .recent:
            return matched.sorted { $0.updatedAt > $1.updatedAt }
        case .name:
            return matched.sorted { $0.name.localizedCompare($1.name) == .orderedAscending }
        case .progress:
            return matched.sorted { lhs, rhs in
                let ls = store.taskStats(for: lhs.id)
                let rs = store.taskStats(for: rhs.id)
                let lp = ls.total == 0 ? 1.0 : Double(ls.done) / Double(ls.total)
                let rp = rs.total == 0 ? 1.0 : Double(rs.done) / Double(rs.total)
                if lp != rp { return lp > rp }
                return lhs.updatedAt > rhs.updatedAt
            }
        }
    }

    private var totalCompletedTasks: Int {
        store.archivedProjects.reduce(0) { $0 + store.taskStats(for: $1.id).done }
    }

    private var totalLinkedDocuments: Int {
        store.archivedProjects.reduce(0) { $0 + store.documents(for: $1).count }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                // Studio Hero Header
                HStack(alignment: .center, spacing: 12) {
                    ZStack {
                        RoundedRectangle(cornerRadius: 11, style: .continuous)
                            .fill(DS.accentSoft)
                            .frame(width: 38, height: 38)
                        Image(systemName: "archivebox.fill")
                            .font(.system(size: 16, weight: .semibold))
                            .foregroundStyle(DS.accent)
                    }

                    VStack(alignment: .leading, spacing: 2.5) {
                        HStack(spacing: 8) {
                            Text("已归档项目")
                                .font(.system(size: 20, weight: .bold))
                                .foregroundStyle(DS.inkPrimary)
                            Text("\(store.archivedProjects.count)")
                                .font(.system(size: 11.5, weight: .bold))
                                .monospacedDigit()
                                .foregroundStyle(DS.accent)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 2.5)
                                .background(Capsule().fill(DS.accentSoft))
                        }
                        Text("已完成或暂告一段落的项目会完整沉淀在此，任务时间线与关联文档随时可恢复推进")
                            .font(.system(size: 12))
                            .foregroundStyle(DS.inkSecondary)
                    }

                    Spacer()
                }

                // Summary Strip + Search & Sort Bar (when archived projects exist)
                if !store.archivedProjects.isEmpty {
                    HStack(spacing: 10) {
                        archiveMetricChip(icon: "folder.fill", tint: DS.accent, value: "\(store.archivedProjects.count)", label: "已归档")
                        archiveMetricChip(icon: "checkmark.circle.fill", tint: DS.sage, value: "\(totalCompletedTasks)", label: "已完成任务")
                        archiveMetricChip(icon: "doc.text.fill", tint: DS.aiIris, value: "\(totalLinkedDocuments)", label: "关联文档")

                        Spacer(minLength: 8)

                        // Sort Pill Switcher
                        HStack(spacing: 2) {
                            ForEach(ArchiveSortOrder.allCases) { order in
                                let active = sortOrder == order
                                Button {
                                    withAnimation(DS.springSnappy) { sortOrder = order }
                                } label: {
                                    Text(order.rawValue)
                                        .font(.system(size: 11, weight: active ? .semibold : .medium))
                                        .foregroundStyle(active ? DS.inkPrimary : DS.inkSecondary)
                                        .padding(.horizontal, 9)
                                        .padding(.vertical, 5)
                                        .background(
                                            Capsule().fill(active ? DS.surfaceElevated : Color.clear)
                                                .shadow(color: active ? Color.black.opacity(0.05) : .clear, radius: 2, y: 1)
                                        )
                                }
                                .buttonStyle(.plain)
                                .pointingHand()
                            }
                        }
                        .padding(3)
                        .background(Capsule().fill(DS.surfaceMuted))
                        .overlay(Capsule().strokeBorder(DS.borderSubtle, lineWidth: 0.8))

                        // Search Field
                        HStack(spacing: 6) {
                            Image(systemName: "magnifyingglass")
                                .font(.system(size: 11))
                                .foregroundStyle(DS.inkTertiary)
                            TextField("搜索项目或分类…", text: $searchText)
                                .textFieldStyle(.plain)
                                .font(.system(size: 12))
                                .frame(width: 148)
                            if !searchText.isEmpty {
                                Button { searchText = "" } label: {
                                    Image(systemName: "xmark.circle.fill")
                                        .font(.system(size: 11))
                                        .foregroundStyle(DS.inkTertiary)
                                }
                                .buttonStyle(.plain)
                                .pointingHand()
                            }
                        }
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(DS.surface))
                        .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).strokeBorder(DS.borderSubtle, lineWidth: 1))
                    }
                }

                // Main Content
                if store.archivedProjects.isEmpty {
                    archivedEmptyState
                } else if filteredArchived.isEmpty {
                    VStack(spacing: 10) {
                        Image(systemName: "magnifyingglass")
                            .font(.system(size: 22, weight: .medium))
                            .foregroundStyle(DS.inkTertiary)
                        Text("没有找到匹配「\(searchText)」的归档项目")
                            .font(.system(size: 13.5, weight: .semibold))
                            .foregroundStyle(DS.inkSecondary)
                        Button("清除搜索条件") { searchText = "" }
                            .buttonStyle(PillActionButtonStyle(foreground: DS.accent, background: DS.accentSoft, border: DS.accent.opacity(0.25)))
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 56)
                    .craftCard(cornerRadius: DS.radiusLarge)
                } else {
                    LazyVGrid(
                        columns: [GridItem(.flexible(), spacing: 14), GridItem(.flexible(), spacing: 14)],
                        spacing: 14
                    ) {
                        ForEach(filteredArchived) { project in
                            ArchivedProjectCard(
                                project: project,
                                stats: store.taskStats(for: project.id),
                                docCount: store.documents(for: project).count,
                                onOpenBoard: {
                                    withAnimation(DS.springFluid) {
                                        store.selectedDestination = .project(project.id)
                                    }
                                },
                                onRestore: {
                                    store.archiveProject(project.id)
                                },
                                onDelete: {
                                    store.softDeleteProject(project.id)
                                }
                            )
                        }
                    }
                }
            }
            .padding(.horizontal, 24)
            .padding(.top, 26)
            .padding(.bottom, 64)
            .frame(maxWidth: 1020)
            .frame(maxWidth: .infinity)
        }
        .background(DS.canvas)
    }

    private func archiveMetricChip(icon: String, tint: Color, value: String, label: String) -> some View {
        HStack(spacing: 6) {
            Image(systemName: icon)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(tint)
            Text(value)
                .font(.system(size: 12.5, weight: .bold))
                .monospacedDigit()
                .foregroundStyle(DS.inkPrimary)
            Text(label)
                .font(.system(size: 11))
                .foregroundStyle(DS.inkTertiary)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(DS.surface))
        .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).strokeBorder(DS.borderSubtle, lineWidth: 0.9))
    }

    private var archivedEmptyState: some View {
        VStack(spacing: 14) {
            ZStack {
                Circle()
                    .fill(DS.accentSoft.opacity(0.45))
                    .frame(width: 82, height: 82)
                Circle()
                    .fill(DS.accentSoft)
                    .frame(width: 58, height: 58)
                Image(systemName: "archivebox.fill")
                    .font(.system(size: 24, weight: .semibold))
                    .foregroundStyle(DS.accent)
            }

            VStack(spacing: 5) {
                Text("还没有已归档的项目")
                    .font(.system(size: 15.5, weight: .bold))
                    .foregroundStyle(DS.inkPrimary)
                Text("阶段性完成或暂时搁置的项目可以收进这里，让左侧活跃列表始终保持清爽聚焦")
                    .font(.system(size: 12.5))
                    .foregroundStyle(DS.inkSecondary)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 410)
                    .lineSpacing(3)
            }

            HStack(spacing: 6) {
                Text("操作路径")
                    .font(.system(size: 10.5, weight: .bold))
                    .foregroundStyle(DS.accent)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 2.5)
                    .background(Capsule().fill(DS.accentSoft))
                Text("打开项目看板")
                Image(systemName: "chevron.right").font(.system(size: 9, weight: .bold)).foregroundStyle(DS.inkTertiary)
                Text("右上角 •••")
                Image(systemName: "chevron.right").font(.system(size: 9, weight: .bold)).foregroundStyle(DS.inkTertiary)
                Text("归档项目")
            }
            .font(.system(size: 11.5, weight: .medium))
            .foregroundStyle(DS.inkSecondary)
            .padding(.horizontal, 12)
            .padding(.vertical, 7)
            .background(Capsule().fill(DS.surfaceMuted.opacity(0.85)))
            .overlay(Capsule().strokeBorder(DS.borderSubtle, lineWidth: 0.9))
            .padding(.top, 2)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 68)
        .padding(.horizontal, 24)
        .craftCard(cornerRadius: DS.radiusLarge)
    }
}

private struct ArchivedProjectCard: View {
    let project: Project
    let stats: (done: Int, total: Int)
    let docCount: Int
    let onOpenBoard: () -> Void
    let onRestore: () -> Void
    let onDelete: () -> Void

    @State private var isHovered: Bool = false

    private var progress: Double {
        stats.total == 0 ? 1.0 : Double(stats.done) / Double(stats.total)
    }

    private var progressPercentText: String {
        "\(Int(round(progress * 100)))%"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            // Subtle Color Accent Top Hairline
            Rectangle()
                .fill(project.color.color.opacity(isHovered ? 0.78 : 0.48))
                .frame(height: 3)

            VStack(alignment: .leading, spacing: 12) {
                HStack(alignment: .center, spacing: 11) {
                    ZStack {
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .fill(project.color.color.opacity(0.14))
                            .frame(width: 38, height: 38)
                        Image(systemName: project.icon)
                            .font(.system(size: 16, weight: .semibold))
                            .foregroundStyle(project.color.color)
                    }

                    VStack(alignment: .leading, spacing: 3) {
                        HStack(spacing: 6) {
                            Text(project.name)
                                .font(.system(size: 14.5, weight: .bold))
                                .foregroundStyle(DS.inkPrimary)
                                .lineLimit(1)
                            if !project.category.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                                Text(project.category)
                                    .font(.system(size: 10, weight: .semibold))
                                    .foregroundStyle(project.color.color)
                                    .padding(.horizontal, 6.5)
                                    .padding(.vertical, 2)
                                    .background(Capsule().fill(project.color.color.opacity(0.12)))
                            }
                        }
                        HStack(spacing: 8) {
                            Label("已完成 \(stats.done)/\(stats.total)", systemImage: "checkmark.circle")
                                .font(.system(size: 11, weight: .medium))
                                .monospacedDigit()
                                .foregroundStyle(DS.inkSecondary)
                            if docCount > 0 {
                                Label("\(docCount) 篇文档", systemImage: "doc.text")
                                    .font(.system(size: 11))
                                    .foregroundStyle(DS.inkTertiary)
                            }
                            Text("· \(DateHelper.shortDate(project.updatedAt))")
                                .font(.system(size: 11))
                                .foregroundStyle(DS.inkTertiary)
                        }
                    }

                    Spacer()

                    VStack(spacing: 2) {
                        CircularProgressRing(progress: progress, color: project.color.color, lineWidth: 3, size: 28)
                        Text(progressPercentText)
                            .font(.system(size: 9.5, weight: .bold, design: .monospaced))
                            .foregroundStyle(DS.inkTertiary)
                    }
                }

                if !project.summary.isEmpty {
                    Text(project.summary)
                        .font(.system(size: 12))
                        .foregroundStyle(DS.inkSecondary)
                        .lineLimit(2)
                        .lineSpacing(3)
                }

                if !project.resumeNote.isEmpty {
                    HStack(alignment: .top, spacing: 8) {
                        RoundedRectangle(cornerRadius: 1.5)
                            .fill(DS.warmAmber.opacity(0.75))
                            .frame(width: 2.5)
                        VStack(alignment: .leading, spacing: 2) {
                            Text("交接备忘")
                                .font(.system(size: 10, weight: .bold))
                                .foregroundStyle(DS.warmAmber)
                            Text(project.resumeNote)
                                .font(.system(size: 11.5))
                                .foregroundStyle(DS.inkSecondary)
                                .lineLimit(2)
                                .lineSpacing(2)
                        }
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 8)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(DS.surfaceMuted.opacity(0.75)))
                }

                Divider().opacity(0.45)

                HStack(spacing: 8) {
                    Button(action: onOpenBoard) {
                        Label("查看看板", systemImage: "rectangle.3.group")
                    }
                    .buttonStyle(PillActionButtonStyle())

                    Button(action: onRestore) {
                        Label("恢复推进", systemImage: "arrow.uturn.left.circle.fill")
                    }
                    .buttonStyle(PillActionButtonStyle(foreground: DS.accent, background: DS.accentSoft, border: DS.accent.opacity(0.28)))

                    Spacer()

                    Button(action: onDelete) {
                        Image(systemName: "trash")
                            .font(.system(size: 11.5, weight: .medium))
                            .foregroundStyle(isHovered ? DS.danger : DS.inkTertiary)
                            .frame(width: 28, height: 28)
                            .background(Circle().fill(isHovered ? DS.dangerSoft.opacity(0.75) : DS.surfaceMuted.opacity(0.7)))
                    }
                    .buttonStyle(.plain)
                    .pointingHand()
                    .help("移入最近删除")
                }
            }
            .padding(16)
        }
        .clipShape(RoundedRectangle(cornerRadius: DS.radiusLarge, style: .continuous))
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .craftCard(cornerRadius: DS.radiusLarge, isHovered: isHovered)
        .onHover { hovering in withAnimation(.easeOut(duration: 0.14)) { isHovered = hovering } }
    }
}
