import Foundation
import TradingClockCore
import XCTest
@testable import TradingClock

/// QA round 2: the Polygon key's saving (F1, F2), stale Polygon answers (F3), and no
/// bells for time asleep (F4).
@MainActor
final class PolygonKeyPersistenceTests: XCTestCase {
    private let suite = "com.laldinsoft.trading-clock.tests.r2-key"
    private var d: UserDefaults!

    override func setUp() async throws {
        d = UserDefaults(suiteName: suite)
        d.removePersistentDomain(forName: suite)
    }

    override func tearDown() async throws { d.removePersistentDomain(forName: suite) }

    /// A new `AppSettings` from the same defaults and store: what the next launch sees.
    private func launch(_ store: MemorySecret) -> AppSettings { AppSettings(defaults: d, secret: store) }

    // MARK: F1 · a failed save is shown and not kept

    func testAFailedAddKeepsTheFieldEmptyAndSaysWhy() {
        let store = MemorySecret()
        let s = launch(store)
        store.fails = true
        s.polygonAPIKey = "new-key"
        XCTAssertEqual(s.polygonAPIKey, "", "the field keeps the last saved value")
        XCTAssertTrue(s.polygonKeyError?.hasPrefix("The key wasn't changed. Keychain error: ") == true, s.polygonKeyError ?? "nil")
        XCTAssertNil(d.string(forKey: PolygonKey.legacyDefaultsKey), "no plain-text fallback")
        store.fails = false
        XCTAssertEqual(launch(store).polygonAPIKey, "")
    }

    func testAFailedReplaceKeepsTheOldKey() {
        let store = MemorySecret("old")
        let s = launch(store)
        store.fails = true
        s.polygonAPIKey = "new"
        XCTAssertEqual(s.polygonAPIKey, "old")
        XCTAssertNotNil(s.polygonKeyError)
        store.fails = false
        XCTAssertEqual(launch(store).polygonAPIKey, "old")
    }

    func testAFailedClearKeepsTheKeyAndSaysSo() {
        let store = MemorySecret("old")
        let s = launch(store)
        store.fails = true
        s.polygonAPIKey = ""
        XCTAssertEqual(s.polygonAPIKey, "old", "not shown as cleared when it wasn't")
        XCTAssertNotNil(s.polygonKeyError)
    }

    func testASuccessfulSaveClearsTheError() {
        let store = MemorySecret()
        let s = launch(store)
        store.fails = true
        s.polygonAPIKey = "a"
        store.fails = false
        s.polygonAPIKey = "b"
        XCTAssertNil(s.polygonKeyError)
        XCTAssertEqual(store.value, "b")
    }

    // MARK: F2 · a cleared or replaced key doesn't come back from 0.3.0's copy

    func testClearingAfterAConflictDoesNotResurrectTheOldPreference() {
        d.set("legacy", forKey: PolygonKey.legacyDefaultsKey)
        let store = MemorySecret("newer")
        let s = launch(store)
        XCTAssertEqual(s.polygonAPIKey, "newer")
        XCTAssertEqual(d.string(forKey: PolygonKey.legacyDefaultsKey), "legacy", "kept until the user acts")
        s.polygonAPIKey = ""
        XCTAssertNil(d.string(forKey: PolygonKey.legacyDefaultsKey), "retired by the user's clear")
        XCTAssertEqual(launch(store).polygonAPIKey, "", "still cleared after a restart")
    }

    func testClearingAfterAFailedMigrationDoesNotResurrect() {
        d.set("legacy", forKey: PolygonKey.legacyDefaultsKey)
        let store = MemorySecret()
        store.fails = true
        let first = launch(store)
        XCTAssertEqual(first.polygonAPIKey, "legacy", "usable this launch")
        XCTAssertEqual(d.string(forKey: PolygonKey.legacyDefaultsKey), "legacy", "kept for a retry")
        // The Keychain works again; the user clears the key.
        store.fails = false
        first.polygonAPIKey = ""
        XCTAssertNil(d.string(forKey: PolygonKey.legacyDefaultsKey))
        XCTAssertEqual(launch(store).polygonAPIKey, "")
    }

    func testAFailedMigrationIsRetriedAtTheNextLaunch() {
        d.set("legacy", forKey: PolygonKey.legacyDefaultsKey)
        let store = MemorySecret()
        store.fails = true
        _ = launch(store)
        store.fails = false
        XCTAssertEqual(launch(store).polygonAPIKey, "legacy")
        XCTAssertEqual(store.value, "legacy")
        XCTAssertNil(d.string(forKey: PolygonKey.legacyDefaultsKey), "moved now")
    }

    func testReplacingRetiresTheOldPreferenceToo() {
        d.set("legacy", forKey: PolygonKey.legacyDefaultsKey)
        let store = MemorySecret("newer")
        let s = launch(store)
        s.polygonAPIKey = "newest"
        XCTAssertNil(d.string(forKey: PolygonKey.legacyDefaultsKey))
        XCTAssertEqual(launch(store).polygonAPIKey, "newest")
    }
}

// MARK: F3 · stale answers

@MainActor
final class CalendarSyncOrderTests: XCTestCase {
    private var dir: URL!
    private var key = "k1"
    private var holds: [String: CheckedContinuation<Void, Never>] = [:]
    private var calls: [String] = []

    override func setUp() async throws {
        dir = FileManager.default.temporaryDirectory.appendingPathComponent("CalendarSyncOrder-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        key = "k1"; holds = [:]; calls = []
    }

    override func tearDown() async throws { try? FileManager.default.removeItem(at: dir) }

    private var cache: URL { dir.appendingPathComponent("remote-calendar.json") }

    /// A sync whose requests wait until released, each answering with one closure on a
    /// date that names the key it was asked with.
    private func makeSync() -> CalendarSync {
        let s = CalendarSync(cacheURL: cache)
        s.key = { [unowned self] in self.key }
        s.transport = { [unowned self] request in
            let auth = request.value(forHTTPHeaderField: "Authorization") ?? ""
            let k = String(auth.dropFirst("Bearer ".count))
            await MainActor.run { self.calls.append(k) }
            await withCheckedContinuation { c in Task { @MainActor in self.holds[k] = c } }
            let date = k == "k1" ? "2026-12-03" : "2026-12-04"
            let body = #"[{"date":"\#(date)","exchange":"NYSE","name":"x","status":"closed"}]"#
            return (Data(body.utf8), HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!)
        }
        return s
    }

    private func until(_ condition: () -> Bool) async {
        for _ in 0..<2000 where !condition() { await Task.yield(); try? await Task.sleep(nanoseconds: 1_000_000) }
        XCTAssertTrue(condition(), "timed out")
    }

    private func release(_ k: String) { holds.removeValue(forKey: k)?.resume() }

    func testClearingWhileFetchingLeavesNothing() async {
        let s = makeSync()
        let first = Task { await s.refresh() }
        await until { self.holds["k1"] != nil }
        key = ""
        await s.refresh()
        XCTAssertEqual(s.remote.closed, [])
        XCTAssertFalse(FileManager.default.fileExists(atPath: cache.path))
        release("k1")
        await first.value
        XCTAssertEqual(s.remote.closed, [], "the old answer is not applied")
        XCTAssertFalse(FileManager.default.fileExists(atPath: cache.path), "nor cached")
        XCTAssertEqual(s.status, "Not configured")
    }

    func testTwoKeysAnsweringOutOfOrder() async {
        let s = makeSync()
        let first = Task { await s.refresh() }
        await until { self.holds["k1"] != nil }
        key = "k2"
        let second = Task { await s.refresh() }
        await until { self.holds["k2"] != nil }
        release("k2")
        await second.value
        XCTAssertEqual(s.remote.closed, ["2026-12-04"])
        release("k1")  // the older request answers last
        await first.value
        XCTAssertEqual(s.remote.closed, ["2026-12-04"], "the newer key's answer stands")
        let cached = (try? String(contentsOf: cache, encoding: .utf8)) ?? ""
        XCTAssertTrue(cached.contains("2026-12-04") && !cached.contains("2026-12-03"), cached)
    }

    func testTheLatestAnswerIsApplied() async {
        let s = makeSync()
        let t = Task { await s.refresh() }
        await until { self.holds["k1"] != nil }
        release("k1")
        await t.value
        XCTAssertEqual(s.remote.closed, ["2026-12-03"])
        XCTAssertTrue(FileManager.default.fileExists(atPath: cache.path))
    }
}

// MARK: F4 · the model across sleep

@MainActor
final class SleepWakeTests: XCTestCase {
    func testSleepAndWakeResetTheCursor() {
        let model = ClockModel(settings: AppSettings.shared)
        model.refreshChips()  // a tick
        XCTAssertNotNil(model.cursor.last)
        model.systemWillSleep()
        XCTAssertTrue(model.cursor.suspended)
        XCTAssertNil(model.cursor.last)
        model.refreshChips()  // a tick while suspended keeps no cursor
        XCTAssertNil(model.cursor.last)
        model.systemDidWake()
        XCTAssertFalse(model.cursor.suspended)
        XCTAssertNil(model.cursor.last)
        model.refreshChips()  // the first tick after wake only sets it
        XCTAssertNotNil(model.cursor.last)
    }
}
