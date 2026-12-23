import Foundation
import XCTest
@testable import TradingClockCore

/// Dates typed by hand are normalised, and the file says what it loaded or why not.
final class OverridesFileTests: XCTestCase {
    func testDayAcceptsMissingZerosAndRejectsImpossibleDays() {
        XCTAssertEqual(Day(iso: "2026-12-3"), Day(2026, 12, 3))
        XCTAssertEqual(Day(iso: " 2026-1-02 "), Day(2026, 1, 2))
        XCTAssertEqual(Day(iso: "2026-12-3")?.description, "2026-12-03")
        for bad in ["2026-02-30", "2026-13-01", "2026-00-10", "2026/12/03", "2026-12", "26-12-03x", "", "2026--03", "+2026-1-1"] {
            XCTAssertNil(Day(iso: bad), bad)
        }
        XCTAssertEqual(Day(iso: "2028-02-29"), Day(2028, 2, 29))
        XCTAssertNil(Day(iso: "2027-02-29"))
    }

    func testADateWithoutLeadingZerosNowTakesEffect() {
        // 0.3.0 compared text, so "2026-12-3" was accepted and never matched.
        let cal = NYSECalendar(overrides: .init(closed: ["2026-12-3"], earlyClose: ["2026-12-4"]))
        XCTAssertFalse(cal.isTradingDay(Day(2026, 12, 3)))
        XCTAssertTrue(cal.isEarlyClose(Day(2026, 12, 4)))
        XCTAssertEqual(cal.overrides.closed, ["2026-12-03"])
        let ldn = WorldMarket(.london, overrides: .init(closed: ["2026-12-3"]))
        XCTAssertFalse(ldn.isTradingDay(Day(2026, 12, 3)))
    }

    func testNormalisingDropsDuplicatesAndReportsJunk() {
        let (o, rejected) = NYSECalendar.Overrides(closed: ["2026-12-3", "2026-12-03", "Dec 3", "2026-02-30"]).normalized()
        XCTAssertEqual(o.closed, ["2026-12-03"])
        XCTAssertEqual(rejected, ["Dec 3", "2026-02-30"])
    }

    func testPolygonDatesAreNormalisedToo() {
        let entries = [RemoteCalendar.Entry(date: "2026-12-3", exchange: "NYSE", name: "x", status: "closed")]
        XCTAssertEqual(RemoteCalendar.overrides(from: entries).closed, ["2026-12-03"])
    }

    func testFileWithAllThreeMarkets() throws {
        let json = """
        {"closed": ["2026-12-3", "2026-12-04"], "earlyClose": ["2026-12-24"],
         "london": {"closed": ["2027-6-4"]}, "tokyo": {"earlyClose": ["2027-12-30"], "open": ["nope"]}}
        """
        let f = try OverridesFile.parse(Data(json.utf8))
        XCTAssertEqual(f.nyse.closed, ["2026-12-03", "2026-12-04"])
        XCTAssertEqual(f.london.closed, ["2027-06-04"])
        XCTAssertEqual(f.tokyo.earlyClose, ["2027-12-30"])
        XCTAssertEqual(f.rejected, ["nope"])
        XCTAssertEqual(f.summary, "Loaded 3 NYSE, 1 London and 1 Tokyo dates. Ignored, not a date: \"nope\"")
    }

    func testEmptyObjectLoadsNothing() throws {
        XCTAssertEqual(try OverridesFile.parse(Data("{}".utf8)).summary, "Loaded 0 NYSE, 0 London and 0 Tokyo dates")
    }

    func testBrokenFilesSayWhy() {
        XCTAssertThrowsError(try OverridesFile.parse(Data("{\"closed\": [\"2026-12-03\",]".utf8))) {
            XCTAssertTrue(($0 as? OverridesFile.Failure)?.errorDescription?.hasPrefix("Not valid JSON") == true, "\($0)")
        }
        XCTAssertThrowsError(try OverridesFile.parse(Data("{\"closed\": \"2026-12-03\"}".utf8))) {
            XCTAssertEqual(($0 as? OverridesFile.Failure)?.errorDescription, "\"closed\" should be a list of dates like \"2026-12-24\".")
        }
        XCTAssertThrowsError(try OverridesFile.parse(Data("[]".utf8))) {
            XCTAssertEqual(($0 as? OverridesFile.Failure)?.errorDescription,
                           "the top level should be an object, like {\"closed\": [\"2026-12-24\"]}.")
        }
    }

    func testHolidayTablesAreTheSameFromTheCache() {
        let cal = NYSECalendar()
        for y in 2025...2030 {
            for h in cal.holidays(year: y) { XCTAssertEqual(cal.holidayName(h.day), h.name) }
        }
        for m in WorldMarket.all {
            for h in m.holidays(year: 2027) { XCTAssertEqual(m.holidayName(h.day), h.name) }
        }
    }

    func testChipPartsMatchStatusAndChip() {
        let start = Day(2026, 12, 2).at(hour: 0, minute: 0)
        for m in WorldMarket.all {
            for i in stride(from: 0, to: 48 * 3600, by: 900) {
                let now = start.addingTimeInterval(Double(i))
                let p = m.chipParts(at: now), c = m.chip(at: now)
                XCTAssertEqual(p.state, m.status(at: now).state)
                XCTAssertEqual(p.label, c.label)
                XCTAssertEqual(p.countdown, c.countdown)
            }
        }
    }
}
