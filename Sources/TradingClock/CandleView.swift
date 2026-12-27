import AppKit
import SwiftUI
import TradingClockCore

/// The candle timer beside the clock: a candle as tall as a digit that fills from the
/// bottom as the current candle runs, with its timeframe and time left beside it.
/// Designer's SPEC (designer/work/2026-12-23-trading-clock-candle/opus) with fable's five
/// changes; the words are the writer's (23 Dec).
struct CandleBlock: View {
    let candle: LiveCandle
    let slot: ClockView.Layout.CandleSlot
    /// The digit size.
    let d: CGFloat
    /// The clock's phase, whose colour the candle takes (grey while the stock market is closed).
    let phase: SessionPhase
    /// LOCAL's time, for the stacked column.
    let localTime: String
    let simulating: Bool
    /// The model's `candleEpoch`: the fill doesn't animate across a change.
    var epoch: Int = 0
    /// The timeframes it can show today (`ClockView.Layout.fits`): with two, the text
    /// column keeps the wider one's width, so the row doesn't move when they change over.
    var fits: [Int] = []
    /// The model's `candleMoment`: running, closing (blinks), just closed (steady, lit) or
    /// resting. Worked out here from the candle alone when not given (previews, tests).
    var moment: CandleMoment? = nil
    /// The real time of the model's last tick, which the blink counts from.
    var tickedAt: Date = .distantPast
    /// When the ease back after a hold began (real time), on that tick only.
    var easeFrom: Date? = nil
    /// A fixed light instead of the live one: for snapshots of a blink on or off.
    var fixedLight: CandleLight? = nil

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        // Frames between ticks only while blinking or easing back (`CandleLight.animates`).
        CandleLightReader(moment: shownMoment, tickedAt: tickedAt, easeFrom: easeFrom, fixed: fixedLight) { light in
            content(light)
        }
        .padding(.leading, -0.05 * d)           // the row's 0.35 d spacing, less 0.05: 0.30 d after the digits or LOCAL
        .opacity(simulating ? 0.9 : 1)
    }

    private var shownMoment: CandleMoment {
        moment ?? CandleText.moment(candle, now: .distantPast, closedAt: nil)
    }

    /// Every part sits on the digits' baseline (`VerticalAlignment.digitBaseline`): the
    /// candle and the stacked column by their bottom edge, the LOCAL-style column by its
    /// centre, like LOCAL.
    @ViewBuilder
    private func content(_ light: CandleLight) -> some View {
        switch slot {
        case .stacked:
            // Candle and column share the digits' cap height and baseline (fable's change 1).
            HStack(alignment: .digitBaseline, spacing: 0.10 * d) {
                glyph(light).alignmentGuide(.digitBaseline) { $0[.bottom] }
                stackedColumn(light)
            }
        case .withText:
            HStack(alignment: .digitBaseline, spacing: 0.10 * d) {
                glyph(light).alignmentGuide(.digitBaseline) { $0[.bottom] }
                textColumn(light).centredOnDigits(d)
            }
        default:
            glyph(light).alignmentGuide(.digitBaseline) { $0[.bottom] }
        }
    }

    // MARK: The glyph

    private var look: CandleGlyph.Look {
        switch shownMoment {
        case .resting: return .resting
        case .running: return .running
        case .closing: return .closing
        case .justClosed: return .justClosed
        }
    }

    private func glyph(_ light: CandleLight) -> some View {
        CandleGlyph(fraction: candle.fraction, epoch: epoch, look: look, grey: phase == .closed,
                    ink: Theme.digits(for: phase), d: d, light: light, animates: !reduceMotion)
            .frame(height: DigitMetrics.capHeight(d))
            .accessibilityElement()
            .accessibilityLabel(accessibilityText)
    }

    /// "5-minute candle closes in 2:13", "1-hour candle closes in 52:30", "Candle timer resting".
    var accessibilityText: String {
        guard candle.isRunning else { return "Candle timer resting" }
        let name = candle.minutes == 60 ? "1-hour" : "\(candle.minutes)-minute"
        return "\(name) candle closes in \(CandleText.timeLeft(candle.secondsLeft))"
    }

    // MARK: The text

    private var timeText: String { candle.isRunning ? CandleText.timeLeft(candle.secondsLeft) : CandleText.resting }

    private var labelColor: Color {
        candle.isRunning ? Theme.secondary.opacity(0.7) : Theme.digits(for: .closed).opacity(0.9)
    }

    /// The time left: the session colour at 0.8 (grey while the stock market is closed),
    /// lit in the close colour while closing and just closed. Never blinks (SPEC A §2).
    private func timeColor(_ light: CandleLight) -> Color {
        guard candle.isRunning else { return Theme.secondary.opacity(0.7) }
        let normal = phase == .closed ? Ink(Theme.secondary) : Ink(Theme.digits(for: phase), 0.8)
        return normal.mix(Ink(Theme.candleClose), light.lit).color
    }

    private func timeWeight(_ light: CandleLight) -> Font.Weight { light.bold ? .semibold : .medium }

    /// LOCAL off: label over time, set like LOCAL (SPEC §1).
    private func textColumn(_ light: CandleLight) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(CandleText.label(candle.minutes))
                .font(.system(size: d * 0.13, weight: .semibold))
                .tracking(1)
                .foregroundStyle(labelColor)
            Text(timeText)
                .font(.system(size: d * 0.28, weight: timeWeight(light)).monospacedDigit())
                .foregroundStyle(timeColor(light))
        }
        .lineLimit(1)
        .frame(minWidth: columnWidth(.withText, otherwise: d * (candle.minutes <= 5 ? 0.59 : 0.76)), alignment: .leading)
        .accessibilityHidden(true)
    }

    /// The column's least width: `otherwise` (today's) with one timeframe; with two, the
    /// wider's measured width, the same whichever runs.
    private func columnWidth(_ slot: ClockView.Layout.CandleSlot, otherwise: CGFloat) -> CGFloat {
        guard fits.count > 1 else { return otherwise }
        return fits.map { CandleRowWidth.column(d, slot: slot, minutes: $0) }.max()!
    }

    /// LOCAL on: the candle's pair over LOCAL's, cap height to baseline, each text placed
    /// by its baseline (fable's change 1: labels 0.12 d, values 0.24 d, 0.05 d from a
    /// label's baseline to its value's cap).
    private func stackedColumn(_ light: CandleLight) -> some View {
        let capH = DigitMetrics.capHeight(d)
        let labelSize = d * 0.12, valueSize = d * 0.24
        let capL = DigitMetrics.capHeight(labelSize, weight: .semibold), capV = DigitMetrics.capHeight(valueSize)
        let pair = capL + 0.05 * d + capV
        let baselines = [capL, pair, capH - capV - 0.05 * d, capH]
        return ZStack(alignment: Alignment(horizontal: .leading, vertical: .digitBaseline)) {
            // Holds the column's minimum width; it has no height.
            Color.clear.frame(width: columnWidth(.stacked, otherwise: d * 0.70), height: 0).alignmentGuide(.digitBaseline) { $0[.bottom] }
            placed(Text(CandleText.label(candle.minutes)).font(.system(size: labelSize, weight: .semibold)).tracking(1)
                .foregroundStyle(labelColor), baseline: baselines[0], capH: capH)
            placed(Text(timeText).font(.system(size: valueSize, weight: timeWeight(light)).monospacedDigit())
                .foregroundStyle(timeColor(light)), baseline: baselines[1], capH: capH)
            placed(Text("LOCAL").font(.system(size: labelSize, weight: .semibold)).tracking(1)
                .foregroundStyle(Theme.secondary.opacity(0.7)), baseline: baselines[2], capH: capH)
            placed(Text(localTime).font(.system(size: valueSize, weight: .regular).monospacedDigit())
                .foregroundStyle(Theme.secondary), baseline: baselines[3], capH: capH)
        }
    }

    /// `text` with its baseline `baseline` points below the cap-height line, i.e.
    /// `capH - baseline` above the digits' baseline.
    private func placed(_ text: some View, baseline: CGFloat, capH: CGFloat) -> some View {
        text.lineLimit(1).fixedSize()
            .alignmentGuide(.digitBaseline) { $0[.firstTextBaseline] + (capH - baseline) }
    }
}

extension VerticalAlignment {
    private enum DigitBaseline: AlignmentID {
        static func defaultValue(in d: ViewDimensions) -> CGFloat { d[VerticalAlignment.center] }
    }
    /// The top row's alignment while the candle is on: the digits' baseline. (A hidden
    /// sizing text in the row made the window's stack shrink the digits, so the candle
    /// is placed by alignment instead.)
    static let digitBaseline = VerticalAlignment(DigitBaseline.self)
}

extension View {
    /// Centres a view on the digits' line, as the row's `.center` did for LOCAL: its
    /// centre sits where the digits' centre is, measured from their baseline.
    func centredOnDigits(_ d: CGFloat) -> some View {
        alignmentGuide(.digitBaseline) { $0[VerticalAlignment.center] + DigitMetrics.baselineBelowCentre(d) }
    }
}

enum DigitMetrics {
    /// The digits' font, as `ClockView` sets it.
    static func font(_ d: CGFloat) -> Font { .system(size: d, weight: .medium, design: .default).monospacedDigit() }

    /// The system font's cap height at `size`: SF's digits stand this tall.
    static func capHeight(_ size: CGFloat, weight: NSFont.Weight = .medium) -> CGFloat {
        NSFont.systemFont(ofSize: size, weight: weight).capHeight
    }

    /// How far the digits' baseline sits below the middle of their line:
    /// (ascender + descender) / 2, the descender being negative.
    static func baselineBelowCentre(_ d: CGFloat) -> CGFloat {
        let f = NSFont.systemFont(ofSize: d, weight: .medium)
        return (f.ascender + f.descender) / 2
    }
}

/// The top row's width with the candle on, from the fonts' own widths, and the largest
/// digit size that fits. (The designer's em shares, 0.24 / 1.20 / 1.38 / 0.55, came from
/// the HTML mock; SwiftUI's text runs 1–6 pt wider, and an overflow shrinks the digits.)
enum CandleRowWidth {
    /// Width of `text` at `size` points. Measured at the real size: below about 20 pt the
    /// system font uses its wider text design.
    private static func w(_ text: String, _ size: CGFloat, _ weight: NSFont.Weight, digits: Bool = true) -> CGFloat {
        let font = digits ? NSFont.monospacedDigitSystemFont(ofSize: size, weight: weight) : NSFont.systemFont(ofSize: size, weight: weight)
        return (text as NSString).size(withAttributes: [.font: font]).width
    }

    /// The row's width at digit size `d`, each text rounded up to a whole point as
    /// SwiftUI sizes it, and one point spare.
    static func row(_ d: CGFloat, seconds: Bool, local: Bool, slot: ClockView.Layout.CandleSlot, minutes: Int) -> CGFloat {
        let text = { (s: String, size: CGFloat, weight: NSFont.Weight) in ceil(w(s, size, weight)) }
        let tracked = { (s: String, size: CGFloat) in ceil(w(s, size, .semibold, digits: false) + CGFloat(s.count)) }
        var x = text(seconds ? "00:00:00" : "00:00", d, .medium) + 0.35 * d
        if local, slot != .stacked {
            x += max(tracked("LOCAL", 0.13 * d), text("00:00", 0.28 * d, .regular)) + 0.35 * d
        }
        let glyph = max(6, 0.18 * d)
        switch slot {
        case .off: break
        case .glyphOnly: x += -0.05 * d + glyph
        case .withText, .stacked: x += -0.05 * d + glyph + 0.10 * d + column(d, slot: slot, minutes: minutes)
        }
        return x + 1
    }

    /// The text column's width beside the candle, for `.withText` and `.stacked`.
    static func column(_ d: CGFloat, slot: ClockView.Layout.CandleSlot, minutes: Int) -> CGFloat {
        let text = { (s: String, size: CGFloat, weight: NSFont.Weight) in ceil(w(s, size, weight)) }
        let tracked = { (s: String, size: CGFloat) in ceil(w(s, size, .semibold, digits: false) + CGFloat(s.count)) }
        let time = minutes <= 5 ? "0:00" : "00:00"   // set semibold in the last seconds, the widest
        switch slot {
        case .withText:
            return max(d * (minutes <= 5 ? 0.59 : 0.76), tracked(CandleText.label(minutes), 0.13 * d), text(time, 0.28 * d, .semibold))
        case .stacked:
            return max(0.70 * d, tracked(CandleText.label(minutes), 0.12 * d), text(time, 0.24 * d, .semibold),
                       tracked("LOCAL", 0.12 * d), text("00:00", 0.24 * d, .regular))
        case .off, .glyphOnly:
            return 0
        }
    }

    /// The largest digit size (to 0.01 pt) whose row fits in `width`.
    static func largestDigit(fitting width: CGFloat, seconds: Bool, local: Bool, slot: ClockView.Layout.CandleSlot, minutes: Int) -> CGFloat {
        var lo: CGFloat = 1, hi: CGFloat = max(2, width)
        while hi - lo > 0.01 {
            let mid = (lo + hi) / 2
            if row(mid, seconds: seconds, local: local, slot: slot, minutes: minutes) <= width { lo = mid } else { hi = mid }
        }
        return lo
    }
}

/// Two wicks, a body, an empty tint, a fill from the bottom and an outline (SPEC §1, §3).
/// In its last seconds it blinks in the close colour; just closed it holds the lit
/// outline round its true fill (designer's SPEC A, 27 Dec, with fable's changes).
struct CandleGlyph: View {
    enum Look { case running, closing, justClosed, resting }

    let fraction: Double
    /// Changes at any discontinuity (a new candle, a timeframe change, a jump, a clock
    /// correction): the fill moves at once then, never draining on screen.
    let epoch: Int
    let look: Look
    /// Running while the stock market is closed (futures or all hours): solid grey.
    let grey: Bool
    let ink: Color
    let d: CGFloat
    /// How lit, and the blink while closing.
    var light: CandleLight = .normal
    let animates: Bool

    /// The glyph's colours in one frame.
    struct Inks: Equatable {
        let outline: Ink, fill: Ink, empty: Ink
        /// The close colour's glow on the outline, its opacity.
        let glow: Double
    }

    /// SPEC A §2: normal (running) mixed towards lit by `light.lit`. Lit is the blink's
    /// level while closing (`off + (on − off) × k`), and just closed, which the ease back
    /// also starts from: lit outline, wicks and empty tint, the fill as when running
    /// (fable's change 1).
    static func inks(look: Look, light: CandleLight, ink: Color, grey: Bool) -> Inks {
        let base = grey ? Theme.digits(for: .closed) : ink
        let normal = Inks(outline: Ink(base, grey ? 1 : 0.55), fill: Ink(base, grey ? 1 : 0.85), empty: Ink(base, 0.12), glow: 0)
        guard light.lit > 0 else { return normal }
        let l = Theme.candleClose
        let lit: Inks
        if look == .closing {
            let k = light.blink, level = 0.45 + 0.55 * k
            lit = Inks(outline: Ink(l, level), fill: Ink(l, level), empty: Ink(l, 0.10 + 0.12 * k), glow: 0.5 * k)
        } else {
            lit = Inks(outline: Ink(l), fill: normal.fill, empty: Ink(l, 0.22), glow: 0.5)
        }
        let t = light.lit
        return Inks(outline: normal.outline.mix(lit.outline, t), fill: normal.fill.mix(lit.fill, t),
                    empty: normal.empty.mix(lit.empty, t), glow: lit.glow * t)
    }

    var body: some View {
        let g = Geometry(d: d)
        ZStack(alignment: .top) {
            if look != .resting {
                Rectangle().fill(wickColor).frame(width: g.wick, height: g.inset)
                Rectangle().fill(wickColor).frame(width: g.wick, height: g.inset).offset(y: g.capH - g.inset)
            }
            bodyView(g).offset(y: g.inset)
        }
        .frame(width: g.width, height: g.capH, alignment: .top)
    }

    struct Geometry {
        let d: CGFloat
        var capH: CGFloat { DigitMetrics.capHeight(d) }
        var width: CGFloat { max(6, 0.18 * d) }
        var inset: CGFloat { 0.09 * d }
        var bodyH: CGFloat { capH - 2 * inset }
        var wick: CGFloat { max(1, 0.024 * d) }
        var radius: CGFloat { max(1, 0.025 * d) }
        var line: CGFloat { max(1, 0.02 * d) }
        /// Never fully empty while running (fable's change 2).
        func fillHeight(_ fraction: Double) -> CGFloat { min(bodyH, max(bodyH * fraction, max(2, 0.03 * d))) }
    }

    @ViewBuilder
    private func bodyView(_ g: Geometry) -> some View {
        let shape = RoundedRectangle(cornerRadius: g.radius, style: .continuous)
        if look == .resting {
            shape
                .strokeBorder(Theme.digits(for: .closed).opacity(0.9),
                              style: StrokeStyle(lineWidth: g.line, dash: [max(2, 0.035 * d), max(2, 0.025 * d)]))
                .frame(width: g.width, height: g.bodyH)
        } else {
            let h = g.fillHeight(fraction)
            let c = inks
            ZStack(alignment: .bottom) {
                shape.fill(c.empty.color)
                RoundedRectangle(cornerRadius: min(g.radius, h / 2), style: .continuous)
                    .fill(c.fill.color)
                    .frame(height: h)
                    .transaction(value: epoch) { $0.animation = nil }   // no animation across a discontinuity
                    .animation(animates ? .linear(duration: 1) : nil, value: fraction)
                shape
                    .strokeBorder(c.outline.color, lineWidth: g.line)
                    // Fable's quieter glow (0.08 d), so it doesn't reach the time left; none when 0.
                    .shadow(color: c.glow > 0 ? Theme.candleClose.opacity(c.glow) : .clear, radius: c.glow > 0 ? 0.08 * d : 0)
            }
            .frame(width: g.width, height: g.bodyH)
        }
    }

    private var inks: Inks { Self.inks(look: look, light: light, ink: ink, grey: grey) }
    private var wickColor: Color { inks.outline.color }
}

/// A straight-alpha sRGB colour that can be mixed, for the candle's fades.
struct Ink: Equatable {
    var r, g, b, a: Double

    init(_ c: Color, _ opacity: Double = 1) {
        let n = NSColor(c).usingColorSpace(.sRGB) ?? .white
        r = n.redComponent; g = n.greenComponent; b = n.blueComponent; a = n.alphaComponent * opacity
    }

    private init(r: Double, g: Double, b: Double, a: Double) { self.r = r; self.g = g; self.b = b; self.a = a }

    /// `self` at 0, `o` at 1.
    func mix(_ o: Ink, _ t: Double) -> Ink {
        guard t > 0 else { return self }
        guard t < 1 else { return o }
        return Ink(r: r + (o.r - r) * t, g: g + (o.g - g) * t, b: b + (o.b - b) * t, a: a + (o.a - a) * t)
    }

    var color: Color { Color(.sRGB, red: r, green: g, blue: b, opacity: a) }
}

#if DEBUG
/// Debug builds count the frames the candle's light is worked out for, so a test can
/// show the timer draws nothing between ticks outside its last and first seconds.
@MainActor enum CandleLightFrames { static var count = 0 }
#endif

/// Hands its content the candle's light for the frame. Between ticks it draws nothing
/// new unless the candle is blinking or easing back: the timeline is paused otherwise, so
/// the view is redrawn only by the model's tick, as before.
struct CandleLightReader<Content: View>: View {
    let moment: CandleMoment
    let tickedAt: Date
    let easeFrom: Date?
    var fixed: CandleLight? = nil
    @ViewBuilder let content: (CandleLight) -> Content

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        if let fixed {
            content(fixed)
        } else {
            TimelineView(.animation(minimumInterval: nil,
                                    paused: !CandleLight.animates(moment, easing: easeFrom != nil, reduceMotion: reduceMotion))) { ctx in
                content(light(at: ctx.date))
            }
        }
    }

    /// A paused timeline may hand an old date; one before the tick reads as "just ticked",
    /// which is right for both the blink (on) and the ease (lit).
    func light(at date: Date) -> CandleLight {
        #if DEBUG
        CandleLightFrames.count += 1
        #endif
        return CandleLight.at(moment, sinceTick: date.timeIntervalSince(tickedAt),
                       sinceEase: easeFrom.map { date.timeIntervalSince($0) }, reduceMotion: reduceMotion)
    }
}
