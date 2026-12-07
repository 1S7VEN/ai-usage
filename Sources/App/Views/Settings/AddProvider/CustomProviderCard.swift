import AppKit
import SwiftUI
import DataSources
import Monitoring
import Providers

/// A provider someone made: *Export…* it to share (the file names its key,
/// never holds it), or *Delete* it — its definition file and saved key go, and
/// it leaves the lineup. Built-ins can only be disabled.
struct CustomProviderCard: View {
    let provider: Provider
    let monitor: QuotaMonitor
    let onDeleted: () -> Void

    @Environment(\.appTheme) private var theme
    @State private var confirming = false
    @State private var error: String?

    var body: some View {
        SettingsCard {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("自定义服务商")
                        .font(theme.font(size: 12, weight: .semibold))
                    Text("导出配置仅包含结构定义而不含密钥（密钥仍保存在钥匙串中）。删除则会移除服务商及对应密钥。")
                        .font(theme.font(size: 10, weight: .medium))
                        .foregroundStyle(theme.textTertiary)
                    if let error {
                        Text(error)
                            .font(theme.font(size: 10, weight: .semibold))
                            .foregroundStyle(theme.statusWarning)
                    }
                }
                Spacer()
                Button("导出…", action: export)
                Button("删除服务商…", role: .destructive) { confirming = true }
            }
        }
        .confirmationDialog("确定删除「\(provider.name)」吗？", isPresented: $confirming) {
            Button("删除", role: .destructive, action: delete)
        }
    }

    private func export() {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "\(provider.name).claudebar-provider.json"
        panel.allowedContentTypes = [.json]
        panel.begin { result in
            guard result == .OK, let url = panel.url else { return }
            do {
                try provider.definition.exported().write(to: url, options: .atomic)
            } catch {
                self.error = error.localizedDescription
            }
        }
    }

    private func delete() {
        do {
            try monitor.providers.remove(provider.id)
        } catch {
            self.error = error.localizedDescription
            return
        }
        onDeleted()
    }
}
