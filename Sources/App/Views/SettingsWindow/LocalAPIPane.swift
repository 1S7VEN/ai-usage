import SwiftUI
import AppKit
import DataSources
import Providers
import LocalAPI

/// Local API pane: the one switch for the localhost-only read-only API,
/// web dashboard (`/dashboard`), and MCP server.
struct LocalAPIPane: View {
    @Environment(\.appTheme) private var theme
    @State private var settings = AppSettings.shared
    @State private var lang = AppLanguage.shared

    @State private var apiEnabled: Bool = false
    @State private var port: Int = Int(LocalAPI.defaultPort)

    var body: some View {
        SettingsPane(
            title: lang.t("本地 API", "Local API"),
            subtitle: lang.t(
                "在本机提供只读配额接口、网页看板与 MCP 服务。",
                "Localhost-only read-only quota API, web dashboard, and MCP server."
            )
        ) {
            SettingsCard {
                SettingsRow(
                    title: lang.t("本地 API 与 MCP", "Local API & MCP"),
                    subtitle: lang.t(
                        "仅监听 127.0.0.1 提供只读数据，不会离开本机，也无法通过接口修改任何配置。",
                        "Listens on 127.0.0.1 only. Read-only data never leaves this Mac."
                    )
                ) {
                    SettingsSwitch(isOn: $apiEnabled)
                        .accessibilityLabel(lang.t("本地 API 与 MCP", "Local API & MCP"))
                        .onChange(of: apiEnabled) { _, newValue in
                            applyAPIEnabled(newValue)
                        }
                }

                if apiEnabled {
                    SettingsRowDivider()

                    SettingsRow(
                        title: lang.t("只读网页看板", "Read-only Web Dashboard"),
                        subtitle: "\(baseURL)/dashboard"
                    ) {
                        Link(destination: URL(string: "\(baseURL)/dashboard")!) {
                            HStack(spacing: 5) {
                                Image(systemName: "safari")
                                    .font(.system(size: 11, weight: .semibold))
                                Text(lang.t("打开看板", "Open Dashboard"))
                                    .font(theme.font(size: 11, weight: .semibold))
                            }
                            .foregroundStyle(.white)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 6)
                            .background(Capsule().fill(theme.accentGradient))
                        }
                        .buttonStyle(.plain)
                    }

                    SettingsRowDivider()

                    copyRow(
                        title: lang.t("添加到 Claude Code", "Add to Claude Code"),
                        line: "claude mcp add --transport http claudebar \(baseURL)/mcp"
                    )

                    SettingsRowDivider()

                    copyRow(
                        title: lang.t("在终端中查询台账", "Query ledger via curl"),
                        line: "curl \(baseURL)/ledger"
                    )

                    SettingsRowDivider()

                    HStack(spacing: 6) {
                        Circle()
                            .fill(theme.statusHealthy)
                            .frame(width: 6, height: 6)

                        Text(lang.t(
                            "正在监听 127.0.0.1:\(port) — 路由：/status · /providers · /forecast · /usage/days · /ledger · /dashboard · /mcp",
                            "Listening on 127.0.0.1:\(port) — Routes: /status · /providers · /forecast · /usage/days · /ledger · /dashboard · /mcp"
                        ))
                        .font(theme.font(size: 11, weight: .medium))
                        .foregroundStyle(theme.textSecondary)
                        .textSelection(.enabled)
                    }
                }
            }
        }
        .onAppear {
            apiEnabled = settings.localAPI.isLocalAPIEnabled()
            port = LocalAPI.port() ?? Int(LocalAPI.defaultPort)
        }
        .onReceive(NotificationCenter.default.publisher(for: .localAPIPortChanged).receive(on: DispatchQueue.main)) { _ in
            port = LocalAPI.port() ?? port
        }
    }

    private var baseURL: String {
        "http://127.0.0.1:\(port)"
    }

    private func copyRow(title: String, line: String) -> some View {
        SettingsRow(
            title: title,
            subtitle: line
        ) {
            SettingsActionButton(title: lang.t("复制", "Copy"), iconName: "doc.on.doc", style: .secondary) {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(line, forType: .string)
            }
            .accessibilityLabel(lang.t("复制「\(title)」命令", "Copy \(title)"))
        }
    }

    private func applyAPIEnabled(_ newValue: Bool) {
        guard newValue != settings.localAPI.isLocalAPIEnabled() else { return }
        settings.localAPI.setLocalAPIEnabled(newValue)
        NotificationCenter.default.post(
            name: .localAPISettingsChanged,
            object: nil,
            userInfo: ["enabled": newValue]
        )
    }
}
