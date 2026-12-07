import SwiftUI
import Quotas
import DataSources
import Providers
import Monitoring
import Activity

/// General pane: startup behavior, popover overview, the usage sections the
/// popover shows, and whether a quota warns when it will run out before it resets.
struct GeneralPane: View {
    @Environment(\.appTheme) private var theme
    @State private var settings = AppSettings.shared

    var body: some View {
        SettingsPane(
            title: "通用",
            subtitle: "启动行为与核心应用偏好设置。"
        ) {
            SettingsCard {
                SettingsRow(
                    title: "登录时启动",
                    subtitle: "登录 macOS 时自动启动 AI用量。"
                ) {
                    SettingsSwitch(isOn: $settings.launchAtLogin)
                }

                SettingsRowDivider()

                SettingsRow(
                    title: "打开默认页面",
                    subtitle: "每次点击菜单栏图标时默认展示的页面。"
                ) {
                    SettingsSegmentedControl(
                        options: PopoverOpensOn.allCases,
                        label: { $0 == .all ? "总览" : "上次位置" },
                        selection: $settings.popoverOpensOn
                    )
                }

                SettingsRowDivider()

                SettingsRow(
                    title: "概览页样式",
                    subtitle: "概览页中各服务商的展示方式：圆环直观呈现「谁会最先耗尽」，进度条则并排对齐展示所有配额。"
                ) {
                    SettingsSegmentedControl(
                        options: AllPageStyle.allCases,
                        label: \.displayLabel,
                        selection: $settings.allPageStyle
                    )
                }

                SettingsRowDivider()

                SettingsRow(
                    title: "刘海实时活动",
                    subtitle: "在屏幕刘海区域显示会话与配额状态，仅在有动态可报告时出现。"
                ) {
                    SettingsSwitch(isOn: $settings.notchEnabled)
                }

                if settings.notchEnabled {
                    SettingsRowDivider()

                    SettingsRow(
                        title: "空闲时显示方式",
                        subtitle: "始终在刘海区域保留配额，或仅在会话运行、等待操作或配额偏低时显示。"
                    ) {
                        SettingsSegmentedControl(
                            options: NotchWhenIdle.allCases,
                            label: { $0 == .hide ? "自动隐藏" : "显示配额" },
                            selection: $settings.notchWhenIdle
                        )
                    }
                }

                SettingsRowDivider()

                SettingsRow(
                    title: "触控栏 (Touch Bar)",
                    subtitle: "在 MacBook Touch Bar 上常驻显示配额与状态。"
                ) {
                    SettingsSwitch(isOn: $settings.touchBarEnabled)
                }
            }

            SettingsCard {
                SettingsRow(
                    title: "弹窗用量模块",
                    subtitle: "选择在配额下方展示哪些统计模块。"
                ) {
                    EmptyView()
                }

                ForEach(UsageSection.allCases, id: \.self) { section in
                    SettingsRowDivider()

                    SettingsRow(title: section.title, subtitle: section.subtitle) {
                        SettingsSwitch(isOn: Binding(
                            get: { settings.isShown(section) },
                            set: { settings.setShown(section, $0) }
                        ))
                    }
                }
            }

            SettingsCard {
                SettingsRow(
                    title: "预计在重置前耗尽时预警",
                    subtitle: "颜色与提醒跟随消耗速率预测：按当前节奏将在重置前用尽时，配额状态转为偏低。"
                ) {
                    SettingsSwitch(isOn: $settings.burnRateWarningEnabled)
                }

            }
        }
    }
}

/// A usage section's name and line in Settings — the App's words, never the
/// section's own.
private extension UsageSection {
    var title: String {
        switch self {
        case .today: "今日用量"
        case .lastThirtyDays: "近 30 天"
        case .lastYear: "过去一年"
        case .modelMix: "模型分布"
        case .projectMix: "项目分布"
        case .weeklyRecap: "周期回顾"
        }
    }

    var subtitle: String {
        switch self {
        case .today: "费用、Token 与工作时长"
        case .lastThirtyDays: "每日用量趋势图"
        case .lastYear: "年度用量热力图"
        case .modelMix: "最常使用的模型占比"
        case .projectMix: "按项目目录统计用量去向"
        case .weeklyRecap: "在概览页展示本周与本月的用量总结"
        }
    }
}
