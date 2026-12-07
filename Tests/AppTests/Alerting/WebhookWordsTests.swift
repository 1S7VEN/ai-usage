import Testing
import Foundation
import Alerting
@testable import ClaudeBar

/// What the Webhooks card says, in the person's words.
@Suite
struct WebhookWordsTests {
    private let now = Date(timeIntervalSince1970: 1_792_662_060)

    @Test func `should say nothing was sent yet before the first send`() {
        #expect(WebhookWords.delivery(.neverSent, now: now) == "尚未发送")
    }

    @Test func `should say how long ago the last send arrived`() {
        #expect(WebhookWords.delivery(.sent(at: now.addingTimeInterval(-120)), now: now) == "已发送（2 分钟前）")
        #expect(WebhookWords.delivery(.sent(at: now), now: now) == "已发送（刚刚）")
    }

    @Test func `should name the code a failed send got`() {
        #expect(WebhookWords.delivery(.failed(.status(404), at: now), now: now) == "发送失败 — 404")
        #expect(WebhookWords.delivery(.failed(.timedOut, at: now), now: now) == "发送失败 — 超时")
    }

    @Test func `should explain a URL that wasn't found or was refused`() {
        #expect(WebhookWords.failureHelp(.status(404)) == "未找到该 URL — 地址可能填写错误或已被吊销。")
        #expect(WebhookWords.failureHelp(.status(403)) == "目标服务器拒绝请求 — 密钥或令牌可能已失效。")
        #expect(WebhookWords.failureHelp(.timedOut) == "10 秒内未收到响应。")
    }

    @Test func `should word each refusal so the person can fix the form`() {
        #expect(WebhookWords.refusal(.address(.notHTTPS)) == "请使用 https 链接 — 仅本机或局域网地址允许使用 http。")
        #expect(WebhookWords.refusal(.address(.notAURL)) == "请粘贴以 https:// 开头的完整 URL")
        #expect(WebhookWords.refusal(.sendsNothing) == "请至少勾选一种推送事件。")
    }

    @Test func `should name the scope by its provider, or every login`() {
        let names = ["claude": "Claude"]
        #expect(WebhookWords.scope(.everyLogin, names: names) == "所有账号")
        #expect(WebhookWords.scope(.provider("claude"), names: names) == "Claude")
    }

    @Test func `should list what a webhook sends`() {
        #expect(WebhookWords.sends(Webhook.Sends(quotaAlerts: true, statusAlerts: true)) == "配额阈值提醒 · 状态恶化提醒")
        #expect(WebhookWords.sends(Webhook.Sends(quotaAlerts: false, statusAlerts: true)) == "状态恶化提醒")
        #expect(WebhookWords.sends(Webhook.Sends(quotaAlerts: false, statusAlerts: true, signedOutAlerts: true))
                == "状态恶化提醒 · 登录失效提醒")
        #expect(WebhookWords.sends(Webhook.Sends(quotaAlerts: false, statusAlerts: false, recap: true,
                                                 signedOutAlerts: true)) == "每周回顾 · 登录失效提醒")
    }

    @Test func `should name each channel as the card prints it`() {
        #expect(WebhookWords.channel(.slack) == "Slack")
        #expect(WebhookWords.channel(.json) == "JSON")
    }
}
