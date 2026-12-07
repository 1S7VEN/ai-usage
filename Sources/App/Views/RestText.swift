import Foundation

/// The words of *Rest when empty*: the page's line, the Settings card and
/// row, the menu bar's tooltip. The domain says whether a product rests and
/// since when; this says it, and the views only render it
/// (docs/features/monitoring/rest-when-empty/design.md).
enum RestText {
    /// The label on a resting product's page, beside PAUSED's kind.
    static let label = "休眠中"

    /// The line beside the label: why, and since when.
    static func line(since: Date) -> String {
        "所有账号已用尽 · 自 \(since.formatted(date: .omitted, time: .shortened)) 起"
    }

    /// The button that draws it as usual until it has had room.
    static let showAnyway = "仍显示"

    /// The Settings card.
    static let cardTitle = "用尽时休眠"
    static let cardSubtitle = "当所有账号都已耗尽时，将该服务商变暗显示直到下次刷新恢复余量（开关保持开启）。"

    /// The product's row in Settings → Providers while it rests.
    static let row = "休眠中（等待重置）"

    /// Added to a resting readout's tooltip in the menu bar.
    static let readoutSuffix = "· 休眠中"
}
