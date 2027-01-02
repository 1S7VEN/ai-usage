import AppKit
import SwiftUI
import Quotas
import Providers

/// Renders all archived Antigravity accounts switched through VS Code,
/// showing last recorded remaining percentages, live reset countdowns, and inline nicknames.
struct AntigravityLedgerSectionView: View {
    var onRefreshAll: (() -> Void)? = nil
    var onRefreshSingle: ((String) -> Void)? = nil
    var onAddAccount: (() -> Void)? = nil
    var onCancelAddAccount: (() -> Void)? = nil

    @Environment(\.appTheme) private var theme
    @State private var settings = AppSettings.shared
    @State private var ledger = AntigravityAccountLedger.shared
    @State private var vault = AntigravityVaultService.shared
    @State private var lang = AppLanguage.shared
    @State private var selectedTerminalId: String = AntigravityCLILoginHelper.preferredTerminal?.id ?? "com.apple.Terminal"
    @State private var editingEmail: String?
    @State private var draftNickname = ""
    @State private var authCodeInput = ""
    @State private var copiedAuthURL = false
    @AppStorage("com.one7.ai-usage.antigravityLedgerFilter") private var filterRaw = AntigravityLedgerFilter.all.rawValue
    @AppStorage("com.one7.ai-usage.antigravityLedgerSort") private var sortRaw = AntigravityLedgerSort.weeklyFirst.rawValue

    private var selectedFilter: AntigravityLedgerFilter {
        AntigravityLedgerFilter(rawValue: filterRaw) ?? .all
    }

    private var selectedSort: AntigravityLedgerSort {
        AntigravityLedgerSort(rawValue: sortRaw) ?? .weeklyFirst
    }

    private static let palette: [Color] = [.purple, .orange, .teal, .pink, .blue, .green]

    var body: some View {
        TimelineView(.periodic(from: .now, by: 30)) { context in
            let now = context.date
            VStack(alignment: .leading, spacing: 6) {
                if vault.isAddingAccount {
                    addAccountInlineCard
                }
                if ledger.entries.count == 1, let only = ledger.entries.first {
                    singleEntryHint(only: only)
                } else if ledger.entries.count >= 2 {
                    multiEntrySection(now: now)
                }
                if let status = vault.statusMessage, !status.isEmpty {
                    Text(status)
                        .popoverFont(9, weight: .medium)
                        .foregroundStyle(theme.accentPrimary)
                        .padding(.horizontal, 6)
                }
            }
        }
        .onChange(of: vault.isAddingAccount) { _, active in
            if !active {
                authCodeInput = ""
            }
        }
        .task {
            await vault.syncVaultedFlags()
        }
    }

    private var addAccountInlineCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Image(systemName: "key.fill")
                    .popoverFont(10, weight: .semibold)
                    .foregroundStyle(theme.accentPrimary)
                Text(lang.t("添加 Antigravity 新账号（已隔离）", "Add Antigravity Account (Isolated)"))
                    .popoverFont(10, weight: .bold)
                    .foregroundStyle(theme.textPrimary)
                    .lineLimit(1)
                Spacer(minLength: 4)
                if vault.pendingAuthURL != nil {
                    Button(copiedAuthURL ? lang.t("已复制", "Copied") : lang.t("复制链接", "Copy Link")) {
                        if vault.copyPendingAuthURL() {
                            copiedAuthURL = true
                            Task { @MainActor in
                                try? await Task.sleep(for: .seconds(2))
                                copiedAuthURL = false
                            }
                        }
                    }
                    .popoverFont(9, weight: .semibold)
                    .foregroundStyle(copiedAuthURL ? theme.statusHealthy : theme.accentPrimary)
                    .buttonStyle(.plain)
                    .help("复制重定向前的原始授权链接，可粘贴到任意其他浏览器登录")
                    Button(lang.t("打开网页", "Open Browser")) {
                        vault.openPendingAuthURL()
                    }
                    .popoverFont(9, weight: .semibold)
                    .foregroundStyle(theme.accentPrimary)
                    .buttonStyle(.plain)
                }
                if vault.addAccountError != nil, let onAddAccount {
                    Button(lang.t("重试", "Retry")) {
                        authCodeInput = ""
                        onAddAccount()
                    }
                    .popoverFont(9, weight: .semibold)
                    .foregroundStyle(theme.statusWarning)
                    .buttonStyle(.plain)
                }
                Button(lang.t("取消", "Cancel")) {
                    copiedAuthURL = false
                    if let onCancelAddAccount {
                        onCancelAddAccount()
                    } else {
                        vault.cancelAddAccountFlow()
                    }
                }
                .popoverFont(9, weight: .semibold)
                .foregroundStyle(theme.textTertiary)
                .buttonStyle(.plain)
            }

            HStack(spacing: 6) {
                TextField(lang.t("粘贴网页复制的授权码…", "Paste OAuth code from browser…"), text: $authCodeInput)
                    .textFieldStyle(.roundedBorder)
                    .font(theme.font(size: 11))
                    .onSubmit {
                        submitAuthCode()
                    }

                Button(action: submitAuthCode) {
                    Text(vault.isSubmittingAuthCode ? lang.t("验证中…", "Verifying…") : lang.t("粘贴并提交", "Paste & Submit"))
                        .popoverFont(10, weight: .semibold)
                        .foregroundStyle(.white)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .background(Capsule().fill(theme.accentPrimary))
                }
                .buttonStyle(.plain)
                .disabled(vault.isSubmittingAuthCode)
            }

            if let error = vault.addAccountError, !error.isEmpty {
                Text(error)
                    .popoverFont(9, weight: .medium)
                    .foregroundStyle(theme.statusCritical)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(10)
        .background(
            RoundedRectangle(cornerRadius: theme.cardCornerRadius)
                .fill(theme.cardGradient)
                .themeShadow(theme)
        )
        .overlay(
            RoundedRectangle(cornerRadius: theme.cardCornerRadius)
                .stroke(theme.accentPrimary.opacity(0.45), lineWidth: theme.cardBorderWidth)
        )
    }

    private func submitAuthCode() {
        let trimmed = authCodeInput.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty,
           let clip = NSPasteboard.general.string(forType: .string)?.trimmingCharacters(in: .whitespacesAndNewlines),
           !clip.isEmpty {
            authCodeInput = clip
            vault.submitAddAccountAuthCode(clip)
            return
        }
        vault.submitAddAccountAuthCode(trimmed)
    }

    private func singleEntryHint(only: AntigravityLedgerEntry) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "person.2.fill")
                .popoverFont(10)
                .foregroundStyle(theme.accentPrimary)
            Text("多账号 CLI 池（已记 \(settings.shown(only.displayName))）· 已关闭后台自动轮询，按需点「全部刷新」或单号菜单刷新")
                .popoverFont(10, weight: .medium)
                .foregroundStyle(theme.textTertiary)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 4)
            vaultActionControls
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .background(RoundedRectangle(cornerRadius: 10).fill(theme.glassBackground.opacity(0.45)))
    }

    private func multiEntrySection(now: Date) -> some View {
        let readyInactiveCount = ledger.entries.filter {
            $0.id != ledger.activeEmail && $0.isAllTimedQuotasReset(at: now)
        }.count
        let totalCount = ledger.entries.count
        let availableCount = ledger.entries.filter { $0.isAvailable(at: now) }.count
        let depletedCount = totalCount - availableCount
        let displayed = AntigravityAccountLedger.filteredAndSorted(
            ledger.entries,
            filter: selectedFilter,
            sort: selectedSort,
            at: now
        )

        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Image(systemName: "person.2.fill")
                    .popoverFont(10)
                    .foregroundStyle(theme.textSecondary)

                Text("多账号台账（\(ledger.entries.count)）")
                    .popoverFont(11, weight: .bold)
                    .foregroundStyle(theme.textPrimary)

                if readyInactiveCount > 0 {
                    Text("\(readyInactiveCount) 个已重置")
                        .popoverFont(9, weight: .semibold)
                        .foregroundStyle(theme.statusHealthy)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(Capsule().fill(theme.statusHealthy.opacity(0.16)))
                }

                Spacer(minLength: 4)

                vaultActionControls
            }
            .padding(.horizontal, 4)

            HStack(spacing: 5) {
                filterChip(
                    filter: .all,
                    title: "全部 \(totalCount)",
                    activeColor: theme.accentPrimary
                )
                filterChip(
                    filter: .available,
                    title: lang.t("可用 \(availableCount)", "Ready \(availableCount)"),
                    activeColor: theme.statusHealthy
                )
                filterChip(
                    filter: .depleted,
                    title: lang.t("不可用 \(depletedCount)", "Unavailable \(depletedCount)"),
                    activeColor: theme.statusCritical
                )

                Spacer(minLength: 4)

                Menu {
                    ForEach(AntigravityLedgerSort.allCases) { option in
                        Button {
                            sortRaw = option.rawValue
                        } label: {
                            let labelText = switch option {
                            case .weeklyFirst: lang.t("每周优先（每周→会话）", "Weekly first (W→S)")
                            case .sessionFirst: lang.t("会话优先（会话→每周）", "Session first (S→W)")
                            case .manual: lang.t("手动顺序", "Manual order")
                            }
                            if option == selectedSort {
                                Label(labelText, systemImage: "checkmark")
                            } else {
                                Text(labelText)
                            }
                        }
                    }
                } label: {
                    HStack(spacing: 3) {
                        Image(systemName: "arrow.up.arrow.down")
                            .popoverFont(8)
                        Text(selectedSort.label)
                            .popoverFont(9, weight: .semibold)
                    }
                    .foregroundStyle(theme.textSecondary)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 3)
                    .background(Capsule().fill(theme.glassBackground.opacity(0.65)))
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .fixedSize()
                .help("切换多账号排序方式")
            }
            .padding(.horizontal, 4)

            if displayed.isEmpty {
                HStack(spacing: 8) {
                    Text(lang.t("当前筛选下无账号", "No accounts match filter"))
                        .popoverFont(10, weight: .medium)
                        .foregroundStyle(theme.textTertiary)
                    Spacer()
                    Button(lang.t("显示全部", "Show All")) {
                        filterRaw = AntigravityLedgerFilter.all.rawValue
                    }
                    .popoverFont(9, weight: .semibold)
                    .foregroundStyle(theme.accentPrimary)
                    .buttonStyle(.plain)
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 8)
                .background(RoundedRectangle(cornerRadius: 10).fill(theme.glassBackground.opacity(0.45)))
            } else {
                ForEach(Array(displayed.enumerated()), id: \.element.id) { index, entry in
                    entryCard(entry: entry, index: index, now: now)
                }
            }
        }
    }

    private func filterChip(filter: AntigravityLedgerFilter, title: String, activeColor: Color) -> some View {
        let isSelected = selectedFilter == filter
        return Button {
            filterRaw = filter.rawValue
        } label: {
            Text(title)
                .popoverFont(9, weight: .semibold)
                .foregroundStyle(isSelected ? activeColor : theme.textSecondary)
                .padding(.horizontal, 7)
                .padding(.vertical, 3)
                .background(
                    Capsule().fill(
                        isSelected
                            ? activeColor.opacity(0.18)
                            : theme.glassBackground.opacity(0.6)
                    )
                )
        }
        .buttonStyle(.plain)
    }

    @ViewBuilder
    private var vaultActionControls: some View {
        HStack(spacing: 5) {
            if !vault.vaultedEmails.isEmpty, let onRefreshAll {
                Button(action: onRefreshAll) {
                    HStack(spacing: 3) {
                        Image(systemName: "arrow.clockwise")
                            .popoverFont(9)
                        Text(vault.isRefreshingAll ? "同步中" : "全部刷新")
                            .popoverFont(9, weight: .semibold)
                    }
                    .foregroundStyle(vault.isRefreshingAll ? theme.statusHealthy : theme.textSecondary)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 4)
                    .background(Capsule().fill(theme.glassBackground.opacity(0.7)))
                }
                .buttonStyle(.plain)
                .disabled(vault.isRefreshingAll || vault.isAddingAccount)
                .help("通过官方 agy usage --json 逐个串行刷新已绑定账号（间隔 1.5 秒，不直连私有接口）")
            }

            if vault.isAddingAccount {
                HStack(spacing: 4) {
                    Text("等待新号…")
                        .popoverFont(9, weight: .semibold)
                        .foregroundStyle(theme.statusHealthy)
                    if let onCancelAddAccount {
                        Button("取消", action: onCancelAddAccount)
                            .popoverFont(9, weight: .semibold)
                            .foregroundStyle(theme.textTertiary)
                            .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background(Capsule().fill(theme.statusHealthy.opacity(0.16)))
            } else if let onAddAccount {
                let terminals = AntigravityCLILoginHelper.availableTerminals()
                if terminals.count > 1 {
                    let currentName = terminals.first(where: { $0.id == selectedTerminalId })?.name ?? "终端"
                    Menu {
                        ForEach(terminals) { term in
                            Button {
                                selectedTerminalId = term.id
                                AntigravityCLILoginHelper.setPreferredTerminal(id: term.id)
                            } label: {
                                if term.id == selectedTerminalId {
                                    Label(term.name, systemImage: "checkmark")
                                } else {
                                    Text(term.name)
                                }
                            }
                        }
                    } label: {
                        HStack(spacing: 2) {
                            Image(systemName: "apple.terminal")
                                .popoverFont(9)
                            Image(systemName: "chevron.down")
                                .popoverFont(7)
                        }
                        .foregroundStyle(theme.textSecondary)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 4)
                        .background(Capsule().fill(theme.glassBackground.opacity(0.7)))
                    }
                    .menuStyle(.borderlessButton)
                    .menuIndicator(.hidden)
                    .fixedSize()
                    .help("选择登录终端（当前：\(currentName)）")
                }

                Button(action: onAddAccount) {
                    HStack(spacing: 3) {
                        Image(systemName: "plus")
                            .popoverFont(9, weight: .bold)
                        Text("添加账号")
                            .popoverFont(9, weight: .semibold)
                    }
                    .foregroundStyle(theme.accentPrimary)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(Capsule().fill(theme.accentPrimary.opacity(0.16)))
                }
                .buttonStyle(.plain)
                .help("在应用内直接授权并粘贴验证码绑定新号（无需打开终端，不影响 VS Code）")
            }
        }
    }

    private func entryCard(entry: AntigravityLedgerEntry, index: Int, now: Date) -> some View {
        let isActive = (entry.id == ledger.activeEmail)
        let isResetReady = !isActive && entry.isAllTimedQuotasReset(at: now)
        let colorIndex = ledger.entries.firstIndex(where: { $0.id == entry.id }) ?? index

        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Text(String(entry.displayName.prefix(1)).uppercased())
                    .font(.system(size: 10, weight: .bold))
                    .foregroundStyle(.white)
                    .frame(width: 22, height: 22)
                    .background(Circle().fill(Self.palette[colorIndex % Self.palette.count]))

                VStack(alignment: .leading, spacing: 1) {
                    HStack(spacing: 5) {
                        Text(settings.shown(entry.displayName))
                            .popoverFont(11, weight: .semibold)
                            .foregroundStyle(theme.textPrimary)
                            .lineLimit(1)

                        if let plan = entry.planBadge, !plan.isEmpty {
                            Text(plan)
                                .popoverFont(8, weight: .semibold)
                                .foregroundStyle(.white)
                                .padding(.horizontal, 5)
                                .padding(.vertical, 1)
                                .background(Capsule().fill(theme.accentPrimary.opacity(0.85)))
                        }

                        if vault.vaultedEmails.contains(entry.id) {
                            Text("CLI")
                                .popoverFont(8, weight: .semibold)
                                .foregroundStyle(theme.statusHealthy)
                                .padding(.horizontal, 5)
                                .padding(.vertical, 1)
                                .background(Capsule().fill(theme.statusHealthy.opacity(0.16)))
                        }
                    }

                    if !entry.nickname.isEmpty && entry.id != "cli-active" {
                        Text(settings.shown(entry.email))
                            .popoverFont(9, weight: .medium)
                            .foregroundStyle(theme.textTertiary)
                            .lineLimit(1)
                    }
                }

                Spacer(minLength: 4)

                if isActive {
                    Text("当前")
                        .popoverFont(9, weight: .semibold)
                        .foregroundStyle(theme.accentPrimary)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(Capsule().fill(theme.accentPrimary.opacity(0.16)))
                } else if isResetReady {
                    Text("已重置")
                        .popoverFont(9, weight: .semibold)
                        .foregroundStyle(theme.statusHealthy)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(Capsule().fill(theme.statusHealthy.opacity(0.16)))
                } else {
                    Text(ageDescription(for: entry.capturedAt, relativeTo: now))
                        .popoverFont(9, weight: .medium)
                        .foregroundStyle(theme.textTertiary)
                }

                Menu {
                    if vault.vaultedEmails.contains(entry.id), let onRefreshSingle {
                        Button("刷新此账号") {
                            onRefreshSingle(entry.email)
                        }
                        .disabled(vault.isRefreshingAll || vault.isAddingAccount)
                    }
                    Button("备注名称…") {
                        editingEmail = entry.id
                        draftNickname = entry.nickname
                    }
                    if selectedSort == .manual {
                        let manualIndex = ledger.entries.firstIndex(where: { $0.id == entry.id }) ?? index
                        if manualIndex > 0 {
                            Button("上移") { ledger.move(email: entry.email, offset: -1) }
                        }
                        if manualIndex < ledger.entries.count - 1 {
                            Button("下移") { ledger.move(email: entry.email, offset: 1) }
                        }
                    }
                    Divider()
                    Button("移除", role: .destructive) {
                        if editingEmail == entry.id { editingEmail = nil }
                        ledger.remove(email: entry.email)
                    }
                } label: {
                    Image(systemName: "ellipsis.circle")
                        .popoverFont(11)
                        .foregroundStyle(theme.textTertiary)
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .fixedSize()
            }

            if editingEmail == entry.id {
                HStack(spacing: 6) {
                    TextField("备注名（如：号1）", text: $draftNickname)
                        .textFieldStyle(.roundedBorder)
                        .font(theme.font(size: 11))
                        .onSubmit {
                            ledger.rename(email: entry.email, to: draftNickname)
                            editingEmail = nil
                        }
                    Button("保存") {
                        ledger.rename(email: entry.email, to: draftNickname)
                        editingEmail = nil
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
                    Button(lang.t("取消", "Cancel")) {
                        editingEmail = nil
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                }
            }

            if !entry.quotas.isEmpty {
                LazyVGrid(
                    columns: [GridItem(.flexible(), spacing: 6), GridItem(.flexible(), spacing: 6)],
                    spacing: 6
                ) {
                    ForEach(entry.quotas) { quota in
                        quotaCell(quota, now: now)
                    }
                }
            }
        }
        .padding(10)
        .background(
            RoundedRectangle(cornerRadius: theme.cardCornerRadius)
                .fill(theme.cardGradient)
                .themeShadow(theme)
        )
        .overlay(
            RoundedRectangle(cornerRadius: theme.cardCornerRadius)
                .stroke(isActive ? theme.accentPrimary.opacity(0.45) : theme.glassBorder, lineWidth: theme.cardBorderWidth)
        )
    }

    private func quotaCell(_ quota: AntigravityLedgerQuota, now: Date) -> some View {
        let effective = quota.effectivePercentRemaining(at: now)
        let color = quotaColor(for: effective)
        let resetLabel: String? = if quota.hasReset(at: now) {
            "已重置"
        } else if let resetsAt = quota.resetsAt {
            "距重置 \(QuotaCardText.duration(.seconds(resetsAt.timeIntervalSince(now))))"
        } else {
            quota.resetText
        }

        return VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 4) {
                Text(quota.title)
                    .popoverFont(9, weight: .semibold)
                    .foregroundStyle(theme.textSecondary)
                    .lineLimit(1)
                Spacer(minLength: 2)
                Text("\(Int(effective.rounded()))%")
                    .popoverFont(10, weight: .bold)
                    .monospacedDigit()
                    .foregroundStyle(color)
            }
            if let resetLabel, !resetLabel.isEmpty {
                Text(resetLabel)
                    .popoverFont(8, weight: .medium)
                    .foregroundStyle(quota.hasReset(at: now) ? theme.statusHealthy : theme.textTertiary)
                    .lineLimit(1)
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
        .background(RoundedRectangle(cornerRadius: 8).fill(theme.glassBackground.opacity(0.5)))
    }

    private func quotaColor(for percentRemaining: Double) -> Color {
        if percentRemaining >= 50 { return theme.statusHealthy }
        if percentRemaining >= 20 { return theme.statusWarning }
        return theme.statusCritical
    }

    private func ageDescription(for capturedAt: Date, relativeTo now: Date) -> String {
        let seconds = max(0, Int(now.timeIntervalSince(capturedAt)))
        if seconds < 60 { return "刚刚" }
        let minutes = seconds / 60
        if minutes < 60 { return "\(minutes)分钟前" }
        let hours = minutes / 60
        if hours < 24 { return "\(hours)小时前" }
        return "\(hours / 24)天前"
    }
}
