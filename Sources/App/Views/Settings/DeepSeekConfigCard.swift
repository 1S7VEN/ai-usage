import SwiftUI
import Quotas
import DataSources
import Providers
import Monitoring
import Diagnostics

/// DeepSeek provider configuration card for SettingsView.
/// Mirrors MiniMaxConfigCard (minus the region picker) — DeepSeek has a single global endpoint.
struct DeepSeekConfigCard: View {
    let monitor: QuotaMonitor

    @State private var settings = AppSettings.shared
    @Environment(\.appTheme) private var theme

    @State private var deepSeekConfigExpanded: Bool = false
    @State private var deepSeekApiKeyInput: String = ""
    @State private var deepSeekAuthEnvVarInput: String = ""
    @State private var showDeepSeekApiKey: Bool = false
    @State private var hasStoredDeepSeekApiKey: Bool = false
    @State private var isTestingDeepSeek = false
    @State private var deepSeekTestResult: String?

    var body: some View {
        DisclosureGroup(isExpanded: $deepSeekConfigExpanded) {
            Divider()
                .background(theme.glassBorder)
                .padding(.vertical, 12)

            deepSeekConfigForm
        } label: {
            deepSeekConfigHeader
                .contentShape(.rect)
                .onTapGesture {
                    withAnimation(.easeInOut(duration: 0.2)) {
                        deepSeekConfigExpanded.toggle()
                    }
                }
        }
        .padding(14)
        .background(
            RoundedRectangle(cornerRadius: 14)
                .fill(theme.cardGradient).themeShadow(theme)
                .overlay(
                    RoundedRectangle(cornerRadius: 14)
                        .stroke(
                            LinearGradient(
                                colors: [
                                    theme.glassBorder, theme.glassBorder.opacity(0.5)
                                ],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            ),
                            lineWidth: 1
                        )
                )
        )
        .onAppear {
            deepSeekAuthEnvVarInput = settings.deepseek.deepseekAuthEnvVar()
            hasStoredDeepSeekApiKey = settings.deepseek.hasDeepSeekApiKey()
        }
    }

    private var deepSeekConfigHeader: some View {
        HStack(spacing: 10) {
            ZStack {
                Circle()
                    .fill(
                        LinearGradient(
                            colors: [
                                Color(red: 0.42, green: 0.52, blue: 1.0),
                                Color(red: 0.22, green: 0.28, blue: 0.85)
                            ],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
                    .frame(width: 32, height: 32)

                Image(systemName: "d.square.fill")
                    .font(.system(size: 12, weight: .bold))
                    .foregroundStyle(.white)
            }

            VStack(alignment: .leading, spacing: 2) {
                Text("默认账号")
                    .font(theme.font(size: 14, weight: .bold))
                    .foregroundStyle(theme.textPrimary)

                Text("DeepSeek API 密钥与环境变量")
                    .font(theme.font(size: 10, weight: .medium))
                    .foregroundStyle(theme.textTertiary)
            }

            Spacer()
        }
    }

    private var deepSeekConfigForm: some View {
        VStack(alignment: .leading, spacing: 14) {
            // API Key input
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text("API KEY")
                        .font(theme.font(size: 9, weight: .semibold))
                        .foregroundStyle(theme.textSecondary)
                        .tracking(0.5)

                    Spacer()

                    if hasStoredDeepSeekApiKey {
                        HStack(spacing: 3) {
                            Image(systemName: "checkmark.circle.fill")
                                .font(.system(size: 9))
                            Text("已配置")
                                .font(theme.font(size: 9, weight: .semibold))
                        }
                        .foregroundStyle(theme.statusHealthy)
                    }
                }

                HStack(spacing: 6) {
                    Group {
                        if showDeepSeekApiKey {
                            TextField("", text: $deepSeekApiKeyInput, prompt: Text("sk-...").foregroundStyle(theme.textTertiary))
                        } else {
                            SecureField("", text: $deepSeekApiKeyInput, prompt: Text("sk-...").foregroundStyle(theme.textTertiary))
                        }
                    }
                    .font(theme.font(size: 12, weight: .medium))
                    .foregroundStyle(theme.textPrimary)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 8)
                    .background(
                        RoundedRectangle(cornerRadius: 8)
                            .fill(theme.glassBackground)
                            .overlay(
                                RoundedRectangle(cornerRadius: 8)
                                    .stroke(theme.glassBorder, lineWidth: theme.cardBorderWidth)
                            )
                    )

                    Button {
                        showDeepSeekApiKey.toggle()
                    } label: {
                        Image(systemName: showDeepSeekApiKey ? "eye.slash.fill" : "eye.fill")
                            .font(.system(size: 11))
                            .foregroundStyle(theme.textSecondary)
                            .frame(width: 28, height: 28)
                            .background(
                                Circle()
                                    .fill(theme.glassBackground)
                            )
                    }
                    .buttonStyle(.plain)
                }
            }

            // Environment Variable
            VStack(alignment: .leading, spacing: 6) {
                Text("API 密钥环境变量（备选）")
                    .font(theme.font(size: 9, weight: .semibold))
                    .foregroundStyle(theme.textSecondary)
                    .tracking(0.5)

                TextField("", text: $deepSeekAuthEnvVarInput, prompt: Text("DEEPSEEK_API_KEY").foregroundStyle(theme.textTertiary))
                    .font(theme.font(size: 12, weight: .medium))
                    .foregroundStyle(theme.textPrimary)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 8)
                    .background(
                        RoundedRectangle(cornerRadius: 8)
                            .fill(theme.glassBackground)
                            .overlay(
                                RoundedRectangle(cornerRadius: 8)
                                    .stroke(theme.glassBorder, lineWidth: theme.cardBorderWidth)
                            )
                    )
                    .onChange(of: deepSeekAuthEnvVarInput) { _, newValue in
                        settings.deepseek.setDeepSeekAuthEnvVar(newValue)
                    }
            }

            // Token lookup order
            VStack(alignment: .leading, spacing: 4) {
                Text("密钥查找顺序")
                    .font(theme.font(size: 9, weight: .semibold))
                    .foregroundStyle(theme.textSecondary)
                    .tracking(0.5)

                Text("1. 优先读取环境变量（默认：DEEPSEEK_API_KEY）")
                    .font(theme.font(size: 10, weight: .medium))
                    .foregroundStyle(theme.textTertiary)
                Text("2. 其次使用上方手动输入的 API Key")
                    .font(theme.font(size: 10, weight: .medium))
                    .foregroundStyle(theme.textTertiary)
            }

            // Save & Test button
            if isTestingDeepSeek {
                HStack {
                    ProgressView()
                        .scaleEffect(0.7)
                    Text("正在测试连接...")
                        .font(theme.font(size: 11, weight: .medium))
                        .foregroundStyle(theme.textSecondary)
                }
            } else {
                Button {
                    Task {
                        await testDeepSeekConnection()
                    }
                } label: {
                    Text("保存并测试连接")
                        .font(theme.font(size: 11, weight: .medium))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 6)
                        .background(
                            RoundedRectangle(cornerRadius: 6)
                                .fill(theme.accentPrimary)
                        )
                }
                .buttonStyle(.plain)
            }

            if let result = deepSeekTestResult {
                Text(result)
                    .font(theme.font(size: 9, weight: .semibold))
                    .foregroundStyle(result.contains("成功") ? theme.statusHealthy : theme.statusCritical)
            }

            // Help link
            VStack(alignment: .leading, spacing: 4) {
                Text("从 DeepSeek 开放平台获取 API Key")
                    .font(theme.font(size: 9, weight: .semibold))
                    .foregroundStyle(theme.textTertiary)

                Link(destination: URL(string: "https://platform.deepseek.com/api_keys")!) {
                    HStack(spacing: 3) {
                        Text("打开 DeepSeek API Keys 页面")
                            .font(theme.font(size: 9, weight: .semibold))
                        Image(systemName: "arrow.up.right")
                            .font(.system(size: 7, weight: .bold))
                    }
                    .foregroundStyle(theme.accentPrimary)
                }
            }

            // Delete API key
            if hasStoredDeepSeekApiKey {
                Button {
                    settings.deepseek.deleteDeepSeekApiKey()
                    hasStoredDeepSeekApiKey = settings.deepseek.hasDeepSeekApiKey()
                    deepSeekApiKeyInput = ""
                    deepSeekTestResult = hasStoredDeepSeekApiKey ? "失败：AI用量 无法安全移除该 API Key。" : nil
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "trash.fill")
                            .font(.system(size: 9))
                        Text("移除 API Key")
                            .font(theme.font(size: 9, weight: .semibold))
                    }
                    .foregroundStyle(theme.statusCritical)
                }
                .buttonStyle(.plain)
            }
        }
    }

    // MARK: - Actions

    private func testDeepSeekConnection() async {
        isTestingDeepSeek = true
        deepSeekTestResult = nil
        defer { isTestingDeepSeek = false }

        settings.deepseek.setDeepSeekAuthEnvVar(deepSeekAuthEnvVarInput)
        let apiKey = deepSeekApiKeyInput.trimmingCharacters(in: .whitespacesAndNewlines)
        if !apiKey.isEmpty {
            AppLog.credentials.info("Saving DeepSeek API key for connection test")
            settings.deepseek.saveDeepSeekApiKey(apiKey)
            guard settings.deepseek.getDeepSeekApiKey() == apiKey else {
                deepSeekTestResult = "失败：AI用量 无法安全保存该 API Key。"
                return
            }
            hasStoredDeepSeekApiKey = true
            deepSeekApiKeyInput = ""
        }

        guard let provider = monitor.providers.provider(id: "deepseek") else {
            deepSeekTestResult = "失败：未注册 DeepSeek 服务商"
            return
        }

        guard await provider.isAvailable(provider.defaultAccount) else {
            deepSeekTestResult = "失败：未找到 API Key"
            return
        }

        AppLog.credentials.info("Testing DeepSeek connection via provider refresh")
        do {
            _ = try await provider.refresh(provider.defaultAccount)
            AppLog.credentials.info("DeepSeek connection test succeeded")
            deepSeekTestResult = "成功：连接验证通过"
        } catch UsageError.authenticationRequired {
            let message = "DeepSeek 拒绝了该 API Key。新生成的密钥可能需要几分钟才会生效。"
            AppLog.credentials.error("DeepSeek connection test failed: \(message)")
            deepSeekTestResult = "失败：\(message)"
        } catch {
            AppLog.credentials.error("DeepSeek connection test failed: \(error.localizedDescription)")
            deepSeekTestResult = "失败：\(error.localizedDescription)"
        }
    }
}
