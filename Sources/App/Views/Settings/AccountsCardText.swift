import Foundation
import Providers
import Quotas

/// The words of the Accounts card, read from the provider's definition —
/// one card for every provider that can have accounts.
@MainActor
struct AccountsCardText {
    struct Way: Equatable {
        let way: AddAccountWay
        let label: String
    }

    let provider: Provider

    var count: String {
        "\(provider.accounts.count) 个账号"
    }

    var defaultLoginDescription: String {
        provider.definition.cli == nil ? "默认账号" : "你本机 \(provider.name) CLI 的当前登录"
    }

    /// *Add Account*'s choices — what the definition says, easiest first.
    var ways: [Way] {
        (provider.definition.accounts?.ways ?? []).map { way in
            switch way {
            case .signIn: Way(way: way, label: "通过浏览器登录")
            case .folder: Way(way: way, label: "选择已登录配置目录")
            case .form: Way(way: way, label: "输入\(fields.first?.label ?? "详细信息")")
            }
        }
    }

    /// What *Add Account*'s form asks for.
    var fields: [Setting] { provider.accounts.form }

    /// The login a person runs themselves to sign in to `folder`.
    func signInCommand(in folder: String) -> String? {
        guard let call = try? provider.definition.signInCall(into: folder) else { return nil }
        let variables = call.environment.set.sorted { $0.key < $1.key }.map { "\($0.key)=\(Self.shellQuoted($0.value))" }
        return (variables + [call.cli] + call.args.map(Self.shellQuoted)).joined(separator: " ")
    }

    func removeMessage(for account: Account) -> String {
        if account.madeBy == .form, signedInFolder(of: account) == nil {
            return "从 AI用量 移除「\(account.displayName)」并删除其已保存密钥。"
        }
        if account.folder?.goesWithAccount == true {
            return "从 AI用量 移除「\(account.displayName)」并删除 AI用量 为其保存的登录凭证。"
        }
        return "从 AI用量 移除「\(account.displayName)」，原账号登录及目录保持不变。"
    }

    /// Whether the last refresh says the login needs signing in again.
    func needsReauth(_ account: Account) -> Bool {
        guard let tag = (account.lastError as? UsageError)?.tag else { return false }
        return tag == "sessionExpired" || tag == "authenticationRequired"
    }

    /// `nil` when the card can sign in again itself — a folder ClaudeBar
    /// made; otherwise how the person does it in their own folder.
    func reauthHelp(for account: Account) -> String? {
        if account.madeBy == .form {
            if let folder = signedInFolder(of: account) {
                return "请在 \(folder) 中使用你的 CLI 重新登录，然后刷新。"
            }
            return "请移除此账号后使用有效密钥重新添加。"
        }
        if account.isDefault, provider.definition.cli == nil {
            // The key lookup says how its key comes back — Cursor: the app's own login.
            return provider.configuration.keyHint ?? "请在设置中更新默认账号的密钥，然后刷新。"
        }
        guard let folder = account.folder, !folder.goesWithAccount else { return nil }
        guard let command = signInCommand(in: folder.url.path) else { return "请在 \(folder.url.path) 中重新登录，然后刷新。" }
        return "请手动重新登录：\(command) — 完成后再刷新。"
    }

    /// As a shell needs it to arrive unchanged — so a pasted command works.
    private static func shellQuoted(_ argument: String) -> String {
        let plain = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-_./=:@~"))
        guard argument.unicodeScalars.contains(where: { !plain.contains($0) }) else { return argument }
        return "'" + argument.replacingOccurrences(of: "'", with: #"'\''"#) + "'"
    }

    /// The folder an account made by the form signed in at — its path setting.
    private func signedInFolder(of account: Account) -> String? {
        fields.lazy.compactMap { $0.path(in: account.values) }.first
    }
}
