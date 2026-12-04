import SwiftUI
import AppKit

/// Layer 2 & 3 Cloud Backup Snapshot Inspector:
/// - Decrypts / inspects plaintext or AES-256-GCM snapshots read-only
/// - Displays full entity diff (Recover / Revert / Remove / Unchanged)
/// - Restores safely by ALWAYS writing an integrity-verified pre-restore safety snapshot first!
struct BackupSnapshotInspectorSheet: View {
    @EnvironmentObject var store: AppStore
    @Environment(\.dismiss) private var dismiss

    let snapshot: BackupSnapshotItem
    var onRestored: () -> Void

    @State private var passphraseInput: String = ""
    @State private var loadedSnapshotDB: PersistedDatabase? = nil
    @State private var diffReport: BackupDiffReport? = nil
    @State private var loadError: String? = nil
    @State private var needsPassphrase: Bool = false
    @State private var isRestoring: Bool = false
    @State private var confirmArmed: Bool = false
    @State private var restoreError: String? = nil
    @State private var singleRestoreBanner: String? = nil

    var body: some View {
        VStack(spacing: 0) {
            BackupSheetHeading(title: "对比与恢复", detail: DateHelper.fullDateTime(snapshot.timestamp) + "  ·  " +
                               (snapshot.isPreRestoreSafety ? "恢复前安全快照" : (snapshot.isEncrypted ? "加密快照" : "明文快照")),
                               icon: "clock.arrow.circlepath")
            // Main Body
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    if needsPassphrase {
                        unlockCard
                    } else if let err = loadError {
                        HStack(spacing: 10) {
                            Image(systemName: "exclamationmark.triangle.fill")
                                .foregroundStyle(DS.danger)
                            Text(err)
                                .font(.system(size: 12.5))
                                .foregroundStyle(DS.inkPrimary)
                        }
                        .padding(14)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(RoundedRectangle(cornerRadius: 12).fill(DS.danger.opacity(0.08)))
                    } else if let report = diffReport {
                        if let banner = singleRestoreBanner {
                            HStack(spacing: 8) {
                                Image(systemName: "checkmark.circle.fill")
                                    .foregroundStyle(DS.sage)
                                Text(banner)
                                    .font(.system(size: 12, weight: .semibold))
                                    .foregroundStyle(DS.inkPrimary)
                                Spacer()
                            }
                            .padding(11)
                            .background(RoundedRectangle(cornerRadius: 10).fill(DS.sageSoft.opacity(0.75)))
                        }

                        // Layer 1 Summary Comparison Strip
                        countsComparisonGrid(report)

                        // Layer 2 Entity Diff Sections (Now supports per-item selective restore!)
                        if !report.hasAnyDifference {
                            HStack(spacing: 10) {
                                Image(systemName: "checkmark.seal.fill")
                                    .font(.system(size: 18))
                                    .foregroundStyle(DS.sage)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text("两份资料的条目一致")
                                        .font(.system(size: 13.5, weight: .semibold))
                                        .foregroundStyle(DS.inkPrimary)
                                    Text("已对比 \(report.unchangedCount) 个项目、任务、文档、想法和会话条目。")
                                        .font(.system(size: 11.5))
                                        .foregroundStyle(DS.inkSecondary)
                                }
                            }
                            .padding(14)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(RoundedRectangle(cornerRadius: 12).fill(DS.sageSoft.opacity(0.65)))
                        } else {
                            if !report.willRecover.isEmpty {
                                diffSection(
                                    title: "恢复后将找回（\(report.willRecover.count) 项）",
                                    subtitle: "当前资料库中缺少以下条目，可逐项恢复。",
                                    icon: "arrow.uturn.backward.circle.fill",
                                    tint: DS.sage,
                                    entries: report.willRecover,
                                    allowSingleRestore: true
                                )
                            }
                            if !report.willRevert.isEmpty {
                                diffSection(
                                    title: "恢复后将回退改动（\(report.willRevert.count) 项）",
                                    subtitle: "以下条目有修改，可选择其中一项恢复到快照版本。",
                                    icon: "clock.arrow.2.circlepath",
                                    tint: DS.warmAmber,
                                    entries: report.willRevert,
                                    allowSingleRestore: true
                                )
                            }
                            if !report.willRemove.isEmpty {
                                diffSection(
                                    title: "快照之后新增的条目（\(report.willRemove.count) 项）",
                                    subtitle: "整库恢复会移除以下条目。逐项恢复会保留它们。",
                                    icon: "minus.circle.fill",
                                    tint: DS.danger,
                                    entries: report.willRemove,
                                    allowSingleRestore: false
                                )
                            }
                            if report.unchangedCount > 0 {
                                Text("另有 \(report.unchangedCount) 项内容完全一致，不受影响。")
                                    .font(.system(size: 11.5))
                                    .foregroundStyle(DS.inkTertiary)
                                    .padding(.leading, 4)
                            }
                        }

                    }

                    if let restoreError {
                        HStack(spacing: 8) {
                            Image(systemName: "xmark.octagon.fill")
                                .foregroundStyle(DS.danger)
                            Text(restoreError)
                                .font(.system(size: 12))
                                .foregroundStyle(DS.danger)
                        }
                        .padding(10)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(RoundedRectangle(cornerRadius: 9).fill(DS.danger.opacity(0.08)))
                    }
                }
                .padding(22)
            }
            .background(DS.canvas)

            Divider()

            if diffReport != nil {
                HStack(alignment: .center, spacing: 8) {
                    Image(systemName: confirmArmed ? "exclamationmark.triangle.fill" : "checkmark.shield")
                        .foregroundStyle(confirmArmed ? DS.danger : DS.sage)
                    Text(confirmArmed ? "将用此快照覆盖当前资料库。继续恢复？" : "恢复前会先保存并校验当前资料库的安全快照。")
                        .font(.system(size: 12, weight: confirmArmed ? .semibold : .regular))
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 22).padding(.vertical, 10)
                .background(confirmArmed ? DS.danger.opacity(0.09) : DS.sageSoft.opacity(0.35))
            }
            HStack(spacing: 14) {
                if loadedSnapshotDB != nil {
                    Button(action: exportSnapshot) { Label("导出快照…", systemImage: "square.and.arrow.up") }
                        .buttonStyle(.borderless)
                }
                Button { NSWorkspace.shared.activateFileViewerSelecting([snapshot.fileURL]) } label: {
                    Label("Finder 定位", systemImage: "folder")
                }.buttonStyle(.borderless).help(snapshot.fileName)
                Spacer()
                Button(confirmArmed ? "返回" : "关闭") {
                    if confirmArmed { confirmArmed = false } else { dismiss() }
                }.keyboardShortcut(.cancelAction)
                if diffReport != nil {
                    Button(isRestoring ? "正在恢复…" : (confirmArmed ? "确认覆盖并恢复" : "恢复此快照…")) {
                        if confirmArmed { performSafeRestore() } else { confirmArmed = true }
                    }.buttonStyle(.borderedProminent).tint(confirmArmed ? DS.danger : DS.sage)
                    .disabled(isRestoring)
                }
            }
            .controlSize(.regular).padding(.horizontal, 22).padding(.vertical, 13)
            .background(DS.surface)
        }
        .frame(width: 620, height: needsPassphrase || (loadError != nil && diffReport == nil) ? 330 :
                (diffReport?.hasAnyDifference == true ? 530 : 442))
        .background(DS.canvas)
        .onAppear {
            passphraseInput = store.secrets.backupEncryptionPassphrase
            loadDiffPreview()
        }
    }

    private var unlockCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                Image(systemName: "lock.fill")
                    .foregroundStyle(DS.sage)
                Text("解锁加密快照")
                    .font(.system(size: 13.5, weight: .bold))
                    .foregroundStyle(DS.inkPrimary)
            }
            Text("输入原备份口令或恢复密钥，或在备份设置中导入恢复密钥。")
                .font(.system(size: 12))
                .foregroundStyle(DS.inkSecondary)

            HStack(spacing: 8) {
                SecureField("输入口令或恢复密钥…", text: $passphraseInput)
                    .textFieldStyle(.plain)
                    .font(.system(size: 13))
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
                    .background(RoundedRectangle(cornerRadius: 9).fill(DS.surface))
                    .overlay(RoundedRectangle(cornerRadius: 9).strokeBorder(DS.borderSubtle, lineWidth: 1))
                    .onSubmit { loadDiffPreview() }

                Button("解锁预览") {
                    loadDiffPreview()
                }
                .buttonStyle(.borderedProminent).tint(DS.sage)
                .disabled(passphraseInput.isEmpty)
            }

            if let loadError {
                Text(loadError)
                    .font(.system(size: 11.5))
                    .foregroundStyle(DS.danger)
            }
        }
        .padding(16)
        .background(RoundedRectangle(cornerRadius: 14).fill(DS.surface))
        .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(DS.borderSubtle, lineWidth: 1))
    }

    private func countsComparisonGrid(_ report: BackupDiffReport) -> some View {
        let items: [(String, Int, Int)] = [
            ("项目", report.currentCounts.projects, report.snapshotCounts.projects),
            ("任务", report.currentCounts.tasks, report.snapshotCounts.tasks),
            ("文档", report.currentCounts.documents, report.snapshotCounts.documents),
            ("想法", report.currentCounts.ideas, report.snapshotCounts.ideas),
            ("AI 会话", report.currentCounts.sessions, report.snapshotCounts.sessions),
            ("打包附件", report.snapshotCounts.attachments, report.snapshotCounts.attachments)
        ]

        return VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("内容对比").font(.system(size: 15, weight: .semibold))
                Spacer()
                Text(ByteCountFormatter.string(fromByteCount: Int64(snapshot.byteCount), countStyle: .file))
                    .foregroundStyle(DS.inkSecondary).help(snapshot.fileName)
            }
            Grid(horizontalSpacing: 8, verticalSpacing: 9) {
                GridRow {
                    Color.clear.gridCellUnsizedAxes([.horizontal, .vertical])
                    ForEach(items, id: \.0) { label, _, _ in
                        Text(label).frame(maxWidth: .infinity)
                    }
                }.font(.system(size: 11, weight: .medium)).foregroundStyle(DS.inkSecondary)
                Divider()
                GridRow {
                    Text("当前资料库").gridColumnAlignment(.leading)
                    ForEach(items, id: \.0) { label, current, _ in
                        Text(label == "打包附件" ? "—" : String(current))
                    }
                }.foregroundStyle(DS.inkSecondary)
                GridRow {
                    Text("所选快照")
                    ForEach(items, id: \.0) { _, current, saved in
                        Text(String(saved)).foregroundStyle(current == saved ? DS.inkPrimary : DS.sage)
                    }
                }.fontWeight(.semibold)
            }
            .font(.system(size: 12)).monospacedDigit().padding(15)
            .background(RoundedRectangle(cornerRadius: 11).fill(DS.surface))
            .overlay(RoundedRectangle(cornerRadius: 11).strokeBorder(DS.borderSubtle))
            Text(snapshot.fileName).font(.system(size: 10.5, design: .monospaced))
                .foregroundStyle(DS.inkSecondary).lineLimit(1).truncationMode(.middle).help(snapshot.fileName)
        }
    }

    private func diffSection(
        title: String,
        subtitle: String,
        icon: String,
        tint: Color,
        entries: [BackupDiffEntry],
        allowSingleRestore: Bool
    ) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 7) {
                Image(systemName: icon)
                    .font(.system(size: 13))
                    .foregroundStyle(tint)
                VStack(alignment: .leading, spacing: 1) {
                    Text(title)
                        .font(.system(size: 12.5, weight: .bold))
                        .foregroundStyle(DS.inkPrimary)
                    Text(subtitle)
                        .font(.system(size: 11))
                        .foregroundStyle(DS.inkTertiary)
                }
            }

            VStack(spacing: 5) {
                ForEach(entries.prefix(24)) { entry in
                    HStack(spacing: 8) {
                        Text(entry.entityKind)
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(tint)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(Capsule().fill(tint.opacity(0.13)))
                        Text(entry.title)
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(DS.inkPrimary)
                            .lineLimit(1)
                        Spacer()
                        if let d = entry.detail {
                            Text(d)
                                .font(.system(size: 10.5))
                                .foregroundStyle(DS.inkTertiary)
                                .lineLimit(1)
                        }
                        if allowSingleRestore,
                           let kind = entry.kind,
                           let uuid = entry.entityUUID,
                           loadedSnapshotDB != nil {
                            Button {
                                performSingleEntityRestore(kind: kind, entityId: uuid)
                            } label: {
                                Text("仅恢复此项")
                                    .font(.system(size: 10.5, weight: .semibold))
                                    .foregroundStyle(DS.accent)
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 3)
                                    .background(RoundedRectangle(cornerRadius: 6).fill(DS.accentSoft))
                            }
                            .buttonStyle(.plain)
                            .pointingHand()
                            .disabled(isRestoring)
                            .help(kind == .project ? "仅恢复此项目及其全部关联任务，不影响其他数据" : "仅恢复此条数据，不影响其他项目和文档")
                        }
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(RoundedRectangle(cornerRadius: 8).fill(DS.surface))
                }
                if entries.count > 24 {
                    Text("还有 \(entries.count - 24) 项同类变更…")
                        .font(.system(size: 11))
                        .foregroundStyle(DS.inkTertiary)
                        .padding(.top, 2)
                }
            }
        }
        .padding(13)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 12).fill(tint.opacity(0.055)))
        .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(tint.opacity(0.22), lineWidth: 1))
    }

    private func exportSnapshot() {
        let encrypt = store.settings.backupEncryptionEnabled || snapshot.isEncrypted
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "Looma-完整快照." + (encrypt ? "looma.enc" : "json")
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            try store.exportBackupSnapshot(snapshot.fileURL, to: url, passphrase: passphraseInput, replacing: true)
            singleRestoreBanner = "已导出可独立恢复的完整快照。"
        } catch { restoreError = error.localizedDescription }
    }

    private func loadDiffPreview() {
        loadError = nil
        do {
            let snapDB = try BackupService.inspectSnapshot(at: snapshot.fileURL, passphrase: passphraseInput)
            loadedSnapshotDB = snapDB
            let curDB = store.currentPersistedDatabaseSnapshot()
            diffReport = BackupService.computeDiff(current: curDB, snapshot: snapDB)
            needsPassphrase = false
        } catch let err as BackupCryptoError {
            loadedSnapshotDB = nil
            needsPassphrase = true
            loadError = passphraseInput.isEmpty ? nil : err.localizedDescription
        } catch {
            loadedSnapshotDB = nil
            if snapshot.isEncrypted {
                needsPassphrase = true
                loadError = passphraseInput.isEmpty ? nil : "口令不正确或快照已损坏"
            } else {
                loadError = "读取快照失败：\(error.localizedDescription)"
            }
        }
    }

    private func performSingleEntityRestore(kind: BackupDiffEntityKind, entityId: UUID) {
        guard let snapDB = loadedSnapshotDB else { return }
        restoreError = nil
        do {
            let msg = try store.restoreSingleEntityFromSnapshot(
                kind: kind,
                entityId: entityId,
                from: snapDB,
                snapshotURL: snapshot.fileURL,
                passphrase: passphraseInput.isEmpty ? nil : passphraseInput
            )
            singleRestoreBanner = msg
            let curDB = store.currentPersistedDatabaseSnapshot()
            diffReport = BackupService.computeDiff(current: curDB, snapshot: snapDB)
            onRestored()
        } catch {
            restoreError = "单项恢复失败：\(error.localizedDescription)"
        }
    }

    private func performSafeRestore() {
        isRestoring = true
        restoreError = nil
        do {
            let safetyURL = try store.restoreFromBackupSnapshot(
                at: snapshot.fileURL,
                passphrase: passphraseInput.isEmpty ? nil : passphraseInput,
                createSafetySnapshot: true,
                preserveLocalAuthority: true
            )
            isRestoring = false
            let detail = safetyURL.map { "恢复前已自动保存安全备份：\($0.lastPathComponent)" } ?? "资料库已回滚至目标快照"
            store.showToast(
                message: "已安全恢复至 \(DateHelper.fullDateTime(snapshot.timestamp)) 快照",
                detail: detail,
                accent: .success,
                canUndo: false
            )
            onRestored()
            dismiss()
        } catch {
            isRestoring = false
            restoreError = "恢复未执行：\(error.localizedDescription)"
        }
    }
}
