import Foundation
import Testing
import Quotas
@testable import ClaudeBar

@MainActor
struct CodexHistoryTests {
    @Test func keepsLatestReadingAcrossSwitchAndRestart() throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: file) }
        let history = CodexHistory(file: file)
        func add(_ email: String, _ value: Double, login: String = "codex") {
            let snapshot = UsageSnapshot(
                providerId: "codex",
                quotas: [
                    .init(percentRemaining: value, quotaType: .session, providerId: "codex"),
                    .init(percentRemaining: 42, quotaType: .weekly, providerId: "codex")
                ],
                capturedAt: Date(timeIntervalSince1970: value), accountEmail: email)
            history.record(snapshot, login: login, fallback: nil)
        }
        add("a@example.org", 10)
        add("b@example.org", 20)
        add("A@example.org", 30)
        add("a@example.org", 5)
        add("b@example.org", 50, login: "codex.other")
        let restored = CodexHistory(file: file)
        try #require(restored.entries.count == 3)
        #expect(restored.entries[1].windows.map(\.remaining) == [30, 42])
        let attrs = try FileManager.default.attributesOfItem(atPath: file.path)
        #expect(attrs[.posixPermissions] as? Int == 0o600)
        restored.forget(login: "codex.other")
        restored.remove(id: restored.entries[0].id)
        let last = CodexHistory(file: file)
        #expect(last.entries.map(\.email) == ["b@example.org"])
    }
}
