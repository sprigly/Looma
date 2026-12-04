import SwiftUI
import AppKit

struct BackupEncryptionControls: View {
    @EnvironmentObject var store: AppStore
    @State private var usePassword = false
    @State private var password = ""
    @State private var feedback = ""
    var didBackup: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .center, spacing: 11) {
                ZStack {
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(store.settings.backupEncryptionEnabled ? DS.sageSoft : DS.surfaceMuted)
                        .frame(width: 36, height: 36)
                    Image(systemName: store.settings.backupEncryptionEnabled ? "lock.shield.fill" : "lock.shield")
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(store.settings.backupEncryptionEnabled ? DS.sage : DS.inkSecondary)
                }

                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 7) {
                        Text("端到端备份加密")
                            .font(.system(size: 14.5, weight: .bold))
                            .foregroundStyle(DS.inkPrimary)
                        Text(store.settings.backupEncryptionEnabled ? "AES-256-GCM 已开启" : "当前明文")
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(store.settings.backupEncryptionEnabled ? DS.sage : DS.inkTertiary)
                            .padding(.horizontal, 7)
                            .padding(.vertical, 2)
                            .background(Capsule().fill(store.settings.backupEncryptionEnabled ? DS.sageSoft : DS.surfaceMuted))
                    }
                    Text("备份前在本机加密，本地工作区保持明文可读写。")
                        .font(.system(size: 11.5))
                        .foregroundStyle(DS.inkSecondary)
                }
                Spacer(minLength: 8)
                Toggle("加密备份", isOn: Binding(get: { store.settings.backupEncryptionEnabled }, set: setEnabled))
                    .labelsHidden().toggleStyle(.switch).tint(DS.sage)
                    .accessibilityLabel("加密备份")
                    .disabled(store.isBackupRunning || (usePassword && password.trimmingCharacters(in: .whitespacesAndNewlines).count < BackupCrypto.minimumPassphraseLength && !store.settings.backupEncryptionEnabled))
            }

            if !store.settings.backupEncryptionEnabled {
                HStack(spacing: 10) {
                    methodButton(title: "本机密钥（免口令）", detail: "自动生成本机密钥，仅存于当前设备", icon: "key.fill", passwordMode: false)
                    methodButton(title: "自定义口令", detail: "使用独立口令加密，恢复时输入口令", icon: "ellipsis.rectangle.fill", passwordMode: true)
                }
                if usePassword {
                    SecureField("输入至少 8 位的备份口令", text: $password)
                        .textFieldStyle(.plain)
                        .font(.system(size: 12.5))
                        .padding(.horizontal, 12)
                        .padding(.vertical, 8.5)
                        .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(DS.surfaceMuted.opacity(0.7)))
                        .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).strokeBorder(DS.borderMedium, lineWidth: 0.9).allowsHitTesting(false))
                        .accessibilityLabel("备份口令")
                }
            } else if let id = store.settings.backupDeviceKeyID, !BackupDeviceKey.hasKey(id) {
                HStack(alignment: .top, spacing: 9) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(.system(size: 13))
                        .foregroundStyle(DS.warmAmber)
                        .padding(.top, 1)
                    VStack(alignment: .leading, spacing: 5) {
                        Text("当前设备缺少对应的本机备份密钥")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(DS.inkPrimary)
                        Text("如需解锁已有加密快照，请导入对应恢复密钥；也可直接生成新密钥用于后续备份。")
                            .font(.system(size: 11))
                            .foregroundStyle(DS.inkSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                        Button {
                            regenerateLocalKey()
                        } label: {
                            Label("生成本机密钥", systemImage: "key.radiowaves.forward.fill")
                        }
                        .buttonStyle(PillActionButtonStyle(foreground: .white, background: DS.warmAmber, border: .clear))
                        .padding(.top, 2)
                    }
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 10)
                .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(DS.warmAmberSoft.opacity(0.65)))
                .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(DS.warmAmberBorder, lineWidth: 0.8).allowsHitTesting(false))
            } else {
                HStack(spacing: 8) {
                    Image(systemName: "checkmark.seal.fill")
                        .font(.system(size: 13))
                        .foregroundStyle(DS.sage)
                    Text(store.settings.backupDeviceKeyID != nil
                         ? "已使用本机密钥自动加密"
                         : "已使用自定义口令加密")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(DS.inkPrimary)
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 9)
                .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(DS.sageSoft.opacity(0.55)))
                .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(DS.sage.opacity(0.22), lineWidth: 0.8).allowsHitTesting(false))
            }

            Divider().opacity(0.55)

            HStack(spacing: 8) {
                if store.settings.backupEncryptionEnabled,
                   let id = store.settings.backupDeviceKeyID,
                   BackupDeviceKey.hasKey(id) {
                    Button(action: exportKey) {
                        Label("导出恢复密钥…", systemImage: "square.and.arrow.up")
                    }
                    .buttonStyle(PillActionButtonStyle(foreground: DS.sage, background: DS.sageSoft, border: DS.sage.opacity(0.25)))
                }
                Button(action: importKey) {
                    Label("导入已有恢复密钥…", systemImage: "key")
                }
                .buttonStyle(PillActionButtonStyle(foreground: DS.inkSecondary, background: DS.surfaceMuted, border: DS.borderSubtle))
                .disabled(store.isBackupRunning)

                Spacer()

                if store.settings.backupEncryptionEnabled && store.settings.backupDeviceKeyID != nil {
                    Text("换机或重装系统后凭此密钥解锁")
                        .font(.system(size: 11))
                        .foregroundStyle(DS.inkTertiary)
                }
            }

            if !feedback.isEmpty {
                HStack(spacing: 6) {
                    Image(systemName: "info.circle.fill")
                        .font(.system(size: 11))
                        .foregroundStyle(DS.accent)
                    Text(feedback)
                        .font(.system(size: 11.5))
                        .foregroundStyle(DS.inkSecondary)
                        .textSelection(.enabled)
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(DS.surfaceMuted.opacity(0.65)))
            }
        }
        .onAppear {
            usePassword = store.settings.backupDeviceKeyID == nil && !store.secrets.backupEncryptionPassphrase.isEmpty
            password = store.secrets.backupEncryptionPassphrase
        }
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .craftCard(cornerRadius: DS.radiusLarge)
    }

    private func methodButton(title: String, detail: String, icon: String, passwordMode: Bool) -> some View {
        let selected = usePassword == passwordMode
        return Button {
            withAnimation(DS.springSnappy) {
                usePassword = passwordMode
            }
        } label: {
            HStack(spacing: 10) {
                ZStack {
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(selected ? DS.sageSoft : DS.surfaceMuted)
                        .frame(width: 28, height: 28)
                    Image(systemName: icon)
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundStyle(selected ? DS.sage : DS.inkTertiary)
                }
                VStack(alignment: .leading, spacing: 2.5) {
                    Text(title).font(.system(size: 12.5, weight: .semibold)).foregroundStyle(DS.inkPrimary)
                    Text(detail).font(.system(size: 10.5)).foregroundStyle(DS.inkSecondary).lineLimit(1)
                }
                Spacer(minLength: 3)
                Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 14.5))
                    .foregroundStyle(selected ? DS.sage : DS.borderMedium)
            }
            .padding(.horizontal, 12).padding(.vertical, 10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(selected ? DS.sageSoft.opacity(0.45) : DS.surfaceMuted.opacity(0.42)))
            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(selected ? DS.sage.opacity(0.45) : DS.borderSubtle, lineWidth: selected ? 1.2 : 0.9))
            .contentShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        }
        .buttonStyle(TactileButtonStyle(scale: 0.985))
        .accessibilityLabel(title).accessibilityValue(selected ? "已选择" : "未选择")
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private func setEnabled(_ enabled: Bool) {
        guard !store.isBackupRunning else { return }
        do {
            try store.setBackupEncryption(enabled, password: usePassword ? password : nil)
            feedback = enabled ? "已启用备份加密。" : "之后的备份使用明文，已有加密快照仍可解锁。"
            if enabled && store.isBackupDestinationConfigured {
                Task {
                    let result = await store.performBackupSnapshot()
                    feedback = "\(result.message) · \(result.detail)"
                    didBackup()
                }
            }
        } catch { feedback = error.localizedDescription }
    }

    private func exportKey() {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "Looma-备份恢复密钥.txt"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            try store.exportBackupKey(to: url, replacing: true)
            feedback = "恢复密钥已导出。"
        } catch { feedback = error.localizedDescription }
    }

    private func regenerateLocalKey() {
        guard !store.isBackupRunning else { return }
        do {
            try store.setBackupEncryption(true, password: nil)
            feedback = "已生成新的本机备份密钥。"
            didBackup()
        } catch {
            feedback = error.localizedDescription
        }
    }

    private func importKey() {
        let panel = NSOpenPanel()
        panel.prompt = "导入恢复密钥"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            try store.importBackupKey(from: url)
            usePassword = false
            feedback = "恢复密钥已导入。"
            didBackup()
        } catch { feedback = error.localizedDescription }
    }
}

/// Layered document silhouettes echo the versions kept in a backup folder.
struct BackupStorageIllustration: View {
    var body: some View {
        ZStack {
            ForEach(0..<3) { index in
                RoundedRectangle(cornerRadius: 10)
                    .fill(Color(red: 0.67, green: 0.88, blue: 0.77).opacity(0.09 + Double(index) * 0.03))
                    .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(.white.opacity(0.22), lineWidth: 1))
                    .frame(width: 80, height: 64)
                    .rotationEffect(.degrees(Double(index - 1) * 9))
                    .offset(x: CGFloat(index - 1) * 10, y: CGFloat(index - 1) * 5)
            }
            Image(systemName: "icloud.and.arrow.up")
                .font(.system(size: 31, weight: .light))
                .foregroundStyle(Color(red: 0.83, green: 0.97, blue: 0.88))
                .offset(x: 10, y: 5)
        }.frame(width: 134, height: 88)
    }
}

struct BackupSheetHeading: View {
    let title: String
    let detail: String
    let icon: String

    var body: some View {
        HStack(spacing: 14) {
            Image(systemName: icon)
                .font(.system(size: 22, weight: .regular))
                .frame(width: 44, height: 44)
                .background(RoundedRectangle(cornerRadius: 12).fill(.white.opacity(0.1)))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 5) {
                Text(title).font(.system(size: 20, weight: .semibold))
                Text(detail).font(.system(size: 12)).foregroundStyle(.white.opacity(0.85))
                    .lineLimit(1).truncationMode(.middle).help(detail)
            }
            Spacer(minLength: 0)
        }
        .foregroundStyle(.white)
        .padding(.horizontal, 24).padding(.vertical, 18)
        .background(LinearGradient(colors: [Color(red: 0.095, green: 0.18, blue: 0.19),
                                              Color(red: 0.16, green: 0.34, blue: 0.29)],
                                   startPoint: .leading, endPoint: .trailing))
    }
}
