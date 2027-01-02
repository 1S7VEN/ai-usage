import Foundation
import Observation

/// What Settings says about updates: the version you're on, and the one ready
/// to install. The Updates page and the sidebar footer print this, so they
/// never disagree.
struct UpdateStatus: Equatable {
    let currentVersion: String
    /// The update Sparkle or GitHub Releases found — `nil` when none was found.
    let availableVersion: String?

    /// The Updates page's subtitle (default Chinese for backward test compatibility).
    var summary: String { summary(isEnglish: false) }

    func summary(isEnglish: Bool) -> String {
        guard let availableVersion else {
            return isEnglish ? "Current version: \(currentVersion)." : "当前版本：\(currentVersion)。"
        }
        return isEnglish
            ? "Current version: \(currentVersion). Version \(availableVersion) is ready."
            : "当前版本：\(currentVersion)。版本 \(availableVersion) 已就绪，可安装更新。"
    }

    /// The sidebar footer.
    var footer: String { footer(isEnglish: false) }

    func footer(isEnglish: Bool) -> String {
        guard let availableVersion else {
            return isEnglish ? "v\(currentVersion) · Up to date" : "v\(currentVersion) · 已是最新"
        }
        return isEnglish ? "v\(currentVersion) · Update \(availableVersion)" : "v\(currentVersion) · 有新版本 \(availableVersion)"
    }

    /// The title of the card that checks or installs.
    var actionTitle: String { actionTitle(isEnglish: false) }

    func actionTitle(isEnglish: Bool) -> String {
        guard let availableVersion else {
            return isEnglish ? "Check for Updates" : "检查更新"
        }
        return isEnglish ? "Version \(availableVersion) available" : "新版本 \(availableVersion) 可用"
    }

    /// Its button.
    var buttonTitle: String { buttonTitle(isEnglish: false) }

    func buttonTitle(isEnglish: Bool) -> String {
        if availableVersion == nil {
            return isEnglish ? "Check Now" : "立即检查"
        }
        return isEnglish ? "Install Update" : "安装更新"
    }

    /// Compares semantic versions like `"v1.4.0"` vs `"1.3.9"`.
    static func isNewerVersion(_ candidate: String, than current: String) -> Bool {
        func parts(_ raw: String) -> [Int] {
            let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            let stripped = (trimmed.hasPrefix("v") || trimmed.hasPrefix("V"))
                ? String(trimmed.dropFirst())
                : trimmed
            return stripped
                .split(separator: ".")
                .map { segment in
                    let digits = segment.prefix { $0.isNumber }
                    return Int(digits) ?? 0
                }
        }
        let a = parts(candidate)
        let b = parts(current)
        let count = max(a.count, b.count)
        for i in 0..<count {
            let av = i < a.count ? a[i] : 0
            let bv = i < b.count ? b[i] : 0
            if av != bv { return av > bv }
        }
        return false
    }
}

extension UpdateStatus {
    /// The version this app is.
    static var installedVersion: String {
        Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.0.0"
    }

    /// No updater (a build without Sparkle): only the version you're on.
    static var installed: UpdateStatus { UpdateStatus(currentVersion: installedVersion, availableVersion: nil) }
}

#if ENABLE_SPARKLE
extension UpdateStatus {
    /// What the updater found.
    @MainActor
    init(updater: SparkleUpdater?) {
        self.init(currentVersion: Self.installedVersion,
                  availableVersion: updater?.isUpdateAvailable == true ? updater?.availableVersion : nil)
    }
}
#endif

/// Read-only checker against GitHub Releases (`1S7VEN/ai-usage/releases/latest`).
@MainActor
@Observable
final class GitHubReleaseChecker {
    static let shared = GitHubReleaseChecker()
    static let latestAPIURL = URL(string: "https://api.github.com/repos/1S7VEN/ai-usage/releases/latest")!
    static let releasesPageURL = URL(string: "https://github.com/1S7VEN/ai-usage/releases")!
    static let repositoryURL = URL(string: "https://github.com/1S7VEN/ai-usage")!

    private(set) var isChecking = false
    private(set) var hasCheckedOnce = false
    private(set) var latestVersion: String?
    private(set) var hasUpdate = false
    private(set) var releaseTitle: String?
    private(set) var releaseNotes: String?
    private(set) var releaseURL: URL?
    private(set) var dmgDownloadURL: URL?
    private(set) var publishedAt: Date?
    private(set) var lastCheckedAt: Date?
    private(set) var errorMessage: String?

    var currentStatus: UpdateStatus {
        UpdateStatus(
            currentVersion: UpdateStatus.installedVersion,
            availableVersion: hasUpdate ? latestVersion : nil
        )
    }

    private struct GitHubAsset: Decodable {
        let name: String
        let browserDownloadURL: URL
        enum CodingKeys: String, CodingKey {
            case name
            case browserDownloadURL = "browser_download_url"
        }
    }

    private struct GitHubReleasePayload: Decodable {
        let tagName: String
        let name: String?
        let body: String?
        let htmlURL: URL
        let publishedAt: String?
        let assets: [GitHubAsset]?
        enum CodingKeys: String, CodingKey {
            case tagName = "tag_name"
            case name
            case body
            case htmlURL = "html_url"
            case publishedAt = "published_at"
            case assets
        }
    }

    func checkForUpdates() async {
        guard !isChecking else { return }
        isChecking = true
        errorMessage = nil
        defer {
            isChecking = false
            hasCheckedOnce = true
            lastCheckedAt = Date()
        }

        var request = URLRequest(url: Self.latestAPIURL)
        request.timeoutInterval = 10
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        request.setValue("AI-Usage/\(UpdateStatus.installedVersion)", forHTTPHeaderField: "User-Agent")

        do {
            let (data, response) = try await URLSession.shared.data(for: request)
            guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode) else {
                let code = (response as? HTTPURLResponse)?.statusCode ?? -1
                errorMessage = "HTTP \(code)"
                return
            }
            let payload = try JSONDecoder().decode(GitHubReleasePayload.self, from: data)
            let cleaned = payload.tagName.trimmingCharacters(in: .whitespacesAndNewlines)
            let stripped = (cleaned.hasPrefix("v") || cleaned.hasPrefix("V")) ? String(cleaned.dropFirst()) : cleaned
            latestVersion = stripped
            hasUpdate = UpdateStatus.isNewerVersion(stripped, than: UpdateStatus.installedVersion)
            releaseTitle = payload.name
            releaseNotes = payload.body
            releaseURL = payload.htmlURL
            dmgDownloadURL = payload.assets?.first { $0.name.lowercased().hasSuffix(".dmg") }?.browserDownloadURL
                ?? payload.assets?.first { $0.name.lowercased().hasSuffix(".zip") }?.browserDownloadURL
            if let pub = payload.publishedAt {
                publishedAt = ISO8601DateFormatter().date(from: pub)
            }
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}
