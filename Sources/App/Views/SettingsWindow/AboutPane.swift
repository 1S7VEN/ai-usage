import SwiftUI
import DataSources
import Diagnostics

/// About pane: version info and project links (zh-Hans / en).
struct AboutPane: View {
    @Environment(\.appTheme) private var theme
    @State private var lang = AppLanguage.shared

    private var appVersion: String {
        Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.0.0"
    }

    private var appBuild: String {
        Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "1"
    }

    var body: some View {
        SettingsPane(
            title: lang.t("关于 AI用量", "About AI Usage"),
            subtitle: lang.t("版本 \(appVersion) (\(appBuild))", "Version \(appVersion) (\(appBuild))")
        ) {
            VStack(spacing: 14) {
                Image("AppLogo")
                    .resizable()
                    .interpolation(.high)
                    .scaledToFit()
                    .frame(width: 76, height: 76)
                    .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))

                VStack(spacing: 4) {
                    Text(lang.t("AI用量", "AI Usage"))
                        .font(theme.font(size: 20, weight: .bold))
                        .foregroundStyle(theme.textPrimary)

                    Text(lang.t("开源跨平台 AI 额度与用量监控（macOS / Windows）", "Open-source AI quota and usage monitor (macOS / Windows)"))
                        .font(theme.font(size: 12, weight: .medium))
                        .foregroundStyle(theme.textSecondary)
                        .multilineTextAlignment(.center)
                }

                Link(destination: URL(string: "https://github.com/1S7VEN/ai-usage")!) {
                    HStack(spacing: 6) {
                        Image(systemName: "link")
                            .font(.system(size: 11, weight: .semibold))

                        Text(lang.t("查看 GitHub 仓库", "View GitHub Repository"))
                            .font(theme.font(size: 11, weight: .semibold))

                        Image(systemName: "arrow.up.right")
                            .font(.system(size: 9, weight: .bold))
                    }
                    .foregroundStyle(.white)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 8)
                    .background(Capsule().fill(theme.accentGradient))
                }
                .buttonStyle(.plain)

                Text(lang.t("基于 tddworks/ClaudeBar (Apache-2.0) 定制", "Based on tddworks/ClaudeBar (Apache-2.0)"))
                    .font(theme.font(size: 10, weight: .medium))
                    .foregroundStyle(theme.textTertiary)
            }
            .frame(maxWidth: .infinity)
            .padding(.top, 24)
        }
    }
}
