import AppKit
import SwiftUI
import Quotas
import DataSources
import Monitoring
import Providers

/// Providers pane: master list of every registered provider with enable
/// toggles; selecting a row drills into that provider's configuration.
struct ProvidersPane: View {
    let monitor: QuotaMonitor

    @Environment(\.appTheme) private var theme
    @State private var selectedProviderId: String?
    @State private var addingProvider = false
    @State private var importing: IdentifiedReview?
    @State private var importError: String?
    /// The list's order, taken when it appears — enabled providers first (#141).
    @State private var listOrder: [String] = []

    var body: some View {
        Group { content }
            .onChange(of: SettingsRoute.shared.targetProvider, initial: true) { _, target in
                guard let target else { return }
                selectedProviderId = target
                SettingsRoute.shared.targetProvider = nil
            }
    }

    @ViewBuilder private var content: some View {
        if let productId = selectedProviderId,
           let tab = monitor.productTabs.first(where: { $0.id == productId }) {
            ProviderDetailView(monitor: monitor, tab: tab, provider: tab.page) {
                withAnimation(.easeInOut(duration: 0.2)) {
                    selectedProviderId = nil
                }
            }
        } else {
            providerList
        }
    }

    private var providerList: some View {
        SettingsPane(
            title: "服务商",
            subtitle: "启用你使用的 AI 服务商并调整排序 — 菜单栏和快捷键（⌘1–⌘9）都会遵循这里的顺序。点击服务商可进入详细配置。"
        ) {
            VStack(spacing: 8) {
                ForEach(Array(listedProducts.enumerated()), id: \.element.id) { index, tab in
                    ProviderListRow(
                        monitor: monitor,
                        tab: tab,
                        canMoveUp: index > 0,
                        canMoveDown: index < listedProducts.count - 1,
                        onMove: { listOrder = monitor.productTabs.map(\.id) }
                    ) {
                        withAnimation(.easeInOut(duration: 0.2)) {
                            selectedProviderId = tab.id
                        }
                    }
                }

                HStack {
                    if let importError {
                        Text(importError)
                            .font(theme.font(size: 10, weight: .semibold))
                            .foregroundStyle(theme.statusWarning)
                    }
                    Spacer()
                    Button("导入…", action: chooseImport)
                    Button("添加服务商…") { addingProvider = true }
                }
                .padding(.top, 4)
            }
        }
        .onAppear {
            listOrder = ProviderListOrder.listed(monitor.productTabs.map { ($0.id, $0.isEnabled) })
        }
        .sheet(isPresented: $addingProvider) {
            AddProviderSheet(monitor: monitor) { addingProvider = false }.themedSheet()
        }
        .sheet(item: $importing) { review in
            ImportProviderSheet(monitor: monitor, review: review.value) { importing = nil }.themedSheet()
        }
    }

    /// Every product, in the order the list took when it appeared.
    private var listedProducts: [ProductTab] {
        let all = monitor.productTabs
        let order = ProviderListOrder.keeping(listOrder, current: all.map(\.id))
        return order.compactMap { id in all.first { $0.id == id } }
    }

    /// *Import…*: a shared file is read and reviewed — nothing is saved or run yet.
    private func chooseImport() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.allowedContentTypes = [.json]
        panel.begin { result in
            guard result == .OK, let url = panel.url else { return }
            do {
                importError = nil
                importing = IdentifiedReview(value: try ProviderCatalog().review(Data(contentsOf: url)))
            } catch {
                importError = "非有效的服务商配置文件：\(error.localizedDescription)"
            }
        }
    }
}

// MARK: - List Row

private struct ProviderListRow: View {
    let monitor: QuotaMonitor
    /// The product — one row, however many logins it has (CANONICAL §1: the product's switch).
    let tab: ProductTab
    let canMoveUp: Bool
    let canMoveDown: Bool
    /// Runs after a move persists, so the pane's frozen list order picks the
    /// change up immediately instead of waiting for the next appear.
    let onMove: () -> Void
    let onSelect: () -> Void

    @Environment(\.appTheme) private var theme
    @Environment(RestWhenEmpty.self) private var restWhenEmpty
    @State private var isHovering = false

    private var statusText: String {
        guard tab.isEnabled else { return "已禁用" }
        if restWhenEmpty.isResting(tab.provider) { return RestText.row }
        let updated = tab.logins.compactMap { $0.snapshot?.capturedAt }.max()
        let formatter = RelativeDateTimeFormatter()
        formatter.locale = Locale(identifier: "zh-Hans")
        formatter.unitsStyle = .abbreviated
        let when = updated.map { "\($0 == $0 ? formatter.localizedString(for: $0, relativeTo: Date()) : "")更新" } ?? "暂无数据"
        return tab.logins.count > 1 ? "\(tab.logins.count) 个账号 · \(when)" : when
    }

    var body: some View {
        Button(action: onSelect) {
            HStack(spacing: 12) {
                ProviderIconView(providerId: tab.id, size: 26)

                VStack(alignment: .leading, spacing: 2) {
                    Text(AppSettings.shared.shown(tab.name))
                        .font(theme.font(size: 13, weight: .semibold))
                        .foregroundStyle(theme.textPrimary)

                    Text(statusText)
                        .font(theme.font(size: 10, weight: .medium))
                        .foregroundStyle(theme.textTertiary)
                }

                Spacer()

                if tab.isEnabled {
                    // Each login's usage, one meter per login (by name when there are several).
                    VStack(alignment: .trailing, spacing: 4) {
                        ForEach(tab.logins, id: \.id) { login in
                            if let quota = monitor.usage(of: login)?.lowestQuota {
                                LoginMeter(name: tab.loginName(login).map(AppSettings.shared.shown), quota: quota)
                            }
                        }
                    }
                }

                reorderControls

                SettingsSwitch(isOn: Binding(
                    get: { tab.isEnabled },
                    set: { newValue in
                        withAnimation(.easeInOut(duration: 0.2)) {
                            monitor.setProductEnabled(tab, enabled: newValue)
                        }
                    }
                ))

                Image(systemName: "chevron.right")
                    .font(.system(size: 10, weight: .bold))
                    .foregroundStyle(theme.textTertiary)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .background(
                RoundedRectangle(cornerRadius: theme.cardCornerRadius)
                    .fill(theme.cardGradient).themeShadow(theme)
                    .overlay(
                        RoundedRectangle(cornerRadius: theme.cardCornerRadius)
                            .stroke(isHovering ? theme.glassHighlight : theme.glassBorder, lineWidth: theme.cardBorderWidth)
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: theme.cardCornerRadius)
                            .fill(isHovering ? theme.hoverOverlay : Color.clear)
                    )
            )
            .opacity(tab.isEnabled ? 1 : 0.55)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .onHover { isHovering = $0 }
    }

    /// Up/down controls that persist the provider order (issue #141). The
    /// menu bar pills, the overview and ⌘1–⌘9 all read the same order through
    /// QuotaMonitor, so this is the single place users shape it.
    private var reorderControls: some View {
        VStack(spacing: 0) {
            moveButton(symbol: "chevron.up", offset: -1, enabled: canMoveUp, label: "上移 \(tab.name)")
            moveButton(symbol: "chevron.down", offset: 1, enabled: canMoveDown, label: "下移 \(tab.name)")
        }
    }

    private func moveButton(symbol: String, offset: Int, enabled: Bool, label: String) -> some View {
        Button {
            withAnimation(.easeInOut(duration: 0.2)) {
                monitor.providers.move(tab.id, by: offset)
                onMove()
            }
        } label: {
            Image(systemName: symbol)
                .font(.system(size: 8, weight: .bold))
                .foregroundStyle(enabled ? theme.textSecondary : theme.textTertiary.opacity(0.35))
                .frame(width: 18, height: 13)
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .accessibilityLabel(label)
    }
}

// MARK: - Detail

/// Per-provider configuration: reuses the existing provider config cards
/// from the popover settings, plus the custom web card URL field.
private struct ProviderDetailView: View {
    let monitor: QuotaMonitor
    /// The product: its name and its switch head the page.
    let tab: ProductTab
    /// What the page configures — the product's plain login (`tab.page`).
    let provider: Account
    let onBack: () -> Void

    @Environment(\.appTheme) private var theme

    var body: some View {
        ScrollView(.vertical, showsIndicators: true) {
            VStack(alignment: .leading, spacing: 14) {
                backButton

                HStack(spacing: 14) {
                    ProviderIconView(providerId: provider.id, size: 40)

                    VStack(alignment: .leading, spacing: 3) {
                        Text(AppSettings.shared.shown(tab.name))
                            .font(theme.font(size: 21, weight: .bold))
                            .foregroundStyle(theme.textPrimary)

                        Text(tab.isEnabled ? "已启用" : "已禁用")
                            .font(theme.font(size: 11, weight: .semibold))
                            .foregroundStyle(tab.isEnabled ? theme.statusHealthy : theme.textTertiary)
                    }

                    Spacer()

                    SettingsSwitch(isOn: Binding(
                        get: { tab.isEnabled },
                        set: { newValue in
                            withAnimation(.easeInOut(duration: 0.2)) {
                                monitor.setProductEnabled(tab, enabled: newValue)
                            }
                        }
                    ))
                }
                .padding(.bottom, 6)

                if tab.isEnabled {
                    configCard

                    QuotaVisibilityCard(provider: provider, monitor: monitor)

                    RestWhenEmptyCard(product: tab.provider)

                    SettingsCard {
                        SettingsFieldLabel(text: "自定义网页卡片")
                            .padding(.bottom, 8)

                        CustomCardURLField(providerId: provider.id)
                    }
                } else {
                    Text("启用「\(tab.name)」后即可进行配置。")
                        .font(theme.font(size: 12, weight: .medium))
                        .foregroundStyle(theme.textTertiary)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 28)
            .padding(.top, 18)
            .padding(.bottom, 32)
        }
    }

    private var backButton: some View {
        Button(action: onBack) {
            HStack(spacing: 5) {
                Image(systemName: "chevron.left")
                    .font(.system(size: 10, weight: .bold))
                Text("全部服务商")
                    .font(theme.font(size: 11, weight: .semibold))
            }
            .foregroundStyle(theme.textSecondary)
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(
                Capsule()
                    .fill(theme.glassBackground)
                    .overlay(Capsule().stroke(theme.glassBorder, lineWidth: theme.cardBorderWidth))
            )
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
    }

    /// A provider made from a definition gets the same sections as every
    /// other: its data source, its settings form and its accounts. A provider
    /// still on its own card keeps that card beside them until it moves to JSON.
    @ViewBuilder
    private var configCard: some View {
        let product = tab.provider
        let legacy = legacyCard(for: product.id)
        DataSourceSection(provider: product, monitor: monitor)
        if legacy == nil, !product.definition.defaultLoginSettings.isEmpty {
            ProviderSettingsSection(provider: product)
        }
        if product.definition.accounts != nil {
            ProviderAccountsCard(provider: product, monitor: monitor)
        }
        if let legacy { legacy }
        if product.definition.profile.origin == .custom {
            CustomProviderCard(provider: product, monitor: monitor, onDeleted: onBack)
        }
    }

    /// The card a provider has before its settings are a form — gone as each
    /// one moves to JSON (ENGINE_DESIGN §2.2).
    private func legacyCard(for id: String) -> AnyView? {
        switch id {
        case "claude": AnyView(ClaudeBudgetCard())
        case "deepseek": AnyView(DeepSeekConfigCard(monitor: monitor))
        default: nil
        }
    }
}

// MARK: - Rest when empty

/// *Rest when empty* — while every counted login of the product is out, it
/// is dimmed until a refresh shows room. Its switch is never touched. It
/// renders and tells; `RestWhenEmpty` decides.
private struct RestWhenEmptyCard: View {
    let product: Provider

    @Environment(RestWhenEmpty.self) private var restWhenEmpty

    var body: some View {
        SettingsCard {
            SettingsRow(title: RestText.cardTitle, subtitle: RestText.cardSubtitle) {
                SettingsSwitch(isOn: Binding(
                    get: { restWhenEmpty.isOn(product) },
                    set: { restWhenEmpty.turn($0, product: product) }
                ))
            }
        }
    }
}

// MARK: - Quotas (issue #140)

/// *QUOTAS* — one switch per quota the provider reports, so a person can
/// stop watching the ones they never use (Gemini Flash 2.0, …). A hidden
/// quota is never shown and never sets a status or an alert, anywhere: the
/// monitor leaves it out of the usage every surface reads.
private struct QuotaVisibilityCard: View {
    let provider: Account
    let monitor: QuotaMonitor

    @Environment(\.appTheme) private var theme
    @State private var refused: String?

    var body: some View {
        SettingsCard {
            SettingsFieldLabel(text: "配额显示控制")
                .padding(.bottom, 12)

            if let quotas = provider.snapshot?.quotas, quotas.count > 1 {
                VStack(spacing: 0) {
                    ForEach(Array(quotas.enumerated()), id: \.element.quotaType) { index, quota in
                        if index > 0 {
                            SettingsRowDivider()
                        }
                        toggleRow(quota)
                    }
                }
                Text(refused ?? "关闭不常用的配额后，它将在所有界面隐藏，且不再参与 \(monitor.lineupName(of: provider)) 的状态判定或提醒。")
                    .font(theme.font(size: 10, weight: .medium))
                    .foregroundStyle(refused == nil ? theme.textTertiary : theme.statusWarning)
                    .padding(.top, 8)
            } else {
                Text("暂无可选配额。请先刷新一次 \(monitor.lineupName(of: provider))，再选择需要关注的配额项。")
                    .font(theme.font(size: 11, weight: .medium))
                    .foregroundStyle(theme.textTertiary)
            }
        }
    }

    private func toggleRow(_ quota: UsageQuota) -> some View {
        let key = quota.quotaType.quotaKey
        return SettingsRow(title: QuotaLabel(quota).name, subtitle: nil) {
            SettingsSwitch(isOn: Binding(
                get: { !monitor.hiddenQuotaKeys(for: provider).contains(key) },
                set: { watched in
                    refused = monitor.setQuota(key, hidden: !watched, for: provider)
                        ? nil : "至少需保留一个配额：\(monitor.lineupName(of: provider)) 需要至少监控一项指标。"
                }
            ))
        }
    }
}

/// A review to present as a sheet.
struct IdentifiedReview: Identifiable {
    let id = UUID()
    let value: ImportReview
}

/// One login's usage on a product's row: its name when the product has
/// several, the tightest quota's share or money left, and a meter.
private struct LoginMeter: View {
    let name: String?
    let quota: UsageQuota
    @Environment(\.appTheme) private var theme

    var body: some View {
        let color = theme.statusColor(for: quota.status(under: AppSettings.shared.statusPolicy))
        HStack(spacing: 6) {
            if let name {
                Text(name)
                    .font(theme.font(size: 10, weight: .medium))
                    .foregroundStyle(theme.textSecondary)
                    .lineLimit(1)
            }
            if let percent = quota.percentLeft {
                GeometryReader { geo in
                    ZStack(alignment: .leading) {
                        Capsule().fill(theme.progressTrack)
                        Capsule().fill(color).frame(width: geo.size.width * max(0, min(100, percent)) / 100)
                    }
                }
                .frame(width: 70, height: 4)
            }
            Text(quota.percentLeft.map { "\(Int($0))%" } ?? quota.formattedDollarRemaining ?? "—")
                .font(theme.font(size: 11, weight: .bold))
                .foregroundStyle(color)
                .monospacedDigit()
                .frame(minWidth: 30, alignment: .trailing)
        }
    }
}
