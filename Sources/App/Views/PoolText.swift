import Foundation
import Providers

/// The words of the pool line under a product's account chips: *240% left
/// across 3 logins*. The pool says the sum and how many logins it spans;
/// this says it as a sentence, and the view only renders it
/// (docs/features/providers/quota-pools/design.md).
enum PoolText {
    /// The line itself, and what VoiceOver reads — the sum in whole percent,
    /// never capped at 100. A pool spans two logins or more, so the count is
    /// always plural.
    static func line(for pool: Pool) -> String {
        "共 \(pool.count) 个账号合计剩余 \(Int(pool.percent))%"
    }

    /// The tooltip: what the sum is made of, and why over 100% is normal.
    static let help = "各账号最紧配额窗口的余量之和。不同账号独立重置，因此总和超过 100% 属正常情况。"
}
