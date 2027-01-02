import Foundation
import Providers
import Monitoring
import Leaderboard
import Activity

/// Navigation model for the standalone Settings window sidebar.
/// Sections are grouped the way the sidebar renders them:
/// App → Monitoring → System.
enum SettingsSection: String, CaseIterable, Identifiable {
    case general
    case appearance
    case menuBar
    case providers
    case syncAlerts
    case hooks
    case localAPI
    case notify
    case leaderboard
    case updates
    case logs
    case about

    var id: String { rawValue }

    @MainActor var localizedTitle: String {
        let en = AppLanguage.shared.isEnglish
        switch self {
        case .general: return en ? "General" : "通用"
        case .appearance: return en ? "Appearance" : "外观"
        case .menuBar: return en ? "Menu Bar" : "菜单栏"
        case .providers: return en ? "Providers" : "服务商"
        case .syncAlerts: return en ? "Sync & Alerts" : "同步与提醒"
        case .hooks: return "Hooks"
        case .localAPI: return en ? "Local API" : "本地 API"
        case .notify: return en ? "Notifications" : "推送通知"
        case .leaderboard: return en ? "Leaderboard" : "排行榜"
        case .updates: return en ? "Updates" : "更新"
        case .logs: return en ? "Logs" : "日志"
        case .about: return en ? "About" : "关于"
        }
    }

    var title: String {
        switch self {
        case .general: "通用"
        case .appearance: "外观"
        case .menuBar: "菜单栏"
        case .providers: "服务商"
        case .syncAlerts: "同步与提醒"
        case .hooks: "Hooks"
        case .localAPI: "本地 API"
        case .notify: "推送通知"
        case .leaderboard: "排行榜"
        case .updates: "更新"
        case .logs: "日志"
        case .about: "关于"
        }
    }

    /// Keywords beyond the title that the settings search matches against.
    var searchKeywords: [String] {
        switch self {
        case .general: ["general", "launch", "login", "overview", "daily usage", "burn rate", "pace", "forecast", "run out", "开机", "启动", "总览", "预测"]
        case .appearance: ["appearance", "theme", "dark", "light", "cli", "christmas", "import", "color", "contrast", "status", "high contrast", "native", "icon", "monochrome", "grayscale", "主题", "配色", "图标", "字号", "标题"]
        case .menuBar: ["menu bar", "percentage", "duration", "quota display", "stacked", "status bar", "account", "email", "label", "百分比", "倒计时", "账号"]
        case .providers: ["providers", "claude", "codex", "gemini", "copilot", "zai", "bedrock", "kimi", "minimax", "antigravity", "enable", "服务商"]
        case .syncAlerts: ["sync", "alerts", "background", "refresh", "interval", "notification", "alert", "quota alert", "percent", "webhook", "slack", "json", "status alert", "刷新", "告警", "通知"]
        case .hooks: ["hooks", "claude code", "session", "install", "会话"]
        case .localAPI: ["local api", "mcp", "model context protocol", "localhost", "127.0.0.1", "server", "port", "api", "agent", "curl", "接口"]
        case .notify: ["notify", "iphone", "phone", "lock screen", "live activity", "widget", "gauge", "push", "device", "灵动岛", "推送"]
        case .leaderboard: ["leaderboard", "rank", "username", "tokens", "share", "board", "compete", "hide", "disable", "turn off", "pause", "opt out", "排行"]
        case .updates: ["updates", "sparkle", "beta", "version", "check", "版本", "更新"]
        case .logs: ["logs", "log file", "debug", "report", "日志", "调试"]
        case .about: ["about", "version", "github", "license", "关于", "仓库"]
        }
    }

    /// Sections whose title or keywords match the search filter.
    /// An empty filter matches everything.
    static func matching(filter: String) -> [SettingsSection] {
        let query = filter.trimmingCharacters(in: .whitespaces).lowercased()
        guard !query.isEmpty else { return allCases }
        return allCases.filter { section in
            section.title.lowercased().contains(query)
                || section.searchKeywords.contains { $0.contains(query) }
        }
    }

    var symbolName: String {
        switch self {
        case .general: "gearshape.fill"
        case .appearance: "circle.lefthalf.filled"
        case .menuBar: "menubar.rectangle"
        case .providers: "cpu"
        case .syncAlerts: "arrow.triangle.2.circlepath"
        case .hooks: "antenna.radiowaves.left.and.right"
        case .localAPI: "server.rack"
        case .notify: "iphone.radiowaves.left.and.right"
        case .leaderboard: "trophy.fill"
        case .updates: "arrow.down.circle.fill"
        case .logs: "doc.text.fill"
        case .about: "info.circle.fill"
        }
    }
}

/// Sidebar groups, in display order.
enum SettingsSectionGroup: String, CaseIterable, Identifiable {
    case app
    case monitoring
    case system

    var id: String { rawValue }

    @MainActor var localizedTitle: String {
        let en = AppLanguage.shared.isEnglish
        switch self {
        case .app: return en ? "APP" : "应用"
        case .monitoring: return en ? "MONITORING" : "监控"
        case .system: return en ? "SYSTEM" : "系统"
        }
    }

    var title: String {
        switch self {
        case .app: "应用"
        case .monitoring: "监控"
        case .system: "系统"
        }
    }

    var sections: [SettingsSection] {
        switch self {
        case .app: [.general, .appearance, .menuBar]
        case .monitoring: [.providers, .syncAlerts, .hooks, .localAPI, .notify, .leaderboard]
        case .system: [.updates, .logs, .about]
        }
    }
}
