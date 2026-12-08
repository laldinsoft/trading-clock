import AppKit
import SwiftUI
import TradingClockCore
import XCTest
@testable import TradingClock

/// Which rung of the session-line ladder wins at each panel width, for the designer's
/// hard cases. Each candidate row is measured with SwiftUI's own sizing and the first
/// whose full width fits wins, which is the rule `ViewThatFits` applies. The designer's
/// figures came from an HTML mock, so a case may land one candidate either side of the
/// spec (fable, change 7); the tests allow that and no more.
/// The designer's placeholder alert, with the app's defaults (heads-up 5 min, candle countdown on).
let ladderOptions = LineOptions(headsUpMinutes: 5, candleMinutes: 5, candleCountdown: true,
                                alerts: [CustomAlert(hour: 8, minute: 30, label: "Powell testimony to the Senate")])

@MainActor
final class SessionRowLadderTests: XCTestCase {
    static let cal = NYSECalendar()
    static let options = ladderOptions

    struct Case {
        let name: String
        let at: Date
        /// The spec's winning rung at 160×44, 260×70, 420×150 and 700×220 (SPEC §2).
        let spec: [Int]
        var options = ladderOptions
    }

    static let cases: [Case] = [
        Case(name: "mlk-eve", at: Day(2027, 1, 17).at(hour: 18, minute: 0), spec: [7, 5, 4, 3]),
        Case(name: "premarket-earlyclose", at: Day(2026, 11, 27).at(hour: 5, minute: 0), spec: [8, 6, 4, 4]),
        Case(name: "alert-long", at: Day(2026, 12, 2).at(hour: 8, minute: 27), spec: [11, 6, 4, 4]),
        Case(name: "candle-chips", at: Day(2026, 12, 2).at(hour: 10, minute: 2, second: 47), spec: [6, 4, 3, 1]),
        Case(name: "candle-earlyclose", at: Day(2026, 11, 27).at(hour: 12, minute: 40), spec: [10, 6, 4, 4]),
        Case(name: "thanksgiving-eve", at: Day(2026, 11, 25).at(hour: 20, minute: 30), spec: [8, 6, 4, 4]),
        // The designer's case was 23 Dec 20:30, which is now the pause before an overnight
        // session ("Overnight in 30:00 · …", below). The same line, before 23/5 trading began:
        Case(name: "tomorrow-earlyclose", at: Day(2026, 11, 26).at(hour: 20, minute: 30), spec: [9, 6, 4, 4]),
    ]

    /// Lines new with the overnight session, not mocked by the designer.
    static let overnightCases: [(name: String, at: Date)] = [
        ("pause", Day(2026, 12, 9).at(hour: 20, minute: 30)),
        ("pause-earlyclose", Day(2026, 12, 23).at(hour: 20, minute: 30)),
        ("overnight", Day(2026, 12, 9).at(hour: 22, minute: 0)),
        ("overnight-earlyclose", Day(2026, 12, 23).at(hour: 22, minute: 0)),
        ("overnight-today", Day(2026, 12, 24).at(hour: 2, minute: 0)),
        ("friday-night", Day(2026, 12, 11).at(hour: 20, minute: 30)),
    ]
    static let sizes: [CGSize] = [CGSize(width: 160, height: 44), CGSize(width: 260, height: 70),
                                  CGSize(width: 420, height: 150), CGSize(width: 700, height: 220)]

    struct Result: Equatable {
        let candidateIndex: Int
        let rung: Int
        let badge: String?
        let shows: String
    }

    /// The row as the clock builds it at `at`, and the candidate that wins at `size`.
    static func winner(at: Date, size: CGSize, options: LineOptions = ladderOptions, badge: SimulationBadge? = nil,
                       calendar: NYSECalendar? = nil) -> (row: SessionRow, result: Result) {
        let cal = calendar ?? Self.cal
        let line = ClockLogic.sessionLine(at: at, calendar: cal, options: options)
        let chips = WorldMarket.all.map { WorldChip(market: $0, now: at) }
        let layout = ClockView.Layout(size: size, showInfo: true, showLocal: true, showSeconds: true)
        let row = SessionRow(line: line, phase: cal.phase(at: at), chips: chips, layout: layout, badge: badge)
        let available = size.width - 2 * layout.padding
        let candidates = row.candidates
        var index = candidates.count - 1
        for (i, c) in candidates.enumerated() where !c.rung.cuts {
            let width = NSHostingView(rootView: row.row(c)).fittingSize.width
            if width <= available + 0.5 { index = i; break }
        }
        let c = candidates[index]
        var shows = line.drawn(c.rung)
        if c.rung.cuts, let label = line.alertLabel { shows = "\(label) (cut)\(line.alertSuffix ?? "")" }
        return (row, Result(candidateIndex: index, rung: c.rung.number, badge: c.badge, shows: shows))
    }

    func testEachCaseLandsOnTheSpecsRungOrOneBeside() {
        _ = NSApplication.shared
        var table = ""
        for c in Self.cases {
            for (s, spec) in zip(Self.sizes, c.spec) {
                let (row, r) = Self.winner(at: c.at, size: s, options: c.options)
                let specIndex = row.candidates.firstIndex { $0.rung.number == spec }
                    ?? row.candidates.firstIndex { $0.rung.number > spec } ?? row.candidates.count - 1
                XCTAssertLessThanOrEqual(abs(r.candidateIndex - specIndex), 1,
                                         "\(c.name) \(Int(s.width))×\(Int(s.height)): rung \(r.rung), spec \(spec)")
                table += "LADDER \(c.name) \(Int(s.width))x\(Int(s.height)): rung \(r.rung) (spec \(spec)) · \(r.shows)\n"
            }
        }
        print(table)
    }

    func testWiderNeverPicksALaterRung() {
        _ = NSApplication.shared
        for c in Self.cases {
            var last = -1
            for w in stride(from: 160, through: 760, by: 40) {
                let h = max(44, CGFloat(w) * 150 / 420)
                let (_, r) = Self.winner(at: c.at, size: CGSize(width: CGFloat(w), height: h), options: c.options)
                if last >= 0 { XCTAssertLessThanOrEqual(r.candidateIndex, last, "\(c.name) at \(w)") }
                last = r.candidateIndex
            }
        }
    }

    func testTheFullNameNeverShowsWithoutTheChips() {
        // Check from the designer's script: a full holiday name only while the chips are full.
        _ = NSApplication.shared
        for c in Self.cases {
            for s in Self.sizes {
                let (row, r) = Self.winner(at: c.at, size: s, options: c.options)
                let rung = row.candidates[r.candidateIndex].rung
                if rung.noticeForm == 0, row.line.notice.map({ $0.full != $0.short }) == true {
                    XCTAssertEqual(rung.chips, .full, "\(c.name) \(s)")
                }
            }
        }
    }

    /// The writer's "No trading tomorrow" (an overrides closure) is shorter than
    /// "Tomorrow Thanksgiving Day" in every form, so it lands no later on the ladder.
    func testNoTradingTomorrowFitsNoWorseThanAHoliday() {
        _ = NSApplication.shared
        let thanksgivingEve = Day(2026, 11, 25).at(hour: 20, minute: 30)
        // Wednesday 2 December, with Thursday 3 December closed by the overrides file.
        let fileClosure = NYSECalendar(overrides: .init(closed: ["2026-12-03"]))
        let evening = Day(2026, 12, 2).at(hour: 20, minute: 30)
        var table = ""
        for s in Self.sizes {
            let (_, holiday) = Self.winner(at: thanksgivingEve, size: s)
            let (_, noTrading) = Self.winner(at: evening, size: s, calendar: fileClosure)
            XCTAssertLessThanOrEqual(noTrading.rung, holiday.rung, "\(s)")
            XCTAssertNotEqual(noTrading.rung, 11)
            table += "LADDER no-trading \(Int(s.width))x\(Int(s.height)): rung \(noTrading.rung) · \(noTrading.shows)\n"
        }
        print(table)
    }

    /// The overnight lines fit at every size without cutting, and a wider panel never
    /// picks a later rung.
    func testOvernightLinesFitWithoutCutting() {
        _ = NSApplication.shared
        var table = ""
        for c in Self.overnightCases {
            for s in Self.sizes {
                let (_, r) = Self.winner(at: c.at, size: s)
                XCTAssertNotEqual(r.rung, 11, "\(c.name) \(s): \(r.shows)")
                table += "LADDER \(c.name) \(Int(s.width))x\(Int(s.height)): rung \(r.rung) · \(r.shows)\n"
            }
            var last = -1
            for w in stride(from: 160, through: 760, by: 40) {
                let h = max(44, CGFloat(w) * 150 / 420)
                let (_, r) = Self.winner(at: c.at, size: CGSize(width: CGFloat(w), height: h))
                if last >= 0 { XCTAssertLessThanOrEqual(r.candidateIndex, last, "\(c.name) at \(w)") }
                last = r.candidateIndex
            }
        }
        print(table)
    }

    func testCountdownModeFitsAtTheMinimumWithoutCutting() {
        // Not mocked by the designer: "Pre-market Mon 04:00 · …" at 160 pt.
        _ = NSApplication.shared
        var o = Self.options
        o.showCountdown = true
        let friday = Day(2026, 12, 4).at(hour: 21, minute: 0)
        let (_, r) = Self.winner(at: friday, size: CGSize(width: 160, height: 44), options: o)
        XCTAssertNotEqual(r.rung, 11, r.shows)
    }

    func testSimulationBadgeFirstLongThenShort() {
        _ = NSApplication.shared
        let candle = Day(2026, 12, 2).at(hour: 10, minute: 2, second: 47)
        let badge = SimulationBadge(secondsLeft: 25)
        let (_, wide) = Self.winner(at: candle, size: CGSize(width: 420, height: 150), badge: badge)
        XCTAssertEqual(wide.badge, "SIM 0:25")
        let (_, narrow) = Self.winner(at: candle, size: CGSize(width: 160, height: 44), badge: badge)
        // Spec §5: at 160×44 the candle case shows "[SIM] 5m closes in 2:13".
        XCTAssertEqual(narrow.badge, "SIM")
        XCTAssertEqual(narrow.shows, "5m closes in 2:13")
    }

    // MARK: Layout floors (spec §1, fable's change 1)

    func testFloorsAndLift() {
        let small = ClockView.Layout(size: CGSize(width: 160, height: 44), showInfo: true, showLocal: true, showSeconds: true)
        XCTAssertTrue(small.floored)
        XCTAssertEqual(small.info, 15)
        XCTAssertEqual(small.statusSize, 10)
        XCTAssertEqual(small.countdownSize, 10)
        XCTAssertEqual(small.chipSize, 9)
        XCTAssertEqual(small.digit, 24.0, accuracy: 0.1, "26.2 → 24.0, accepted by fable")
        XCTAssertEqual(small.lift, 1.5, accuracy: 0.2)
        let mid = ClockView.Layout(size: CGSize(width: 260, height: 70), showInfo: true, showLocal: true, showSeconds: true)
        XCTAssertTrue(mid.floored)
        XCTAssertEqual(mid.digit, 45.4, accuracy: 0.2)
        XCTAssertEqual(mid.lift, 1.8, accuracy: 0.2)
        let big = ClockView.Layout(size: CGSize(width: 420, height: 150), showInfo: true, showLocal: true, showSeconds: true)
        XCTAssertFalse(big.floored)
        XCTAssertEqual(big.digit, 76.2, accuracy: 0.2, "unchanged above the floor")
        XCTAssertEqual(big.lift, 0)
        XCTAssertEqual(big.statusSize, big.info * 0.58, accuracy: 0.01)
    }
}

/// Omer's defaults (2 Dec): heads-up on at 5 minutes, candle countdown on, for a fresh
/// install; saved choices are kept.
@MainActor
final class DefaultsTests: XCTestCase {
    private let suite = "com.laldinsoft.trading-clock.tests.defaults"
    private var d: UserDefaults!

    override func setUp() async throws {
        d = UserDefaults(suiteName: suite)
        d.removePersistentDomain(forName: suite)
    }

    override func tearDown() async throws { d.removePersistentDomain(forName: suite) }

    func testAFreshInstallGetsOmersDefaults() {
        let s = AppSettings(defaults: d, secret: MemorySecret())
        XCTAssertEqual(s.headsUpMinutes, 5)
        XCTAssertTrue(s.candleCountdown)
        XCTAssertNil(d.object(forKey: "headsUpMinutes").flatMap { _ in d.persistentDomain(forName: suite)?["headsUpMinutes"] },
                     "a default, not written as the user's choice")
    }

    func testSavedChoicesAreKept() {
        d.set(0, forKey: "headsUpMinutes")
        d.set(false, forKey: "candleCountdown")
        let s = AppSettings(defaults: d, secret: MemorySecret())
        XCTAssertEqual(s.headsUpMinutes, 0)
        XCTAssertFalse(s.candleCountdown)
        d.set(10, forKey: "headsUpMinutes")
        XCTAssertEqual(AppSettings(defaults: d, secret: MemorySecret()).headsUpMinutes, 10)
    }

    /// The overnight open (21:00) is new: no chime, no voice and no heads-up until turned
    /// on, for a fresh install and for anyone who already saved their bell choices.
    func testTheOvernightOpenIsQuietUntilTurnedOn() {
        let fresh = AppSettings(defaults: d, secret: MemorySecret())
        XCTAssertFalse(fresh.chimes(.overnightOpen))
        XCTAssertFalse(fresh.speaks(.overnightOpen))
        XCTAssertFalse(fresh.headsUpOvernight)
        XCTAssertFalse(fresh.lineOptions.headsUpKinds.contains(.overnightOpen))
        for kind in EventKind.allCases where kind != .overnightOpen { XCTAssertTrue(fresh.chimes(kind), kind.key) }

        d.removePersistentDomain(forName: suite)
        d.set(["market_close"], forKey: "silentEvents")
        d.set(["market_open"], forKey: "spokenEvents")
        let saved = AppSettings(defaults: d, secret: MemorySecret())
        XCTAssertFalse(saved.chimes(.overnightOpen))
        XCTAssertFalse(saved.chimes(.close))
        XCTAssertTrue(saved.chimes(.open))

        saved.setChimes(.overnightOpen, true)
        saved.headsUpOvernight = true
        let reloaded = AppSettings(defaults: d, secret: MemorySecret())
        XCTAssertTrue(reloaded.chimes(.overnightOpen))
        XCTAssertTrue(reloaded.headsUpOvernight)
        XCTAssertTrue(reloaded.lineOptions.headsUpKinds.contains(.overnightOpen))
        XCTAssertFalse(reloaded.chimes(.close), "other choices kept")
        reloaded.setChimes(.overnightOpen, false)
        XCTAssertFalse(AppSettings(defaults: d, secret: MemorySecret()).chimes(.overnightOpen))
    }
}
