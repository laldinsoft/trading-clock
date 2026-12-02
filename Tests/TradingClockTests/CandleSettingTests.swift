import Foundation
import XCTest
@testable import TradingClock

/// 0.3.0's single "candleTickMinutes" (0, 5 or 15) becomes a timeframe and an on/off tick.
@MainActor
final class CandleSettingTests: XCTestCase {
    private let suite = "com.laldinsoft.trading-clock.tests.candle"
    private var d: UserDefaults!

    override func setUp() async throws {
        d = UserDefaults(suiteName: suite)
        d.removePersistentDomain(forName: suite)
    }

    override func tearDown() async throws { d.removePersistentDomain(forName: suite) }

    func testFifteenMinuteTickCarriesOver() {
        d.set(15, forKey: "candleTickMinutes")
        XCTAssertTrue(AppSettings.migrateCandle(d) == (15, true))
        XCTAssertEqual(d.integer(forKey: "candleMinutes"), 15)
        XCTAssertEqual(d.integer(forKey: "candleTickMinutes"), 15, "left for an older copy")
    }

    func testOffBecomesFiveMinutesWithTheTickOff() {
        d.set(0, forKey: "candleTickMinutes")
        XCTAssertTrue(AppSettings.migrateCandle(d) == (5, false))
    }

    func testFreshInstall() {
        XCTAssertTrue(AppSettings.migrateCandle(d) == (5, false))
    }

    func testMigratesOnceThenReadsTheNewKeys() {
        d.set(5, forKey: "candleTickMinutes")
        _ = AppSettings.migrateCandle(d)
        d.set(60, forKey: "candleMinutes")
        d.set(false, forKey: "candleTick")
        XCTAssertTrue(AppSettings.migrateCandle(d) == (60, false))
    }

    func testAnUnknownTimeframeFallsBackToFive() {
        d.set(7, forKey: "candleMinutes")
        d.set(true, forKey: "candleTick")
        XCTAssertTrue(AppSettings.migrateCandle(d) == (5, true))
    }
}
