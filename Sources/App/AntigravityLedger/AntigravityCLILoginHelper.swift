import AppKit
import Darwin
import Foundation

/// Resolves the `agy` CLI executable and launches an interactive login
/// session in macOS Terminal without needing AppleEvents Automation prompts.
enum AntigravityCLILoginHelper {
    enum LoginMode {
        case signIn
        case addAccount
    }

    struct TerminalAppOption: Identifiable, Equatable, Sendable {
        let id: String
        let name: String
        let appURL: URL
    }

    static let preferredTerminalKey = "com.one7.ai-usage.preferredTerminalBundleId"

    private static let knownTerminals: [(bundleId: String, name: String, fallbackPaths: [String])] = [
        ("com.apple.Terminal", "终端 (Terminal)", ["/System/Applications/Utilities/Terminal.app"]),
        ("com.googlecode.iterm2", "iTerm2", ["/Applications/iTerm.app"]),
        ("com.mitchellh.ghostty", "Ghostty", ["/Applications/Ghostty.app"]),
        ("dev.warp.Warp-Stable", "Warp", ["/Applications/Warp.app"]),
        ("com.github.wez.wezterm", "WezTerm", ["/Applications/WezTerm.app"]),
        ("net.kovidgoyal.kitty", "Kitty", ["/Applications/kitty.app"]),
        ("org.alacritty", "Alacritty", ["/Applications/Alacritty.app"]),
    ]

    @MainActor
    static func availableTerminals() -> [TerminalAppOption] {
        let fm = FileManager.default
        var results: [TerminalAppOption] = []
        for entry in knownTerminals {
            if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: entry.bundleId) {
                results.append(TerminalAppOption(id: entry.bundleId, name: entry.name, appURL: url))
                continue
            }
            if let path = entry.fallbackPaths.first(where: { fm.fileExists(atPath: $0) }) {
                results.append(TerminalAppOption(id: entry.bundleId, name: entry.name, appURL: URL(fileURLWithPath: path)))
            }
        }
        return results
    }

    @MainActor
    static var preferredTerminal: TerminalAppOption? {
        let available = availableTerminals()
        if let saved = UserDefaults.standard.string(forKey: preferredTerminalKey),
           let matched = available.first(where: { $0.id == saved }) {
            return matched
        }
        return available.first
    }

    @MainActor
    static func setPreferredTerminal(id: String) {
        UserDefaults.standard.set(id, forKey: preferredTerminalKey)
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
    static func launchTerminalLogin(
        configuredPath: String?,
        mode: LoginMode = .signIn,
        terminalBundleId: String? = nil,
        isolatedHomeURL: URL? = nil
    ) -> Bool {
        let resolved = resolveAgyPath(configuredPath: configuredPath)
        let scriptURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("ai-usage-agy-login.command", isDirectory: false)

        let body: String
        if let resolved {
            let escaped = resolved.replacingOccurrences(of: "'", with: "'\"'\"'")
            let prelude = #"""
            printf '\e[8;36;110t' 2>/dev/null || true
            if [ -z "${HTTPS_PROXY:-}${https_proxy:-}${ALL_PROXY:-}" ] && command -v scutil >/dev/null 2>&1; then
              _proxy_info=$(scutil --proxy 2>/dev/null)
              if printf '%s\n' "$_proxy_info" | grep -q 'HTTPSEnable : 1'; then
                _host=$(printf '%s\n' "$_proxy_info" | awk '/HTTPSProxy :/{print $3; exit}')
                _port=$(printf '%s\n' "$_proxy_info" | awk '/HTTPSPort :/{print $3; exit}')
                if [ -n "$_host" ] && [ -n "$_port" ]; then
                  export HTTPS_PROXY="http://${_host}:${_port}" https_proxy="http://${_host}:${_port}"
                fi
              fi
              if printf '%s\n' "$_proxy_info" | grep -q 'HTTPEnable : 1'; then
                _host=$(printf '%s\n' "$_proxy_info" | awk '/HTTPProxy :/{print $3; exit}')
                _port=$(printf '%s\n' "$_proxy_info" | awk '/HTTPPort :/{print $3; exit}')
                if [ -n "$_host" ] && [ -n "$_port" ]; then
                  export HTTP_PROXY="http://${_host}:${_port}" http_proxy="http://${_host}:${_port}"
                  export HTTPS_PROXY="${HTTPS_PROXY:-http://${_host}:${_port}}" https_proxy="${https_proxy:-http://${_host}:${_port}}"
                fi
              fi
              if [ -z "${HTTPS_PROXY:-}" ] && printf '%s\n' "$_proxy_info" | grep -q 'SOCKSEnable : 1'; then
                _host=$(printf '%s\n' "$_proxy_info" | awk '/SOCKSProxy :/{print $3; exit}')
                _port=$(printf '%s\n' "$_proxy_info" | awk '/SOCKSPort :/{print $3; exit}')
                if [ -n "$_host" ] && [ -n "$_port" ]; then
                  export ALL_PROXY="socks5h://${_host}:${_port}" all_proxy="socks5h://${_host}:${_port}"
                fi
              fi
            fi
            """#
            switch mode {
            case .signIn:
                body = """
                #!/bin/bash
                \(prelude)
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
                let execLine: String
                let stepOneLine: String
                if let isolatedHomeURL {
                    let escapedHome = isolatedHomeURL.path.replacingOccurrences(of: "'", with: "'\"'\"'")
                    stepOneLine = "  1. 已启用独立隔离环境，不会影响 VS Code / 本机当前登录账号"
                    execLine = "HOME='\(escapedHome)' XDG_CONFIG_HOME='\(escapedHome)/.config' exec '\(escaped)'"
                } else {
                    stepOneLine = "  1. 请按 Enter 选 1. Google OAuth 登录新号"
                    execLine = "exec '\(escaped)'"
                }
                body = """
                #!/bin/bash
                \(prelude)
                echo "================================================"
                echo "  AI用量 · 添加 Antigravity 新账号到自动刷新池"
                echo "\(stepOneLine)"
                echo "  2. 请直接按 Enter 选 1. Google OAuth 登录新号"
                echo "  3. 登录成功后按 Ctrl+C 关闭窗口，AI用量 会自动入池"
                echo "================================================"
                echo ""
                \(execLine)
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
            let available = availableTerminals()
            let targetAppURL = terminalBundleId.flatMap { id in available.first(where: { $0.id == id })?.appURL }
                ?? preferredTerminal?.appURL
            if let targetAppURL {
                let config = NSWorkspace.OpenConfiguration()
                config.activates = true
                NSWorkspace.shared.open([scriptURL], withApplicationAt: targetAppURL, configuration: config) { _, error in
                    if error != nil {
                        Task { @MainActor in
                            _ = NSWorkspace.shared.open(scriptURL)
                        }
                    }
                }
                return true
            }
            return NSWorkspace.shared.open(scriptURL)
        } catch {
            return false
        }
    }
}

/// Drives `agy` inside a headless isolated PTY so OAuth login can proceed via
/// an in-app paste bar without spawning a visible terminal window.
final class AntigravityPTYAuthSession: @unchecked Sendable {
    var onAuthURL: (@Sendable (URL) -> Void)?
    var onError: (@Sendable (String) -> Void)?

    private let lock = NSLock()
    private var process: Process?
    private var masterFD: Int32 = -1
    private var isStopped = false
    private var sentSelectGoogle = false
    private var emittedURL = false
    private var emittedURLFromOpenStub = false
    private var emittedURLString: String?
    private var emittedError = false
    private var accumulatedCleanText = ""
    private var capturedURLFileURL: URL?

    private static let csiRegex = try? NSRegularExpression(pattern: #"\x1b\[[0-9;?]*[ -/]*[@-~]"#)
    private static let oscRegex = try? NSRegularExpression(pattern: #"\x1b\][^\x07\x1b]*(?:\x07|\x1b\\)"#)
    private static let escRegex = try? NSRegularExpression(pattern: #"\x1b[@-_]"#)

    func start(agyPath: String, isolatedHomeURL: URL) -> Bool {
        stop()

        var master: Int32 = -1
        var slave: Int32 = -1
        var winSize = winsize(ws_row: 40, ws_col: 200, ws_xpixel: 0, ws_ypixel: 0)
        guard openpty(&master, &slave, nil, nil, &winSize) == 0, master >= 0, slave >= 0 else {
            return false
        }

        let slaveHandle = FileHandle(fileDescriptor: slave, closeOnDealloc: false)
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: agyPath)
        proc.arguments = []
        proc.standardInput = slaveHandle
        proc.standardOutput = slaveHandle
        proc.standardError = slaveHandle

        let fm = FileManager.default
        let stubBinDir = isolatedHomeURL.appendingPathComponent("bin", isDirectory: true)
        let stubOpenURL = stubBinDir.appendingPathComponent("open", isDirectory: false)
        let capturedFile = isolatedHomeURL.appendingPathComponent("captured-oauth-url.txt", isDirectory: false)
        try? fm.removeItem(at: capturedFile)
        try? fm.createDirectory(at: stubBinDir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let stubScript = """
        #!/bin/sh
        for arg in "$@"; do
          case "$arg" in
            https://accounts.google.com/*)
              printf '%s' "$arg" > "$HOME/captured-oauth-url.txt"
              ;;
          esac
        done
        exit 0
        """ + "\n"
        try? stubScript.write(to: stubOpenURL, atomically: true, encoding: .utf8)
        try? fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: stubOpenURL.path)

        var env = ProcessInfo.processInfo.environment
        AntigravityKeychainVault.applyCLIProxyEnvironment(to: &env)
        let existingPath = env["PATH"] ?? "/usr/bin:/bin"
        env["PATH"] = "\(stubBinDir.path):\(existingPath)"
        env["HOME"] = isolatedHomeURL.path
        env["XDG_CONFIG_HOME"] = isolatedHomeURL.appendingPathComponent(".config", isDirectory: true).path
        env["TERM"] = "xterm-256color"
        proc.environment = env

        do {
            try proc.run()
        } catch {
            Darwin.close(master)
            Darwin.close(slave)
            return false
        }

        Darwin.close(slave)

        lock.lock()
        self.process = proc
        self.masterFD = master
        self.isStopped = false
        self.sentSelectGoogle = false
        self.emittedURL = false
        self.emittedURLFromOpenStub = false
        self.emittedURLString = nil
        self.emittedError = false
        self.accumulatedCleanText = ""
        self.capturedURLFileURL = capturedFile
        lock.unlock()

        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            self?.readLoop(fd: master)
        }
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            for _ in 0..<133 {
                guard let self else { return }
                let (stopped, captured) = self.checkCapturedFileState()
                if stopped { return }
                if let url = captured {
                    self.onAuthURL?(url)
                    return
                }
                Thread.sleep(forTimeInterval: 0.15)
            }
        }
        return true
    }

    func submitCode(_ rawCode: String) {
        let trimmed = rawCode.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }

        lock.lock()
        let fd = isStopped ? -1 : masterFD
        lock.unlock()
        guard fd >= 0 else { return }

        Self.writeAll(trimmed, to: fd)
        DispatchQueue.global(qos: .userInitiated).asyncAfter(deadline: .now() + .milliseconds(150)) { [weak self] in
            guard let self else { return }
            self.lock.lock()
            let stillOpen = !self.isStopped && self.masterFD == fd
            self.lock.unlock()
            if stillOpen {
                Self.writeAll("\r", to: fd)
            }
        }
    }

    func stop() {
        lock.lock()
        isStopped = true
        let fd = masterFD
        masterFD = -1
        let proc = process
        process = nil
        lock.unlock()

        if let proc, proc.isRunning {
            proc.terminate()
        }
        if fd >= 0 {
            Darwin.close(fd)
        }
    }

    deinit {
        stop()
    }

    private func checkCapturedFileState() -> (stopped: Bool, newURL: URL?) {
        lock.lock()
        if isStopped || emittedURLFromOpenStub {
            lock.unlock()
            return (true, nil)
        }
        let file = capturedURLFileURL
        let prev = emittedURLString
        lock.unlock()

        guard let file,
              let raw = try? String(contentsOf: file, encoding: .utf8) else {
            return (false, nil)
        }
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let url = URL(string: trimmed), Self.isValidOAuthURL(url) else {
            return (false, nil)
        }

        lock.lock()
        defer { lock.unlock() }
        if isStopped || emittedURLFromOpenStub {
            return (true, nil)
        }
        emittedURLFromOpenStub = true
        emittedURL = true
        emittedURLString = url.absoluteString
        return (false, prev == url.absoluteString ? nil : url)
    }

    private func readLoop(fd: Int32) {
        var buffer = [UInt8](repeating: 0, count: 4096)
        while true {
            let count = Darwin.read(fd, &buffer, buffer.count)
            if count <= 0 {
                break
            }
            let chunk = String(decoding: buffer[..<count], as: UTF8.self)
            handleOutputChunk(chunk, fd: fd)
        }
    }

    private func handleOutputChunk(_ chunk: String, fd: Int32) {
        let cleaned = Self.stripANSI(chunk)
        guard !cleaned.isEmpty else { return }

        var shouldSelectGoogle = false
        var parsedURL: URL?
        var parsedError: String?

        lock.lock()
        guard !isStopped, masterFD == fd else {
            lock.unlock()
            return
        }
        accumulatedCleanText += cleaned
        if accumulatedCleanText.count > 24_000 {
            accumulatedCleanText = String(accumulatedCleanText.suffix(16_000))
        }
        let fullText = accumulatedCleanText

        if !sentSelectGoogle,
           fullText.contains("Continue with Google") || fullText.contains("Select login method") {
            sentSelectGoogle = true
            shouldSelectGoogle = true
        }

        if !emittedURLFromOpenStub, let capturedFile = capturedURLFileURL,
           let raw = try? String(contentsOf: capturedFile, encoding: .utf8) {
            let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            if let url = URL(string: trimmed), Self.isValidOAuthURL(url) {
                emittedURLFromOpenStub = true
                if emittedURLString != url.absoluteString {
                    emittedURL = true
                    emittedURLString = url.absoluteString
                    parsedURL = url
                }
            }
        }

        if !emittedURL, let url = Self.extractOAuthURL(from: fullText) {
            emittedURL = true
            emittedURLString = url.absoluteString
            parsedURL = url
        }

        if !emittedError, let errorText = Self.extractErrorMessage(from: fullText) {
            emittedError = true
            parsedError = errorText
        }
        lock.unlock()

        if shouldSelectGoogle {
            DispatchQueue.global(qos: .userInitiated).asyncAfter(deadline: .now() + .milliseconds(120)) { [weak self] in
                guard let self else { return }
                self.lock.lock()
                let stillOpen = !self.isStopped && self.masterFD == fd
                self.lock.unlock()
                if stillOpen {
                    Self.writeAll("\r", to: fd)
                }
            }
        }

        if let parsedURL {
            onAuthURL?(parsedURL)
        }
        if let parsedError {
            onError?(parsedError)
        }
    }

    private static func writeAll(_ string: String, to fd: Int32) {
        let bytes = Array(string.utf8)
        bytes.withUnsafeBytes { rawBuffer in
            guard let base = rawBuffer.baseAddress else { return }
            var offset = 0
            while offset < bytes.count {
                let written = Darwin.write(fd, base.advanced(by: offset), bytes.count - offset)
                if written <= 0 { break }
                offset += written
            }
        }
    }

    private static func stripANSI(_ input: String) -> String {
        var text = input
        for regex in [oscRegex, csiRegex, escRegex].compactMap({ $0 }) {
            text = regex.stringByReplacingMatches(in: text, range: NSRange(text.startIndex..., in: text), withTemplate: "")
        }
        return text
    }

    static func isValidOAuthURL(_ url: URL) -> Bool {
        guard url.scheme == "https",
              url.host == "accounts.google.com",
              url.path.hasPrefix("/o/oauth2/"),
              let components = URLComponents(url: url, resolvingAgainstBaseURL: false),
              let items = components.queryItems else {
            return false
        }
        var seen = Set<String>()
        for item in items {
            if !seen.insert(item.name).inserted {
                return false
            }
        }
        return seen.contains("client_id")
            && seen.contains("scope")
            && seen.contains("state")
            && seen.contains("redirect_uri")
    }

    static func extractOAuthURL(from text: String) -> URL? {
        let prefix = "https://accounts.google.com/o/oauth2/auth?"
        let endMarker = text.range(of: "Copy and paste")
            ?? text.range(of: "Click here to authenticate")
        guard let endRange = endMarker else { return nil }
        let beforeMarker = text[..<endRange.lowerBound]
        guard let startRange = beforeMarker.range(of: prefix, options: .backwards) else { return nil }
        let rawSegment = String(beforeMarker[startRange.lowerBound...])
        let compact = rawSegment.components(separatedBy: .whitespacesAndNewlines).joined()
        guard let url = URL(string: compact), isValidOAuthURL(url) else { return nil }
        return url
    }

    private static func extractErrorMessage(from text: String) -> String? {
        guard let startRange = text.range(of: "Got an error:") else { return nil }
        let tail = text[startRange.upperBound...]
        guard let endRange = tail.range(of: "Press any key") ?? tail.range(of: "\n\n") else { return nil }
        let raw = String(tail[..<endRange.lowerBound])
        let collapsed = raw
            .components(separatedBy: .whitespacesAndNewlines)
            .filter { !$0.isEmpty }
            .joined(separator: " ")
        return collapsed.isEmpty ? "授权失败，请重试" : collapsed
    }
}
