import SwiftUI
import Quotas
import DataSources
import Providers
import Monitoring

/// Select providers once, then configure each provider independently.
struct MenuBarPane: View {
    let monitor: QuotaMonitor
    @Environment(\.appTheme) private var theme
    @State private var settings = AppSettings.shared

    private var selectedProviders: [Account] {
        settings.menuBarProviderIds.compactMap { monitor.login(id: $0) }
    }

    var body: some View {
        SettingsPane(title: "菜单栏", subtitle: "自定义菜单栏顶部显示的额度与状态信息。") {
            SettingsCard {
                SettingsFieldLabel(text: "额度展示方式")
                    .padding(.bottom, 8)
                HStack(spacing: 8) {
                    ForEach(UsageDisplayMode.allCases, id: \.rawValue) { mode in
                        DisplayModeButton(mode: mode, isSelected: settings.usageDisplayMode == mode) {
                            settings.usageDisplayMode = mode
                        }
                    }
                }
                SettingsRowDivider()
                SettingsRow(title: "在菜单栏显示百分比", subtitle: "为已选服务商实时展示剩余或已用百分比。") {
                    SettingsSwitch(isOn: $settings.menuBarPercentageEnabled)
                }
                SettingsRowDivider()
                SettingsRow(title: "在菜单栏显示重置倒计时", subtitle: "显示距离各配额周期重置的剩余时间。") {
                    SettingsSwitch(isOn: $settings.menuBarDurationEnabled)
                }
                SettingsRowDivider()
                SettingsRow(title: "显示服务商图标", subtitle: "默认显示 AI；在弹窗或下方选中服务商后，菜单栏将切换为对应服务商图标与配额。") {
                    SettingsSwitch(isOn: $settings.menuBarProviderLogoEnabled)
                        .accessibilityLabel("显示服务商图标")
                }
                SettingsRowDivider()
                SettingsRow(title: "多账号时显示账号名", subtitle: "同一服务商启用多个账号时，在图标旁区分显示账号名称。") {
                    SettingsSwitch(isOn: $settings.menuBarAccountLabelsEnabled)
                        .accessibilityLabel("多账号时显示账号名")
                }
                SettingsRowDivider()
                SettingsRow(title: "隐藏账号邮箱", subtitle: "在菜单栏与弹窗中将邮箱脱敏显示为 s•••@g•••.com。") {
                    SettingsSwitch(isOn: $settings.hideAccountEmail)
                        .accessibilityLabel("隐藏账号邮箱")
                }
            }

            if settings.menuBarPercentageEnabled || settings.menuBarDurationEnabled {
                SettingsCard {
                    HStack {
                        SettingsFieldLabel(text: "服务商")
                        Spacer()
                        Text("已选 \(settings.menuBarProviderIds.count) / 3 个")
                            .font(theme.font(size: 11))
                            .foregroundStyle(theme.textSecondary)
                    }
                    Text("最多选择三个服务商，并在下方逐一自定义展示方式。")
                        .font(theme.font(size: 11))
                        .foregroundStyle(theme.textSecondary)
                        .padding(.top, 5)
                        .padding(.bottom, 12)
                    MenuBarChoices {
                        ForEach(monitor.lineup, id: \.id) { provider in
                            let selected = settings.menuBarProviderIds.contains(provider.id)
                            MenuBarProviderChoiceButton(
                                providerId: provider.id, providerName: monitor.lineupName(of: provider), isSelected: selected
                            ) {
                                var ids = settings.menuBarProviderIds
                                if selected { ids.removeAll { $0 == provider.id } }
                                else { ids.append(provider.id) }
                                withAnimation(.easeInOut(duration: 0.15)) {
                                    settings.setMenuBarProviderIds(ids)
                                    if ids.count == 1, let only = ids.first {
                                        MenuBarActiveSelection.shared.select(providerId: only)
                                    }
                                }
                            }
                            .disabled(selected ? settings.menuBarProviderIds.count == 1 : settings.menuBarProviderIds.count >= 3)
                            .accessibilityValue(selected ? "已选择" : "未选择")
                        }
                    }
                }
                ForEach(selectedProviders, id: \.id) { provider in
                    MenuBarProviderCard(provider: provider, name: monitor.lineupName(of: provider), settings: settings)
                }
            }
        }
    }
}

private struct MenuBarProviderCard: View {
    let provider: Account
    /// The name the lineup prints for it — its product's to say.
    let name: String
    @Bindable var settings: AppSettings
    @Environment(\.appTheme) private var theme

    private var config: MenuBarProviderSettings { settings.menuBarConfiguration(for: provider.id) }
    private var quotas: [UsageQuota] { provider.snapshot?.quotas ?? [] }
    private var primaryKey: String {
        config.primaryQuotaKey.isEmpty ? (quotas.first?.quotaType.quotaKey ?? "") : config.primaryQuotaKey
    }
    private var secondaryQuotas: [UsageQuota] { quotas.filter { $0.quotaType.quotaKey != primaryKey } }

    private func binding<Value>(_ keyPath: WritableKeyPath<MenuBarProviderSettings, Value>) -> Binding<Value> {
        Binding(get: { config[keyPath: keyPath] }, set: { value in
            var updated = config
            updated[keyPath: keyPath] = value
            let resolvedPrimary = updated.primaryQuotaKey.isEmpty
                ? (quotas.first?.quotaType.quotaKey ?? "") : updated.primaryQuotaKey
            if !resolvedPrimary.isEmpty && updated.secondaryQuotaKey == resolvedPrimary {
                updated.secondaryQuotaKey = ""
            }
            settings.setMenuBarConfiguration(updated, for: provider.id)
        })
    }

    var body: some View {
        SettingsCard {
            HStack(spacing: 10) {
                ProviderIconView(providerId: provider.id, size: 24, showGlow: false)
                Text(name)
                    .font(theme.font(size: 15, weight: .semibold))
                    .foregroundStyle(theme.textPrimary)
                Spacer()
                if settings.menuBarProviderIds.count > 1 {
                    Button {
                        let remaining = settings.menuBarProviderIds.filter { $0 != provider.id }
                        withAnimation(.easeInOut(duration: 0.15)) {
                            settings.setMenuBarProviderIds(remaining)
                            if remaining.count == 1, let only = remaining.first {
                                MenuBarActiveSelection.shared.select(providerId: only)
                            }
                        }
                    } label: {
                        Image(systemName: "xmark")
                            .foregroundStyle(theme.textTertiary)
                    }
                    .buttonStyle(.plain)
                    .help("从菜单栏移除 \(name)")
                    .accessibilityLabel("移除 \(name)")
                }
            }
            if provider.isPaused || quotas.isEmpty {
                Text(provider.isPaused ? "请在「服务商」设置中启用该服务商以显示其用量。" : "正在等待配额数据… 你的选择已保存。")
                    .font(theme.font(size: 11))
                    .foregroundStyle(theme.textSecondary)
                    .padding(.top, 10)
            }
            if !quotas.isEmpty && !config.primaryQuotaKey.isEmpty && !quotas.contains(where: { $0.quotaType.quotaKey == config.primaryQuotaKey }) {
                Text("已保存的配额当前不可用，请在下方改选其他配额。")
                    .font(theme.font(size: 11))
                    .foregroundStyle(theme.textSecondary)
                    .padding(.top, 10)
            }
            SettingsRowDivider()
            VStack(alignment: .leading, spacing: 8) {
                SettingsFieldLabel(text: "主配额")
                MenuBarChoices {
                    ForEach(quotas, id: \.quotaType.quotaKey) { quota in
                        MenuBarQuotaChoiceButton(
                            title: QuotaLabel(quota).name,
                            isSelected: primaryKey == quota.quotaType.quotaKey
                        ) {
                            binding(\.primaryQuotaKey).wrappedValue = quota.quotaType.quotaKey
                        }
                    }
                }
            }
            if quotas.count > 1 || !config.secondaryQuotaKey.isEmpty {
                SettingsRowDivider()
                VStack(alignment: .leading, spacing: 8) {
                    SettingsFieldLabel(text: "次要配额")
                    MenuBarChoices {
                        MenuBarChoiceButton(iconName: "minus.circle", label: "无", isSelected: config.secondaryQuotaKey.isEmpty) {
                            binding(\.secondaryQuotaKey).wrappedValue = ""
                        }
                        ForEach(secondaryQuotas, id: \.quotaType.quotaKey) { quota in
                            MenuBarQuotaChoiceButton(
                                title: QuotaLabel(quota).name,
                                isSelected: config.secondaryQuotaKey == quota.quotaType.quotaKey
                            ) {
                                binding(\.secondaryQuotaKey).wrappedValue = quota.quotaType.quotaKey
                            }
                        }
                    }
                }
            }
            if !config.secondaryQuotaKey.isEmpty {
                SettingsRowDivider()
                SettingsRow(title: "菜单栏双行堆叠", subtitle: "将两个窗口期分为上下两行紧凑显示，宽度减半。") {
                    SettingsSwitch(isOn: binding(\.stacked))
                }
                if config.stacked {
                    VStack(alignment: .leading, spacing: 8) {
                        SettingsFieldLabel(text: "双行字号")
                        HStack(spacing: 8) {
                            ForEach(MenuBarStackedSize.allCases, id: \.rawValue) { size in
                                MenuBarChoiceButton(iconName: size.choiceIconName, label: size.displayLabel,
                                                    isSelected: config.stackedSize == size.rawValue) {
                                    binding(\.stackedSize).wrappedValue = size.rawValue
                                }
                            }
                        }
                    }
                    .padding(.top, 12)
                }
            }
        }
    }
}

/// Keep the existing compact pill spacing; long provider/quota lists scroll.
private struct MenuBarChoices<Content: View>: View {
    @ViewBuilder let content: Content

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) { content }
                .padding(.vertical, 4)
                .padding(.horizontal, 2)
        }
        .clipped()
    }
}
