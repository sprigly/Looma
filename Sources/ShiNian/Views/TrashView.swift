import SwiftUI

struct TrashView: View {
    @EnvironmentObject var store: AppStore

    @State private var selectedKind: TrashItemKind? = nil
    @State private var searchText: String = ""
    @State private var confirmEmpty: Bool = false

    private var filteredEntries: [TrashEntry] {
        let q = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        return store.trashEntries.filter { entry in
            if let kind = selectedKind, entry.kind != kind { return false }
            if q.isEmpty { return true }
            return entry.title.localizedCaseInsensitiveContains(q)
                || entry.subtitle.localizedCaseInsensitiveContains(q)
                || entry.kind.rawValue.localizedCaseInsensitiveContains(q)
        }
    }

    private func count(for kind: TrashItemKind) -> Int {
        store.trashEntries.filter { $0.kind == kind }.count
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                // Studio Hero Header (Consistent 20pt Typography + Tinted Badge)
                HStack(alignment: .center, spacing: 12) {
                    ZStack {
                        RoundedRectangle(cornerRadius: 11, style: .continuous)
                            .fill(store.trashEntries.isEmpty ? DS.sageSoft : DS.dangerSoft)
                            .frame(width: 38, height: 38)
                        Image(systemName: store.trashEntries.isEmpty ? "checkmark.shield.fill" : "trash.fill")
                            .font(.system(size: 16, weight: .semibold))
                            .foregroundStyle(store.trashEntries.isEmpty ? DS.sage : DS.danger)
                    }

                    VStack(alignment: .leading, spacing: 2.5) {
                        HStack(spacing: 8) {
                            Text("最近删除")
                                .font(.system(size: 20, weight: .bold))
                                .foregroundStyle(DS.inkPrimary)
                            Text("\(store.trashEntries.count)")
                                .font(.system(size: 11.5, weight: .bold))
                                .monospacedDigit()
                                .foregroundStyle(store.trashEntries.isEmpty ? DS.sage : DS.danger)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 2.5)
                                .background(Capsule().fill(store.trashEntries.isEmpty ? DS.sageSoft : DS.dangerSoft))
                            Text("保留 \(store.settings.trashRetentionDays) 天")
                                .font(.system(size: 10.5, weight: .semibold))
                                .foregroundStyle(DS.inkSecondary)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 2.5)
                                .background(Capsule().fill(DS.surfaceMuted))
                        }
                        Text("本地无损安全网：包括 AI 执行的删除也会先进入此处，还原时不会覆盖期间新增的内容")
                            .font(.system(size: 12))
                            .foregroundStyle(DS.inkSecondary)
                    }

                    Spacer()

                    if !store.trashEntries.isEmpty {
                        HStack(spacing: 8) {
                            Button {
                                restoreFilteredEntries()
                            } label: {
                                Label(selectedKind == nil && searchText.isEmpty ? "全部恢复" : "恢复筛选结果", systemImage: "arrow.uturn.backward.circle.fill")
                            }
                            .buttonStyle(PillActionButtonStyle(foreground: DS.sage, background: DS.sageSoft, border: DS.sage.opacity(0.28)))
                            .disabled(filteredEntries.isEmpty)

                            Button {
                                confirmEmpty = true
                            } label: {
                                Label("清空最近删除", systemImage: "trash.slash")
                            }
                            .buttonStyle(PillActionButtonStyle(foreground: DS.danger, background: DS.dangerSoft, border: DS.danger.opacity(0.26)))
                            .alert("确认彻底清空最近删除？", isPresented: $confirmEmpty) {
                                Button("取消", role: .cancel) {}
                                Button("彻底清空", role: .destructive) {
                                    store.emptyTrash()
                                }
                            } message: {
                                Text("此操作不可撤销。彻底清除仅可由你手动确认执行，AI 永远无法绕过确认物理删除。")
                            }
                        }
                    }
                }

                // Category Filter Pills & Inline Search (only when items exist)
                if !store.trashEntries.isEmpty {
                    HStack(spacing: 8) {
                        HStack(spacing: 3) {
                            trashFilterChip(title: "全部", count: store.trashEntries.count, isSelected: selectedKind == nil) {
                                selectedKind = nil
                            }
                            ForEach(TrashItemKind.allCases) { kind in
                                let cnt = count(for: kind)
                                if cnt > 0 {
                                    trashFilterChip(title: kind.rawValue, count: cnt, isSelected: selectedKind == kind) {
                                        selectedKind = kind
                                    }
                                }
                            }
                        }
                        .padding(3.5)
                        .background(Capsule().fill(DS.surfaceMuted))
                        .overlay(Capsule().strokeBorder(DS.borderSubtle, lineWidth: 0.8))

                        Spacer()

                        HStack(spacing: 6) {
                            Image(systemName: "magnifyingglass")
                                .font(.system(size: 11))
                                .foregroundStyle(DS.inkTertiary)
                            TextField("搜索已删除条目…", text: $searchText)
                                .textFieldStyle(.plain)
                                .font(.system(size: 12))
                                .frame(width: 165)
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
                if store.trashEntries.isEmpty {
                    trashEmptyState
                } else if filteredEntries.isEmpty {
                    VStack(spacing: 10) {
                        Image(systemName: "magnifyingglass")
                            .font(.system(size: 22, weight: .medium))
                            .foregroundStyle(DS.inkTertiary)
                        Text("当前筛选条件下没有找到已删除条目")
                            .font(.system(size: 13.5, weight: .semibold))
                            .foregroundStyle(DS.inkSecondary)
                        Button("显示全部条目") {
                            selectedKind = nil
                            searchText = ""
                        }
                        .buttonStyle(PillActionButtonStyle(foreground: DS.accent, background: DS.accentSoft, border: DS.accent.opacity(0.25)))
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 54)
                    .craftCard(cornerRadius: DS.radiusLarge)
                } else {
                    VStack(spacing: 9) {
                        ForEach(filteredEntries) { entry in
                            TrashItemRow(
                                entry: entry,
                                onRestore: { store.restoreTrashEntry(entry) },
                                onPermanentDelete: { store.permanentlyDeleteTrashEntry(entry) }
                            )
                        }
                    }
                }

                // Sleek Single-Line Safety & Cloud Disaster Recovery Strip
                HStack(spacing: 10) {
                    Image(systemName: "shield.checkered")
                        .font(.system(size: 13.5, weight: .semibold))
                        .foregroundStyle(DS.accent)
                    Text("本地软删除已保护最近 \(store.settings.trashRetentionDays) 天记录；如需跨设备云端多版本历史回滚，可前往设置按需启用云备份。")
                        .font(.system(size: 11.5))
                        .foregroundStyle(DS.inkSecondary)
                    Spacer()
                    Button {
                        withAnimation(DS.springFluid) {
                            store.selectedSettingsTab = "backup"
                            store.selectedDestination = .settings
                        }
                    } label: {
                        HStack(spacing: 4) {
                            Text("云备份设置")
                            Image(systemName: "arrow.right")
                                .font(.system(size: 10, weight: .bold))
                        }
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(DS.accent)
                    }
                    .buttonStyle(.plain)
                    .pointingHand()
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 11)
                .background(RoundedRectangle(cornerRadius: 11, style: .continuous).fill(DS.accentSoft.opacity(0.45)))
                .overlay(RoundedRectangle(cornerRadius: 11, style: .continuous).strokeBorder(DS.accent.opacity(0.20), lineWidth: 1))
            }
            .padding(.horizontal, 24)
            .padding(.top, 26)
            .padding(.bottom, 64)
            .frame(maxWidth: 960)
            .frame(maxWidth: .infinity)
        }
        .background(DS.canvas)
    }

    private func restoreFilteredEntries() {
        let targets = filteredEntries
        for entry in targets {
            store.restoreTrashEntry(entry)
        }
    }

    private func trashFilterChip(title: String, count: Int, isSelected: Bool, action: @escaping () -> Void) -> some View {
        Button {
            withAnimation(DS.springSnappy) { action() }
        } label: {
            HStack(spacing: 4.5) {
                Text(title)
                    .font(.system(size: 11.5, weight: isSelected ? .semibold : .medium))
                Text("\(count)")
                    .font(.system(size: 10, weight: .bold))
                    .monospacedDigit()
                    .foregroundStyle(isSelected ? DS.accent : DS.inkTertiary)
            }
            .foregroundStyle(isSelected ? DS.inkPrimary : DS.inkSecondary)
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .background(
                Capsule().fill(isSelected ? DS.surfaceElevated : Color.clear)
                    .shadow(color: isSelected ? Color.black.opacity(0.05) : .clear, radius: 2, y: 1)
            )
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .pointingHand()
    }

    private var trashEmptyState: some View {
        VStack(spacing: 14) {
            ZStack {
                Circle()
                    .fill(DS.sageSoft.opacity(0.48))
                    .frame(width: 84, height: 84)
                Circle()
                    .fill(DS.sageSoft)
                    .frame(width: 60, height: 60)
                Image(systemName: "checkmark.shield.fill")
                    .font(.system(size: 26, weight: .semibold))
                    .foregroundStyle(DS.sage)
            }

            VStack(spacing: 5) {
                Text("最近删除是空的")
                    .font(.system(size: 15.5, weight: .bold))
                    .foregroundStyle(DS.inkPrimary)
                Text("一切井然有序。未来删除的项目、任务、想法或文档都会在这里安全留存 \(store.settings.trashRetentionDays) 天，随时可无损找回。")
                    .font(.system(size: 12.5))
                    .foregroundStyle(DS.inkSecondary)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 420)
                    .lineSpacing(3)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 72)
        .padding(.horizontal, 24)
        .craftCard(cornerRadius: DS.radiusLarge)
    }
}

private struct TrashItemRow: View {
    let entry: TrashEntry
    let onRestore: () -> Void
    let onPermanentDelete: () -> Void

    @State private var isHovered = false
    @State private var confirmDelete = false

    private var kindTint: Color {
        switch entry.kind {
        case .project: return DS.accent
        case .task: return DS.aiIris
        case .idea: return DS.warmAmber
        case .document: return DS.sage
        }
    }

    private var isExpiringSoon: Bool {
        entry.daysRemaining <= 5
    }

    var body: some View {
        HStack(spacing: 13) {
            ZStack {
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(kindTint.opacity(0.13))
                    .frame(width: 38, height: 38)
                Image(systemName: entry.kind.icon)
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(kindTint)
            }

            VStack(alignment: .leading, spacing: 3.5) {
                HStack(spacing: 7) {
                    Text(entry.kind.rawValue)
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(kindTint)
                        .padding(.horizontal, 6.5)
                        .padding(.vertical, 2)
                        .background(Capsule().fill(kindTint.opacity(0.12)))
                    Text(entry.title)
                        .font(.system(size: 13.5, weight: .semibold))
                        .foregroundStyle(DS.inkPrimary)
                        .lineLimit(1)
                }

                HStack(spacing: 6) {
                    if !entry.subtitle.isEmpty {
                        Text(entry.subtitle)
                            .lineLimit(1)
                    }
                    Text("· 删除于 \(DateHelper.shortDate(entry.deletedAt))")
                }
                .font(.system(size: 11.5))
                .foregroundStyle(DS.inkSecondary)
            }

            Spacer(minLength: 8)

            HStack(spacing: 4) {
                Image(systemName: "clock")
                    .font(.system(size: 10, weight: .semibold))
                Text("剩余 \(entry.daysRemaining) 天")
                    .font(.system(size: 11, weight: .semibold))
                    .monospacedDigit()
            }
            .foregroundStyle(isExpiringSoon ? DS.danger : DS.warmAmber)
            .padding(.horizontal, 9)
            .padding(.vertical, 4.5)
            .background(Capsule().fill(isExpiringSoon ? DS.dangerSoft : DS.warmAmberSoft))

            Button(action: onRestore) {
                Label("无损恢复", systemImage: "arrow.uturn.backward")
            }
            .buttonStyle(PillActionButtonStyle(foreground: .white, background: DS.sage, border: .clear))

            Button {
                confirmDelete = true
            } label: {
                Image(systemName: "trash")
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(isHovered ? DS.danger : DS.inkTertiary)
                    .frame(width: 30, height: 30)
                    .background(Circle().fill(isHovered ? DS.dangerSoft : DS.surfaceMuted))
            }
            .buttonStyle(.plain)
            .pointingHand()
            .help("彻底删除「\(entry.title)」")
            .alert("确认彻底删除「\(entry.title)」？", isPresented: $confirmDelete) {
                Button("取消", role: .cancel) {}
                Button("彻底删除", role: .destructive, action: onPermanentDelete)
            } message: {
                Text("彻底删除后将无法从本地「最近删除」找回。")
            }
        }
        .padding(.horizontal, 15)
        .padding(.vertical, 13)
        .craftCard(cornerRadius: DS.radiusLarge, isHovered: isHovered)
        .onHover { hovering in withAnimation(.easeOut(duration: 0.14)) { isHovered = hovering } }
    }
}
