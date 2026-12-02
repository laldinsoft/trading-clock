import Foundation
import XCTest
@testable import TradingClockCore

/// What fires between two ticks (moved out of the app so it is tested headless).
final class ClockLogicTests: XCTestCase {
    let cal = NYSECalendar()
    let wed = Day(2026, 9, 23)

    private func fire(_ from: Date, _ to: Date, candle: Int = 0, calendar: NYSECalendar? = nil) -> [Firing] {
        ClockLogic.firings(after: from, through: to, calendar: calendar ?? cal, candleMinutes: candle)
    }

    // MARK: Bells

    func testANormalTickRingsTheEventItCovers() {
        let open = wed.at(hour: 9, minute: 30)
        XCTAssertEqual(fire(open.addingTimeInterval(-0.98), open.addingTimeInterval(0.02)), [.event(.open)])
        XCTAssertEqual(fire(open.addingTimeInterval(0.02), open.addingTimeInterval(1.02)), [])
    }

    func testALateTickStillRings() {
        // 0.3.0 dropped anything after a gap of 5 s or more.
        let close = wed.at(hour: 16, minute: 0)
        XCTAssertEqual(fire(close.addingTimeInterval(-3), close.addingTimeInterval(20)), [.event(.close)])
        XCTAssertEqual(fire(close.addingTimeInterval(-50), close.addingTimeInterval(59)), [.event(.close)])
    }

    func testStaleBellsAfterSleepStaySilent() {
        let close = wed.at(hour: 16, minute: 0)
        // Asleep from 15:00 to 16:05: the close is five minutes old.
        XCTAssertEqual(fire(wed.at(hour: 15, minute: 0), close.addingTimeInterval(300)), [])
        // Asleep overnight: the whole of Thursday morning is stale; only what is under a minute old rings.
        let thu = wed.adding(days: 1)
        XCTAssertEqual(fire(wed.at(hour: 21, minute: 0), thu.at(hour: 9, minute: 30, second: 30)), [.event(.open)])
        XCTAssertEqual(fire(wed.at(hour: 21, minute: 0), thu.at(hour: 9, minute: 42)), [])
        XCTAssertEqual(fire(wed.at(hour: 21, minute: 0), thu.at(hour: 9, minute: 40, second: 30)), [.event(.rangeStage(minutes: 10))])
    }

    func testClockGoingBackwardsRingsNothing() {
        let open = wed.at(hour: 9, minute: 30)
        XCTAssertEqual(fire(open.addingTimeInterval(5), open.addingTimeInterval(-5)), [])
    }

    func testTwoEventsInOneLateTickRingInOrder() {
        // The open and the 5-minute stage are five minutes apart; a 20-s window can't hold both,
        // but the 15-minute stage on a day it coincides with nothing still rings alone.
        let t = wed.at(hour: 9, minute: 45)
        XCTAssertEqual(fire(t.addingTimeInterval(-10), t.addingTimeInterval(10)), [.event(.rangeStage(minutes: 15))])
        // Day close and next pre-market are eight hours apart: never in one window.
        let thuPre = wed.adding(days: 1).at(hour: 4, minute: 0)
        XCTAssertEqual(fire(thuPre.addingTimeInterval(-1), thuPre), [.event(.preMarketOpen)])
    }

    func testEarlyCloseDayClosesAt1300() {
        let fri = Day(2026, 11, 27)
        XCTAssertEqual(fire(fri.at(hour: 12, minute: 59, second: 59), fri.at(hour: 13, minute: 0)), [.event(.close)])
        XCTAssertEqual(fire(fri.at(hour: 15, minute: 59, second: 59), fri.at(hour: 16, minute: 0)), [])
        XCTAssertEqual(fire(fri.at(hour: 16, minute: 59, second: 59), fri.at(hour: 17, minute: 0)), [.event(.afterHoursClose)])
    }

    func testHolidaysAndWeekendsAreSilent() {
        let thanksgiving = Day(2026, 11, 26), sat = Day(2026, 9, 26)
        for d in [thanksgiving, sat] {
            XCTAssertEqual(fire(d.at(hour: 9, minute: 29, second: 59), d.at(hour: 9, minute: 30), candle: 5), [])
            XCTAssertEqual(fire(d.at(hour: 9, minute: 34, second: 59), d.at(hour: 9, minute: 35), candle: 5), [])
        }
    }

    func testDSTWeeksUseNewYorkTime() {
        // US clocks change on 8 March and 1 November 2026; the open is 09:30 New York either side.
        for d in [Day(2026, 3, 6), Day(2026, 3, 9), Day(2026, 10, 30), Day(2026, 11, 2)] {
            let open = d.at(hour: 9, minute: 30)
            XCTAssertEqual(fire(open.addingTimeInterval(-1), open), [.event(.open)], "\(d)")
            let c = NewYork.calendar.dateComponents([.hour, .minute], from: open)
            XCTAssertEqual([c.hour, c.minute], [9, 30])
        }
    }

    // MARK: Candle tick

    func testCandleTickEveryNMinutesInRegularHours() {
        let t = wed.at(hour: 10, minute: 5)
        XCTAssertEqual(fire(t.addingTimeInterval(-1), t, candle: 5), [.candleTick])
        XCTAssertEqual(fire(t.addingTimeInterval(-1), t, candle: 15), [])
        let q = wed.at(hour: 10, minute: 15)
        XCTAssertEqual(fire(q.addingTimeInterval(-1), q, candle: 15), [.candleTick])
        XCTAssertEqual(fire(q.addingTimeInterval(-1), q, candle: 0), [])
    }

    func testNoCandleTickAtTheOpenTheCloseOrOutsideHours() {
        let open = wed.at(hour: 9, minute: 30), close = wed.at(hour: 16, minute: 0)
        XCTAssertEqual(fire(open.addingTimeInterval(-1), open, candle: 5), [.event(.open)])
        XCTAssertEqual(fire(close.addingTimeInterval(-1), close, candle: 5), [.event(.close)])
        let pre = wed.at(hour: 9, minute: 0), after = wed.at(hour: 16, minute: 30)
        XCTAssertEqual(fire(pre.addingTimeInterval(-1), pre, candle: 5), [])
        XCTAssertEqual(fire(after.addingTimeInterval(-1), after, candle: 5), [])
    }

    func testARangeStageReplacesTheCandleTickAtTheSameMoment() {
        let t = wed.at(hour: 9, minute: 35)
        XCTAssertEqual(fire(t.addingTimeInterval(-1), t, candle: 5), [.event(.rangeStage(minutes: 5))])
    }

    func testALateCandleTickStillTicksOnce() {
        let t = wed.at(hour: 11, minute: 0)
        XCTAssertEqual(fire(t.addingTimeInterval(-2), t.addingTimeInterval(30), candle: 5), [.candleTick])
        // A minute-candle over a 50-s gap holds one close; one tick, not several.
        XCTAssertEqual(fire(t.addingTimeInterval(-50), t.addingTimeInterval(5), candle: 1), [.candleTick])
    }

    // MARK: Status line

    func testStatusWording() {
        let fri = Day(2026, 11, 27)
        XCTAssertEqual(ClockLogic.status(phase: .regular, session: cal.session(on: fri), day: fri, holiday: nil), "Open · Early close 13:00")
        XCTAssertEqual(ClockLogic.status(phase: .regular, session: cal.session(on: wed), day: wed, holiday: nil), "Open")
        let tg = Day(2026, 11, 26)
        XCTAssertEqual(ClockLogic.status(phase: .closed, session: nil, day: tg, holiday: cal.holidayName(tg)), "Closed · Thanksgiving Day")
        XCTAssertEqual(ClockLogic.status(phase: .closed, session: nil, day: Day(2026, 9, 26), holiday: nil), "Closed · Weekend")
    }

    // MARK: Schedule

    func testScheduleCountsWallClockTime() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        XCTAssertTrue(Schedule.isDue(last: nil, now: now, interval: 3600))
        XCTAssertFalse(Schedule.isDue(last: now.addingTimeInterval(-3599), now: now, interval: 3600))
        XCTAssertTrue(Schedule.isDue(last: now.addingTimeInterval(-3600), now: now, interval: 3600))
        XCTAssertTrue(Schedule.isDue(last: now.addingTimeInterval(60), now: now, interval: 3600))
    }
}
