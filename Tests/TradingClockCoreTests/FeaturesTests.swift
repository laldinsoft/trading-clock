import Foundation
import XCTest
@testable import TradingClockCore

final class FeaturesTests: XCTestCase {
    let cal = NYSECalendar()
    let wed = Day(2026, 9, 23)

    /// The line's full string and style, which is what these tests pin.
    struct Shown: Equatable {
        let text: String
        let kind: SessionLine.Kind
        init(_ text: String, _ kind: SessionLine.Kind) { self.text = text; self.kind = kind }
    }

    private func line(_ at: Date, _ o: LineOptions = LineOptions()) -> Shown {
        let l = ClockLogic.sessionLine(at: at, calendar: cal, options: o)
        return Shown(l.text, l.kind)
    }

    private func fire(_ from: Date, _ to: Date, _ o: LineOptions) -> [Firing] {
        ClockLogic.firings(after: from, through: to, calendar: cal, options: o)
    }

    // MARK: 1. Heads-up

    func testHeadsUpRingsBeforeTheOpenTheCloseAndTheDayClose() {
        let o = LineOptions(headsUpMinutes: 5)
        for (h, m, kind) in [(9, 25, EventKind.open), (15, 55, .close), (19, 55, .afterHoursClose)] {
            let t = wed.at(hour: h, minute: m)
            XCTAssertEqual(fire(t.addingTimeInterval(-1), t, o), [.headsUp(kind)], "\(h):\(m)")
        }
        // Not before pre-market or a range stage.
        let pre = wed.at(hour: 3, minute: 55), stage = wed.at(hour: 9, minute: 40)
        XCTAssertEqual(fire(pre.addingTimeInterval(-1), pre, o), [])
        // 09:40 is the 10-minute stage's own bell; 5 minutes before the 15-minute stage, no heads-up.
        XCTAssertEqual(fire(stage.addingTimeInterval(-1), stage, o), [.event(.rangeStage(minutes: 10))])
        // Off by default.
        let t = wed.at(hour: 9, minute: 25)
        XCTAssertEqual(fire(t.addingTimeInterval(-1), t, LineOptions()), [])
    }

    func testHeadsUpLeads() {
        for lead in [1, 5, 10] {
            let t = wed.at(hour: 9, minute: 30 - lead)
            XCTAssertEqual(fire(t.addingTimeInterval(-1), t, LineOptions(headsUpMinutes: lead)), [.headsUp(.open)], "\(lead)")
        }
    }

    func testHeadsUpOnEarlyCloseDaysHolidaysAndDST() {
        let o = LineOptions(headsUpMinutes: 5)
        let fri = Day(2026, 11, 27)
        let early = fri.at(hour: 12, minute: 55)
        XCTAssertEqual(fire(early.addingTimeInterval(-1), early, o), [.headsUp(.close)])
        let tg = Day(2026, 11, 26).at(hour: 9, minute: 25)
        XCTAssertEqual(fire(tg.addingTimeInterval(-1), tg, o), [])
        let sat = Day(2026, 9, 26).at(hour: 9, minute: 25)
        XCTAssertEqual(fire(sat.addingTimeInterval(-1), sat, o), [])
        for d in [Day(2026, 3, 9), Day(2026, 11, 2)] {
            let t = d.at(hour: 9, minute: 25)
            XCTAssertEqual(fire(t.addingTimeInterval(-1), t, o), [.headsUp(.open)], "\(d)")
        }
    }

    func testHeadsUpLineCountsDown() {
        let o = LineOptions(headsUpMinutes: 5)
        XCTAssertEqual(line(wed.at(hour: 9, minute: 25, second: 1), o), Shown("Open in 4:59", .countdown))
        XCTAssertEqual(line(wed.at(hour: 9, minute: 24, second: 59), o), Shown("Pre-market", .status))
        XCTAssertEqual(line(wed.at(hour: 15, minute: 58), o), Shown("Close in 2:00", .countdown))
        XCTAssertEqual(line(wed.at(hour: 19, minute: 59, second: 30), o), Shown("Day close in 0:30", .countdown))
    }

    func testAHeadsUpAndABellAtTheSameMomentBothSound() {
        // 09:35 with a 5-minute lead: no bell 5 min later at 09:40 is a heads-up kind, so only the stage.
        let t = wed.at(hour: 9, minute: 35)
        XCTAssertEqual(fire(t.addingTimeInterval(-1), t, LineOptions(headsUpMinutes: 5)), [.event(.rangeStage(minutes: 5))])
    }

    // MARK: 2. Your alerts

    private let cpi = CustomAlert(hour: 8, minute: 30, label: "CPI")

    func testAWeekdayAlertRingsOnWeekdaysOnly() {
        let o = LineOptions(alerts: [cpi])
        let t = wed.at(hour: 8, minute: 30)
        XCTAssertEqual(fire(t.addingTimeInterval(-1), t, o), [.alert(cpi)])
        let sat = Day(2026, 9, 26).at(hour: 8, minute: 30)
        XCTAssertEqual(fire(sat.addingTimeInterval(-1), sat, o), [])
    }

    func testMarketHolidaysAreSkippedUnlessAskedNotTo() {
        let tg = Day(2026, 11, 26).at(hour: 8, minute: 30)
        XCTAssertEqual(fire(tg.addingTimeInterval(-1), tg, LineOptions(alerts: [cpi])), [])
        var always = cpi
        always.skipHolidays = false
        XCTAssertEqual(fire(tg.addingTimeInterval(-1), tg, LineOptions(alerts: [always])), [.alert(always)])
    }

    func testAOneDateAlertRingsOnThatDayEvenWhenTheMarketIsClosed() {
        // A Saturday and a holiday: the market is closed, the alert is the user's own.
        for d in [Day(2026, 9, 26), Day(2026, 11, 26)] {
            let a = CustomAlert(hour: 10, minute: 20, label: "Call", date: d)
            let t = d.at(hour: 10, minute: 20)
            XCTAssertEqual(fire(t.addingTimeInterval(-1), t, LineOptions(alerts: [a])), [.alert(a)], "\(d)")
            let nextWeek = d.adding(days: 7).at(hour: 10, minute: 20)
            XCTAssertEqual(fire(nextWeek.addingTimeInterval(-1), nextWeek, LineOptions(alerts: [a])), [])
            XCTAssertEqual(line(t.addingTimeInterval(-90), LineOptions(alerts: [a])), Shown("Call in 1:30", .countdown))
        }
    }

    func testDisabledAlertsAreSilentAndHidden() {
        var off = cpi
        off.enabled = false
        let t = wed.at(hour: 8, minute: 30)
        XCTAssertEqual(fire(t.addingTimeInterval(-1), t, LineOptions(alerts: [off])), [])
        XCTAssertEqual(line(t.addingTimeInterval(-60), LineOptions(alerts: [off])).text, "Pre-market")
    }

    func testAlertsFollowNewYorkTimeAcrossDST() {
        for d in [Day(2026, 3, 6), Day(2026, 3, 9), Day(2026, 10, 30), Day(2026, 11, 2)] {
            let t = d.at(hour: 8, minute: 30)
            XCTAssertEqual(fire(t.addingTimeInterval(-1), t, LineOptions(alerts: [cpi])), [.alert(cpi)], "\(d)")
            XCTAssertEqual(NewYork.calendar.component(.hour, from: t), 8)
        }
    }

    func testAlertLineFromFiveMinutesBeforeToAMinuteAfter() {
        let o = LineOptions(alerts: [cpi])
        let t = wed.at(hour: 8, minute: 30)
        XCTAssertEqual(line(t.addingTimeInterval(-301), o), Shown("Pre-market", .status))
        XCTAssertEqual(line(t.addingTimeInterval(-300), o), Shown("CPI in 5:00", .countdown))
        XCTAssertEqual(line(t.addingTimeInterval(-61), o), Shown("CPI in 1:01", .countdown))
        XCTAssertEqual(line(t, o), Shown("CPI now", .countdown))
        XCTAssertEqual(line(t.addingTimeInterval(59), o), Shown("CPI now", .countdown))
        XCTAssertEqual(line(t.addingTimeInterval(61), o), Shown("Pre-market", .status))
    }

    func testAnAlertBeatsTheHeadsUpOnTheLineButBothRing() {
        let a = CustomAlert(hour: 9, minute: 28, label: "Levels")
        let o = LineOptions(headsUpMinutes: 5, alerts: [a])
        XCTAssertEqual(line(wed.at(hour: 9, minute: 26), o).text, "Levels in 2:00")
        let t = wed.at(hour: 9, minute: 28)
        XCTAssertEqual(fire(t.addingTimeInterval(-1), t, o), [.alert(a)])
        let h = wed.at(hour: 9, minute: 25)
        XCTAssertEqual(fire(h.addingTimeInterval(-1), h, o), [.headsUp(.open)])
    }

    func testAnUnnamedAlertSaysItsTime() {
        XCTAssertEqual(CustomAlert(hour: 7, minute: 5, label: "  ").title, "Alert 07:05")
    }

    func testAlertsSurviveSavingAndLoading() throws {
        let list = [cpi, CustomAlert(hour: 10, minute: 0, label: "Call", weekdays: [], date: Day(2026, 12, 24), speak: true)]
        let back = try JSONDecoder().decode([CustomAlert].self, from: JSONEncoder().encode(list))
        XCTAssertEqual(back, list)
        let json = String(data: try JSONEncoder().encode(list[1]), encoding: .utf8)!
        XCTAssertTrue(json.contains("\"2026-12-24\""), json)
    }

    func testHeadsUpsAndAlertsKeepUpdatesAway() {
        // 18:00 on an ordinary evening is quiet; an alert at 18:05 or a heads-up for 20:00 at 19:55 isn't.
        let t = wed.at(hour: 18, minute: 0), m = UpdateTiming.margin
        func quiet(_ at: Date, _ o: LineOptions) -> Bool {
            UpdateTiming.isQuiet(at: at, calendar: cal,
                                 otherBells: ClockLogic.otherBells(after: at.addingTimeInterval(-m), through: at.addingTimeInterval(m), calendar: cal, options: o))
        }
        XCTAssertTrue(quiet(t, LineOptions()))
        XCTAssertFalse(quiet(t, LineOptions(alerts: [CustomAlert(hour: 18, minute: 5, label: "x")])))
        XCTAssertTrue(quiet(t, LineOptions(alerts: [CustomAlert(hour: 18, minute: 11, label: "x")])))
        let h = wed.at(hour: 19, minute: 44)
        XCTAssertTrue(quiet(h, LineOptions()), "16 min before the day close")
        XCTAssertFalse(quiet(h, LineOptions(headsUpMinutes: 10)), "its heads-up rings at 19:50")
    }

    // MARK: 3. Candle countdown

    func testCandleCountdownAfterTheOpeningRange() {
        let o = LineOptions(candleMinutes: 5, candleCountdown: true)
        XCTAssertEqual(line(wed.at(hour: 10, minute: 2, second: 47), o), Shown("5m closes in 2:13", .countdown))
        // Before 10:00 the range bar has the row; the line underneath stays the session.
        XCTAssertEqual(line(wed.at(hour: 9, minute: 45), o), Shown("Open", .status))
        // Off, or outside regular hours: the session.
        XCTAssertEqual(line(wed.at(hour: 10, minute: 2), LineOptions(candleMinutes: 5)), Shown("Open", .status))
        XCTAssertEqual(line(wed.at(hour: 16, minute: 30), o), Shown("After-hours", .status))
    }

    func testEveryTimeframe() {
        let t = wed.at(hour: 11, minute: 7, second: 30)  // 97.5 minutes after the open
        let expect = [1: "1m closes in 0:30", 2: "2m closes in 0:30", 3: "3m closes in 1:30", 5: "5m closes in 2:30",
                      10: "10m closes in 2:30", 15: "15m closes in 7:30", 30: "30m closes in 22:30", 60: "1h closes in 52:30"]
        for (m, text) in expect {
            XCTAssertEqual(line(t, LineOptions(candleMinutes: m, candleCountdown: true)).text, text, "\(m)")
        }
        // Hourly from 09:30 (the setting, and 0.5.0's only way): 11:30.
        XCTAssertEqual(line(t, LineOptions(candleMinutes: 60, candleCountdown: true, hourly: .sessionOpen)).text,
                       "1h closes in 22:30")
    }

    func testTheLastCandleEndsAtTheClose() {
        // Hourly candles from 09:30: 15:30–16:00 is the last, half an hour long. (On the
        // clock hour, the default, 15:00–16:00 ends at the close too.)
        let o = LineOptions(candleMinutes: 60, candleCountdown: true, hourly: .sessionOpen)
        XCTAssertEqual(line(wed.at(hour: 15, minute: 40), o).text, "1h closes in 20:00")
        let fri = Day(2026, 11, 27)
        XCTAssertEqual(line(fri.at(hour: 12, minute: 58), LineOptions(candleMinutes: 5, candleCountdown: true)).text,
                       "5m closes in 2:00 · Early close 13:00")
        XCTAssertEqual(line(fri.at(hour: 12, minute: 40), o).text, "1h closes in 20:00 · Early close 13:00")
    }

    func testNewTimeframesTick() {
        let t = wed.at(hour: 10, minute: 3)
        XCTAssertEqual(fire(t.addingTimeInterval(-1), t, LineOptions(candleMinutes: 1, candleTick: true)), [.candleTick])
        XCTAssertEqual(fire(t.addingTimeInterval(-1), t, LineOptions(candleMinutes: 3, candleTick: true)), [.candleTick])
        XCTAssertEqual(fire(t.addingTimeInterval(-1), t, LineOptions(candleMinutes: 5, candleTick: true)), [])
        let h = wed.at(hour: 11, minute: 0), half = wed.at(hour: 11, minute: 30)
        XCTAssertEqual(fire(h.addingTimeInterval(-1), h, LineOptions(candleMinutes: 60, candleTick: true)), [.candleTick])
        XCTAssertEqual(fire(half.addingTimeInterval(-1), half, LineOptions(candleMinutes: 60, candleTick: true)), [])
        XCTAssertEqual(fire(half.addingTimeInterval(-1), half, LineOptions(candleMinutes: 60, candleTick: true, hourly: .sessionOpen)),
                       [.candleTick])
        XCTAssertEqual(fire(t.addingTimeInterval(-1), t, LineOptions(candleMinutes: 1, candleTick: false)), [])
        XCTAssertEqual(Candle.label(60), "1h")
        XCTAssertEqual(Candle.label(30), "30m")
    }

    // MARK: 4. Unusual days ahead

    func testEarlyCloseFromPreMarket() {
        let fri = Day(2026, 11, 27)
        XCTAssertEqual(line(fri.at(hour: 4, minute: 30)), Shown("Pre-market · Early close 13:00", .status))
        XCTAssertEqual(line(fri.at(hour: 11, minute: 0)), Shown("Open · Early close 13:00", .status))
        XCTAssertEqual(line(fri.at(hour: 2, minute: 0)), Shown("Closed · Early close 13:00 today", .status))
        XCTAssertEqual(line(fri.at(hour: 14, minute: 0)), Shown("After-hours", .status))
        // Christmas Eve 2026 is a Thursday.
        XCTAssertEqual(line(Day(2026, 12, 24).at(hour: 8, minute: 0)).text, "Pre-market · Early close 13:00")
    }

    func testTheEveningBefore() {
        XCTAssertEqual(line(Day(2026, 11, 25).at(hour: 21, minute: 0)), Shown("Closed · Tomorrow Thanksgiving Day", .status))
        XCTAssertEqual(line(Day(2026, 11, 26).at(hour: 18, minute: 0)), Shown("Closed · Tomorrow early close 13:00", .status))
        // From 6 Dec 2026 the evening pause counts down to the overnight session, and the
        // notice follows the countdown.
        XCTAssertEqual(line(Day(2026, 12, 23).at(hour: 20, minute: 30)), Shown("Overnight in 30:00 · Tomorrow early close 13:00", .countdown))
        // Not yet in after-hours (16:00–20:00): the market is still trading.
        XCTAssertEqual(line(Day(2026, 11, 25).at(hour: 17, minute: 0)).text, "After-hours")
        // Nor in the morning.
        XCTAssertEqual(line(Day(2026, 11, 25).at(hour: 2, minute: 0)).text, "Closed")
        // An ordinary evening.
        XCTAssertEqual(line(wed.at(hour: 21, minute: 0)).text, "Closed")
    }

    func testWeekendEveningBeforeAMondayHoliday() {
        // Martin Luther King Jr. Day 2027 is Monday 18 January.
        XCTAssertEqual(line(Day(2027, 1, 17).at(hour: 18, minute: 0)).text, "Closed · Tomorrow Martin Luther King Jr. Day")
        XCTAssertEqual(line(Day(2027, 1, 17).at(hour: 10, minute: 0)).text, "Closed · Weekend")
        XCTAssertEqual(line(Day(2027, 1, 16).at(hour: 18, minute: 0)).text, "Closed · Weekend")
    }

    func testAClosureFromTheOverridesFileIsAnnouncedToo() {
        let c = NYSECalendar(overrides: .init(closed: ["2026-12-3"]))
        XCTAssertEqual(ClockLogic.sessionLine(at: Day(2026, 12, 2).at(hour: 21, minute: 0), calendar: c, options: LineOptions()).text,
                       "Closed · No trading tomorrow")
    }

    func testCountdownModeCarriesTheNotice() {
        let o = LineOptions(showCountdown: true)
        XCTAssertEqual(line(Day(2026, 11, 27).at(hour: 8, minute: 30), o), Shown("Open in 1:00:00 · Early close 13:00", .countdown))
        XCTAssertEqual(line(Day(2026, 11, 27).at(hour: 11, minute: 0), o), Shown("Close in 2:00:00", .countdown))
        XCTAssertEqual(line(Day(2026, 11, 25).at(hour: 21, minute: 0), o).text, "Pre-market Fri 04:00 · Tomorrow Thanksgiving Day")
    }
}
