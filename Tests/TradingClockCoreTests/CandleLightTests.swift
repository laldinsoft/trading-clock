import Foundation
import XCTest
@testable import TradingClockCore

/// The candle-close look's timing (designer's SPEC A §1 and §4, with fable's changes):
/// the holds, the blink and the ease back.
final class CandleLightTests: XCTestCase {
    let cal = NYSECalendar()
    let wed = Day(2026, 12, 16)

    // MARK: The holds

    func testTheHoldIsThreeSecondsAfterAOneMinuteCandleAndFiveAfterAnyOther() {
        XCTAssertEqual(CandleText.justClosedLength(after: 1), 3)
        for m in Candle.choices where m != 1 { XCTAssertEqual(CandleText.justClosedLength(after: m), 5, "\(m)") }
        // It follows the candle that closed: a 5-minute candle closing into the 1-minute open holds 5 s…
        let open = wed.at(hour: 9, minute: 30)
        let intoOne = { (s: Double) in
            CandleText.moment(CandleClock.candle(at: open.addingTimeInterval(s), calendar: self.cal, minutes: 5, open: 1),
                              now: open.addingTimeInterval(s), closedAt: open, closedMinutes: 5)
        }
        XCTAssertEqual(intoOne(4.98), .justClosed)
        XCTAssertEqual(intoOne(5), .running)
        // …and the 1-minute open's last candle, closing at 09:45 into 5 minutes, holds 3 s.
        let handover = wed.at(hour: 9, minute: 45)
        let afterOne = { (s: Double) in
            CandleText.moment(CandleClock.candle(at: handover.addingTimeInterval(s), calendar: self.cal, minutes: 5, open: 1),
                              now: handover.addingTimeInterval(s), closedAt: handover, closedMinutes: 1)
        }
        XCTAssertEqual(afterOne(0), .justClosed)
        XCTAssertEqual(afterOne(2.98), .justClosed)
        XCTAssertEqual(afterOne(3), .running)
    }

    // MARK: The blink

    func testTheBlinkIsOnAtTheTickHeldThenEasedOff() {
        for s in [0, 0.1, 0.3, 0.49] { XCTAssertEqual(CandleLight.blink(sinceTick: s), 1, "\(s)") }
        XCTAssertEqual(CandleLight.blink(sinceTick: 0.5), 1)
        XCTAssertEqual(CandleLight.blink(sinceTick: 0.65), 0.5, accuracy: 1e-9, "smoothstep's middle")
        XCTAssertLessThan(CandleLight.blink(sinceTick: 0.7), 0.5)
        for s in [0.8, 0.9, 0.99, 3] { XCTAssertEqual(CandleLight.blink(sinceTick: s), 0, "\(s)") }
        // Before the tick (a paused timeline's old date): on.
        XCTAssertEqual(CandleLight.blink(sinceTick: -5), 1)
        // Never rises between ticks.
        var last = 1.0
        for i in 0...100 {
            let k = CandleLight.blink(sinceTick: Double(i) / 100)
            XCTAssertLessThanOrEqual(k, last)
            last = k
        }
    }

    func testTheLightInEachState() {
        let normal = CandleLight.normal
        XCTAssertEqual(CandleLight.at(.running, sinceTick: 0.2, sinceEase: nil, reduceMotion: false), normal)
        XCTAssertEqual(CandleLight.at(.resting, sinceTick: 0.2, sinceEase: nil, reduceMotion: false), normal)
        XCTAssertEqual(CandleLight.at(.closing, sinceTick: 0.2, sinceEase: nil, reduceMotion: false),
                       CandleLight(blink: 1, lit: 1, bold: true))
        XCTAssertEqual(CandleLight.at(.closing, sinceTick: 0.9, sinceEase: nil, reduceMotion: false),
                       CandleLight(blink: 0, lit: 1, bold: true))
        // Reduce Motion: no blink, lit and steady.
        XCTAssertEqual(CandleLight.at(.closing, sinceTick: 0.9, sinceEase: nil, reduceMotion: true),
                       CandleLight(blink: 1, lit: 1, bold: true))
        XCTAssertEqual(CandleLight.at(.justClosed, sinceTick: 0.9, sinceEase: nil, reduceMotion: false),
                       CandleLight(blink: 1, lit: 1, bold: true))
        // The ease back: lit at its start, half-way down early (ease-out), semibold for the
        // first 0.3 s, done at 0.6 s. It stays with Reduce Motion (a fade, not movement).
        for reduce in [false, true] {
            XCTAssertEqual(CandleLight.at(.running, sinceTick: 0, sinceEase: 0, reduceMotion: reduce).lit, 1)
            XCTAssertTrue(CandleLight.at(.running, sinceTick: 0, sinceEase: 0.29, reduceMotion: reduce).bold)
            XCTAssertFalse(CandleLight.at(.running, sinceTick: 0, sinceEase: 0.3, reduceMotion: reduce).bold)
            XCTAssertEqual(CandleLight.at(.running, sinceTick: 0, sinceEase: 0.3, reduceMotion: reduce).lit, 0.25, accuracy: 1e-9)
            XCTAssertEqual(CandleLight.at(.running, sinceTick: 0, sinceEase: 0.6, reduceMotion: reduce), normal)
            XCTAssertEqual(CandleLight.at(.running, sinceTick: 0, sinceEase: 0.9, reduceMotion: reduce), normal)
        }
    }

    // MARK: Frames only in those seconds

    func testFramesAreAskedForOnlyWhileBlinkingOrEasing() {
        XCTAssertTrue(CandleLight.animates(.closing, easing: false, reduceMotion: false))
        XCTAssertFalse(CandleLight.animates(.closing, easing: false, reduceMotion: true), "Reduce Motion: nothing blinks")
        XCTAssertTrue(CandleLight.animates(.running, easing: true, reduceMotion: false))
        XCTAssertTrue(CandleLight.animates(.running, easing: true, reduceMotion: true))
        for m in [CandleMoment.running, .justClosed, .resting] {
            XCTAssertFalse(CandleLight.animates(m, easing: false, reduceMotion: false), "\(m)")
        }
        XCTAssertFalse(CandleLight.animates(.justClosed, easing: true, reduceMotion: false))
        XCTAssertFalse(CandleLight.animates(.resting, easing: true, reduceMotion: false))
    }

    /// Over a whole trading day, second by second, the candle asks for frames between ticks
    /// only in its last seconds: 10 of every 300 on 5-minute candles.
    func testOverADayOnlyTheLastSecondsBlink() {
        for (m, last) in [(5, 10), (1, 5), (60, 10)] {
            var t = wed.at(hour: 3, minute: 0)
            var blinking = 0, candles = Set<Date>()
            while t < wed.at(hour: 21, minute: 0) {
                let c = CandleClock.candle(at: t, calendar: cal, minutes: m, hours: .stocksAndFutures)
                let moment = CandleText.moment(c, now: t, closedAt: nil)
                if CandleLight.animates(moment, easing: false, reduceMotion: false) {
                    blinking += 1
                    XCTAssertLessThanOrEqual(c.secondsLeft, Double(last), "\(m) at \(t)")
                }
                if let s = c.start { candles.insert(s) }
                t = t.addingTimeInterval(1)
            }
            // The run starts and ends on candle boundaries: each candle blinked for its last seconds, no more.
            XCTAssertEqual(blinking, candles.count * last, "\(m)")
        }
    }
}
