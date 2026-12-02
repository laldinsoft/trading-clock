import AppKit
import Foundation
import Observation
import TradingClockCore

/// Optional online check of closures and early closes through Polygon.io (free key).
/// Runs at launch and every six hours, counting time asleep (a check is made on wake
/// when one is due); the last good result is cached on disk so an offline launch still
/// has it. The rule-based calendar is always the fallback.
@Observable
@MainActor
final class CalendarSync {
    static let interval: TimeInterval = 6 * 3600

    private(set) var status = "Not configured"
    private(set) var lastChecked: Date?
    private(set) var remote = NYSECalendar.Overrides()
    var onChange: (() -> Void)?
    /// The key, read when a check runs.
    var key: () -> String = { AppSettings.shared.polygonAPIKey }
    private var timer: Timer?
    private var lastAttempt: Date?
    private var wakeObserver: NSObjectProtocol?

    static var cacheURL: URL {
        CalendarOverridesFile.url.deletingLastPathComponent().appendingPathComponent("remote-calendar.json")
    }

    private struct Cache: Codable { var checked: Date; var entries: [RemoteCalendar.Entry] }

    init() {
        if let data = try? Data(contentsOf: Self.cacheURL), let c = try? JSONDecoder().decode(Cache.self, from: data) {
            remote = RemoteCalendar.overrides(from: c.entries)
            lastChecked = c.checked
            status = "Cached \(c.entries.count) entries"
        }
    }

    func start() {
        timer?.invalidate()
        // A short timer and a due check, rather than a six-hour timer, which would not
        // count the time the Mac sleeps.
        timer = Timer.scheduledTimer(withTimeInterval: 15 * 60, repeats: true) { [weak self] _ in
            Task { @MainActor in await self?.refreshIfDue() }
        }
        wakeObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in await self?.refreshIfDue() }
        }
        Task { await refresh() }
    }

    func refreshIfDue() async {
        guard Schedule.isDue(last: lastAttempt, now: Date(), interval: Self.interval) else { return }
        await refresh()
    }

    func refresh() async {
        lastAttempt = Date()
        let key = key().trimmingCharacters(in: .whitespacesAndNewlines)
        guard !key.isEmpty else { clear(); return }
        status = "Checking…"
        do {
            let data = try await fetch(key: key)
            let entries = try RemoteCalendar.parse(data)
            remote = RemoteCalendar.overrides(from: entries)
            lastChecked = Date()
            status = "\(remote.closed.count) closures, \(remote.earlyClose.count) early closes listed"
            let cache = Cache(checked: Date(), entries: entries)
            try? FileManager.default.createDirectory(at: Self.cacheURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? JSONEncoder().encode(cache).write(to: Self.cacheURL)
            onChange?()
        } catch {
            status = "Failed: \(error.localizedDescription)"
        }
    }

    /// With no key, nothing from Polygon stays in force: the cached closures go too.
    private func clear() {
        status = "Not configured"
        let had = !remote.closed.isEmpty || !remote.earlyClose.isEmpty || lastChecked != nil
        remote = NYSECalendar.Overrides()
        lastChecked = nil
        try? FileManager.default.removeItem(at: Self.cacheURL)
        if had { onChange?() }
    }

    /// The key goes in an `Authorization: Bearer` header, so it isn't in the URL. If the
    /// server refuses that, the request is made once more with the key as `apiKey` in the
    /// query, the form 0.3.0 used.
    private func fetch(key: String) async throws -> Data {
        var request = URLRequest(url: RemoteCalendar.endpoint, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 30)
        request.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
        let (data, response) = try await URLSession.shared.data(for: request)
        let code = (response as? HTTPURLResponse)?.statusCode ?? 0
        if code == 200 { return data }
        guard code == 401 || code == 403 else { throw URLError(.badServerResponse, userInfo: [NSLocalizedDescriptionKey: "HTTP \(code)"]) }
        var comps = URLComponents(url: RemoteCalendar.endpoint, resolvingAgainstBaseURL: false)!
        comps.queryItems = [URLQueryItem(name: "apiKey", value: key)]
        let (data2, response2) = try await URLSession.shared.data(from: comps.url!)
        let code2 = (response2 as? HTTPURLResponse)?.statusCode ?? 0
        guard code2 == 200 else { throw URLError(.badServerResponse, userInfo: [NSLocalizedDescriptionKey: "HTTP \(code2)"]) }
        return data2
    }
}
