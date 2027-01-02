import Diagnostics
import Foundation
import Observation
import Quotas

/// Single quota item stored inside an archived Antigravity account snapshot.
/// Contains non-secret quota metrics and reset timestamps only.
public struct AntigravityLedgerQuota: Codable, Equatable, Identifiable, Sendable {
    public let id: String
    public let title: String
    public let percentRemaining: Double
    public let resetsAt: Date?
    public let resetText: String?
    public let windowDuration: TimeInterval?

    public init(
        id: String,
        title: String,
        percentRemaining: Double,
        resetsAt: Date? = nil,
        resetText: String? = nil,
        windowDuration: TimeInterval? = nil
    ) {
        self.id = id
        self.title = title
        self.percentRemaining = percentRemaining
        self.resetsAt = resetsAt
        self.resetText = resetText
        self.windowDuration = windowDuration
    }

    /// True once the recorded reset timestamp has elapsed.
    public func hasReset(at now: Date = Date()) -> Bool {
        resetsAt.map { now >= $0 } ?? false
    }

    /// Shows 100% once a timed quota has passed its reset timestamp.
    public func effectivePercentRemaining(at now: Date = Date()) -> Double {
        hasReset(at: now) ? 100 : percentRemaining
    }
}

/// Non-secret quota snapshot archived for one VS Code Antigravity Google account.
public struct AntigravityLedgerEntry: Codable, Equatable, Identifiable, Sendable {
    public var id: String { email.lowercased() }
    public var email: String
    public var nickname: String
    public var planBadge: String?
    public var quotas: [AntigravityLedgerQuota]
    public var capturedAt: Date
    public var sourceLabel: String?

    public var displayName: String {
        let trimmed = nickname.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? email : trimmed
    }

    /// True when at least one quota has a reset timestamp and all timed quotas have elapsed.
    public func isAllTimedQuotasReset(at now: Date = Date()) -> Bool {
        let timed = quotas.filter { $0.resetsAt != nil }
        guard !timed.isEmpty else { return false }
        let hadUsageOrTimer = quotas.contains { $0.percentRemaining < 99.9 || $0.resetsAt != nil }
        return hadUsageOrTimer && timed.allSatisfy { $0.hasReset(at: now) }
    }

    public func weeklyRemaining(at now: Date = Date()) -> Double? {
        quotas.first(where: { $0.id == "weekly" })?.effectivePercentRemaining(at: now)
    }

    public func sessionRemaining(at now: Date = Date()) -> Double? {
        quotas.first(where: { $0.id == "session" })?.effectivePercentRemaining(at: now)
    }

    public static let minimumUsablePercent: Double = 3.0

    /// True when the account currently has usable quota remaining (both weekly and session >= 3%).
    public func isAvailable(at now: Date = Date()) -> Bool {
        let weekly = weeklyRemaining(at: now)
        let session = sessionRemaining(at: now)
        if weekly != nil || session != nil {
            return (weekly ?? 100) >= Self.minimumUsablePercent && (session ?? 100) >= Self.minimumUsablePercent
        }
        return quotas.contains { $0.effectivePercentRemaining(at: now) >= Self.minimumUsablePercent }
    }
}

public enum AntigravityLedgerFilter: String, CaseIterable, Identifiable, Sendable {
    case all
    case available
    case depleted

    public var id: String { rawValue }
    public var label: String {
        switch self {
        case .all: "全部"
        case .available: "可用"
        case .depleted: "不可用"
        }
    }
}

public enum AntigravityLedgerSort: String, CaseIterable, Identifiable, Sendable {
    case weeklyFirst
    case sessionFirst
    case manual

    public var id: String { rawValue }
    public var label: String {
        switch self {
        case .weeklyFirst: "每周优先"
        case .sessionFirst: "会话优先"
        case .manual: "手动顺序"
        }
    }
}

/// Local non-secret ledger of Antigravity accounts switched in VS Code.
/// Automatically archives each seen email's latest quota snapshot and reset times.
@MainActor
@Observable
public final class AntigravityAccountLedger {
    public static let shared = AntigravityAccountLedger()

    private struct Storage: Codable {
        var activeEmail: String?
        var entries: [AntigravityLedgerEntry]
    }

    public private(set) var entries: [AntigravityLedgerEntry] = []
    public private(set) var activeEmail: String?

    @ObservationIgnored private let fileURL: URL

    public init(fileURL: URL = AntigravityAccountLedger.defaultFileURL) {
        self.fileURL = fileURL
        load()
    }

    public static var defaultFileURL: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent(".claudebar", isDirectory: true)
            .appendingPathComponent("antigravity-ledger.json", isDirectory: false)
    }

    /// Records the latest non-secret snapshot for an Antigravity account identified by email,
    /// or under a shared CLI slot when answered via `agy usage --json` without an email.
    public func record(
        snapshot: UsageSnapshot,
        sourceLabel: String?,
        emailOverride: String? = nil,
        planBadgeOverride: String? = nil
    ) {
        guard snapshot.providerId == "antigravity" else { return }
        let snapshotEmail = snapshot.accountEmail?.trimmingCharacters(in: .whitespacesAndNewlines)
        let overrideEmail = emailOverride?.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedEmail: String? = (snapshotEmail?.isEmpty == false)
            ? snapshotEmail
            : ((overrideEmail?.isEmpty == false) ? overrideEmail : nil)
        let hasEmail = trimmedEmail != nil
        let isCLISource = sourceLabel?.localizedCaseInsensitiveContains("cli") == true
        let allowCLISlot = entries.isEmpty || entries.contains(where: { $0.id == "cli-active" })
        let isCLIFallback = !hasEmail && isCLISource && !snapshot.quotas.isEmpty && allowCLISlot
        guard hasEmail || isCLIFallback else { return }

        let rawEmail = hasEmail ? (trimmedEmail ?? "cli-active") : "cli-active"
        let key = rawEmail.lowercased()
        let mappedQuotas = snapshot.quotas.map { quota in
            AntigravityLedgerQuota(
                id: quota.quotaType.quotaKey,
                title: QuotaLabel(quota).name,
                percentRemaining: quota.percentRemaining,
                resetsAt: quota.resetsAt,
                resetText: quota.resetText,
                windowDuration: quota.windowDuration
            )
        }

        let plan = snapshot.accountTier?.badgeText
        var changed = (activeEmail != key)
        activeEmail = key

        if let index = entries.firstIndex(where: { $0.id == key }) {
            let existing = entries[index]
            let resolvedNickname = existing.nickname.isEmpty && isCLIFallback ? "CLI 当前账号" : existing.nickname
            let updated = AntigravityLedgerEntry(
                email: rawEmail,
                nickname: resolvedNickname,
                planBadge: plan ?? planBadgeOverride ?? existing.planBadge,
                quotas: mappedQuotas,
                capturedAt: snapshot.capturedAt,
                sourceLabel: sourceLabel
            )
            if updated != existing {
                entries[index] = updated
                changed = true
            }
        } else {
            let created = AntigravityLedgerEntry(
                email: rawEmail,
                nickname: isCLIFallback ? "CLI 当前账号" : "",
                planBadge: plan ?? planBadgeOverride,
                quotas: mappedQuotas,
                capturedAt: snapshot.capturedAt,
                sourceLabel: sourceLabel
            )
            entries.append(created)
            changed = true
        }

        if changed {
            save()
        }
    }

    /// Updates or inserts a ledger entry refreshed from the persistent multi-account vault,
    /// without overriding which account is currently active in `agy` unless none is set yet.
    public func recordVaultUpdate(
        email: String,
        planBadge: String?,
        quotas: [AntigravityLedgerQuota],
        capturedAt: Date,
        sourceLabel: String?
    ) {
        let trimmedEmail = email.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedEmail.isEmpty, !quotas.isEmpty else { return }

        let key = trimmedEmail.lowercased()
        var changed = false
        if activeEmail == nil {
            activeEmail = key
            changed = true
        }

        if let index = entries.firstIndex(where: { $0.id == key }) {
            let existing = entries[index]
            let resolvedPlan = planBadge ?? existing.planBadge
            let updated = AntigravityLedgerEntry(
                email: existing.email,
                nickname: existing.nickname,
                planBadge: resolvedPlan,
                quotas: quotas,
                capturedAt: capturedAt,
                sourceLabel: sourceLabel
            )
            if updated != existing {
                entries[index] = updated
                changed = true
            }
        } else {
            let created = AntigravityLedgerEntry(
                email: trimmedEmail,
                nickname: "",
                planBadge: planBadge,
                quotas: quotas,
                capturedAt: capturedAt,
                sourceLabel: sourceLabel
            )
            entries.append(created)
            changed = true
        }

        if changed {
            save()
        }
    }

    public func rename(email: String, to nickname: String) {
        let key = email.lowercased()
        guard let index = entries.firstIndex(where: { $0.id == key }) else { return }
        let trimmed = nickname.trimmingCharacters(in: .whitespacesAndNewlines)
        guard entries[index].nickname != trimmed else { return }
        entries[index].nickname = trimmed
        save()
    }

    public func move(email: String, offset: Int) {
        let key = email.lowercased()
        guard let from = entries.firstIndex(where: { $0.id == key }) else { return }
        let target = Swift.min(Swift.max(0, from + offset), entries.count - 1)
        guard from != target else { return }
        let item = entries.remove(at: from)
        entries.insert(item, at: target)
        save()
    }

    /// Clears the active CLI marker without removing any ledger entries,
    /// used when `agy` signs out so departed accounts stop displaying the `CLI` badge.
    public func clearActiveEmail() {
        guard activeEmail != nil else { return }
        activeEmail = nil
        save()
    }

    public func remove(email: String) {
        let key = email.lowercased()
        let before = entries.count
        entries.removeAll { $0.id == key }
        if activeEmail == key {
            activeEmail = nil
        }
        if entries.count != before {
            save()
        }
        Task {
            await AntigravityVaultService.shared.removeAccountFromVault(email: email)
        }
    }

    public nonisolated static func filteredAndSorted(
        _ entries: [AntigravityLedgerEntry],
        filter: AntigravityLedgerFilter,
        sort: AntigravityLedgerSort,
        at now: Date = Date()
    ) -> [AntigravityLedgerEntry] {
        let filtered: [AntigravityLedgerEntry] = switch filter {
        case .all:
            entries
        case .available:
            entries.filter { $0.isAvailable(at: now) }
        case .depleted:
            entries.filter { !$0.isAvailable(at: now) }
        }

        switch sort {
        case .manual:
            return filtered
        case .weeklyFirst:
            return filtered.sorted { lhs, rhs in
                let lAvail = lhs.isAvailable(at: now)
                let rAvail = rhs.isAvailable(at: now)
                if lAvail != rAvail { return lAvail }
                let lw = lhs.weeklyRemaining(at: now) ?? -1
                let rw = rhs.weeklyRemaining(at: now) ?? -1
                if abs(lw - rw) > 0.001 { return lw > rw }
                let ls = lhs.sessionRemaining(at: now) ?? -1
                let rs = rhs.sessionRemaining(at: now) ?? -1
                if abs(ls - rs) > 0.001 { return ls > rs }
                return lhs.id < rhs.id
            }
        case .sessionFirst:
            return filtered.sorted { lhs, rhs in
                let lAvail = lhs.isAvailable(at: now)
                let rAvail = rhs.isAvailable(at: now)
                if lAvail != rAvail { return lAvail }
                let ls = lhs.sessionRemaining(at: now) ?? -1
                let rs = rhs.sessionRemaining(at: now) ?? -1
                if abs(ls - rs) > 0.001 { return ls > rs }
                let lw = lhs.weeklyRemaining(at: now) ?? -1
                let rw = rhs.weeklyRemaining(at: now) ?? -1
                if abs(lw - rw) > 0.001 { return lw > rw }
                return lhs.id < rhs.id
            }
        }
    }

    private func load() {
        guard FileManager.default.fileExists(atPath: fileURL.path) else { return }
        do {
            let data = try Data(contentsOf: fileURL)
            let decoder = JSONDecoder()
            decoder.dateDecodingStrategy = .iso8601
            let decoded = try decoder.decode(Storage.self, from: data)
            entries = decoded.entries
            activeEmail = decoded.activeEmail?.lowercased()
        } catch {
            AppLog.ui.error("Failed to read antigravity ledger: \(error.localizedDescription)")
        }
    }

    private func save() {
        do {
            let dir = fileURL.deletingLastPathComponent()
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            let encoder = JSONEncoder()
            encoder.dateEncodingStrategy = .iso8601
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            let data = try encoder.encode(Storage(activeEmail: activeEmail, entries: entries))
            try data.write(to: fileURL, options: .atomic)
        } catch {
            AppLog.ui.error("Failed to save antigravity ledger: \(error.localizedDescription)")
        }
    }
}

/// Last successful readings only. Authentication stays with Codex.
@MainActor @Observable
final class CodexHistory {
    struct Reading: Codable, Identifiable {
        struct Window: Codable {
            let label: String
            let remaining: Double
            let reset: Date?
        }
        let id: String
        let login: String
        let email: String
        let plan: String?
        let date: Date
        let windows: [Window]
    }

    static let shared = CodexHistory()
    private(set) var entries: [Reading] = []
    private(set) var storageError = false
    private let file: URL

    init(file: URL = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent(".claudebar/codex-history.json")) {
        self.file = file
        if FileManager.default.fileExists(atPath: file.path) {
            do { entries = try JSONDecoder().decode([Reading].self, from: Data(contentsOf: file)) }
            catch { storageError = true }
        }
    }

    func record(_ snapshot: UsageSnapshot, login: String, fallback: String?) {
        guard let email = (snapshot.accountEmail ?? fallback)?.trimmingCharacters(in: .whitespacesAndNewlines),
              !email.isEmpty else { return }
        let id = login + "|" + email.lowercased()
        let windows = snapshot.quotas.compactMap { quota -> Reading.Window? in
            guard let remaining = quota.percentLeft, remaining.isFinite else { return nil }
            let label: String
            switch quota.quotaType {
            case .session: label = "5 小时"
            case .weekly: label = "每周"
            default: return nil
            }
            return .init(label: label, remaining: remaining, reset: quota.resetsAt)
        }
        guard !windows.isEmpty,
              !entries.contains(where: { $0.id == id && $0.date >= snapshot.capturedAt }) else { return }
        entries.removeAll { $0.id == id }
        entries.insert(.init(id: id, login: login, email: email, plan: snapshot.accountTier?.displayName,
                             date: snapshot.capturedAt, windows: windows), at: 0)
        save()
    }

    func remove(id: String) {
        entries.removeAll { $0.id == id }
        save()
    }

    func forget(login: String) {
        entries.removeAll { $0.login == login }
        save()
    }

    private func save() {
        do {
            let data = try JSONEncoder().encode(entries)
            let temp = file.deletingLastPathComponent().appendingPathComponent(UUID().uuidString)
            defer { try? FileManager.default.removeItem(at: temp) }
            guard FileManager.default.createFile(atPath: temp.path, contents: nil,
                                                attributes: [.posixPermissions: 0o600]) else {
                throw CocoaError(.fileWriteUnknown)
            }
            try data.write(to: temp)
            if rename(temp.path, file.path) != 0 { throw CocoaError(.fileWriteUnknown) }
            storageError = false
        } catch { storageError = true }
    }
}
