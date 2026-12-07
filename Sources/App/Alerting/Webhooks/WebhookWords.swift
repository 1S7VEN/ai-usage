import Foundation
import Alerting

/// The Webhooks card's words (design-concept/webhooks). The domain answers
/// with cases; what the person reads is here.
enum WebhookWords {
    static let title = "Webhooks"
    static let subtitle = "除了本机提醒外，还可将配额通知发送到 Slack 或自定义 URL。"
    static let add = "添加 Webhook"
    static let emptyTitle = "尚未配置 Webhook"
    static let emptyHint = "添加 Slack 或 JSON 接收地址后，配额提醒也会同步推送到该地址。"
    static let sendTest = "发送测试"
    static let edit = "编辑"
    static let cancel = "取消"
    static let remove = "删除"
    static let save = "保存"
    static let urlLabel = "地址 (URL)"
    static let urlPlaceholder = "https://hooks.slack.com/services/…"
    static let urlUnchanged = "未修改 — 粘贴新 URL 即可替换"
    static let nameLabel = "名称"
    static let namePlaceholder = "默认使用 URL 主机名"
    static let channelLabel = "通道类型"
    static let scopeLabel = "适用范围"
    static let sendsLabel = "推送事件"
    static let quotaAlerts = "配额阈值提醒"
    static let statusAlerts = "状态恶化提醒"
    static let statusAlertsHint = "当账号状态恶化时发送：偏低、告急、已耗尽"
    static let recap = "每周回顾"
    static let recapHint = "每周换周时发送：汇总上周全服务商用量"
    static let signedOutAlerts = "登录失效提醒"
    static let signedOutAlertsHint = "当账号登录状态失效、需要重新登录时发送"
    static let inKeychain = "保存在系统钥匙串中 — Slack URL 通常包含令牌，绝不会写入 settings.json 或日志。"
    static let outsideKeychain = "当前构建无法访问系统钥匙串，URL 将保存在 AI用量 的应用凭据存储中（仅受当前系统账户文件保护加密）；正式发行版会保存在钥匙串中。"
    static let listOutsideKeychain = "当前构建无法访问系统钥匙串，这些 URL 暂存于应用凭据存储中。"

    static func editTitle(_ name: String) -> String { "编辑 \(name)" }

    /// *Your percentages above: 60%, 35%*.
    static func quotaAlertsHint(_ percents: [Int]) -> String {
        percents.isEmpty ? "使用上方设置的阈值 — 暂无自定义比例" : "使用上方设置的阈值：" + percents.map { "\($0)%" }.joined(separator: "、")
    }

    static func channel(_ channel: WebhookChannel) -> String {
        switch channel {
        case .slack: "Slack"
        case .json: "JSON"
        }
    }

    static func scope(_ scope: Webhook.Scope, names: [String: String]) -> String {
        switch scope {
        case .everyLogin: "所有账号"
        case .provider(let id): names[id] ?? id
        }
    }

    static func sends(_ sends: Webhook.Sends) -> String {
        [sends.quotaAlerts ? quotaAlerts : nil, sends.statusAlerts ? statusAlerts : nil,
         sends.recap ? recap : nil,
         sends.signedOutAlerts ? signedOutAlerts : nil]
            .compactMap { $0 }.joined(separator: " · ")
    }

    static func delivery(_ delivery: WebhookDelivery, now: Date) -> String {
        switch delivery {
        case .neverSent: "尚未发送"
        case .sending: "发送中…"
        case .sent(let at): "已发送（\(ago(at, now: now))）"
        case .failed(let failure, _): "发送失败 — \(code(failure))"
        }
    }

    static func code(_ failure: WebhookFailure) -> String {
        switch failure {
        case .status(let status): "\(status)"
        case .timedOut: "超时"
        case .unreachable: "无法连接"
        case .redirectedAway: "发生重定向"
        case .noURL: "缺少 URL"
        }
    }

    static func failureHelp(_ failure: WebhookFailure) -> String {
        switch failure {
        case .status(404), .status(410): "未找到该 URL — 地址可能填写错误或已被吊销。"
        case .status(401), .status(403): "目标服务器拒绝请求 — 密钥或令牌可能已失效。"
        case .timedOut: "10 秒内未收到响应。"
        case .unreachable: "无法连接到目标主机。"
        case .redirectedAway: "URL 跳转到其他站点，出于安全原因 AI用量 不会跟随重定向。"
        case .noURL: "未保留对应的 URL — 请编辑并重新粘贴完整地址。"
        case .status: "上次发送未能成功送达。"
        }
    }

    /// The line under a failure: what happens next.
    static func failure(_ failure: WebhookFailure) -> String {
        "发送失败 — \(code(failure))。\(failureHelp(failure)) 该通知不会自动重发，请检查 URL 后点击「发送测试」。"
    }

    static func refusal(_ refusal: Webhooks.Refusal) -> String {
        switch refusal {
        case .address(.notAURL): "请粘贴以 https:// 开头的完整 URL"
        case .address(.notHTTPS): "请使用 https 链接 — 仅本机或局域网地址允许使用 http。"
        case .sendsNothing: "请至少勾选一种推送事件。"
        }
    }

    private static func ago(_ date: Date, now: Date) -> String {
        let seconds = Int(now.timeIntervalSince(date))
        return switch seconds {
        case ..<60: "刚刚"
        case ..<3600: "\(seconds / 60) 分钟前"
        case ..<86_400: "\(seconds / 3600) 小时前"
        default: "\(seconds / 86_400) 天前"
        }
    }
}
