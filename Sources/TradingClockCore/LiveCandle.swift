import Foundation

// MARK: The live candle

/// Where hourly candles start. Every shorter timeframe (1–30 minutes) divides half an
/// hour, and every session boundary is on the hour or the half hour, so those candles
/// are the same either way; only the hour differs.
public enum HourlyAlignment: String, CaseIterable, Sendable {
    /// On the clock hour all day: 09:00, 10:00 … Charts with extended hours, and futures
    /// charts, draw these, so one candle runs from 09:00 across the 09:30 open to 10:00.
    /// The default.
    case clockHour
    /// From each stock session's start: 09:30, 10:30 … 15:30 in regular hours (the last
    /// one half an hour long), and from 04:00, 16:00 and 21:00 outside them. Charts that
    /// show regular hours only draw these.
    case sessionOpen
}

/// When the candle runs, outside the US stock sessions.
public enum CandleHours: String, CaseIterable, Sendable {
    /// With the US stock sessions only (overnight, pre-market, regular, after-hours);
    /// resting in between.
    case stocks
    /// Also while CME equity index futures trade (`FuturesHours`): on a normal week,
    /// without a gap from Sunday 18:00 to Friday 20:00.
    case stocksAndFutures
    /// All the time: clock-aligned candles whenever neither market trades.
    case always

    public var includesFutures: Bool { self != .stocks }
}

/// The candle running now, worked out from the time alone: nothing is counted from
/// when the clock started, so it can't drift from the charts, and a wake from sleep or
/// a simulation jump shows the right candle on the next tick.
public struct LiveCandle: Equatable, Sendable {
    public enum State: Equatable, Sendable {
        /// A candle is running.
        case running
        /// Nothing chosen trades now: no candle. `resumes` is when a candle starts again
        /// (the next stock session, or the futures reopening when they are included).
        case resting(resumes: Date?)
    }

    /// Whose hours the running candle follows.
    public enum Market: Equatable, Sendable {
        /// A US stock session (`phase` says which).
        case stocks
        /// CME equity index futures, while the stock market is closed.
        case futures
        /// Neither market trades (`CandleHours.always`).
        case clock
    }

    public let state: State
    /// The timeframe, in minutes.
    public let minutes: Int
    /// The running candle's start and end; both nil while resting. The end is where the
    /// candle closes: a full timeframe after its start, or sooner where a session ends.
    public let start: Date?
    public let end: Date?
    /// Whose hours the candle follows; nil while resting.
    public let market: Market?
    /// The US stock session the candle belongs to; `.closed` for a futures or clock
    /// candle, and while resting. For an hourly candle across the 09:30 open
    /// (`.clockHour`), the session at its start (pre-market).
    public let phase: SessionPhase
    /// How much of the candle has passed, 0 at its start to just under 1 at its end.
    public let fraction: Double
    /// Seconds until it closes, more than 0 and at most the candle's length.
    public let secondsLeft: TimeInterval

    public var isRunning: Bool { state == .running }
    /// Shorter than the timeframe: cut short by a session boundary (an hourly candle
    /// from 15:30 to 16:00 from the open, say).
    public var isShort: Bool {
        guard let start, let end else { return false }
        return end.timeIntervalSince(start) < Double(minutes) * 60
    }
}

/// The words and numbers beside the live candle.
public enum CandleText {
    /// "5 MIN", "1 HOUR": the timeframe over the time left, upper case like LOCAL.
    public static func label(_ minutes: Int) -> String { minutes == 60 ? "1 HOUR" : "\(minutes) MIN" }

    /// "2:13", "60:00": minutes and seconds, rounded up like `Countdown.format`, with the
    /// minutes running up to 60 so an hourly candle keeps its width. Never "0:00" while
    /// a candle runs.
    public static func timeLeft(_ seconds: TimeInterval) -> String {
        let s = max(0, Int(seconds.rounded(.up)))
        return String(format: "%d:%02d", s / 60, s % 60)
    }

    /// What shows while resting.
    public static let resting = "—"

    /// The last-seconds look (brighter, semibold): the last 10 s, or 5 s on a
    /// 1-minute candle (fable's change 4).
    public static func isLastSeconds(_ c: LiveCandle) -> Bool {
        guard c.isRunning else { return false }
        return c.secondsLeft.rounded(.up) <= (c.minutes == 1 ? 5 : 10)
    }

    /// How long the just-closed state lasts, counted from the close: 3 s after a 1-minute
    /// candle, 5 s after any other (fable, approved by Omer 27 Dec). It follows the candle
    /// that closed, not the one that follows it.
    public static func justClosedLength(after minutes: Int) -> TimeInterval { minutes == 1 ? 3 : 5 }

    /// Where the shown candle is, for the look: `closedAt` is the close of the candle
    /// before it when the clock saw that close happen (a natural turn), else nil;
    /// `closedMinutes` is that candle's timeframe.
    public static func moment(_ c: LiveCandle, now: Date, closedAt: Date?, closedMinutes: Int = 5) -> CandleMoment {
        guard c.isRunning else { return .resting }
        if let closedAt, now >= closedAt, now.timeIntervalSince(closedAt) < justClosedLength(after: closedMinutes) {
            return .justClosed
        }
        return isLastSeconds(c) ? .closing : .running
    }
}

/// How lit the candle timer is in one frame (designer's SPEC A §4, 27 Dec): worked out from
/// the time since the clock's last tick, so the blink lands on the tick, and nothing
/// moves between closes.
public struct CandleLight: Equatable, Sendable {
    /// The blink, while closing: 1 on, 0 off. 1 in every other state.
    public var blink: Double
    /// How far towards the lit look: 1 while closing and just closed, easing to 0 after
    /// the hold, 0 otherwise.
    public var lit: Double
    /// The time left is semibold: while lit, and for the first half of the ease back.
    public var bold: Bool

    public init(blink: Double, lit: Double, bold: Bool) { self.blink = blink; self.lit = lit; self.bold = bold }

    /// Running or resting: nothing lit.
    public static let normal = CandleLight(blink: 1, lit: 0, bold: false)

    /// The ease back to normal after the hold.
    public static let easeBack: TimeInterval = 0.6

    /// The blink `s` seconds after a tick: on at once, held to 0.5 s, eased off
    /// (smoothstep) to 0.8 s, then off until the next tick.
    public static func blink(sinceTick s: TimeInterval) -> Double {
        if s < 0.5 { return 1 }
        if s >= 0.8 { return 0 }
        let t = (s - 0.5) / 0.3
        return 1 - t * t * (3 - 2 * t)
    }

    /// The lit amount `s` seconds into the ease back: 1 at the start, eased out to 0 at
    /// 0.6 s (quadratic ease-out).
    public static func eased(since s: TimeInterval) -> Double {
        let t = min(max(s / easeBack, 0), 1)
        return (1 - t) * (1 - t)
    }

    /// The light in `moment`, `sinceTick` seconds after the last tick, `sinceEase` after
    /// the ease back began (nil when it isn't easing). With Reduce Motion nothing blinks;
    /// the ease back stays (a fade, not movement).
    public static func at(_ moment: CandleMoment, sinceTick: TimeInterval, sinceEase: TimeInterval?,
                          reduceMotion: Bool) -> CandleLight {
        switch moment {
        case .closing: return CandleLight(blink: reduceMotion ? 1 : blink(sinceTick: sinceTick), lit: 1, bold: true)
        case .justClosed: return CandleLight(blink: 1, lit: 1, bold: true)
        case .running:
            guard let s = sinceEase, s < easeBack else { return .normal }
            return CandleLight(blink: 1, lit: eased(since: s), bold: s < easeBack / 2)
        case .resting: return .normal
        }
    }

    /// Whether the view needs frames between ticks: only while blinking or easing back.
    /// Everywhere else it is drawn once a tick, as before.
    public static func animates(_ moment: CandleMoment, easing: Bool, reduceMotion: Bool) -> Bool {
        (moment == .closing && !reduceMotion) || (moment == .running && easing)
    }
}

/// The states the candle timer's look draws from (part 2 designs them). All come from
/// the time; nothing is timed.
public enum CandleMoment: Equatable, Sendable {
    /// No candle runs.
    case resting
    /// A candle runs, neither just closed nor about to.
    case running
    /// The last seconds before the shown candle closes (`CandleText.isLastSeconds`: 10 s,
    /// or 5 s on a 1-minute candle).
    case closing
    /// The first 5 s (3 s after a 1-minute candle) after the shown candle closed, counted from that close (at 09:46
    /// after a 2-minute open, from 09:46, though the 5-minute candle shown then started
    /// at 09:45). Only after a natural turn: not after a wake, a simulation jump, a clock
    /// correction, a changed setting or resting.
    case justClosed
}

/// A separate timeframe for the first 15 minutes of regular hours (Omer, 27 Dec): off
/// unless chosen. From the 09:30 open its candles count from the open; the one still
/// running at 09:45 finishes first, and then the chosen timeframe takes over, joining
/// its own candle under way. The live candle and the tick follow it. The line's candle
/// countdowns are worked out on the same timeframe but aren't drawn in that stretch: the
/// range bar holds the row from 09:30 to 10:00, and the separate countdown starts at 10:00.
public enum OpenTimeframe {
    /// 0 is off; the timeframes that fit in 15 minutes.
    public static let choices = [1, 2, 3, 5, 10, 15]
    /// How long after the open it applies: fixed, not a setting.
    public static let length: TimeInterval = 15 * 60

    /// When the open's timeframe gives way on `s`: the end of its candle running at 09:45
    /// (09:45 for 1, 3, 5 and 15 minutes; 09:46 for 2; 09:50 for 10). Never after the close.
    public static func handover(_ s: SessionTimes, minutes: Int) -> Date {
        let step = Double(minutes) * 60
        return min(s.open.addingTimeInterval(ceil(length / step) * step), s.close)
    }

    /// The open's timeframe and the stretch its candles fill, from the open to the
    /// handover, if it is in force at `now`; nil when it's off or `now` is outside it.
    /// The one answer to "which timeframe now" for the candle, the tick and the countdown
    /// functions, so they can't disagree.
    public static func stretch(at now: Date, session s: SessionTimes?, minutes: Int)
        -> (minutes: Int, start: Date, end: Date)? {
        guard choices.contains(minutes), let s, now >= s.open else { return nil }
        let end = handover(s, minutes: minutes)
        return now < end ? (minutes, s.open, end) : nil
    }
}

public enum CandleClock {
    /// The candle at `now`.
    ///
    /// 1. In a US stock session (overnight 21:00–04:00 from 7 December 2026, pre-market
    ///    04:00–09:30, regular 09:30–16:00 or 13:00 on an early close, after-hours to 20:00
    ///    or 17:00), candles count from the session's start, in New York time, and the
    ///    last of a session ends at its boundary. Every boundary is on the hour or the
    ///    half hour, so this is the clock grid for 1–30 minutes. Hourly candles keep to the
    ///    clock hour (`.clockHour`, the 09:00 candle running across the open) or count
    ///    from each session's start (`.sessionOpen`).
    /// 2. Otherwise, with `.always`, one unbroken run of clock-aligned candles until the
    ///    next stock session, labelled futures while they trade.
    /// 3. Otherwise, with `.stocksAndFutures`, while CME equity index futures trade:
    ///    clock-aligned candles (their week opens at 18:00, on the hour), the last cut
    ///    short by a halt (13:15 on some holidays).
    /// 4. Otherwise `.resting`, with when a candle starts again.
    ///
    /// With a timeframe for the open (`open`, one of `OpenTimeframe.choices`; 0 is off),
    /// that one runs from the 09:30 open to its handover (`OpenTimeframe`) on every trading
    /// day, ahead of all the above.
    ///
    /// In every mode consecutive candles are the same or adjoining; none overlap, but for
    /// one exception: at the handover from the open's timeframe the chosen one joins its
    /// own candle under way (09:45–09:50 at 09:46, after a 2-minute open), and an hourly
    /// candle on the clock hour that gave way at 09:30 is picked up again.
    public static func candle(at now: Date, calendar: NYSECalendar, minutes: Int,
                              hourly: HourlyAlignment = .clockHour, hours: CandleHours = .stocks,
                              futures: FuturesCalendar = .standard, open: Int = 0) -> LiveCandle {
        if let o = OpenTimeframe.stretch(at: now, session: calendar.session(on: Day(now)), minutes: open) {
            let span = Span(start: o.start, end: o.end, anchor: o.start, phase: .regular)
            return running(now: now, minutes: o.minutes, step: Double(o.minutes) * 60, span: span)
        }
        let minutes = Candle.choices.contains(minutes) ? minutes : 5
        let step = Double(minutes) * 60
        if let s = calendar.tradingSession(at: now), let span = span(of: s, at: now, minutes: minutes, hourly: hourly) {
            return running(now: now, minutes: minutes, step: step, span: span)
        }
        let stocksResume = nextSessionStart(after: now, calendar: calendar)
        let futuresOpen = hours.includesFutures && futures.isOpen(at: now)
        if hours == .always {
            // One unbroken clock grid until the stocks' next session: a futures halt off
            // the grid (13:15) must not cut a candle that the clock then restarts on its
            // grid, counting part of it twice (QA T1). The market only labels the candle.
            let span = Span(start: .distantPast, end: stocksResume ?? .distantFuture, anchor: hourAnchor(now), phase: .closed,
                            market: futuresOpen ? .futures : .clock)
            return running(now: now, minutes: minutes, step: step, span: span)
        }
        if futuresOpen {
            // Stocks and futures: the real halt ends the candle, then it rests.
            let end = [futures.nextClose(after: now), stocksResume].compactMap { $0 }.min()!
            let span = Span(start: .distantPast, end: end, anchor: hourAnchor(now), phase: .closed, market: .futures)
            return running(now: now, minutes: minutes, step: step, span: span)
        }
        let futuresResume = hours.includesFutures ? futures.nextOpen(after: now) : nil
        let resumes = [stocksResume, futuresResume].compactMap { $0 }.min()
        return LiveCandle(state: .resting(resumes: resumes), minutes: minutes, start: nil, end: nil, market: nil,
                          phase: .closed, fraction: 0, secondsLeft: 0)
    }

    /// A stretch of time whose candles count from `anchor` and are cut at `start` and `end`.
    struct Span {
        let start: Date, end: Date, anchor: Date
        let phase: SessionPhase
        var market: LiveCandle.Market = .stocks
    }

    /// The stock session holding `now` in `s`, with the anchor its candles count from.
    static func span(of s: SessionTimes, at now: Date, minutes: Int, hourly: HourlyAlignment) -> Span? {
        var parts: [(Date, Date, SessionPhase)] = []
        if let o = s.overnightOpen { parts.append((o, s.preMarketOpen, .overnight)) }
        parts += [(s.preMarketOpen, s.open, .preMarket), (s.open, s.close, .regular), (s.close, s.afterHoursClose, .afterHours)]
        guard let i = parts.firstIndex(where: { now >= $0.0 && now < $0.1 }) else { return nil }
        let (start, end, phase) = parts[i]
        guard minutes == 60, hourly == .clockHour else {
            return Span(start: start, end: end, anchor: start, phase: phase)
        }
        // On the clock hour: the 09:00 candle runs across the open. Every other
        // boundary is on the hour already.
        let anchor = hourAnchor(now)
        if phase == .preMarket || phase == .regular, anchor < s.open, anchor.addingTimeInterval(3600) > s.open {
            return Span(start: s.preMarketOpen, end: s.close, anchor: anchor, phase: .preMarket)
        }
        return Span(start: start, end: end, anchor: anchor, phase: phase)
    }

    static func running(now: Date, minutes: Int, step: TimeInterval, span: Span) -> LiveCandle {
        let k = floor(now.timeIntervalSince(span.anchor) / step)
        let start = max(span.anchor.addingTimeInterval(k * step), span.start)
        let end = min(span.anchor.addingTimeInterval((k + 1) * step), span.end)
        let length = end.timeIntervalSince(start)
        let done = now.timeIntervalSince(start)
        return LiveCandle(state: .running, minutes: minutes, start: start, end: end, market: span.market, phase: span.phase,
                          fraction: length > 0 ? min(max(done / length, 0), 1) : 0,
                          secondsLeft: end.timeIntervalSince(now))
    }

    /// The start of the clock hour holding `date`. New York is a whole number of hours
    /// from UTC in both winter and summer, so this is the epoch's hour grid, and the
    /// hours either side of a DST change are real hours.
    static func hourAnchor(_ date: Date) -> Date {
        Date(timeIntervalSince1970: floor(date.timeIntervalSince1970 / 3600) * 3600)
    }

    /// When the next stock session starts after `date` (21:00 for an overnight session,
    /// 04:00 before 7 December 2026).
    public static func nextSessionStart(after date: Date, calendar: NYSECalendar) -> Date? {
        var day = Day(date)
        for _ in 0..<31 {
            if let s = calendar.session(on: day), s.start > date { return s.start }
            day = day.adding(days: 1)
        }
        return nil
    }
}
