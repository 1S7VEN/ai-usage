import DataSources
import Quotas
import Foundation
import Testing
@testable import ClaudeBar

/// What the popover prints about a refresh: which data source answered, and
/// which step failed — because each sends the person somewhere different
/// (USER_JOURNEYS F1, F2).
@Suite
struct RefreshReportTests {
    @Test
    func `should say when usage was updated and which data source answered`() {
        let report = RefreshReport(age: "2分钟前", source: "RPC", error: nil, step: nil, hasUsage: true)

        #expect(report.freshness == "更新于 2分钟前 · 通过 RPC")
        #expect(report.failure == nil)
        #expect(report.isLastSeen == false)
    }

    @Test
    func `should keep the last usage marked last seen, and say the key couldn't be read, when a refresh fails at the key`() {
        let report = RefreshReport(
            age: "3h ago", source: "API",
            error: UsageError.sessionExpired(hint: "Run `codex` in terminal to log in again."), step: .lookup,
            hasUsage: true
        )

        #expect(report.freshness == "上次成功 3h ago · 通过 API")
        #expect(report.isLastSeen)
        #expect(report.failure?.headline == "无法读取凭据或密钥")
        #expect(report.failure?.detail.contains("Run `codex` in terminal to log in again.") == true)
    }

    @Test
    func `should headline each failed step differently, so the person knows where to look`() {
        #expect(RefreshReport.headline(for: .lookup) == "无法读取凭据或密钥")
        #expect(RefreshReport.headline(for: .fetch) == "无法连接服务")
        #expect(RefreshReport.headline(for: .mapping) == "未能解析用量数据")
    }

    @Test
    func `should show only the error's message when no step is known to have failed`() {
        let report = RefreshReport(
            age: nil, source: nil,
            error: UsageError.executionFailed("Codex CLI session not checked."), step: nil, hasUsage: false
        )

        #expect(report.freshness == nil)
        #expect(report.failure?.headline == nil)
        #expect(report.failure?.detail == "Codex CLI session not checked.")
    }
}
