import Foundation

/// A version number like "0.1.0" or a tag like "v0.2.0-alpha", compared numerically
/// (0.10.0 > 0.9.0). Pre-release suffixes are ignored for ordering.
public struct AppVersion: Comparable, Sendable, CustomStringConvertible {
    public let components: [Int]

    public init?(_ string: String) {
        var s = string.trimmingCharacters(in: .whitespaces)
        if s.hasPrefix("v") || s.hasPrefix("V") { s.removeFirst() }
        let core = s.split(separator: "-", maxSplits: 1).first.map(String.init) ?? s
        let parts = core.split(separator: ".").map { Int($0) }
        guard !parts.isEmpty, parts.allSatisfy({ $0 != nil }) else { return nil }
        components = parts.compactMap { $0 }
    }

    public static func < (a: AppVersion, b: AppVersion) -> Bool {
        let count = max(a.components.count, b.components.count)
        for i in 0..<count {
            let x = i < a.components.count ? a.components[i] : 0
            let y = i < b.components.count ? b.components[i] : 0
            if x != y { return x < y }
        }
        return false
    }

    public static func == (a: AppVersion, b: AppVersion) -> Bool { !(a < b) && !(b < a) }

    public var description: String { components.map(String.init).joined(separator: ".") }
}

/// A newer release on the public GitHub repo.
public struct AvailableUpdate: Equatable, Sendable {
    public let version: String
    public let pageURL: URL
    /// `Ducky-<version>.zip` and its `.sha256`, when the release has both (needed to install in place).
    public let downloadURL: URL?
    public let checksumURL: URL?

    public init(version: String, pageURL: URL, downloadURL: URL? = nil, checksumURL: URL? = nil) {
        self.version = version
        self.pageURL = pageURL
        self.downloadURL = downloadURL
        self.checksumURL = checksumURL
    }

    /// Whether Ducky can download and install this release itself.
    public var canInstall: Bool { downloadURL != nil && checksumURL != nil }
}

/// When to look for updates again: once a day, or sooner after a failed check (no network yet, GitHub down).
public enum UpdateSchedule {
    /// Wait before the next check, after `failures` failed checks in a row.
    public static func delay(afterFailures failures: Int) -> Duration {
        switch failures {
        case ...0: .seconds(24 * 60 * 60)
        case 1: .seconds(5 * 60)
        case 2: .seconds(15 * 60)
        default: .seconds(60 * 60)
        }
    }
}

/// Asks the public GitHub repo for its latest release. Sends no data about the user or Mac: a
/// plain, unauthenticated request for public release information.
public enum UpdateChecker {
    public static let latestReleaseAPI = URL(string: "https://api.github.com/repos/ForeignerfromJupiter/ducky/releases/latest")!
    public static let releasesPage = URL(string: "https://github.com/ForeignerfromJupiter/ducky/releases/latest")!

    struct Release: Decodable {
        let tag_name: String
        let html_url: URL
        let draft: Bool
        let assets: [Asset]?
    }

    struct Asset: Decodable {
        let name: String
        let browser_download_url: URL
    }

    /// The update if the latest release is newer than `current`; nil if up to date.
    public static func check(current: String, session: URLSession = .shared) async throws -> AvailableUpdate? {
        var request = URLRequest(url: latestReleaseAPI, timeoutInterval: 15)
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        request.setValue("Ducky/\(current)", forHTTPHeaderField: "User-Agent")
        let (data, response) = try await session.data(for: request)
        // Not "up to date": GitHub didn't answer (rate limit, outage, a Wi-Fi login page).
        guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw URLError(.badServerResponse) }
        return try evaluate(data, current: current)
    }

    /// Pure part: decides from the API response body (tested).
    static func evaluate(_ data: Data, current: String) throws -> AvailableUpdate? {
        let release = try JSONDecoder().decode(Release.self, from: data)
        guard !release.draft, let latest = AppVersion(release.tag_name), let installed = AppVersion(current),
              installed < latest else { return nil }
        let zipName = "Ducky-\(latest.description).zip"
        let assets = release.assets ?? []
        // Only GitHub's own download host: a release page can't point the installer elsewhere.
        func url(named name: String) -> URL? {
            assets.first { $0.name == name && $0.browser_download_url.host() == "github.com" && $0.browser_download_url.scheme == "https" }?.browser_download_url
        }
        return AvailableUpdate(version: latest.description, pageURL: release.html_url,
                               downloadURL: url(named: zipName), checksumURL: url(named: zipName + ".sha256"))
    }
}
