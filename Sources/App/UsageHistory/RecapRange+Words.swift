import Monitoring
import Foundation

/// The recap's range choice, in words: the chip's name, what each range is
/// compared with, and what the card says of an empty one. The weeks and months
/// are the domain's (`RecapPeriod`, `RecapRange.range(containing:calendar:)`).
extension RecapRange: Identifiable {
    public var id: Self { self }

    /// The chip's name.
    var title: String {
        switch self {
        case .this(let period): "本\(period.word)"
        case .last(let period): "上\(period.word)"
        }
    }

    /// What its change is against — the period before the one it names.
    var comparedWith: String {
        switch self {
        case .this(let period): "较上\(period.word)"
        case .last(let period): "较前一\(period.word)"
        }
    }

    /// What the card says when the range held nothing — never zeros.
    var emptyNote: String { "\(title)无记录。" }
}

extension RecapPeriod {
    /// The period's word, in the pieces that say *周* or *月*.
    var word: String {
        switch self {
        case .week: "周"
        case .month: "月"
        }
    }
}
