import Foundation
import XCTest
@testable import TradingClockCore

/// The US overnight session (23/5 trading from Sunday 6 December 2026), on NYSE Arca's
/// hours: 21:00–04:00 ET before every trading day, counted toward that day. Holiday rule and
/// examples from NYSE Arca's extended-hours FAQ (v5.0, November 2026).
final class OvernightSessionTests: XCTestCase {
    let cal = NYSECalendar()

    private func line(_ at: Date, _ o: LineOptions = LineOptions(), calendar: NYSECalendar? = nil) -> String {
        ClockLogic.sessionLine(at: at, calendar: calendar ?? cal, options: o).text
    }

    private func utc(_ iso: String) -> Date { ISO8601DateFormatter().date(from: iso)! }

    // MARK: A weeknight

    func testAWeeknight() {
        let wed = Day(2026, 12, 9), thu = Day(2026, 12, 10)
        XCTAssertEqual(cal.phase(at: wed.at(hour: 19, minute: 59, second: 59)), .afterHours)
        XCTAssertEqual(cal.phase(at: wed.at(hour: 20, minute: 0)), .closed)
        XCTAssertEqual(cal.phase(at: wed.at(hour: 20, minute: 30)), .closed)
        XCTAssertEqual(cal.phase(at: wed.at(hour: 20, minute: 59, second: 59)), .closed)
        XCTAssertEqual(cal.phase(at: wed.at(hour: 21, minute: 0)), .overnight)
        XCTAssertEqual(cal.phase(at: wed.at(hour: 21, minute: 30)), .overnight)
        XCTAssertEqual(cal.phase(at: thu.at(hour: 0, minute: 0)), .overnight)
        XCTAssertEqual(cal.phase(at: thu.at(hour: 3, minute: 59, second: 59)), .overnight)
        XCTAssertEqual(cal.phase(at: thu.at(hour: 4, minute: 0)), .preMarket)

        // The line: the pause counts down to the overnight open; then the session's name.
        XCTAssertEqual(line(wed.at(hour: 20, minute: 30)), "Overnight in 30:00")
        XCTAssertEqual(ClockLogic.sessionLine(at: wed.at(hour: 20, minute: 30), calendar: cal, options: LineOptions()).kind, .countdown)
        XCTAssertEqual(line(wed.at(hour: 21, minute: 30)), "Overnight")
        XCTAssertEqual(ClockLogic.sessionLine(at: wed.at(hour: 21, minute: 30), calendar: cal, options: LineOptions()).kind, .status)
        XCTAssertEqual(line(thu.at(hour: 3, minute: 59)), "Overnight")
        XCTAssertEqual(line(thu.at(hour: 4, minute: 0)), "Pre-market")
        XCTAssertEqual(ClockLogic.status(phase: cal.phase(at: wed.at(hour: 22, minute: 0)), session: nil, day: wed, holiday: nil), "Overnight")

        // Wednesday night counts toward Thursday.
        XCTAssertEqual(cal.tradingSession(at: wed.at(hour: 21, minute: 30))?.day, thu)
        XCTAssertEqual(cal.tradingSession(at: thu.at(hour: 2, minute: 0))?.day, thu)
        XCTAssertEqual(cal.tradingSession(at: wed.at(hour: 19, minute: 0))?.day, wed)
        XCTAssertNil(cal.tradingSession(at: wed.at(hour: 20, minute: 30)))
    }

    func testTheOvernightOpenIsAnEventOfTheNextDay() {
        let wed = Day(2026, 12, 9), thu = Day(2026, 12, 10)
        let events = cal.events(on: thu)
        XCTAssertEqual(events.first?.kind, .overnightOpen)
        XCTAssertEqual(events.first?.time, wed.at(hour: 21, minute: 0))
        XCTAssertEqual(events.map(\.kind), [.overnightOpen, .preMarketOpen, .open, .rangeStage(minutes: 5), .rangeStage(minutes: 10),
                                            .rangeStage(minutes: 15), .rangeStage(minutes: 30), .close, .afterHoursClose])
        // It falls in a window on the evening before.
        XCTAssertEqual(cal.events(after: wed.at(hour: 20, minute: 59, second: 59), through: wed.at(hour: 21, minute: 0)).map(\.kind),
                       [.overnightOpen])
        XCTAssertEqual(cal.events(after: wed.at(hour: 19, minute: 59), through: thu.at(hour: 4, minute: 0)).map(\.kind),
                       [.afterHoursClose, .overnightOpen, .preMarketOpen])
        // Next boundary through the night.
        XCTAssertEqual(cal.nextBoundary(after: wed.at(hour: 20, minute: 0))?.kind, .overnightOpen)
        XCTAssertEqual(cal.nextBoundary(after: wed.at(hour: 21, minute: 0))?.time, thu.at(hour: 4, minute: 0))
        // It rings once, as an event (the app decides whether it chimes).
        let o = LineOptions()
        XCTAssertEqual(ClockLogic.firings(after: wed.at(hour: 20, minute: 59, second: 59), through: wed.at(hour: 21, minute: 0),
                                          calendar: cal, options: o), [.event(.overnightOpen)])
        XCTAssertEqual(ClockLogic.firings(after: wed.at(hour: 21, minute: 0), through: wed.at(hour: 21, minute: 0, second: 1),
                                          calendar: cal, options: o), [])
    }

    // MARK: The weekend

    func testFridayNightAndSaturdayAreTheWeekend() {
        let fri = Day(2026, 12, 11), sat = Day(2026, 12, 12)
        XCTAssertEqual(cal.phase(at: fri.at(hour: 20, minute: 30)), .closed)
        XCTAssertEqual(line(fri.at(hour: 20, minute: 30)), "Closed · Weekend")
        XCTAssertEqual(line(fri.at(hour: 21, minute: 30)), "Closed · Weekend")
        XCTAssertEqual(line(fri.at(hour: 19, minute: 0)), "After-hours")
        XCTAssertEqual(line(sat.at(hour: 3, minute: 0)), "Closed · Weekend")
        XCTAssertEqual(line(sat.at(hour: 22, minute: 0)), "Closed · Weekend")
        XCTAssertEqual(cal.phase(at: sat.at(hour: 22, minute: 0)), .closed)
        // The next boundary from Friday night is Sunday's overnight open.
        let next = cal.nextBoundary(after: fri.at(hour: 20, minute: 30))!
        XCTAssertEqual(next.kind, .overnightOpen)
        XCTAssertEqual(next.time, Day(2026, 12, 13).at(hour: 21, minute: 0))
        XCTAssertEqual(line(fri.at(hour: 20, minute: 30), LineOptions(showCountdown: true)), "Overnight Sun 21:00")
    }

    func testSundayNightOpensTheWeekAndCountsTowardMonday() {
        let sun = Day(2026, 12, 13), mon = Day(2026, 12, 14)
        XCTAssertEqual(cal.phase(at: sun.at(hour: 20, minute: 59)), .closed)
        XCTAssertEqual(line(sun.at(hour: 20, minute: 59)), "Closed · Weekend")
        XCTAssertEqual(cal.phase(at: sun.at(hour: 21, minute: 0)), .overnight)
        XCTAssertEqual(line(sun.at(hour: 21, minute: 0)), "Overnight")
        XCTAssertEqual(cal.tradingSession(at: sun.at(hour: 21, minute: 0))?.day, mon)
        XCTAssertEqual(cal.session(on: mon)?.overnightOpen, sun.at(hour: 21, minute: 0))
        XCTAssertNil(cal.session(on: sun))
    }

    func testTheFirstOvernightSession() {
        // Sunday 6 December 2026, 21:00 ET, trade date Monday 7 December (FAQ).
        XCTAssertEqual(cal.phase(at: Day(2026, 12, 6).at(hour: 21, minute: 0)), .overnight)
        XCTAssertEqual(cal.tradingSession(at: Day(2026, 12, 6).at(hour: 21, minute: 0))?.day, Day(2026, 12, 7))
        // None before it: the week before, and the night before.
        XCTAssertEqual(cal.phase(at: Day(2026, 11, 29).at(hour: 22, minute: 0)), .closed)
        XCTAssertEqual(cal.phase(at: Day(2026, 12, 3).at(hour: 22, minute: 0)), .closed)
        XCTAssertEqual(cal.phase(at: Day(2026, 12, 4).at(hour: 2, minute: 0)), .closed)
        XCTAssertNil(cal.session(on: Day(2026, 12, 4))?.overnightOpen)
    }

    // MARK: Holidays (the session starts at 21:00 on the evening before each trading day:
    // none on the evening before a holiday; after a Friday holiday it resumes Sunday 21:00,
    // after a Monday holiday on Monday at 21:00)

    func testChristmas2026() {
        let eve = Day(2026, 12, 24), xmas = Day(2026, 12, 25)
        // Late session through 17:00 on Thursday 24 December (early close).
        XCTAssertEqual(cal.phase(at: eve.at(hour: 16, minute: 59)), .afterHours)
        XCTAssertEqual(cal.phase(at: eve.at(hour: 17, minute: 0)), .closed)
        XCTAssertEqual(line(eve.at(hour: 17, minute: 30)), "Closed · Tomorrow Christmas Day")
        XCTAssertEqual(cal.phase(at: eve.at(hour: 21, minute: 30)), .closed)
        XCTAssertEqual(line(eve.at(hour: 21, minute: 30)), "Closed · Tomorrow Christmas Day")
        XCTAssertEqual(line(xmas.at(hour: 22, minute: 0)), "Closed · Christmas Day")
        XCTAssertEqual(line(Day(2026, 12, 26).at(hour: 22, minute: 0)), "Closed · Weekend")
        // Resumes with the overnight session at 21:00 on Sunday 27 December.
        XCTAssertEqual(line(Day(2026, 12, 27).at(hour: 20, minute: 59)), "Closed · Weekend")
        XCTAssertEqual(cal.phase(at: Day(2026, 12, 27).at(hour: 21, minute: 0)), .overnight)
        XCTAssertEqual(cal.nextBoundary(after: eve.at(hour: 17, minute: 0))?.time, Day(2026, 12, 27).at(hour: 21, minute: 0))
        // The evening before Christmas Eve: overnight runs, toward an early close.
        let wed = Day(2026, 12, 23)
        XCTAssertEqual(line(wed.at(hour: 22, minute: 0)), "Overnight · Tomorrow early close 13:00")
        XCTAssertEqual(line(eve.at(hour: 2, minute: 0)), "Overnight · Early close 13:00 today")
    }

    func testNewYear2027() {
        // Late session through 20:00 on Thursday 31 December; resumes Sunday 3 January 21:00.
        let nye = Day(2026, 12, 31)
        XCTAssertEqual(cal.phase(at: nye.at(hour: 19, minute: 59)), .afterHours)
        XCTAssertEqual(line(nye.at(hour: 20, minute: 30)), "Closed · Tomorrow New Year's Day")
        XCTAssertEqual(cal.phase(at: nye.at(hour: 21, minute: 30)), .closed)
        XCTAssertEqual(cal.phase(at: Day(2027, 1, 1).at(hour: 2, minute: 0)), .closed)
        XCTAssertEqual(line(Day(2027, 1, 1).at(hour: 21, minute: 30)), "Closed · New Year's Day")
        XCTAssertEqual(cal.phase(at: Day(2027, 1, 3).at(hour: 20, minute: 59)), .closed)
        XCTAssertEqual(cal.phase(at: Day(2027, 1, 3).at(hour: 21, minute: 0)), .overnight)
    }

    func testMartinLutherKingDay2027() {
        // Late session through 20:00 Friday 15 January, no overnight on Sunday 17 January;
        // resumes 21:00 on Monday 18 January, the holiday.
        XCTAssertEqual(line(Day(2027, 1, 15).at(hour: 20, minute: 30)), "Closed · Weekend")
        XCTAssertEqual(cal.phase(at: Day(2027, 1, 17).at(hour: 21, minute: 30)), .closed)
        XCTAssertEqual(line(Day(2027, 1, 17).at(hour: 21, minute: 30)), "Closed · Tomorrow Martin Luther King Jr. Day")
        XCTAssertEqual(cal.phase(at: Day(2027, 1, 18).at(hour: 3, minute: 0)), .closed)
        XCTAssertEqual(line(Day(2027, 1, 18).at(hour: 20, minute: 59)), "Closed · Martin Luther King Jr. Day")
        XCTAssertEqual(cal.phase(at: Day(2027, 1, 18).at(hour: 21, minute: 0)), .overnight)
        XCTAssertEqual(line(Day(2027, 1, 18).at(hour: 21, minute: 0)), "Overnight")
        XCTAssertEqual(cal.tradingSession(at: Day(2027, 1, 18).at(hour: 21, minute: 0))?.day, Day(2027, 1, 19))
    }

    func testAMidweekHolidayAndTheEarlyCloseAfterIt() {
        // Thanksgiving 2027 is Thursday 25 November; Friday 26 November closes at 13:00.
        let wed = Day(2027, 11, 24), thu = Day(2027, 11, 25), fri = Day(2027, 11, 26)
        XCTAssertEqual(line(wed.at(hour: 20, minute: 30)), "Closed · Tomorrow Thanksgiving Day")
        XCTAssertEqual(cal.phase(at: wed.at(hour: 21, minute: 30)), .closed)
        XCTAssertEqual(line(thu.at(hour: 12, minute: 0)), "Closed · Thanksgiving Day")
        // From 16:00 tomorrow's early close comes first, as in 0.4.0.
        XCTAssertEqual(line(thu.at(hour: 20, minute: 59)), "Closed · Tomorrow early close 13:00")
        XCTAssertEqual(cal.phase(at: thu.at(hour: 21, minute: 0)), .overnight)
        XCTAssertEqual(line(thu.at(hour: 21, minute: 30)), "Overnight · Tomorrow early close 13:00")
        XCTAssertEqual(line(fri.at(hour: 2, minute: 0)), "Overnight · Early close 13:00 today")
        XCTAssertEqual(line(fri.at(hour: 16, minute: 30)), "After-hours")
        XCTAssertEqual(cal.phase(at: fri.at(hour: 17, minute: 0)), .closed)
        XCTAssertEqual(line(fri.at(hour: 17, minute: 30)), "Closed · Weekend")
        XCTAssertEqual(line(fri.at(hour: 21, minute: 30)), "Closed · Weekend")
    }

    func testGoodFriday2027() {
        // Not in the FAQ's table; the same rule: Thursday's late session is the last, Sunday reopens.
        XCTAssertEqual(line(Day(2027, 3, 25).at(hour: 20, minute: 30)), "Closed · Tomorrow Good Friday")
        XCTAssertEqual(cal.phase(at: Day(2027, 3, 25).at(hour: 22, minute: 0)), .closed)
        XCTAssertEqual(cal.phase(at: Day(2027, 3, 28).at(hour: 21, minute: 0)), .overnight)
    }

    func testOverridesMoveTheOvernightSessionToo() {
        // An unscheduled closure on Thursday 11 March 2027: no overnight on Wednesday night,
        // and one on Thursday night toward Friday.
        let closure = NYSECalendar(overrides: .init(closed: ["2027-03-11"]))
        XCTAssertEqual(closure.phase(at: Day(2027, 3, 10).at(hour: 21, minute: 30)), .closed)
        XCTAssertEqual(line(Day(2027, 3, 10).at(hour: 21, minute: 30), calendar: closure), "Closed · No trading tomorrow")
        XCTAssertEqual(closure.phase(at: Day(2027, 3, 11).at(hour: 21, minute: 0)), .overnight)

        // An early close on an ordinary Wednesday (only the overrides make one that is
        // followed by a trading day): after-hours end at 17:00, the overnight still opens at 21:00.
        let early = NYSECalendar(overrides: .init(earlyClose: ["2027-03-10"]))
        let wed = Day(2027, 3, 10)
        XCTAssertEqual(early.phase(at: wed.at(hour: 17, minute: 30)), .closed)
        XCTAssertEqual(line(wed.at(hour: 17, minute: 30), calendar: early), "Overnight in 3:30:00")
        XCTAssertEqual(early.phase(at: wed.at(hour: 21, minute: 0)), .overnight)
    }

    // MARK: Daylight saving

    func testSundayNightAcrossTheClockChanges() {
        // Spring forward, Sunday 14 March 2027: 21:00 EDT is 01:00 UTC on Monday.
        let spring = Day(2027, 3, 14)
        XCTAssertEqual(cal.session(on: Day(2027, 3, 15))?.overnightOpen, utc("2027-03-15T01:00:00Z"))
        XCTAssertEqual(cal.phase(at: utc("2027-03-15T00:59:59Z")), .closed)
        XCTAssertEqual(cal.phase(at: utc("2027-03-15T01:00:00Z")), .overnight)
        XCTAssertEqual(line(spring.at(hour: 20, minute: 59)), "Closed · Weekend")
        XCTAssertEqual(cal.phase(at: utc("2027-03-15T07:59:59Z")), .overnight)
        XCTAssertEqual(cal.phase(at: utc("2027-03-15T08:00:00Z")), .preMarket, "04:00 EDT")
        // The week before is still on EST: 21:00 EST is 02:00 UTC.
        XCTAssertEqual(cal.session(on: Day(2027, 3, 8))?.overnightOpen, utc("2027-03-08T02:00:00Z"))

        // Fall back, Sunday 7 November 2027: 21:00 EST is 02:00 UTC on Monday.
        XCTAssertEqual(cal.session(on: Day(2027, 11, 8))?.overnightOpen, utc("2027-11-08T02:00:00Z"))
        XCTAssertEqual(cal.phase(at: utc("2027-11-08T01:59:59Z")), .closed)
        XCTAssertEqual(cal.phase(at: utc("2027-11-08T02:00:00Z")), .overnight)
        XCTAssertEqual(cal.phase(at: utc("2027-11-08T09:00:00Z")), .preMarket, "04:00 EST")
        // The firing window over the change sees each bell once.
        let span = cal.events(after: Day(2027, 11, 6).at(hour: 12, minute: 0), through: Day(2027, 11, 8).at(hour: 4, minute: 0))
        XCTAssertEqual(span.map(\.kind), [.overnightOpen, .preMarketOpen])

        // 8 March and 1 November 2026 came before 23/5 trading: those Sundays stay closed.
        XCTAssertEqual(cal.phase(at: Day(2026, 3, 8).at(hour: 21, minute: 30)), .closed)
        XCTAssertEqual(cal.phase(at: Day(2026, 11, 1).at(hour: 21, minute: 30)), .closed)
    }

    // MARK: Bells, heads-up, alerts, updates

    func testNoHeadsUpBeforeTheOvernightOpenUnlessChosen() {
        let sun = Day(2026, 12, 13)
        let before = sun.at(hour: 20, minute: 54, second: 59), at = sun.at(hour: 20, minute: 55)
        let defaults = LineOptions(headsUpMinutes: 5)
        XCTAssertEqual(ClockLogic.firings(after: before, through: at, calendar: cal, options: defaults), [])
        XCTAssertEqual(line(sun.at(hour: 20, minute: 56), defaults), "Closed · Weekend")
        var chosen = defaults
        chosen.headsUpOvernight = true
        XCTAssertEqual(ClockLogic.firings(after: before, through: at, calendar: cal, options: chosen), [.headsUp(.overnightOpen)])
        XCTAssertEqual(line(sun.at(hour: 20, minute: 56), chosen), "Overnight in 4:00")
        XCTAssertEqual(ClockLogic.otherBells(after: sun.at(hour: 20, minute: 0), through: sun.at(hour: 21, minute: 0),
                                             calendar: cal, options: chosen), [at])
        XCTAssertEqual(ClockLogic.otherBells(after: sun.at(hour: 20, minute: 0), through: sun.at(hour: 21, minute: 0),
                                             calendar: cal, options: defaults), [])
        // The other heads-ups are unchanged: the day close still gets one.
        let wed = Day(2026, 12, 9)
        XCTAssertEqual(ClockLogic.firings(after: wed.at(hour: 19, minute: 54, second: 59), through: wed.at(hour: 19, minute: 55),
                                          calendar: cal, options: defaults), [.headsUp(.afterHoursClose)])
    }

    func testNoCandlesOrRangeOvernight() {
        let night = Day(2026, 12, 9).at(hour: 23, minute: 0)
        XCTAssertNil(ClockLogic.candleClose(after: night.addingTimeInterval(-60), through: night, calendar: cal, minutes: 1))
        XCTAssertEqual(ClockLogic.firings(after: night.addingTimeInterval(-300), through: night, calendar: cal,
                                          options: LineOptions(candleMinutes: 1, candleTick: true)), [])
        XCTAssertEqual(line(night, LineOptions(candleMinutes: 5, candleCountdown: true)), "Overnight")
    }

    func testYourAlertsGoByTheCalendarDay() {
        // An alert at 22:00 on weekdays rings on an ordinary night, overnight or not…
        let a = CustomAlert(hour: 22, minute: 0, label: "Asia open")
        let o = LineOptions(alerts: [a])
        let wed = Day(2026, 12, 9)
        XCTAssertEqual(ClockLogic.firings(after: wed.at(hour: 21, minute: 59, second: 59), through: wed.at(hour: 22, minute: 0),
                                          calendar: cal, options: o), [.alert(a)])
        XCTAssertEqual(line(wed.at(hour: 21, minute: 57), o), "Asia open in 3:00")
        // …and, with "skip holidays", stays quiet on the evening of a holiday even though the
        // overnight session runs then (MLK Day 2027): it follows the day, not the trade date.
        let mlk = Day(2027, 1, 18)
        XCTAssertEqual(ClockLogic.firings(after: mlk.at(hour: 21, minute: 59, second: 59), through: mlk.at(hour: 22, minute: 0),
                                          calendar: cal, options: o), [])
    }

    func testUpdatesStillWaitForAQuietMoment() {
        let wed = Day(2026, 12, 9), thu = Day(2026, 12, 10)
        // In the pause, clear of the day close and the overnight open.
        XCTAssertTrue(UpdateTiming.isQuiet(at: wed.at(hour: 20, minute: 30), calendar: cal))
        // The overnight open is a bell even when it doesn't chime: ten minutes either side.
        XCTAssertFalse(UpdateTiming.isQuiet(at: wed.at(hour: 20, minute: 51), calendar: cal))
        XCTAssertFalse(UpdateTiming.isQuiet(at: wed.at(hour: 21, minute: 9), calendar: cal))
        // In the overnight session, as in pre-market and after-hours.
        XCTAssertTrue(UpdateTiming.isQuiet(at: wed.at(hour: 23, minute: 0), calendar: cal))
        XCTAssertTrue(UpdateTiming.isQuiet(at: thu.at(hour: 2, minute: 0), calendar: cal))
        XCTAssertFalse(UpdateTiming.isQuiet(at: thu.at(hour: 3, minute: 55), calendar: cal), "the pre-market bell at 04:00")
        XCTAssertFalse(UpdateTiming.isQuiet(at: thu.at(hour: 11, minute: 0), calendar: cal))
    }
}
