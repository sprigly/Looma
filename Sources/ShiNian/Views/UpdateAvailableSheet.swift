import SwiftUI
import AppKit

/// Native macOS update prompt sheet presented when a newer GitHub Release is detected.
struct UpdateAvailableSheet: View {
    @EnvironmentObject var store: AppStore
    @ObservedObject var updateManager: AppUpdateManager
    let release: GitHubReleaseInfo

    var body: some View {
        VStack(spacing: 0) {
            // Header
            HStack(alignment: .center, spacing: 14) {
                LoomaBrandIcon(size: 46, showAmbientGlow: true)

                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 7) {
                        Text("发现新版本")
                            .font(.system(size: 16.5, weight: .bold))
                            .foregroundStyle(DS.inkPrimary)

                        if updateManager.isSkipped(release, in: store.settings) {
                            Text("已跳过")
                                .font(.system(size: 10, weight: .semibold))
                                .foregroundStyle(DS.warmAmber)
                                .padding(.horizontal, 6.5)
                                .padding(.vertical, 2)
                                .background(Capsule().fill(DS.warmAmberSoft))
                        }
                    }

                    HStack(spacing: 6) {
                        Text(AppVersionInfo.displayVersion)
                            .font(.system(size: 11.5, weight: .medium, design: .monospaced))
                            .foregroundStyle(DS.inkTertiary)

                        Image(systemName: "arrow.right")
                            .font(.system(size: 9.5, weight: .bold))
                            .foregroundStyle(DS.inkTertiary)

                        Text(release.displayVersion)
                            .font(.system(size: 12, weight: .bold, design: .monospaced))
                            .foregroundStyle(DS.accent)
                            .padding(.horizontal, 7)
                            .padding(.vertical, 1.5)
                            .background(Capsule().fill(DS.accentSoft))

                        if let published = release.publishedAt {
                            Text("· \(DateHelper.fullDateTime(published))")
                                .font(.system(size: 11))
                                .foregroundStyle(DS.inkTertiary)
                        }
                    }
                }

                Spacer()

                if let asset = release.dmgAsset, asset.size > 0 {
                    Text(ByteCountFormatter.string(fromByteCount: asset.size, countStyle: .file))
                        .font(.system(size: 11, weight: .medium, design: .monospaced))
                        .foregroundStyle(DS.inkTertiary)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(Capsule().fill(DS.surfaceMuted))
                }
            }
            .padding(.horizontal, 22)
            .padding(.vertical, 18)

            Rectangle().fill(DS.borderSubtle).frame(height: 1)

            // Release Notes
            ScrollView {
                VStack(alignment: .leading, spacing: 10) {
                    if !release.title.isEmpty && release.title != release.displayVersion && release.title != release.tagName {
                        Text(release.title)
                            .font(.system(size: 13.5, weight: .bold))
                            .foregroundStyle(DS.inkPrimary)
                    }

                    let notes = release.releaseNotes.isEmpty
                        ? "此版本已在 GitHub Releases 发布，可点击下方按钮下载安装包或前往 GitHub 查看详情。"
                        : release.releaseNotes

                    Text(notes)
                        .font(.system(size: 12.5))
                        .foregroundStyle(DS.inkSecondary)
                        .lineSpacing(4)
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .padding(18)
            }
            .frame(maxWidth: .infinity, minHeight: 150, maxHeight: 240)
            .background(DS.surface.opacity(0.6))

            // Live Download Progress / Completion Banner
            switch updateManager.downloadState {
            case .idle:
                EmptyView()
            case .downloading(let progress, let downloaded, let total):
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text("正在下载安装包…")
                            .font(.system(size: 11.5, weight: .semibold))
                            .foregroundStyle(DS.inkPrimary)
                        Spacer()
                        let downloadedStr = ByteCountFormatter.string(fromByteCount: downloaded, countStyle: .file)
                        let totalStr = total > 0 ? " / \(ByteCountFormatter.string(fromByteCount: total, countStyle: .file))" : ""
                        Text("\(downloadedStr)\(totalStr)")
                            .font(.system(size: 11, design: .monospaced))
                            .foregroundStyle(DS.inkSecondary)
                    }
                    ProgressView(value: progress, total: 1.0)
                        .progressViewStyle(.linear)
                        .tint(DS.accent)
                }
                .padding(.horizontal, 22)
                .padding(.vertical, 12)
                .background(DS.accentSoft.opacity(0.35))
            case .downloaded(let fileURL):
                HStack(spacing: 8) {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.system(size: 13))
                        .foregroundStyle(DS.sage)
                    Text("安装包已保存至「下载」并自动打开，将 拾光 · Looma 拖入「应用程序」即可完成更新。")
                        .font(.system(size: 11.5))
                        .foregroundStyle(DS.inkPrimary)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer()
                    Button("在 Finder 显示") {
                        NSWorkspace.shared.activateFileViewerSelecting([fileURL])
                    }
                    .buttonStyle(PillActionButtonStyle(foreground: DS.sage, background: DS.sageSoft, border: DS.sage.opacity(0.25)))
                }
                .padding(.horizontal, 22)
                .padding(.vertical, 11)
                .background(DS.sageSoft.opacity(0.45))
            case .failed(let errMsg):
                HStack(spacing: 8) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(.system(size: 12.5))
                        .foregroundStyle(DS.warmAmber)
                    Text(errMsg)
                        .font(.system(size: 11.5))
                        .foregroundStyle(DS.inkPrimary)
                        .lineLimit(2)
                    Spacer()
                    Button("浏览器下载") {
                        updateManager.openReleasePage(release)
                    }
                    .buttonStyle(PillActionButtonStyle())
                }
                .padding(.horizontal, 22)
                .padding(.vertical, 10)
                .background(DS.warmAmberSoft.opacity(0.5))
            }

            Rectangle().fill(DS.borderSubtle).frame(height: 1)

            // Footer Actions
            HStack(spacing: 10) {
                Button("跳过此版本") {
                    updateManager.skipRelease(release, store: store)
                }
                .buttonStyle(.plain)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(DS.inkSecondary)
                .pointingHand()

                Button {
                    updateManager.openReleasePage(release)
                } label: {
                    HStack(spacing: 3) {
                        Text("GitHub 详情")
                        Image(systemName: "arrow.up.right")
                            .font(.system(size: 9.5, weight: .semibold))
                    }
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(DS.accent)
                }
                .buttonStyle(.plain)
                .pointingHand()

                Spacer()

                if case .downloading = updateManager.downloadState {
                    Button("取消下载") {
                        updateManager.cancelDownload()
                    }
                    .buttonStyle(PillActionButtonStyle())
                } else {
                    Button("稍后提醒") {
                        updateManager.remindLater()
                    }
                    .buttonStyle(PillActionButtonStyle())
                    .keyboardShortcut(.cancelAction)

                    if case .downloaded(let fileURL) = updateManager.downloadState {
                        Button {
                            NSWorkspace.shared.open(fileURL)
                        } label: {
                            Label("打开安装包", systemImage: "arrow.down.doc.fill")
                        }
                        .buttonStyle(PillActionButtonStyle(foreground: .white, background: DS.sage, border: .clear))
                        .keyboardShortcut(.defaultAction)
                    } else {
                        Button {
                            updateManager.startDownloadAndOpen(release)
                        } label: {
                            Label(
                                release.dmgAsset != nil ? "立即更新" : "前往下载",
                                systemImage: release.dmgAsset != nil ? "arrow.down.circle.fill" : "arrow.up.right.square"
                            )
                        }
                        .buttonStyle(PillActionButtonStyle(foreground: .white, background: DS.accent, border: .clear))
                        .keyboardShortcut(.defaultAction)
                    }
                }
            }
            .padding(.horizontal, 22)
            .padding(.vertical, 14)
            .background(DS.surface)
        }
        .frame(width: 540)
        .background(DS.canvas)
    }
}
