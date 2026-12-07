import SwiftUI
import DataSources
import Providers
import Monitoring
import Alerting

/// Sync & Alerts pane: background refresh cadence, the person's quota alerts,
/// and the webhooks they are sent to.
struct SyncAlertsPane: View {
    let monitor: QuotaMonitor

    @Environment(\.appTheme) private var theme
    @State private var settings = AppSettings.shared

    var body: some View {
        SettingsPane(
            title: "同步与提醒",
            subtitle: "后台刷新频率、自定义配额阈值提醒，以及外部推送渠道。"
        ) {
            SettingsCard {
                SettingsRow(
                    title: "后台同步",
                    subtitle: "在后台保持菜单栏数字最新；设为「关闭」时仅在打开弹窗时更新。最高频率不超过每分钟一次。"
                ) {
                    Text(settings.refreshInterval.label)
                        .font(theme.font(size: 11, weight: .semibold))
                        .foregroundStyle(theme.textSecondary)
                }

                SettingsRowDivider()

                VStack(alignment: .leading, spacing: 8) {
                    SettingsFieldLabel(text: "刷新间隔")

                    SettingsSegmentedControl(
                        options: RefreshInterval.allCases,
                        label: { $0.label },
                        selection: $settings.refreshInterval
                    )
                }

                SettingsRowDivider()

                SettingsRow(
                    title: "配额变动时加快刷新",
                    subtitle: "检测到配额正在消耗时等待时间减半（最快 1 分钟），停止变化后恢复为上方设定间隔。"
                ) {
                    SettingsSwitch(isOn: $settings.adaptiveRefreshEnabled)
                        .disabled(!settings.refreshInterval.isEnabled)
                }
            }

            QuotaAlertsCard()

            WebhooksCard(providers: monitor.providers.all)
        }
    }
}

/// *Quota alerts*: the person's own percentages, beside the status alerts at
/// 20% and empty (design-concept/quota-alerts).
private struct QuotaAlertsCard: View {
    @Environment(QuotaAlerts.self) private var alerts
    @Environment(\.appTheme) private var theme
    @State private var entry = ""
    @State private var refusal: String?

    var body: some View {
        SettingsCard {
            SettingsRow(
                title: "配额提醒",
                subtitle: "当账号配额低于指定百分比时提醒我——触发一次后，仅在配额恢复并再次跌破时才会重发。"
            ) {
                Text("\(alerts.percents.count) / \(QuotaAlerts.most)")
                    .font(theme.font(size: 11, weight: .semibold))
                    .foregroundStyle(theme.textTertiary)
            }

            SettingsRowDivider()

            VStack(alignment: .leading, spacing: 10) {
                SettingsFieldLabel(text: "低于以下比例时提醒")

                HStack(spacing: 6) {
                    ForEach(alerts.percents, id: \.self) { percent in
                        chip("\(percent)%") { alerts.remove(percent); refusal = nil }
                    }
                    ForEach(QuotaAlerts.alreadyAlerted.sorted(by: >), id: \.self) { percent in
                        chip(percent == 0 ? "耗尽 · 内置" : "\(percent)% · 内置", remove: nil)
                    }
                }

                HStack(spacing: 8) {
                    SettingsTextField(placeholder: "35", text: $entry)
                        .frame(width: 72)
                        .onSubmit(add)
                    SettingsActionButton(title: "添加", iconName: "plus", style: .secondary, action: add)
                        .disabled(alerts.percents.count >= QuotaAlerts.most)
                }

                Text(refusal ?? "AI用量 已内置在剩余 20% 与配额耗尽时发出提醒。")
                    .font(theme.font(size: 11, weight: .medium))
                    .foregroundStyle(refusal == nil ? theme.textTertiary : theme.statusWarning)
            }
        }
    }

    private func add() {
        do {
            try alerts.add(entry)
            entry = ""
            refusal = nil
        } catch {
            refusal = error.errorDescription
        }
    }

    private func chip(_ title: String, remove: (() -> Void)?) -> some View {
        HStack(spacing: 4) {
            Text(title)
                .font(theme.font(size: 12, weight: .semibold))
                .foregroundStyle(remove == nil ? theme.textTertiary : theme.textPrimary)
            if let remove {
                Button(action: remove) {
                    Image(systemName: "xmark.circle.fill").font(.system(size: 11)).foregroundStyle(theme.textTertiary)
                }
                .buttonStyle(.plain)
                .help("移除 \(title)")
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 5)
        .background(Capsule().fill(remove == nil ? Color.clear : theme.glassBackground))
        .overlay(Capsule().stroke(theme.glassBorder, style: StrokeStyle(lineWidth: theme.cardBorderWidth, dash: remove == nil ? [3] : [])))
    }
}
