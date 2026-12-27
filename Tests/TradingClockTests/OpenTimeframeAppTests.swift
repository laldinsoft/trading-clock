import AppKit
import SwiftUI
import TradingClockCore
import XCTest
@testable import TradingClock

/// The open's timeframe in the app: the setting, the model's turns and states for the
/// look, and the digits holding still at 09:30 and at the handover.
@MainActor
final class OpenTimeframeAppTests: XCTestCase {
    private let suite = "com.laldinsoft.trading-clock.tests.open-timeframe"
    private var d: UserDefaults!
    let wed = Day(2026, 12, 16)

    override func setUp() async throws {
        d = UserDefaults(suiteName: suite)
        d.removePersistentDomain(forName: suite)
    }

    override func tearDown() async throws { d.removePersistentDomain(forName: suite) }

    private func settings() -> AppSettings { AppSettings(defaults: d, secret: MemorySecret()) }

    // MARK: The setting

    func testOffByDefaultSavedAndChecked() {
        let s = settings()
        XCTAssertEqual(s.openCandleMinutes, 0)
        XCTAssertEqual(s.lineOptions.openMinutes, 0)
        XCTAssertEqual(s.candleTimeframes, [5])
        s.openCandleMinutes = 2
        let again = settings()
        XCTAssertEqual(again.openCandleMinutes, 2)
        XCTAssertEqual(again.lineOptions.openMinutes, 2)
        XCTAssertEqual(again.candleTimeframes, [5, 2])
        for bad in [7, 30, 60, -2] {
            d.set(bad, forKey: "openCandleMinutes")
            XCTAssertEqual(settings().openCandleMinutes, 0, "\(bad)")
        }
    }

    // MARK: The model

    private func model(open: Int, minutes: Int = 5, hourly: HourlyAlignment = .clockHour,
                       hours: CandleHours = .stocks) -> (ClockModel, AppSettings) {
        let s = settings()
        s.liveCandle = true
        s.muted = true
        s.candleMinutes = minutes
        s.openCandleMinutes = open
        s.hourlyAlignment = hourly
        s.candleHours = hours
        return (ClockModel(settings: s), s)
    }

    /// Ticks as the app's timer fires, 0.02 s after each second, from `from` to `to`
    /// (seconds after midnight on `wed`), and what the model said at each.
    private struct Seen { let at: Date; let turned: Bool; let moment: CandleMoment; let closedAt: Date? }
    private func run(_ m: ClockModel, from: (Int, Int, Int), to: (Int, Int, Int), uptime: inout TimeInterval) -> [Seen] {
        var out: [Seen] = []
        var t = wed.at(hour: from.0, minute: from.1, second: from.2).addingTimeInterval(0.02)
        let end = wed.at(hour: to.0, minute: to.1, second: to.2)
        while t <= end {
            let before = m.candleTurns
            m.tick(real: t, uptime: uptime)
            out.append(Seen(at: t, turned: m.candleTurns != before, moment: m.candleMoment, closedAt: m.candleClosedAt))
            t = t.addingTimeInterval(1); uptime += 1
        }
        return out
    }

    private func hm(_ d: Date) -> String {
        let c = NewYork.calendar.dateComponents([.hour, .minute, .second], from: d)
        return String(format: "%02d:%02d:%02d", c.hour!, c.minute!, c.second!)
    }

    private func at(_ seen: [Seen], _ h: Int, _ mi: Int, _ s: Int) -> Seen {
        seen.first { hm($0.at) == String(format: "%02d:%02d:%02d", h, mi, s) }!
    }

    func testTwoThenFiveTurnsAndStates() {
        let (m, _) = model(open: 2)
        var u: TimeInterval = 1000
        let seen = run(m, from: (9, 29, 50), to: (9, 46, 10), uptime: &u)
        // A turn at every shown close: into the open at 09:30, each 2 minutes, and the handover at 09:46.
        XCTAssertEqual(seen.filter(\.turned).map { hm($0.at) },
                       ["09:30:00", "09:32:00", "09:34:00", "09:36:00", "09:38:00", "09:40:00", "09:42:00", "09:44:00", "09:46:00"])
        XCTAssertEqual(at(seen, 9, 29, 50).moment, .closing)
        XCTAssertEqual(at(seen, 9, 30, 0).moment, .justClosed)
        XCTAssertEqual(at(seen, 9, 30, 0).closedAt, wed.at(hour: 9, minute: 30))
        XCTAssertEqual(at(seen, 9, 44, 0).moment, .justClosed)
        XCTAssertEqual(at(seen, 9, 44, 50).moment, .running)
        XCTAssertEqual(at(seen, 9, 45, 0).moment, .running, "09:45 isn't a close of the shown candle")
        XCTAssertEqual(at(seen, 9, 45, 49).moment, .running)
        XCTAssertEqual(at(seen, 9, 45, 50).moment, .closing)
        XCTAssertEqual(at(seen, 9, 45, 59).moment, .closing)
        // From the close at 09:46, though the 5-minute candle shown started at 09:45.
        XCTAssertEqual(at(seen, 9, 46, 0).moment, .justClosed)
        XCTAssertEqual(at(seen, 9, 46, 0).closedAt, wed.at(hour: 9, minute: 46))
        XCTAssertEqual(m.candle?.start, wed.at(hour: 9, minute: 45))
        XCTAssertEqual(at(seen, 9, 46, 4).moment, .justClosed)
        XCTAssertEqual(at(seen, 9, 46, 5).moment, .running)
        XCTAssertNil(at(seen, 9, 46, 5).closedAt)
        // Five ticks of each.
        XCTAssertEqual(seen.filter { $0.moment == .justClosed && $0.closedAt == self.wed.at(hour: 9, minute: 46) }.count, 5)
        XCTAssertEqual(seen.filter { $0.moment == .closing && $0.at > self.wed.at(hour: 9, minute: 45) }.count, 10)
    }

    func testTenThenFiveHandsOverAtNineFifty() {
        let (m, _) = model(open: 10)
        var u: TimeInterval = 1000
        let seen = run(m, from: (9, 39, 58), to: (9, 50, 6), uptime: &u)
        XCTAssertEqual(seen.filter(\.turned).map { hm($0.at) }, ["09:40:00", "09:50:00"])
        XCTAssertEqual(at(seen, 9, 45, 0).moment, .running)
        XCTAssertEqual(at(seen, 9, 49, 50).moment, .closing)
        XCTAssertEqual(at(seen, 9, 50, 0).moment, .justClosed)
        XCTAssertEqual(m.candle?.start, wed.at(hour: 9, minute: 50))
    }

    func testTheHourGivesWayAtNineThirtyWithoutATurn() {
        for hourly in HourlyAlignment.allCases {
            let (m, _) = model(open: 2, minutes: 60, hourly: hourly)
            var u: TimeInterval = 1000
            let seen = run(m, from: (9, 29, 50), to: (9, 46, 6), uptime: &u)
            let turns = seen.filter(\.turned).map { hm($0.at) }
            let twos = ["09:32:00", "09:34:00", "09:36:00", "09:38:00", "09:40:00", "09:42:00", "09:44:00", "09:46:00"]
            if hourly == .clockHour {
                // The 09:00 candle doesn't close at 09:30: no turn, no last seconds, no just-closed.
                XCTAssertEqual(turns, twos)
                XCTAssertEqual(at(seen, 9, 29, 55).moment, .running)
                XCTAssertEqual(at(seen, 9, 30, 0).moment, .running)
                XCTAssertNil(at(seen, 9, 30, 0).closedAt)
                XCTAssertEqual(m.candle?.start, wed.at(hour: 9, minute: 0))
            } else {
                // From 09:30, the pre-market's 09:00–09:30 candle does close there.
                XCTAssertEqual(turns, ["09:30:00"] + twos)
                XCTAssertEqual(at(seen, 9, 30, 0).moment, .justClosed)
                XCTAssertEqual(m.candle?.start, wed.at(hour: 9, minute: 30))
            }
            XCTAssertEqual(at(seen, 9, 46, 0).moment, .justClosed, "\(hourly)")
            XCTAssertEqual(m.candle?.end, wed.at(hour: 10, minute: hourly == .clockHour ? 0 : 30))
        }
    }

    func testOffTurnsAsBefore() {
        // Option off: 5-minute turns only, as 0.7.0 (its rule: same timeframe, the new candle starting at the old one's end).
        let (m, _) = model(open: 0)
        var u: TimeInterval = 1000
        let seen = run(m, from: (9, 29, 50), to: (9, 50, 6), uptime: &u)
        XCTAssertEqual(seen.filter(\.turned).map { hm($0.at) }, ["09:30:00", "09:35:00", "09:40:00", "09:45:00", "09:50:00"])
        XCTAssertEqual(at(seen, 9, 44, 50).moment, .closing)
        XCTAssertEqual(at(seen, 9, 45, 50).moment, .running)
        XCTAssertEqual(at(seen, 9, 46, 0).moment, .running)
        XCTAssertEqual(at(seen, 9, 49, 50).moment, .closing)
        XCTAssertEqual(at(seen, 9, 50, 0).moment, .justClosed)
    }

    func testNoJustClosedAfterAWakeAJumpACorrectionOrAChangedSetting() {
        // Wake.
        do {
            let (m, _) = model(open: 2)
            var u: TimeInterval = 1000
            _ = run(m, from: (9, 45, 55), to: (9, 45, 59), uptime: &u)
            m.systemWillSleep(); m.systemDidWake()
            let turns = m.candleTurns
            m.tick(real: wed.at(hour: 9, minute: 46).addingTimeInterval(0.02), uptime: u)
            XCTAssertEqual(m.candleMoment, .running)
            XCTAssertNil(m.candleClosedAt)
            XCTAssertEqual(m.candleTurns, turns)
        }
        // A clock correction across the handover.
        do {
            let (m, _) = model(open: 2)
            var u: TimeInterval = 1000
            _ = run(m, from: (9, 45, 0), to: (9, 45, 2), uptime: &u)
            m.tick(real: wed.at(hour: 9, minute: 46).addingTimeInterval(0.02), uptime: u)
            XCTAssertEqual(m.candleMoment, .running)
            XCTAssertNil(m.candleClosedAt)
        }
        // A changed setting on the tick before the handover.
        do {
            let (m, s) = model(open: 2)
            var u: TimeInterval = 1000
            _ = run(m, from: (9, 45, 55), to: (9, 45, 59), uptime: &u)
            s.hourlyAlignment = .sessionOpen
            let turns = m.candleTurns
            m.tick(real: wed.at(hour: 9, minute: 46).addingTimeInterval(0.02), uptime: u)
            XCTAssertEqual(m.candleMoment, .running)
            XCTAssertEqual(m.candleTurns, turns)
        }
        // A simulation jump to just after the handover.
        do {
            let (m, _) = model(open: 2)
            defer { m.stopSimulating() }
            var u: TimeInterval = 1000
            _ = run(m, from: (9, 45, 55), to: (9, 45, 59), uptime: &u)
            m.offset = wed.at(hour: 9, minute: 46).addingTimeInterval(0.5).timeIntervalSinceNow
            XCTAssertNotEqual(m.candleMoment, .justClosed)
            XCTAssertNil(m.candleClosedAt)
        }
    }

    func testRestingHasNoJustClosed() {
        let (m, _) = model(open: 2)
        var u: TimeInterval = 1000
        let seen = run(m, from: (19, 59, 50), to: (20, 0, 3), uptime: &u)
        XCTAssertEqual(at(seen, 19, 59, 55).moment, .closing)
        XCTAssertEqual(at(seen, 20, 0, 0).moment, .resting)
        XCTAssertFalse(at(seen, 20, 0, 0).turned)
        XCTAssertNil(m.candleClosedAt)
        // The overnight open after the pause: a start, not a close.
        let open = run(m, from: (20, 59, 58), to: (21, 0, 2), uptime: &u)
        XCTAssertEqual(at(open, 21, 0, 0).moment, .running)
        XCTAssertFalse(open.contains(where: \.turned))
    }

    /// QA r2 G2: a small step back of the clock and over the same close again counts it once.
    func testAStepBackOverTheSameCloseCountsItOnce() {
        let (m, _) = model(open: 0)
        let at = { (s: Double) in self.wed.at(hour: 11, minute: 5).addingTimeInterval(s) }
        m.tick(real: at(-0.98), uptime: 100.0)
        let turns = m.candleTurns
        m.tick(real: at(0.02), uptime: 101.0)
        XCTAssertEqual(m.candleTurns, turns + 1)
        m.tick(real: at(-0.08), uptime: 101.05)
        m.tick(real: at(1.02), uptime: 102.15)
        XCTAssertEqual(m.candleTurns, turns + 1, "11:05 glows once")
        // The next distinct close still turns.
        m.tick(real: wed.at(hour: 11, minute: 9, second: 59), uptime: 103)
        m.tick(real: wed.at(hour: 11, minute: 10).addingTimeInterval(0.02), uptime: 104.02)
        XCTAssertEqual(m.candleTurns, turns + 2)
        // After a break in the ticks (a correction back, a second simulation), the same close counts again.
        m.tick(real: wed.at(hour: 11, minute: 9, second: 59), uptime: 105.02)
        m.tick(real: wed.at(hour: 11, minute: 10).addingTimeInterval(0.02), uptime: 106.04)
        XCTAssertEqual(m.candleTurns, turns + 3)
        XCTAssertEqual(m.candleMoment, .justClosed)
    }

    // MARK: The digits hold still

    static let sizes: [CGSize] = CandleViewTests.sizes + [CGSize(width: 330, height: 100), CGSize(width: 900, height: 160)]

    func testTheDigitSizeIsTheSameEitherSideOfTheSwitches() {
        for size in Self.sizes {
            for local in [true, false] { for seconds in [true, false] {
                for (o, m) in [(2, 5), (2, 15), (15, 60), (10, 5), (1, 30), (5, 60)] {
                    let fits = LineOptions(candleMinutes: m, openMinutes: o).candleTimeframes
                    let layout = { (shown: Int) in
                        ClockView.Layout(size: size, showInfo: true, showLocal: local, showSeconds: seconds, candle: true,
                                         candleMinutes: shown, fits: fits)
                    }
                    let label = "\(size) local \(local) seconds \(seconds) \(o) then \(m)"
                    XCTAssertEqual(layout(o).digit, layout(m).digit, label)
                    XCTAssertEqual(layout(o).candle, layout(m).candle, label)
                    // The wider of the two decides: the same as that one alone.
                    let alone = [o, m].map {
                        ClockView.Layout(size: size, showInfo: true, showLocal: local, showSeconds: seconds, candle: true, candleMinutes: $0).digit
                    }
                    XCTAssertEqual(layout(o).digit, alone.min()!, accuracy: 0.0001, label)
                }
            } }
        }
    }

    func testTheCandleBlockKeepsItsWidthAcrossTheSwitches() {
        let cal = NYSECalendar()
        for size in Self.sizes {
            for local in [true, false] {
                for (o, m) in [(2, 15), (2, 5), (15, 60), (10, 5), (1, 30)] {
                    let fits = LineOptions(candleMinutes: m, openMinutes: o).candleTimeframes
                    let l = ClockView.Layout(size: size, showInfo: true, showLocal: local, showSeconds: true, candle: true,
                                             candleMinutes: m, fits: fits)
                    guard l.candle == .stacked || l.candle == .withText else { continue }
                    let width = { (t: Date) -> CGFloat in
                        let c = CandleClock.candle(at: t, calendar: cal, minutes: m, open: o)
                        return NSHostingController(rootView: CandleBlock(candle: c, slot: l.candle, d: l.digit, phase: .regular,
                                                                         localTime: "00:00", simulating: false, turns: 0, fits: l.fits))
                            .sizeThatFits(in: CGSize(width: 1000, height: 1000)).width
                    }
                    // In the open (the last seconds, set semibold), then after the handover, in its last seconds too.
                    let open = width(wed.at(hour: 9, minute: 31, second: 55))
                    let after = width(wed.at(hour: 10, minute: 59, second: 55))
                    let early = width(wed.at(hour: 9, minute: 20))
                    let label = "\(size) local \(local) \(o) then \(m) \(l.candle)"
                    XCTAssertEqual(open, after, accuracy: 0.01, label)
                    XCTAssertEqual(early, after, accuracy: 0.01, label)
                }
            }
        }
    }
}
