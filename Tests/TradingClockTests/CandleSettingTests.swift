import Foundation
import XCTest
@testable import TradingClock
import TradingClockCore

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

    // MARK: The live candle's settings

    private func settings() -> AppSettings { AppSettings(defaults: d, secret: MemorySecret()) }

    func testTheNewTimeframesAreKept() {
        for m in [2, 10] {
            d.set(m, forKey: "candleMinutes")
            XCTAssertEqual(settings().candleMinutes, m)
        }
    }

    func testSavedCandleChoicesAreKept() {
        d.set(15, forKey: "candleMinutes")
        d.set(true, forKey: "candleTick")
        d.set(false, forKey: "candleCountdown")
        let s = settings()
        XCTAssertEqual(s.candleMinutes, 15)
        XCTAssertTrue(s.candleTick)
        XCTAssertFalse(s.candleCountdown)
    }

    func testTheLiveCandleIsOffByDefault() {
        let s = settings()
        XCTAssertFalse(s.liveCandle)
        XCTAssertEqual(s.candleHours, .stocksAndFutures)
        XCTAssertEqual(s.hourlyAlignment, .clockHour)
        XCTAssertFalse(s.lineOptions.liveCandle)
        XCTAssertEqual(s.lineOptions.hourly, .clockHour)
        XCTAssertTrue(s.candleCountdown, "the countdown's own default is unchanged")
    }

    func testTheLiveCandleSettingsAreSaved() {
        let s = settings()
        s.liveCandle = true
        s.candleHours = .always
        s.hourlyAlignment = .sessionOpen
        let again = settings()
        XCTAssertTrue(again.liveCandle)
        XCTAssertEqual(again.candleHours, .always)
        XCTAssertEqual(again.hourlyAlignment, .sessionOpen)
        XCTAssertTrue(again.lineOptions.liveCandle)
        XCTAssertEqual(again.lineOptions.hourly, .sessionOpen)
        s.candleHours = .stocks
        XCTAssertEqual(settings().candleHours, .stocks)
    }

    func testUnknownSavedValuesFallBackToTheDefaults() {
        d.set("halfPast", forKey: "hourlyAlignment")
        d.set("crypto", forKey: "candleHours")
        XCTAssertEqual(settings().hourlyAlignment, .clockHour)
        XCTAssertEqual(settings().candleHours, .stocksAndFutures)
    }

    /// Someone on 0.5.0 with an hourly tick or countdown: nothing saved says where hours
    /// start, so they move to the clock hour (the CHANGELOG says so).
    func testAnHourlyTickFromBeforeMovesToTheClockHour() {
        d.set(60, forKey: "candleMinutes")
        d.set(true, forKey: "candleTick")
        let s = settings()
        XCTAssertEqual(s.candleMinutes, 60)
        XCTAssertEqual(s.lineOptions.hourly, .clockHour)
    }
}

/// The model's candle is worked out from the time on every tick, so sleep and
/// simulation jumps can't leave it behind.
@MainActor
final class LiveCandleModelTests: XCTestCase {
    private let suite = "com.laldinsoft.trading-clock.tests.live-candle"
    private var d: UserDefaults!

    override func setUp() async throws {
        d = UserDefaults(suiteName: suite)
        d.removePersistentDomain(forName: suite)
    }

    override func tearDown() async throws { d.removePersistentDomain(forName: suite) }

    private func model(liveCandle: Bool = true) -> ClockModel {
        let s = AppSettings(defaults: d, secret: MemorySecret())
        s.liveCandle = liveCandle
        return ClockModel(settings: s)
    }

    private func expected(_ m: ClockModel) -> LiveCandle {
        CandleClock.candle(at: m.now, calendar: m.calendar, minutes: m.settings.candleMinutes,
                           hourly: m.settings.hourlyAlignment, hours: m.settings.candleHours)
    }

    func testNoCandleWhileOff() {
        XCTAssertNil(model(liveCandle: false).candle)
    }

    func testASimulationJumpShowsTheCandleAtTheSimulatedTime() {
        let m = model()
        m.simulate(.close, secondsBefore: 10, staysSimulated: true)
        let close = try! XCTUnwrap(m.nextBoundary?.time)
        let c = try! XCTUnwrap(m.candle)
        XCTAssertEqual(c.end, close)
        XCTAssertEqual(c.start, close.addingTimeInterval(-300))
        XCTAssertEqual(c.phase, .regular)
        XCTAssertEqual(c.secondsLeft, 10, accuracy: 1)
        // Jump on past the close: the after-hours candle.
        m.offset += 60
        XCTAssertEqual(m.candle?.phase, .afterHours)
        XCTAssertEqual(m.candle?.start, close)
        XCTAssertEqual(m.candle, expected(m))
        m.stopSimulating()
    }

    func testAfterWakeTheCandleIsTheOneDueNow() {
        let m = model()
        m.simulate(.open, secondsBefore: 10, staysSimulated: true)
        m.systemWillSleep()
        m.systemDidWake()
        // Three hours asleep: the next tick shows the candle of the new time.
        m.offset += 3 * 3600
        XCTAssertEqual(m.candle, expected(m))
        XCTAssertEqual(m.candle?.phase, .regular)
        m.stopSimulating()
    }

    func testChangingTheTimeframeMidCandle() {
        let m = model()
        m.simulate(.open, secondsBefore: -(7 * 60 + 30), staysSimulated: true)  // 09:37:30
        let open = try! XCTUnwrap(m.calendar.session(on: Day(m.now))?.open)
        XCTAssertEqual(m.candle?.start, open.addingTimeInterval(5 * 60))
        m.settings.candleMinutes = 15
        m.offset += 0.001  // the next tick
        XCTAssertEqual(m.candle?.start, open)
        XCTAssertEqual(m.candle?.end, open.addingTimeInterval(15 * 60))
        XCTAssertEqual(m.candle?.fraction ?? 0, 0.5, accuracy: 0.01)
        m.stopSimulating()
    }
}
