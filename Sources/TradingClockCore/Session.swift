import Foundation

public enum SessionPhase: String, CaseIterable, Sendable {
    case overnight, preMarket, regular, afterHours, closed

    public var title: String {
        switch self {
        case .overnight: return "Overnight"
        case .preMarket: return "Pre-market"
        case .regular: return "Regular hours"
        case .afterHours: return "After-hours"
        case .closed: return "Closed"
        }
    }
}

/// The boundaries of one trading day in New York. Since 6 December 2026 the day can
/// start the evening before, with the US overnight session (NYSE Arca's hours, which
/// the clock follows; the NYSE listing market keeps its hours).
public struct SessionTimes: Equatable, Sendable {
    public let day: Day
    /// 21:00 on the evening before, when the overnight session for this day runs; nil
    /// when it doesn't (before 7 December 2026, or when `NYSECalendar` says so).
    public let overnightOpen: Date?
    public let preMarketOpen: Date   // 04:00
    public let open: Date            // 09:30
    public let close: Date           // 16:00, or 13:00 on an early-close day
    public let afterHoursClose: Date // 20:00, or 17:00 on an early-close day
    public let isEarlyClose: Bool

    public init(day: Day, earlyClose: Bool, overnight: Bool = false) {
        self.day = day
        self.isEarlyClose = earlyClose
        overnightOpen = overnight ? day.adding(days: -1).at(hour: 21, minute: 0) : nil
        preMarketOpen = day.at(hour: 4, minute: 0)
        open = day.at(hour: 9, minute: 30)
        close = day.at(hour: earlyClose ? 13 : 16, minute: 0)
        afterHoursClose = day.at(hour: earlyClose ? 17 : 20, minute: 0)
    }

    /// The first moment that counts toward this trading day.
    public var start: Date { overnightOpen ?? preMarketOpen }

    /// The phase at `date` as far as this trading day goes: `.closed` outside it,
    /// including the evening before, until its overnight session opens.
    public func phase(at date: Date) -> SessionPhase {
        if let o = overnightOpen, date >= o, date < preMarketOpen { return .overnight }
        if date < preMarketOpen { return .closed }
        if date < open { return .preMarket }
        if date < close { return .regular }
        if date < afterHoursClose { return .afterHours }
        return .closed
    }
}

extension NYSECalendar {
    /// The first trading day with an overnight session: its session opened on Sunday
    /// 6 December 2026 at 21:00 ET, with trades dated Monday 7 December (NYSE Arca's
    /// extended-hours FAQ, v5.0, November 2026).
    public static let firstOvernightDay = Day(2026, 12, 7)

    /// Session times for a day, or nil when the market is closed all day.
    ///
    /// The overnight session (NYSE Arca, 21:00–04:00 ET) belongs to the next trading day:
    /// it starts at 21:00 on the evening before each trading day from `firstOvernightDay`.
    /// That one rule gives NYSE Arca's published schedule: the week opens Sunday 21:00 and
    /// ends Friday 20:00; there is none on the evening before a holiday; after a Friday
    /// holiday it resumes Sunday 21:00, after a Monday holiday on Monday at 21:00.
    public func session(on day: Day) -> SessionTimes? {
        guard isTradingDay(day) else { return nil }
        return SessionTimes(day: day, earlyClose: isEarlyClose(day), overnight: day >= Self.firstOvernightDay)
    }

    /// The trading day `date` counts toward and its times: the same calendar day from the
    /// pre-market open to the after-hours close, the next day in its overnight session.
    /// Nil when no session is running (the evening pause, weekends, holidays).
    public func tradingSession(at date: Date) -> SessionTimes? {
        let day = Day(date)
        for d in [day, day.adding(days: 1)] {
            if let s = session(on: d), s.phase(at: date) != .closed { return s }
        }
        return nil
    }

    public func phase(at date: Date) -> SessionPhase {
        tradingSession(at: date)?.phase(at: date) ?? .closed
    }
}
