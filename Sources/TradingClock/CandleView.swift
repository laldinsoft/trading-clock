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
    /// Bumped by the model at each natural new candle.
    let turns: Int
    /// The model's `candleEpoch`: the fill doesn't animate across a change.
    var epoch: Int = 0
    /// The timeframes it can show today (`ClockView.Layout.fits`): with two, the text
    /// column keeps the wider one's width, so the row doesn't move when they change over.
    var fits: [Int] = []

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var glowing = false

    var body: some View {
        content
            .padding(.leading, -0.05 * d)           // the row's 0.35 d spacing, less 0.05: 0.30 d after the digits or LOCAL
            .opacity(simulating ? 0.9 : 1)
            .onChange(of: turns) {
                guard !reduceMotion else { return }
                glowing = true
                DispatchQueue.main.async { withAnimation(.easeOut(duration: 0.6)) { glowing = false } }
            }
    }

    /// Every part sits on the digits' baseline (`VerticalAlignment.digitBaseline`): the
    /// candle and the stacked column by their bottom edge, the LOCAL-style column by its
    /// centre, like LOCAL.
    @ViewBuilder
    private var content: some View {
        switch slot {
        case .stacked:
            // Candle and column share the digits' cap height and baseline (fable's change 1).
            HStack(alignment: .digitBaseline, spacing: 0.10 * d) {
                glyph.alignmentGuide(.digitBaseline) { $0[.bottom] }
                stackedColumn
            }
        case .withText:
            HStack(alignment: .digitBaseline, spacing: 0.10 * d) {
                glyph.alignmentGuide(.digitBaseline) { $0[.bottom] }
                textColumn.centredOnDigits(d)
            }
        default:
            glyph.alignmentGuide(.digitBaseline) { $0[.bottom] }
        }
    }

    // MARK: The glyph

    private var look: CandleGlyph.Look {
        guard candle.isRunning else { return .resting }
        return CandleText.isLastSeconds(candle) ? .lastSeconds : .running
    }

    private var glyph: some View {
        CandleGlyph(fraction: candle.fraction, epoch: epoch, look: look, grey: phase == .closed,
                    ink: Theme.digits(for: phase), d: d, glowing: glowing, animates: !reduceMotion)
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

    private var timeColor: Color {
        guard candle.isRunning else { return Theme.secondary.opacity(0.7) }
        let last = look == .lastSeconds
        if phase == .closed { return Theme.secondary }
        return Theme.digits(for: phase).opacity(last ? 1 : 0.8)
    }

    private var timeWeight: Font.Weight { look == .lastSeconds ? .semibold : .medium }

    /// LOCAL off: label over time, set like LOCAL (SPEC §1).
    private var textColumn: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(CandleText.label(candle.minutes))
                .font(.system(size: d * 0.13, weight: .semibold))
                .tracking(1)
                .foregroundStyle(labelColor)
            Text(timeText)
                .font(.system(size: d * 0.28, weight: timeWeight).monospacedDigit())
                .foregroundStyle(timeColor)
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
    private var stackedColumn: some View {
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
            placed(Text(timeText).font(.system(size: valueSize, weight: timeWeight).monospacedDigit())
                .foregroundStyle(timeColor), baseline: baselines[1], capH: capH)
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
struct CandleGlyph: View {
    enum Look { case running, lastSeconds, resting }

    let fraction: Double
    /// Changes at any discontinuity (a new candle, a timeframe change, a jump, a clock
    /// correction): the fill moves at once then, never draining on screen.
    let epoch: Int
    let look: Look
    /// Running while the stock market is closed (futures or all hours): solid grey.
    let grey: Bool
    let ink: Color
    let d: CGFloat
    let glowing: Bool
    let animates: Bool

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
            ZStack(alignment: .bottom) {
                shape.fill(emptyColor)
                RoundedRectangle(cornerRadius: min(g.radius, h / 2), style: .continuous)
                    .fill(fillColor)
                    .frame(height: h)
                    .transaction(value: epoch) { $0.animation = nil }   // no animation across a discontinuity
                    .animation(animates ? .linear(duration: 1) : nil, value: fraction)
                shape
                    .strokeBorder(outlineColor, lineWidth: g.line)
                    .shadow(color: ink.opacity(glowing ? 0.6 : 0), radius: 0.08 * d)
                    .animation(glowing ? nil : .easeOut(duration: 0.6), value: glowing)
            }
            .frame(width: g.width, height: g.bodyH)
        }
    }

    private var greyInk: Color { Theme.digits(for: .closed) }
    private var fillColor: Color { grey ? greyInk : ink.opacity(0.85) }
    private var emptyColor: Color { (grey ? greyInk : ink).opacity(look == .lastSeconds ? 0.22 : 0.12) }
    private var outlineColor: Color { grey ? greyInk : ink.opacity(look == .lastSeconds ? 1 : 0.55) }
    private var wickColor: Color { outlineColor }
}
