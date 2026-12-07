import SwiftUI
import DataSources
import Providers
import Activity
import Diagnostics

/// Hooks pane: Claude Code session tracking via the local hook server.
/// Ports the popover hooks card logic: install/uninstall on toggle and a
/// `.hookSettingsChanged` notification so the app starts/stops the server.
struct HooksPane: View {
    @Environment(\.appTheme) private var theme
    @State private var settings = AppSettings.shared

    @State private var hooksEnabled: Bool = false
    @State private var hooksInstalled: Bool = false
    @State private var hookError: String?

    var body: some View {
        SettingsPane(
            title: "Hooks 监听",
            subtitle: "让 Claude Code 将实时会话事件推送至 AI用量。"
        ) {
            SettingsCard {
                SettingsRow(
                    title: "Claude Code Hooks",
                    subtitle: "实时追踪 Claude Code 会话，展示活动会话状态、子代理活动及任务完成情况。"
                ) {
                    SettingsSwitch(isOn: $hooksEnabled)
                        .accessibilityLabel("Claude Code Hooks")
                        .onChange(of: hooksEnabled) { _, newValue in
                            applyHooksEnabled(newValue)
                        }
                }

                SettingsRowDivider()

                HStack(spacing: 6) {
                    Circle()
                        .fill(hooksInstalled ? theme.statusHealthy : theme.textTertiary)
                        .frame(width: 6, height: 6)

                    Text(hooksInstalled ? "已安装至 ~/.claude/settings.json" : "尚未安装 Hooks")
                        .font(theme.font(size: 11, weight: .medium))
                        .foregroundStyle(theme.textSecondary)
                }

                if let hookError {
                    Text(hookError)
                        .font(theme.font(size: 11, weight: .medium))
                        .foregroundStyle(theme.statusCritical)
                        .padding(.top, 6)
                }
            }
        }
        .onAppear {
            hooksEnabled = settings.hook.isHookEnabled()
            hooksInstalled = Activity.makeHookInstallation().isInstalled
        }
    }

    private func applyHooksEnabled(_ newValue: Bool) {
        // Ignore the programmatic sync in onAppear.
        guard newValue != settings.hook.isHookEnabled() else { return }
        hookError = nil
        do {
            if newValue {
                try Activity.makeHookInstallation().install()
            } else {
                try Activity.makeHookInstallation().uninstall()
            }
            settings.hook.setHookEnabled(newValue)
            hooksInstalled = Activity.makeHookInstallation().isInstalled
            NotificationCenter.default.post(
                name: .hookSettingsChanged,
                object: nil,
                userInfo: ["enabled": newValue]
            )
        } catch {
            hookError = error.localizedDescription
            hooksEnabled = !newValue
            AppLog.hooks.error("Hook \(newValue ? "install" : "uninstall") failed: \(error.localizedDescription)")
        }
    }
}
