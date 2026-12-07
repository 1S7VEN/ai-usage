import SwiftUI
import AppKit
import DataSources
import Monitoring
import Providers

/// *Add Account*: how (the definition's ways) → verify (who it is, then a
/// first fetch) → an optional name. Nothing is added until ClaudeBar knows
/// who the login is; *Add anyway* exists only after that.
struct AddAccountSheet: View {
    let provider: Provider
    let monitor: QuotaMonitor
    @Environment(\.dismiss) private var dismiss
    @Environment(\.appTheme) private var theme

    private enum Step {
        case how
        case form
        case signingIn(Task<Void, Never>)
        case verify(Account, fetch: FetchCheck)
        case name(Account)
        case failed(String)
    }

    private enum FetchCheck {
        case running
        case passed
        case failed(String)
    }

    @State private var step: Step = .how
    @State private var name = ""
    @State private var entered: [String: String] = [:]

    private var text: AccountsCardText { AccountsCardText(provider: provider) }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("添加 \(provider.name) 账号").font(.title3.bold()).foregroundStyle(theme.textPrimary)
            content
        }
        .padding(24)
        .frame(width: 440)
        .onAppear {
            if text.ways.count == 1, let only = text.ways.first { start(only.way) }
        }
    }

    @ViewBuilder
    private var content: some View {
        switch step {
        case .how:
            Text("选择添加方式：")
                .font(theme.font(size: 12))
                .foregroundStyle(theme.textSecondary)
            ForEach(text.ways, id: \.label) { way in
                Button { start(way.way) } label: {
                    Label(way.label, systemImage: way.way == .signIn ? "globe" : way.way == .folder ? "folder" : "key")
                        .font(theme.font(size: 13, weight: .medium))
                        .foregroundStyle(theme.textPrimary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 10)
                        .background(RoundedRectangle(cornerRadius: 8).fill(theme.glassBackground))
                        .overlay(RoundedRectangle(cornerRadius: 8).stroke(theme.glassBorder, lineWidth: theme.cardBorderWidth))
                        .contentShape(.rect)
                }
                .buttonStyle(.plain)
            }
            HStack { Spacer(); Button("取消") { dismiss() }.keyboardShortcut(.cancelAction) }

        case .form:
            ForEach(text.fields) { setting in
                SettingField(setting: setting, value: Binding(
                    get: { setting.value(from: entered[setting.id]) },
                    set: { entered[setting.id] = $0 }
                ))
            }
            Text("仅用于当前账号，密钥将安全保存在系统钥匙串中。")
                .font(.caption).foregroundStyle(theme.textSecondary)
            HStack {
                Spacer()
                Button("取消") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("添加") { addFromForm() }.keyboardShortcut(.defaultAction)
            }

        case .signingIn(let task):
            HStack(spacing: 10) {
                ProgressView().controlSize(.small)
                Text("请在浏览器中完成登录…").foregroundStyle(theme.textPrimary)
            }
            Text("AI用量 已为此账号创建独立配置目录，不会影响你原有的 \(provider.name) 登录状态。")
                .font(.callout).foregroundStyle(theme.textSecondary)
            HStack { Spacer(); Button("取消") { task.cancel(); step = .how }.keyboardShortcut(.cancelAction) }

        case .verify(let account, let fetch):
            if account.madeBy == .form {
                check(true, "已为该账号保存配置")
            } else {
                check(true, "已检测到登录信息")
                check(true, "已登录：\(account.accountEmail ?? account.displayName)")
            }
            switch fetch {
            case .running:
                HStack(spacing: 8) { ProgressView().controlSize(.small); Text("正在获取用量…") }
            case .passed:
                check(true, "已成功获取用量")
            case .failed(let reason):
                check(false, reason)
            }
            HStack {
                if case .failed = fetch {
                    Button("移除") { provider.accounts.remove(account); dismiss() }
                    Spacer()
                    Button("重试") { verify(account) }
                    // Only a login ClaudeBar knows the owner of may stay unchecked.
                    if account.madeBy != .form {
                        Button("仍然添加") { name = account.accountEmail ?? ""; step = .name(account) }
                    }
                } else {
                    Spacer()
                    Button("下一步") { name = account.accountEmail ?? ""; step = .name(account) }
                        .keyboardShortcut(.defaultAction)
                        .disabled({ if case .running = fetch { return true }; return false }())
                }
            }

        case .name(let account):
            Text("备注名称（可选）").font(.callout).foregroundStyle(theme.textSecondary)
            TextField(account.accountEmail ?? "名称", text: $name).textFieldStyle(.roundedBorder)
            HStack {
                Spacer()
                Button("完成") {
                    provider.accounts.rename(account, to: name == account.accountEmail ? "" : name)
                    dismiss()
                }
                .keyboardShortcut(.defaultAction)
            }

        case .failed(let message):
            check(false, message)
            HStack {
                Spacer()
                Button("取消") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("重试") { step = .how }.keyboardShortcut(.defaultAction)
            }
        }
    }

    private func check(_ passed: Bool, _ line: String) -> some View {
        Label {
            Text(line).foregroundStyle(theme.textPrimary).fixedSize(horizontal: false, vertical: true)
        } icon: {
            Image(systemName: passed ? "checkmark.circle.fill" : "xmark.circle.fill")
                .foregroundStyle(passed ? theme.statusHealthy : theme.statusCritical)
        }
    }

    private func start(_ way: AddAccountWay) {
        switch way {
        case .signIn:
            let task = Task { @MainActor in
                do {
                    let account = try await provider.accounts.signIn()
                    added(account)
                } catch is CancellationError {
                    step = .how
                } catch {
                    if !Task.isCancelled { step = .failed(error.localizedDescription) }
                }
            }
            step = .signingIn(task)
        case .folder:
            chooseFolder()
        case .form:
            step = .form
        }
    }

    private func addFromForm() {
        do {
            added(try provider.accounts.add(filling: entered))
        } catch {
            step = .failed(error.localizedDescription)
        }
    }

    private func chooseFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.showsHiddenFiles = true
        panel.prompt = "选择目录"
        panel.message = "请选择此 \(provider.name) 账号所在的配置目录。"
        panel.begin { response in
            guard response == .OK, let url = panel.url else { return }
            do {
                added(try provider.accounts.add(signedInAt: url))
            } catch {
                step = .failed(error.localizedDescription)
            }
        }
    }

    private func added(_ account: Account) {
        verify(account)
    }

    private func verify(_ account: Account) {
        step = .verify(account, fetch: .running)
        Task { @MainActor in
            do {
                try await provider.refresh(account)
                step = .verify(account, fetch: .passed)
            } catch {
                step = .verify(account, fetch: .failed(error.localizedDescription))
            }
        }
    }
}
