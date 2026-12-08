import AppKit
import Foundation

/// Resolves the `agy` CLI executable and launches an interactive login
/// session in macOS Terminal without needing AppleEvents Automation prompts.
enum AntigravityCLILoginHelper {
    enum LoginMode {
        case signIn
        case addAccount
    }

    static func resolveAgyPath(configuredPath: String?) -> String? {
        let fm = FileManager.default
        let home = fm.homeDirectoryForCurrentUser.path
        var candidates: [String] = []
        if let configuredPath {
            let trimmed = configuredPath.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty {
                candidates.append((trimmed as NSString).expandingTildeInPath)
            }
        }
        candidates.append(contentsOf: [
            "\(home)/.local/bin/agy",
            "\(home)/.gemini/bin/agy",
            "/opt/homebrew/bin/agy",
            "/usr/local/bin/agy",
        ])
        return candidates.first { fm.isExecutableFile(atPath: $0) }
    }

    @discardableResult
    @MainActor
    static func launchTerminalLogin(configuredPath: String?, mode: LoginMode = .signIn) -> Bool {
        let resolved = resolveAgyPath(configuredPath: configuredPath)
        let scriptURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("ai-usage-agy-login.command", isDirectory: false)

        let body: String
        if let resolved {
            let escaped = resolved.replacingOccurrences(of: "'", with: "'\"'\"'")
            switch mode {
            case .signIn:
                body = """
                #!/bin/bash
                echo "================================================"
                echo "  AI用量 · Antigravity (agy) 登录向导"
                echo "  1. 请在自动弹出的浏览器窗口中登录目标 Google 账号"
                echo "  2. 登录成功后可直接按 Ctrl+C 关闭此窗口"
                echo "  3. AI用量 弹窗将自动刷新并记录当前账号余量"
                echo "================================================"
                echo ""
                exec '\(escaped)'
                """
            case .addAccount:
                body = """
                #!/bin/bash
                echo "================================================"
                echo "  AI用量 · 添加 Antigravity 新账号到自动刷新池"
                echo "  1. 已自动暂存原账号凭据（不会丢失）"
                echo "  2. 请直接按 Enter 选 1. Google OAuth 登录新号"
                echo "  3. 登录成功后按 Ctrl+C 关闭窗口，AI用量 会自动入池"
                echo "================================================"
                echo ""
                exec '\(escaped)'
                """
            }
        } else {
            body = """
            #!/bin/bash
            echo "未找到 agy CLI 可执行文件。"
            echo "请确认已安装 ~/.local/bin/agy，或在 AI用量 设置 -> Antigravity 中指定 agy 路径。"
            echo ""
            read -n 1 -s -r -p "按任意键关闭..."
            """
        }

        do {
            try body.write(to: scriptURL, atomically: true, encoding: .utf8)
            try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: scriptURL.path)
            return NSWorkspace.shared.open(scriptURL)
        } catch {
            return false
        }
    }
}
