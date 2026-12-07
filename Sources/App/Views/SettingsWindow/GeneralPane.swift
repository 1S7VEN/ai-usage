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
                    title: "All Page Style",
                    subtitle: "How each provider reads on the All page. Rings answer \"which one runs out first\"; bars show every quota, lined up."
                ) {
                    SettingsSegmentedControl(
                        options: AllPageStyle.allCases,
                        label: \.displayLabel,
                        selection: $settings.allPageStyle
                    )
                }

                SettingsRowDivider()

                SettingsRow(
                    title: "Notch Live Activity",
                    subtitle: "Show session and quota state in the notch. Appears only while there is something to report."
                ) {
                    SettingsSwitch(isOn: $settings.notchEnabled)
                }

                if settings.notchEnabled {
                    SettingsRowDivider()

                    SettingsRow(
                        title: "When Nothing's Happening",
                        subtitle: "Keep the quota in the notch, or hide it until a session works, waits for you or a quota runs low."
                    ) {
                        SettingsSegmentedControl(
                            options: NotchWhenIdle.allCases,
                            label: { $0 == .hide ? "Hide" : "Show the Quota" },
                            selection: $settings.notchWhenIdle
                        )
                    }
                }

                SettingsRowDivider()

                SettingsRow(
                    title: "Touch Bar",
                    subtitle: "Show persistent quota and status on the MacBook Touch Bar."
                ) {
                    SettingsSwitch(isOn: $settings.touchBarEnabled)
                }
            }

            SettingsCard {
                SettingsRow(
                    title: "Usage in the popover",
                    subtitle: "Choose which sections show under the quotas."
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
                    title: "Warn when a quota will run out before it resets",
                    subtitle: "Colours and alerts follow the forecast: a quota turns low when, at its pace, it runs out before it refills."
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
        case .today: "Today"
        case .lastThirtyDays: "Last 30 days"
        case .lastYear: "Last year"
        case .modelMix: "Model mix"
        case .projectMix: "Projects"
        case .weeklyRecap: "Recap"
        }
    }

    var subtitle: String {
        switch self {
        case .today: "Cost, tokens and working time"
        case .lastThirtyDays: "The daily chart"
        case .lastYear: "The year as a heatmap"
        case .modelMix: "Which models you lean on"
        case .projectMix: "Where your usage went, by folder"
        case .weeklyRecap: "The week's and month's story, on the All page"
        }
    }
}
