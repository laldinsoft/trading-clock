import Foundation
import XCTest
@testable import TradingClockCore

/// A separate timeframe for the open (Omer, 27 Dec): from 09:30, until its candle running
/// at 09:45 closes; then the chosen timeframe joins its own candle under way.
final class OpenTimeframeTests: XCTestCase {
    let cal = NYSECalendar()
    /// A plain Wednesday, and Christmas Eve (an early close).
    let wed = Day(2026, 12, 16), eve = Day(2026, 12, 24)

    private func c(_ t: Date, _ m: Int, open: Int, hourly: HourlyAlignment = .clockHour,
                   hours: CandleHours = .stocks, calendar: NYSECalendar? = nil) -> LiveCandle {
        CandleClock.candle(at: t, calendar: calendar ?? cal, minutes: m, hourly: hourly, hours: hours, open: open)
    }

    /// The brief's moments, as (hour, minute, second).
    static let moments: [(Int, Int, Int)] = [(9, 29, 59), (9, 30, 0), (9, 44, 0), (9, 44, 50), (9, 45, 0), (9, 45, 50),
                                             (9, 45, 59), (9, 46, 0), (9, 46, 5)]

    /// One expected candle: start and end as (hour, minute), its timeframe, and the phase.
    struct Expect { let start: (Int, Int), end: (Int, Int), minutes: Int, phase: SessionPhase }
    private func e(_ s: (Int, Int), _ e: (Int, Int), _ m: Int, _ p: SessionPhase = .regular) -> Expect {
        Expect(start: s, end: e, minutes: m, phase: p)
    }

    private func check(_ day: Day, open: Int, then m: Int, hourly: HourlyAlignment = .clockHour,
                       _ expected: [Expect], at moments: [(Int, Int, Int)] = moments,
                       file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(moments.count, expected.count, file: file, line: line)
        for ((h, mi, s), x) in zip(moments, expected) {
            let t = day.at(hour: h, minute: mi, second: s)
            let got = c(t, m, open: open, hourly: hourly)
            let label = "\(open) then \(m) \(hourly) at \(h):\(mi):\(s)"
            let start = day.at(hour: x.start.0, minute: x.start.1), end = day.at(hour: x.end.0, minute: x.end.1)
            XCTAssertEqual(got.state, .running, label, file: file, line: line)
            XCTAssertEqual(got.start, start, "start, " + label, file: file, line: line)
            XCTAssertEqual(got.end, end, "end, " + label, file: file, line: line)
            XCTAssertEqual(got.minutes, x.minutes, "minutes, " + label, file: file, line: line)
            XCTAssertEqual(got.phase, x.phase, "phase, " + label, file: file, line: line)
            XCTAssertEqual(got.secondsLeft, end.timeIntervalSince(t), "seconds left, " + label, file: file, line: line)
        }
    }

    // MARK: The choices and the handover

    func testTheChoicesAndTheHandover() {
        XCTAssertEqual(OpenTimeframe.choices, [1, 2, 3, 5, 10, 15])
        XCTAssertEqual(OpenTimeframe.length, 15 * 60)
        let s = cal.session(on: wed)!
        let handover = OpenTimeframe.choices.map { NewYork.calendar.dateComponents([.hour, .minute], from: OpenTimeframe.handover(s, minutes: $0)) }
        XCTAssertEqual(handover.map { $0.hour! * 100 + $0.minute! }, [945, 946, 945, 945, 950, 945])
        // Off, or anything saved that isn't a choice: never in force.
        for o in [0, 7, 30, 60, -1] {
            XCTAssertNil(OpenTimeframe.stretch(at: wed.at(hour: 9, minute: 31), session: s, minutes: o), "\(o)")
        }
    }

    // MARK: The brief's pairs

    func testTwoThenFive() {
        check(wed, open: 2, then: 5, [
            e((9, 25), (9, 30), 5, .preMarket), e((9, 30), (9, 32), 2), e((9, 44), (9, 46), 2), e((9, 44), (9, 46), 2),
            e((9, 44), (9, 46), 2), e((9, 44), (9, 46), 2), e((9, 44), (9, 46), 2), e((9, 45), (9, 50), 5), e((9, 45), (9, 50), 5),
        ])
        // At 09:46 the 5-minute candle shows 4:00 left.
        XCTAssertEqual(c(wed.at(hour: 9, minute: 46), 5, open: 2).secondsLeft, 240)
    }

    func testTenThenFiveRunsToNineFifty() {
        let ten = e((9, 40), (9, 50), 10)
        check(wed, open: 10, then: 5, [e((9, 25), (9, 30), 5, .preMarket), e((9, 30), (9, 40), 10), ten, ten, ten, ten, ten, ten, ten])
        check(wed, open: 10, then: 5, [ten, e((9, 50), (9, 55), 5), e((9, 50), (9, 55), 5)],
              at: [(9, 49, 59), (9, 50, 0), (9, 50, 5)])
    }

    func testThreeThenFiveSwitchesAtNineFortyFive() {
        let five = e((9, 45), (9, 50), 5)
        check(wed, open: 3, then: 5, [
            e((9, 25), (9, 30), 5, .preMarket), e((9, 30), (9, 33), 3), e((9, 42), (9, 45), 3), e((9, 42), (9, 45), 3),
            five, five, five, five, five,
        ])
    }

    func testTwoThenAnHourOnTheClockHour() {
        // The 09:00 candle gives way at 09:30 and is picked up at 09:46, on its way to 10:00.
        let hour = e((9, 0), (10, 0), 60, .preMarket), two = e((9, 44), (9, 46), 2)
        check(wed, open: 2, then: 60, hourly: .clockHour, [hour, e((9, 30), (9, 32), 2), two, two, two, two, two, hour, hour])
        XCTAssertEqual(c(wed.at(hour: 9, minute: 46), 60, open: 2).secondsLeft, 14 * 60)
        XCTAssertEqual(c(wed.at(hour: 9, minute: 29, second: 59), 60, open: 2).secondsLeft, 1801, "it doesn't close at 09:30")
    }

    func testTwoThenAnHourFromNineThirty() {
        let two = e((9, 44), (9, 46), 2), hour = e((9, 30), (10, 30), 60)
        check(wed, open: 2, then: 60, hourly: .sessionOpen,
              [e((9, 0), (9, 30), 60, .preMarket), e((9, 30), (9, 32), 2), two, two, two, two, two, hour, hour])
        XCTAssertEqual(c(wed.at(hour: 9, minute: 46), 60, open: 2, hourly: .sessionOpen).secondsLeft, 44 * 60)
    }

    func testTheSameTimeframeTwiceIsTheOptionOff() {
        var t = wed.at(hour: 9, minute: 0)
        while t < wed.at(hour: 10, minute: 10) {
            for m in OpenTimeframe.choices {
                XCTAssertEqual(c(t, m, open: m), c(t, m, open: 0), "\(m) at \(t)")
            }
            t = t.addingTimeInterval(1)
        }
        // And for the brief's pair at its moments, written out.
        let five = { (s: (Int, Int)) in self.e(s, (s.0, s.1 + 5), 5) }
        check(wed, open: 5, then: 5, [e((9, 25), (9, 30), 5, .preMarket), five((9, 30)), five((9, 40)), five((9, 40)),
                                      five((9, 45)), five((9, 45)), five((9, 45)), five((9, 45)), five((9, 45))])
    }

    // MARK: Days

    func testAnEarlyCloseKeepsTheOpen() {
        check(eve, open: 2, then: 5, [
            e((9, 25), (9, 30), 5, .preMarket), e((9, 30), (9, 32), 2), e((9, 44), (9, 46), 2), e((9, 44), (9, 46), 2),
            e((9, 44), (9, 46), 2), e((9, 44), (9, 46), 2), e((9, 44), (9, 46), 2), e((9, 45), (9, 50), 5), e((9, 45), (9, 50), 5),
        ])
        // The day after Thanksgiving too.
        check(Day(2026, 11, 27), open: 10, then: 5, [e((9, 40), (9, 50), 10), e((9, 50), (9, 55), 5)], at: [(9, 45, 0), (9, 50, 0)])
    }

    func testAHolidayAndAWeekendHaveNoOpen() {
        // Christmas Day and a Saturday: no regular hours, so no open's timeframe; with all
        // hours, the chosen timeframe on the clock.
        for day in [Day(2026, 12, 25), Day(2026, 12, 19)] {
            for (h, mi, s) in Self.moments {
                let t = day.at(hour: h, minute: mi, second: s)
                XCTAssertEqual(c(t, 5, open: 2), c(t, 5, open: 0), "\(day) \(h):\(mi):\(s)")
                XCTAssertFalse(c(t, 5, open: 2).isRunning)
                let always = c(t, 5, open: 2, hours: .always)
                XCTAssertEqual(always.minutes, 5)
                XCTAssertEqual(always, c(t, 5, open: 0, hours: .always))
            }
        }
        // A closure from the overrides file, too.
        let shut = NYSECalendar(overrides: .init(closed: ["2026-12-16"]))
        XCTAssertFalse(c(wed.at(hour: 9, minute: 31), 5, open: 2, calendar: shut).isRunning)
        XCTAssertNil(ClockLogic.candleClose(after: wed.at(hour: 9, minute: 31, second: 59), through: wed.at(hour: 9, minute: 32),
                                            calendar: shut, minutes: 5, open: 2))
    }

    func testBothDSTChanges() {
        // Monday 15 March 2027 (the first EDT trading day) and Monday 8 November 2027 (the first EST one), and the
        // Fridays before: the stretch is 09:30–09:46 New York time on each.
        for (day, offset) in [(Day(2027, 3, 12), -5), (Day(2027, 3, 15), -4), (Day(2027, 11, 5), -4), (Day(2027, 11, 8), -5)] {
            XCTAssertEqual(NewYork.timeZone.secondsFromGMT(for: day.at(hour: 9, minute: 30)), offset * 3600, "\(day)")
            check(day, open: 2, then: 5, [
                e((9, 25), (9, 30), 5, .preMarket), e((9, 30), (9, 32), 2), e((9, 44), (9, 46), 2), e((9, 44), (9, 46), 2),
                e((9, 44), (9, 46), 2), e((9, 44), (9, 46), 2), e((9, 44), (9, 46), 2), e((9, 45), (9, 50), 5), e((9, 45), (9, 50), 5),
            ])
            check(day, open: 2, then: 60, hourly: .clockHour, [e((9, 0), (10, 0), 60, .preMarket), e((9, 30), (9, 32), 2), e((9, 0), (10, 0), 60, .preMarket)],
                  at: [(9, 29, 59), (9, 30, 0), (9, 46, 0)])
        }
    }

    // MARK: Off equals today

    /// 0.7.0's tick and countdown, kept here to prove the option off hasn't moved them.
    private func legacyClose(after from: Date, through to: Date, minutes: Int, hourly: HourlyAlignment) -> Date? {
        guard minutes > 0, let s = cal.session(on: Day(to)) else { return nil }
        let step = Double(minutes) * 60
        let a = Candle.anchor(s, minutes: minutes, hourly: hourly)
        let t = a.addingTimeInterval(floor(to.timeIntervalSince(a) / step) * step)
        return t > s.open && t > from && t <= to && t < s.close ? t : nil
    }

    private func legacyNext(after now: Date, session s: SessionTimes, minutes: Int, hourly: HourlyAlignment) -> Date? {
        guard minutes > 0, now >= s.open, now < s.close else { return nil }
        let step = Double(minutes) * 60
        let a = Candle.anchor(s, minutes: minutes, hourly: hourly)
        return min(a.addingTimeInterval((floor(now.timeIntervalSince(a) / step) + 1) * step), s.close)
    }

    func testOffIsTodayToTheSecond() {
        for day in [wed, eve] {
            let s = cal.session(on: day)!
            var t = day.at(hour: 3, minute: 58)
            while t < day.at(hour: 20, minute: 2) {
                for hourly in HourlyAlignment.allCases {
                    for m in Candle.choices {
                        for off in [0, 7] {
                            let label = "\(m) \(hourly) off=\(off) \(t)"
                            XCTAssertEqual(c(t, m, open: off, hourly: hourly), CandleClock.candle(at: t, calendar: cal, minutes: m, hourly: hourly), label)
                            XCTAssertEqual(ClockLogic.candleClose(after: t.addingTimeInterval(-1), through: t, calendar: cal, minutes: m,
                                                                  hourly: hourly, open: off),
                                           legacyClose(after: t.addingTimeInterval(-1), through: t, minutes: m, hourly: hourly), label)
                            XCTAssertEqual(Candle.nextClose(after: t, session: s, minutes: m, hourly: hourly, open: off),
                                           legacyNext(after: t, session: s, minutes: m, hourly: hourly), label)
                        }
                    }
                }
                // Every second near the open, a minute's steps elsewhere (with an odd second).
                let nearOpen = t >= day.at(hour: 9, minute: 20) && t < day.at(hour: 10, minute: 5)
                t = t.addingTimeInterval(nearOpen ? 1 : 61)
            }
        }
    }

    // MARK: The candle, the tick and the countdown agree

    /// Every pair that matters, both alignments for the hour.
    static let pairs: [(open: Int, minutes: Int, hourly: HourlyAlignment)] = {
        var p: [(Int, Int, HourlyAlignment)] = []
        for o in OpenTimeframe.choices {
            for m in Candle.choices {
                for h in (m == 60 ? HourlyAlignment.allCases : [.clockHour]) { p.append((o, m, h)) }
            }
        }
        return p
    }()

    func testTheCandleTheTickAndTheCountdownAgreeToTheSecond() {
        for day in [wed, eve] {
            let s = cal.session(on: day)!
            for (o, m, hourly) in Self.pairs {
                var t = day.at(hour: 9, minute: 25)
                var previous = c(t.addingTimeInterval(-1), m, open: o, hourly: hourly)
                while t < day.at(hour: 10, minute: 35) {
                    let x = c(t, m, open: o, hourly: hourly)
                    let label = "\(o) then \(m) \(hourly) at \(t)"
                    if t >= s.open {
                        // The countdown counts to the shown candle's end…
                        XCTAssertEqual(Candle.nextClose(after: t, session: s, minutes: m, hourly: hourly, open: o), x.end, label)
                    }
                    // …and the line's label names the shown timeframe (every 5 s and either side of
                    // each whole minute: the line is slower to work out).
                    let sec = Int(t.timeIntervalSince(day.at(hour: 9, minute: 25)))
                    if t >= s.open, sec % 5 == 0 || sec % 60 == 59 || sec % 60 == 1 {
                        let line = ClockLogic.sessionLine(at: t, calendar: cal, options: LineOptions(
                            candleMinutes: m, liveCandle: true, hourly: hourly, candleOnLine: true, openMinutes: o))
                        XCTAssertEqual(line.lead, "\(Candle.label(x.minutes)) closes in \(CandleText.timeLeft(x.secondsLeft))", label)
                    }
                    // The tick sounds exactly when the shown candle closed (not at the open: its own bell).
                    let ticks = ClockLogic.candleClose(after: t.addingTimeInterval(-1), through: t, calendar: cal, minutes: m,
                                                       hourly: hourly, open: o) != nil
                    XCTAssertEqual(ticks, previous.end == t && t > s.open, label)
                    // Candles run on or turn over at a close; the only other change is the hourly
                    // candle on the clock hour giving way at 09:30.
                    if previous.end != t, previous != x {
                        XCTAssertTrue(previous.start == x.start && previous.end == x.end
                                      || (t == s.open && m == 60 && hourly == .clockHour), label)
                    }
                    previous = x
                    t = t.addingTimeInterval(1)
                }
            }
        }
    }

    /// A run of real ticks (each just after the second, as the app's timer fires) hears
    /// each close once: the open's up to the handover, the chosen timeframe's after it,
    /// and a range bell in a tick's place.
    private func heard(_ o: Int, _ m: Int, _ hourly: HourlyAlignment = .clockHour, step: TimeInterval = 1,
                       from: (Int, Int) = (9, 25), to: (Int, Int) = (10, 6)) -> [(String, Firing)] {
        let options = LineOptions(candleMinutes: m, candleTick: true, hourly: hourly, openMinutes: o)
        var out: [(String, Firing)] = []
        var cursor = FiringCursor()
        var t = wed.at(hour: from.0, minute: from.1).addingTimeInterval(0.02)
        while t < wed.at(hour: to.0, minute: to.1) {
            for f in cursor.advance(to: t, firings: { ClockLogic.firings(after: $0, through: $1, calendar: self.cal, options: options) }) {
                let c = NewYork.calendar.dateComponents([.hour, .minute], from: t)
                out.append((String(format: "%02d:%02d", c.hour!, c.minute!), f))
            }
            t = t.addingTimeInterval(step)
        }
        return out
    }

    private func ticks(_ h: [(String, Firing)]) -> [String] { h.filter { $0.1 == .candleTick }.map(\.0) }
    private func bells(_ h: [(String, Firing)]) -> [String] { h.filter { $0.1 != .candleTick }.map(\.0) }

    func testNoMissedOrDoubleTick() {
        XCTAssertEqual(ticks(heard(2, 5)), ["09:32", "09:34", "09:36", "09:38", "09:42", "09:44", "09:46", "09:50", "09:55", "10:05"])
        XCTAssertEqual(bells(heard(2, 5)), ["09:30", "09:35", "09:40", "09:45", "10:00"])
        XCTAssertEqual(ticks(heard(10, 5)), ["09:50", "09:55", "10:05"])
        XCTAssertEqual(ticks(heard(3, 5)), ["09:33", "09:36", "09:39", "09:42", "09:50", "09:55", "10:05"])
        XCTAssertEqual(ticks(heard(2, 60, .clockHour)), ["09:32", "09:34", "09:36", "09:38", "09:42", "09:44", "09:46"])
        XCTAssertEqual(ticks(heard(2, 60, .sessionOpen, to: (10, 31))), ["09:32", "09:34", "09:36", "09:38", "09:42", "09:44", "09:46", "10:30"])
        XCTAssertEqual(ticks(heard(5, 5)), ticks(heard(0, 5)))
        XCTAssertEqual(ticks(heard(0, 5)), ["09:50", "09:55", "10:05"])
        // Ticks a little late or uneven (the clock runs a tick behind): the same, each once.
        for (o, m) in [(2, 5), (10, 5), (3, 5), (1, 15), (15, 1)] {
            XCTAssertEqual(ticks(heard(o, m, step: 1.37)), ticks(heard(o, m)), "\(o) then \(m)")
            XCTAssertEqual(ticks(heard(o, m, step: 7)), ticks(heard(o, m)), "\(o) then \(m), every 7 s")
        }
    }

    // MARK: The states for the look

    func testTheLastSecondsAndJustClosed() {
        let at = { (h: Int, mi: Int, s: Double) in self.wed.at(hour: h, minute: mi).addingTimeInterval(s) }
        let moment = { (t: Date, closed: Date?) in CandleText.moment(self.c(t, 5, open: 2), now: t, closedAt: closed) }
        let handover = at(9, 46, 0)
        XCTAssertEqual(moment(at(9, 45, 49), nil), .running)
        XCTAssertEqual(moment(at(9, 45, 50), nil), .closing, "10 s left of the 2-minute candle")
        XCTAssertEqual(moment(at(9, 45, 59), nil), .closing)
        XCTAssertEqual(moment(at(9, 45, 0), nil), .running, "no close at 09:45: the 2-minute candle runs on")
        XCTAssertEqual(moment(at(9, 44, 50), nil), .running)
        // Counted from the close at 09:46, though the 5-minute candle started at 09:45.
        XCTAssertEqual(moment(handover, handover), .justClosed)
        XCTAssertEqual(moment(at(9, 46, 4.98), handover), .justClosed)
        XCTAssertEqual(moment(at(9, 46, 5), handover), .running)
        XCTAssertEqual(moment(handover, nil), .running, "no close seen (a wake, a jump): no just-closed")
        // 3 then 5: 09:44:50 is the 3-minute candle's last 10 s.
        XCTAssertEqual(CandleText.moment(c(at(9, 44, 50), 5, open: 3), now: at(9, 44, 50), closedAt: nil), .closing)
        // A 1-minute candle keeps its 5 s.
        XCTAssertEqual(CandleText.moment(c(at(9, 44, 54), 5, open: 1), now: at(9, 44, 54), closedAt: nil), .running)
        XCTAssertEqual(CandleText.moment(c(at(9, 44, 55), 5, open: 1), now: at(9, 44, 55), closedAt: nil), .closing)
        // On the clock hour, 09:29:50 isn't a close: the hourly candle gives way.
        XCTAssertEqual(CandleText.moment(c(at(9, 29, 50), 60, open: 2), now: at(9, 29, 50), closedAt: nil), .running)
        // Resting.
        let sat = Day(2026, 12, 19).at(hour: 12, minute: 0)
        XCTAssertEqual(CandleText.moment(c(sat, 5, open: 2), now: sat, closedAt: sat), .resting)
    }

    func testTheTimeframesTheClockIsSizedFor() {
        XCTAssertEqual(LineOptions(candleMinutes: 5).candleTimeframes, [5])
        XCTAssertEqual(LineOptions(candleMinutes: 5, openMinutes: 2).candleTimeframes, [5, 2])
        XCTAssertEqual(LineOptions(candleMinutes: 2, openMinutes: 2).candleTimeframes, [2])
        XCTAssertEqual(LineOptions(candleMinutes: 60, openMinutes: 15).candleTimeframes, [60, 15])
        XCTAssertEqual(LineOptions(candleMinutes: 7, openMinutes: 9).candleTimeframes, [5])
    }
}
