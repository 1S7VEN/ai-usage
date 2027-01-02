import Foundation
import Quotas
import Testing
@testable import ClaudeBar

@Suite("Antigravity Keychain Vault Parsing Tests")
struct AntigravityVaultParsingTests {
    @Test
    func `should decode go-keyring-base64 payload and extract token and email`() throws {
        let header = Data(#"{"alg":"RS256"}"#.utf8).base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
        let claims = Data(#"{"email":"vault.user@gmail.com","sub":"123"}"#.utf8).base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
        let jwt = "\(header).\(claims).sig"
        let json = #"{"token":{"access_token":"ya29.test-token","id_token":"\#(jwt)"}}"#
        let encoded = "go-keyring-base64:" + Data(json.utf8).base64EncodedString()

        #expect(AntigravityKeychainVault.extractAccessToken(from: encoded) == "ya29.test-token")
        #expect(AntigravityKeychainVault.extractEmail(from: encoded) == "vault.user@gmail.com")
    }

    @Test
    func `should extract plain JSON credential without prefix`() throws {
        let json = #"{"access_token":"ya29.plain","user":{"email":"plain.user@gmail.com"}}"#
        #expect(AntigravityKeychainVault.extractAccessToken(from: json) == "ya29.plain")
        #expect(AntigravityKeychainVault.extractEmail(from: json) == "plain.user@gmail.com")
    }

    @Test
    func `should extract id_token_email from agy 1.5.27 file credential`() throws {
        let json = #"{"token":{"access_token":"ya29.cli-file","token_type":"Bearer","refresh_token":"1//test"},"auth_method":"personal","id_token_email":"cli.file@gmail.com","writer_id":"test"}"#
        #expect(AntigravityKeychainVault.extractAccessToken(from: json) == "ya29.cli-file")
        #expect(AntigravityKeychainVault.extractEmail(from: json) == "cli.file@gmail.com")
    }

    @Test
    func `should unwrap go-keyring-base64 and pass through raw JSON`() throws {
        let rawJson = #"{"token":{"access_token":"ya29.unwrap"},"id_token_email":"unwrap@gmail.com"}"#
        let encoded = "go-keyring-base64:" + Data(rawJson.utf8).base64EncodedString()
        #expect(AntigravityKeychainVault.unwrapToJSONString(encoded) == rawJson)
        #expect(AntigravityKeychainVault.unwrapToJSONString("  \(rawJson)\n") == rawJson)
        #expect(AntigravityKeychainVault.unwrapToJSONString("invalid-not-json") == nil)
    }

    @Test
    func `should parse quota summary including proto3 zero omission and ignore epoch zero reset`() throws {
        let payload = """
        {
          "groups": [
            {
              "name": "Gemini Models",
              "buckets": [
                {"id": "gemini-5h", "remaining_fraction": 0.25, "reset_time": "2026-12-08T06:20:00Z"},
                {"id": "gemini-weekly", "remaining_fraction": 0.31, "reset_time": "2026-12-14T03:49:19Z"}
              ]
            },
            {
              "name": "Claude and GPT models",
              "buckets": [
                {"id": "3p-5h", "reset_time": "2026-12-08T07:00:00Z"},
                {"id": "3p-weekly", "remaining_fraction": 1, "reset_time": "1970-01-01T00:00:00Z"}
              ]
            }
          ]
        }
        """
        let quotas = AntigravityVaultService.parseQuotaSummary(Data(payload.utf8))
        #expect(quotas.count == 4)

        let byId = Dictionary(uniqueKeysWithValues: quotas.map { ($0.id, $0) })
        #expect(byId["session"]?.percentRemaining == 25)
        #expect(byId["session"]?.resetsAt != nil)
        #expect(byId["weekly"]?.percentRemaining == 31)
        #expect(byId["model:Claude 5h"]?.percentRemaining == 0)
        #expect(byId["model:Claude 5h"]?.resetsAt != nil)
        #expect(byId["model:Claude 7d"]?.percentRemaining == 100)
        #expect(byId["model:Claude 7d"]?.resetsAt == nil)
    }

    @Test
    func `should detect unified credential and extract uppercased plan badge`() throws {
        let unifiedJson = #"{"auth_method":"consumer","unified":true,"id_token_email":"one7ec@gmail.com","tier_display_name":"Google AI Pro","token":{"access_token":"ya29.u"}}"#
        let encoded = "go-keyring-base64:" + Data(unifiedJson.utf8).base64EncodedString()
        #expect(AntigravityKeychainVault.isUnifiedCredential(encoded) == true)
        #expect(AntigravityKeychainVault.extractPlanBadge(from: encoded) == "GOOGLE AI PRO")

        let legacyJson = #"{"auth_method":"personal","id_token_email":"legacy@gmail.com","token":{"access_token":"ya29.l"}}"#
        #expect(AntigravityKeychainVault.isUnifiedCredential(legacyJson) == false)
        #expect(AntigravityKeychainVault.extractPlanBadge(from: legacyJson) == nil)
    }

    @Test
    func `should parse agy usage json envelope with leading lines and reject error status`() throws {
        let cliOutput = """
        Fetching account usage...
        {"status":"SUCCESS","command":{"name":"usage","data":{"groups":[{"name":"Gemini Models","buckets":[{"id":"gemini-weekly","window":"weekly","remaining_fraction":0.2895297408103943,"reset_time":"2026-12-21T03:49:19Z"},{"id":"gemini-5h","window":"5h","remaining_fraction":0,"reset_time":"2026-12-15T13:55:19Z"}]},{"name":"Claude and GPT models","buckets":[{"id":"3p-weekly","window":"weekly","remaining_fraction":0,"reset_time":"2026-12-21T09:40:11Z"},{"id":"3p-5h","window":"5h","disabled":true,"remaining_fraction":0}]}]}}}
        """
        let quotas = AntigravityVaultService.parseQuotaSummary(Data(cliOutput.utf8))
        #expect(quotas.count == 4)

        let byId = Dictionary(uniqueKeysWithValues: quotas.map { ($0.id, $0) })
        #expect(abs((byId["weekly"]?.percentRemaining ?? -1) - 28.95297408103943) < 0.001)
        #expect(byId["weekly"]?.resetsAt != nil)
        #expect(byId["session"]?.percentRemaining == 0)
        #expect(byId["session"]?.resetsAt != nil)
        #expect(byId["model:Claude 7d"]?.percentRemaining == 0)
        #expect(byId["model:Claude 7d"]?.resetsAt != nil)
        #expect(byId["model:Claude 5h"]?.percentRemaining == 0)
        #expect(byId["model:Claude 5h"]?.resetsAt == nil)

        let errOutput = Data(#"{"status":"ERROR","error":"Please sign in"}"#.utf8)
        #expect(AntigravityVaultService.parseQuotaSummary(errOutput).isEmpty)
    }

    @Test
    func `should sort ledger entries weekly-then-session by default and filter by availability`() throws {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let pastReset = now.addingTimeInterval(-60)
        let futureReset = now.addingTimeInterval(3600)

        func makeEntry(_ email: String, weekly: Double, weeklyReset: Date? = nil, session: Double, sessionReset: Date? = nil) -> AntigravityLedgerEntry {
            AntigravityLedgerEntry(
                email: email,
                nickname: "",
                planBadge: "GOOGLE AI PRO",
                quotas: [
                    AntigravityLedgerQuota(id: "session", title: "会话", percentRemaining: session, resetsAt: sessionReset),
                    AntigravityLedgerQuota(id: "weekly", title: "每周", percentRemaining: weekly, resetsAt: weeklyReset),
                ],
                capturedAt: now,
                sourceLabel: "Cloud 自动池"
            )
        }

        // a: weekly 50, session 10 (available)
        // b: weekly 50, session 80 (available, wins tie over a on weeklyFirst)
        // c: weekly 0 (past reset -> effective 100%), session 0 (past reset -> effective 100%, available)
        // d: weekly 80, session 2.9 (below 3% -> unavailable, sorted after available)
        // e: weekly 2.5 (below 3%), session 100 (unavailable, sorted after available)
        // f: weekly 3.0, session 3.0 (exact 3% boundary -> available)
        let entries = [
            makeEntry("a@gmail.com", weekly: 50, session: 10),
            makeEntry("b@gmail.com", weekly: 50, session: 80),
            makeEntry("c@gmail.com", weekly: 0, weeklyReset: pastReset, session: 0, sessionReset: pastReset),
            makeEntry("d@gmail.com", weekly: 80, session: 2.9, sessionReset: futureReset),
            makeEntry("e@gmail.com", weekly: 2.5, weeklyReset: futureReset, session: 100),
            makeEntry("f@gmail.com", weekly: 3.0, session: 3.0),
        ]

        let weeklyAll = AntigravityAccountLedger.filteredAndSorted(entries, filter: .all, sort: .weeklyFirst, at: now)
        #expect(weeklyAll.map(\.email) == ["c@gmail.com", "b@gmail.com", "a@gmail.com", "f@gmail.com", "d@gmail.com", "e@gmail.com"])

        let sessionAll = AntigravityAccountLedger.filteredAndSorted(entries, filter: .all, sort: .sessionFirst, at: now)
        #expect(sessionAll.map(\.email) == ["c@gmail.com", "b@gmail.com", "a@gmail.com", "f@gmail.com", "e@gmail.com", "d@gmail.com"])

        let availableOnly = AntigravityAccountLedger.filteredAndSorted(entries, filter: .available, sort: .weeklyFirst, at: now)
        #expect(availableOnly.map(\.email) == ["c@gmail.com", "b@gmail.com", "a@gmail.com", "f@gmail.com"])

        let depletedOnly = AntigravityAccountLedger.filteredAndSorted(entries, filter: .depleted, sort: .weeklyFirst, at: now)
        #expect(depletedOnly.map(\.email) == ["d@gmail.com", "e@gmail.com"])
        #expect(AntigravityLedgerFilter.depleted.label == "不可用")
    }

    @Test
    func `should detect departed account on switch or sign out with deduplication`() throws {
        // Switch A -> B refreshes A
        #expect(
            AntigravityVaultService.departedEmailToRefresh(
                previousEmail: "Alice@gmail.com",
                newEmail: "bob@gmail.com",
                isSignOutError: false,
                alreadyRefreshedEmail: nil
            ) == "Alice@gmail.com"
        )
        // Same account A -> A (case-insensitive) does not refresh
        #expect(
            AntigravityVaultService.departedEmailToRefresh(
                previousEmail: "Alice@gmail.com",
                newEmail: "alice@gmail.com",
                isSignOutError: false,
                alreadyRefreshedEmail: nil
            ) == nil
        )
        // Sign-out triggers once and deduplicates repeat errors
        #expect(
            AntigravityVaultService.departedEmailToRefresh(
                previousEmail: "Alice@gmail.com",
                newEmail: nil,
                isSignOutError: true,
                alreadyRefreshedEmail: nil
            ) == "Alice@gmail.com"
        )
        #expect(
            AntigravityVaultService.departedEmailToRefresh(
                previousEmail: "Alice@gmail.com",
                newEmail: nil,
                isSignOutError: true,
                alreadyRefreshedEmail: "alice@gmail.com"
            ) == nil
        )
        // Non-sign-out error does not trigger
        #expect(
            AntigravityVaultService.departedEmailToRefresh(
                previousEmail: "Alice@gmail.com",
                newEmail: nil,
                isSignOutError: false,
                alreadyRefreshedEmail: nil
            ) == nil
        )
        // cli-active slot is ignored in both previous and new positions
        #expect(
            AntigravityVaultService.departedEmailToRefresh(
                previousEmail: "cli-active",
                newEmail: "bob@gmail.com",
                isSignOutError: false,
                alreadyRefreshedEmail: nil
            ) == nil
        )
        #expect(
            AntigravityVaultService.departedEmailToRefresh(
                previousEmail: "alice@gmail.com",
                newEmail: "CLI-ACTIVE",
                isSignOutError: false,
                alreadyRefreshedEmail: nil
            ) == nil
        )

        #expect(AntigravityVaultService.isLikelySignOutError(UsageError.authenticationRequired) == true)
        #expect(AntigravityVaultService.isLikelySignOutError(UsageError.executionFailed("Please sign in first")) == true)
        #expect(AntigravityVaultService.isLikelySignOutError(UsageError.executionFailed("未找到登录凭证")) == true)
        #expect(AntigravityVaultService.isLikelySignOutError(UsageError.timeout) == false)
        #expect(AntigravityVaultService.isLikelySignOutError(UsageError.executionFailed("network timeout")) == false)
    }

    @Test
    func `should extract clean OAuth URL from redrawn PTY output and reject duplicate scope`() throws {
        let redrawn = """
        https://accounts.google.com/o/oauth2/auth?access_type=offline&client_id=old&scope=https://www.googleapis.com/auth/flexible-api
        https://accounts.google.com/o/oauth2/auth?access_type=offline&client_id=abc.apps.googleusercontent.com&code_challenge=ch123&code_challenge_method=S256&prompt=consent&redirect_uri=https%3A%2F%2Fantigravity.google%2Foauth-callback&response_type=code&scope=https%3A%2F%2Fwww.googleapis.com%2Fauth%2Fflexible-api&state=st456
        Copy and paste the URL
        """
        let parsed = AntigravityPTYAuthSession.extractOAuthURL(from: redrawn)
        #expect(parsed != nil)
        #expect(parsed?.absoluteString.contains("client_id=abc.apps.googleusercontent.com") == true)
        #expect(AntigravityPTYAuthSession.isValidOAuthURL(parsed!) == true)

        let dupScope = URL(string: "https://accounts.google.com/o/oauth2/auth?client_id=abc&redirect_uri=https%3A%2F%2Fantigravity.google%2Foauth-callback&scope=a&scope=b&state=st")!
        #expect(AntigravityPTYAuthSession.isValidOAuthURL(dupScope) == false)

        let dupInText = """
        https://accounts.google.com/o/oauth2/auth?client_id=abc&redirect_uri=https%3A%2F%2Fantigravity.google%2Foauth-callback&scope=a&scope=b&state=st
        Copy and paste the URL
        """
        #expect(AntigravityPTYAuthSession.extractOAuthURL(from: dupInText) == nil)
    }

    @Test
    @MainActor
    func `should update ledger entry using emailOverride and preserve existing planBadge when CLI omits email and tier`() throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("ai-usage-ledger-test-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let fileURL = tempDir.appendingPathComponent("antigravity-ledger.json")
        let ledger = AntigravityAccountLedger(fileURL: fileURL)

        let seedTime = Date(timeIntervalSince1970: 1_800_000_000)
        ledger.recordVaultUpdate(
            email: "jcj@example.com",
            planBadge: "GOOGLE AI PRO",
            quotas: [
                AntigravityLedgerQuota(id: "session", title: "会话", percentRemaining: 48),
                AntigravityLedgerQuota(id: "weekly", title: "每周", percentRemaining: 86),
            ],
            capturedAt: seedTime,
            sourceLabel: "官方 CLI"
        )

        let laterTime = seedTime.addingTimeInterval(300)
        let cliSnapshot = UsageSnapshot(
            providerId: "antigravity",
            quotas: [
                UsageQuota(percentRemaining: 83, quotaType: .session, providerId: "antigravity"),
                UsageQuota(percentRemaining: 95, quotaType: .weekly, providerId: "antigravity"),
            ],
            capturedAt: laterTime,
            accountEmail: nil,
            accountTier: nil
        )

        ledger.record(
            snapshot: cliSnapshot,
            sourceLabel: "官方 CLI",
            emailOverride: "jcj@example.com",
            planBadgeOverride: nil
        )

        let entry = ledger.entries.first { $0.email == "jcj@example.com" }
        #expect(entry != nil)
        #expect(entry?.planBadge == "GOOGLE AI PRO")
        #expect(entry?.sessionRemaining(at: laterTime) == 83)
        #expect(entry?.weeklyRemaining(at: laterTime) == 95)
        #expect(ledger.activeEmail == "jcj@example.com")
    }

    @Test
    @MainActor
    func `should clear activeEmail while preserving ledger entries on sign-out`() throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("ai-usage-ledger-signout-test-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let fileURL = tempDir.appendingPathComponent("antigravity-ledger.json")
        let ledger = AntigravityAccountLedger(fileURL: fileURL)

        let seedTime = Date(timeIntervalSince1970: 1_800_000_000)
        ledger.recordVaultUpdate(
            email: "one7omni@gmail.com",
            planBadge: "GOOGLE AI PRO",
            quotas: [
                AntigravityLedgerQuota(id: "session", title: "会话", percentRemaining: 40),
                AntigravityLedgerQuota(id: "weekly", title: "每周", percentRemaining: 74),
            ],
            capturedAt: seedTime,
            sourceLabel: "官方 CLI"
        )
        #expect(ledger.activeEmail == "one7omni@gmail.com")

        ledger.clearActiveEmail()

        #expect(ledger.activeEmail == nil)
        #expect(ledger.entries.count == 1)
        #expect(ledger.entries.first?.email == "one7omni@gmail.com")
        #expect(ledger.entries.first?.sessionRemaining(at: seedTime) == 40)
        #expect(ledger.entries.first?.weeklyRemaining(at: seedTime) == 74)
    }
}
