import SwiftUI
import AppKit
import DataSources
import Providers

/// Under a product's account chips: what `NewSessions.state(of:)` says —
/// the setup a choice waits for, the login worth moving to, or the login in
/// use as a menu to change it. It renders and tells; it decides nothing.
struct InUseStrip: View {
    let state: NewSessions.State
    @Environment(NewSessions.self) private var sessions
    @Environment(\.appTheme) private var theme
    private var settings: AppSettings { .shared }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            switch state {
            case .waitingForSetup:
                InUseSetupCard()
            case let .worthSwitching(from, to):
                suggestion(from: from, to: to)
            case let .using(login):
                line(login)
            }
            if let problem = sessions.problem {
                Text(problem)
                    .font(theme.font(size: 10, weight: .medium))
                    .foregroundStyle(theme.statusCritical)
            }
        }
    }

    /// "New terminal sessions use personal · Desktop & IDE keep their own login".
    private func line(_ login: Account) -> some View {
        (Text(Image(systemName: "terminal")) + Text(" 新终端会话将使用 ")
            + Text(settings.shown(login.displayName)).bold().foregroundColor(theme.textPrimary)
            + Text(" · 桌面端与 IDE 扩展保持各自登录"))
            .font(theme.font(size: 10, weight: .medium))
            .foregroundStyle(theme.textTertiary)
            .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func suggestion(from: Account, to: Account) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "terminal.fill").foregroundStyle(theme.statusWarning)
            Text("\(settings.shown(from.displayName)) 余量偏低 — \(settings.shown(to.displayName)) 还剩 \(to.percentLeft.map { "\(Int($0))%" } ?? "更多")")
                .font(theme.font(size: 11, weight: .medium))
                .foregroundStyle(theme.textPrimary)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 4)
            InUseButton(title: "使用 \(settings.shown(to.displayName))", prominent: true) { sessions.use(to) }
        }
        .padding(10)
        .background(RoundedRectangle(cornerRadius: 10).fill(theme.statusWarning.opacity(0.12)))
        .overlay(RoundedRectangle(cornerRadius: 10).stroke(theme.statusWarning.opacity(0.4), lineWidth: 1))
    }
}

/// The one-time setup: the lines ClaudeBar adds to the shell, shown before
/// they are written.
struct InUseSetupCard: View {
    @Environment(NewSessions.self) private var sessions
    @Environment(\.appTheme) private var theme

    var body: some View {
        @Bindable var sessions = sessions
        VStack(alignment: .leading, spacing: 8) {
            Text("允许 AI用量 切换终端默认账号？")
                .font(theme.font(size: 13, weight: .bold))
                .foregroundStyle(theme.textPrimary)
            Text("一次性配置：AI用量 会向你的 Shell 配置文件写入以下几行。之后每次运行 \(sessions.commands.formatted(.list(type: .or))) 时都会使用这里选定的账号，删除这些行即可关闭。")
                .font(theme.font(size: 11))
                .foregroundStyle(theme.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 4) {
                ForEach(LoginShell.allCases, id: \.self) { shell in
                    InUseButton(title: shell.rawValue, prominent: sessions.shell == shell) { sessions.shell = shell }
                }
            }
            ScrollView {
                Text(sessions.lines)
                    .font(.system(size: 9.5, design: .monospaced))
                    .foregroundStyle(theme.textPrimary)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(8)
            }
            .frame(maxHeight: 130)
            .background(RoundedRectangle(cornerRadius: 8).fill(theme.glassBackground))
            .overlay(RoundedRectangle(cornerRadius: 8).stroke(theme.glassBorder, lineWidth: theme.cardBorderWidth))
            HStack(spacing: 6) {
                InUseButton(title: "写入 \(sessions.file.abbreviatingHome)", prominent: true) { sessions.setUp() }
                InUseButton(title: "复制代码自行添加", prominent: false) {
                    let lines = sessions.setUpByHand()
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(lines, forType: .string)
                }
                Spacer(minLength: 0)
                InUseButton(title: "取消", prominent: false) { sessions.cancel() }
            }
            Text("已打开的终端在新建标签页后即可生效。")
                .font(theme.font(size: 10))
                .foregroundStyle(theme.textTertiary)
        }
        .padding(12)
        .surface(.card, in: RoundedRectangle(cornerRadius: 12))
    }
}

/// Settings → Accounts: which login new terminal sessions use, the shell
/// lines that make it work, and *Switch when low*.
struct InUseSettingsSection: View {
    let inUse: InUse
    @Environment(NewSessions.self) private var sessions
    @Environment(\.appTheme) private var theme
    @State private var settingUp = false
    private var settings: AppSettings { .shared }

    var body: some View {
        @Bindable var policy = inUse.switchWhenLow
        // The CLI's own variables, named as the shell lines name them.
        let variables = inUse.command.environment.keys.sorted().joined(separator: ", ")
        VStack(alignment: .leading, spacing: 10) {
            Divider()
            Text("新终端会话").font(.subheadline.bold()).foregroundStyle(theme.textPrimary)
            Text("上方标记「当前使用」的账号将作为终端中 `\(inUse.command.name)` 的默认启动账号。已运行的会话不受影响；桌面端和 IDE 扩展也保持各自登录。若终端环境已设置 \(variables)，则以环境变量为准。")
                .font(.caption).foregroundStyle(theme.textSecondary)

            if settingUp || sessions.isWaiting(for: inUse.login) {
                InUseSetupCard()
                    .onChange(of: sessions.isSetUp) { _, done in if done { settingUp = false } }
            } else {
                HStack(spacing: 6) {
                    Image(systemName: sessions.isSetUp ? "checkmark.circle.fill" : "exclamationmark.triangle")
                        .foregroundStyle(sessions.isSetUp ? theme.statusHealthy : theme.textTertiary)
                    Text(sessions.isSetUp ? "已在 \(sessions.file.abbreviatingHome) 完成配置" : "尚未配置 Shell")
                        .font(.caption).foregroundStyle(theme.textSecondary)
                    Spacer()
                    if sessions.isSetUp {
                        Button("移除") { sessions.turnOff() }.controlSize(.small)
                    } else {
                        Button("配置…") { settingUp = true }.controlSize(.small)
                    }
                }
            }

            HStack(alignment: .center, spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("低额度时自动切换").foregroundStyle(theme.textPrimary)
                    Text("当账号余量不足时，新会话自动切换到所选余量最充足的账号，并向你提示。")
                        .font(.caption).foregroundStyle(theme.textSecondary)
                }
                Spacer(minLength: 0)
                Toggle("低额度时自动切换", isOn: $policy.isOn)
                    .labelsHidden()
                    .toggleStyle(.switch)
            }

            if policy.isOn {
                HStack {
                    Text("当当前账号余量低于").font(.caption).foregroundStyle(theme.textSecondary)
                    Picker("", selection: $policy.below) {
                        ForEach([5, 10, 20, 30], id: \.self) { Text("\($0)%").tag($0) }
                    }
                    .labelsHidden()
                    .fixedSize()
                }
                ForEach(inUse.logins, id: \.id) { login in
                    Toggle(settings.shown(login.displayName), isOn: Binding(
                        get: { policy.mayPick(login) },
                        set: { policy.setMayPick($0, login) }
                    ))
                    .toggleStyle(.checkbox)
                    .font(.caption)
                }
            }
        }
    }
}

/// "IN USE" — on the chip and the Settings row of the login new sessions start with.
struct InUseBadge: View {
    /// The badge's gap to a chip's edge on every side; its corners are the
    /// chip's radius less that gap.
    static let inset: CGFloat = 4

    /// A chip's height: a provider pill's, drawn the same way.
    static func chipHeight(in theme: any AppThemeProvider) -> CGFloat { 25 }
    @Environment(\.appTheme) private var theme

    /// The gap from the chip's edge: the inset, from the inside of its outline,
    /// which is stroked across the edge — half of it falls inside.
    static func gap(in theme: any AppThemeProvider) -> CGFloat { (inset + theme.cardBorderWidth / 2).rounded() }

    var body: some View {
        Text("使用中")
            .font(theme.font(size: 8, weight: .heavy))
            .padding(.horizontal, 6)
            .frame(height: Self.chipHeight(in: theme) - 2 * Self.gap(in: theme))
            .foregroundStyle(theme.textPrimary)
            .background(RoundedRectangle(cornerRadius: max(theme.pillCornerRadius - Self.gap(in: theme), 2))
                .fill(theme.statusWarning.opacity(0.35)))
            .accessibilityLabel("当前用于新终端会话")
    }
}

/// A small capsule button in the theme's colours.
struct InUseButton: View {
    let title: String
    let prominent: Bool
    let action: () -> Void
    @Environment(\.appTheme) private var theme

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(theme.font(size: 10.5, weight: .bold))
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .foregroundStyle(prominent ? theme.textPrimary : theme.textSecondary)
                .background(Capsule().fill(prominent ? theme.accentPrimary.opacity(0.22) : theme.glassBackground))
                .overlay(Capsule().stroke(prominent ? theme.accentPrimary.opacity(0.6) : theme.glassBorder, lineWidth: 1))
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
    }
}

private extension URL {
    /// `~/.zshrc` rather than `/Users/you/.zshrc`.
    var abbreviatingHome: String {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        return path.hasPrefix(home) ? "~" + path.dropFirst(home.count) : path
    }
}
