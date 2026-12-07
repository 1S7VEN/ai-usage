import SwiftUI
import Quotas
import DataSources
import Providers

/// Appearance pane: theme selection, custom theme import, and status colors.
struct AppearancePane: View {
    @Environment(\.appTheme) private var theme
    @State private var settings = AppSettings.shared

    var body: some View {
        SettingsPane(
            title: "外观",
            subtitle: "主题与外观设置会同时应用到弹窗、菜单栏和设置窗口。"
        ) {
            SettingsCard {
                SettingsFieldLabel(text: "主题")
                    .padding(.bottom, 10)

                LazyVGrid(columns: [
                    GridItem(.flexible(), spacing: 10),
                    GridItem(.flexible(), spacing: 10),
                    GridItem(.flexible(), spacing: 10)
                ], spacing: 10) {
                    ForEach(ThemeRegistry.shared.allThemes, id: \.id) { registeredTheme in
                        ThemeOptionButton(
                            themeProvider: registeredTheme,
                            isSelected: settings.themeMode == registeredTheme.id
                        ) {
                            withAnimation(.spring(response: 0.3, dampingFraction: 0.7)) {
                                settings.themeMode = registeredTheme.id
                            }
                        }
                    }
                }

                ThemeImportButton()
                    .frame(maxWidth: .infinity)
                    .padding(.top, 12)
            }

            // A theme with its own fonts lets the person keep its look in
            // normal ones (Platformer: Pixel or Classic).
            if let styleName = ThemeRegistry.shared.theme(for: settings.themeMode)?.textStyleName {
                SettingsCard {
                    SettingsRow(
                        title: "字体风格",
                        subtitle: "「\(styleName)」使用主题自带专属字体呈现文字与数字；「经典」保留常规清晰字体，阅读更轻松。"
                    ) {
                        SettingsSegmentedControl(
                            options: ThemeTextStyle.allCases,
                            label: { $0 == .themed ? styleName : "经典" },
                            selection: $settings.themeTextStyle
                        )
                        .frame(width: 160)
                    }
                }
            }

            // A theme with a runner lets the person take it off the floor.
            if ThemeRegistry.shared.theme(for: settings.themeMode)?.runner != nil {
                SettingsCard {
                    SettingsRow(
                        title: "奔跑小人",
                        subtitle: "在底部行走的小人彩蛋：配额偏低时会加速奔跑，每次刷新后还会跳起吃金币。"
                    ) {
                        SettingsSwitch(isOn: $settings.themeRunnerShown)
                    }
                }
            }

            SettingsCard {
                SettingsRow(
                    title: "弹窗标题",
                    subtitle: "显示在弹窗顶部的名称，留空默认显示「\(PopoverTitle.productName)」。"
                ) {
                    HStack(spacing: 8) {
                        SettingsTextField(
                            placeholder: PopoverTitle.productName,
                            text: Binding(
                                get: { settings.popoverTitle.typed },
                                set: { settings.popoverTitle = PopoverTitle($0) }
                            )
                        )
                        .frame(width: 160)
                        .accessibilityLabel("Popover Title")

                        if !settings.popoverTitle.isDefault {
                            Button("重置") {
                                settings.popoverTitle = PopoverTitle("")
                            }
                            .buttonStyle(.plain)
                            .font(theme.font(size: 11, weight: .semibold))
                            .foregroundStyle(theme.accentPrimary)
                        }
                    }
                }
            }

            SettingsCard {
                SettingsRow(
                    title: "弹窗字号",
                    subtitle: "整体缩放菜单栏弹窗中的文字与标签，窗口宽度会自动适配。"
                ) {
                    SettingsSegmentedControl(
                        options: PopoverTextSize.allCases,
                        label: { $0.displayLabel },
                        selection: $settings.popoverTextSize
                    )
                }
            }

            SettingsCard {
                SettingsRow(
                    title: "原生菜单栏图标",
                    subtitle: "使用随深浅色菜单栏自动适配的单色服务商图标，用量状态色保持不变。"
                ) {
                    SettingsSwitch(isOn: $settings.nativeMenuBarIconsEnabled)
                }
            }

            SettingsCard {
                SettingsFieldLabel(text: "状态颜色")
                    .padding(.bottom, 10)

                SettingsRow(
                    title: "高对比度",
                    subtitle: "使用内置高对比度配色，在浅色与深色菜单栏下均清晰易读。"
                ) {
                    SettingsSwitch(isOn: $settings.highContrastEnabled)
                }

                ForEach([QuotaStatus.healthy, .warning, .critical, .depleted], id: \.self) { status in
                    SettingsRowDivider()
                    StatusColorRow(status: status, settings: settings)
                }

                Button("恢复默认") {
                    settings.resetStatusColors()
                }
                .buttonStyle(.plain)
                .font(theme.font(size: 11, weight: .semibold))
                .foregroundStyle(settings.statusColorOverrides.isEmpty ? theme.textTertiary : theme.accentPrimary)
                .disabled(settings.statusColorOverrides.isEmpty)
                .padding(.top, 14)
            }
        }
    }
}

// MARK: - StatusColorRow

/// One status level: name and threshold, a "Custom" marker with a clear
/// button when the user has picked their own color, and the color well.
private struct StatusColorRow: View {
    let status: QuotaStatus
    let settings: AppSettings

    @Environment(\.appTheme) private var theme

    var body: some View {
        SettingsRow(title: title, subtitle: subtitle) {
            HStack(spacing: 8) {
                if isOverridden {
                    Text("自定义")
                        .font(theme.font(size: 9, weight: .semibold))
                        .foregroundStyle(theme.accentPrimary)
                    Button {
                        settings.setStatusColorOverride(nil, for: status)
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.system(size: 12))
                            .foregroundStyle(theme.textTertiary)
                    }
                    .buttonStyle(.plain)
                    .help("恢复主题默认的\(title)颜色")
                    .accessibilityLabel("清除自定义\(title)颜色")
                }

                ColorPicker("", selection: pickerBinding, supportsOpacity: false)
                    .labelsHidden()
                    .frame(width: 32)
                    .accessibilityLabel("\(title)颜色")
            }
        }
    }

    private var isOverridden: Bool {
        settings.statusColorOverrides[status] != nil
    }

    /// Setting always writes an override; ColorPicker only sets on a real change.
    private var pickerBinding: Binding<Color> {
        Binding(
            get: { settings.statusColorOverrides[status].map { Color($0) } ?? theme.statusColor(for: status) },
            set: { settings.setStatusColorOverride($0.rgbColorValue, for: status) }
        )
    }

    private var title: String {
        switch status {
        case .healthy: "正常"
        case .warning: "偏低"
        case .critical: "告急"
        case .depleted: "已耗尽"
        }
    }

    private var subtitle: String {
        switch status {
        case .healthy: "剩余超过 50%"
        case .warning: "剩余 20% 至 50%"
        case .critical: "剩余低于 20%"
        case .depleted: "无剩余配额"
        }
    }
}
