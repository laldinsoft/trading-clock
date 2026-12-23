import Foundation

/// The weekly CME Globex hours for US equity index futures (E-mini S&P 500, Nasdaq-100
/// and their micros), in New York time: Sunday 18:00 to Friday 17:00, with a daily break
/// from 17:00 to 18:00. CME sets them in Chicago time (17:00–16:00 CT), which keeps the
/// same one-hour offset from New York all year. Holidays are `FuturesCalendar`'s.
public enum FuturesHours {
    /// Open at `date` on a normal week?
    public static func isOpen(at date: Date) -> Bool {
        let c = NewYork.calendar.dateComponents([.weekday, .hour], from: date)
        guard let wd = c.weekday, let h = c.hour else { return false }
        switch wd {
        case 1: return h >= 18           // Sunday from 18:00
        case 2...5: return h != 17       // Monday–Thursday, but for the 17:00 break
        case 6: return h < 17            // Friday until 17:00
        default: return false            // Saturday
        }
    }

    /// The next 17:00 strictly after `date`.
    public static func nextClose(after date: Date) -> Date {
        let day = Day(date)
        let today = day.at(hour: 17, minute: 0)
        return today > date ? today : day.adding(days: 1).at(hour: 17, minute: 0)
    }

    /// The next weekly open strictly after `date`: 18:00 on Sunday to Thursday.
    public static func nextOpen(after date: Date) -> Date {
        var day = Day(date)
        for _ in 0..<8 {
            let t = day.at(hour: 18, minute: 0)
            if t > date, (1...5).contains(day.weekday) { return t }
            day = day.adding(days: 1)
        }
        return day.at(hour: 18, minute: 0)
    }
}

/// CME equity index futures hours with their holidays: the weekly schedule, less the
/// closures and early halts in `known` (and in the overrides file's `"futures"` lists).
///
/// CME announces each holiday's hours in a notice of its own, so they can't be worked out
/// from a rule; `known` is a table to extend as CME publishes them. A holiday that isn't
/// in it follows the normal week.
public struct FuturesCalendar: Sendable {
    public enum Change: Equatable, Sendable {
        /// No trading for this day: from 17:00 the evening before (no evening session) to
        /// 18:00 on the day, when the next session would open.
        case shut
        /// Trading stops at this New York time and resumes at 18:00 the same day.
        case halt(hour: Int, minute: Int)
    }

    public struct Entry: Equatable, Sendable {
        public let day: Day
        public let change: Change
        public let name: String
        public init(_ day: Day, _ change: Change, _ name: String) { self.day = day; self.change = change; self.name = name }
    }

    /// The known closures and halts, New York time. Each row is from at least two
    /// sources that agree (listed in the apps report of 23 Dec 2026); CME's own pages
    /// couldn't be read, and CME settles each holiday's hours about two weeks ahead, so
    /// treat 2027 as provisional. Add a year's rows as CME publishes them.
    public static let known: [Entry] = [
        // 2026: no evening session after the 13:15 close; Christmas Day shut; back Sunday 27th.
        Entry(Day(2026, 12, 24), .halt(hour: 13, minute: 15), "Christmas Eve"),
        Entry(Day(2026, 12, 25), .shut, "Christmas Day"),
        // 2027. New Year: Thursday 31 December 2026 closes as usual at 17:00 with no evening session.
        Entry(Day(2027, 1, 1), .shut, "New Year's Day"),
        Entry(Day(2027, 1, 18), .halt(hour: 13, minute: 0), "Martin Luther King Jr. Day"),
        Entry(Day(2027, 2, 15), .halt(hour: 13, minute: 0), "Presidents' Day"),
        Entry(Day(2027, 3, 26), .shut, "Good Friday"),
        Entry(Day(2027, 5, 31), .halt(hour: 13, minute: 0), "Memorial Day"),
        Entry(Day(2027, 6, 18), .halt(hour: 13, minute: 0), "Juneteenth (observed)"),
        Entry(Day(2027, 7, 5), .halt(hour: 13, minute: 0), "Independence Day (observed)"),
        Entry(Day(2027, 9, 6), .halt(hour: 13, minute: 0), "Labor Day"),
        Entry(Day(2027, 11, 25), .halt(hour: 13, minute: 0), "Thanksgiving Day"),
        Entry(Day(2027, 11, 26), .halt(hour: 13, minute: 15), "Day after Thanksgiving"),
        Entry(Day(2027, 12, 24), .shut, "Christmas Day (observed)"),
    ]

    public static let standard = FuturesCalendar()

    public let entries: [Entry]
    /// Closed spans beyond the weekly schedule, sorted by start.
    let closures: [(start: Date, end: Date)]

    /// `known`, changed by the overrides file's `"futures"` lists: `closed` adds a shut
    /// day, `earlyClose` a halt at 13:00 (CME's usual noon Chicago time), and `open`
    /// drops the table's entries for that day.
    public init(entries: [Entry] = FuturesCalendar.known, overrides: NYSECalendar.Overrides = .init()) {
        let o = overrides.normalized().overrides
        let reopened = Set(o.open.compactMap(Day.init(iso:)))
        var list = entries.filter { !reopened.contains($0.day) }
        list += o.closed.compactMap(Day.init(iso:)).map { Entry($0, .shut, "Closed (overrides file)") }
        list += o.earlyClose.compactMap(Day.init(iso:)).map { Entry($0, .halt(hour: 13, minute: 0), "Early halt (overrides file)") }
        self.entries = list.sorted { $0.day < $1.day }
        closures = self.entries.map { e in
            switch e.change {
            case .shut: return (e.day.adding(days: -1).at(hour: 17, minute: 0), e.day.at(hour: 18, minute: 0))
            case .halt(let h, let m): return (e.day.at(hour: h, minute: m), e.day.at(hour: 18, minute: 0))
            }
        }.sorted { $0.start < $1.start }
    }

    /// Trading at `date`?
    public func isOpen(at date: Date) -> Bool {
        FuturesHours.isOpen(at: date) && !closures.contains { date >= $0.start && date < $0.end }
    }

    /// While open: when trading next stops (17:00, or a halt or closure sooner).
    public func nextClose(after date: Date) -> Date {
        let weekly = FuturesHours.nextClose(after: date)
        let halt = closures.lazy.map(\.start).first { $0 > date }
        return halt.map { min($0, weekly) } ?? weekly
    }

    /// While closed: when trading next starts, after the weekly break and any closure.
    public func nextOpen(after date: Date) -> Date? {
        var t = date
        for _ in 0..<60 {
            let weekly = FuturesHours.nextOpen(after: t)
            // A closure that ends sooner, inside the weekly hours (a halt until 18:00).
            if let end = closures.map(\.end).filter({ $0 > t && $0 < weekly && isOpen(at: $0) }).min() { return end }
            if isOpen(at: weekly) { return weekly }
            // The weekly open falls inside a closure: look again from just before its end.
            guard let c = closures.first(where: { weekly >= $0.start && weekly < $0.end }) else { return nil }
            t = c.end.addingTimeInterval(-0.001)
        }
        return nil
    }
}
