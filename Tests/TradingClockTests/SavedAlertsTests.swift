import Foundation
import TradingClockCore
import XCTest
@testable import TradingClock

/// QA round 3 (A1): saved alerts are checked when they are loaded, before the line,
/// the bells or Settings use them, and nothing traps on what was stored.
@MainActor
final class SavedAlertsTests: XCTestCase {
    private let suite = "com.laldinsoft.trading-clock.tests.saved-alerts"
    private var d: UserDefaults!

    override func setUp() async throws {
        d = UserDefaults(suiteName: suite)
        d.removePersistentDomain(forName: suite)
    }

    override func tearDown() async throws { d.removePersistentDomain(forName: suite) }

    private func load(_ json: String) -> [CustomAlert] {
        d.set(Data(json.utf8), forKey: "customAlerts")
        return AppSettings(defaults: d, secret: MemorySecret()).customAlerts
    }

    private func record(id: String = UUID().uuidString, enabled: Bool = true, hour: Any = 8, minute: Any = 30,
                        label: String = "x", weekdays: String = "[2,3,4,5,6]", date: String? = nil) -> String {
        let dateField = date.map { #", "date": "\#($0)""# } ?? ""
        return #"{"id": "\#(id)", "enabled": \#(enabled), "hour": \#(hour), "minute": \#(minute), "label": "\#(label)", "weekdays": \#(weekdays), "chime": true, "speak": false, "skipHolidays": true\#(dateField)}"#
    }

    func testBadJSONGivesNoAlertsAndNoCrash() {
        XCTAssertEqual(load("{ not json"), [])
        XCTAssertEqual(load(#"{"not": "a list"}"#), [])
    }

    func testBadValuesAreDroppedAndGoodOnesKept() {
        let alerts = load("[" + [
            record(label: "good"),
            record(enabled: false, hour: Int.max - 1, label: "huge hour, disabled"),
            record(hour: 24, label: "hour 24"),
            record(minute: 60, label: "minute 60"),
            record(hour: -1, label: "negative"),
            record(label: "weekday 8", weekdays: "[2,8]"),
            record(label: "weekday 0", weekdays: "[0]"),
            record(label: "bad date", date: "2026-02-30"),
            record(hour: "\"eight\"", label: "wrong type"),
            record(label: "also good", date: "2026-12-24"),
        ].joined(separator: ",") + "]")
        XCTAssertEqual(alerts.map(\.label), ["good", "also good"])
    }

    func testDuplicateIdsKeepTheFirst() {
        let id = UUID().uuidString
        let alerts = load("[" + [record(id: id, label: "first"), record(id: id, label: "second"), record(label: "other")]
            .joined(separator: ",") + "]")
        XCTAssertEqual(alerts.map(\.label), ["first", "other"])
    }

    func testMoreThanTwentyKeepsTheFirstTwenty() {
        let alerts = load("[" + (1...21).map { record(label: "a\($0)") }.joined(separator: ",") + "]")
        XCTAssertEqual(alerts.count, 20)
        XCTAssertEqual(alerts.first?.label, "a1")
        XCTAssertEqual(alerts.last?.label, "a20")
    }

    func testAValidListRoundTrips() {
        let s = AppSettings(defaults: d, secret: MemorySecret())
        s.customAlerts = (0..<20).map { CustomAlert(hour: $0, minute: $0 * 2, label: "n\($0)") }
        XCTAssertEqual(AppSettings(defaults: d, secret: MemorySecret()).customAlerts, s.customAlerts)
    }

    /// The trap QA traced: a stored hour too big for a calendar date reached `Day.at`'s
    /// force-unwrap through the line's `next`, even for a disabled alert. Now it can't.
    func testAMalformedAlertCannotTrapTheLineOrTheBells() {
        let bad = [CustomAlert(enabled: false, hour: Int.max - 1, minute: 0, label: "x"),
                   CustomAlert(hour: 99, minute: 99, label: "y")]
        let cal = NYSECalendar()
        let now = Day(2026, 12, 2).at(hour: 8, minute: 27)
        let o = LineOptions(alerts: bad)
        XCTAssertEqual(ClockLogic.sessionLine(at: now, calendar: cal, options: o).text, "Pre-market")
        XCTAssertEqual(ClockLogic.firings(after: now.addingTimeInterval(-1), through: now, calendar: cal, options: o), [])
        XCTAssertNil(bad[0].time(on: Day(2026, 12, 2)))
        XCTAssertNil(bad[1].next(atOrAfter: now, calendar: cal))
    }
}
