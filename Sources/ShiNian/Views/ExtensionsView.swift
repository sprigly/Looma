import SwiftUI

struct ExtensionsView: View {
    @EnvironmentObject var store: AppStore
    @ObservedObject private var extensions = ExtensionManager.shared
    var initialTab: ExtensionsHubTab = .builtIn

    private var enabledCount: Int {
        extensions.allExtensions.filter { extensions.isEnabled($0, in: store) }.count
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                // Editorial Page Header (Matches ArchivedProjectsView / TrashView / SettingsView)
                HStack(alignment: .bottom, spacing: 12) {
                    VStack(alignment: .leading, spacing: 3) {
                        HStack(spacing: 8) {
                            Text("扩展库")
                                .font(.system(size: 20, weight: .bold))
                                .foregroundStyle(DS.inkPrimary)
                            Text("已启用 \(enabledCount) / \(extensions.allExtensions.count)")
                                .font(.system(size: 11.5, weight: .semibold))
                                .monospacedDigit()
                                .foregroundStyle(DS.accent)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 2.5)
                                .background(Capsule().fill(DS.accentSoft))
                        }
                        Text("原生采集模块、外部社区扩展插件与 AI 外部 MCP 工具服务；所有扩展命令同步接入 ⌘K 快速跳转")
                            .font(.system(size: 12))
                            .foregroundStyle(DS.inkSecondary)
                    }

                    Spacer()

                    // Quiet green status badge when Screen Recording TCC is granted; compact action button when missing
                    if extensions.hasScreenCapturePermission {
                        Button {
                            extensions.openScreenCaptureSettings()
                        } label: {
                            HStack(spacing: 5) {
                                Circle().fill(DS.sage).frame(width: 6, height: 6)
                                Text("录屏权限正常")
                                    .font(.system(size: 11, weight: .medium))
                                    .foregroundStyle(DS.inkSecondary)
                            }
                            .padding(.horizontal, 9)
                            .padding(.vertical, 5)
                            .background(Capsule().fill(DS.surfaceMuted))
                            .overlay(Capsule().strokeBorder(DS.borderSubtle, lineWidth: 0.8))
                        }
                        .buttonStyle(.plain)
                        .pointingHand()
                        .help("macOS「屏幕录制」权限已授权，点击可前往系统设置")
                    }

                    Button {
                        withAnimation(DS.springSnappy) {
                            store.isQuickSwitcherOpen = true
                        }
                    } label: {
                        Label("⌘K 速调扩展", systemImage: "command")
                    }
                    .buttonStyle(PillActionButtonStyle())
                }

                ExtensionsSettingsView(showOverviewHeading: false, initialTab: initialTab)
            }
            .padding(.horizontal, 22)
            .padding(.top, 24)
            .padding(.bottom, 56)
            .frame(maxWidth: 880)
            .frame(maxWidth: .infinity)
        }
        .background(DS.canvas)
    }
}
