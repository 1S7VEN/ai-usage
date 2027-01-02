import SwiftUI
import Quotas
import DataSources
import Providers
import Monitoring
import Activity

/// General pane: language, startup behavior, popover overview, usage sections,
/// and burn-rate warnings — fully bilingual (zh-Hans / en).
struct GeneralPane: View {
    @Environment(\.appTheme) private var theme
    @State private var settings = AppSettings.shared
    @State private var lang = AppLanguage.shared

    var body: some View {
        SettingsPane(
            title: lang.t("通用", "General"),
            subtitle: lang.t("语言、启动行为与核心应用偏好设置。", "Language, startup behavior, and core preferences.")
        ) {
            SettingsCard {
                SettingsRow(
                    title: lang.t("界面语言", "Language"),
                    subtitle: lang.t("即时切换应用界面语言（跟随系统 / 简体中文 / English）。", "Switch UI language immediately (System / 简体中文 / English).")
                ) {
                    SettingsSegmentedControl(
                        options: AppLanguageMode.allCases,
                        label: \.label,
                        selection: $lang.mode
                    )
                }

                SettingsRowDivider()

                SettingsRow(
                    title: lang.t("登录时启动", "Launch at Login"),
                    subtitle: lang.t("登录 macOS 时自动启动 AI用量。", "Automatically start AI Usage when signing in to macOS.")
                ) {
                    SettingsSwitch(isOn: $settings.launchAtLogin)
                }

                SettingsRowDivider()

                SettingsRow(
                    title: lang.t("打开默认页面", "Default Popover Page"),
                    subtitle: lang.t("每次点击菜单栏图标时默认展示的页面。", "Page shown when clicking the menu bar icon.")
                ) {
                    SettingsSegmentedControl(
                        options: PopoverOpensOn.allCases,
                        label: { $0 == .all ? lang.t("总览", "Overview") : lang.t("上次位置", "Last Seen") },
                        selection: $settings.popoverOpensOn
                    )
                }

                SettingsRowDivider()

                SettingsRow(
                    title: lang.t("概览页样式", "Overview Style"),
                    subtitle: lang.t(
                        "圆环直观呈现「谁会最先耗尽」，进度条则并排对齐展示所有配额。",
                        "Rings highlight what runs out first; bars align every quota side by side."
                    )
                ) {
                    SettingsSegmentedControl(
                        options: AllPageStyle.allCases,
                        label: \.displayLabel,
                        selection: $settings.allPageStyle
                    )
                }

                SettingsRowDivider()

                SettingsRow(
                    title: lang.t("刘海实时活动", "Notch Live Activity"),
                    subtitle: lang.t("在屏幕刘海区域显示会话与配额状态。", "Show session and quota status around the notch.")
                ) {
                    SettingsSwitch(isOn: $settings.notchEnabled)
                }

                if settings.notchEnabled {
                    SettingsRowDivider()

                    SettingsRow(
                        title: lang.t("空闲时显示方式", "When Idle"),
                        subtitle: lang.t("始终保留配额，或仅在运行、等待操作或偏低时显示。", "Keep quotas visible or hide when idle.")
                    ) {
                        SettingsSegmentedControl(
                            options: NotchWhenIdle.allCases,
                            label: { $0 == .hide ? lang.t("自动隐藏", "Auto-hide") : lang.t("显示配额", "Show Quotas") },
                            selection: $settings.notchWhenIdle
                        )
                    }
                }

                SettingsRowDivider()

                SettingsRow(
                    title: lang.t("触控栏 (Touch Bar)", "Touch Bar"),
                    subtitle: lang.t("在 MacBook Touch Bar 上常驻显示配额与状态。", "Keep quotas visible on the MacBook Touch Bar.")
                ) {
                    SettingsSwitch(isOn: $settings.touchBarEnabled)
                }
            }

            SettingsCard {
                SettingsRow(
                    title: lang.t("弹窗用量模块", "Popover Usage Sections"),
                    subtitle: lang.t("选择在配额下方展示哪些统计模块。", "Choose which sections appear below quotas.")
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
                    title: lang.t("预计在重置前耗尽时预警", "Burn-rate Warning"),
                    subtitle: lang.t("按当前消耗节奏将在重置前用尽时，配额状态转为偏低。", "Warn when current pace will deplete a quota before reset.")
                ) {
                    SettingsSwitch(isOn: $settings.burnRateWarningEnabled)
                }
            }
        }
    }
}

/// A usage section's name and line in Settings — the App's words, never the
/// module's.
extension UsageSection {
    @MainActor var title: String {
        let en = AppLanguage.shared.isEnglish
        switch self {
        case .today: return en ? "Today" : "今日用量"
        case .lastThirtyDays: return en ? "Last 30 Days" : "近 30 天"
        case .lastYear: return en ? "Last Year" : "近一年热力图"
        case .modelMix: return en ? "Model Mix" : "模型分布"
        case .projectMix: return en ? "Project Mix" : "项目分布"
        case .weeklyRecap: return en ? "Weekly Recap" : "每周回顾"
        }
    }

    @MainActor var subtitle: String {
        let en = AppLanguage.shared.isEnglish
        switch self {
        case .today: return en ? "Today's cost, tokens, and working time." : "今日费用、Token 与工作时长卡片。"
        case .lastThirtyDays: return en ? "30-day usage trend chart." : "近 30 天用量柱状图。"
        case .lastYear: return en ? "Annual activity heatmap." : "全年活动热力图。"
        case .modelMix: return en ? "Token share across models." : "各模型 Token 占比。"
        case .projectMix: return en ? "Usage breakdown by project." : "按项目统计的用量分布。"
        case .weeklyRecap: return en ? "Weekly and monthly recap on Overview." : "总览页的周度与月度回顾。"
        }
    }
}
