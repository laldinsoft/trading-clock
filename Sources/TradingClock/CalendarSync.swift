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
    /// How a request goes out; replaced in tests.
    var transport: (URLRequest) async throws -> (Data, URLResponse) = { try await URLSession.shared.data(for: $0) }
    private var timer: Timer?
    private var lastAttempt: Date?
    private var wakeObserver: NSObjectProtocol?
    /// Bumped by every refresh: a request finishing under an older generation, or for a
    /// key that is no longer the current one, is thrown away.
    private var generation = 0
    private var inFlight: Task<Data, Error>?
    private let cacheURL: URL

    static var cacheURL: URL {
        CalendarOverridesFile.url.deletingLastPathComponent().appendingPathComponent("remote-calendar.json")
    }

    private struct Cache: Codable { var checked: Date; var entries: [RemoteCalendar.Entry] }

    init(cacheURL: URL? = nil) {
        let cacheURL = cacheURL ?? Self.cacheURL
        self.cacheURL = cacheURL
        if let data = try? Data(contentsOf: cacheURL), let c = try? JSONDecoder().decode(Cache.self, from: data) {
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

    /// Checks with the current key. A newer refresh (a key changed or cleared) cancels
    /// this one's request, and its answer is never applied or cached.
    func refresh() async {
        lastAttempt = Date()
        generation += 1
        let mine = generation
        inFlight?.cancel()
        inFlight = nil
        let key = currentKey()
        guard !key.isEmpty else { clear(); return }
        status = "Checking…"
        let request = Task { try await self.fetch(key: key) }
        inFlight = request
        do {
            let data = try await request.value
            // Still the latest refresh, and still the key it asked with?
            guard mine == generation, key == currentKey() else { return }
            inFlight = nil
            let entries = try RemoteCalendar.parse(data)
            remote = RemoteCalendar.overrides(from: entries)
            lastChecked = Date()
            status = "\(remote.closed.count) closures, \(remote.earlyClose.count) early closes listed"
            let cache = Cache(checked: Date(), entries: entries)
            try? FileManager.default.createDirectory(at: cacheURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? JSONEncoder().encode(cache).write(to: cacheURL)
            onChange?()
        } catch {
            guard mine == generation else { return }
            inFlight = nil
            status = "Failed: \(error.localizedDescription)"
        }
    }

    private func currentKey() -> String { key().trimmingCharacters(in: .whitespacesAndNewlines) }

    /// With no key, nothing from Polygon stays in force: the cached closures go too.
    private func clear() {
        status = "Not configured"
        let had = !remote.closed.isEmpty || !remote.earlyClose.isEmpty || lastChecked != nil
        remote = NYSECalendar.Overrides()
        lastChecked = nil
        try? FileManager.default.removeItem(at: cacheURL)
        if had { onChange?() }
    }

    /// The key goes in an `Authorization: Bearer` header, so it isn't in the URL. If the
    /// server refuses that, the request is made once more with the key as `apiKey` in the
    /// query, the form 0.3.0 used.
    private func fetch(key: String) async throws -> Data {
        var request = URLRequest(url: RemoteCalendar.endpoint, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 30)
        request.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
        let (data, response) = try await transport(request)
        let code = (response as? HTTPURLResponse)?.statusCode ?? 0
        if code == 200 { return data }
        guard code == 401 || code == 403 else { throw URLError(.badServerResponse, userInfo: [NSLocalizedDescriptionKey: "HTTP \(code)"]) }
        try Task.checkCancellation()
        var comps = URLComponents(url: RemoteCalendar.endpoint, resolvingAgainstBaseURL: false)!
        comps.queryItems = [URLQueryItem(name: "apiKey", value: key)]
        let (data2, response2) = try await transport(URLRequest(url: comps.url!))
        let code2 = (response2 as? HTTPURLResponse)?.statusCode ?? 0
        guard code2 == 200 else { throw URLError(.badServerResponse, userInfo: [NSLocalizedDescriptionKey: "HTTP \(code2)"]) }
        return data2
    }
}
