import Testing
@testable import ClaudeBar

@Suite
struct PopoverTextSizeTests {

    // MARK: - Raw Value Persistence

    @Test
    func `each size has its own raw value`() {
        #expect(PopoverTextSize.medium.rawValue == "medium")
        #expect(PopoverTextSize.large.rawValue == "large")
        #expect(PopoverTextSize.extraLarge.rawValue == "extraLarge")
        #expect(PopoverTextSize(rawValue: "invalid") == nil)
    }

    // MARK: - Fallback Decoding

    @Test
    func `default is medium`() {
        #expect(PopoverTextSize.default == .medium)
    }

    @Test
    func `known stored values decode to their case`() {
        #expect(PopoverTextSize(storedRawValue: "medium") == .medium)
        #expect(PopoverTextSize(storedRawValue: "large") == .large)
        #expect(PopoverTextSize(storedRawValue: "extraLarge") == .extraLarge)
    }

    @Test
    func `unknown stored value falls back to default`() {
        // A settings file written by a newer build (or edited by hand) must
        // never break this build: an unrecognized size quietly renders default.
        #expect(PopoverTextSize(storedRawValue: "jumbo") == .medium)
        #expect(PopoverTextSize(storedRawValue: "") == .medium)
    }

    // MARK: - Display Label

    @Test
    func `display labels read 默认 大号 超大`() {
        #expect(PopoverTextSize.medium.displayLabel == "默认")
        #expect(PopoverTextSize.large.displayLabel == "大号")
        #expect(PopoverTextSize.extraLarge.displayLabel == "超大")
    }

    // MARK: - The Picker Is Complete

    @Test
    func `all cases are the three offered sizes, smallest first`() {
        // The settings control renders `allCases`, so a case missing here is a
        // size the user can never pick.
        #expect(PopoverTextSize.allCases == [.medium, .large, .extraLarge])
    }

    @Test
    func `no size is offered below the current design`() {
        // #364 asked for more readable text. A "Small" step would be the one
        // setting that renders the 7pt clock glyphs and 8pt card labels smaller
        // than they are today, so the enum offers no such case.
        #expect(!PopoverTextSize.allCases.contains { $0.displayLabel == "Small" })
    }
}
