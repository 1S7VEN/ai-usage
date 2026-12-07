import AppKit
import SwiftUI
import DataSources
import Quotas
import Monitoring
import Storage
import Providers

/// *Add Provider* — USER_JOURNEYS moments 5–9. Four steps build a
/// `ProviderDraft`: *Start from*, *Connect* (with *Test Connection*), *Map
/// fields* (click what came back, watch the live card), *Look*. *Save* writes
/// the definition to the catalog, the key to the vault, and adds the provider
/// to the lineup — no restart.
struct AddProviderSheet: View {
    let monitor: QuotaMonitor
    let onDone: () -> Void

    @Environment(\.appTheme) private var theme
    @Environment(\.colorScheme) private var colorScheme

    private enum Step: Int, CaseIterable {
        case start, connect, map, look

        var title: String {
            switch self {
            case .start: "选择来源"
            case .connect: "连接测试"
            case .map: "字段映射"
            case .look: "外观命名"
            }
        }
    }

    private enum Origin: String, CaseIterable, Identifiable {
        case api = "API", cli = "CLI 命令", file = "本地文件", copy = "复制已有服务商"
        var id: String { rawValue }
    }

    private enum KeyChoice: String, CaseIterable, Identifiable {
        case apiKey = "API 密钥", environment = "环境变量", none = "无需密钥"
        var id: String { rawValue }
    }

    private enum MeasureChoice: String, CaseIterable, Identifiable {
        case percentUsed = "已用百分比", percentLeft = "剩余百分比", money = "金额余额"
        var id: String { rawValue }
    }

    @State private var step: Step = .start
    @State private var origin: Origin = .api
    @State private var draft = ProviderDraft(start: .api)
    @State private var copySourceId: String?

    // Connect
    @State private var keyChoice: KeyChoice = .apiKey
    @State private var apiKey = ""
    @State private var environmentVariable = ""
    @State private var sendsBearer = true
    @State private var headerName = "X-API-Key"
    @State private var response: Response?
    @State private var testText: String?
    @State private var testFailed = false
    @State private var isTesting = false

    // Map fields
    @State private var measure: MeasureChoice = .percentUsed
    @State private var currency = "USD"
    @State private var isBalance = false

    // Look
    @State private var color = Color.accentColor
    @State private var colorChanged = false
    @State private var saveError: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            header
            Divider()
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    switch step {
                    case .start: startStep
                    case .connect: connectStep
                    case .map: mapStep
                    case .look: lookStep
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            Divider()
            footer
        }
        .padding(20)
        .frame(width: 560, height: 560)
    }

    // MARK: - Chrome

    private var header: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("添加服务商")
                .font(theme.font(size: 17, weight: .bold))
            HStack(spacing: 6) {
                ForEach(visibleSteps, id: \.self) { item in
                    Text(item.title)
                        .font(theme.font(size: 10, weight: .semibold))
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(Capsule().fill(item == step ? theme.accentPrimary.opacity(0.25) : theme.glassBorder.opacity(0.4)))
                }
            }
        }
    }

    /// A copy keeps its connection and mapping: it goes straight to *Look*.
    private var visibleSteps: [Step] {
        origin == .copy ? [.start, .look] : Step.allCases
    }

    private var footer: some View {
        HStack {
            Button("取消", action: onDone)
            Spacer()
            if step != .start {
                Button("上一步") { move(by: -1) }
            }
            if step == .look {
                Button("保存", action: save)
                    .keyboardShortcut(.defaultAction)
                    .disabled(draft.name.trimmingCharacters(in: .whitespaces).isEmpty)
            } else {
                Button("下一步") { move(by: 1) }
                    .keyboardShortcut(.defaultAction)
                    .disabled(!canAdvance)
            }
        }
    }

    private func move(by offset: Int) {
        let steps = visibleSteps
        guard let index = steps.firstIndex(of: step) else { return }
        let next = min(max(index + offset, 0), steps.count - 1)
        if step == .start, offset > 0 { applyOrigin() }
        step = steps[next]
    }

    private var canAdvance: Bool {
        switch step {
        case .start: origin != .copy || copySourceId != nil
        case .connect: response != nil
        case .map: (try? previewDefinition()) != nil
        case .look: true
        }
    }

    // MARK: - Start from

    private var startStep: some View {
        VStack(alignment: .leading, spacing: 10) {
            label("数据来源")
            Picker("", selection: $origin) {
                ForEach(Origin.allCases) { Text($0.rawValue).tag($0) }
            }
            .pickerStyle(.radioGroup)
            .labelsHidden()

            switch origin {
            case .api: hint("使用你提供的密钥请求远程 URL 获取用量。")
            case .cli: hint("运行命令行工具并解析其输出的文本或 JSON，命令将以你的权限执行。")
            case .file: hint("读取其他工具定时写入的本地文件。")
            case .copy:
                Picker("服务商", selection: $copySourceId) {
                    Text("请选择…").tag(String?.none)
                    ForEach(copyableDefinitions, id: \.id) { definition in
                        Text(definition.profile.name).tag(Optional(definition.id))
                    }
                }
                hint("复制版本将沿用原服务商的获取与字段映射方式，并以自定义服务商形式保存。")
            }
        }
    }

    private var copyableDefinitions: [ProviderDefinition] {
        (Array(ProviderFactory.builtInDefinitions.values) + ProviderCatalog().custom())
            .sorted { $0.profile.name < $1.profile.name }
    }

    private func applyOrigin() {
        let start: ProviderDraft.Start = switch origin {
        case .api: .api
        case .cli: .cli
        case .file: .file
        case .copy: copyableDefinitions.first { $0.id == copySourceId }.map(ProviderDraft.Start.copy) ?? .api
        }
        guard draft.start != start else { return }
        var fresh = ProviderDraft(start: start)
        if case .copy = start { fresh.name = "\(fresh.name) copy" }
        draft = fresh
        response = nil
        testText = nil
    }

    // MARK: - Connect

    @ViewBuilder
    private var connectStep: some View {
        switch draft.start {
        case .api:
            label("请求地址 (URL)")
            TextField("https://", text: $draft.url)
                .textFieldStyle(.roundedBorder)

            label("密钥读取方式")
            Picker("", selection: $keyChoice) {
                ForEach(KeyChoice.allCases) { Text($0.rawValue).tag($0) }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            switch keyChoice {
            case .apiKey:
                SecureField("粘贴密钥", text: $apiKey)
                    .textFieldStyle(.roundedBorder)
                hint("保存在系统钥匙串中 — 绝不写入配置文件或随导出分享。")
            case .environment:
                TextField("VARIABLE_NAME", text: $environmentVariable)
                    .textFieldStyle(.roundedBorder)
                hint("在 AI用量 启动时读取；仅在 shell 配置文件中导出的变量可能无法被应用读取。")
            case .none:
                EmptyView()
            }

            if keyChoice != .none {
                label("请求头传递方式")
                Picker("", selection: $sendsBearer) {
                    Text("Authorization: Bearer").tag(true)
                    Text("自定义 Header").tag(false)
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                if !sendsBearer {
                    TextField("Header 名称", text: $headerName)
                        .textFieldStyle(.roundedBorder)
                }
            }
        case .cli:
            label("执行命令")
            TextField("tool usage --json", text: $draft.command)
                .textFieldStyle(.roundedBorder)
                .font(.system(.body, design: .monospaced))
            hint("AI用量 会在每次刷新时在独立工作目录以你的权限运行此命令。")
        case .file:
            label("文件路径")
            HStack {
                TextField("~/.tool/usage.json", text: $draft.path)
                    .textFieldStyle(.roundedBorder)
                Button("选择…", action: chooseFile)
            }
        case .copy:
            EmptyView()
        }

        HStack(spacing: 8) {
            Button(isTesting ? "测试中…" : "测试连接", action: testConnection)
                .disabled(isTesting)
            if let testText {
                Text(testText)
                    .font(theme.font(size: 11, weight: .semibold))
                    .foregroundStyle(testFailed ? theme.statusWarning : theme.statusHealthy)
                    .lineLimit(2)
            }
        }
        .padding(.top, 4)

        if let response {
            label("返回结果")
            Text(response.text.prefix(2_000))
                .font(.system(size: 10, design: .monospaced))
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(8)
                .background(RoundedRectangle(cornerRadius: 6).fill(theme.glassBackground))
        }
    }

    private func applyConnection() {
        guard case .api = draft.start else { return }
        draft.key = switch keyChoice {
        case .apiKey: .apiKey
        case .environment: .environment(environmentVariable.trimmingCharacters(in: .whitespaces))
        case .none: nil
        }
        draft.sentAs = sendsBearer ? .bearer : .header(headerName.trimmingCharacters(in: .whitespaces))
    }

    private func testConnection() {
        applyConnection()
        isTesting = true
        testText = nil
        Task {
            defer { isTesting = false }
            do {
                let source = DataSources.make(
                    try draft.connection(), providerId: "draft",
                    scripts: ProviderFactory.builtInScripts, secrets: TypedKey(value: apiKey)
                )
                let answer = try await source.fetchResponse()
                response = answer
                testFailed = false
                testText = DataSourceSectionText.testResult(.success(answer))
            } catch let failure as DataSourceError {
                response = nil
                testFailed = true
                testText = DataSourceSectionText.testResult(.failure(failure))
            } catch {
                response = nil
                testFailed = true
                testText = error.localizedDescription
            }
        }
    }

    private func chooseFile() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.showsHiddenFiles = true
        panel.begin { result in
            guard result == .OK, let url = panel.url else { return }
            let home = FileManager.default.homeDirectoryForCurrentUser.path
            draft.path = url.path.hasPrefix(home) ? "~" + url.path.dropFirst(home.count) : url.path
        }
    }

    // MARK: - Map fields

    @ViewBuilder
    private var mapStep: some View {
        let fields = response.map(ResponseFields.init) ?? ResponseFields(Response(body: Data()))

        label("数值含义")
        Picker("", selection: $measure) {
            ForEach(MeasureChoice.allCases) { Text($0.rawValue).tag($0) }
        }
        .pickerStyle(.segmented)
        .labelsHidden()
        .onChange(of: measure) { _, _ in applyMeasure() }

        if fields.isEmpty, let response {
            textMapping(lines: ResponseFields.lines(of: response))
        } else {
            switch measure {
            case .percentUsed:
                fieldPicker("已用", selection: $draft.used, fields: fields.filter(\.isNumber))
            case .percentLeft:
                fieldPicker("剩余", selection: $draft.remaining, fields: fields.filter(\.isNumber))
            case .money:
                fieldPicker("剩余金额", selection: $draft.remaining, fields: fields.filter(\.isNumber))
                Toggle("无固定上限 — 账户余额模式", isOn: $isBalance)
                    .onChange(of: isBalance) { _, balance in if balance { draft.limit = nil } }
                if !isBalance {
                    fieldPicker("总额度", selection: $draft.limit, fields: fields.filter(\.isNumber))
                }
                HStack {
                    Text("货币单位").font(theme.font(size: 11))
                    TextField("USD", text: $currency)
                        .textFieldStyle(.roundedBorder)
                        .frame(width: 80)
                        .onChange(of: currency) { _, _ in applyMeasure() }
                }
            }
            fieldPicker("重置时间", selection: $draft.resets, fields: Array(fields), allowsNever: true)
                .onChange(of: draft.resets) { _, path in
                    let value = fields.first { $0.path == path }
                    draft.resetsFormat = value?.isNumber == true ? .epochSeconds : .iso8601
                }
        }

        TextField("配额名称", text: $draft.quotaName)
            .textFieldStyle(.roundedBorder)

        label("实时预览卡片")
        Text(livePreview)
            .font(theme.font(size: 13, weight: .semibold))
            .padding(10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 8).fill(theme.glassBackground))
    }

    private func textMapping(lines: [String]) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            hint("点击包含百分比的那一行。")
            ForEach(lines.prefix(40), id: \.self) { line in
                Button {
                    draft.textLabel = Self.label(of: line)
                } label: {
                    Text(line)
                        .font(.system(size: 10, design: .monospaced))
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .buttonStyle(.plain)
            }
            TextField("行标签前缀", text: Binding(get: { draft.textLabel ?? "" }, set: { draft.textLabel = $0 }))
                .textFieldStyle(.roundedBorder)
        }
    }

    /// What comes before a line's percentage: `"Quota: 42% left"` → `"Quota"`,
    /// `"5h limit = 80% left"` → `"5h limit"`.
    nonisolated static func label(of line: String) -> String {
        let percentage = line.range(of: #"[0-9]+(?:\.[0-9]+)?\s*%"#, options: .regularExpression)
        let prefix = percentage.map { line[..<$0.lowerBound] } ?? line[...]
        return prefix.trimmingCharacters(in: CharacterSet(charactersIn: " :=-\t"))
    }

    private func fieldPicker(_ title: String, selection: Binding<String?>, fields: [ResponseFields.Field], allowsNever: Bool = false) -> some View {
        Picker(title, selection: selection) {
            Text(allowsNever ? "无 / 不重置" : "请选择…").tag(String?.none)
            ForEach(fields, id: \.path) { field in
                Text("\(field.path)  \(field.value.prefix(30))").tag(Optional(field.path))
            }
        }
    }

    private func applyMeasure() {
        draft.measure = switch measure {
        case .percentUsed: .percentUsed
        case .percentLeft: .percentLeft
        case .money: .money(currency: currency.trimmingCharacters(in: .whitespaces).uppercased())
        }
    }

    private func previewDefinition() throws -> ProviderDefinition {
        var preview = draft
        if preview.name.trimmingCharacters(in: .whitespaces).isEmpty { preview.name = "Preview" }
        return try preview.definition(id: "draft")
    }

    private var livePreview: String {
        guard let response else { return "请先测试连接。" }
        do {
            let definition = try previewDefinition()
            let usage = try DataSources.make(definition.dataSources[0], providerId: "draft").read(response)
            guard let quota = usage.quotas.first else { return "暂未解析到数值。" }
            return QuotaPreview.text(quota)
        } catch let missing as ProviderDraft.Missing {
            return missing.localizedDescription
        } catch let failure as DataSourceError {
            return "\(RefreshReport.headline(for: failure.step)) · \(failure.reason.localizedDescription)"
        } catch {
            return error.localizedDescription
        }
    }

    // MARK: - Look

    @ViewBuilder
    private var lookStep: some View {
        label("名称")
        TextField("OpenRouter", text: $draft.name)
            .textFieldStyle(.roundedBorder)

        label("图标 · 主题色")
        HStack(spacing: 10) {
            Image(systemName: draft.symbol ?? baseLook?.symbol ?? "gauge.with.dots.needle.33percent")
                .font(.system(size: 18))
                .foregroundStyle(color)
                .frame(width: 28)
            TextField(baseLook?.symbol ?? "SF Symbol", text: Binding(get: { draft.symbol ?? "" }, set: { draft.symbol = $0.isEmpty ? nil : $0 }))
                .textFieldStyle(.roundedBorder)
            // Only the person picking a colour changes it — showing the
            // copied provider's colour is not a change.
            ColorPicker("", selection: Binding(get: { color }, set: { color = $0; colorChanged = true }), supportsOpacity: false)
                .labelsHidden()
        }
        .onAppear {
            if !colorChanged, let base = baseLook?.color { color = base.color(for: colorScheme) }
        }

        label("控制台网址（可选）")
        TextField("https://", text: $draft.dashboard)
            .textFieldStyle(.roundedBorder)

        if needsKeyForCopy {
            label("API 密钥")
            SecureField("粘贴密钥", text: $apiKey)
                .textFieldStyle(.roundedBorder)
        }

        if let saveError {
            Text(saveError)
                .font(theme.font(size: 11, weight: .semibold))
                .foregroundStyle(theme.statusWarning)
        }
    }

    /// The look a copy keeps unless the person changes it.
    private var baseLook: ProviderLook? {
        guard case .copy(let source) = draft.start else { return nil }
        return source.profile.look
    }

    /// A copy of a provider whose key the person gave ClaudeBar needs that key
    /// again — keys are never copied.
    private var needsKeyForCopy: Bool {
        guard case .copy(let source) = draft.start else { return false }
        return !source.neededSettings.isEmpty
    }

    // MARK: - Save

    private func save() {
        applyConnection()
        if origin != .copy || colorChanged {
            draft.color = Self.shades(of: color)
        }
        do {
            let catalog = ProviderCatalog()
            let definition = try draft.definition(id: catalog.mintId(for: draft.name))
            let provider = try monitor.providers.add(definition)
            if !apiKey.isEmpty, draft.key == .apiKey || needsKeyForCopy {
                Storage.makeVault().save(apiKey, "apiKey", provider: provider.id)
            }
            Task { await monitor.refresh(providerId: provider.defaultAccount.id) }
            onDone()
        } catch {
            saveError = error.localizedDescription
        }
    }

    private static func shades(of color: Color) -> ProviderLook.Shades? {
        guard let rgb = NSColor(color).usingColorSpace(.sRGB) else { return nil }
        let value = ProviderLook.RGB(Double(rgb.redComponent), Double(rgb.greenComponent), Double(rgb.blueComponent))
        return ProviderLook.Shades(light: value, dark: value)
    }

    // MARK: - Words

    private func label(_ text: String) -> some View {
        Text(text)
            .font(theme.font(size: 9, weight: .semibold))
            .foregroundStyle(theme.textSecondary)
            .tracking(0.5)
    }

    private func hint(_ text: String) -> some View {
        Text(text)
            .font(theme.font(size: 10, weight: .medium))
            .foregroundStyle(theme.textTertiary)
            .fixedSize(horizontal: false, vertical: true)
    }
}

/// The key typed in *Connect*, for *Test Connection* before anything is saved.
private struct TypedKey: SecretStore {
    let value: String

    func secret(_ name: String, provider: String) -> String? {
        value.isEmpty ? nil : value
    }
}
