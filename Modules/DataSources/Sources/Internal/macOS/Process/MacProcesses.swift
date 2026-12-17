#if os(macOS)
import CFNetwork
import Foundation

/// What the Mac answers about programs: a CLI found through the login shell's
/// `PATH`, a script started by `sh`, a variable read from the person's login
/// shell, and a child given the tool folders and ended with `SIGTERM` then
/// `SIGKILL`.
struct MacProcesses: InstalledPrograms, ScriptStart, LoginShell, ChildLaunch {
    /// The app's own environment, which a child's starts from.
    var appEnvironment: @Sendable () -> [String: String] = { ProcessInfo.processInfo.environment }

    func find(_ name: String) -> String? {
        BinaryLocator.which(name)
    }

    // A script is a path, not shell source; positional argv preserves spaces,
    // quotes and metacharacters in the resolved filename.
    func command(_ path: String) -> [String] {
        ["/bin/sh", "-c", "exec \"$1\"", "claudebar-script", path]
    }

    func command(printing variable: String, between begin: String, and end: String) -> [String] {
        let preferred = ProcessInfo.processInfo.environment["SHELL"] ?? ""
        let binary = preferred.isEmpty ? "/bin/zsh" : preferred
        // An interactive login shell sources both rc and profile files.
        return [binary, "-l", "-i", "-c", "printf '\(begin)%s\(end)\\n' \"$\(variable)\""]
    }

    /// The app's environment with the tool folders on `PATH` (launchd gives
    /// an app a minimal one), then the call's changes.
    func environment(for path: String, _ change: ProcessEnvironment) -> [String: String] {
        var env = ChildEnvironment.exactNames(appEnvironment(), program: path, defaultPath: "/usr/bin:/bin:/usr/sbin:/sbin",
                                              toolFolders: BinaryLocator.commonPaths, change: change)
        let proxyKeys = ["HTTP_PROXY", "HTTPS_PROXY", "ALL_PROXY", "http_proxy", "https_proxy", "all_proxy"]
        let hasProxy = proxyKeys.contains { !(env[$0]?.isEmpty ?? true) }
        if !hasProxy {
            for (key, value) in Self.systemProxyEnvironment() {
                env[key] = value
            }
        }
        if URL(fileURLWithPath: path).lastPathComponent == "agy" {
            var parts = (env["GODEBUG"] ?? "")
                .split(separator: ",")
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !$0.isEmpty }
            for flag in ["http2client=0", "tlsmlkem=0"] where !parts.contains(flag) {
                parts.append(flag)
            }
            env["GODEBUG"] = parts.joined(separator: ",")
        }
        return env
    }

    private static func systemProxyEnvironment() -> [String: String] {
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

    // Asked to stop (`SIGTERM`), then killed after two seconds (#550).
    var stopGrace: Duration? { .seconds(2) }
}
#endif
