import AppKit
import SwiftUI
import TradingClockCore
import XCTest
@testable import TradingClock

/// The candle-close look (designer's SPEC A, 27 Dec, with fable's three changes): the
/// holds, the colours, nothing drawn between closes, and snapshots in every session.
@MainActor
final class CandleCloseLookTests: XCTestCase {
    private let suite = "com.laldinsoft.trading-clock.tests.candle-close"
    private var d: UserDefaults!
    let wed = Day(2026, 12, 16)

    override func setUp() async throws {
        d = UserDefaults(suiteName: suite)
        d.removePersistentDomain(forName: suite)
    }

    override func tearDown() async throws { d.removePersistentDomain(forName: suite) }

    private func model(minutes: Int = 5, open: Int = 0) -> (ClockModel, AppSettings) {
        let s = AppSettings(defaults: d, secret: MemorySecret())
        s.liveCandle = true
        s.muted = true
        s.opacity = 1
        s.candleMinutes = minutes
        s.openCandleMinutes = open
        return (ClockModel(settings: s), s)
    }

    /// Ticks 0.02 s after each second from `from` for `count` seconds; what the model said.
    private func run(_ m: ClockModel, _ from: Date, _ count: Int, uptime: inout TimeInterval)
        -> [(at: Date, moment: CandleMoment, easeFrom: Date?)] {
        (0..<count).map { i in
            let t = from.addingTimeInterval(Double(i) + 0.02)
            m.tick(real: t, uptime: uptime); uptime += 1
            return (t, m.candleMoment, m.candleEaseFrom)
        }
    }

    // MARK: The holds

    private func holds(minutes: Int, open: Int = 0, close: Date, file: StaticString = #filePath, line: UInt = #line) -> [CandleMoment] {
        let (m, _) = model(minutes: minutes, open: open)
        var u: TimeInterval = 1000
        let seen = run(m, close.addingTimeInterval(-2), 10, uptime: &u)
        // The ease back starts on the first running tick after the hold, and only that tick.
        let eased = seen.filter { $0.easeFrom != nil }
        XCTAssertEqual(eased.count, 1, file: file, line: line)
        if let e = eased.first {
            XCTAssertEqual(e.easeFrom, e.at, file: file, line: line)
            XCTAssertEqual(e.moment, .running, file: file, line: line)
        }
        return seen.map(\.moment)
    }

    func testAOneMinuteCandleHoldsThreeSeconds() {
        let close = wed.at(hour: 11, minute: 8)
        XCTAssertEqual(holds(minutes: 1, close: close),
                       [.closing, .closing, .justClosed, .justClosed, .justClosed, .running, .running, .running, .running, .running])
    }

    func testAnyOtherCandleHoldsFiveSeconds() {
        let close = wed.at(hour: 11, minute: 0)   // a close for every timeframe
        for minutes in [2, 5, 10, 15, 30, 60] {
            XCTAssertEqual(holds(minutes: minutes, close: close),
                           [.closing, .closing, .justClosed, .justClosed, .justClosed, .justClosed, .justClosed, .running, .running, .running],
                           "\(minutes)")
        }
    }

    func testTheHoldFollowsTheCandleThatClosed() {
        // The 1-minute open's last candle closes at 09:45 into 5 minutes: 3 s.
        XCTAssertEqual(holds(minutes: 5, open: 1, close: wed.at(hour: 9, minute: 45)),
                       [.closing, .closing, .justClosed, .justClosed, .justClosed, .running, .running, .running, .running, .running])
        // A 5-minute pre-market candle closes at 09:30 into the 1-minute open: 5 s.
        XCTAssertEqual(holds(minutes: 5, open: 1, close: wed.at(hour: 9, minute: 30)),
                       [.closing, .closing, .justClosed, .justClosed, .justClosed, .justClosed, .justClosed, .running, .running, .running])
        // The 2-minute open hands over at 09:46: 5 s, though the 5-minute candle began at 09:45.
        XCTAssertEqual(holds(minutes: 5, open: 2, close: wed.at(hour: 9, minute: 46)),
                       [.closing, .closing, .justClosed, .justClosed, .justClosed, .justClosed, .justClosed, .running, .running, .running])
    }

    func testNoEaseBackAfterAJumpOutOfTheHold() {
        let (m, _) = model()
        var u: TimeInterval = 1000
        _ = run(m, wed.at(hour: 11, minute: 9, second: 59), 3, uptime: &u)
        XCTAssertEqual(m.candleMoment, .justClosed)
        // A clock correction to 11:10:30: the hold ends at once, without the ease.
        m.tick(real: wed.at(hour: 11, minute: 10, second: 30), uptime: u)
        XCTAssertEqual(m.candleMoment, .running)
        XCTAssertNil(m.candleEaseFrom)
    }

    /// Ticks where the view asks for frames between ticks: the last seconds and the one
    /// tick that starts the ease back, nothing else, over twelve minutes.
    func testFramesAreAskedForOnlyInThoseSeconds() {
        for minutes in [1, 5] {
            let (m, _) = model(minutes: minutes)
            var u: TimeInterval = 1000
            // 11:00:00 to 11:12:09: twelve minutes and the 11:12 close's hold.
            let seen = run(m, wed.at(hour: 11, minute: 0), 12 * 60 + 10, uptime: &u)
            let animated = seen.filter { CandleLight.animates($0.moment, easing: $0.easeFrom != nil, reduceMotion: false) }
            let closes = 12 / minutes   // the closes crossed: 11:01 … 11:12, or 11:05 and 11:10
            let last = minutes == 1 ? 5 : 10
            XCTAssertEqual(animated.filter { $0.moment == .closing }.count, closes * last, "\(minutes)")
            XCTAssertEqual(animated.filter { $0.moment == .running }.count, closes, "one ease tick per close, \(minutes)")
            XCTAssertTrue(animated.allSatisfy { $0.moment == .closing || $0.easeFrom != nil })
            // With Reduce Motion, only the ease ticks.
            XCTAssertEqual(seen.filter { CandleLight.animates($0.moment, easing: $0.easeFrom != nil, reduceMotion: true) }.count, closes)
        }
    }

    // MARK: The colours (SPEC A §2, with fable's change 1)

    func testTheColoursInEachState() {
        let ink = Theme.digits(for: .regular), l = Theme.candleClose
        typealias I = CandleGlyph.Inks
        let running = CandleGlyph.inks(look: .running, light: .normal, ink: ink, grey: false)
        XCTAssertEqual(running, I(outline: Ink(ink, 0.55), fill: Ink(ink, 0.85), empty: Ink(ink, 0.12), glow: 0))
        let on = CandleGlyph.inks(look: .closing, light: CandleLight(blink: 1, lit: 1, bold: true), ink: ink, grey: false)
        XCTAssertEqual(on, I(outline: Ink(l), fill: Ink(l), empty: Ink(l, 0.22), glow: 0.5))
        let off = CandleGlyph.inks(look: .closing, light: CandleLight(blink: 0, lit: 1, bold: true), ink: ink, grey: false)
        XCTAssertEqual(off, I(outline: Ink(l, 0.45), fill: Ink(l, 0.45), empty: Ink(l, 0.10), glow: 0))
        let half = CandleGlyph.inks(look: .closing, light: CandleLight(blink: 0.5, lit: 1, bold: true), ink: ink, grey: false)
        XCTAssertEqual(half.outline.a, 0.725, accuracy: 1e-9, "linear in k")
        XCTAssertEqual(half.empty.a, 0.16, accuracy: 1e-9)
        // Just closed: lit outline, wicks, tint and glow round the fill as it was (fable's change 1).
        let held = CandleGlyph.inks(look: .justClosed, light: CandleLight(blink: 1, lit: 1, bold: true), ink: ink, grey: false)
        XCTAssertEqual(held, I(outline: Ink(l), fill: Ink(ink, 0.85), empty: Ink(l, 0.22), glow: 0.5))
        // Grey (futures or all hours): the same close colour; its normal fill is grey 1.0.
        let grey = Theme.digits(for: .closed)
        XCTAssertEqual(CandleGlyph.inks(look: .running, light: .normal, ink: grey, grey: true),
                       I(outline: Ink(grey), fill: Ink(grey), empty: Ink(grey, 0.12), glow: 0))
        XCTAssertEqual(CandleGlyph.inks(look: .justClosed, light: CandleLight(blink: 1, lit: 1, bold: true), ink: grey, grey: true),
                       I(outline: Ink(l), fill: Ink(grey), empty: Ink(l, 0.22), glow: 0.5))
        // Half-way through the ease back: half-way between just closed and running.
        let easing = CandleGlyph.inks(look: .running, light: CandleLight(blink: 1, lit: 0.5, bold: false), ink: ink, grey: false)
        XCTAssertEqual(easing.outline, Ink(ink, 0.55).mix(Ink(l), 0.5))
        XCTAssertEqual(easing.fill, Ink(ink, 0.85))
        XCTAssertEqual(easing.glow, 0.25, accuracy: 1e-9)
    }

    // MARK: Nothing drawn between closes

    /// Hosts the candle in an offscreen window for a second and counts the frames its light
    /// is worked out for, with no model ticks: only the blink and the ease ask for any.
    /// What one live candle is told, as the model would tell it tick by tick.
    @Observable final class Feed {
        var moment: CandleMoment = .closing
        var tickedAt = Date()
        var easeFrom: Date?
    }

    struct Fed: View {
        let feed: Feed
        let candle: LiveCandle
        var body: some View {
            CandleBlock(candle: candle, slot: .stacked, d: 94, phase: .regular, localTime: "00:00", simulating: false,
                        moment: feed.moment, tickedAt: feed.tickedAt, easeFrom: feed.easeFrom)
        }
    }

    /// Frames in one second after the feed changes (a short settle first, so the change's
    /// own redraw isn't counted).
    private func frames(after change: () -> Void) -> Int {
        change()
        pump(0.2)
        CandleLightFrames.count = 0
        pump(1.0)
        return CandleLightFrames.count
    }

    private func pump(_ seconds: TimeInterval) {
        let end = Date().addingTimeInterval(seconds)
        while Date() < end {
            if let e = NSApp.nextEvent(matching: .any, until: Date().addingTimeInterval(0.01), inMode: .default, dequeue: true) {
                NSApp.sendEvent(e)
            }
            RunLoop.main.run(until: Date().addingTimeInterval(0.005))
        }
    }

    /// One live candle in an offscreen window, taken through the states as the model would:
    /// frames run only while it blinks or eases back, and stop when that ends.
    /// (Reduce Motion can't be set from a test: SwiftUI's value is read-only. The timeline
    /// pauses on `CandleLight.animates`, which `CandleLightTests` checks with it on.)
    func testTheBlinkCostsNothingBetweenCloses() throws {
        _ = NSApplication.shared
        let feed = Feed()
        let c = CandleClock.candle(at: wed.at(hour: 11, minute: 9, second: 55), calendar: NYSECalendar(), minutes: 5)
        let w = NSWindow(contentRect: NSRect(x: -5000, y: -5000, width: 300, height: 120), styleMask: .borderless,
                         backing: .buffered, defer: false)
        w.isReleasedWhenClosed = false
        w.contentView = NSHostingView(rootView: Fed(feed: feed, candle: c))
        defer { w.contentView = nil; w.close() }

        // The control first: without a display (CI's runners) no frames run at all, and
        // the zeros below would prove nothing.
        let blinking = frames { feed.moment = .closing; feed.tickedAt = Date() }
        try XCTSkipIf(blinking == 0, "No display link on this machine: frames can't be counted here")
        XCTAssertGreaterThan(blinking, 30, "the blink runs at the display's rate (\(blinking) frames in 1 s)")
        XCTAssertEqual(frames { feed.moment = .justClosed }, 0, "just closed is steady: the blink's frames stop")
        XCTAssertGreaterThan(frames { feed.moment = .running; feed.easeFrom = Date() }, 10, "the ease back")
        XCTAssertEqual(frames { feed.easeFrom = nil; feed.tickedAt = Date() }, 0, "running: drawn by the tick only")
        XCTAssertEqual(frames { feed.moment = .resting }, 0)
        XCTAssertGreaterThan(frames { feed.moment = .closing; feed.tickedAt = Date() }, 30, "and blinks again at the next close")
        XCTAssertEqual(frames { feed.moment = .running }, 0, "a jump out of closing stops it too")
    }

    // MARK: Snapshots

    static let renders = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        .deletingLastPathComponent().appendingPathComponent(".build/renders/candle-close")

    private func render(_ m: ClockModel, _ s: AppSettings, _ size: CGSize, light: CandleLight? = nil) throws -> NSBitmapImageRep {
        let r = ImageRenderer(content: ClockView(model: m, settings: s, fixedLight: light).frame(width: size.width, height: size.height))
        r.scale = 2
        return NSBitmapImageRep(cgImage: try XCTUnwrap(r.cgImage))
    }

    /// Pixels within 10/255 of `hex` in every channel. The render's bitmap is sRGB already;
    /// its colours report a calibrated space, and converting them shifts the values.
    private func count(_ rep: NSBitmapImageRep, near hex: UInt32) -> Int {
        let want = [Int((hex >> 16) & 0xFF), Int((hex >> 8) & 0xFF), Int(hex & 0xFF)]
        // Raw samples (fast); the panel is opaque, so premultiplying changes nothing there.
        let first = rep.bitmapFormat.contains(.alphaFirst) ? 1 : 0
        var n = 0, p = [Int](repeating: 0, count: rep.samplesPerPixel)
        for y in 0..<rep.pixelsHigh {
            for x in 0..<rep.pixelsWide {
                p.withUnsafeMutableBufferPointer { rep.getPixel($0.baseAddress!, atX: x, y: y) }
                if abs(p[first] - want[0]) <= 10, abs(p[first + 1] - want[1]) <= 10, abs(p[first + 2] - want[2]) <= 10 { n += 1 }
            }
        }
        return n
    }

    private func save(_ rep: NSBitmapImageRep, _ name: String) throws {
        try FileManager.default.createDirectory(at: Self.renders, withIntermediateDirectories: true)
        try XCTUnwrap(rep.representation(using: .png, properties: [:])).write(to: Self.renders.appendingPathComponent(name + ".png"))
    }

    /// The boards' rows: each session at the time the designer drew it (a 5-minute candle).
    static let sessions: [(String, SessionPhase, (Int, Int))] = [
        ("overnight", .overnight, (23, 15)), ("pre-market", .preMarket, (7, 45)), ("regular", .regular, (11, 10)),
        ("after-hours", .afterHours, (17, 35)), ("closed-futures", .closed, (20, 35)),
    ]
    static let small = CGSize(width: 260, height: 70), large = CGSize(width: 539, height: 141)

    /// Normal (−0:30), blink on and off (−0:03), just closed (+0:02), in each session colour
    /// at both sizes: the lit pixels are where SPEC A puts them.
    func testSnapshotsInEverySessionAtBothSizes() throws {
        let lit: UInt32 = 0xFFEE52, dim: UInt32 = 0x7B7430   // the close colour, and at 0.45 on the background
        var board: [[NSBitmapImageRep]] = [[], []]
        for (name, phase, (h, mi)) in Self.sessions {
            let (m, s) = model()
            let close = wed.at(hour: h, minute: mi)
            var u: TimeInterval = 1000
            for (si, size) in [Self.large, Self.small].enumerated() {
                let label = "\(name) \(Int(size.width))"
                _ = run(m, close.addingTimeInterval(-31), 2, uptime: &u)
                XCTAssertEqual(m.phase, phase, label)
                XCTAssertEqual(m.candleMoment, .running, label)
                let normal = try render(m, s, size)
                _ = run(m, close.addingTimeInterval(-4), 2, uptime: &u)
                XCTAssertEqual(m.candleMoment, .closing, label)
                let on = try render(m, s, size, light: CandleLight(blink: 1, lit: 1, bold: true))
                let off = try render(m, s, size, light: CandleLight(blink: 0, lit: 1, bold: true))
                _ = run(m, close.addingTimeInterval(-1), 4, uptime: &u)
                XCTAssertEqual(m.candleMoment, .justClosed, label)
                let held = try render(m, s, size)
                XCTAssertEqual(count(normal, near: lit), 0, "normal: nothing in the close colour, \(label)")
                XCTAssertGreaterThan(count(on, near: lit), 60, "blink on: the candle and the time lit, \(label)")
                XCTAssertGreaterThan(count(off, near: dim), 30, "blink off: the candle at 0.45, \(label)")
                XCTAssertLessThan(count(off, near: lit), count(on, near: lit) / 2, "blink off: only the time stays lit, \(label)")
                let heldLit = count(held, near: lit)
                XCTAssertGreaterThan(heldLit, 30, "just closed: outline, wicks and time lit, \(label)")
                XCTAssertLessThan(heldLit, count(on, near: lit), "just closed: the fill isn't lit, \(label)")
                for (rep, state) in [(normal, "normal"), (on, "blink-on"), (off, "blink-off"), (held, "just-closed")] {
                    try save(rep, "\(name)-\(state)-\(Int(size.width))")
                }
                board[si] += [normal, on, off, held]
            }
        }
        try save(compose(board[0], columns: 4), "board-539")
        try save(compose(board[1], columns: 4), "board-260")
    }

    /// 09:46 after a 2-minute open: the 5-minute candle (21 % full) and the clock-hour
    /// candle (77 % full) just closed. Blink on before, just closed, and 4 s later.
    func testSnapshotsAtTheHandover() throws {
        var board: [NSBitmapImageRep] = []
        let handover = wed.at(hour: 9, minute: 46)
        for (minutes, name) in [(5, "2-then-5"), (60, "2-then-1-hour")] {
            for size in [Self.large, Self.small] {
                let (m, s) = model(minutes: minutes, open: 2)
                var u: TimeInterval = 1000
                _ = run(m, handover.addingTimeInterval(-4), 2, uptime: &u)
                XCTAssertEqual(m.candle?.minutes, 2)
                XCTAssertEqual(m.candleMoment, .closing)
                let before = try render(m, s, size, light: CandleLight(blink: 1, lit: 1, bold: true))
                _ = run(m, handover.addingTimeInterval(-1), 4, uptime: &u)
                XCTAssertEqual(m.candleMoment, .justClosed)
                XCTAssertEqual(m.candle?.minutes, minutes)
                XCTAssertEqual(m.candleClosedAt, handover)
                let held = try render(m, s, size)
                _ = run(m, handover.addingTimeInterval(6), 1, uptime: &u)
                XCTAssertEqual(m.candleMoment, .running)
                let later = try render(m, s, size)
                // The part-full candle keeps its own fill: far fewer lit pixels than the solid blink.
                XCTAssertLessThan(count(held, near: 0xFFEE52), count(before, near: 0xFFEE52) * 3 / 4, "\(name) \(size)")
                XCTAssertEqual(count(later, near: 0xFFEE52), 0)
                for (rep, state) in [(before, "blink-on"), (held, "just-closed"), (later, "4s-later")] {
                    try save(rep, "handover-\(name)-\(state)-\(Int(size.width))")
                }
                if size == Self.large { board += [before, held, later] }
            }
        }
        try save(compose(board, columns: 3), "handover-539")
    }

    /// A grid of renders on the designer's dark desk, 16 px apart.
    private func compose(_ reps: [NSBitmapImageRep], columns: Int) -> NSBitmapImageRep {
        let w = reps[0].pixelsWide, h = reps[0].pixelsHigh, gap = 16
        let rows = (reps.count + columns - 1) / columns
        let out = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: columns * (w + gap) + gap, pixelsHigh: rows * (h + gap) + gap,
                                   bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                   colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: out)
        NSColor(srgbRed: 0.04, green: 0.045, blue: 0.055, alpha: 1).setFill()
        NSRect(x: 0, y: 0, width: out.pixelsWide, height: out.pixelsHigh).fill()
        for (i, rep) in reps.enumerated() {
            let x = gap + (i % columns) * (w + gap), y = out.pixelsHigh - (gap + (i / columns + 1) * (h + gap)) + gap
            rep.draw(in: NSRect(x: x, y: y, width: w, height: h), from: .zero, operation: .sourceOver, fraction: 1,
                     respectFlipped: false, hints: nil)
        }
        NSGraphicsContext.restoreGraphicsState()
        return out
    }
}
