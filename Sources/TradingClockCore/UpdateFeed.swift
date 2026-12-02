import Foundation

/// A release version: "0.3.0", "v1.2" (= 1.2.0). Numbers only; anything else (a
/// pre-release suffix, junk) is not a version the updater will act on.
public struct AppVersion: Comparable, CustomStringConvertible, Sendable {
    public let parts: [Int]

    public init?(_ text: String) {
        var s = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if s.hasPrefix("v") || s.hasPrefix("V") { s.removeFirst() }
        let pieces = s.split(separator: ".", omittingEmptySubsequences: false)
        guard (1...4).contains(pieces.count) else { return nil }
        var parts: [Int] = []
        for p in pieces {
            guard !p.isEmpty, p.allSatisfy(\.isASCII), p.allSatisfy(\.isNumber), let n = Int(p) else { return nil }
            parts.append(n)
        }
        while parts.count < 3 { parts.append(0) }
        self.parts = parts
    }

    public var description: String {
        var p = parts
        while p.count > 3, p.last == 0 { p.removeLast() }
        return p.map(String.init).joined(separator: ".")
    }

    public static func < (a: AppVersion, b: AppVersion) -> Bool {
        for i in 0..<max(a.parts.count, b.parts.count) {
            let x = i < a.parts.count ? a.parts[i] : 0, y = i < b.parts.count ? b.parts[i] : 0
            if x != y { return x < y }
        }
        return false
    }

    public static func == (a: AppVersion, b: AppVersion) -> Bool { !(a < b) && !(b < a) }
}

/// The newest release as GitHub's `releases/latest` describes it.
public struct ReleaseInfo: Equatable, Sendable {
    public let version: AppVersion
    public let tag: String
    public let diskImage: URL
    public let checksum: URL
    public let page: URL?

    public static let diskImageName = "TradingClock.dmg"
    public static let checksumName = "TradingClock.dmg.sha256"
}

public enum UpdateFeed {
    /// The repository's latest published release (drafts and pre-releases are excluded
    /// by GitHub). No key: the public API allows 60 requests an hour per address, and
    /// the app asks about once a day.
    public static let latestURL = URL(string: "https://api.github.com/repos/laldinsoft/trading-clock/releases/latest")!
    public static let releasesPage = URL(string: "https://github.com/laldinsoft/trading-clock/releases/latest")!

    public enum ParseError: Error, Equatable, LocalizedError {
        case notARelease, badVersion(String), missingAsset(String)
        public var errorDescription: String? {
            switch self {
            case .notARelease: return "The release feed could not be read."
            case .badVersion(let tag): return "The latest release has no plain version number (\(tag))."
            case .missingAsset(let name): return "The latest release has no \(name)."
            }
        }
    }

    private struct Wire: Decodable {
        struct Asset: Decodable { let name: String; let browser_download_url: String }
        let tag_name: String
        let draft: Bool?
        let prerelease: Bool?
        let html_url: String?
        let assets: [Asset]
    }

    public static func parse(_ data: Data) throws -> ReleaseInfo {
        guard let wire = try? JSONDecoder().decode(Wire.self, from: data), wire.draft != true, wire.prerelease != true else {
            throw ParseError.notARelease
        }
        guard let version = AppVersion(wire.tag_name) else { throw ParseError.badVersion(wire.tag_name) }
        func asset(_ name: String) throws -> URL {
            guard let a = wire.assets.first(where: { $0.name == name }), let url = URL(string: a.browser_download_url),
                  ["https", "file"].contains(url.scheme?.lowercased() ?? "") else {
                throw ParseError.missingAsset(name)
            }
            return url
        }
        return ReleaseInfo(version: version, tag: wire.tag_name,
                           diskImage: try asset(ReleaseInfo.diskImageName),
                           checksum: try asset(ReleaseInfo.checksumName),
                           page: wire.html_url.flatMap(URL.init(string:)))
    }

    /// The hex digest from a `shasum -a 256` line ("<64 hex>  TradingClock.dmg"), lower-cased.
    public static func parseChecksum(_ text: String) -> String? {
        guard let first = text.split(whereSeparator: \.isWhitespace).first else { return nil }
        let hex = first.lowercased()
        guard hex.count == 64, hex.allSatisfy({ $0.isHexDigit && $0.isASCII }) else { return nil }
        return hex
    }
}

/// When an automatic install may relaunch the clock without getting in the trader's way.
public enum UpdateTiming {
    /// Never during regular hours, and never within `margin` of the next bell.
    public static func isQuiet(phase: SessionPhase, secondsToNextBoundary: TimeInterval?, margin: TimeInterval = 10 * 60) -> Bool {
        guard phase != .regular else { return false }
        guard let s = secondsToNextBoundary else { return true }
        return s > margin
    }

    /// Whether a check is due: none yet, or the last was at least `interval` ago (or in
    /// the future, after a clock change).
    public static func checkIsDue(last: Date?, now: Date, interval: TimeInterval = 24 * 3600) -> Bool {
        guard let last else { return true }
        let elapsed = now.timeIntervalSince(last)
        return elapsed >= interval || elapsed < 0
    }
}
