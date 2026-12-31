import AppKit
import Diagnostics
import Foundation
import Observation
import Quotas

/// Coordinates multi-account binding (`com.one7.ai-usage.antigravity-vault`)
/// and on-demand sequential quota refresh via the official `agy usage --json` CLI
/// (no direct private Cloud HTTP calls and no background auto-polling).
@MainActor
@Observable
public final class AntigravityVaultService {
    public static let shared = AntigravityVaultService()

    public private(set) var vaultedEmails: Set<String> = []
    public private(set) var isRefreshingAll = false
    public private(set) var isAddingAccount = false
    public private(set) var pendingAuthURL: URL?
    public private(set) var addAccountError: String?
    public private(set) var isSubmittingAuthCode = false
    public private(set) var statusMessage: String?

    @ObservationIgnored private var addAccountTask: Task<Void, Never>?
    @ObservationIgnored private var addAccountTempHome: URL?
    @ObservationIgnored private var ptyAuthSession: AntigravityPTYAuthSession?
    @ObservationIgnored private var departedRefreshInFlight: Set<String> = []


    public init() {}

    // MARK: - Public API

    /// Synchronizes which ledger accounts currently have a credential stored in Keychain Vault,
    /// also discovering vaulted accounts that are not yet present in `antigravity-ledger.json`.
    public func syncVaultedFlags() async {
        var present = Set(await AntigravityKeychainVault.shared.listVaultedEmails())
        let emails = AntigravityAccountLedger.shared.entries.map { $0.email.lowercased() }
        for email in emails where !present.contains(email) {
            if await AntigravityKeychainVault.shared.hasVaultCredential(forEmail: email) {
                present.insert(email)
            }
        }
        vaultedEmails = present
    }

    /// Snapshots the currently active `gemini/antigravity` CLI credential into the vault
    /// for `email` so it remains refreshable even after the user adds or switches accounts.
    public func captureCurrentActive(email: String) async {
        let key = email.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !key.isEmpty else { return }
        guard let raw = await AntigravityKeychainVault.shared.readActiveAgyCredential(matchingEmail: key),
              AntigravityKeychainVault.extractAccessToken(from: raw) != nil else {
            return
        }
        if let tokenEmail = AntigravityKeychainVault.extractEmail(from: raw),
           tokenEmail.lowercased() != key {
            return
        }
        if await AntigravityKeychainVault.shared.saveVaultCredential(raw, forEmail: key) {
            vaultedEmails.insert(key)
        }
    }

    /// Refreshes every bound account in the vault sequentially via the official `agy usage --json` CLI
    /// with a 1.5s gap between accounts to avoid burst traffic or direct private API calls.
    public func refreshAllVaultedAccounts(configuredAgyPath: String?) async {
        guard !isRefreshingAll, !isAddingAccount else { return }
        isRefreshingAll = true
        defer { isRefreshingAll = false }

        // Ensure the currently active agy login (if any) is also captured offline first.
        if let activeRaw = await AntigravityKeychainVault.shared.readActiveAgyCredential(),
           AntigravityKeychainVault.extractAccessToken(from: activeRaw) != nil,
           let activeEmail = AntigravityKeychainVault.extractEmail(from: activeRaw) {
            let key = activeEmail.lowercased()
            if await AntigravityKeychainVault.shared.saveVaultCredential(activeRaw, forEmail: key) {
                vaultedEmails.insert(key)
            }
        }

        await syncVaultedFlags()

        var seen = Set<String>()
        var orderedEmails: [String] = []
        for entry in AntigravityAccountLedger.shared.entries {
            let key = entry.email.lowercased()
            if vaultedEmails.contains(key), seen.insert(key).inserted {
                orderedEmails.append(key)
            }
        }
        for key in vaultedEmails.sorted() where seen.insert(key).inserted {
            orderedEmails.append(key)
        }
        guard !orderedEmails.isEmpty else { return }

        guard let resolvedAgyPath = AntigravityCLILoginHelper.resolveAgyPath(configuredPath: configuredAgyPath) else {
            statusMessage = "未找到 agy CLI，请先安装 ~/.local/bin/agy"
            return
        }

        var updatedCount = 0
        for (index, email) in orderedEmails.enumerated() {
            if Task.isCancelled { break }
            if index > 0 {
                try? await Task.sleep(for: .milliseconds(1500))
                if Task.isCancelled { break }
            }
            statusMessage = "正在通过官方 CLI 串行刷新 (\(index + 1)/\(orderedEmails.count))…"
            guard let raw = await AntigravityKeychainVault.shared.readVaultCredential(forEmail: email),
                  let fetched = await Self.fetchQuotaForVaultedAccount(
                      email: email,
                      raw: raw,
                      agyPath: resolvedAgyPath
                  ) else {
                continue
            }
            AntigravityAccountLedger.shared.recordVaultUpdate(
                email: email,
                planBadge: fetched.planBadge,
                quotas: fetched.quotas,
                capturedAt: Date(),
                sourceLabel: fetched.sourceLabel
            )
            updatedCount += 1
        }

        if updatedCount > 0 {
            statusMessage = "已通过官方 CLI 同步 \(updatedCount)/\(orderedEmails.count) 个账号"
        } else {
            statusMessage = "官方 CLI 未返回可用余量，请确认各账号登录态"
        }
    }

    /// Refreshes a single bound account on demand via the official `agy usage --json` CLI.
    public func refreshSingleAccount(email: String, configuredAgyPath: String?) async {
        guard !isRefreshingAll, !isAddingAccount else { return }
        let key = email.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !key.isEmpty else { return }

        isRefreshingAll = true
        defer { isRefreshingAll = false }

        guard let resolvedAgyPath = AntigravityCLILoginHelper.resolveAgyPath(configuredPath: configuredAgyPath) else {
            statusMessage = "未找到 agy CLI，请先安装 ~/.local/bin/agy"
            return
        }

        statusMessage = "正在通过官方 CLI 刷新 \(email)…"
        guard let raw = await AntigravityKeychainVault.shared.readVaultCredential(forEmail: key),
              let fetched = await Self.fetchQuotaForVaultedAccount(
                  email: key,
                  raw: raw,
                  agyPath: resolvedAgyPath
              ) else {
            statusMessage = "官方 CLI 刷新 \(email) 失败，请检查登录态"
            return
        }

        AntigravityAccountLedger.shared.recordVaultUpdate(
            email: email,
            planBadge: fetched.planBadge,
            quotas: fetched.quotas,
            capturedAt: Date(),
            sourceLabel: fetched.sourceLabel
        )
        statusMessage = "已通过官方 CLI 刷新 \(email)"
    }

    /// Decides whether a previously active account should be refreshed after a sign-out or switch.
    public nonisolated static func departedEmailToRefresh(
        previousEmail: String?,
        newEmail: String?,
        isSignOutError: Bool,
        alreadyRefreshedEmail: String?
    ) -> String? {
        func normalize(_ raw: String?) -> String? {
            guard let trimmed = raw?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !trimmed.isEmpty,
                  trimmed.lowercased() != "cli-active" else {
                return nil
            }
            return trimmed
        }

        guard let previous = normalize(previousEmail) else { return nil }
        let prevKey = previous.lowercased()

        if let next = normalize(newEmail) {
            return next.lowercased() != prevKey ? previous : nil
        }

        if isSignOutError {
            if let refreshed = normalize(alreadyRefreshedEmail),
               refreshed.lowercased() == prevKey {
                return nil
            }
            return previous
        }

        return nil
    }

    /// Heuristic classifier for sign-out / authentication-required errors from the active provider slot.
    public nonisolated static func isLikelySignOutError(_ error: Error) -> Bool {
        if let usageError = error as? UsageError {
            if case .authenticationRequired = usageError {
                return true
            }
        }
        let message = error.localizedDescription.lowercased()
        let keywords = [
            "sign in",
            "signed out",
            "logged out",
            "not authenticated",
            "authentication",
            "登录",
            "凭证",
            "未认证",
        ]
        return keywords.contains { message.contains($0) }
    }

    /// Silently refreshes an account that just signed out or got switched away in VS Code / `agy`,
    /// using its vaulted credential in an isolated CLI environment.
    public func refreshDepartedAccountIfNeeded(email: String, configuredAgyPath: String?) async {
        let trimmed = email.trimmingCharacters(in: .whitespacesAndNewlines)
        let key = trimmed.lowercased()
        guard !key.isEmpty,
              key != "cli-active",
              !departedRefreshInFlight.contains(key),
              !isRefreshingAll,
              !isAddingAccount else {
            return
        }

        guard let raw = await AntigravityKeychainVault.shared.readVaultCredential(forEmail: key) else {
            return
        }
        guard let resolvedAgyPath = AntigravityCLILoginHelper.resolveAgyPath(configuredPath: configuredAgyPath) else {
            return
        }

        departedRefreshInFlight.insert(key)
        defer { departedRefreshInFlight.remove(key) }

        guard let fetched = await Self.fetchQuotaForVaultedAccount(
            email: key,
            raw: raw,
            agyPath: resolvedAgyPath
        ) else {
            statusMessage = "检测到 \(trimmed) 已退出，原凭据已失效，保留退出前记录"
            return
        }

        AntigravityAccountLedger.shared.recordVaultUpdate(
            email: trimmed,
            planBadge: fetched.planBadge,
            quotas: fetched.quotas,
            capturedAt: Date(),
            sourceLabel: fetched.sourceLabel
        )
        statusMessage = "已自动更新刚退出的账号 \(trimmed)"
    }

    /// Runs `agy` in an isolated headless PTY (with disposable keychain & system proxy),
    /// captures the OAuth login URL for in-app paste submission, and binds the new account
    /// permanently without touching VS Code or spawning a terminal window.
    public func startAddAccountFlow(configuredAgyPath: String?, onCaptured: @escaping @MainActor () async -> Void) {
        addAccountTask?.cancel()
        cleanupAddAccountSession()
        isAddingAccount = true
        pendingAuthURL = nil
        addAccountError = nil
        isSubmittingAuthCode = false
        statusMessage = "正在后台准备隔离授权…"

        addAccountTask = Task {
            guard let agyPath = AntigravityCLILoginHelper.resolveAgyPath(configuredPath: configuredAgyPath) else {
                isAddingAccount = false
                statusMessage = "未找到 agy CLI，请先安装 ~/.local/bin/agy"
                return
            }

            let fm = FileManager.default
            let vault = AntigravityKeychainVault.shared

            // Read-only offline capture of whichever global account is active so it is also vaulted.
            if let activeRaw = await vault.readActiveAgyCredential(),
               AntigravityKeychainVault.extractAccessToken(from: activeRaw) != nil,
               let activeEmail = AntigravityKeychainVault.extractEmail(from: activeRaw),
               await vault.saveVaultCredential(activeRaw, forEmail: activeEmail) {
                vaultedEmails.insert(activeEmail.lowercased())
            }

            let tempHome = fm.temporaryDirectory
                .appendingPathComponent("ai-usage-agy-add-\(UUID().uuidString)", isDirectory: true)
            let xdgConfig = tempHome.appendingPathComponent(".config", isDirectory: true)
            do {
                try fm.createDirectory(at: tempHome, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
                try fm.createDirectory(at: xdgConfig, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            } catch {
                try? fm.removeItem(at: tempHome)
                isAddingAccount = false
                statusMessage = "无法创建隔离目录，已保留原账号"
                return
            }
            addAccountTempHome = tempHome
            await vault.prepareIsolatedKeychain(in: tempHome)

            let session = AntigravityPTYAuthSession()
            session.onAuthURL = { [weak self] url in
                Task { @MainActor [weak self] in
                    guard let self, self.isAddingAccount else { return }
                    self.pendingAuthURL = url
                    if !self.isSubmittingAuthCode && self.addAccountError == nil {
                        self.statusMessage = "浏览器已打开：授权后点「Copy to clipboard」，再点下方「粘贴并提交」"
                    }
                }
            }
            session.onError = { [weak self] msg in
                Task { @MainActor [weak self] in
                    guard let self, self.isAddingAccount else { return }
                    self.isSubmittingAuthCode = false
                    self.addAccountError = msg
                    self.statusMessage = "授权失败，请重试"
                }
            }
            self.ptyAuthSession = session

            let launched = session.start(agyPath: agyPath, isolatedHomeURL: tempHome)
            guard launched else {
                cleanupAddAccountSession()
                isAddingAccount = false
                statusMessage = "无法启动后台授权进程，原账号未受影响"
                return
            }

            statusMessage = "正在打开 Google 授权页…"

            for _ in 0..<300 {
                try? await Task.sleep(for: .seconds(1))
                if Task.isCancelled {
                    cleanupAddAccountSession()
                    isAddingAccount = false
                    return
                }

                guard let raw = await vault.readIsolatedCredential(in: tempHome),
                      AntigravityKeychainVault.extractAccessToken(from: raw) != nil,
                      let email = AntigravityKeychainVault.extractEmail(from: raw),
                      !email.isEmpty else {
                    continue
                }

                let key = email.lowercased()
                _ = await vault.saveVaultCredential(raw, forEmail: key)
                vaultedEmails.insert(key)

                ptyAuthSession?.stop()
                ptyAuthSession = nil

                let fetched = await Self.fetchQuotaForVaultedAccount(email: key, raw: raw, agyPath: agyPath)
                if let fetched {
                    AntigravityAccountLedger.shared.recordVaultUpdate(
                        email: email,
                        planBadge: fetched.planBadge,
                        quotas: fetched.quotas,
                        capturedAt: Date(),
                        sourceLabel: fetched.sourceLabel
                    )
                    statusMessage = "已绑定 \(email)，需要时可点「全部刷新」或单号刷新"
                } else {
                    statusMessage = "已绑定 \(email)，首次拉取余量失败，请点「全部刷新」重试"
                }

                cleanupAddAccountSession()
                isAddingAccount = false
                await onCaptured()
                return
            }

            cleanupAddAccountSession()
            isAddingAccount = false
            statusMessage = "添加账号超时，原账号未受影响"
        }
    }

    public func submitAddAccountAuthCode(_ rawCode: String) {
        let trimmed = rawCode.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            addAccountError = "请先粘贴浏览器里复制的授权码"
            return
        }
        guard isAddingAccount, let session = ptyAuthSession else {
            addAccountError = "当前授权会话已结束，请重新点击「添加账号」"
            return
        }
        addAccountError = nil
        isSubmittingAuthCode = true
        statusMessage = "正在提交授权码并验证…"
        session.submitCode(trimmed)
    }

    public func openPendingAuthURL() {
        guard let url = pendingAuthURL else { return }
        NSWorkspace.shared.open(url)
    }

    @discardableResult
    public func copyPendingAuthURL() -> Bool {
        guard let url = pendingAuthURL else { return false }
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        let ok = pasteboard.setString(url.absoluteString, forType: .string)
        if ok {
            statusMessage = "已复制原始授权链接，可粘贴到任意浏览器登录"
        }
        return ok
    }

    public func cancelAddAccountFlow() {
        addAccountTask?.cancel()
        addAccountTask = nil
        cleanupAddAccountSession()
        isAddingAccount = false
        statusMessage = "已取消添加，原账号未受影响"
    }

    public func removeAccountFromVault(email: String) async {
        let key = email.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        vaultedEmails.remove(key)
        await AntigravityKeychainVault.shared.deleteVaultCredential(forEmail: key)
    }

    private func cleanupAddAccountSession() {
        ptyAuthSession?.stop()
        ptyAuthSession = nil
        pendingAuthURL = nil
        addAccountError = nil
        isSubmittingAuthCode = false
        if let tempHome = addAccountTempHome {
            addAccountTempHome = nil
            try? FileManager.default.removeItem(at: tempHome)
        }
    }

    // MARK: - Official CLI Quota Queries

    private nonisolated static func fetchQuotaForVaultedAccount(
        email: String,
        raw: String,
        agyPath: String?
    ) async -> (planBadge: String?, quotas: [AntigravityLedgerQuota], sourceLabel: String)? {
        guard let agyPath else { return nil }
        let fallbackPlanBadge = AntigravityKeychainVault.extractPlanBadge(from: raw)
        guard let cliData = await AntigravityKeychainVault.shared.fetchQuotaViaIsolatedCLI(forEmail: email, agyPath: agyPath) else {
            return nil
        }
        let quotas = Self.parseQuotaSummary(cliData)
        guard !quotas.isEmpty else {
            return nil
        }
        return (fallbackPlanBadge, quotas, "官方 CLI")
    }

    // MARK: - Pure Static Response Parsers

    public nonisolated static func parseQuotaSummary(_ data: Data) -> [AntigravityLedgerQuota] {
        var decodedRoot = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
        if decodedRoot == nil, let text = String(data: data, encoding: .utf8) {
            let lines = text.split(whereSeparator: \.isNewline)
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            for line in lines.reversed() where line.hasPrefix("{") {
                if let lineData = line.data(using: .utf8),
                   let obj = try? JSONSerialization.jsonObject(with: lineData) as? [String: Any] {
                    decodedRoot = obj
                    break
                }
            }
        }
        guard let root = decodedRoot else {
            return []
        }

        if (root["status"] as? String)?.uppercased() == "ERROR" {
            return []
        }

        let groups: [[String: Any]]?
        if let g = root["groups"] as? [[String: Any]] {
            groups = g
        } else if let resp = root["response"] as? [String: Any], let g = resp["groups"] as? [[String: Any]] {
            groups = g
        } else if let summary = root["summary"] as? [String: Any], let g = summary["groups"] as? [[String: Any]] {
            groups = g
        } else if let command = root["command"] as? [String: Any],
                  let cmdData = command["data"] as? [String: Any],
                  let g = cmdData["groups"] as? [[String: Any]] {
            groups = g
        } else {
            groups = nil
        }
        guard let groups else { return [] }

        var byId: [String: (bucket: [String: Any], remaining: Double, reset: Date?)] = [:]

        func consider(_ canonicalId: String, bucket: [String: Any], remaining: Double, reset: Date?) {
            if let existing = byId[canonicalId] {
                if remaining < existing.remaining || (remaining == existing.remaining && existing.reset == nil && reset != nil) {
                    byId[canonicalId] = (bucket, remaining, reset)
                }
            } else {
                byId[canonicalId] = (bucket, remaining, reset)
            }
        }

        for group in groups {
            let groupTitle = ((group["displayName"] as? String) ?? (group["name"] as? String) ?? "").lowercased()
            let buckets = (group["buckets"] as? [[String: Any]]) ?? []
            for bucket in buckets {
                let rawId = ((bucket["bucketId"] as? String) ?? (bucket["id"] as? String) ?? "")
                let idLower = rawId.lowercased()
                if idLower.contains("image") { continue }

                let resetDate = parseResetDate(bucket["resetTime"] ?? bucket["reset_time"])
                guard let remaining = parseRemainingFraction(bucket, hasValidReset: resetDate != nil) else {
                    continue
                }

                if ["gemini-5h", "gemini-weekly", "3p-5h", "3p-weekly", "gemini-argon-wtu-weekly"].contains(rawId) {
                    consider(rawId, bucket: bucket, remaining: remaining, reset: resetDate)
                    continue
                }

                if idLower.contains("argon") || groupTitle.contains("argon") {
                    consider("gemini-argon-wtu-weekly", bucket: bucket, remaining: remaining, reset: resetDate)
                    continue
                }

                let cadence = inferCadence(bucket: bucket, id: rawId)
                if idLower.contains("3p") || groupTitle.contains("claude") || groupTitle.contains("gpt") {
                    if cadence == "session" { consider("3p-5h", bucket: bucket, remaining: remaining, reset: resetDate) }
                    else if cadence == "weekly" { consider("3p-weekly", bucket: bucket, remaining: remaining, reset: resetDate) }
                } else if idLower.contains("gemini") || groupTitle.contains("gemini") {
                    if cadence == "session" { consider("gemini-5h", bucket: bucket, remaining: remaining, reset: resetDate) }
                    else if cadence == "weekly" { consider("gemini-weekly", bucket: bucket, remaining: remaining, reset: resetDate) }
                }
            }
        }

        let specs: [(id: String, ledgerId: String, title: String, window: TimeInterval)] = [
            ("gemini-5h", "session", "会话", 18_000),
            ("gemini-weekly", "weekly", "每周", 604_800),
            ("3p-5h", "model:Claude 5h", "Claude 5H", 18_000),
            ("3p-weekly", "model:Claude 7d", "Claude 7D", 604_800),
            ("gemini-argon-wtu-weekly", "model:Argon Weekly", "Argon Weekly", 604_800),
        ]

        var quotas: [AntigravityLedgerQuota] = []
        for spec in specs {
            guard let item = byId[spec.id] else { continue }
            quotas.append(AntigravityLedgerQuota(
                id: spec.ledgerId,
                title: spec.title,
                percentRemaining: item.remaining * 100.0,
                resetsAt: item.reset,
                windowDuration: spec.window
            ))
        }
        return quotas
    }

    private nonisolated static func parseRemainingFraction(_ bucket: [String: Any], hasValidReset: Bool) -> Double? {
        if let v = (bucket["remainingFraction"] as? NSNumber)?.doubleValue, v.isFinite { return v }
        if let v = (bucket["remaining_fraction"] as? NSNumber)?.doubleValue, v.isFinite { return v }
        if let nested = bucket["remaining"] as? [String: Any] {
            if let v = (nested["remainingFraction"] as? NSNumber)?.doubleValue, v.isFinite { return v }
            if let v = (nested["remaining_fraction"] as? NSNumber)?.doubleValue, v.isFinite { return v }
            if (nested["case"] as? String) == "remainingFraction",
               let v = (nested["value"] as? NSNumber)?.doubleValue, v.isFinite {
                return v
            }
        }
        if let pct = (bucket["remainingPercent"] as? NSNumber)?.doubleValue, pct.isFinite { return pct / 100.0 }
        if let pct = (bucket["remaining_percent"] as? NSNumber)?.doubleValue, pct.isFinite { return pct / 100.0 }
        let disabled = (bucket["disabled"] as? Bool) ?? false
        if !disabled && hasValidReset {
            return 0.0
        }
        return nil
    }

    private nonisolated static func parseResetDate(_ raw: Any?) -> Date? {
        guard let raw else { return nil }
        if let str = raw as? String, !str.isEmpty {
            let isoFrac = ISO8601DateFormatter()
            isoFrac.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
            if let d = isoFrac.date(from: str), d.timeIntervalSince1970 > 86_400 {
                return d
            }
            let iso = ISO8601DateFormatter()
            iso.formatOptions = [.withInternetDateTime]
            if let d = iso.date(from: str), d.timeIntervalSince1970 > 86_400 {
                return d
            }
            if let num = Double(str), num > 86_400 {
                return Date(timeIntervalSince1970: num)
            }
        } else if let num = (raw as? NSNumber)?.doubleValue, num > 86_400 {
            return Date(timeIntervalSince1970: num)
        }
        return nil
    }

    private nonisolated static func inferCadence(bucket: [String: Any], id: String) -> String? {
        let candidates = [
            bucket["window"] as? String,
            id,
            bucket["displayName"] as? String,
            bucket["name"] as? String,
        ].compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased().replacingOccurrences(of: "_", with: "-") }

        for raw in candidates where !raw.isEmpty {
            let norm = raw.hasSuffix(" limit") ? String(raw.dropLast(" limit".count)).trimmingCharacters(in: .whitespaces) : raw
            if norm.range(of: #"(?:^|[-\s])(5h|5-hours?|five[-\s]hours?|session|300m|18000s)(?:$|[-\s])"#, options: .regularExpression) != nil {
                return "session"
            }
            if norm.range(of: #"(?:^|[-\s])(weekly|1-week|week|7d|7-days?)(?:$|[-\s])"#, options: .regularExpression) != nil {
                return "weekly"
            }
        }
        return nil
    }
}
