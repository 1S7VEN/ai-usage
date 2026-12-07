import DataSources
import Foundation
import Providers
import Testing
@testable import ClaudeBar
import Storage

/// The words of the Accounts card, from the definition — so every provider
/// that can have accounts gets the same card with no `switch` on its id.
@MainActor
@Suite
struct AccountsCardTextTests {
    private func codex(_ logins: [ProviderAccountConfig] = []) throws -> Provider {
        let settings = Storage.makeSettings(fileURL: FileManager.default.temporaryDirectory.appendingPathComponent("accounts-card-\(UUID().uuidString).json"))
        return try ProviderFactory.make("codex", settings: settings, accounts: logins)
    }

    private func login(_ id: String, folder: String, madeBy: AccountOrigin) -> ProviderAccountConfig {
        ProviderAccountConfig(accountId: id, label: "", email: "\(id)@example.com",
                              probeConfig: ["folder": folder, "accountId": id], madeBy: madeBy)
    }

    @Test
    func `should say how many accounts the provider has`() throws {
        #expect(AccountsCardText(provider: try codex()).count == "1 个账号")
        #expect(AccountsCardText(provider: try codex([login("a", folder: "/tmp/a", madeBy: .folder)])).count == "2 个账号")
    }

    @Test
    func `should offer Codex's ways to add an account, easiest first`() throws {
        let text = AccountsCardText(provider: try codex())

        #expect(text.ways.map(\.label) == ["通过浏览器登录", "选择已登录配置目录"])
    }

    @Test
    func `should offer only to enter an API key for a provider the person added`() throws {
        var draft = ProviderDraft(start: .api)
        draft.url = "https://openrouter.ai/api/v1/auth/key"
        draft.key = .apiKey
        draft.measure = .percentUsed
        draft.used = "$.used"
        draft.name = "OpenRouter"
        let settings = Storage.makeSettings(fileURL: FileManager.default.temporaryDirectory.appendingPathComponent("accounts-card-\(UUID().uuidString).json"))
        let provider = ProviderFactory.make(try draft.definition(id: "custom-openrouter"), settings: settings)

        #expect(AccountsCardText(provider: provider).ways.map(\.label) == ["输入API key"])
    }

    @Test
    func `should describe, re-sign and remove an API account without mentioning a CLI or folder`() throws {
        let settings = Storage.makeSettings(fileURL: FileManager.default.temporaryDirectory.appendingPathComponent("accounts-card-\(UUID()).json"))
        let provider = try ProviderFactory.make("deepseek", settings: settings,
                                          accounts: [ProviderAccountConfig(accountId: "work", label: "Work", probeConfig: [:], madeBy: .form)])
        let text = AccountsCardText(provider: provider)
        #expect(text.defaultLoginDescription == "默认账号")
        #expect(text.reauthHelp(for: provider.defaultAccount) == "请在设置中更新默认账号的密钥，然后刷新。")
        #expect(text.reauthHelp(for: provider.accounts[1]) == "请移除此账号后使用有效密钥重新添加。")
        #expect(text.removeMessage(for: provider.accounts[1]) == "从 AI用量 移除「Work」并删除其已保存密钥。")
    }

    @Test
    func `should show Codex's own sign-in command for a chosen folder`() throws {
        let text = AccountsCardText(provider: try codex())

        #expect(text.signInCommand(in: "/Users/me/work") == #"CODEX_HOME=/Users/me/work codex -c 'cli_auth_credentials_store="file"' login"#)
    }

    @Test
    func `should quote a folder with a space so the sign-in command works when pasted into a terminal`() throws {
        let text = AccountsCardText(provider: try codex())

        #expect(text.signInCommand(in: "/Users/me/My Work")?.hasPrefix("CODEX_HOME='/Users/me/My Work' codex") == true)
    }

    @Test
    func `should say what goes with an account when the person removes it`() throws {
        let made = "/Users/me/.claudebar/accounts/codex/\(UUID().uuidString.lowercased())"
        let provider = try codex([login("a", folder: made, madeBy: .signIn), login("b", folder: "/Users/me/codex-b", madeBy: .folder)])
        let text = AccountsCardText(provider: provider)

        #expect(text.removeMessage(for: provider.accounts[1]) == "从 AI用量 移除「a@example.com」并删除 AI用量 为其保存的登录凭证。")
        #expect(text.removeMessage(for: provider.accounts[2]) == "从 AI用量 移除「b@example.com」，原账号登录及目录保持不变。")
    }

    @Test
    func `should sign a login ClaudeBar made in again from the card, and tell the person how for one they chose`() throws {
        let made = "/Users/me/.claudebar/accounts/codex/\(UUID().uuidString.lowercased())"
        let provider = try codex([login("a", folder: made, madeBy: .signIn), login("b", folder: "/Users/me/codex-b", madeBy: .folder)])
        let text = AccountsCardText(provider: provider)

        #expect(text.reauthHelp(for: provider.accounts[1]) == nil)
        #expect(text.reauthHelp(for: provider.accounts[2]) == #"请手动重新登录：CODEX_HOME=/Users/me/codex-b codex -c 'cli_auth_credentials_store="file"' login — 完成后再刷新。"#)
    }

    @Test func `should keep a folder account's folder on removal and ask to sign in with the CLI, not for a new key`() throws {
        let json = #"{"profile":{"id":"example","name":"Example"},"cli":"example","defaultDataSource":"file","dataSources":[{"kind":"file","fetch":{"file":{"path":"/tmp/example.json"}},"mapping":{"json":{"quotas":[]}}}],"settings":[{"id":"home","label":"Home Folder","scope":"account","kind":"path"}],"accounts":{"patch":{}}}"#
        let settings = Storage.makeSettings(fileURL: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
        let account = ProviderAccountConfig(accountId: "work", label: "Work", probeConfig: ["home": "/tmp/work profile"], madeBy: .form)
        let provider = ProviderFactory.make(try ProviderDefinition.parse(Data(json.utf8)), settings: settings, accounts: [account])
        let text = AccountsCardText(provider: provider)

        #expect(text.removeMessage(for: provider.accounts[1]) == "从 AI用量 移除「Work」，原账号登录及目录保持不变。")
        #expect(text.reauthHelp(for: provider.accounts[1]) == "请在 /tmp/work profile 中使用你的 CLI 重新登录，然后刷新。")
    }

    @Test func `should show the provider's own sign-in hint when the default login's key is refused`() throws {
        let json = #"{"profile":{"id":"example","name":"Example"},"defaultDataSource":"api","dataSources":[{"kind":"api","credential":{"sqlite":{"path":"~/example.db","query":"SELECT 1","fields":{},"hint":"Sign in again in Example, then refresh."}},"fetch":{"http":{"url":"https://example.test"}},"mapping":{"json":{"quotas":[]}}}]}"#
        let settings = Storage.makeSettings(fileURL: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
        let provider = ProviderFactory.make(try ProviderDefinition.parse(Data(json.utf8)), settings: settings)

        #expect(AccountsCardText(provider: provider).reauthHelp(for: provider.defaultAccount) == "Sign in again in Example, then refresh.")
    }
}
