import DataSources
import Foundation
import Providers
import Testing
@testable import ClaudeBar
import Storage

/// The words of Settings' Data source section, from a definition — so a
/// provider that is data needs no card of its own.
@Suite
struct DataSourceSectionTextTests {
    private func codex() throws -> ProviderDefinition { try ProviderFactory.builtIn("codex") }
    private func claude() throws -> ProviderDefinition { try ProviderFactory.builtIn("claude") }

    @Test
    func `should title the data source section with the provider's name and that it is built in`() throws {
        let text = DataSourceSectionText(definition: try codex())

        #expect(text.title == "Codex 配置")
        #expect(text.subtitle == "适用于所有 Codex 账号的数据获取方式")
        #expect(text.origin == "内置")
        #expect(DataSourceSectionText(definition: try claude()).subtitle == "适用于所有 Claude 账号的数据获取方式")
    }

    @Test
    func `should offer only the data sources a person can pick`() throws {
        let text = DataSourceSectionText(definition: try codex())

        #expect(text.choices.map(\.kind) == ["rpc", "api"])
        #expect(text.choices.map(\.label) == ["RPC", "API"])
    }

    @Test
    @MainActor
    func `should show where the key is looked for as a path through places`() throws {
        let settings = Storage.makeSettings(fileURL: FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).json"))
        let claude = ProviderFactory.make(try claude(), settings: settings)
        let text = DataSourceSectionText(definition: claude.configuration.definitionAsRun)

        #expect(text.lookupOrder(for: "api")
            == "${CLAUDE_CONFIG_DIR:-~/.claude}/.credentials.json → Keychain “Claude Code-credentials” → $CLAUDE_CODE_OAUTH_TOKEN")
        #expect(text.lookupOrder(for: "cli") == nil)
    }

    @Test
    func `should say in one sentence what ClaudeBar tries when a data source is unavailable`() throws {
        #expect(DataSourceSectionText(definition: try claude()).fallback(for: "api") == "若 API 不可用，AI用量 将自动尝试 CLI。")
        #expect(DataSourceSectionText(definition: try codex()).fallback(for: "rpc") == "若 RPC 不可用，AI用量 将自动尝试 Terminal。")
        #expect(DataSourceSectionText(definition: try codex()).fallback(for: "api") == nil)
    }

    @Test
    func `should say background refresh is capped at 15 min while Claude's cached API is in use`() throws {
        #expect(DataSourceSectionText(definition: try claude()).cacheNote(for: "api")
            == "用量数据会缓存 15 分钟，因此使用 API 时后台刷新间隔最短限制为 15 分钟。")
        #expect(DataSourceSectionText(definition: try claude()).cacheNote(for: "cli") == nil)
    }

    @Test
    func `should say what came back from a connection test, or which step failed`() {
        #expect(DataSourceSectionText.testResult(.success(Response(status: 200, body: Data()))) == "已连接 · 200")
        #expect(DataSourceSectionText.testResult(.success(Response(text: "screen"))) == "已连接")
        #expect(DataSourceSectionText.testResult(.failure(DataSourceError(.lookup, .authenticationRequired)))
            .hasPrefix("无法读取凭据或密钥 · "))
    }

    @Test
    func `should say where a provider's CLI is found`() throws {
        let text = DataSourceSectionText(definition: try claude())

        #expect(text.cliLocation?.placeholder == "自动检测到：claude")
        #expect(text.cliLocation?.help.contains("添加账号") == true)
    }

    @Test
    func `should show no CLI location for a provider without a CLI`() throws {
        var draft = ProviderDraft(start: .api)
        draft.url = "https://example.test/usage"
        draft.key = .apiKey
        draft.measure = .percentUsed
        draft.used = "$.used"
        draft.name = "Example"

        #expect(DataSourceSectionText(definition: try draft.definition(id: "custom-example")).cliLocation == nil)
    }
}
