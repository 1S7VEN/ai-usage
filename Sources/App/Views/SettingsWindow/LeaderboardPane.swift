import AppKit
import SwiftUI
import UniformTypeIdentifiers
import DataSources
import Providers
import Monitoring
import Leaderboard

/// *SETTINGS → LEADERBOARD*: your name, whether you're shown, what you share,
/// your own data, and leaving. Joining is here or in the popover's tab.
struct LeaderboardPane: View {
    let leaderboard: AppLeaderboard
    let monitor: QuotaMonitor

    @Environment(\.appTheme) private var theme
    @State private var newName = ""
    @State private var message: String?
    @State private var confirmLeave = false
    @State private var isWorking = false
    /// The country the server keeps for the globe, read from your own data.
    @State private var storedCountry: String?
    @State private var linkPlatform: ProfileLink.Platform?
    @State private var linkHandle = ""

    private var membership: LeaderboardMembership { leaderboard.membership }

    var body: some View {
        SettingsPane(
            title: "排行榜",
            subtitle: "分享自选服务商的每日 Token 总量并查看排名。只有 Token 数量会离开本机，且由永不外传的密钥签名。"
        ) {
            onCard
            // Off: only the switch, until it's turned back on.
            if membership.isOn, membership.isJoined {
                if membership.holdsCopiedKey {
                    SettingsCard { LeaderboardCopiedKeyView(leaderboard: leaderboard) }
                }
                if let answered = leaderboard.copyAnswered {
                    Text(answered)
                        .font(theme.font(size: 11, weight: .semibold))
                        .foregroundStyle(theme.statusHealthy)
                        .fixedSize(horizontal: false, vertical: true)
                }
                accountCard
                LeaderboardDevicesCard(leaderboard: leaderboard)
                profileLinkCard
                sharingCard
                dataCard
            } else if membership.isOn {
                // Joinable here too: Overview mode hides the popover's tabs.
                LeaderboardJoinView(leaderboard: leaderboard, monitor: monitor)
                    .frame(maxWidth: 520, alignment: .leading)
            }
            if let message {
                Text(message)
                    .font(theme.font(size: 11, weight: .semibold))
                    .foregroundStyle(theme.textSecondary)
            }
        }
    }

    /// *LEADERBOARD IN CLAUDEBAR* — on or off, joined or not. Off is a
    /// pause: no tab, no uploads, the membership kept.
    private var onCard: some View {
        SettingsCard {
            SettingsRow(title: "在 AI用量 中启用排行榜", subtitle: onSubtitle) {
                SettingsSwitch(isOn: Binding(
                    get: { membership.isOn },
                    set: { on in on ? leaderboard.turnOn() : leaderboard.turnOff(noting: false) }
                ))
            }
        }
    }

    private var onSubtitle: String {
        switch (membership.isOn, membership.isJoined) {
        case (true, true): "显示排行榜标签页，并每小时自动上传你的每日用量汇总。"
        case (true, false): "在弹窗菜单中显示排行榜标签页，你可在其中加入排行。"
        case (false, true): "已暂停。不会上传任何数据；你的用户名和已上传天数仍会保留，网页榜单上保留最近一次汇总。重新开启即可补传；若要从榜单彻底移除，请先开启后再「退出」。"
        case (false, false): "已关闭。菜单中不显示排行榜标签页，开启后即可加入。"
        }
    }

    private var accountCard: some View {
        SettingsCard {
            SettingsRow(title: "用户名", subtitle: membership.username?.description) {
                HStack(spacing: 6) {
                    SettingsTextField(placeholder: "新用户名", text: $newName)
                        .frame(width: 140)
                    SettingsActionButton(title: "改名", iconName: "pencil", style: .secondary) {
                        run { try await membership.rename(to: Username(newName)!); newName = "" }
                    }
                    .disabled(Username(newName) == nil || isWorking)
                }
            }
            SettingsRowDivider()
            SettingsRow(title: "在网页榜单上公开显示",
                        subtitle: "关闭后仅在你自己的 AI用量 客户端内参与排行展示。") {
                SettingsSwitch(isOn: Binding(
                    get: { membership.isVisible },
                    set: { visible in run { try await membership.setVisible(visible) } }
                ))
            }
            SettingsRowDivider()
            SettingsRow(title: "在地球仪上显示所在国家/地区", subtitle: globeSubtitle) {
                SettingsSwitch(isOn: Binding(
                    get: { membership.sharesCountry },
                    set: { shares in run { try await membership.setSharesCountry(shares) } }
                ))
            }
            .task(id: membership.sharesCountry) {
                storedCountry = membership.sharesCountry
                    ? (try? await membership.summary(period: .sevenDays))?.country
                    : nil
            }
        }
    }

    /// Off: what turning it on keeps. On: what is kept now, and how to remove it.
    private var globeSubtitle: String {
        guard membership.sharesCountry else {
            return "根据请求来源识别所在国家或地区并展示在网页榜单地球仪上，绝不记录城市或 IP；同一国家至少有三位成员共享时才会统计显示。"
        }
        let kept = storedCountry.map { "当前地球仪显示为：\(leaderboardCountryLabel($0))。" }
            ?? "已开启，但当前网络未能识别所在国家/地区。可尝试切换网络后重新开关此选项。"
        return kept + " 关闭后将立即从地球仪中移除。"
    }

    /// *PROFILE LINK* — one handle on X, Instagram or GitHub, shown as an icon
    /// after your name on the board. Not verified; removable any time.
    private var profileLinkCard: some View {
        let typed = linkPlatform.flatMap { ProfileLink.typed(linkHandle, on: $0) }
        return SettingsCard {
            SettingsRow(title: "个人主页链接",
                        subtitle: membership.link.map { "在榜单用户名后显示：\($0.platform.prefix)\($0.handle)。该链接未经身份验证，可随时修改或移除。" }
                            ?? "添加能让榜上其他用户找到你的主页图标，显示在用户名后，未经验证，可随时移除。") {
                EmptyView()
            }
            ProfileLinkField(platform: $linkPlatform, handle: $linkHandle)
                .padding(.top, 8)
            HStack(spacing: 8) {
                SettingsActionButton(title: "保存链接", iconName: "link", style: .prominent) {
                    if let typed { run { try await membership.setLink(typed); message = "链接已保存。" } }
                }
                .disabled(typed == nil || typed == membership.link || isWorking)
                if membership.link != nil {
                    SettingsActionButton(title: "移除", iconName: "xmark", style: .secondary) {
                        run { try await membership.setLink(nil); linkHandle = ""; message = "链接已移除。" }
                    }
                    .disabled(isWorking)
                }
            }
            .padding(.top, 8)
        }
        .onAppear {
            linkPlatform = membership.link?.platform ?? .x
            linkHandle = membership.link?.handle ?? ""
        }
    }

    private var sharingCard: some View {
        SettingsCard {
            SettingsFieldLabel(text: "参与共享的服务商").padding(.bottom, 6)
            ForEach(Array(membership.shareableProviders.sorted().enumerated()), id: \.element) { index, id in
                if index > 0 { SettingsRowDivider() }
                SettingsRow(title: leaderboardProviderName(id, in: monitor), subtitle: "从本地日志汇总每日 Token 总量") {
                    SettingsSwitch(isOn: Binding(
                        get: { membership.sharing.contains(id) },
                        set: { on in
                            if on { try? membership.share(id) } else { membership.stopSharing(id) }
                            Task { await leaderboard.uploader.uploadNow() }
                        }
                    ))
                }
            }
            Text("关闭某服务商将停止后续数据上传；此前已上传的天数会保留，直到你退出排行榜为止。")
                .font(theme.font(size: 11))
                .foregroundStyle(theme.textTertiary)
                .padding(.top, 8)
        }
    }

    private var dataCard: some View {
        SettingsCard {
            SettingsRow(title: "导出我的数据", subtitle: "将服务器保存的关于你的全部记录导出为 JSON。") {
                SettingsActionButton(title: "导出…", iconName: "square.and.arrow.down", style: .secondary) {
                    run { try await export() }
                }
                .disabled(isWorking)
            }
            SettingsRowDivider()
            SettingsRow(title: "退出并删除我的数据",
                        subtitle: "从服务器删除你的用户名、全部设备及已上传天数，随后清除本机密钥。") {
                SettingsActionButton(title: "退出…", iconName: "rectangle.portrait.and.arrow.right", style: .destructive) {
                    confirmLeave = true
                }
                .disabled(isWorking)
            }
            .confirmationDialog("确定要退出排行榜吗？", isPresented: $confirmLeave) {
                Button("退出并删除我的数据", role: .destructive) {
                    run { try await membership.leave(); message = "你已退出排行榜，云端数据已删除。" }
                }
            } message: {
                Text("你的用户名、全部绑定设备及已上传的每日记录都将从服务器永久删除；其他设备会在下次同步时自动断开。此操作无法撤销。")
            }
        }
    }

    /// Saves what the server holds, `/me/export`, byte for byte as it came.
    private func export() async throws {
        let data = try await membership.export()
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.json]
        panel.nameFieldStringValue = "ai-usage-leaderboard-\(membership.username?.value ?? "me").json"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        try data.write(to: url)
        message = "已保存到 \(url.lastPathComponent)。"
    }

    private func run(_ work: @escaping @MainActor () async throws -> Void) {
        isWorking = true
        Task { @MainActor in
            defer { isWorking = false }
            do {
                try await work()
            } catch {
                message = (error as? LeaderboardError)?.errorDescription ?? error.localizedDescription
            }
        }
    }
}
