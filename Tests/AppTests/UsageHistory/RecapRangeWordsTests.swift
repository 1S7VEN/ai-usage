import Testing
import Foundation
import Monitoring
@testable import ClaudeBar

/// The recap's range choice in words: each range named for what it is
/// compared with, and an empty range said, never shown as zeros.
@Suite
struct RecapRangeWordsTests {
    @Test func `should say which week each range is compared with`() {
        #expect(RecapRange.this(.week).comparedWith == "较上周")
        #expect(RecapRange.last(.week).comparedWith == "较前一周")
    }

    @Test func `should say which month each range is compared with`() {
        #expect(RecapRange.this(.month).comparedWith == "较上月")
        #expect(RecapRange.last(.month).comparedWith == "较前一月")
    }

    @Test func `should say the chosen week held nothing`() {
        #expect(RecapRange.this(.week).emptyNote == "本周无记录。")
        #expect(RecapRange.last(.week).emptyNote == "上周无记录。")
    }

    @Test func `should say the chosen month held nothing`() {
        #expect(RecapRange.this(.month).emptyNote == "本月无记录。")
        #expect(RecapRange.last(.month).emptyNote == "上月无记录。")
    }

    @Test func `should name all four ranges for the chips`() {
        #expect(RecapRange.this(.week).title == "本周")
        #expect(RecapRange.last(.week).title == "上周")
        #expect(RecapRange.this(.month).title == "本月")
        #expect(RecapRange.last(.month).title == "上月")
    }
}
