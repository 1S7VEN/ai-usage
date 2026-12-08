import Foundation

/// Serializes access to macOS Keychain for the single `agy` CLI slot
/// (`service: "gemini", account: "antigravity"`) and `AI用量`'s persistent
/// multi-account vault (`service: "com.one7.ai-usage.antigravity-vault"`).
/// Uses `/usr/bin/security` via stdin `-X <hex>` so tokens never appear in argv or logs.
public actor AntigravityKeychainVault {
    public static let shared = AntigravityKeychainVault()

    public static let agyService = "gemini"
    public static let agyAccount = "antigravity"
    public static let vaultService = "com.one7.ai-usage.antigravity-vault"

    public init() {}

    // MARK: - Active agy CLI slot

    public func readActiveAgyCredential() -> String? {
        readGenericPassword(service: Self.agyService, account: Self.agyAccount)
    }

    @discardableResult
    public func writeActiveAgyCredential(_ raw: String, trustedAgyPath: String? = nil) -> Bool {
        var trusted: [String] = ["/usr/bin/security"]
        if let trustedAgyPath, !trustedAgyPath.isEmpty {
            let resolved = URL(fileURLWithPath: trustedAgyPath).resolvingSymlinksInPath().path
            if !trusted.contains(resolved) { trusted.append(resolved) }
            if !trusted.contains(trustedAgyPath) { trusted.append(trustedAgyPath) }
        }
        return writeGenericPassword(
            raw,
            service: Self.agyService,
            account: Self.agyAccount,
            trustedApplications: trusted
        )
    }

    public func clearActiveAgyCredential() {
        deleteGenericPassword(service: Self.agyService, account: Self.agyAccount)
    }

    // MARK: - Persistent per-email vault

    @discardableResult
    public func saveVaultCredential(_ raw: String, forEmail email: String) -> Bool {
        let key = email.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !key.isEmpty, !raw.isEmpty else { return false }
        return writeGenericPassword(
            raw,
            service: Self.vaultService,
            account: key,
            trustedApplications: ["/usr/bin/security"]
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

    /// Silently swaps a vaulted account's credential into `gemini/antigravity`,
    /// invokes headless `agy models` to refresh the OAuth token via its `refresh_token`,
    /// saves the renewed credential back to the vault, and restores the user's previous active slot.
    public func renewVaultCredential(forEmail email: String, agyPath: String) async -> String? {
        guard let targetBlob = readVaultCredential(forEmail: email),
              FileManager.default.isExecutableFile(atPath: agyPath) else {
            return nil
        }

        let originalActive = readActiveAgyCredential()
        defer {
            if let originalActive, !originalActive.isEmpty {
                _ = writeActiveAgyCredential(originalActive, trustedAgyPath: agyPath)
            } else {
                clearActiveAgyCredential()
            }
        }

        guard writeActiveAgyCredential(targetBlob, trustedAgyPath: agyPath) else {
            return nil
        }

        let exitCode = await runHeadlessCLI(path: agyPath, args: ["models"], timeoutSeconds: 25)
        guard exitCode == 0, let renewed = readActiveAgyCredential(), !renewed.isEmpty else {
            return nil
        }

        // Verify the renewed blob didn't accidentally pick up someone else's email.
        if let renewedEmail = Self.extractEmail(from: renewed),
           renewedEmail.caseInsensitiveCompare(email) != .orderedSame {
            return nil
        }

        _ = saveVaultCredential(renewed, forEmail: email)
        return renewed
    }

    // MARK: - Low-level /usr/bin/security helpers

    private func readGenericPassword(service: String, account: String) -> String? {
        let (status, stdout, _) = runSecurity(["find-generic-password", "-s", service, "-a", account, "-w"])
        guard status == 0 else { return nil }
        let trimmed = stdout.trimmingCharacters(in: .newlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    private func writeGenericPassword(
        _ value: String,
        service: String,
        account: String,
        trustedApplications: [String]
    ) -> Bool {
        let hex = Data(value.utf8).map { String(format: "%02x", $0) }.joined()
        let escService = escapeInteractiveArg(service)
        let escAccount = escapeInteractiveArg(account)
        let trustFlags = trustedApplications
            .map { "-T \"\(escapeInteractiveArg($0))\"" }
            .joined(separator: " ")
        let command = "add-generic-password -U -s \"\(escService)\" -a \"\(escAccount)\" \(trustFlags) -X \(hex)\n"
        let (status, _, stderr) = runSecurity(["-i"], stdin: command)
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

    private func runSecurity(_ arguments: [String], stdin: String? = nil) -> (status: Int32, stdout: String, stderr: String) {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/security")
        process.arguments = arguments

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

    private func runHeadlessCLI(path: String, args: [String], timeoutSeconds: Int) async -> Int32 {
        await withCheckedContinuation { continuation in
            let process = Process()
            process.executableURL = URL(fileURLWithPath: path)
            process.arguments = args
            process.standardOutput = FileHandle.nullDevice
            process.standardError = FileHandle.nullDevice
            process.standardInput = FileHandle.nullDevice

            let once = OnceFlag()
            let finish: @Sendable (Int32) -> Void = { code in
                if once.consume() {
                    continuation.resume(returning: code)
                }
            }

            process.terminationHandler = { proc in
                finish(proc.terminationStatus)
            }

            do {
                try process.run()
            } catch {
                finish(-1)
                return
            }

            DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + .seconds(timeoutSeconds)) {
                if process.isRunning {
                    process.terminate()
                }
                finish(-1)
            }
        }
    }

    // MARK: - Payload Parsers (Pure, Non-Secret Return Values)

    public nonisolated static func decodeGoKeyringPayload(_ raw: String) -> [String: Any]? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }

        let jsonData: Data?
        let prefix = "go-keyring-base64:"
        if trimmed.hasPrefix(prefix) {
            let encoded = String(trimmed.dropFirst(prefix.count))
            jsonData = Data(base64Encoded: encoded)
        } else if trimmed.hasPrefix("{") {
            jsonData = trimmed.data(using: .utf8)
        } else {
            jsonData = nil
        }

        guard let data = jsonData,
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return nil
        }
        return obj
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
