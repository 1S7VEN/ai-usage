import Testing
@testable import Quotas

@Suite
struct UsageDisplayModeTests {

    // MARK: - Display Label

    @Test
    func `should label the remaining mode 剩余`() {
        // Given
        let mode = UsageDisplayMode.remaining

        // When & Then
        #expect(mode.displayLabel == "剩余")
    }

    @Test
    func `should label the used mode 已用`() {
        // Given
        let mode = UsageDisplayMode.used

        // When & Then
        #expect(mode.displayLabel == "已用")
    }

    // MARK: - Raw Value Persistence

    @Test
    func `should save the remaining mode as remaining in settings`() {
        #expect(UsageDisplayMode.remaining.rawValue == "remaining")
    }

    @Test
    func `should save the used mode as used in settings`() {
        #expect(UsageDisplayMode.used.rawValue == "used")
    }

    @Test
    func `should read back the saved mode and ignore an unknown one`() {
        #expect(UsageDisplayMode(rawValue: "remaining") == .remaining)
        #expect(UsageDisplayMode(rawValue: "used") == .used)
        #expect(UsageDisplayMode(rawValue: "invalid") == nil)
    }
}