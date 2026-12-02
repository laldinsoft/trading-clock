import Foundation
import XCTest
@testable import TradingClockCore

/// The parts of the line the narrow-panel ladder works with (designer's spec §2–3, with
/// fable's changes): the three forms of each notice, the short holiday names, and the
/// list of rungs each line offers.
final class SessionLadderTests: XCTestCase {
    let cal = NYSECalendar()

    private func line(_ at: Date, _ o: LineOptions = LineOptions()) -> SessionLine {
        ClockLogic.sessionLine(at: at, calendar: cal, options: o)
    }

    // MARK: Notice forms (§3)

    func testTomorrowsHolidayHasThreeForms() {
        let l = line(Day(2027, 1, 17).at(hour: 18, minute: 0))
        XCTAssertEqual(l.lead, "Closed")
        XCTAssertTrue(l.leadIsPhaseWord)
        XCTAssertEqual(l.notice?.forms, ["Tomorrow Martin Luther King Jr. Day", "Tomorrow MLK Day", "Tmrw MLK Day"])
        XCTAssertEqual(l.text, "Closed · Tomorrow Martin Luther King Jr. Day")
    }

    func testEveryNoticeForm() {
        let cases: [(Date, [String])] = [
            (Day(2026, 11, 27).at(hour: 5, minute: 0), ["Early close 13:00", "Early close 13:00", "Early close 13:00"]),
            (Day(2026, 11, 27).at(hour: 2, minute: 0), ["Early close 13:00 today", "Early close 13:00", "Early close 13:00"]),
            (Day(2026, 12, 23).at(hour: 20, minute: 30), ["Tomorrow early close 13:00", "Tomorrow early close 13:00", "Tmrw early close 13:00"]),
            (Day(2026, 11, 25).at(hour: 20, minute: 30), ["Tomorrow Thanksgiving Day", "Tomorrow Thanksgiving", "Tmrw Thanksgiving"]),
            (Day(2026, 11, 26).at(hour: 12, minute: 0), ["Thanksgiving Day", "Thanksgiving", "Thanksgiving"]),
            (Day(2026, 12, 5).at(hour: 12, minute: 0), ["Weekend", "Weekend", "Weekend"]),
        ]
        for (t, forms) in cases { XCTAssertEqual(line(t).notice?.forms, forms, "\(t)") }
        let c = NYSECalendar(overrides: .init(closed: ["2026-12-03", "2026-12-04"]))
        XCTAssertEqual(ClockLogic.sessionLine(at: Day(2026, 12, 2).at(hour: 21, minute: 0), calendar: c, options: LineOptions()).notice?.forms,
                       ["Market closed tomorrow", "Market closed tomorrow", "Market closed tmrw"])
        XCTAssertEqual(ClockLogic.sessionLine(at: Day(2026, 12, 3).at(hour: 12, minute: 0), calendar: c, options: LineOptions()).notice?.forms,
                       ["Market holiday", "Market holiday", "Market holiday"])
    }

    func testOneNamePerHolidayAtEveryWidth() {
        // Fable's change 6: "Presidents' Day" in every form, and "Independence Day" kept
        // (5 July 2027 is the observed day; "July 4th" would be wrong).
        let presidents = line(Day(2027, 2, 14).at(hour: 18, minute: 0))  // Sunday before 15 Feb 2027
        XCTAssertEqual(presidents.notice?.forms, ["Tomorrow Presidents' Day", "Tomorrow Presidents' Day", "Tmrw Presidents' Day"])
        let july = line(Day(2027, 7, 4).at(hour: 18, minute: 0))  // Sunday; closed Monday 5 July
        XCTAssertEqual(july.notice?.forms, ["Tomorrow Independence Day", "Tomorrow Independence Day", "Tmrw Independence Day"])
        XCTAssertEqual(HolidayNames.display("New Year's Day").short, "New Year's")
        XCTAssertEqual(HolidayNames.display("Christmas Day").short, "Christmas")
        for rule in ["Good Friday", "Memorial Day", "Juneteenth", "Labor Day"] {
            XCTAssertEqual(HolidayNames.display(rule).short, rule)
        }
    }

    func testNoNoticeRepeatsThePhaseWord() {
        // "Closed · Tomorrow closed" stuttered; every form after "Closed" must read on its own.
        let c = NYSECalendar(overrides: .init(closed: ["2026-12-03"]))
        let l = ClockLogic.sessionLine(at: Day(2026, 12, 2).at(hour: 21, minute: 0), calendar: c, options: LineOptions())
        for r in l.rungs(hasChips: true) where r.showsLead && r.noticeForm != nil {
            XCTAssertFalse(l.drawn(r).hasPrefix("Closed · Closed"), l.drawn(r))
            XCTAssertFalse(l.drawn(r).contains("Tomorrow closed"), l.drawn(r))
        }
    }

    func testAlertKeepsItsLabelAndSuffixApart() {
        let a = CustomAlert(hour: 8, minute: 30, label: "Powell testimony to the Senate")
        let l = line(Day(2026, 12, 2).at(hour: 8, minute: 27), LineOptions(alerts: [a]))
        XCTAssertEqual(l.alertLabel, "Powell testimony to the Senate")
        XCTAssertEqual(l.alertSuffix, " in 3:00")
        XCTAssertEqual(l.text, "Powell testimony to the Senate in 3:00")
        XCTAssertFalse(l.leadIsPhaseWord)
    }

    // MARK: Rungs (§2)

    private func numbers(_ l: SessionLine, chips: Bool = true) -> [Int] { l.rungs(hasChips: chips).map(\.number) }

    func testAPhaseWordWithANoticeOffersEveryRung() {
        let mlk = line(Day(2027, 1, 17).at(hour: 18, minute: 0))
        XCTAssertEqual(numbers(mlk), [1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11])
        let r = mlk.rungs(hasChips: true)
        XCTAssertEqual(mlk.drawn(r[0]), "Closed · Tomorrow Martin Luther King Jr. Day")
        XCTAssertEqual(mlk.drawn(r[4]), "Closed · Tmrw MLK Day")
        XCTAssertEqual(mlk.drawn(r[7]), "Tomorrow MLK Day")
        XCTAssertEqual(mlk.drawn(r[8]), "Tmrw MLK Day")
        XCTAssertEqual(mlk.drawn(r[9]), "Closed")
    }

    func testSameFormsAreNotTriedTwice() {
        // An early close is the same in all three forms: rungs 2, 5, 7 and 9 add nothing.
        let early = line(Day(2026, 11, 27).at(hour: 5, minute: 0))
        XCTAssertEqual(numbers(early), [1, 3, 4, 6, 8, 10, 11])
    }

    func testACountdownLeadNeverDrops() {
        // Rungs 8–9 are for a phase word only.
        let candle = line(Day(2026, 11, 27).at(hour: 12, minute: 40), LineOptions(candleMinutes: 5, candleCountdown: true))
        XCTAssertEqual(candle.lead, "5m closes in 5:00")
        XCTAssertEqual(numbers(candle), [1, 3, 4, 6, 10, 11])
        XCTAssertFalse(candle.rungs(hasChips: true).contains { !$0.showsLead })
    }

    func testWithoutANoticeTheChipsStepDown() {
        let plain = line(Day(2026, 12, 2).at(hour: 10, minute: 2, second: 47), LineOptions(candleMinutes: 5, candleCountdown: true))
        XCTAssertNil(plain.notice)
        XCTAssertEqual(numbers(plain), [1, 3, 4, 6, 11])
        XCTAssertEqual(plain.rungs(hasChips: true).map(\.chips), [.full, .label, .dot, .none, .none])
    }

    func testWithoutChips() {
        let mlk = line(Day(2027, 1, 17).at(hour: 18, minute: 0))
        XCTAssertEqual(numbers(mlk, chips: false), [1, 2, 5, 8, 9, 10, 11])
        XCTAssertTrue(mlk.rungs(hasChips: false).allSatisfy { $0.chips == .none })
    }

    func testTheLastRungAlwaysCuts() {
        for l in [line(Day(2027, 1, 17).at(hour: 18, minute: 0)), line(Day(2026, 12, 2).at(hour: 21, minute: 0))] {
            XCTAssertEqual(l.rungs(hasChips: true).last?.cuts, true)
        }
    }
}
