import Foundation
import SwiftUI

public struct AppReleaseInfo: Equatable, Sendable {
    public let version: String
    public let title: String
    public let notes: String
    public let downloadURL: URL
}

@MainActor
public final class UpdateChecker: ObservableObject {
    public static let shared = UpdateChecker()

    public static var currentVersion: String {
        Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "0.0.0"
    }

    @Published public var availableRelease: AppReleaseInfo? = nil
    @Published public var isChecking: Bool = false
    @Published public var lastCheckMessage: String? = nil

    /// macOS 端由 App 层注入 Sparkle 更新检查动作；为空时回退到 GitHub 发布页探测。
    public var externalUpdateCheck: (() -> Void)?

    private var hasCheckedOnLaunch = false

    private init() {}

    public func checkOnLaunchIfNeeded() {
        guard !hasCheckedOnLaunch else { return }
        hasCheckedOnLaunch = true
        Task { await checkForUpdates(manual: false) }
    }

    public func checkForUpdates(manual: Bool) async {
        guard !isChecking else { return }
        isChecking = true
        if manual { lastCheckMessage = nil }
        defer { isChecking = false }

        // Primary: follow https://github.com/mrj888/EchoRead/releases/latest redirect (no API rate limit!)
        if let latest = await fetchLatestViaRedirect() {
            if Self.isNewer(remote: latest.version, current: Self.currentVersion) {
                availableRelease = latest
            } else if manual {
                lastCheckMessage = L10n.t("当前已是最新版本 v\(Self.currentVersion)", "You're on the latest version v\(Self.currentVersion)")
            }
            return
        }

        // Secondary fallback: GitHub Releases JSON API
        if let latest = await fetchLatestViaAPI() {
            if Self.isNewer(remote: latest.version, current: Self.currentVersion) {
                availableRelease = latest
            } else if manual {
                lastCheckMessage = L10n.t("当前已是最新版本 v\(Self.currentVersion)", "You're on the latest version v\(Self.currentVersion)")
            }
            return
        }

        if manual {
            lastCheckMessage = L10n.t("当前离线或网络受限，稍后再试", "Offline or network unavailable")
        }
    }

    private func fetchLatestViaRedirect() async -> AppReleaseInfo? {
        guard let url = URL(string: "https://github.com/mrj888/EchoRead/releases/latest") else { return nil }
        var req = URLRequest(url: url)
        req.httpMethod = "HEAD"
        req.timeoutInterval = 8
        req.setValue("EchoRead/\(Self.currentVersion)", forHTTPHeaderField: "User-Agent")

        do {
            let (_, resp) = try await URLSession.shared.data(for: req)
            guard let http = resp as? HTTPURLResponse,
                  (200...399).contains(http.statusCode),
                  let finalURL = http.url else { return nil }
            let path = finalURL.path
            guard let tagRange = path.range(of: "/releases/tag/") else { return nil }
            let rawTag = String(path[tagRange.upperBound...]).trimmingCharacters(in: CharacterSet(charactersIn: "/ "))
            let version = rawTag.trimmingCharacters(in: CharacterSet(charactersIn: "vV "))
            guard !version.isEmpty else { return nil }
            return AppReleaseInfo(
                version: version,
                title: "v\(version)",
                notes: "",
                downloadURL: finalURL
            )
        } catch {
            return nil
        }
    }

    private func fetchLatestViaAPI() async -> AppReleaseInfo? {
        guard let url = URL(string: "https://api.github.com/repos/mrj888/EchoRead/releases/latest") else { return nil }
        var req = URLRequest(url: url)
        req.timeoutInterval = 6
        req.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        req.setValue("EchoRead/\(Self.currentVersion)", forHTTPHeaderField: "User-Agent")

        do {
            let (data, resp) = try await URLSession.shared.data(for: req)
            guard let http = resp as? HTTPURLResponse, http.statusCode == 200 else { return nil }
            struct GHRelease: Decodable {
                let tag_name: String
                let name: String?
                let body: String?
                let html_url: String
            }
            let decoded = try JSONDecoder().decode(GHRelease.self, from: data)
            let remoteVer = decoded.tag_name.trimmingCharacters(in: CharacterSet(charactersIn: "vV "))
            guard let dlURL = URL(string: decoded.html_url) else { return nil }
            return AppReleaseInfo(
                version: remoteVer,
                title: decoded.name ?? "v\(remoteVer)",
                notes: decoded.body ?? "",
                downloadURL: dlURL
            )
        } catch {
            return nil
        }
    }

    public static func isNewer(remote: String, current: String) -> Bool {
        let r = remote.split(separator: ".").compactMap { Int($0) }
        let c = current.split(separator: ".").compactMap { Int($0) }
        let count = max(r.count, c.count)
        for i in 0..<count {
            let rv = i < r.count ? r[i] : 0
            let cv = i < c.count ? c[i] : 0
            if rv != cv { return rv > cv }
        }
        return false
    }
}
