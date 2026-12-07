import SwiftUI
import DataSources
import Providers
import Monitoring
import Leaderboard

// The devices' surfaces (design §2a, slice 15), drawn from
// design-concept/leaderboard/devices.html. The rules are the membership's:
// these only show what it answers and tell it what the person chose.

/// A day as the Devices list writes it: "Oct 10".
private func deviceDay(_ date: Date) -> String {
    date.formatted(.dateTime.month(.abbreviated).day())
}

/// A `yyyy-MM-dd` day, as `DailyTokens.day` writes it, back to a date in this Mac's calendar.
private func deviceDay(fromDay day: String) -> Date? {
    let parts = day.split(separator: "-").compactMap { Int($0) }
    guard parts.count == 3 else { return nil }
    return Calendar.current.date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2]))
}

/// A failure in the person's words: the domain's own text.
@MainActor
func leaderboardMessage(_ error: any Error) -> String {
    (error as? LeaderboardError)?.errorDescription ?? error.localizedDescription
}

// MARK: - Settings → Leaderboard → Devices

/// *DEVICES* — each Mac or PC of the member, as `/me` last listed them: in
/// use oldest first, then removed ones. *Remove…* offers what the membership
/// offers for that device; a removed one offers *Delete its days…*. In this
/// Mac's own first week it sees only itself, and says when the week ends.
struct LeaderboardDevicesCard: View {
    let leaderboard: AppLeaderboard

    @Environment(\.appTheme) private var theme
    @State private var removing: Device?
    @State private var deletingDaysOf: Device?
    @State private var isAdding = false
    @State private var message: (text: String, isError: Bool)?
    @State private var isWorking = false

    private var membership: LeaderboardMembership { leaderboard.membership }
    private var me: Device? { membership.thisDevice }
    private var myFirstWeekEnds: Date? { me.flatMap { membership.firstWeekEnds(for: $0) } }

    /// In use oldest first, then removed ones, most recently removed first.
    private var listed: [Device] {
        let inUse = membership.devices.filter { !$0.isRemoved }.sorted { $0.addedAt < $1.addedAt }
        let removed = membership.devices.filter(\.isRemoved).sorted { ($0.removedAt ?? .distantPast) > ($1.removedAt ?? .distantPast) }
        return inUse + removed
    }

    var body: some View {
        SettingsCard {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 3) {
                    Text("设备列表")
                        .font(theme.font(size: 13, weight: .semibold))
                        .foregroundStyle(theme.textPrimary)
                    Text("在 \(membership.username?.description ?? "当前会员") 下的每台 Mac 或 PC 都使用独立密钥签名，最多同时启用 5 台。")
                        .font(theme.font(size: 11, weight: .medium))
                        .foregroundStyle(theme.textTertiary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 12)
                if myFirstWeekEnds == nil {
                    SettingsActionButton(title: "添加设备", iconName: "plus", style: .secondary) {
                        isAdding.toggle()
                        message = nil
                    }
                    .disabled(isWorking)
                }
            }
            .padding(.bottom, 12)

            if listed.isEmpty {
                Text("正在读取设备列表…")
                    .font(theme.font(size: 11))
                    .foregroundStyle(theme.textTertiary)
            }
            ForEach(Array(listed.enumerated()), id: \.element.publicKey) { index, device in
                if index > 0 { SettingsRowDivider() }
                row(device)
            }
            if let ends = myFirstWeekEnds {
                Text("这台 Mac 的首周保护期将于 \(deviceDay(ends)) 结束。在此之前只能查看本机，不能添加/移除设备、改名或退出。")
                    .font(theme.font(size: 11))
                    .foregroundStyle(theme.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 10)
            }
            if isAdding {
                SettingsRowDivider()
                LeaderboardAddDeviceView(membership: membership) { added in
                    isAdding = false
                    message = ("已添加 \(added.label)。新设备需等待一周后才能添加或移除其他设备。", false)
                }
            }
            if let message {
                Text(message.text)
                    .font(theme.font(size: 11, weight: .semibold))
                    .foregroundStyle(message.isError ? theme.statusCritical : theme.statusHealthy)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 10)
            }
        }
        .task { _ = try? await membership.summary(period: .sevenDays) }
        .confirmationDialog(removing.map(removeTitle) ?? "", isPresented: Binding(get: { removing != nil }, set: { if !$0 { removing = nil } }),
                            presenting: removing) { device in
            ForEach(membership.removals(of: device), id: \.self) { removal in
                Button(removalTitle(removal, of: device), role: .destructive) { remove(device, removal) }
            }
        } message: { device in
            Text(removeMessage(device))
        }
        .confirmationDialog(deletingDaysOf.map { "删除 \($0.label) 的上传记录？" } ?? "",
                            isPresented: Binding(get: { deletingDaysOf != nil }, set: { if !$0 { deletingDaysOf = nil } }),
                            presenting: deletingDaysOf) { device in
            Button("删除记录", role: .destructive) {
                run("已删除 \(device.label) 的记录。") { try await membership.deleteDays(of: device) }
            }
        } message: { _ in
            Text("该设备上传的所有天数都会从榜单删除。适用于重装或复制导致重复统计的情况。")
        }
    }

    private func row(_ device: Device) -> some View {
        let isMe = device.publicKey == me?.publicKey
        let firstWeek = membership.firstWeekEnds(for: device)
        return HStack(spacing: 10) {
            Image(systemName: "laptopcomputer")
                .font(.system(size: 14, weight: .medium))
                .foregroundStyle(device.isRemoved ? theme.textTertiary : theme.textPrimary)
                .frame(width: 26)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(device.label.value)
                        .font(theme.font(size: 13, weight: .semibold))
                        .foregroundStyle(device.isRemoved ? theme.textTertiary : theme.textPrimary)
                    if isMe { chip("本机", fill: theme.accentPrimary, text: theme.textOnStatus) }
                    if firstWeek != nil, !isMe { chip("首周", fill: theme.statusWarning.opacity(0.25), text: theme.textPrimary) }
                    if device.isRemoved { chip("已移除", fill: theme.glassBackground, text: theme.textTertiary) }
                }
                Text(detail(device, firstWeek: firstWeek, isMe: isMe))
                    .font(theme.font(size: 11, weight: .medium))
                    .foregroundStyle(theme.textTertiary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 12)
            if device.isRemoved {
                SettingsActionButton(title: "删除记录…", iconName: "trash", style: .secondary) { deletingDaysOf = device }
                    .disabled(isWorking || myFirstWeekEnds != nil)
            } else if !membership.removals(of: device).isEmpty, myFirstWeekEnds == nil || isMe {
                SettingsActionButton(title: "移除…", iconName: "minus.circle", style: .secondary) { removing = device }
                    .disabled(isWorking)
            }
        }
        .accessibilityElement(children: .contain)
    }

    private func chip(_ text: String, fill: Color, text color: Color) -> some View {
        Text(text)
            .font(theme.font(size: 8, weight: .heavy))
            .tracking(0.6)
            .foregroundStyle(color)
            .padding(.horizontal, 6).padding(.vertical, 2)
            .background(Capsule().fill(fill))
    }

    private func detail(_ device: Device, firstWeek: Date?, isMe: Bool) -> String {
        if let removedAt = device.removedAt {
            let by = device.removedBy.map { "（操作设备：\($0.label)）" } ?? ""
            return "已于 \(deviceDay(removedAt)) 移除\(by) · 历史记录仍保留"
        }
        let added = "添加于 \(deviceDay(device.addedAt))"
        guard let firstWeek, !isMe else { return added }
        return "\(added) · \(deviceDay(firstWeek)) 起可管理设备"
    }

    private func removeTitle(_ device: Device) -> String {
        device.publicKey == me?.publicKey ? "从 \(membership.username?.description ?? "当前会员") 移除这台 Mac？" : "移除 \(device.label)？"
    }

    private func removeMessage(_ device: Device) -> String {
        if device.publicKey == me?.publicKey {
            return "本机密钥将立即失效并退出该会员，已上传的数据会保留，其他设备不受影响。"
        }
        if membership.removals(of: device).contains(.deletingItsDays) {
            return "其密钥会立即失效。该设备于 \(device.addedAt.formatted(.relative(presentation: .named))) 添加：若非本人设备，建议一并删除其上传记录。"
        }
        return "其密钥会立即失效，已上传天数仍会保留统计；后续也可随时删除。"
    }

    private func removalTitle(_ removal: Removal, of device: Device) -> String {
        switch removal {
        case .keepingItsDays: device.publicKey == me?.publicKey ? "移除本机" : "仅移除设备"
        case .deletingItsDays: "移除并删除上传记录"
        }
    }

    private func remove(_ device: Device, _ removal: Removal) {
        let done = device.publicKey == me?.publicKey
            ? "已移除本机，历史记录仍保留在会员名下。"
            : removal == .deletingItsDays ? "已移除 \(device.label) 并删除其上传记录。" : "已移除 \(device.label)。"
        run(done) { try await membership.remove(device, removal) }
    }

    private func run(_ done: String, _ work: @escaping @MainActor () async throws -> Void) {
        isWorking = true
        Task { @MainActor in
            defer { isWorking = false }
            do {
                try await work()
                message = (done, false)
            } catch {
                message = (leaderboardMessage(error), true)
            }
        }
    }
}

// MARK: - Settings → Add a device

/// *Add a device*, on a Mac the member has: type the code the new Mac shows,
/// see what approving it would add, then **Approve**. Never approved blind.
struct LeaderboardAddDeviceView: View {
    let membership: LeaderboardMembership
    let onAdded: (Device) -> Void

    @Environment(\.appTheme) private var theme
    @State private var typed = ""
    @State private var pending: (code: DeviceCode, device: PendingDevice)?
    @State private var error: String?
    @State private var isWorking = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("添加设备")
                .font(theme.font(size: 13, weight: .semibold))
                .foregroundStyle(theme.textPrimary)
            if let pending {
                Text("确认添加「\(pending.device.label)」？")
                    .font(theme.font(size: 12, weight: .bold))
                    .foregroundStyle(theme.textPrimary)
                Text("于 \(pending.device.requestedAt.formatted(.relative(presentation: .named))) 使用绑定码 \(pending.code.description) 发起请求。")
                    .font(theme.font(size: 11))
                    .foregroundStyle(theme.textSecondary)
                Text("仅批准你本人 Mac 上显示的绑定码；他人提供的绑定码会以你的名义上传记录。")
                    .font(theme.font(size: 11, weight: .semibold))
                    .foregroundStyle(theme.statusWarning)
                    .fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 8) {
                    SettingsActionButton(title: "取消", iconName: "xmark", style: .secondary) { self.pending = nil; error = nil }
                    SettingsActionButton(title: "批准", iconName: "checkmark", style: .prominent, isBusy: isWorking) {
                        approve(pending.code)
                    }
                    .disabled(isWorking)
                }
            } else {
                Text("在新 Mac 上打开「排行榜」标签页并点击「已是成员？添加这台 Mac」，然后输入显示的绑定码。")
                    .font(theme.font(size: 11))
                    .foregroundStyle(theme.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 8) {
                    SettingsTextField(placeholder: "WDJB-MJHT", text: $typed)
                        .frame(width: 140)
                        .accessibilityLabel("新 Mac 上显示的绑定码")
                    SettingsActionButton(title: "查询", iconName: "magnifyingglass", style: .prominent, isBusy: isWorking) {
                        lookUp()
                    }
                    .disabled(DeviceCode(typed) == nil || isWorking)
                }
            }
            if let error {
                Text(error)
                    .font(theme.font(size: 11, weight: .semibold))
                    .foregroundStyle(theme.statusCritical)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func lookUp() {
        guard let code = DeviceCode(typed) else { return }
        work {
            pending = (code, try await membership.pendingDevice(code: code))
        }
    }

    private func approve(_ code: DeviceCode) {
        work {
            try await membership.approve(code: code)
            let added = membership.devices.last { $0.label == pending?.device.label } ?? membership.devices.last
            pending = nil
            typed = ""
            if let added { onAdded(added) }
        }
    }

    private func work(_ body: @escaping @MainActor () async throws -> Void) {
        isWorking = true
        error = nil
        Task { @MainActor in
            defer { isWorking = false }
            do { try await body() } catch { self.error = leaderboardMessage(error) }
        }
    }
}

// MARK: - A key copied from another Mac

/// *THIS MAC HAS A COPY OF A KEY* — at the top of the tab and of Settings
/// while the key's machine hash isn't this Mac's. Nothing uploads until it is
/// answered; the card says plainly what keeping the key means.
struct LeaderboardCopiedKeyView: View {
    let leaderboard: AppLeaderboard

    @Environment(\.appTheme) private var theme

    private var membership: LeaderboardMembership { leaderboard.membership }
    /// The Mac the key came from, as the member's devices name it.
    private var otherMac: String { membership.thisDevice?.label.value ?? "另一台 Mac" }
    private var member: String { membership.username?.description ?? "你的会员账号" }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let code = membership.ownDeviceRequest?.code, leaderboard.isBecomingOwnDevice {
                firstWeek(code)
            } else {
                question
            }
            if let failure = leaderboard.copyFailure {
                Text(failure.errorDescription ?? "")
                    .font(theme.font(size: 11, weight: .semibold))
                    .foregroundStyle(theme.statusCritical)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var question: some View {
        VStack(alignment: .leading, spacing: 10) {
            label("检测到重复密钥")
            Text("这台 Mac 持有与 \(otherMac) 相同的排行榜密钥")
                .font(theme.font(size: 14, weight: .bold))
                .foregroundStyle(theme.textPrimary)
                .fixedSize(horizontal: false, vertical: true)
            Text("迁移助理或恢复备份可能将密钥带到本机。两台 Mac 共用密钥会互相覆盖上传数据，在确认前本机已暂停上传。")
                .font(theme.font(size: 11))
                .foregroundStyle(theme.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
            choice(title: "两台 Mac 都继续使用",
                   text: "为本机生成独立密钥并加入 \(member) 的设备列表，从 \(otherMac) 的进度继续上传；一周后可管理其他设备。",
                   button: "将本机设为独立设备", prominent: true) { leaderboard.becomeOwnDevice() }
            choice(title: "原 Mac 已不再使用（或本机为维修后的原机）",
                   text: "本机继续沿用当前密钥并顶替 \(otherMac)。如果原机仍在使用，两台设备会互相覆盖天数。",
                   button: "在本机保留此密钥", prominent: false) { leaderboard.keepKeyHere() }
        }
    }

    private func firstWeek(_ code: DeviceCode) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            label("将本机设为独立设备")
            Text("请使用你的另一台设备批准本机")
                .font(theme.font(size: 14, weight: .bold))
                .foregroundStyle(theme.textPrimary)
            Text("\(otherMac) 加入不足一周，暂无审批权限。请在 \(member) 名下的另一台设备中进入：设置 → 排行榜 → 设备列表 → 添加设备。")
                .font(theme.font(size: 11))
                .foregroundStyle(theme.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
            LeaderboardCodeView(code: code)
            waiting
            Button { leaderboard.keepKeyHere() } label: {
                Text("改为直接在本机保留密钥")
                    .font(theme.font(size: 12, weight: .bold))
                    .foregroundStyle(theme.textPrimary)
                    .frame(maxWidth: .infinity, minHeight: 30)
                    .background(Capsule().fill(theme.glassBackground))
                    .overlay(Capsule().stroke(theme.glassBorder, lineWidth: theme.cardBorderWidth))
            }
            .buttonStyle(.plain)
        }
    }

    private var waiting: some View {
        HStack(spacing: 8) {
            ProgressView().scaleEffect(0.55).frame(width: 14, height: 14)
            Text("等待批准 · 绑定码 10 分钟内有效")
                .font(theme.font(size: 11, weight: .medium))
                .foregroundStyle(theme.textSecondary)
        }
    }

    private func label(_ text: String) -> some View {
        Text(text)
            .font(theme.font(size: 10, weight: .bold))
            .tracking(1)
            .foregroundStyle(theme.textSecondary)
    }

    private func choice(title: String, text: String, button: String, prominent: Bool, action: @escaping () -> Void) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title)
                .font(theme.font(size: 12, weight: .bold))
                .foregroundStyle(theme.textPrimary)
            Text(text)
                .font(theme.font(size: 11))
                .foregroundStyle(theme.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
            Button(action: action) {
                HStack(spacing: 6) {
                    if prominent, leaderboard.isBecomingOwnDevice {
                        ProgressView().scaleEffect(0.5).frame(width: 12, height: 12)
                    }
                    Text(button)
                }
                .font(theme.font(size: 11, weight: .bold))
                .foregroundStyle(prominent ? theme.textOnStatus : theme.textPrimary)
                .padding(.horizontal, 12).padding(.vertical, 6)
                .background(Capsule().fill(prominent ? AnyShapeStyle(theme.accentGradient) : AnyShapeStyle(theme.glassBackground)))
                .overlay(Capsule().stroke(prominent ? Color.clear : theme.glassBorder, lineWidth: theme.cardBorderWidth))
            }
            .buttonStyle(.plain)
            .disabled(leaderboard.isBecomingOwnDevice)
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 12).fill(prominent ? theme.accentPrimary.opacity(0.12) : theme.glassBackground))
        .overlay(RoundedRectangle(cornerRadius: 12).stroke(theme.glassBorder, lineWidth: theme.cardBorderWidth))
    }
}

/// A device's code as a new Mac shows it: `WDJB-MJHT`, large, to read off
/// the screen and type on another Mac.
struct LeaderboardCodeView: View {
    let code: DeviceCode

    @Environment(\.appTheme) private var theme

    var body: some View {
        Text(code.description)
            .font(.system(size: 24, weight: .bold, design: .monospaced))
            .tracking(3)
            .foregroundStyle(theme.textPrimary)
            .textSelection(.enabled)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 10)
            .background(
                RoundedRectangle(cornerRadius: 12)
                    .strokeBorder(theme.glassBorder, style: StrokeStyle(lineWidth: max(1.5, theme.cardBorderWidth), dash: [6, 4]))
            )
            .accessibilityLabel("Code \(code.value.map(String.init).joined(separator: " "))")
    }
}

// MARK: - Popover: a device was added

/// *NEW DEVICE* — a device added since this one last looked, once each, with
/// *Remove…* beside it: the same choice as Settings.
struct LeaderboardDeviceAddedCard: View {
    let leaderboard: AppLeaderboard
    let device: Device

    @Environment(\.appTheme) private var theme
    @State private var confirming = false
    @State private var error: String?

    private var membership: LeaderboardMembership { leaderboard.membership }

    var body: some View {
        LeaderboardCard {
            HStack(alignment: .top) {
                Text("新设备")
                    .font(theme.font(size: 9, weight: .heavy))
                    .foregroundStyle(theme.textOnStatus)
                    .padding(.horizontal, 6).padding(.vertical, 2)
                    .background(Capsule().fill(theme.accentPrimary))
                Spacer(minLength: 0)
                Button { membership.markShown(device) } label: {
                    Image(systemName: "xmark").font(.system(size: 10, weight: .bold)).foregroundStyle(theme.textTertiary)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("关闭")
            }
            Text("\(device.label) 已添加到 \(membership.username?.description ?? "你的会员账号")")
                .font(theme.font(size: 13, weight: .bold))
                .foregroundStyle(theme.textPrimary)
                .fixedSize(horizontal: false, vertical: true)
            Text("\(deviceDay(device.addedAt))。若非本人设备请立即移除，其密钥将马上失效。")
                .font(theme.font(size: 11))
                .foregroundStyle(theme.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 8) {
                pill("移除…") { confirming = true }
                pill("是我本人的") { membership.markShown(device) }
            }
            if let error {
                Text(error)
                    .font(theme.font(size: 11, weight: .semibold))
                    .foregroundStyle(theme.statusCritical)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .confirmationDialog("移除 \(device.label)？", isPresented: $confirming) {
            ForEach(membership.removals(of: device), id: \.self) { removal in
                Button(removal == .deletingItsDays ? "移除并删除上传记录" : "移除", role: .destructive) {
                    Task { @MainActor in
                        do {
                            try await membership.remove(device, removal)
                            membership.markShown(device)
                        } catch {
                            self.error = leaderboardMessage(error)
                        }
                    }
                }
            }
        } message: {
            Text(membership.removals(of: device).contains(.deletingItsDays)
                 ? "其密钥会立即失效；若非本人设备，建议一并删除它上传的天数。"
                 : "其密钥会立即失效，已上传天数仍会保留。")
        }
    }

    private func pill(_ title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(theme.font(size: 11, weight: .bold))
                .foregroundStyle(theme.textPrimary)
                .padding(.horizontal, 10).padding(.vertical, 4)
                .background(Capsule().fill(theme.glassBackground))
                .overlay(Capsule().stroke(theme.glassBorder, lineWidth: max(1, theme.cardBorderWidth * 0.6)))
        }
        .buttonStyle(.plain)
    }
}

// MARK: - Popover: add this Mac to a member

/// *ADD THIS MAC* — the new Mac's side: its code and the wait, then the
/// member it was approved for and "Is that you?", or the code expired.
/// Nothing is kept or uploaded until the person agrees.
struct LeaderboardAddThisMacView: View {
    let leaderboard: AppLeaderboard
    let monitor: QuotaMonitor

    @Environment(\.appTheme) private var theme
    @State private var sharing: Set<String> = []
    @State private var error: String?
    @State private var isWorking = false

    private var membership: LeaderboardMembership { leaderboard.membership }
    private var shareable: [String] { membership.shareableProviders.sorted() }

    var body: some View {
        LeaderboardCard {
            Text("添加这台 MAC")
                .font(theme.font(size: 10, weight: .bold))
                .tracking(1)
                .foregroundStyle(theme.textSecondary)
            if leaderboard.requestFailure == .codeExpired || leaderboard.request?.stage == .expired {
                expired
            } else if let failure = leaderboard.requestFailure, leaderboard.request == nil {
                failed(failure)
            } else if let request = leaderboard.request, case .approved(let member) = request.stage {
                approved(member)
            } else if let request = leaderboard.request {
                waiting(request)
            } else {
                ProgressView().frame(maxWidth: .infinity)
            }
            if let error {
                Text(error)
                    .font(theme.font(size: 11, weight: .semibold))
                    .foregroundStyle(theme.statusCritical)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .onAppear { if sharing.isEmpty { sharing = Set(shareable) } }
    }

    private func waiting(_ request: DeviceRequest) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("请在已加入排行榜的 Mac 上输入此绑定码")
                .font(theme.font(size: 14, weight: .bold))
                .foregroundStyle(theme.textPrimary)
                .fixedSize(horizontal: false, vertical: true)
            LeaderboardCodeView(code: request.code)
            Text("路径：设置 → 排行榜 → 设备列表 → 添加设备。本机名称为 \(membership.suggestedLabel)。")
                .font(theme.font(size: 11))
                .foregroundStyle(theme.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 8) {
                ProgressView().scaleEffect(0.55).frame(width: 14, height: 14)
                Text("等待批准 · 绑定码 10 分钟内有效")
                    .font(theme.font(size: 11, weight: .medium))
                    .foregroundStyle(theme.textSecondary)
            }
            wideButton("取消", prominent: false) { leaderboard.cancelRequest() }
        }
    }

    private func approved(_ member: Username) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("已获准加入 \(member.description)")
                .font(theme.font(size: 14, weight: .bold))
                .foregroundStyle(theme.textPrimary)
            Text("确认是你本人操作吗？在你确认前不会保存或上传任何数据。")
                .font(theme.font(size: 11))
                .foregroundStyle(theme.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
            Text("分享以下服务商的 TOKEN 用量")
                .font(theme.font(size: 10, weight: .bold))
                .tracking(1)
                .foregroundStyle(theme.textSecondary)
            if shareable.isEmpty {
                Text("这台 Mac 上尚无保留 Token 日志的服务商（支持 Claude、Codex、Mistral、Oh My Pi 和 OpenCode）。")
                    .font(theme.font(size: 11))
                    .foregroundStyle(theme.textTertiary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(shareable, id: \.self) { id in
                        ProviderPill(providerId: id, providerName: leaderboardProviderName(id, in: monitor),
                                     isSelected: sharing.contains(id), hasData: true) {
                            if sharing.contains(id) { sharing.remove(id) } else { sharing.insert(id) }
                        }
                        .accessibilityAddTraits(sharing.contains(id) ? .isSelected : [])
                    }
                }
                .padding(4)
            }
            wideButton(sharing.isEmpty ? "请至少选择一个服务商" : "以 \(member.description) 身份加入", prominent: true) {
                do {
                    try leaderboard.joinThroughRequest(sharing: sharing)
                } catch {
                    self.error = leaderboardMessage(error)
                }
            }
            .disabled(sharing.isEmpty || isWorking)
            .opacity(sharing.isEmpty ? 0.5 : 1)
            textButton("不是我 · 移除这台 Mac") {
                isWorking = true
                Task { @MainActor in
                    defer { isWorking = false }
                    do { try await leaderboard.declineRequest() } catch { self.error = leaderboardMessage(error) }
                }
            }
        }
    }

    private var expired: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("绑定码在获批前已过期。")
                .font(theme.font(size: 12, weight: .semibold))
                .foregroundStyle(theme.statusCritical)
            wideButton("重新获取绑定码", prominent: true) { Task { await leaderboard.requestToJoin() } }
            textButton("返回") { leaderboard.cancelRequest() }
        }
    }

    private func failed(_ failure: LeaderboardError) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(failure.errorDescription ?? "")
                .font(theme.font(size: 12, weight: .semibold))
                .foregroundStyle(theme.statusCritical)
                .fixedSize(horizontal: false, vertical: true)
            wideButton("重试", prominent: true) { Task { await leaderboard.requestToJoin() } }
            textButton("返回") { leaderboard.cancelRequest() }
        }
    }

    private func wideButton(_ title: String, prominent: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(theme.font(size: 13, weight: .bold))
                .foregroundStyle(prominent ? theme.textOnStatus : theme.textPrimary)
                .frame(maxWidth: .infinity, minHeight: 32)
                .background(RoundedRectangle(cornerRadius: theme.pillCornerRadius)
                    .fill(prominent ? AnyShapeStyle(theme.accentGradient) : AnyShapeStyle(theme.glassBackground)))
                .overlay(RoundedRectangle(cornerRadius: theme.pillCornerRadius)
                    .stroke(prominent ? Color.clear : theme.glassBorder, lineWidth: theme.cardBorderWidth))
        }
        .buttonStyle(.plain)
    }

    private func textButton(_ title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(theme.font(size: 11, weight: .semibold))
                .underline()
                .foregroundStyle(theme.textSecondary)
                .padding(.vertical, 2)
        }
        .buttonStyle(.plain)
        .frame(maxWidth: .infinity)
    }
}

// MARK: - Popover footer lines

/// The footer's warning about refused days, or `nil`: the earliest one, in
/// words, and how many more. Each is sent again with every upload for 30 days.
@MainActor
func leaderboardRefusedLine(_ refused: [RefusedDay], monitor: QuotaMonitor) -> String? {
    guard let first = refused.min(by: { $0.day < $1.day }) else { return nil }
    let more = refused.count > 1 ? "（另有 \(refused.count - 1) 天）" : ""
    let day = deviceDay(fromDay: first.day).map { deviceDay($0) } ?? first.day
    return "\(leaderboardProviderName(first.provider, in: monitor)) 在 \(day) 未被计入\(more)：\(first.why)。每小时将重试 30 天。"
}
