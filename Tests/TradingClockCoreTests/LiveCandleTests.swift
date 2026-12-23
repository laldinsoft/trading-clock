import Foundation
import XCTest
@testable import TradingClockCore

/// The live candle: worked out from the time alone, session by session.
final class LiveCandleTests: XCTestCase {
    let cal = NYSECalendar()
    /// A plain week with the overnight session: Tue 15 – Sun 20 December 2026.
    let tue = Day(2026, 12, 15), wed = Day(2026, 12, 16), thu = Day(2026, 12, 17)
    let fri = Day(2026, 12, 18), sat = Day(2026, 12, 19), sun = Day(2026, 12, 20)
    /// Christmas Eve, an early close (13:00, after-hours to 17:00); Christmas Day is a holiday.
    let eve = Day(2026, 12, 24)

    /// Hourly from 09:30 unless a test says otherwise, so both alignments are pinned; the
    /// app's default is the clock hour (`testTheDefaults`).
    private func c(_ at: Date, _ m: Int = 5, hourly: HourlyAlignment = .sessionOpen, hours: CandleHours = .stocks) -> LiveCandle {
        CandleClock.candle(at: at, calendar: cal, minutes: m, hourly: hourly, hours: hours)
    }

    private func assertCandle(_ x: LiveCandle, _ start: Date, _ end: Date, _ phase: SessionPhase,
                              file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(x.state, .running, file: file, line: line)
        XCTAssertEqual(x.start, start, "start", file: file, line: line)
        XCTAssertEqual(x.end, end, "end", file: file, line: line)
        XCTAssertEqual(x.phase, phase, file: file, line: line)
    }

    private func assertResting(_ x: LiveCandle, resumes: Date, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(x.state, .resting(resumes: resumes), file: file, line: line)
        XCTAssertFalse(x.isRunning, file: file, line: line)
        XCTAssertNil(x.start, file: file, line: line)
        XCTAssertNil(x.end, file: file, line: line)
    }

    // MARK: Timeframes

    func testTheTimeframes() {
        XCTAssertEqual(Candle.choices, [1, 2, 3, 5, 10, 15, 30, 60])
        XCTAssertEqual(Candle.label(2), "2m")
        XCTAssertEqual(Candle.label(10), "10m")
        // Something saved that isn't a choice is read as 5 minutes, as Settings does.
        XCTAssertEqual(c(wed.at(hour: 10, minute: 7), 7).minutes, 5)
    }

    func testEveryTimeframeAtABoundaryOneSecondEitherSide() {
        // 10:30 closes a candle of every timeframe counted from 09:30, the hour included.
        let t = wed.at(hour: 10, minute: 30)
        for m in Candle.choices {
            let len = Double(m) * 60
            let before = c(t.addingTimeInterval(-1), m), at = c(t, m), after = c(t.addingTimeInterval(1), m)
            assertCandle(before, t.addingTimeInterval(-len), t, .regular)
            XCTAssertEqual(before.secondsLeft, 1, "\(m)")
            XCTAssertEqual(before.fraction, (len - 1) / len, accuracy: 1e-9, "\(m)")
            assertCandle(at, t, t.addingTimeInterval(len), .regular)
            XCTAssertEqual(at.fraction, 0, "\(m)")
            XCTAssertEqual(at.secondsLeft, len, "\(m)")
            assertCandle(after, t, t.addingTimeInterval(len), .regular)
            XCTAssertEqual(after.secondsLeft, len - 1, "\(m)")
            XCTAssertFalse(at.isShort, "\(m)")
        }
        // On the clock hour, 11:00 closes the hourly candle; the shorter ones are unchanged.
        let h = wed.at(hour: 11, minute: 0)
        assertCandle(c(h.addingTimeInterval(-1), 60, hourly: .clockHour), wed.at(hour: 10, minute: 0), h, .regular)
        assertCandle(c(h, 60, hourly: .clockHour), h, wed.at(hour: 12, minute: 0), .regular)
        assertCandle(c(h.addingTimeInterval(1), 60, hourly: .clockHour), h, wed.at(hour: 12, minute: 0), .regular)
        for m in Candle.choices where m < 60 {
            XCTAssertEqual(c(t.addingTimeInterval(-1), m, hourly: .clockHour), c(t.addingTimeInterval(-1), m), "\(m)")
        }
    }

    func testEverySecondOfTheTradingDayLandsOnTheSameGridEitherWay() {
        // Up to 30 minutes, counting from each session's start and from the clock give
        // the same candles: every boundary is on the hour or the half hour.
        var t = tue.at(hour: 21, minute: 0)
        let end = wed.at(hour: 20, minute: 0)
        while t < end {
            for m in Candle.choices where m < 60 {
                let x = c(t, m)
                let clock = floor(t.timeIntervalSince1970 / (Double(m) * 60)) * Double(m) * 60
                XCTAssertEqual(x.start?.timeIntervalSince1970, clock, "\(m) at \(t)")
                XCTAssertFalse(x.isShort)
            }
            t = t.addingTimeInterval(7)
        }
    }

    // MARK: Session boundaries

    func testTheOpen() {
        let open = wed.at(hour: 9, minute: 30)
        assertCandle(c(open.addingTimeInterval(-1)), wed.at(hour: 9, minute: 25), open, .preMarket)
        assertCandle(c(open), open, wed.at(hour: 9, minute: 35), .regular)
        // Hourly from 09:30: pre-market's last candle is 09:00–09:30, half an hour.
        let short = c(open.addingTimeInterval(-1), 60)
        assertCandle(short, wed.at(hour: 9, minute: 0), open, .preMarket)
        XCTAssertTrue(short.isShort)
        XCTAssertEqual(short.fraction, 1799.0 / 1800, accuracy: 1e-9)
        assertCandle(c(open, 60), open, wed.at(hour: 10, minute: 30), .regular)
        // On the clock hour, one candle runs 09:00–10:00 across the open.
        for s in [wed.at(hour: 9, minute: 0), open.addingTimeInterval(-1), open, wed.at(hour: 9, minute: 59, second: 59)] {
            let x = c(s, 60, hourly: .clockHour)
            assertCandle(x, wed.at(hour: 9, minute: 0), wed.at(hour: 10, minute: 0), .preMarket)
            XCTAssertFalse(x.isShort)
        }
        assertCandle(c(wed.at(hour: 8, minute: 59, second: 59), 60, hourly: .clockHour),
                     wed.at(hour: 8, minute: 0), wed.at(hour: 9, minute: 0), .preMarket)
        assertCandle(c(wed.at(hour: 10, minute: 0), 60, hourly: .clockHour),
                     wed.at(hour: 10, minute: 0), wed.at(hour: 11, minute: 0), .regular)
    }

    func testTheClose() {
        let close = wed.at(hour: 16, minute: 0)
        assertCandle(c(close.addingTimeInterval(-1)), wed.at(hour: 15, minute: 55), close, .regular)
        assertCandle(c(close), close, wed.at(hour: 16, minute: 5), .afterHours)
        let last = c(close.addingTimeInterval(-1), 60)
        assertCandle(last, wed.at(hour: 15, minute: 30), close, .regular)
        XCTAssertTrue(last.isShort)
        assertCandle(c(close, 60), close, wed.at(hour: 17, minute: 0), .afterHours)
        assertCandle(c(close.addingTimeInterval(-1), 60, hourly: .clockHour), wed.at(hour: 15, minute: 0), close, .regular)
    }

    func testAnEarlyClose() {
        let close = eve.at(hour: 13, minute: 0)
        assertCandle(c(close.addingTimeInterval(-1)), eve.at(hour: 12, minute: 55), close, .regular)
        assertCandle(c(close), close, eve.at(hour: 13, minute: 5), .afterHours)
        assertCandle(c(close.addingTimeInterval(-1), 60), eve.at(hour: 12, minute: 30), close, .regular)
        assertCandle(c(close.addingTimeInterval(-1), 60, hourly: .clockHour), eve.at(hour: 12, minute: 0), close, .regular)
        assertCandle(c(close, 60), close, eve.at(hour: 14, minute: 0), .afterHours)
        // After-hours ends at 17:00, then Christmas: candles rest until Sunday 21:00.
        let day = eve.at(hour: 17, minute: 0)
        assertCandle(c(day.addingTimeInterval(-1)), eve.at(hour: 16, minute: 55), day, .afterHours)
        assertResting(c(day), resumes: Day(2026, 12, 27).at(hour: 21, minute: 0))
    }

    func testTheEndOfAfterHoursAndTheEveningPause() {
        let t = wed.at(hour: 20, minute: 0)
        assertCandle(c(t.addingTimeInterval(-1)), wed.at(hour: 19, minute: 55), t, .afterHours)
        let pause = c(t)
        assertResting(pause, resumes: wed.at(hour: 21, minute: 0))
        XCTAssertEqual(pause.phase, .closed)
        assertResting(c(wed.at(hour: 20, minute: 59, second: 59)), resumes: wed.at(hour: 21, minute: 0))
        // Clock-aligned while closed: 20:00, 20:05 … then the overnight session's own.
        assertCandle(c(t, hours: .always), t, wed.at(hour: 20, minute: 5), .closed)
        assertCandle(c(wed.at(hour: 20, minute: 59, second: 59), hours: .always),
                     wed.at(hour: 20, minute: 55), wed.at(hour: 21, minute: 0), .closed)
        assertCandle(c(t, 60, hours: .always), t, wed.at(hour: 21, minute: 0), .closed)
    }

    func testTheOvernightOpen() {
        let t = wed.at(hour: 21, minute: 0)
        assertResting(c(t.addingTimeInterval(-1)), resumes: t)
        assertCandle(c(t), t, wed.at(hour: 21, minute: 5), .overnight)
        assertCandle(c(t, 60), t, wed.at(hour: 22, minute: 0), .overnight)
        assertCandle(c(t, 60, hourly: .clockHour), t, wed.at(hour: 22, minute: 0), .overnight)
        assertCandle(c(t, 30, hours: .always), t, wed.at(hour: 21, minute: 30), .overnight)
        // It runs on past midnight.
        assertCandle(c(thu.at(hour: 0, minute: 2), 15), thu.at(hour: 0, minute: 0), thu.at(hour: 0, minute: 15), .overnight)
    }

    func testFourInTheMorning() {
        let t = thu.at(hour: 4, minute: 0)
        assertCandle(c(t.addingTimeInterval(-1)), thu.at(hour: 3, minute: 55), t, .overnight)
        assertCandle(c(t), t, thu.at(hour: 4, minute: 5), .preMarket)
        assertCandle(c(t.addingTimeInterval(-1), 60), thu.at(hour: 3, minute: 0), t, .overnight)
        assertCandle(c(t, 60), t, thu.at(hour: 5, minute: 0), .preMarket)
    }

    func testBeforeTheOvernightSessionBeganCandlesStartAtFour() {
        // Friday 4 December 2026 had no overnight session.
        let d = Day(2026, 12, 4)
        assertResting(c(d.at(hour: 3, minute: 0)), resumes: d.at(hour: 4, minute: 0))
        assertCandle(c(d.at(hour: 4, minute: 0)), d.at(hour: 4, minute: 0), d.at(hour: 4, minute: 5), .preMarket)
    }

    func testTheWeekend() {
        let fridayClose = fri.at(hour: 20, minute: 0), sundayOpen = sun.at(hour: 21, minute: 0)
        assertCandle(c(fridayClose.addingTimeInterval(-1)), fri.at(hour: 19, minute: 55), fridayClose, .afterHours)
        for t in [fridayClose, fri.at(hour: 21, minute: 0), sat.at(hour: 12, minute: 0), sundayOpen.addingTimeInterval(-1)] {
            assertResting(c(t), resumes: sundayOpen)
        }
        assertCandle(c(sundayOpen), sundayOpen, sun.at(hour: 21, minute: 5), .overnight)
        // While closed, the clock-aligned candles run all weekend.
        assertCandle(c(sat.at(hour: 12, minute: 7), 10, hours: .always), sat.at(hour: 12, minute: 0), sat.at(hour: 12, minute: 10), .closed)
        assertCandle(c(sundayOpen.addingTimeInterval(-1), 60, hours: .always), sun.at(hour: 20, minute: 0), sundayOpen, .closed)
    }

    func testAHolidayEvening() {
        // No overnight session the evening before Christmas Day; nothing on the day; Sunday 21:00 again.
        let resume = Day(2026, 12, 27).at(hour: 21, minute: 0)
        for t in [eve.at(hour: 21, minute: 0), Day(2026, 12, 25).at(hour: 12, minute: 0), Day(2026, 12, 26).at(hour: 23, minute: 0)] {
            assertResting(c(t), resumes: resume)
        }
        // A Monday holiday (MLK Day, 18 January 2027): nothing Sunday night, Monday 21:00 again.
        let mlk = Day(2027, 1, 18)
        assertResting(c(Day(2027, 1, 17).at(hour: 21, minute: 30)), resumes: mlk.at(hour: 21, minute: 0))
        assertCandle(c(mlk.at(hour: 21, minute: 0)), mlk.at(hour: 21, minute: 0), mlk.at(hour: 21, minute: 5), .overnight)
        // A closure from the overrides file rests too.
        let shut = NYSECalendar(overrides: .init(closed: ["2026-12-16"]))
        let x = CandleClock.candle(at: wed.at(hour: 11, minute: 0), calendar: shut, minutes: 5)
        XCTAssertEqual(x.state, .resting(resumes: wed.at(hour: 21, minute: 0)))
    }

    // MARK: DST

    func testSpringForward() {
        // Sunday 14 March 2027: 02:00 EST becomes 03:00 EDT. The market is closed; the
        // clock-aligned candles keep real lengths, and the week opens at 21:00 EDT.
        let sunday = Day(2027, 3, 14), monday = Day(2027, 3, 15)
        let last = c(sunday.at(hour: 1, minute: 59, second: 59), hours: .always)
        assertCandle(last, sunday.at(hour: 1, minute: 55), sunday.at(hour: 3, minute: 0), .closed)
        XCTAssertEqual(last.end!.timeIntervalSince(last.start!), 300)
        let hour = c(sunday.at(hour: 1, minute: 30), 60, hours: .always)
        XCTAssertEqual(hour.end!.timeIntervalSince(hour.start!), 3600)
        assertCandle(c(sunday.at(hour: 3, minute: 0), hours: .always), sunday.at(hour: 3, minute: 0), sunday.at(hour: 3, minute: 5), .closed)
        assertResting(c(sunday.at(hour: 3, minute: 0)), resumes: sunday.at(hour: 21, minute: 0))
        assertCandle(c(sunday.at(hour: 21, minute: 0)), sunday.at(hour: 21, minute: 0), sunday.at(hour: 21, minute: 5), .overnight)
        // Monday's sessions are on New York time, the new offset.
        assertCandle(c(monday.at(hour: 9, minute: 30), 60), monday.at(hour: 9, minute: 30), monday.at(hour: 10, minute: 30), .regular)
        XCTAssertEqual(NewYork.timeZone.secondsFromGMT(for: monday.at(hour: 9, minute: 30)), -4 * 3600)
        // And Friday before, on the old one.
        let friday = Day(2027, 3, 12)
        assertCandle(c(friday.at(hour: 9, minute: 30), 60), friday.at(hour: 9, minute: 30), friday.at(hour: 10, minute: 30), .regular)
        XCTAssertEqual(NewYork.timeZone.secondsFromGMT(for: friday.at(hour: 9, minute: 30)), -5 * 3600)
    }

    func testFallBack() {
        // Sunday 7 November 2027: 01:00–02:00 happens twice. Each is its own hour.
        let sunday = Day(2027, 11, 7)
        let firstOne = sunday.at(hour: 1, minute: 0)          // EDT
        let secondOne = firstOne.addingTimeInterval(3600)      // 01:00 again, EST
        XCTAssertEqual(NewYork.timeZone.secondsFromGMT(for: firstOne), -4 * 3600)
        XCTAssertEqual(NewYork.timeZone.secondsFromGMT(for: secondOne), -5 * 3600)
        XCTAssertEqual(NewYork.calendar.component(.hour, from: secondOne), 1)
        let a = c(firstOne.addingTimeInterval(1800), 60, hours: .always)
        let b = c(secondOne.addingTimeInterval(1800), 60, hours: .always)
        assertCandle(a, firstOne, secondOne, .closed)
        assertCandle(b, secondOne, secondOne.addingTimeInterval(3600), .closed)
        assertCandle(c(secondOne.addingTimeInterval(-1), 15, hours: .always),
                     secondOne.addingTimeInterval(-900), secondOne, .closed)
        assertCandle(c(sunday.at(hour: 21, minute: 0), 60), sunday.at(hour: 21, minute: 0), sunday.at(hour: 22, minute: 0), .overnight)
        let monday = Day(2027, 11, 8)
        assertCandle(c(monday.at(hour: 4, minute: 0)), monday.at(hour: 4, minute: 0), monday.at(hour: 4, minute: 5), .preMarket)
        XCTAssertEqual(NewYork.timeZone.secondsFromGMT(for: monday.at(hour: 4, minute: 0)), -5 * 3600)
    }

    // MARK: No memory

    func testTheTimeframeChangedMidCandle() {
        let t = wed.at(hour: 10, minute: 7, second: 30)
        assertCandle(c(t, 5), wed.at(hour: 10, minute: 5), wed.at(hour: 10, minute: 10), .regular)
        let fifteen = c(t, 15)
        assertCandle(fifteen, wed.at(hour: 10, minute: 0), wed.at(hour: 10, minute: 15), .regular)
        XCTAssertEqual(fifteen.fraction, 0.5, accuracy: 1e-9)
        XCTAssertEqual(fifteen.secondsLeft, 450)
        assertCandle(c(t, 2), wed.at(hour: 10, minute: 6), wed.at(hour: 10, minute: 8), .regular)
    }

    func testAJumpInTimeShowsTheCandleOfTheNewTime() {
        // Waking from sleep or a simulation jump: the candle depends on the time alone,
        // so what comes after a jump is what a fresh start at that time shows.
        let before = wed.at(hour: 10, minute: 7)
        let after = thu.at(hour: 15, minute: 58, second: 40)
        _ = c(before)
        assertCandle(c(after), thu.at(hour: 15, minute: 55), thu.at(hour: 16, minute: 0), .regular)
        XCTAssertEqual(c(after).secondsLeft, 80)
        // Backwards too (the Mac's clock set back).
        assertCandle(c(before), wed.at(hour: 10, minute: 5), wed.at(hour: 10, minute: 10), .regular)
    }

    func testFractionAndSecondsLeftStayInRange() {
        var t = wed.at(hour: 3, minute: 59)
        while t < wed.at(hour: 4, minute: 2) {
            for m in Candle.choices {
                let x = c(t, m)
                XCTAssertGreaterThanOrEqual(x.fraction, 0)
                XCTAssertLessThan(x.fraction, 1)
                XCTAssertGreaterThan(x.secondsLeft, 0)
                XCTAssertLessThanOrEqual(x.secondsLeft, Double(m) * 60)
            }
            t = t.addingTimeInterval(0.25)
        }
    }

    // MARK: Agreement with the tick and the countdown

    func testTheCandleTheTickAndTheCountdownAgreeToTheSecond() {
        for day in [wed, eve] {
            let s = cal.session(on: day)!
            for hourly in HourlyAlignment.allCases {
                for m in Candle.choices {
                    var t = s.open
                    while t < s.close {
                        let x = c(t, m, hourly: hourly)
                        let label = "\(m) \(hourly) \(t)"
                        // The countdown counts to the candle's end…
                        XCTAssertEqual(Candle.nextClose(after: t, session: s, minutes: m, hourly: hourly), x.end, label)
                        // …and the tick sounds when a candle starts, but not at the open (its own bell).
                        let ticks = ClockLogic.candleClose(after: t.addingTimeInterval(-1), through: t, calendar: cal,
                                                           minutes: m, hourly: hourly) != nil
                        XCTAssertEqual(ticks, t == x.start && t != s.open && x.phase == .regular, label)
                        t = t.addingTimeInterval(1)
                    }
                }
            }
        }
    }

    func testTheLineSaysWhatTheCandleSays() {
        for (m, t) in [(5, wed.at(hour: 10, minute: 2, second: 47)), (60, wed.at(hour: 15, minute: 40)),
                       (2, wed.at(hour: 11, minute: 0, second: 1)), (10, wed.at(hour: 14, minute: 59, second: 59))] {
            for hourly in HourlyAlignment.allCases {
                let line = ClockLogic.sessionLine(at: t, calendar: cal,
                                                  options: LineOptions(candleMinutes: m, candleCountdown: true, hourly: hourly))
                XCTAssertEqual(line.lead, "\(Candle.label(m)) closes in \(Countdown.format(c(t, m, hourly: hourly).secondsLeft))")
            }
        }
        // The hourly candle on the clock hour closes at 16:00 too, but counts from 15:00.
        let line = ClockLogic.sessionLine(at: wed.at(hour: 14, minute: 40), calendar: cal,
                                          options: LineOptions(candleMinutes: 60, candleCountdown: true, hourly: .clockHour))
        XCTAssertEqual(line.lead, "1h closes in 20:00")
    }

    func testOnTheClockHourTheTickMovesToTheHour() {
        let fire = { (t: Date, h: HourlyAlignment) in
            ClockLogic.firings(after: t.addingTimeInterval(-1), through: t, calendar: self.cal,
                               options: LineOptions(candleMinutes: 60, candleTick: true, hourly: h))
        }
        XCTAssertEqual(fire(wed.at(hour: 11, minute: 30), .sessionOpen), [.candleTick])
        XCTAssertEqual(fire(wed.at(hour: 11, minute: 0), .sessionOpen), [])
        XCTAssertEqual(fire(wed.at(hour: 11, minute: 0), .clockHour), [.candleTick])
        XCTAssertEqual(fire(wed.at(hour: 11, minute: 30), .clockHour), [])
        // 10:00 is the end of the opening range: its bell, not the tick.
        XCTAssertEqual(fire(wed.at(hour: 10, minute: 0), .clockHour), [.event(.rangeStage(minutes: 30))])
        XCTAssertEqual(fire(wed.at(hour: 9, minute: 30), .clockHour), [.event(.open)])
        XCTAssertEqual(fire(wed.at(hour: 16, minute: 0), .clockHour), [.event(.close)])
    }

    // MARK: The line with the live candle on

    func testWithTheLiveCandleOnTheLineDropsOnlyItsCandleCountdown() {
        let on = LineOptions(headsUpMinutes: 5, candleMinutes: 5, candleCountdown: true, liveCandle: true)
        let off = LineOptions(headsUpMinutes: 5, candleMinutes: 5, candleCountdown: true)
        let t = wed.at(hour: 10, minute: 2, second: 47)
        XCTAssertEqual(ClockLogic.sessionLine(at: t, calendar: cal, options: off).text, "5m closes in 2:13")
        XCTAssertEqual(ClockLogic.sessionLine(at: t, calendar: cal, options: on).text, "Open")
        // Heads-ups, alerts and notices still show.
        XCTAssertEqual(ClockLogic.sessionLine(at: wed.at(hour: 15, minute: 57), calendar: cal, options: on).text, "Close in 3:00")
        var alerting = on
        alerting.alerts = [CustomAlert(hour: 10, minute: 5, label: "CPI")]
        XCTAssertEqual(ClockLogic.sessionLine(at: t, calendar: cal, options: alerting).text, "CPI in 2:13")
        XCTAssertEqual(ClockLogic.sessionLine(at: eve.at(hour: 11, minute: 2), calendar: cal, options: on).text, "Open · Early close 13:00")
        // The tick is separate and stays as chosen.
        var ticking = on
        ticking.candleTick = true
        let five = wed.at(hour: 10, minute: 5)
        XCTAssertEqual(ClockLogic.firings(after: five.addingTimeInterval(-1), through: five, calendar: cal, options: ticking), [.candleTick])
    }

    // MARK: Addendum: the clock hour by default

    func testTheDefaults() {
        // Hourly on the clock hour, the stock sessions only, unless chosen otherwise.
        let x = CandleClock.candle(at: wed.at(hour: 9, minute: 45), calendar: cal, minutes: 60)
        assertCandle(x, wed.at(hour: 9, minute: 0), wed.at(hour: 10, minute: 0), .preMarket)
        XCTAssertEqual(LineOptions().hourly, .clockHour)
        XCTAssertEqual(CandleClock.candle(at: wed.at(hour: 20, minute: 30), calendar: cal, minutes: 5).state,
                       .resting(resumes: wed.at(hour: 21, minute: 0)))
    }

    func testNineThirtyAtOneHour() {
        let open = wed.at(hour: 9, minute: 30), nine = wed.at(hour: 9, minute: 0), ten = wed.at(hour: 10, minute: 0)
        // On the clock hour: one candle 09:00–10:00, the same either side of the open.
        for (t, left) in [(open.addingTimeInterval(-1), 1801.0), (open, 1800), (open.addingTimeInterval(1), 1799)] {
            let x = c(t, 60, hourly: .clockHour)
            assertCandle(x, nine, ten, .preMarket)
            XCTAssertEqual(x.market, .stocks)
            XCTAssertEqual(x.secondsLeft, left)
            XCTAssertFalse(x.isShort)
        }
        // From 09:30: 09:00–09:30 ends at the open, 09:30–10:30 starts there.
        assertCandle(c(open.addingTimeInterval(-1), 60), nine, open, .preMarket)
        assertCandle(c(open, 60), open, wed.at(hour: 10, minute: 30), .regular)
        assertCandle(c(open.addingTimeInterval(1), 60), open, wed.at(hour: 10, minute: 30), .regular)
        // The tick and countdown follow the same choice: on the clock hour the first
        // hourly close after the open is 10:00 (the range bell), from 09:30 it's 10:30.
        let s = cal.session(on: wed)!
        XCTAssertEqual(Candle.nextClose(after: open, session: s, minutes: 60, hourly: .clockHour), ten)
        XCTAssertEqual(Candle.nextClose(after: open, session: s, minutes: 60, hourly: .sessionOpen), wed.at(hour: 10, minute: 30))
    }

    // MARK: Addendum: futures hours

    private func f(_ at: Date, _ m: Int = 5, _ hours: CandleHours = .stocksAndFutures) -> LiveCandle {
        c(at, m, hourly: .clockHour, hours: hours)
    }

    private func assertMarket(_ x: LiveCandle, _ market: LiveCandle.Market, _ start: Date, _ end: Date,
                              file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(x.state, .running, file: file, line: line)
        XCTAssertEqual(x.market, market, file: file, line: line)
        XCTAssertEqual(x.start, start, "start", file: file, line: line)
        XCTAssertEqual(x.end, end, "end", file: file, line: line)
    }

    func testTheFuturesWeek() {
        // CME equity index futures: Sunday 18:00 to Friday 17:00 New York, a break 17:00–18:00.
        XCTAssertFalse(FuturesHours.isOpen(at: sun.at(hour: 17, minute: 59, second: 59)))
        XCTAssertTrue(FuturesHours.isOpen(at: sun.at(hour: 18, minute: 0)))
        XCTAssertTrue(FuturesHours.isOpen(at: wed.at(hour: 16, minute: 59, second: 59)))
        XCTAssertFalse(FuturesHours.isOpen(at: wed.at(hour: 17, minute: 0)))
        XCTAssertFalse(FuturesHours.isOpen(at: wed.at(hour: 17, minute: 59, second: 59)))
        XCTAssertTrue(FuturesHours.isOpen(at: wed.at(hour: 18, minute: 0)))
        XCTAssertTrue(FuturesHours.isOpen(at: fri.at(hour: 16, minute: 59, second: 59)))
        XCTAssertFalse(FuturesHours.isOpen(at: fri.at(hour: 17, minute: 0)))
        XCTAssertFalse(FuturesHours.isOpen(at: sat.at(hour: 12, minute: 0)))
        XCTAssertEqual(FuturesHours.nextOpen(after: fri.at(hour: 17, minute: 0)), sun.at(hour: 18, minute: 0))
        XCTAssertEqual(FuturesHours.nextOpen(after: wed.at(hour: 17, minute: 0)), wed.at(hour: 18, minute: 0))
        XCTAssertEqual(FuturesHours.nextClose(after: wed.at(hour: 18, minute: 0)), thu.at(hour: 17, minute: 0))
        XCTAssertEqual(FuturesHours.nextClose(after: wed.at(hour: 9, minute: 0)), wed.at(hour: 17, minute: 0))
    }

    func testSundaySixPM() {
        let six = sun.at(hour: 18, minute: 0), nine = sun.at(hour: 21, minute: 0)
        assertResting(f(six.addingTimeInterval(-1)), resumes: six)
        let x = f(six)
        assertMarket(x, .futures, six, sun.at(hour: 18, minute: 5))
        XCTAssertEqual(x.phase, .closed, "the stock market is still closed")
        assertMarket(f(six, 60), .futures, six, sun.at(hour: 19, minute: 0))
        assertMarket(f(nine.addingTimeInterval(-1)), .futures, sun.at(hour: 20, minute: 55), nine)
        assertMarket(f(nine), .stocks, nine, sun.at(hour: 21, minute: 5))
        // Stocks only: resting until 21:00.
        assertResting(f(six, 5, .stocks), resumes: nine)
        // Always: the clock before 18:00, then the futures.
        assertMarket(f(six.addingTimeInterval(-1), 5, .always), .clock, sun.at(hour: 17, minute: 55), six)
        assertMarket(f(six, 5, .always), .futures, six, sun.at(hour: 18, minute: 5))
    }

    func testWeekdaysFiveToSixPM() {
        // The futures break falls inside after-hours, so the stock candle runs on.
        for hours in CandleHours.allCases {
            for t in [wed.at(hour: 17, minute: 0), wed.at(hour: 17, minute: 30), wed.at(hour: 17, minute: 59, second: 59)] {
                let x = f(t, 5, hours)
                XCTAssertEqual(x.market, .stocks, "\(hours)")
                XCTAssertEqual(x.phase, .afterHours, "\(hours)")
            }
        }
        assertMarket(f(wed.at(hour: 17, minute: 0), 60), .stocks, wed.at(hour: 17, minute: 0), wed.at(hour: 18, minute: 0))
    }

    func testWeekdaysEightToNinePM() {
        let eight = wed.at(hour: 20, minute: 0), nine = wed.at(hour: 21, minute: 0)
        assertMarket(f(eight.addingTimeInterval(-1)), .stocks, wed.at(hour: 19, minute: 55), eight)
        assertMarket(f(eight), .futures, eight, wed.at(hour: 20, minute: 5))
        assertMarket(f(eight, 60), .futures, eight, nine)
        assertMarket(f(nine.addingTimeInterval(-1), 15), .futures, wed.at(hour: 20, minute: 45), nine)
        assertMarket(f(nine), .stocks, nine, wed.at(hour: 21, minute: 5))
        assertResting(f(eight, 5, .stocks), resumes: nine)
        assertMarket(f(eight, 5, .always), .futures, eight, wed.at(hour: 20, minute: 5))
    }

    func testFridayFivePM() {
        // Futures stop at 17:00; after-hours stocks run on to 20:00.
        let five = fri.at(hour: 17, minute: 0)
        for hours in CandleHours.allCases {
            assertMarket(f(five.addingTimeInterval(-1), 5, hours), .stocks, fri.at(hour: 16, minute: 55), five)
            assertMarket(f(five, 5, hours), .stocks, five, fri.at(hour: 17, minute: 5))
        }
    }

    func testFridayEightPM() {
        let eight = fri.at(hour: 20, minute: 0)
        assertMarket(f(eight.addingTimeInterval(-1)), .stocks, fri.at(hour: 19, minute: 55), eight)
        assertResting(f(eight), resumes: sun.at(hour: 18, minute: 0))
        assertResting(f(sat.at(hour: 12, minute: 0)), resumes: sun.at(hour: 18, minute: 0))
        assertResting(f(eight, 5, .stocks), resumes: sun.at(hour: 21, minute: 0))
        assertMarket(f(eight, 5, .always), .clock, eight, fri.at(hour: 20, minute: 5))
        assertMarket(f(sat.at(hour: 12, minute: 7), 10, .always), .clock, sat.at(hour: 12, minute: 0), sat.at(hour: 12, minute: 10))
    }

    func testNoGapFromSundaySixPMToFridayEightPM() {
        // A normal week (13–18 December 2026): candle after candle, each starting where
        // the last ended, for every timeframe.
        let from = Day(2026, 12, 13).at(hour: 18, minute: 0), to = fri.at(hour: 20, minute: 0)
        for m in Candle.choices {
            var t = from, count = 0
            while t < to {
                let x = f(t, m)
                XCTAssertEqual(x.state, .running, "\(m) at \(t)")
                XCTAssertEqual(x.start, t, "\(m) at \(t)")
                XCTAssertFalse(x.isShort, "\(m) at \(t): every boundary is on the hour")
                t = x.end!
                count += 1
            }
            XCTAssertEqual(t, to)
            XCTAssertEqual(count, Int(to.timeIntervalSince(from)) / (m * 60), "\(m)")
        }
        assertResting(f(to), resumes: sun.at(hour: 18, minute: 0))
    }

    // MARK: Part 2: futures holidays

    private let fut = FuturesCalendar.standard
    private func open(_ t: Date) -> Bool { fut.isOpen(at: t) }

    func testChristmas2026() {
        // Thursday 24 December: futures halt at 13:15 with no evening session; Friday shut;
        // back Sunday 27 December 18:00. Stocks close early at 13:00, after-hours to 17:00.
        let sunday = Day(2026, 12, 27)
        XCTAssertTrue(open(eve.at(hour: 13, minute: 14, second: 59)))
        XCTAssertFalse(open(eve.at(hour: 13, minute: 15)))
        XCTAssertFalse(open(eve.at(hour: 18, minute: 0)))
        XCTAssertFalse(open(Day(2026, 12, 25).at(hour: 12, minute: 0)))
        XCTAssertEqual(fut.nextOpen(after: eve.at(hour: 13, minute: 15)), sunday.at(hour: 18, minute: 0))
        XCTAssertEqual(fut.nextClose(after: eve.at(hour: 10, minute: 0)), eve.at(hour: 13, minute: 15))
        // The candle: stock after-hours until 17:00, then resting until Sunday 18:00, Christmas Day included.
        assertMarket(f(eve.at(hour: 16, minute: 59)), .stocks, eve.at(hour: 16, minute: 55), eve.at(hour: 17, minute: 0))
        for t in [eve.at(hour: 17, minute: 0), eve.at(hour: 18, minute: 30), Day(2026, 12, 25).at(hour: 12, minute: 0),
                  Day(2026, 12, 26).at(hour: 12, minute: 0), sunday.at(hour: 17, minute: 59, second: 59)] {
            assertResting(f(t), resumes: sunday.at(hour: 18, minute: 0))
        }
        assertMarket(f(sunday.at(hour: 18, minute: 0)), .futures, sunday.at(hour: 18, minute: 0), sunday.at(hour: 18, minute: 5))
        // Stocks only, unchanged: resting from 17:00 to Sunday 21:00.
        assertResting(f(eve.at(hour: 17, minute: 0), 5, .stocks), resumes: sunday.at(hour: 21, minute: 0))
    }

    func testNewYear2027() {
        // Thursday 31 December 2026 closes at 17:00 as usual, with no evening session;
        // Friday 1 January shut; back Sunday 3 January 18:00.
        let nye = Day(2026, 12, 31), sunday = Day(2027, 1, 3)
        XCTAssertTrue(open(nye.at(hour: 16, minute: 59, second: 59)))
        XCTAssertFalse(open(nye.at(hour: 18, minute: 0)))
        XCTAssertEqual(fut.nextOpen(after: nye.at(hour: 17, minute: 0)), sunday.at(hour: 18, minute: 0))
        // After the stocks' 20:00 close, resting to Sunday 18:00 (no overnight stock
        // session before the holiday either).
        assertResting(f(nye.at(hour: 20, minute: 0)), resumes: sunday.at(hour: 18, minute: 0))
        assertResting(f(Day(2027, 1, 1).at(hour: 10, minute: 0)), resumes: sunday.at(hour: 18, minute: 0))
    }

    func testAMondayHoliday() {
        // MLK Day 2027: futures trade Sunday 18:00 to Monday 13:00, then 18:00 again; no stocks until Monday 21:00.
        let mlk = Day(2027, 1, 18)
        assertMarket(f(Day(2027, 1, 17).at(hour: 18, minute: 0)), .futures, Day(2027, 1, 17).at(hour: 18, minute: 0),
                     Day(2027, 1, 17).at(hour: 18, minute: 5))
        assertMarket(f(mlk.at(hour: 12, minute: 59, second: 59)), .futures, mlk.at(hour: 12, minute: 55), mlk.at(hour: 13, minute: 0))
        assertMarket(f(mlk.at(hour: 12, minute: 30), 60), .futures, mlk.at(hour: 12, minute: 0), mlk.at(hour: 13, minute: 0))
        assertResting(f(mlk.at(hour: 13, minute: 0)), resumes: mlk.at(hour: 18, minute: 0))
        assertMarket(f(mlk.at(hour: 18, minute: 0)), .futures, mlk.at(hour: 18, minute: 0), mlk.at(hour: 18, minute: 5))
        assertMarket(f(mlk.at(hour: 21, minute: 0)), .stocks, mlk.at(hour: 21, minute: 0), mlk.at(hour: 21, minute: 5))
    }

    func testThe2027Table() {
        let t = { (y: Int, m: Int, d: Int, h: Int, mi: Int) in Day(y, m, d).at(hour: h, minute: mi) }
        // Halts at 13:00, open again at 18:00.
        for (m, d) in [(1, 18), (2, 15), (5, 31), (7, 5), (9, 6), (11, 25)] {
            XCTAssertTrue(open(t(2027, m, d, 12, 59)), "\(m)/\(d)")
            XCTAssertFalse(open(t(2027, m, d, 13, 0)), "\(m)/\(d)")
            XCTAssertEqual(fut.nextOpen(after: t(2027, m, d, 13, 0)), t(2027, m, d, 18, 0), "\(m)/\(d)")
        }
        // Good Friday: shut from Thursday's 17:00 to Sunday 18:00.
        XCTAssertFalse(open(t(2027, 3, 25, 18, 0)))
        XCTAssertEqual(fut.nextOpen(after: t(2027, 3, 25, 17, 0)), t(2027, 3, 28, 18, 0))
        // Juneteenth (observed Friday 18 June): 13:00, then the weekend.
        XCTAssertTrue(open(t(2027, 6, 18, 12, 59)))
        XCTAssertEqual(fut.nextOpen(after: t(2027, 6, 18, 13, 0)), t(2027, 6, 20, 18, 0))
        // The day after Thanksgiving: 13:15, then the weekend.
        XCTAssertTrue(open(t(2027, 11, 26, 13, 14)))
        XCTAssertFalse(open(t(2027, 11, 26, 13, 15)))
        XCTAssertEqual(fut.nextOpen(after: t(2027, 11, 26, 13, 15)), t(2027, 11, 28, 18, 0))
        // Christmas 2027 (observed Friday 24 December): Thursday closes at 17:00 with no
        // evening session; back Sunday 26 December.
        XCTAssertTrue(open(t(2027, 12, 23, 16, 59)))
        XCTAssertFalse(open(t(2027, 12, 23, 18, 0)))
        XCTAssertEqual(fut.nextOpen(after: t(2027, 12, 23, 17, 0)), t(2027, 12, 26, 18, 0))
        // Friday 31 December 2027 is a normal Friday.
        XCTAssertTrue(open(t(2027, 12, 31, 12, 0)))
        XCTAssertEqual(FuturesCalendar.known.count, 13)
    }

    func testAHolidayNotInTheTableFollowsTheNormalWeek() {
        let none = FuturesCalendar(entries: [])
        let x = CandleClock.candle(at: Day(2026, 12, 25).at(hour: 12, minute: 0), calendar: cal, minutes: 5,
                                   hours: .stocksAndFutures, futures: none)
        XCTAssertEqual(x.market, .futures)
        XCTAssertTrue(none.isOpen(at: Day(2027, 1, 18).at(hour: 15, minute: 0)))
    }

    func testTheOverridesFileAddsAndCorrects() throws {
        let file = try OverridesFile.parse(Data(#"{"futures": {"closed": ["2027-04-02"], "earlyClose": ["2027-03-05"], "open": ["2027-01-18"]}}"#.utf8))
        XCTAssertEqual(file.futures.closed, ["2027-04-02"])
        XCTAssertEqual(file.summary, "Loaded 0 NYSE, 0 London, 0 Tokyo and 3 futures dates")
        let f = FuturesCalendar(overrides: file.futures)
        // A shut day: from Thursday 17:00 to Sunday.
        XCTAssertFalse(f.isOpen(at: Day(2027, 4, 1).at(hour: 20, minute: 0)))
        XCTAssertFalse(f.isOpen(at: Day(2027, 4, 2).at(hour: 10, minute: 0)))
        // An early close: 13:00 to 18:00.
        XCTAssertFalse(f.isOpen(at: Day(2027, 3, 5).at(hour: 13, minute: 30)))
        XCTAssertTrue(f.isOpen(at: Day(2027, 3, 5).at(hour: 12, minute: 59)))
        // "open" drops MLK Day's halt from the table.
        XCTAssertTrue(f.isOpen(at: Day(2027, 1, 18).at(hour: 15, minute: 0)))
        // A file without "futures" reads as before.
        XCTAssertEqual(try OverridesFile.parse(Data(#"{"closed": ["2027-04-02"]}"#.utf8)).summary,
                       "Loaded 1 NYSE, 0 London and 0 Tokyo dates")
        XCTAssertEqual(try OverridesFile.parse(Data(#"{"futures": {"closed": ["2027-02-30"]}}"#.utf8)).rejected, ["2027-02-30"])
    }

    // MARK: Part 2: the words beside the candle

    func testTheCandleText() {
        XCTAssertEqual(CandleText.timeLeft(300), "5:00")
        XCTAssertEqual(CandleText.timeLeft(3600), "60:00")
        XCTAssertEqual(CandleText.timeLeft(3149.5), "52:30")
        XCTAssertEqual(CandleText.timeLeft(0.2), "0:01")
        XCTAssertEqual(CandleText.timeLeft(150), "2:30")
        XCTAssertEqual(Candle.choices.map(CandleText.label),
                       ["1 MIN", "2 MIN", "3 MIN", "5 MIN", "10 MIN", "15 MIN", "30 MIN", "1 HOUR"])
        // The last seconds: 5 on a 1-minute candle, 10 on the others.
        let t = wed.at(hour: 11, minute: 10)
        XCTAssertTrue(CandleText.isLastSeconds(c(t.addingTimeInterval(-5), 1)))
        XCTAssertFalse(CandleText.isLastSeconds(c(t.addingTimeInterval(-6), 1)))
        XCTAssertTrue(CandleText.isLastSeconds(c(t.addingTimeInterval(-10), 5)))
        XCTAssertFalse(CandleText.isLastSeconds(c(t.addingTimeInterval(-11), 5)))
        XCTAssertFalse(CandleText.isLastSeconds(c(fri.at(hour: 20, minute: 30))))
        // Never "0:00" while running: one second before the end reads 0:01.
        XCTAssertEqual(CandleText.timeLeft(c(t.addingTimeInterval(-1)).secondsLeft), "0:01")
        XCTAssertEqual(CandleText.timeLeft(c(t).secondsLeft), "5:00")
    }

    // MARK: Part 2: the line on a small panel

    private func smallLine(_ at: Date, _ hours: CandleHours = .stocksAndFutures, alerts: [CustomAlert] = [],
                           headsUp: Int = 5, onLine: Bool = true) -> String {
        ClockLogic.sessionLine(at: at, calendar: cal, options: LineOptions(headsUpMinutes: headsUp, candleMinutes: 5, candleCountdown: true,
                                                                           alerts: alerts, liveCandle: true, candleHours: hours,
                                                                           candleOnLine: onLine)).text
    }

    func testOnASmallPanelTheLineCarriesTheTimeLeftWheneverTheCandleRuns() {
        XCTAssertEqual(smallLine(wed.at(hour: 11, minute: 7, second: 30)), "5m closes in 2:30")
        XCTAssertEqual(smallLine(wed.at(hour: 23, minute: 12, second: 20)), "5m closes in 2:40", "overnight")
        XCTAssertEqual(smallLine(wed.at(hour: 6, minute: 0, second: 1)), "5m closes in 4:59", "pre-market")
        XCTAssertEqual(smallLine(wed.at(hour: 20, minute: 32, second: 40)), "5m closes in 2:20", "futures hours")
        XCTAssertEqual(smallLine(eve.at(hour: 11, minute: 2)), "5m closes in 3:00 · Early close 13:00", "the notice stays")
        // Resting: the session line as usual.
        XCTAssertEqual(smallLine(wed.at(hour: 20, minute: 32, second: 40), .stocks), "Overnight in 27:20")
        XCTAssertEqual(smallLine(fri.at(hour: 20, minute: 30)), "Closed · Weekend")
        // Alerts and heads-ups still win.
        XCTAssertEqual(smallLine(wed.at(hour: 15, minute: 57)), "Close in 3:00")
        XCTAssertEqual(smallLine(wed.at(hour: 11, minute: 7), alerts: [CustomAlert(hour: 11, minute: 10, label: "CPI")]), "CPI in 3:00")
        // Beside the candle (a big panel), never on the line.
        XCTAssertEqual(smallLine(wed.at(hour: 11, minute: 7, second: 30), onLine: false), "Open")
        XCTAssertEqual(smallLine(wed.at(hour: 20, minute: 32, second: 40), onLine: false), "Overnight in 27:20")
    }

    // MARK: QA round 1

    /// T1: with the stock market closed by the overrides file, the futures halt at 13:15
    /// fell inside an "All hours" clock candle, which was cut and then restarted on the
    /// grid, counting part of it twice.
    func testAllHoursKeepsOneCandleAcrossAFuturesHalt() throws {
        // Thursday 24 Dec 2026 and Friday 26 Nov 2027 both resume on the Sunday at 18:00.
        for (day, sunday) in [(eve, Day(2026, 12, 27)), (Day(2027, 11, 26), Day(2027, 11, 28))] {
            let shut = NYSECalendar(overrides: .init(closed: [day.description]))
            let halt = day.at(hour: 13, minute: 15)
            for hourly in HourlyAlignment.allCases {
                for m in Candle.choices {
                    let candle = { (t: Date, h: CandleHours) in
                        CandleClock.candle(at: t, calendar: shut, minutes: m, hourly: hourly, hours: h)
                    }
                    let a = candle(halt.addingTimeInterval(-1), .always), b = candle(halt, .always)
                    let label = "\(day) \(m)m \(hourly)"
                    XCTAssertTrue(a.end == b.start || (a.start == b.start && a.end == b.end), "\(label): \(a) then \(b)")
                    // One unbroken clock grid: the candle holding 13:15 is the plain clock candle.
                    let step = Double(m) * 60
                    XCTAssertEqual(b.start?.timeIntervalSince1970, floor(halt.timeIntervalSince1970 / step) * step, label)
                    XCTAssertFalse(b.isShort, label)
                    // Stocks and futures keep the real halt: the candle ends at 13:15, then rests.
                    let f = candle(halt.addingTimeInterval(-1), .stocksAndFutures)
                    XCTAssertEqual(f.end, halt, label)
                    XCTAssertEqual(candle(halt, .stocksAndFutures).state, .resting(resumes: sunday.at(hour: 18, minute: 0)), label)
                }
                // The hour from QA's report: 13:00–14:00 stays 13:00–14:00 at 13:15.
                let h = CandleClock.candle(at: halt, calendar: shut, minutes: 60, hourly: hourly, hours: .always)
                XCTAssertEqual(h.start, day.at(hour: 13, minute: 0))
                XCTAssertEqual(h.end, day.at(hour: 14, minute: 0))
            }
        }
    }

    /// The general rule: walking candle to candle, in every mode, with overrides loaded,
    /// each candle starts where the last ended (or after a rest) and every moment inside
    /// it gives the same candle; none overlap.
    func testConsecutiveCandlesNeverOverlap() throws {
        let files = [
            #"{}"#,
            #"{"closed": ["2026-12-24"]}"#,
            #"{"closed": ["2026-12-24", "2026-12-28"], "earlyClose": ["2026-12-30"]}"#,
            #"{"futures": {"earlyClose": ["2026-12-28", "2026-12-25"], "open": ["2026-12-24"]}}"#,
            #"{"closed": ["2026-12-29"], "futures": {"closed": ["2026-12-29"], "earlyClose": ["2026-12-30"]}}"#,
        ]
        let from = Day(2026, 12, 23).at(hour: 12, minute: 0), to = Day(2027, 1, 5).at(hour: 0, minute: 0)
        for json in files {
            let file = try OverridesFile.parse(Data(json.utf8))
            let ny = NYSECalendar(overrides: file.nyse), fut = FuturesCalendar(overrides: file.futures)
            for hours in CandleHours.allCases { for hourly in HourlyAlignment.allCases { for m in [2, 10, 30, 60] {
                let at = { (t: Date) in CandleClock.candle(at: t, calendar: ny, minutes: m, hourly: hourly, hours: hours, futures: fut) }
                let label = "\(json) \(hours) \(hourly) \(m)m"
                var t = from, steps = 0, failures = 0
                while t < to, steps < 20_000, failures < 3 {
                    steps += 1
                    let c = at(t)
                    guard c.isRunning, let start = c.start, let end = c.end else {
                        guard case .resting(let r?) = c.state, r > t else { XCTFail("\(label): stuck at \(t)"); break }
                        if at(r.addingTimeInterval(-0.5)).isRunning { XCTFail("\(label): rest ends early at \(r)"); failures += 1 }
                        t = r
                        continue
                    }
                    if t > from, start != t { XCTFail("\(label): at \(t) the candle starts \(start)"); failures += 1 }
                    for probe in [start, start.addingTimeInterval((end.timeIntervalSince(start)) / 2), end.addingTimeInterval(-0.5)] {
                        let p = at(probe)
                        if p.start != start || p.end != end { XCTFail("\(label): \(probe) gives \(p.start!)–\(p.end!), not \(start)–\(end)"); failures += 1 }
                    }
                    t = end
                }
            } } }
        }
    }

    /// V1: the candle timer's line uses the candle's own format, as beside the candle; the
    /// old countdown (timer off) keeps its own.
    func testTheTimersLineUsesTheCandleFormat() {
        let t = wed.at(hour: 11, minute: 0)
        let timer = LineOptions(candleMinutes: 60, liveCandle: true, candleOnLine: true)
        XCTAssertEqual(ClockLogic.sessionLine(at: t, calendar: cal, options: timer).lead, "1h closes in 60:00")
        XCTAssertEqual(ClockLogic.sessionLine(at: t.addingTimeInterval(1), calendar: cal, options: timer).lead, "1h closes in 59:59")
        let old = LineOptions(candleMinutes: 60, candleCountdown: true)
        XCTAssertEqual(ClockLogic.sessionLine(at: t, calendar: cal, options: old).lead, "1h closes in 1:00:00")
    }

    /// O1: a date in the overrides file replaces the built-in row for that date.
    func testAFileDateReplacesTheBuiltInRow() throws {
        let goodFriday = Day(2027, 3, 26)
        let f = FuturesCalendar(overrides: .init(earlyClose: ["2027-03-26"]))
        XCTAssertTrue(f.isOpen(at: goodFriday.at(hour: 10, minute: 0)), "the file's halt replaces the built-in shut")
        XCTAssertTrue(f.isOpen(at: Day(2027, 3, 25).at(hour: 20, minute: 0)), "and Thursday evening trades again")
        XCTAssertFalse(f.isOpen(at: goodFriday.at(hour: 13, minute: 0)))
        XCTAssertEqual(FuturesCalendar.replaced(by: .init(earlyClose: ["2027-03-26"])).map(\.name), ["Good Friday"])
        // A shut in the file replaces a built-in halt.
        let mlk = Day(2027, 1, 18)
        XCTAssertFalse(FuturesCalendar(overrides: .init(closed: ["2027-01-18"])).isOpen(at: mlk.at(hour: 10, minute: 0)))
        // One row per date.
        XCTAssertEqual(FuturesCalendar(overrides: .init(closed: ["2027-01-18"], earlyClose: ["2027-01-18"]))
            .entries.filter { $0.day == mlk }.count, 1)
    }

    /// O1: what wins when the file lists one date in more than one list, as for the NYSE
    /// lists: `open` beats `closed`; `earlyClose` applies to a day left open.
    func testWhatWinsWhenTheFileListsADateTwice() {
        let day = Day(2027, 4, 14), d = "2027-04-14"   // a plain Wednesday
        let ten = day.at(hour: 10, minute: 0), two = day.at(hour: 14, minute: 0)
        func cal(_ o: NYSECalendar.Overrides) -> FuturesCalendar { FuturesCalendar(overrides: o) }
        let cases: [(NYSECalendar.Overrides, Bool, Bool, String)] = [
            (.init(closed: [d]), false, false, "closed: shut"),
            (.init(earlyClose: [d]), true, false, "earlyClose: halt at 13:00"),
            (.init(open: [d]), true, true, "open: a normal day"),
            (.init(closed: [d], open: [d]), true, true, "closed + open: open"),
            (.init(earlyClose: [d], open: [d]), true, false, "earlyClose + open: halt"),
            (.init(closed: [d], earlyClose: [d]), false, false, "closed + earlyClose: shut"),
            (.init(closed: [d], earlyClose: [d], open: [d]), true, false, "all three: halt"),
        ]
        for (o, atTen, atTwo, label) in cases {
            XCTAssertEqual(cal(o).isOpen(at: ten), atTen, label)
            XCTAssertEqual(cal(o).isOpen(at: two), atTwo, label)
        }
    }

    /// O1: Settings counts each futures date once.
    func testTheSummaryCountsEachFuturesDateOnce() throws {
        let file = try OverridesFile.parse(Data(#"{"futures": {"open": ["2027-03-26"], "earlyClose": ["2027-03-26", "2027-04-14"]}}"#.utf8))
        XCTAssertEqual(file.summary, "Loaded 0 NYSE, 0 London, 0 Tokyo and 2 futures dates")
    }

    /// O2: the error names what belongs at the level that's wrong.
    func testOverridesErrorsNameTheRightType() {
        func message(_ json: String) -> String? {
            do { _ = try OverridesFile.parse(Data(json.utf8)); return nil } catch { return (error as? OverridesFile.Failure)?.errorDescription }
        }
        let object = "an object, like {\"closed\": [\"2026-12-24\"]}."
        XCTAssertEqual(message(#"{"futures": []}"#), "\"futures\" should be " + object)
        XCTAssertEqual(message(#"{"futures": "x"}"#), "\"futures\" should be " + object)
        XCTAssertEqual(message(#"{"london": 3}"#), "\"london\" should be " + object)
        XCTAssertEqual(message(#"{"futures": {"earlyClose": 20}}"#), "\"futures.earlyClose\" should be a list of dates like \"2026-12-24\".")
        XCTAssertEqual(message(#"{"futures": {"earlyClose": [true]}}"#), "\"futures.earlyClose[0]\" should be a date like \"2026-12-24\".")
        XCTAssertEqual(message(#"{"futures": {"open": [{}]}}"#), "\"futures.open[0]\" should be a date like \"2026-12-24\".")
        XCTAssertEqual(message(#"{"closed": [1]}"#), "\"closed[0]\" should be a date like \"2026-12-24\".")
        XCTAssertEqual(message("[]"), "the top level should be " + object)
    }
}
