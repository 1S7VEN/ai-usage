import AppKit
import SwiftUI
import DataSources
import Diagnostics

/// Logs pane: quick access to the file log.
struct LogsPane: View {
    @Environment(\.appTheme) private var theme

    var body: some View {
        SettingsPane(
            title: "日志",
            subtitle: "~/Library/Logs/ClaudeBar/ClaudeBar.log · 单文件满 5 MB 自动轮转"
        ) {
            SettingsCard {
                SettingsRow(
                    title: "应用运行日志",
                    subtitle: "在「文本编辑」中打开 ClaudeBar.log，排查或反馈问题时可附上此文件。"
                ) {
                    Button {
                        NSWorkspace.shared.open(AppLog.logFileURL)
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: "doc.text")
                                .font(.system(size: 11, weight: .semibold))

                            Text("打开日志文件")
                                .font(theme.font(size: 11, weight: .semibold))
                        }
                        .foregroundStyle(.white)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 8)
                        .background(Capsule().fill(theme.accentGradient))
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }
}
