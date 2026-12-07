import Foundation
import Quotas

/// The words on a quota card. An outlined theme (Pop) prints them its own
/// way: a short "left"/"used" beside the number, and the reset line's time
/// picked out in bold.
enum QuotaCardText {
    /// The word beside a quota's percentage.
    static func caption(mode: UsageDisplayMode, isOutlined: Bool) -> String {
        guard isOutlined else { return mode.displayLabel }
        return mode == .used ? "已用" : "剩余"
    }

    /// The big number an outlined theme prints on a quota card, and the
    /// short words beside it. A balance and a capped spend print the same
    /// way a percentage does, so every headline reads as one font (#499).
    struct Headline: Equatable {
        let number: String
        let caption: String
    }

    static func headline(for quota: UsageQuota, mode: UsageDisplayMode) -> Headline {
        if let used = quota.formattedDollarUsed, let cap = quota.formattedDollarCap {
            return Headline(number: used, caption: "共 \(cap)")
        }
        if let balance = quota.formattedDollarRemaining {
            return Headline(number: balance, caption: "剩余")
        }
        return Headline(
            number: "\(Int(quota.displayPercent(mode: mode)))%",
            caption: caption(mode: mode, isOutlined: true)
        )
    }

    /// The label over a budget card's amount: extra usage is billed by the
    /// month, an API cost is just what was spent.
    static func spentLabel(for kind: CostUsage.Kind) -> String {
        switch kind {
        case .extraUsage: "本月已消费"
        case .apiCost: "已消费"
        }
    }

    /// The forecast line under a quota's *Resets in…*: *Runs out in 38m —
    /// 34m before it resets*, or *Lasts until it resets*. `nil` — no line —
    /// when the quota has no forecast (CANONICAL_MODEL §5).
    static func forecastLine(for quota: UsageQuota, at now: Date = Date()) -> String? {
        switch quota.forecast(at: now) {
        case nil: nil
        case .lastsUntilReset: "可持续至重置"
        case .runsOut(let runsOutIn, let beforeReset):
            "预计 \(duration(runsOutIn)) 后耗尽（早于重置 \(duration(beforeReset))）"
        }
    }

    /// The tooltip every forecast line carries: it is the window's average,
    /// not a promise about the next burst.
    static let forecastQualifier = "按当前速率"

    /// A compact duration: *42秒*, *38分*, *3小时*, *1小时 12分*, *2天 5小时*.
    static func duration(_ duration: Duration) -> String {
        let total = max(0, Int((duration / .seconds(1)).rounded()))
        if total < 60 { return "\(total)秒" }

        let minutes = total / 60
        if minutes < 60 { return "\(minutes)分" }

        let hours = minutes / 60
        if hours < 24 {
            let remainder = minutes % 60
            return remainder == 0 ? "\(hours)小时" : "\(hours)小时 \(remainder)分"
        }

        let days = hours / 24
        let remainder = hours % 24
        return remainder == 0 ? "\(days)天" : "\(days)天 \(remainder)小时"
    }

    /// A budget's status as a phrase under its amount ("预算内"), not a badge.
    static func budgetPhrase(_ status: BudgetStatus) -> String {
        status.badgeText
    }

    /// A reset line split into its lead ("距重置") and its time
    /// ("2小时 4分"), which an outlined theme sets in bold.
    struct ResetLine: Equatable {
        let lead: String
        let time: String?

        init(_ text: String) {
            if text.hasSuffix(" 后重置") {
                self.lead = "距重置"
                self.time = String(text.dropLast(" 后重置".count))
                return
            }
            for lead in ["Resets in ", "Resets "] where text.hasPrefix(lead) {
                self.lead = "距重置"
                self.time = String(text.dropFirst(lead.count))
                return
            }
            self.lead = text
            self.time = nil
        }

        /// The time alone, for a card too narrow for its lead.
        init(time: String) {
            self.lead = ""
            self.time = time
        }
    }
}

/// The words a quota line prints — the ring card's rows under the ring and
/// the *Bars* page's lines, which used to keep a copy each.
enum QuotaLineText {
    /// The quota's word: its compact title, or its type's name — with the
    /// login's name first when several logins need telling apart.
    static func title(_ quota: UsageQuota, login: String? = nil, shown: (String) -> String = { $0 }) -> String {
        let name = QuotaLabel(quota).name
        return login.map { "\(shown($0)) · \(name)" } ?? name
    }

    /// A percentage in the person's display mode; a balance as its amount.
    static func value(_ quota: UsageQuota, mode: UsageDisplayMode) -> String {
        if quota.isBalance, let dollars = quota.formattedDollarRemaining { return dollars }
        return "\(Int(quota.displayPercent(mode: mode)))%"
    }
}
