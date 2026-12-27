import SwiftUI
import TradingClockCore

/// The row under the clock when the opening-range bar isn't showing: the line (lead and
/// notice) and the London and Tokyo chips, drawn by the first rung of the designer's
/// ladder that fits (`SessionLine.rungs`). Nothing on the row scales; only the rung
/// changes. Spec: designer/work/2026-12-02-trading-clock-session-line (opus SPEC §2,
/// with fable's changes).
struct SessionRow: View {
    let line: SessionLine
    let phase: SessionPhase
    let chips: [WorldChip]
    let layout: ClockView.Layout
    /// The simulation badge: the long form ("SIM 0:25") first, then the short ("SIM").
    let badge: SimulationBadge?
    /// When the lead is the candle's time left (`SessionLine.isCandleCountdown`), how lit
    /// it is: 0 in the secondary colour, 1 in the close colour.
    var candleLit: Double = 0

    /// One candidate row: a rung, with or without the long badge.
    struct Candidate: Equatable {
        let rung: SessionLine.Rung
        let badge: String?
    }

    /// The order the row tries. With a badge: every rung up to 10 beside the long badge,
    /// then the whole ladder again beside the short one, rung 11 last.
    var candidates: [Candidate] {
        let rungs = line.rungs(hasChips: !chips.isEmpty)
        guard let badge else { return rungs.map { Candidate(rung: $0, badge: nil) } }
        if badge.long == badge.short { return rungs.map { Candidate(rung: $0, badge: badge.short) } }
        return rungs.filter { !$0.cuts }.map { Candidate(rung: $0, badge: badge.long) }
            + rungs.map { Candidate(rung: $0, badge: badge.short) }
    }

    var body: some View {
        ViewThatFits(in: .horizontal) {
            ForEach(Array(candidates.enumerated()), id: \.offset) { _, c in
                row(c)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(line.text)
    }

    /// One candidate, drawn. Every part but the cut rung reports its full width, so the
    /// ladder can tell whether it fits.
    @ViewBuilder
    func row(_ c: Candidate) -> some View {
        HStack(spacing: 0) {
            if let b = c.badge {
                SimulationBadge.View(text: b, size: layout.chipSize)
                Spacer().frame(width: layout.info * 0.35)
            }
            if c.rung.cuts {
                cutLine
            } else {
                lineText(c.rung).fixedSize()
            }
            if c.rung.chips != .none {
                Spacer(minLength: layout.rowGap)
                chipRow(c.rung.chips).fixedSize()
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    // MARK: The line

    private var leadFont: Font {
        line.leadIsPhaseWord
            ? .system(size: layout.statusSize, weight: .semibold)
            : .system(size: layout.countdownSize, weight: .medium).monospacedDigit()
    }

    /// The phase word keeps its phase colour, raised where it was too dim (fable's change 3).
    static func phaseColor(_ phase: SessionPhase) -> Color {
        switch phase {
        case .regular: return Theme.digits(for: .regular).opacity(0.55)
        case .overnight, .preMarket, .afterHours: return Theme.digits(for: phase).opacity(0.70)  // overnight 4.81:1
        case .closed: return Theme.digits(for: .closed)
        }
    }

    private var leadText: Text {
        if line.leadIsPhaseWord {
            return Text(line.lead).foregroundStyle(Self.phaseColor(phase)).tracking(layout.info * 0.04)
        }
        if line.isCandleCountdown, candleLit > 0 {
            return Text(line.lead).foregroundStyle(Ink(Theme.secondary).mix(Ink(Theme.candleClose), candleLit).color)
        }
        return Text(line.lead).foregroundStyle(Theme.secondary)
    }

    /// Lead and notice in the lead's font; the notice always in the secondary colour.
    private func lineText(_ r: SessionLine.Rung) -> some View {
        let notice = r.noticeForm.flatMap { line.notice?.forms[$0] }
        var t: Text
        switch (r.showsLead, notice) {
        case (true, let n?): t = leadText + Text(" · \(n)").foregroundStyle(Theme.secondary)
        case (true, nil): t = leadText
        case (false, let n?): t = Text(n).foregroundStyle(Theme.secondary)
        case (false, nil): t = Text("")
        }
        return t.font(leadFont).lineLimit(1)
    }

    /// Rung 11: an alert's label cut at its tail with its " in 3:00" kept whole; any other
    /// lead cut at its tail as a last resort.
    @ViewBuilder
    private var cutLine: some View {
        if let label = line.alertLabel, let suffix = line.alertSuffix {
            HStack(spacing: 0) {
                Text(label).foregroundStyle(Theme.secondary).font(leadFont).lineLimit(1).truncationMode(.tail)
                Text(suffix).foregroundStyle(Theme.secondary).font(leadFont).lineLimit(1).fixedSize()
            }
        } else {
            leadText.font(leadFont).lineLimit(1).truncationMode(.tail)
        }
    }

    // MARK: Chips

    private func chipRow(_ form: SessionLine.Rung.Chips) -> some View {
        HStack(spacing: layout.info * 0.25) {
            ForEach(chips) { chip in MarketChip(chip: chip, size: layout.chipSize, form: form) }
        }
    }
}

/// "SIM 0:25" while a simulation counts down to real time, "SIM" in a tour or where
/// there is no room: chip geometry, dark ink on the simulation red.
struct SimulationBadge: Equatable {
    let long: String
    let short: String

    static let red = Color(hex: 0xE06060)

    init(secondsLeft: Int?) {
        long = secondsLeft.map { "SIM \(Countdown.format(Double($0)))" } ?? "SIM"
        short = "SIM"
    }

    struct View: SwiftUI.View {
        let text: String
        let size: CGFloat
        var body: some SwiftUI.View {
            Text(text)
                .font(.system(size: size, weight: .bold).monospacedDigit())
                .foregroundStyle(Theme.background)
                .lineLimit(1)
                .fixedSize()
                .padding(.horizontal, size * 0.5)
                .padding(.vertical, size * 0.25)
                .background(SimulationBadge.red, in: Capsule())
        }
    }
}
