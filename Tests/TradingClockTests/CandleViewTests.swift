import AppKit
import SwiftUI
import TradingClockCore
import XCTest
@testable import TradingClock

/// The candle timer in the window: where it goes at each size, that the panel is 0.5.0's
/// with it off, that it stands exactly as tall as a digit, and the new-candle glow.
@MainActor
final class CandleViewTests: XCTestCase {
    static let sizes: [CGSize] = [CGSize(width: 160, height: 44), CGSize(width: 260, height: 70), CGSize(width: 420, height: 150),
                                  CGSize(width: 539, height: 141), CGSize(width: 700, height: 220)]
    typealias Slot = ClockView.Layout.CandleSlot

    // MARK: Layout

    /// 0.5.0's `Layout` formula, kept here to prove the candle-off layout hasn't moved.
    private func legacy(_ size: CGSize, info: Bool, local: Bool, seconds: Bool) -> (CGFloat, CGFloat, CGFloat, CGFloat, Bool) {
        let ems: CGFloat = (seconds ? 4.1 : 2.6) + (local ? 1.1 : 0)
        let byHeight = size.height * 0.92 / (1.05 + (info ? 0.32 : 0))
        let byWidth = (size.width - 24) / ems
        var d = max(12, min(byHeight, byWidth)), i = info ? d * 0.28 : 0, g = info ? d * 0.02 : 0, up: CGFloat = 0
        let fl = info && i < 15
        if fl {
            let tuck = min(3, 15 - i)
            d = max(12, min(byWidth, (size.height - 15) / 1.21)); i = 15; g = d * 0.02 - tuck
            up = max(0, 3 - (size.height - (d * 1.19 + g + i)) / 2)
        }
        return (d, i, g, up, fl)
    }

    func testWithTheCandleOffTheLayoutIsUnchanged() {
        let sizes = Self.sizes + [CGSize(width: 300, height: 90), CGSize(width: 900, height: 160), CGSize(width: 200, height: 200)]
        for size in sizes {
            for info in [true, false] { for local in [true, false] { for seconds in [true, false] {
                let l = ClockView.Layout(size: size, showInfo: info, showLocal: local, showSeconds: seconds)
                let old = legacy(size, info: info, local: local, seconds: seconds)
                let label = "\(size) \(info) \(local) \(seconds)"
                XCTAssertEqual(l.digit, old.0, label); XCTAssertEqual(l.info, old.1, label); XCTAssertEqual(l.gap, old.2, label)
                XCTAssertEqual(l.lift, old.3, label); XCTAssertEqual(l.floored, old.4, label)
                XCTAssertEqual(l.candle, .off, label)
            } } }
        }
    }

    func testTheSlotAndDigitSizeAtTheFiveSizes() {
        // LOCAL and seconds on, the row on, 5-minute candles.
        // (Opus's spec: 22.4 and 40.0 at the small sizes; fable's: 72.4, 94.7 and 123.9.)
        let expect: [(Slot, CGFloat)] = [(.glyphOnly, 22.4), (.glyphOnly, 39.8), (.stacked, 72.2), (.stacked, 94.3), (.stacked, 123.8)]
        for (size, (slot, d)) in zip(Self.sizes, expect) {
            let l = ClockView.Layout(size: size, showInfo: true, showLocal: true, showSeconds: true, candle: true, candleMinutes: 5)
            XCTAssertEqual(l.candle, slot, "\(size)")
            XCTAssertEqual(l.digit, d, accuracy: 0.05, "\(size)")
        }
        // Omer's panel: the digits keep 99.6% of 0.5.0's size (fable: 100%; SwiftUI needs 1–2 pt more).
        let off = ClockView.Layout(size: Self.sizes[3], showInfo: true, showLocal: true, showSeconds: true)
        let on = ClockView.Layout(size: Self.sizes[3], showInfo: true, showLocal: true, showSeconds: true, candle: true)
        XCTAssertGreaterThan(on.digit / off.digit, 0.995)
        // LOCAL off: the text beside the candle, wider for 10 minutes and up.
        let five = ClockView.Layout(size: Self.sizes[2], showInfo: true, showLocal: false, showSeconds: true, candle: true, candleMinutes: 5)
        let fifteen = ClockView.Layout(size: Self.sizes[2], showInfo: true, showLocal: false, showSeconds: true, candle: true, candleMinutes: 15)
        XCTAssertEqual(five.candle, .withText)
        XCTAssertGreaterThan(five.digit, fifteen.digit)
        // Row off: the text stays while it is 10 pt or more.
        XCTAssertEqual(ClockView.Layout(size: Self.sizes[0], showInfo: false, showLocal: true, showSeconds: true, candle: true).candle, .glyphOnly)
        XCTAssertEqual(ClockView.Layout(size: Self.sizes[1], showInfo: false, showLocal: true, showSeconds: true, candle: true).candle, .stacked)
    }

    /// The row must fit without SwiftUI shrinking the digits (an overflow of a point or
    /// two scaled them a lot): digits + spacing + candle block ≤ the width.
    func testTheTopRowFitsAtEverySizeAndTimeframe() {
        let now = Day(2026, 12, 16).at(hour: 11, minute: 7, second: 30)
        for size in Self.sizes + [CGSize(width: 330, height: 100), CGSize(width: 900, height: 160)] {
            for local in [true, false] { for seconds in [true, false] { for m in Candle.choices {
                let l = ClockView.Layout(size: size, showInfo: true, showLocal: local, showSeconds: seconds, candle: true, candleMinutes: m)
                let c = CandleClock.candle(at: now, calendar: NYSECalendar(), minutes: m)
                let digits = NSHostingController(rootView: Text(seconds ? "00:00:00" : "00:00").font(DigitMetrics.font(l.digit)))
                    .view.fittingSize.width
                let block = NSHostingController(rootView: CandleBlock(candle: c, slot: l.candle, d: l.digit, phase: .regular,
                                                                      localTime: "00:00", simulating: false, turns: 0))
                    .sizeThatFits(in: CGSize(width: 1000, height: 1000)).width
                // LOCAL in the row (not stacked): its own block, as `ClockView.localTime` sets it.
                var localWidth: CGFloat = 0
                if local, l.candle != .stacked {
                    localWidth = NSHostingController(rootView: VStack(alignment: .leading, spacing: 0) {
                        if !l.floored { Text("LOCAL").font(.system(size: l.digit * 0.13, weight: .semibold)).tracking(1) }
                        Text("00:00").font(.system(size: l.digit * 0.28, weight: .regular).monospacedDigit())
                    }).view.fittingSize.width + l.digit * 0.35
                }
                let row = digits + localWidth + l.digit * 0.35 + block
                XCTAssertLessThanOrEqual(row, size.width - 24 + 0.5, "\(size) local \(local) seconds \(seconds) \(m)m \(l.candle)")
            } } }
        }
    }

    // MARK: The candle stands exactly as tall as a digit

    /// Renders the window at "11:11:11" and compares the wick's ends with the digits' ink:
    /// the top of the "1"s (cap height) and their foot (the baseline), within 0.5 pt.
    func testTheWickMeetsTheDigitsCapHeightAndBaseline() throws {
        _ = NSApplication.shared
        let suite = "com.laldinsoft.trading-clock.tests.candle-view"
        let d = UserDefaults(suiteName: suite)!
        d.removePersistentDomain(forName: suite)
        defer { d.removePersistentDomain(forName: suite) }
        let s = AppSettings(defaults: d, secret: MemorySecret())
        s.liveCandle = true
        let model = ClockModel(settings: s)
        model.hidesSimulationBadge = true
        model.offset = Day(2026, 12, 16).at(hour: 11, minute: 11, second: 11).timeIntervalSinceNow
        defer { model.stopSimulating() }
        for (size, local) in [(CGSize(width: 539, height: 141), true), (CGSize(width: 700, height: 220), true),
                              (CGSize(width: 539, height: 141), false), (CGSize(width: 260, height: 70), true)] {
            s.showLocalTime = local
            let r = ImageRenderer(content: ClockView(model: model, settings: s).frame(width: size.width, height: size.height))
            r.scale = 2
            let rep = NSBitmapImageRep(cgImage: try XCTUnwrap(r.cgImage))
            let l = ClockView.Layout(size: size, showInfo: true, showLocal: local, showSeconds: true, candle: true)
            // The digits span from the padding to about 4.1 d; the candle is the rightmost ink in the top row.
            let digitsRight = Int((12 + l.digit * 4.0) * 2)
            // The stack is centred: the top row ends 1.19 d (SF's line) below the top margin.
            let margin = (size.height - (l.digit * 1.19 + l.gap + l.info)) / 2 - l.lift
            let topRowBottom = Int((margin + l.digit * 1.19) * 2)
            func extent(_ xs: Range<Int>) -> (top: Int, bottom: Int)? {
                var top = Int.max, bottom = Int.min
                for x in xs { for y in 0..<topRowBottom where ink(rep, x, y) { top = min(top, y); bottom = max(bottom, y) } }
                return top <= bottom ? (top, bottom) : nil
            }
            let digits = try XCTUnwrap(extent(Int(12 * 2)..<digitsRight))
            let tall = Double(digits.bottom - digits.top) * 0.9
            // The wick: the first column right of the digits whose ink is nearly as tall
            // as a digit (LOCAL, when it comes first, is shorter).
            let wickX = try XCTUnwrap((digitsRight..<rep.pixelsWide).first { x in
                extent(x..<(x + 1)).map { Double($0.bottom - $0.top) >= tall } ?? false
            })
            let wick = try XCTUnwrap(extent(wickX..<(wickX + 1)))
            XCTAssertEqual(Double(wick.top), Double(digits.top), accuracy: 1, "top at \(size) local \(local)")
            XCTAssertEqual(Double(wick.bottom), Double(digits.bottom), accuracy: 1, "baseline at \(size) local \(local)")
            if l.candle == .stacked {
                // The column ("5 MIN" … "16:11") also runs from the cap height to the baseline.
                let columnX = wickX + Int(max(6, 0.18 * l.digit) + 0.05 * l.digit) * 2
                let column = try XCTUnwrap(extent(columnX..<rep.pixelsWide))
                XCTAssertEqual(Double(column.top), Double(digits.top), accuracy: 1, "column top at \(size)")
                XCTAssertEqual(Double(column.bottom), Double(digits.bottom), accuracy: 1, "column baseline at \(size)")
            }
        }
    }

    private func luminance(_ rep: NSBitmapImageRep, _ x: Int, _ y: Int) -> CGFloat {
        guard let c = rep.colorAt(x: x, y: y)?.usingColorSpace(.sRGB) else { return 0 }
        return (c.redComponent + c.greenComponent + c.blueComponent) / 3 * c.alphaComponent
    }
    /// Ink brighter than half-way between the background and the wick's colour.
    private func ink(_ rep: NSBitmapImageRep, _ x: Int, _ y: Int) -> Bool { luminance(rep, x, y) > 0.42 }

    // MARK: The glow

    func testANaturalNewCandleGlowsButAJumpDoesNot() throws {
        let suite = "com.laldinsoft.trading-clock.tests.candle-glow"
        let d = UserDefaults(suiteName: suite)!
        d.removePersistentDomain(forName: suite)
        defer { d.removePersistentDomain(forName: suite) }
        let s = AppSettings(defaults: d, secret: MemorySecret())
        s.liveCandle = true
        s.candleMinutes = 1
        let model = ClockModel(settings: s)
        defer { model.stopSimulating() }
        // Half a second before a minute's end, then a real second later.
        model.offset = Day(2026, 12, 16).at(hour: 11, minute: 7, second: 59).addingTimeInterval(0.5).timeIntervalSinceNow
        let before = model.candleTurns
        model.tick()   // continuous now
        RunLoop.main.run(until: Date().addingTimeInterval(1.0))
        model.tick()
        XCTAssertEqual(model.candleTurns, before + 1, "consecutive ticks across 11:08:00")
        // A simulation jump across a candle's end: no glow.
        model.offset += 120
        XCTAssertEqual(model.candleTurns, before + 1)
        // Wake: no glow on the first tick after.
        model.systemWillSleep(); model.systemDidWake()
        model.offset += 60
        XCTAssertEqual(model.candleTurns, before + 1)
        // A timeframe change: no glow.
        s.candleMinutes = 5
        model.tick()
        XCTAssertEqual(model.candleTurns, before + 1)
    }

    // MARK: QA round 1: discontinuities

    private func tickingModel(_ suite: String) -> (ClockModel, AppSettings, UserDefaults) {
        let d = UserDefaults(suiteName: suite)!
        d.removePersistentDomain(forName: suite)
        let s = AppSettings(defaults: d, secret: MemorySecret())
        s.liveCandle = true
        s.candleMinutes = 5
        s.muted = true
        return (ClockModel(settings: s), s, d)
    }

    /// G1: a forward clock correction (the wall clock moves five minutes while one second
    /// passes) is not a natural new candle: no glow, and the fill doesn't animate.
    func testAClockCorrectionDoesNotGlow() {
        let (m, _, d) = tickingModel("com.laldinsoft.trading-clock.tests.g1")
        defer { d.removePersistentDomain(forName: "com.laldinsoft.trading-clock.tests.g1") }
        let t = Day(2026, 12, 23).at(hour: 11, minute: 1)
        let u: TimeInterval = 1000
        m.tick(real: t, uptime: u)
        m.tick(real: t.addingTimeInterval(1), uptime: u + 1)
        let turns = m.candleTurns, epoch = m.candleEpoch
        // 11:01:01 → 11:06:01 in one second of uptime.
        m.tick(real: t.addingTimeInterval(301), uptime: u + 2)
        XCTAssertEqual(m.candle?.secondsLeft, 239)
        XCTAssertEqual(m.candleTurns, turns, "no glow after a clock correction")
        XCTAssertNotEqual(m.candleEpoch, epoch, "no fill animation across it either")
        // Backwards too.
        m.tick(real: t, uptime: u + 3)
        XCTAssertEqual(m.candleTurns, turns)
        // A natural turn still glows once: 11:04:59 → 11:05:00, a second of each.
        m.tick(real: Day(2026, 12, 23).at(hour: 11, minute: 4, second: 59), uptime: u + 4)
        m.tick(real: Day(2026, 12, 23).at(hour: 11, minute: 5), uptime: u + 5)
        XCTAssertEqual(m.candleTurns, turns + 1)
    }

    /// QA's motion note: the fill only animates while the same candle runs on. A new
    /// candle, a timeframe change with a shared start (5 → 10 min at 11:14 keeps 11:10),
    /// a jump or a clock correction each start a new epoch.
    func testTheFillOnlyAnimatesWhileTheSameCandleRunsOn() {
        let (m, s, d) = tickingModel("com.laldinsoft.trading-clock.tests.epoch")
        defer { d.removePersistentDomain(forName: "com.laldinsoft.trading-clock.tests.epoch") }
        let t = Day(2026, 12, 23).at(hour: 11, minute: 13, second: 58)
        var u: TimeInterval = 5000
        m.tick(real: t, uptime: u); u += 1
        m.tick(real: t.addingTimeInterval(1), uptime: u); u += 1
        var epoch = m.candleEpoch
        m.tick(real: t.addingTimeInterval(2), uptime: u); u += 1   // 11:14:00, same candle
        XCTAssertEqual(m.candleEpoch, epoch, "the same candle running on animates")
        s.candleMinutes = 10
        m.tick(real: t.addingTimeInterval(3), uptime: u); u += 1   // 11:14:01, now 11:10–11:20
        XCTAssertEqual(m.candle?.start, Day(2026, 12, 23).at(hour: 11, minute: 10))
        XCTAssertNotEqual(m.candleEpoch, epoch, "a timeframe change with the same start doesn't animate")
        epoch = m.candleEpoch
        m.tick(real: t.addingTimeInterval(4), uptime: u); u += 1
        XCTAssertEqual(m.candleEpoch, epoch)
        // A new candle (11:19:59 → 11:20:00) is a new epoch too, and glows.
        let turns = m.candleTurns
        m.tick(real: Day(2026, 12, 23).at(hour: 11, minute: 19, second: 59), uptime: u); u += 1
        epoch = m.candleEpoch
        m.tick(real: Day(2026, 12, 23).at(hour: 11, minute: 20), uptime: u); u += 1
        XCTAssertNotEqual(m.candleEpoch, epoch)
        XCTAssertEqual(m.candleTurns, turns + 1)
        // A simulation jump.
        epoch = m.candleEpoch
        m.offset = 3600
        XCTAssertNotEqual(m.candleEpoch, epoch)
        m.stopSimulating()
    }

    // MARK: Words

    func testTheAccessibilityText() {
        let c = CandleClock.candle(at: Day(2026, 12, 16).at(hour: 11, minute: 7, second: 30), calendar: NYSECalendar(), minutes: 5)
        let b = CandleBlock(candle: c, slot: .stacked, d: 94, phase: .regular, localTime: "16:07", simulating: false, turns: 0)
        XCTAssertEqual(b.accessibilityText, "5-minute candle closes in 2:30")
        let h = CandleClock.candle(at: Day(2026, 12, 16).at(hour: 11, minute: 7, second: 30), calendar: NYSECalendar(), minutes: 60)
        XCTAssertEqual(CandleBlock(candle: h, slot: .stacked, d: 94, phase: .regular, localTime: "", simulating: false, turns: 0).accessibilityText,
                       "1-hour candle closes in 52:30")
        let r = CandleClock.candle(at: Day(2026, 12, 18).at(hour: 20, minute: 30), calendar: NYSECalendar(), minutes: 5, hours: .stocksAndFutures)
        XCTAssertEqual(CandleBlock(candle: r, slot: .stacked, d: 94, phase: .closed, localTime: "", simulating: false, turns: 0).accessibilityText,
                       "Candle timer resting")
    }
}
