import SwiftUI
import TradingClockCore

/// The whole window: big New York time, tiny local time beside it, and one info line
/// underneath that is either the countdown to the next boundary or the opening-range bar.
struct ClockView: View {
    @Bindable var model: ClockModel
    @Bindable var settings: AppSettings
    /// A fixed candle light instead of the live one: for snapshots of a blink on or off.
    var fixedLight: CandleLight? = nil

    var body: some View {
        GeometryReader { geo in
            let layout = Layout(size: geo.size, showInfo: settings.showInfoLine, showLocal: settings.showLocalTime, showSeconds: settings.showSeconds,
                                candle: model.candle != nil, candleMinutes: model.candle?.minutes ?? settings.candleMinutes,
                                fits: settings.candleTimeframes)
            VStack(spacing: layout.gap) {
                // With the candle off, the row is 0.5.0's, centred; with it on, everything sits
                // on the digits' baseline and LOCAL keeps its centre.
                HStack(alignment: layout.candle == .off ? .center : .digitBaseline, spacing: layout.digit * 0.35) {
                    Text(model.timeText)
                        .font(.system(size: layout.digit, weight: .medium, design: .default).monospacedDigit())
                        .foregroundStyle(digitColor)
                        .lineLimit(1)
                        .minimumScaleFactor(0.3)
                        .shadow(color: flashColor.opacity(model.justFired == nil ? 0 : 0.9), radius: layout.digit * 0.25)
                        .animation(.easeOut(duration: 0.6), value: model.justFired)
                        .alignmentGuide(.digitBaseline) { $0[.firstTextBaseline] }
                    // With the candle stacked, LOCAL moves into the candle's column.
                    if settings.showLocalTime, layout.candle != .stacked { localTime(layout).centredOnDigits(layout.digit) }
                    if let candle = model.candle, layout.candle != .off {
                        CandleBlock(candle: candle, slot: layout.candle, d: layout.digit, phase: model.phase,
                                    localTime: model.localTimeText, simulating: model.isSimulating, epoch: model.candleEpoch,
                                    fits: layout.fits, moment: model.candleMoment, tickedAt: model.candleTickedAt,
                                    easeFrom: model.candleEaseFrom, fixedLight: fixedLight)
                    }
                }
                if settings.showInfoLine {
                    infoLine(layout)
                        .frame(height: layout.info)
                }
            }
            .offset(y: -layout.lift)
            .padding(.horizontal, layout.padding)
            .frame(width: geo.size.width, height: geo.size.height)
        }
        .background(Theme.background.opacity(settings.opacity))
        .overlay {
            // Hard to miss: a red frame round the whole clock. The badge is on the row.
            if showsSimulation {
                RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(SimulationBadge.red, lineWidth: 2)
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
    }

    private var showsSimulation: Bool { model.isSimulating && !model.hidesSimulationBadge }
    /// On the session row (or before the range bar); with the row turned off, the frame alone.
    private var badge: SimulationBadge? { showsSimulation ? SimulationBadge(secondsLeft: model.simulationSecondsLeft) : nil }

    private var digitColor: Color {
        model.isSimulating ? Theme.digits(for: model.phase).opacity(0.9) : Theme.digits(for: model.phase)
    }

    private var flashColor: Color { model.justFired.map(Theme.event) ?? .clear }

    private func localTime(_ layout: Layout) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            // Below the row floor the label would be about 3 pt; the small grey time reads
            // as local without it (fable's change 2).
            if !layout.floored {
                Text("LOCAL")
                    .font(.system(size: layout.digit * 0.13, weight: .semibold))
                    .tracking(1)
                    .foregroundStyle(Theme.secondary.opacity(0.7))
            }
            Text(model.localTimeText)
                .font(.system(size: layout.digit * 0.28, weight: .regular).monospacedDigit())
                .foregroundStyle(Theme.secondary)
        }
        .lineLimit(1)
        .minimumScaleFactor(0.3)
    }

    @ViewBuilder
    private func infoLine(_ layout: Layout) -> some View {
        if let range = model.range {
            // A simulation's badge sits before the bar; the bar takes the rest (fable's change 5).
            HStack(spacing: 0) {
                if let badge {
                    SimulationBadge.View(text: layout.floored ? badge.short : badge.long, size: layout.chipSize)
                    Spacer().frame(width: layout.info * 0.35)
                }
                RangeBar(progress: range, height: layout.info)
            }
        } else {
            // On a panel too small for the time beside the candle, the line carries it.
            let line = layout.candle == .glyphOnly ? (model.candleLine ?? model.line) : model.line
            if line.isCandleCountdown {
                // The candle's time left on the line lights with the candle (SPEC A §3); steady.
                CandleLightReader(moment: model.candleMoment, tickedAt: model.candleTickedAt, easeFrom: model.candleEaseFrom,
                                  fixed: fixedLight) { light in
                    SessionRow(line: line, phase: model.phase, chips: model.worldChips, layout: layout, badge: badge,
                               candleLit: light.lit)
                }
            } else {
                SessionRow(line: line, phase: model.phase, chips: model.worldChips, layout: layout, badge: badge)
            }
        }
    }

    /// Font and row sizes derived from the window so the clock fills whatever size it is given.
    /// Below about 300 pt wide the row would be too small to read, so it has floors: the row
    /// 15 pt, its text 10 pt, chip text 9 pt; the digits give up the height (designer's
    /// spec §1, with fable's change 1 tucking the row up and keeping 3 pt under it).
    struct Layout {
        let digit: CGFloat, info: CGFloat, gap: CGFloat, padding: CGFloat
        /// How far the whole stack moves up so the row clears the bottom edge.
        let lift: CGFloat
        /// The row floor is in force.
        let floored: Bool
        /// Where the live candle goes, if it is on.
        let candle: CandleSlot
        /// Every timeframe the candle can show today; the row is sized for the widest, so
        /// the digits neither shrink nor move when the open's timeframe starts or ends.
        /// Empty or one entry: sized for the candle's own, as before.
        let fits: [Int]

        /// The phase word, the countdown lead and the chips; the gap between line and chips.
        var statusSize: CGFloat { max(10, info * 0.58) }
        var countdownSize: CGFloat { max(10, info * 0.62) }
        var chipSize: CGFloat { max(9, info * 0.40) }
        var rowGap: CGFloat { max(8, info * 0.5) }

        /// The live candle's place in the top row (designer's SPEC §1, with fable's change 1).
        enum CandleSlot: Equatable {
            case off
            /// LOCAL on: candle, then one column with the candle's pair over LOCAL's.
            case stacked
            /// LOCAL off: candle, then its label over the time left.
            case withText
            /// Too small for the text: the candle alone; the time left goes on the row.
            case glyphOnly

        }

        init(size: CGSize, showInfo: Bool, showLocal: Bool, showSeconds: Bool, candle: Bool = false, candleMinutes: Int = 5,
             fits: [Int] = []) {
            // The candle's own timeframe, and with the open's on, the other one too.
            let all = fits.count > 1 ? Array(Set(fits + [candleMinutes])).sorted() : [candleMinutes]
            guard candle else {
                self.init(size: size, showInfo: showInfo, showLocal: showLocal, showSeconds: showSeconds, slot: .off, minutes: all)
                return
            }
            // With the text first; the candle alone when the row is floored, or (row off)
            // when the text would be under 10 pt.
            let first: CandleSlot = showLocal ? .stacked : .withText
            let try1 = Layout(size: size, showInfo: showInfo, showLocal: showLocal, showSeconds: showSeconds, slot: first, minutes: all)
            let textSize = try1.digit * (first == .stacked ? 0.24 : 0.28)
            if (showInfo && try1.floored) || (!showInfo && textSize < 10) {
                self.init(size: size, showInfo: showInfo, showLocal: showLocal, showSeconds: showSeconds, slot: .glyphOnly, minutes: all)
            } else {
                self = try1
            }
        }

        private init(size: CGSize, showInfo: Bool, showLocal: Bool, showSeconds: Bool, slot: CandleSlot, minutes all: [Int]) {
            let infoShare: CGFloat = showInfo ? 0.32 : 0
            let byHeight = size.height * 0.92 / (1.05 + infoShare)
            let byWidth: CGFloat
            if slot == .off {
                // Width in ems the time needs: eight monospaced glyphs (six digits + two colons) and the local block.
                let ems: CGFloat = (showSeconds ? 4.1 : 2.6) + (showLocal ? 1.1 : 0)
                byWidth = (size.width - 24) / ems
            } else {
                // With the candle the row is measured from the fonts: the ems above run a
                // little short of SwiftUI's widths, and an overflow makes it shrink the digits.
                // The widest of the timeframes it can show gives the smallest digits.
                byWidth = all.map {
                    CandleRowWidth.largestDigit(fitting: size.width - 24, seconds: showSeconds, local: showLocal, slot: slot, minutes: $0)
                }.min()!
            }
            var d = max(12, min(byHeight, byWidth))
            var i = showInfo ? d * 0.28 : 0
            var g = showInfo ? d * 0.02 : 0
            var up: CGFloat = 0
            let fl = showInfo && i < 15
            if fl {
                let tuck = min(3, 15 - i)                              // how far the row moves up under the digits
                d = max(12, min(byWidth, (size.height - 15) / 1.21))   // SF's 1.19 line plus the 0.02 gap
                i = 15
                g = d * 0.02 - tuck
                let spare = (size.height - (d * 1.19 + g + i)) / 2     // margin under the row when centred
                up = max(0, 3 - spare)                                 // keep 3 pt under the row
            }
            digit = d; info = i; gap = g; lift = up; floored = fl; candle = slot
            fits = all.count > 1 ? all : []
            padding = 12
        }
    }
}

/// "● LDN closes 11:30 · 3h 15m". A filled dot when open, a ring at Tokyo's lunch,
/// and the whole chip faded when closed. Narrower forms drop the countdown ("● LDN
/// closes 11:30"), then the label ("● LDN").
struct MarketChip: View {
    let chip: WorldChip
    let size: CGFloat
    let form: SessionLine.Rung.Chips

    private var showsCountdown: Bool { form == .full }
    private var showsLabel: Bool { form == .full || form == .label }

    var body: some View {
        let color = Theme.market(chip.id)
        let open = chip.state == .open
        HStack(spacing: size * 0.4) {
            Group {
                if chip.state == .lunch {
                    Circle().strokeBorder(color, lineWidth: max(1, size * 0.12))
                } else {
                    Circle().fill(open ? color : Theme.digits(for: .closed))
                }
            }
            .frame(width: size * 0.5, height: size * 0.5)
            Text(chip.id).fontWeight(.bold).tracking(size * 0.08)
            + Text(showsLabel ? " \(chip.label)" : "")
            + Text(showsCountdown && chip.countdown != nil ? " · \(chip.countdown!)" : "")
        }
        .font(.system(size: size, weight: .medium).monospacedDigit())
        .foregroundStyle(open ? Color(hex: 0xF4F2EC) : Theme.secondary)
        .lineLimit(1)
        .padding(.horizontal, size * 0.65)
        .padding(.vertical, size * 0.25)
        .background(open ? color.opacity(0.14) : Color.white.opacity(0.03), in: Capsule())
        .opacity(chip.state == .closed ? 0.85 : 1)  // was 0.6: 2.90 → 4.47 contrast (fable's change 3)
    }
}

/// Four segments, 5 / 10 / 15 / 30 minutes wide in proportion, each with its own colour.
/// The sweep fills left to right; the active segment carries its countdown.
struct RangeBar: View {
    let progress: RangeProgress
    let height: CGFloat

    var body: some View {
        let barH = max(4, height * 0.28)
        let labelSize = height * 0.5
        VStack(spacing: height * 0.1) {
            GeometryReader { geo in
                let w = geo.size.width
                ZStack(alignment: .leading) {
                    // Track, split into the four stage segments.
                    HStack(spacing: 2) {
                        ForEach(Array(progress.stages.enumerated()), id: \.element.id) { i, stage in
                            let span = progress.span(of: i)
                            Capsule()
                                .fill(Theme.stage(stage).opacity(i == progress.activeIndex ? 0.28 : 0.14))
                                .frame(width: max(0, w * (span.end - span.start) - 2))
                        }
                    }
                    // Fill.
                    ForEach(Array(progress.stages.enumerated()), id: \.element.id) { i, stage in
                        let span = progress.span(of: i)
                        let filled = min(max(progress.fraction, span.start), span.end) - span.start
                        if filled > 0 {
                            Capsule()
                                .fill(Theme.stage(stage))
                                .frame(width: max(0, w * filled - (filled >= span.end - span.start ? 2 : 0)))
                                .offset(x: w * span.start)
                        }
                    }
                }
                .frame(height: barH)
                .animation(.linear(duration: 1), value: progress.fraction)
            }
            .frame(height: barH)

            // Labels under each segment's right edge; the active one shows the countdown.
            GeometryReader { geo in
                let w = geo.size.width
                ZStack(alignment: .topLeading) {
                    ForEach(Array(progress.stages.enumerated()), id: \.element.id) { i, stage in
                        let span = progress.span(of: i)
                        let isActive = i == progress.activeIndex
                        let done = i < progress.activeIndex
                        let width = w * (span.end - span.start)
                        Text(isActive ? "\(stage.label) in \(Countdown.format(Double(progress.secondsToStageEnd)))" : stage.label)
                            .font(.system(size: labelSize, weight: isActive || stage.isPrimary ? .semibold : .regular).monospacedDigit())
                            .foregroundStyle(Theme.stage(stage).opacity(done ? 0.45 : isActive ? 1 : 0.75))
                            .lineLimit(1)
                            .minimumScaleFactor(0.5)
                            .frame(width: max(0, width), alignment: isActive ? .center : .trailing)
                            .offset(x: w * span.start)
                    }
                }
            }
            .frame(height: labelSize * 1.2)
        }
    }
}
