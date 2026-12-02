import Foundation

/// Something the clock sounds.
public enum Firing: Equatable, Sendable {
    /// A session boundary or range stage, with its own chime and phrase.
    case event(EventKind)
    /// The soft tick at a candle close during regular hours.
    case candleTick
    /// The chosen lead before the open, the close or the after-hours close.
    case headsUp(EventKind)
    /// One of the user's own alerts, at its time.
    case alert(CustomAlert)
}

/// What fires between two ticks, and what the session line says. Kept out of the app
/// so it is tested headless; the app only plays and draws the result.
public enum ClockLogic {
    /// A bell more than this late is stale: after sleep, or a long stall, it stays silent.
    /// Anything later than one tick but sooner than this still rings, so a delayed timer
    /// (App Nap, a busy main thread) no longer drops a bell.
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
        let from = max(previous, now.addingTimeInterval(-maxLateness))
        var out: [Firing] = calendar.events(after: from, through: now).map { .event($0.kind) }
        if options.headsUpMinutes > 0 {
            let lead = Double(options.headsUpMinutes) * 60
            out += calendar.events(after: from.addingTimeInterval(lead), through: now.addingTimeInterval(lead), stages: [])
                .filter { HeadsUp.kinds.contains($0.kind) }
                .map { .headsUp($0.kind) }
        }
        out += options.alerts.flatMap { a in a.times(after: from, through: now, calendar: calendar).map { _ in Firing.alert(a) } }
        if out.isEmpty, options.candleTick, options.candleMinutes > 0,
           candleClose(after: from, through: now, calendar: calendar, minutes: options.candleMinutes) != nil {
            out.append(.candleTick)
        }
        return out
    }

    /// The latest candle close in `(from, to]`: every `minutes` from the open, strictly
    /// inside regular hours (the open and the close are bells of their own).
    public static func candleClose(after from: Date, through to: Date, calendar: NYSECalendar, minutes: Int) -> Date? {
        guard minutes > 0, let s = calendar.session(on: Day(to)) else { return nil }
        let step = Double(minutes) * 60
        let k = floor(to.timeIntervalSince(s.open) / step)
        guard k >= 1 else { return nil }
        let t = s.open.addingTimeInterval(k * step)
        return t > from && t <= to && t < s.close ? t : nil
    }

    /// "Pre-market", "Open · Early close 13:00", "Closed · Thanksgiving Day".
    public static func status(phase: SessionPhase, session: SessionTimes?, day: Day, holiday: String?) -> String {
        switch phase {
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
