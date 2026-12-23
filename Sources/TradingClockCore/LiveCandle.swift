import Foundation

// MARK: The live candle

/// Where hourly candles start. Every shorter timeframe (1–30 minutes) divides half an
/// hour, and every session boundary is on the hour or the half hour, so those candles
/// are the same either way; only the hour differs.
public enum HourlyAlignment: String, CaseIterable, Sendable {
    /// From each session's start: 09:30, 10:30 … 15:30 in regular hours (the last one
    /// half an hour long), and from 04:00, 16:00 and 21:00 outside them. Charts that show
    /// regular hours only draw these.
    case sessionOpen
    /// On the clock hour all day: 09:00 … 10:00 … Charts that show extended hours draw
    /// these, so one candle runs from 09:00 across the 09:30 open to 10:00.
    case clockHour
}

/// The candle running now, worked out from the time alone: nothing is counted from
/// when the clock started, so it can't drift from the charts, and a wake from sleep or
/// a simulation jump shows the right candle on the next tick.
public struct LiveCandle: Equatable, Sendable {
    public enum State: Equatable, Sendable {
        /// A candle is running.
        case running
        /// The US market is closed (the evening pause, the weekend, a holiday) and the
        /// clock-aligned option is off: no candle. `resumes` is when the next session
        /// opens and candles start again.
        case resting(resumes: Date?)
    }

    public let state: State
    /// The timeframe, in minutes.
    public let minutes: Int
    /// The running candle's start and end; both nil while resting. The end is where the
    /// candle closes: a full timeframe after its start, or sooner where a session ends.
    public let start: Date?
    public let end: Date?
    /// The session the candle belongs to: `.closed` for a clock-aligned candle while the
    /// market is closed. For an hourly candle across the 09:30 open (`.clockHour`), the
    /// session at its start (pre-market).
    public let phase: SessionPhase
    /// How much of the candle has passed, 0 at its start to just under 1 at its end.
    public let fraction: Double
    /// Seconds until it closes, more than 0 and at most the candle's length.
    public let secondsLeft: TimeInterval

    public var isRunning: Bool { state == .running }
    /// Shorter than the timeframe: cut short by a session boundary (an hourly candle
    /// from 15:30 to 16:00, say).
    public var isShort: Bool {
        guard let start, let end else { return false }
        return end.timeIntervalSince(start) < Double(minutes) * 60
    }
}

public enum CandleClock {
    /// The candle at `now`.
    ///
    /// Candles follow the four sessions of a trading day as the clock knows them:
    /// overnight 21:00–04:00 (from 7 December 2026), pre-market 04:00–09:30, regular
    /// 09:30–16:00 (13:00 on an early close), after-hours to 20:00 (17:00 on an early
    /// close). Each session's candles count from its start, in New York time, so no
    /// candle runs across a session boundary; the last of a session ends at the boundary.
    /// The one exception is `HourlyAlignment.clockHour`, where hourly candles keep to the
    /// clock hour and the 09:00 candle runs on across the 09:30 open.
    ///
    /// While the market is closed the result is `.resting`, unless `whileClosed` is on:
    /// then candles keep running on the clock (5-minute candles at :00, :05 …, hourly on
    /// the hour) until the next session starts.
    public static func candle(at now: Date, calendar: NYSECalendar, minutes: Int,
                              hourly: HourlyAlignment = .sessionOpen, whileClosed: Bool = false) -> LiveCandle {
        let minutes = Candle.choices.contains(minutes) ? minutes : 5
        let step = Double(minutes) * 60
        if let s = calendar.tradingSession(at: now), let span = span(of: s, at: now, minutes: minutes, hourly: hourly) {
            return running(now: now, minutes: minutes, step: step, span: span)
        }
        let resumes = nextSessionStart(after: now, calendar: calendar)
        guard whileClosed else {
            return LiveCandle(state: .resting(resumes: resumes), minutes: minutes, start: nil, end: nil,
                              phase: .closed, fraction: 0, secondsLeft: 0)
        }
        // Closed: on the clock, up to the next session's start (always on the hour).
        let closedSpan = Span(start: .distantPast, end: resumes ?? .distantFuture, anchor: hourAnchor(now), phase: .closed)
        return running(now: now, minutes: minutes, step: step, span: closedSpan)
    }

    /// A stretch of time whose candles count from `anchor` and are cut at `start` and `end`.
    struct Span {
        let start: Date, end: Date, anchor: Date
        let phase: SessionPhase
    }

    /// The session holding `now` in `s`, with the anchor its candles count from.
    static func span(of s: SessionTimes, at now: Date, minutes: Int, hourly: HourlyAlignment) -> Span? {
        var parts: [(Date, Date, SessionPhase)] = []
        if let o = s.overnightOpen { parts.append((o, s.preMarketOpen, .overnight)) }
        parts += [(s.preMarketOpen, s.open, .preMarket), (s.open, s.close, .regular), (s.close, s.afterHoursClose, .afterHours)]
        guard let i = parts.firstIndex(where: { now >= $0.0 && now < $0.1 }) else { return nil }
        let (start, end, phase) = parts[i]
        guard minutes == 60, hourly == .clockHour else {
            return Span(start: start, end: end, anchor: start, phase: phase)
        }
        // On the clock hour: the pre-market and regular sessions are one run, so the
        // 09:00 candle crosses the open. Every other boundary is on the hour already.
        let anchor = hourAnchor(now)
        switch phase {
        case .preMarket, .regular:
            let candleStart = anchor
            let isCrossing = candleStart < s.open && candleStart.addingTimeInterval(3600) > s.open
            if isCrossing { return Span(start: s.preMarketOpen, end: s.close, anchor: anchor, phase: .preMarket) }
            return Span(start: start, end: end, anchor: anchor, phase: phase)
        default:
            return Span(start: start, end: end, anchor: anchor, phase: phase)
        }
    }

    static func running(now: Date, minutes: Int, step: TimeInterval, span: Span) -> LiveCandle {
        let k = floor(now.timeIntervalSince(span.anchor) / step)
        let start = max(span.anchor.addingTimeInterval(k * step), span.start)
        let end = min(span.anchor.addingTimeInterval((k + 1) * step), span.end)
        let length = end.timeIntervalSince(start)
        let done = now.timeIntervalSince(start)
        return LiveCandle(state: .running, minutes: minutes, start: start, end: end, phase: span.phase,
                          fraction: length > 0 ? min(max(done / length, 0), 1) : 0,
                          secondsLeft: end.timeIntervalSince(now))
    }

    /// The start of the clock hour holding `date`. New York is a whole number of hours
    /// from UTC in both winter and summer, so this is the epoch's hour grid, and the
    /// hours either side of a DST change are real hours.
    static func hourAnchor(_ date: Date) -> Date {
        Date(timeIntervalSince1970: floor(date.timeIntervalSince1970 / 3600) * 3600)
    }

    /// When the next session starts after `date` (21:00 for an overnight session, 04:00
    /// before 7 December 2026).
    public static func nextSessionStart(after date: Date, calendar: NYSECalendar) -> Date? {
        var day = Day(date)
        for _ in 0..<31 {
            if let s = calendar.session(on: day), s.start > date { return s.start }
            day = day.adding(days: 1)
        }
        return nil
    }
}
