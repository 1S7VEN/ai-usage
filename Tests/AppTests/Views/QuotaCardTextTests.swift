import Foundation
import Testing
import Quotas
@testable import ClaudeBar

/// The words on a quota card. An outlined theme (Pop) prints them the
/// design's way: a short "left"/"used" beside the number, and the reset
/// line's time picked out in bold.
@Suite
struct QuotaCardTextTests {
    // MARK: - Caption

    @Test func `should caption a quota 剩余 or 已用 in full on a glass theme`() {
        #expect(QuotaCardText.caption(mode: .remaining, isOutlined: false) == "剩余")
        #expect(QuotaCardText.caption(mode: .used, isOutlined: false) == "已用")
        #expect(QuotaCardText.caption(mode: .pace, isOutlined: false) == "剩余")
    }

    @Test func `should caption a quota 剩余 or 已用 beside the number on an outlined theme`() {
        #expect(QuotaCardText.caption(mode: .remaining, isOutlined: true) == "剩余")
        #expect(QuotaCardText.caption(mode: .used, isOutlined: true) == "已用")
        #expect(QuotaCardText.caption(mode: .pace, isOutlined: true) == "剩余")
    }

    // MARK: - Headline (#499: dollars print like percentages)

    @Test func `should headline a quota with its percentage and say 剩余 beside it`() {
        let quota = UsageQuota(percentRemaining: 62, quotaType: .session, providerId: "claude")
        let headline = QuotaCardText.headline(for: quota, mode: .remaining)
        #expect(headline == .init(number: "62%", caption: "剩余"))
    }

    @Test func `should headline a credit balance with its amount and say 剩余 beside it`() {
        let quota = UsageQuota(percentRemaining: 97, quotaType: .modelSpecific("Credits"), providerId: "openrouter", dollarRemaining: Decimal(string: "24.19"))
        let headline = QuotaCardText.headline(for: quota, mode: .remaining)
        #expect(headline == .init(number: "$24.19", caption: "剩余"))
    }

    @Test func `should headline a capped spend with what was spent and its cap beside it`() {
        let quota = UsageQuota(percentRemaining: 75, quotaType: .modelSpecific("Spend"), providerId: "cursor", dollarUsed: 125, dollarCap: 500)
        let headline = QuotaCardText.headline(for: quota, mode: .remaining)
        #expect(headline == .init(number: "$125.00", caption: "共 $500"))
    }

    // MARK: - Reset line

    @Test func `should pick out the time of a reset countdown in bold`() {
        let line = QuotaCardText.ResetLine("2小时 4分 后重置")
        #expect(line.lead == "距重置")
        #expect(line.time == "2小时 4分")
    }

    @Test func `should pick out the day and time a quota resets in bold`() {
        let line = QuotaCardText.ResetLine("Resets Tue 9:00")
        #expect(line.lead == "距重置")
        #expect(line.time == "Tue 9:00")
    }

    @Test func `should pick out soon in bold when a quota resets soon`() {
        let line = QuotaCardText.ResetLine("Resets soon")
        #expect(line.lead == "距重置")
        #expect(line.time == "soon")
    }

    @Test func `should show only the reset time on a narrow card`() {
        let line = QuotaCardText.ResetLine(time: "3d 10h 59m")
        #expect(line.lead.isEmpty)
        #expect(line.time == "3d 10h 59m")
    }

    @Test func `should show any other reset text plainly, with nothing in bold`() {
        let line = QuotaCardText.ResetLine("Renews monthly")
        #expect(line.lead == "Renews monthly")
        #expect(line.time == nil)
    }

    // MARK: - The forecast line

    private static let now = Date(timeIntervalSince1970: 1_800_000_000)

    private func session(left: Double, length: TimeInterval?, resetsIn: TimeInterval?) -> UsageQuota {
        UsageQuota(
            percentRemaining: left, quotaType: .session, providerId: "claude",
            resetsAt: resetsIn.map { Self.now.addingTimeInterval($0) }, windowDuration: length
        )
    }

    @Test func `should say when a window runs out and how long before it resets`() {
        // 20% left of a 3h 44m window with 1h 12m to the reset.
        let quota = session(left: 20, length: 13_440, resetsIn: 4_320)
        #expect(QuotaCardText.forecastLine(for: quota, at: Self.now) == "预计 38分 后耗尽（早于重置 34分）")
    }

    @Test func `should say it lasts until it resets when spent slower than its window`() {
        let quota = session(left: 90, length: 5 * 3600, resetsIn: 72 * 60)
        #expect(QuotaCardText.forecastLine(for: quota, at: Self.now) == "可持续至重置")
    }

    @Test func `should print no forecast line when the quota has nothing to forecast`() {
        // A reset with no window length, a used-up quota, and a prepaid
        // balance with no ceiling: no line at all.
        let noLength = session(left: 40, length: nil, resetsIn: 3_600)
        let usedUp = session(left: 0, length: 5 * 3600, resetsIn: 72 * 60)
        let balance = UsageQuota(
            percentRemaining: 100, quotaType: .timeLimit("Credits"), providerId: "vercel-gateway",
            resetsAt: Self.now.addingTimeInterval(72 * 60), windowDuration: 5 * 3600,
            dollarRemaining: 12.40
        )

        #expect(QuotaCardText.forecastLine(for: noLength, at: Self.now) == nil)
        #expect(QuotaCardText.forecastLine(for: usedUp, at: Self.now) == nil)
        #expect(QuotaCardText.forecastLine(for: balance, at: Self.now) == nil)
    }

    @Test func `should print a run-out in seconds, minutes, hours and days`() {
        #expect(QuotaCardText.duration(.seconds(42)) == "42秒")
        #expect(QuotaCardText.duration(.seconds(38 * 60)) == "38分")
        #expect(QuotaCardText.duration(.seconds(3 * 3_600)) == "3小时")
        #expect(QuotaCardText.duration(.seconds(3_600 + 12 * 60)) == "1小时 12分")
        #expect(QuotaCardText.duration(.seconds(2 * 86_400 + 5 * 3_600)) == "2天 5小时")
    }
}

/// The words on a budget card as an outlined theme (Pop) prints them.
@Suite
struct BudgetCardTextTests {
    @Test func `should label extra usage as this month's spend and API cost as a spend`() {
        #expect(QuotaCardText.spentLabel(for: .extraUsage) == "本月已消费")
        #expect(QuotaCardText.spentLabel(for: .apiCost) == "已消费")
    }

    @Test func `should say how a budget is going as a phrase, not a badge`() {
        #expect(QuotaCardText.budgetPhrase(.withinBudget) == "预算内")
        #expect(QuotaCardText.budgetPhrase(.approachingLimit) == "接近上限")
        #expect(QuotaCardText.budgetPhrase(.overBudget) == "超出预算")
    }
}
