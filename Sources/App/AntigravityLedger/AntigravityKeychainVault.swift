import CFNetwork
import Foundation
import Security

/// Serializes access to macOS Keychain for the single `agy` CLI slot
/// (`service: "gemini", account: "antigravity"`) and `AI用量`'s persistent
/// multi-account vault (`service: "com.one7.ai-usage.antigravity-vault"`).
/// Uses `/usr/bin/security` via stdin `-X <hex>` so tokens never appear in argv or logs.
public actor AntigravityKeychainVault {
    public static let shared = AntigravityKeychainVault()

    public static let agyService = "gemini"
    public static let agyAccount = "antigravity"
    public static let agyUnifiedAccount = "antigravity-unified"
    public static let vaultService = "com.one7.ai-usage.antigravity-vault"

    public static var agyTokenFileURL: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent(".gemini", isDirectory: true)
            .appendingPathComponent("antigravity-cli", isDirectory: true)
            .appendingPathComponent("antigravity-oauth-token", isDirectory: false)
    }

    public init() {}

    // MARK: - Active agy CLI slot

    /// Reads only the active email from `~/.gemini/antigravity-cli/antigravity-oauth-token`
    /// without touching macOS Keychain (zero latency, zero prompts).
    public nonisolated static func readActiveTokenFileEmail() -> String? {
        guard let fileData = try? String(contentsOf: Self.agyTokenFileURL, encoding: .utf8) else {
            return nil
        }
        let trimmed = fileData.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        return Self.extractEmail(from: trimmed)
    }

    /// Returns the email of the currently active `agy` CLI credential, checking
    /// Keychain (`gemini/antigravity-unified`) first to match `agy` keyringAuth,
    /// then the oauth token file, then the legacy Keychain slot.
    public func readActiveAgyEmail() -> String? {
        guard let raw = readActiveAgyCredential() else { return nil }
        return Self.extractEmail(from: raw)
    }

    public func readActiveAgyCredential(matchingEmail: String? = nil) -> String? {
        var candidates: [String] = []
        if let unified = readGenericPassword(service: Self.agyService, account: Self.agyUnifiedAccount) {
            let trimmed = unified.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty {
                candidates.append(trimmed)
            }
        }
        if let fileData = try? String(contentsOf: Self.agyTokenFileURL, encoding: .utf8) {
            let trimmed = fileData.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty {
                candidates.append(trimmed)
            }
        }
        if let legacy = readGenericPassword(service: Self.agyService, account: Self.agyAccount) {
            let trimmed = legacy.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty {
                candidates.append(trimmed)
            }
        }

        if let target = matchingEmail?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(),
           !target.isEmpty {
            return candidates.first {
                Self.extractAccessToken(from: $0) != nil
                    && Self.extractEmail(from: $0)?.lowercased() == target
            }
        }
        return candidates.first { Self.extractAccessToken(from: $0) != nil } ?? candidates.first
    }

    @discardableResult
    public func writeActiveAgyCredential(_ raw: String, trustedAgyPath: String? = nil) -> Bool {
        let cliDir = Self.agyTokenFileURL.deletingLastPathComponent()
        if FileManager.default.fileExists(atPath: cliDir.path) {
            let jsonContent = Self.unwrapToJSONString(raw) ?? raw
            if let existing = try? String(contentsOf: Self.agyTokenFileURL, encoding: .utf8),
               existing == jsonContent {
                return true
            }
            do {
                try jsonContent.write(to: Self.agyTokenFileURL, atomically: true, encoding: .utf8)
                try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: Self.agyTokenFileURL.path)
                return true
            } catch {
                return false
            }
        }
        if readActiveAgyCredential() == raw { return true }
        return writeGenericPassword(
            raw,
            service: Self.agyService,
            account: Self.agyAccount
        )
    }

    public func clearActiveAgyCredential() {
        try? FileManager.default.removeItem(at: Self.agyTokenFileURL)
        deleteGenericPassword(service: Self.agyService, account: Self.agyAccount)
    }

    // MARK: - Persistent per-email vault

    @discardableResult
    public func saveVaultCredential(_ raw: String, forEmail email: String) -> Bool {
        let key = email.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !key.isEmpty, !raw.isEmpty else { return false }
        if readVaultCredential(forEmail: key) == raw { return true }
        return writeGenericPassword(
            raw,
            service: Self.vaultService,
            account: key
        )
    }

    public func readVaultCredential(forEmail email: String) -> String? {
        let key = email.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !key.isEmpty else { return nil }
        return readGenericPassword(service: Self.vaultService, account: key)
    }

    public func deleteVaultCredential(forEmail email: String) {
        let key = email.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !key.isEmpty else { return }
        deleteGenericPassword(service: Self.vaultService, account: key)
    }

    public func hasVaultCredential(forEmail email: String) -> Bool {
        let key = email.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !key.isEmpty else { return false }
        let (status, _, _) = runSecurity(["find-generic-password", "-s", Self.vaultService, "-a", key])
        return status == 0
    }

    public func listVaultedEmails() -> [String] {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: Self.vaultService,
            kSecReturnAttributes as String: true,
            kSecReturnData as String: false,
            kSecMatchLimit as String: kSecMatchLimitAll,
        ]
        var result: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        guard status == errSecSuccess, let items = result as? [[String: Any]] else {
            return []
        }
        var seen = Set<String>()
        for item in items {
            if let account = item[kSecAttrAccount as String] as? String {
                let normalized = account.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
                if normalized.contains("@") {
                    seen.insert(normalized)
                }
            }
        }
        return seen.sorted()
    }

    /// Renews a vaulted account's OAuth credential inside an isolated temporary HOME
    /// directory (`HOME=<temp> agy models`), then saves the renewed credential back
    /// to the vault without ever touching the user's active global Antigravity login.
    public func renewVaultCredential(forEmail email: String, agyPath: String) async -> String? {
        let result = await runIsolatedVaultCLI(forEmail: email, agyPath: agyPath, args: ["models"], captureOutput: false)
        return result.exitCode == 0 ? result.renewedCredential : nil
    }

    /// Queries real quotas via `agy usage --json` inside an isolated temporary HOME
    /// directory (with a seeded oauth token file and an empty disposable Keychain)
    /// so unified OAuth credentials work without touching the user's active login.
    public func fetchQuotaViaIsolatedCLI(forEmail email: String, agyPath: String) async -> Data? {
        let result = await runIsolatedVaultCLI(forEmail: email, agyPath: agyPath, args: ["usage", "--json"], captureOutput: true)
        guard result.exitCode == 0, !result.stdout.isEmpty else {
            return nil
        }
        return result.stdout
    }

    private func runIsolatedVaultCLI(
        forEmail email: String,
        agyPath: String,
        args: [String],
        captureOutput: Bool
    ) async -> (exitCode: Int32, stdout: Data, renewedCredential: String?) {
        let fm = FileManager.default
        guard let targetBlob = readVaultCredential(forEmail: email),
              fm.isExecutableFile(atPath: agyPath) else {
            return (-1, Data(), nil)
        }

        let tempHome = fm.temporaryDirectory
            .appendingPathComponent("ai-usage-agy-cli-\(UUID().uuidString)", isDirectory: true)
        let cliDir = tempHome
            .appendingPathComponent(".gemini", isDirectory: true)
            .appendingPathComponent("antigravity-cli", isDirectory: true)
        let tempTokenURL = cliDir.appendingPathComponent("antigravity-oauth-token", isDirectory: false)
        let xdgConfigURL = tempHome.appendingPathComponent(".config", isDirectory: true)

        defer {
            try? fm.removeItem(at: tempHome)
        }

        do {
            try fm.createDirectory(at: cliDir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            try fm.createDirectory(at: xdgConfigURL, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            let jsonContent = Self.unwrapToJSONString(targetBlob) ?? targetBlob
            try jsonContent.write(to: tempTokenURL, atomically: true, encoding: .utf8)
            try fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: tempTokenURL.path)
        } catch {
            return (-1, Data(), nil)
        }

        prepareIsolatedKeychain(in: tempHome)

        let homeEnv = [
            "HOME": tempHome.path,
            "XDG_CONFIG_HOME": xdgConfigURL.path,
        ]
        let cliResult: (exitCode: Int32, stdout: Data)
        if captureOutput {
            cliResult = await runHeadlessCLIWithOutput(
                path: agyPath,
                args: args,
                timeoutSeconds: 25,
                environmentOverrides: homeEnv
            )
        } else {
            let code = await runHeadlessCLI(
                path: agyPath,
                args: args,
                timeoutSeconds: 25,
                environmentOverrides: homeEnv
            )
            cliResult = (code, Data())
        }
        guard cliResult.exitCode == 0 else {
            return (cliResult.exitCode, cliResult.stdout, nil)
        }

        guard let renewed = readIsolatedCredential(in: tempHome), !renewed.isEmpty else {
            return (cliResult.exitCode, cliResult.stdout, nil)
        }

        // Verify the credential didn't accidentally pick up someone else's email.
        if let renewedEmail = Self.extractEmail(from: renewed),
           renewedEmail.caseInsensitiveCompare(email) != .orderedSame {
            return (cliResult.exitCode, cliResult.stdout, nil)
        }

        if let newToken = Self.extractAccessToken(from: renewed),
           newToken != Self.extractAccessToken(from: targetBlob) {
            _ = saveVaultCredential(renewed, forEmail: email)
        }
        return (cliResult.exitCode, cliResult.stdout, renewed)
    }

    /// Reads the OAuth credential from an isolated temporary `HOME`, checking both
    /// `gemini/antigravity-unified` & `gemini/antigravity` in the isolated `login.keychain-db`
    /// first, then falling back to the CLI token file.
    public func readIsolatedCredential(in tempHome: URL) -> String? {
        let kcPath = tempHome.appendingPathComponent("Library/Keychains/login.keychain-db", isDirectory: false).path
        let env = ["HOME": tempHome.path]
        for account in [Self.agyUnifiedAccount, Self.agyAccount] {
            if let value = readGenericPassword(
                service: Self.agyService,
                account: account,
                keychainPath: kcPath,
                environmentOverrides: env
            ) {
                return value
            }
        }

        let tokenFileURL = tempHome
            .appendingPathComponent(".gemini", isDirectory: true)
            .appendingPathComponent("antigravity-cli", isDirectory: true)
            .appendingPathComponent("antigravity-oauth-token", isDirectory: false)
        if let fileData = try? String(contentsOf: tokenFileURL, encoding: .utf8) {
            let trimmed = fileData.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty {
                return trimmed
            }
        }
        return nil
    }

    /// Creates and sets a disposable unlocked `login.keychain-db` inside an isolated
    /// temporary `HOME` directory so `Security.framework` / `agy` never prompts with
    /// "找不到用于储存 ... 的钥匙串" and never touches the user's real Keychain.
    public func prepareIsolatedKeychain(in tempHome: URL) {
        let fm = FileManager.default
        let keychainsDir = tempHome.appendingPathComponent("Library/Keychains", isDirectory: true)
        let prefsDir = tempHome.appendingPathComponent("Library/Preferences", isDirectory: true)
        try? fm.createDirectory(at: keychainsDir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        try? fm.createDirectory(at: prefsDir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])

        let kcPath = keychainsDir.appendingPathComponent("login.keychain-db", isDirectory: false).path
        let env = ["HOME": tempHome.path]
        _ = runSecurity(["create-keychain", "-p", "aiusage", kcPath], environmentOverrides: env)
        _ = runSecurity(["list-keychains", "-d", "user", "-s", kcPath], environmentOverrides: env)
        _ = runSecurity(["default-keychain", "-d", "user", "-s", kcPath], environmentOverrides: env)
    }

    // MARK: - Low-level /usr/bin/security helpers

    private func readGenericPassword(
        service: String,
        account: String,
        keychainPath: String? = nil,
        environmentOverrides: [String: String] = [:]
    ) -> String? {
        var args = ["find-generic-password", "-s", service, "-a", account, "-w"]
        if let keychainPath {
            args.append(keychainPath)
        }
        let (status, stdout, _) = runSecurity(args, environmentOverrides: environmentOverrides)
        guard status == 0 else { return nil }
        let trimmed = stdout.trimmingCharacters(in: .newlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    private func writeGenericPassword(
        _ value: String,
        service: String,
        account: String,
        keychainPath: String? = nil,
        environmentOverrides: [String: String] = [:]
    ) -> Bool {
        let hex = Data(value.utf8).map { String(format: "%02x", $0) }.joined()
        let escService = escapeInteractiveArg(service)
        let escAccount = escapeInteractiveArg(account)
        let keychainArg = keychainPath.map { " \"\(escapeInteractiveArg($0))\"" } ?? ""
        let command = "add-generic-password -U -s \"\(escService)\" -a \"\(escAccount)\" -X \(hex)\(keychainArg)\n"
        let (status, _, stderr) = runSecurity(["-i"], stdin: command, environmentOverrides: environmentOverrides)
        return status == 0 && !stderr.contains("security:")
    }

    private func deleteGenericPassword(service: String, account: String) {
        _ = runSecurity(["delete-generic-password", "-s", service, "-a", account])
    }

    private func escapeInteractiveArg(_ value: String) -> String {
        value
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
    }

    private func runSecurity(
        _ arguments: [String],
        stdin: String? = nil,
        environmentOverrides: [String: String] = [:]
    ) -> (status: Int32, stdout: String, stderr: String) {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/security")
        process.arguments = arguments
        if !environmentOverrides.isEmpty {
            var env = ProcessInfo.processInfo.environment
            for (key, value) in environmentOverrides {
                env[key] = value
            }
            process.environment = env
        }

        let stdoutPipe = Pipe()
        let stderrPipe = Pipe()
        process.standardOutput = stdoutPipe
        process.standardError = stderrPipe

        if let stdin {
            let stdinPipe = Pipe()
            process.standardInput = stdinPipe
            do {
                try process.run()
            } catch {
                return (-1, "", error.localizedDescription)
            }
            if let data = stdin.data(using: .utf8) {
                stdinPipe.fileHandleForWriting.write(data)
            }
            try? stdinPipe.fileHandleForWriting.close()
        } else {
            do {
                try process.run()
            } catch {
                return (-1, "", error.localizedDescription)
            }
        }

        let outData = stdoutPipe.fileHandleForReading.readDataToEndOfFile()
        let errData = stderrPipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()

        let stdout = String(data: outData, encoding: .utf8) ?? ""
        let stderr = String(data: errData, encoding: .utf8) ?? ""
        return (process.terminationStatus, stdout, stderr)
    }

    private final class OnceFlag: @unchecked Sendable {
        private let lock = NSLock()
        private var consumed = false

        func consume() -> Bool {
            lock.lock()
            defer { lock.unlock() }
            if consumed { return false }
            consumed = true
            return true
        }
    }

    private final class LockedDataBox: @unchecked Sendable {
        private let lock = NSLock()
        private var data = Data()

        func append(_ chunk: Data) {
            guard !chunk.isEmpty else { return }
            lock.lock()
            data.append(chunk)
            lock.unlock()
        }

        func snapshot() -> Data {
            lock.lock()
            defer { lock.unlock() }
            return data
        }
    }

    public nonisolated static func systemProxyEnvironment() -> [String: String] {
        guard let settings = CFNetworkCopySystemProxySettings()?.takeRetainedValue() as? [String: Any] else {
            return [:]
        }
        var env: [String: String] = [:]

        if (settings[kCFNetworkProxiesHTTPSEnable as String] as? NSNumber)?.intValue == 1,
           let host = settings[kCFNetworkProxiesHTTPSProxy as String] as? String, !host.isEmpty,
           let port = (settings[kCFNetworkProxiesHTTPSPort as String] as? NSNumber)?.intValue {
            let url = "http://\(host):\(port)"
            env["HTTPS_PROXY"] = url
            env["https_proxy"] = url
        }

        if (settings[kCFNetworkProxiesHTTPEnable as String] as? NSNumber)?.intValue == 1,
           let host = settings[kCFNetworkProxiesHTTPProxy as String] as? String, !host.isEmpty,
           let port = (settings[kCFNetworkProxiesHTTPPort as String] as? NSNumber)?.intValue {
            let url = "http://\(host):\(port)"
            env["HTTP_PROXY"] = url
            env["http_proxy"] = url
            if env["HTTPS_PROXY"] == nil {
                env["HTTPS_PROXY"] = url
                env["https_proxy"] = url
            }
        }

        if env["HTTPS_PROXY"] == nil,
           (settings[kCFNetworkProxiesSOCKSEnable as String] as? NSNumber)?.intValue == 1,
           let host = settings[kCFNetworkProxiesSOCKSProxy as String] as? String, !host.isEmpty,
           let port = (settings[kCFNetworkProxiesSOCKSPort as String] as? NSNumber)?.intValue {
            let url = "socks5h://\(host):\(port)"
            env["ALL_PROXY"] = url
            env["all_proxy"] = url
        }

        return env
    }

    /// Ensures `env` inherits macOS System Proxy settings (when no proxy env var is already set)
    /// and disables Go HTTP/2 + post-quantum ML-KEM ClientHello (`GODEBUG=http2client=0,tlsmlkem=0`)
    /// so `agy` OAuth and renewal requests do not hit `EOF` over local proxy relays.
    public nonisolated static func applyCLIProxyEnvironment(to env: inout [String: String]) {
        let existingProxyKeys = ["HTTP_PROXY", "HTTPS_PROXY", "ALL_PROXY", "http_proxy", "https_proxy", "all_proxy"]
        let hasExplicitProxy = existingProxyKeys.contains { !(env[$0]?.isEmpty ?? true) }
        if !hasExplicitProxy {
            for (key, value) in systemProxyEnvironment() {
                env[key] = value
            }
        }

        var parts = (env["GODEBUG"] ?? "")
            .split(separator: ",")
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        for flag in ["http2client=0", "tlsmlkem=0"] where !parts.contains(flag) {
            parts.append(flag)
        }
        env["GODEBUG"] = parts.joined(separator: ",")
    }

    private func runHeadlessCLI(
        path: String,
        args: [String],
        timeoutSeconds: Int,
        environmentOverrides: [String: String] = [:]
    ) async -> Int32 {
        let result = await runHeadlessCLIWithOutput(
            path: path,
            args: args,
            timeoutSeconds: timeoutSeconds,
            environmentOverrides: environmentOverrides,
            captureStdout: false
        )
        return result.exitCode
    }

    private func runHeadlessCLIWithOutput(
        path: String,
        args: [String],
        timeoutSeconds: Int,
        environmentOverrides: [String: String] = [:],
        captureStdout: Bool = true
    ) async -> (exitCode: Int32, stdout: Data) {
        await withCheckedContinuation { continuation in
            let process = Process()
            process.executableURL = URL(fileURLWithPath: path)
            process.arguments = args
            var env = ProcessInfo.processInfo.environment
            Self.applyCLIProxyEnvironment(to: &env)
            for (key, value) in environmentOverrides {
                env[key] = value
            }
            process.environment = env
            process.standardError = FileHandle.nullDevice
            process.standardInput = FileHandle.nullDevice

            let stdoutPipe = captureStdout ? Pipe() : nil
            let outputBox = LockedDataBox()
            if let stdoutPipe {
                process.standardOutput = stdoutPipe
                stdoutPipe.fileHandleForReading.readabilityHandler = { handle in
                    let chunk = handle.availableData
                    if chunk.isEmpty {
                        handle.readabilityHandler = nil
                    } else {
                        outputBox.append(chunk)
                    }
                }
            } else {
                process.standardOutput = FileHandle.nullDevice
            }

            let once = OnceFlag()
            let finish: @Sendable (Int32, Data) -> Void = { code, data in
                if once.consume() {
                    continuation.resume(returning: (code, data))
                }
            }

            process.terminationHandler = { proc in
                if let handle = stdoutPipe?.fileHandleForReading {
                    handle.readabilityHandler = nil
                    let tail = handle.readDataToEndOfFile()
                    outputBox.append(tail)
                }
                finish(proc.terminationStatus, outputBox.snapshot())
            }

            do {
                try process.run()
            } catch {
                stdoutPipe?.fileHandleForReading.readabilityHandler = nil
                finish(-1, Data())
                return
            }

            DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + .seconds(timeoutSeconds)) {
                if process.isRunning {
                    process.terminate()
                }
                stdoutPipe?.fileHandleForReading.readabilityHandler = nil
                finish(-1, Data())
            }
        }
    }

    // MARK: - Payload Parsers (Pure, Non-Secret Return Values)

    public nonisolated static func unwrapToJSONString(_ raw: String) -> String? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }

        let prefix = "go-keyring-base64:"
        if trimmed.hasPrefix(prefix) {
            let encoded = String(trimmed.dropFirst(prefix.count))
            guard let data = Data(base64Encoded: encoded) else { return nil }
            return String(data: data, encoding: .utf8)
        } else if trimmed.hasPrefix("{") {
            return trimmed
        }
        return nil
    }

    public nonisolated static func decodeGoKeyringPayload(_ raw: String) -> [String: Any]? {
        guard let jsonString = unwrapToJSONString(raw),
              let data = jsonString.data(using: .utf8),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return nil
        }
        return obj
    }

    public nonisolated static func isUnifiedCredential(_ raw: String) -> Bool {
        (decodeGoKeyringPayload(raw)?["unified"] as? Bool) == true
    }

    public nonisolated static func extractPlanBadge(from raw: String) -> String? {
        guard let json = decodeGoKeyringPayload(raw) else { return nil }
        for key in ["tier_display_name", "plan_name", "tier_name"] {
            if let value = json[key] as? String {
                let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
                if !trimmed.isEmpty {
                    return trimmed.uppercased()
                }
            }
        }
        return nil
    }

    public nonisolated static func extractAccessToken(from raw: String) -> String? {
        guard let json = decodeGoKeyringPayload(raw) else { return nil }
        if let tokenDict = json["token"] as? [String: Any],
           let tok = tokenDict["access_token"] as? String,
           !tok.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return tok
        }
        if let tok = json["access_token"] as? String,
           !tok.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return tok
        }
        return nil
    }

    public nonisolated static func extractEmail(from raw: String) -> String? {
        guard let json = decodeGoKeyringPayload(raw) else { return nil }

        let directCandidates: [String?] = [
            json["id_token_email"] as? String,
            json["email"] as? String,
            (json["user"] as? [String: Any])?["email"] as? String,
        ]
        for candidate in directCandidates {
            if let email = normalizeEmail(candidate) {
                return email
            }
        }

        let jwtCandidates: [String?] = [
            (json["token"] as? [String: Any])?["id_token"] as? String,
            json["id_token"] as? String,
        ]
        for jwt in jwtCandidates {
            if let jwt, let email = emailFromJWT(jwt) {
                return email
            }
        }
        return nil
    }

    private nonisolated static func normalizeEmail(_ value: String?) -> String? {
        guard let value else { return nil }
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.contains("@") ? trimmed : nil
    }

    private nonisolated static func emailFromJWT(_ jwt: String) -> String? {
        let parts = jwt.split(separator: ".")
        guard parts.count >= 2 else { return nil }
        var base64 = String(parts[1])
            .replacingOccurrences(of: "-", with: "+")
            .replacingOccurrences(of: "_", with: "/")
        let remainder = base64.count % 4
        if remainder > 0 {
            base64 += String(repeating: "=", count: 4 - remainder)
        }
        guard let data = Data(base64Encoded: base64),
              let claims = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return nil
        }
        return normalizeEmail(claims["email"] as? String)
    }
}
