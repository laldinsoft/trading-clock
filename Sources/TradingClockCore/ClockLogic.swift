import Foundation

/// Something the clock sounds.
public enum Firing: Equatable, Sendable {
    /// A session boundary or range stage, with its own chime and phrase.
    case event(EventKind)
    /// The soft tick at a candle close during regular hours.
    case candleTick
    /// The chosen lead before the open, the close or the after-hours close (and the
    /// overnight open, when chosen).
    case headsUp(EventKind)
    /// One of the user's own alerts, at its time.
    case alert(CustomAlert)
}

/// What fires between two ticks, and what the session line says. Kept out of the app
/// so it is tested headless; the app only plays and draws the result.
public enum ClockLogic {
    /// While running continuously, a bell up to this late (inclusive) still rings; older
    /// is stale and stays silent. Time asleep is handled by `FiringCursor`: nothing rings for it.
    public static let maxLateness: TimeInterval = 60

    /// What to sound for the time that passed from `previous` (exclusive) to `now`
    /// (inclusive). Events first, in time order; the candle tick only when no event
    /// sounded, and at most once.
    public static func firings(after previous: Date, through now: Date, calendar: NYSECalendar,
                               candleMinutes: Int) -> [Firing] {
        firings(after: previous, through: now, calendar: calendar, options: LineOptions(candleMinutes: candleMinutes, candleTick: true))
    }

    /// Everything that sounds in `(previous, now]`, in this order: session bells,
    /// heads-ups, the user's alerts; and the candle tick only when none of those did.
    public static func firings(after previous: Date, through now: Date, calendar: NYSECalendar,
                               options: LineOptions) -> [Firing] {
        guard now > previous else { return [] }
        // "Up to a minute late" includes exactly a minute: the window's lower end is
        // exclusive, so it sits just below `now - maxLateness`.
        let oldest = now.addingTimeInterval(-maxLateness)
        let from = previous >= oldest ? previous : oldest.addingTimeInterval(-0.001)
        var out: [Firing] = calendar.events(after: from, through: now).map { .event($0.kind) }
        if options.headsUpMinutes > 0 {
            let lead = Double(options.headsUpMinutes) * 60
            out += calendar.events(after: from.addingTimeInterval(lead), through: now.addingTimeInterval(lead), stages: [])
                .filter { options.headsUpKinds.contains($0.kind) }
                .map { .headsUp($0.kind) }
        }
        out += options.alerts.flatMap { a in a.times(after: from, through: now, calendar: calendar).map { _ in Firing.alert(a) } }
        if out.isEmpty, options.candleTick, options.candleMinutes > 0,
           candleClose(after: from, through: now, calendar: calendar, minutes: options.candleMinutes, hourly: options.hourly,
                       open: options.openMinutes) != nil {
            out.append(.candleTick)
        }
        return out
    }

    /// The latest candle close in `(from, to]`: every `minutes` from the open (from 09:00
    /// for hourly candles on the clock hour), strictly inside regular hours (the open and
    /// the close are bells of their own). With a timeframe for the open (`open`), its
    /// closes up to and including the handover, and the chosen timeframe's only after it:
    /// with 2 then 5 minutes, 09:44, 09:46 and 09:50, not 09:45.
    public static func candleClose(after from: Date, through to: Date, calendar: NYSECalendar, minutes: Int,
                                   hourly: HourlyAlignment = .clockHour, open: Int = 0) -> Date? {
        guard minutes > 0, let s = calendar.session(on: Day(to)) else { return nil }
        var t: Date
        // `to` itself may be the handover, the open's last close: look just before it.
        if let o = OpenTimeframe.stretch(at: to.addingTimeInterval(-0.001), session: s, minutes: open) {
            let step = Double(o.minutes) * 60
            t = o.start.addingTimeInterval(floor(to.timeIntervalSince(o.start) / step) * step)
        } else {
            let step = Double(minutes) * 60
            let a = Candle.anchor(s, minutes: minutes, hourly: hourly)
            t = a.addingTimeInterval(floor(to.timeIntervalSince(a) / step) * step)
            // The chosen timeframe's closes inside the open's stretch aren't shown: the
            // latest close there is the handover.
            if OpenTimeframe.choices.contains(open), to >= s.open {
                let h = OpenTimeframe.handover(s, minutes: open)
                if t <= h, to >= h { t = h }
            }
        }
        return t > s.open && t > from && t <= to && t < s.close ? t : nil
    }

    /// "Pre-market", "Open · Early close 13:00", "Closed · Thanksgiving Day".
    public static func status(phase: SessionPhase, session: SessionTimes?, day: Day, holiday: String?) -> String {
        switch phase {
        case .overnight: return "Overnight"
        case .preMarket: return "Pre-market"
        case .regular: return session?.isEarlyClose == true ? "Open · Early close 13:00" : "Open"
        case .afterHours: return "After-hours"
        case .closed:
            if day.isWeekend { return "Closed · Weekend" }
            if session == nil { return "Closed · \(holiday ?? "Market holiday")" }
            return "Closed"
        }
    }

    /// When a one-off simulation returns to real time: this long after the simulated
    /// event, in real seconds from when it started.
    public static let simulationLinger: TimeInterval = 30
}

/// The clock's memory of its last tick, which is what makes a bell ring once.
///
/// While the clock runs continuously, a late tick still rings what it covered, up to
/// a minute late (`ClockLogic.maxLateness`). Sleep is different: nothing rings for
/// time the Mac spent asleep, however recent (0.3.0's behaviour, kept). The app calls
/// `suspend()` when the Mac is about to sleep and `resume()` when it wakes; a
/// simulation jump calls `reset()`. After any of these the next tick only sets the
/// cursor, so the first bell after wake is the next one due.
public struct FiringCursor: Sendable {
    public private(set) var last: Date?
    public private(set) var suspended = false

    public init() {}

    /// Forget the last tick: the next tick sounds nothing.
    public mutating func reset() { last = nil }
    /// The Mac is going to sleep. Ticks until `resume()` sound nothing.
    public mutating func suspend() { suspended = true; last = nil }
    /// The Mac woke. The next tick sounds nothing; the one after counts normally.
    public mutating func resume() { suspended = false; last = nil }

    /// What to sound for a tick at `now`.
    public mutating func advance(to now: Date, firings: (Date, Date) -> [Firing]) -> [Firing] {
        guard !suspended else { last = nil; return [] }
        defer { last = now }
        guard let previous = last else { return [] }
        return firings(previous, now)
    }
}

/// Periodic checks that count time asleep.
public enum Schedule {
    /// Due when never tried, when the last try is at least `interval` old, or when it
    /// is in the future (the clock was set back).
    public static func isDue(last: Date?, now: Date, interval: TimeInterval) -> Bool {
        guard let last else { return true }
        let elapsed = now.timeIntervalSince(last)
        return elapsed >= interval || elapsed < 0
    }
}
