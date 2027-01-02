import SwiftUI
import DataSources
import Providers

/// Updates pane: live GitHub Releases check for macOS & Windows open-source builds,
/// fully bilingual (zh-Hans / en).
struct UpdatesPane: View {
    @Environment(\.appTheme) private var theme
    @State private var checker = GitHubReleaseChecker.shared
    @State private var lang = AppLanguage.shared

    private var statusBadgeText: String {
        if checker.isChecking { return lang.t("检查中…", "Checking...") }
        if checker.errorMessage != nil { return lang.t("检查失败", "Check failed") }
        if checker.hasUpdate, let v = checker.latestVersion {
            return lang.t("发现新版本 v\(v)", "Update v\(v)")
        }
        if checker.hasCheckedOnce {
            return lang.t("已是最新", "Up to date")
        }
        return lang.t("未检查", "Not checked")
    }

    private var statusBadgeColor: Color {
        if checker.isChecking { return theme.accentPrimary }
        if checker.errorMessage != nil { return theme.statusCritical }
        if checker.hasUpdate { return theme.statusWarning }
        return theme.statusHealthy
    }

    private var lastCheckedText: String {
        guard let date = checker.lastCheckedAt else {
            return lang.t("点击右侧按钮检查 GitHub Releases 最新版本。", "Click Check Now to query GitHub Releases.")
        }
        let formatter = RelativeDateTimeFormatter()
        formatter.locale = Locale(identifier: lang.isEnglish ? "en_US" : "zh_CN")
        formatter.unitsStyle = .short
        let rel = formatter.localizedString(for: date, relativeTo: Date())
        return lang.t("上次检查：\(rel)", "Last checked: \(rel)")
    }

    var body: some View {
        SettingsPane(
            title: lang.t("版本更新", "Updates"),
            subtitle: checker.currentStatus.summary(isEnglish: lang.isEnglish)
        ) {
            // Current version + Check Now card
            SettingsCard {
                HStack(alignment: .center, spacing: 12) {
                    VStack(alignment: .leading, spacing: 5) {
                        HStack(spacing: 8) {
                            Text("v\(UpdateStatus.installedVersion)")
                                .font(theme.font(size: 16, weight: .bold))
                                .foregroundStyle(theme.textPrimary)

                            Text(statusBadgeText)
                                .font(theme.font(size: 10, weight: .bold))
                                .foregroundStyle(statusBadgeColor)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 3)
                                .background(Capsule().fill(statusBadgeColor.opacity(0.16)))
                        }

                        Text(lastCheckedText)
                            .font(theme.font(size: 11, weight: .medium))
                            .foregroundStyle(theme.textSecondary)

                        if let err = checker.errorMessage {
                            Text(lang.t("网络错误：\(err)（可稍后重试或直接打开 Releases 页面）", "Network error: \(err). Retry later or open Releases directly."))
                                .font(theme.font(size: 10, weight: .medium))
                                .foregroundStyle(theme.statusCritical)
                                .lineLimit(2)
                        }
                    }

                    Spacer()

                    Button {
                        Task { await checker.checkForUpdates() }
                    } label: {
                        HStack(spacing: 6) {
                            if checker.isChecking {
                                ProgressView()
                                    .scaleEffect(0.6)
                                    .frame(width: 12, height: 12)
                            } else {
                                Image(systemName: "arrow.clockwise")
                                    .font(.system(size: 11, weight: .semibold))
                            }
                            Text(checker.isChecking ? lang.t("检查中…", "Checking...") : lang.t("立即检查更新", "Check Now"))
                                .font(theme.font(size: 11, weight: .semibold))
                        }
                        .foregroundStyle(.white)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 7)
                        .background(Capsule().fill(theme.accentGradient))
                    }
                    .buttonStyle(.plain)
                    .disabled(checker.isChecking)
                }
            }

            // Release notes preview card (shown when a newer release exists or checked)
            if checker.hasUpdate || (checker.releaseNotes?.isEmpty == false) {
                SettingsCard {
                    VStack(alignment: .leading, spacing: 10) {
                        HStack {
                            Image(systemName: checker.hasUpdate ? "sparkles" : "doc.text")
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundStyle(checker.hasUpdate ? theme.statusWarning : theme.accentPrimary)
                            Text(checker.releaseTitle ?? "v\(checker.latestVersion ?? UpdateStatus.installedVersion)")
                                .font(theme.font(size: 12, weight: .bold))
                                .foregroundStyle(theme.textPrimary)
                            Spacer()
                            if let pub = checker.publishedAt {
                                Text(pub.formatted(date: .abbreviated, time: .omitted))
                                    .font(theme.font(size: 10, weight: .medium))
                                    .foregroundStyle(theme.textTertiary)
                            }
                        }

                        if let notes = checker.releaseNotes, !notes.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                            Text(notes.trimmingCharacters(in: .whitespacesAndNewlines))
                                .font(theme.font(size: 11, weight: .regular))
                                .foregroundStyle(theme.textSecondary)
                                .textSelection(.enabled)
                                .lineSpacing(3)
                        }

                        HStack(spacing: 8) {
                            if checker.hasUpdate, let dl = checker.dmgDownloadURL ?? checker.releaseURL {
                                Link(destination: dl) {
                                    HStack(spacing: 5) {
                                        Image(systemName: "arrow.down.circle.fill")
                                            .font(.system(size: 11, weight: .semibold))
                                        Text(lang.t("下载安装包", "Download Installer"))
                                            .font(theme.font(size: 11, weight: .semibold))
                                    }
                                    .foregroundStyle(.white)
                                    .padding(.horizontal, 12)
                                    .padding(.vertical, 6)
                                    .background(Capsule().fill(theme.accentGradient))
                                }
                                .buttonStyle(.plain)
                            }

                            if let page = checker.releaseURL {
                                Link(destination: page) {
                                    HStack(spacing: 5) {
                                        Image(systemName: "arrow.up.right.square")
                                            .font(.system(size: 11, weight: .semibold))
                                        Text(lang.t("查看 Release 说明", "Release Notes"))
                                            .font(theme.font(size: 11, weight: .semibold))
                                    }
                                    .foregroundStyle(theme.textPrimary)
                                    .padding(.horizontal, 12)
                                    .padding(.vertical, 6)
                                    .background(Capsule().fill(theme.glassBackground))
                                    .overlay(Capsule().stroke(theme.glassBorder, lineWidth: 1))
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                }
            }

            // Open-source distribution info card
            SettingsCard {
                VStack(alignment: .leading, spacing: 10) {
                    HStack(spacing: 6) {
                        Image(systemName: "shippingbox")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(theme.accentPrimary)
                        Text(lang.t("开源分发与多端安装包", "Open-Source Releases & Platforms"))
                            .font(theme.font(size: 12, weight: .semibold))
                            .foregroundStyle(theme.textPrimary)
                    }

                    Text(lang.t(
                        "本版为开源定制构建（1S7VEN/ai-usage），默认无后台静默自动更新、零遥测。macOS（.dmg / .zip）与 Windows（.msi / -setup.exe）均在 GitHub Releases 手动下载更新。",
                        "This open-source build (1S7VEN/ai-usage) disables silent auto-updaters with zero telemetry. Download macOS (.dmg / .zip) and Windows (.msi / -setup.exe) installers from GitHub Releases."
                    ))
                    .font(theme.font(size: 11, weight: .medium))
                    .foregroundStyle(theme.textSecondary)
                    .lineSpacing(2)

                    HStack(spacing: 8) {
                        Link(destination: GitHubReleaseChecker.releasesPageURL) {
                            HStack(spacing: 5) {
                                Image(systemName: "tag")
                                    .font(.system(size: 11, weight: .semibold))
                                Text(lang.t("打开 GitHub Releases", "Open GitHub Releases"))
                                    .font(theme.font(size: 11, weight: .semibold))
                            }
                            .foregroundStyle(.white)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 6)
                            .background(Capsule().fill(theme.accentGradient))
                        }
                        .buttonStyle(.plain)

                        Link(destination: GitHubReleaseChecker.repositoryURL) {
                            HStack(spacing: 5) {
                                Image(systemName: "link")
                                    .font(.system(size: 11, weight: .semibold))
                                Text(lang.t("查看仓库主页", "Repository"))
                                    .font(theme.font(size: 11, weight: .semibold))
                            }
                            .foregroundStyle(theme.textPrimary)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 6)
                            .background(Capsule().fill(theme.glassBackground))
                            .overlay(Capsule().stroke(theme.glassBorder, lineWidth: 1))
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
        .onAppear {
            if !checker.hasCheckedOnce && !checker.isChecking {
                Task { await checker.checkForUpdates() }
            }
        }
    }
}
