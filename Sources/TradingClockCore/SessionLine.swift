import Foundation

// MARK: Your own alerts

/// One of the user's alerts: a New York time with a label, on chosen weekdays or on
/// one date, with a chime and/or the label spoken.
public struct CustomAlert: Codable, Equatable, Hashable, Identifiable, Sendable {
    public var id: UUID
    public var enabled: Bool
    /// New York time.
    public var hour: Int
    public var minute: Int
    public var label: String
    /// 1 = Sunday … 7 = Saturday. Used when `date` is nil.
    public var weekdays: Set<Int>
    /// A single day instead of repeating.
    public var date: Day?
    public var chime: Bool
    public var speak: Bool
    /// Repeating alerts only: stay quiet on weekdays the NYSE is closed.
    public var skipHolidays: Bool

    public init(id: UUID = UUID(), enabled: Bool = true, hour: Int, minute: Int, label: String,
                weekdays: Set<Int> = [2, 3, 4, 5, 6], date: Day? = nil, chime: Bool = true, speak: Bool = false,
                skipHolidays: Bool = true) {
        self.id = id; self.enabled = enabled; self.hour = hour; self.minute = minute; self.label = label
        self.weekdays = weekdays; self.date = date; self.chime = chime; self.speak = speak; self.skipHolidays = skipHolidays
    }

    /// What the line and the voice say: the label, or the time when there is none.
    public var title: String {
        let t = label.trimmingCharacters(in: .whitespacesAndNewlines)
        return t.isEmpty ? String(format: "Alert %02d:%02d", hour, minute) : t
    }

    public func occurs(on day: Day, calendar: NYSECalendar) -> Bool {
        guard enabled, isValid else { return false }
        if let date { return day == date }
        guard weekdays.contains(day.weekday) else { return false }
        if skipHolidays, !day.isWeekend, !calendar.isTradingDay(day) { return false }
        return true
    }

    /// The alert's time on `day`, or nil if its stored hour and minute can't make one.
    /// Never traps on saved data.
    public func time(on day: Day) -> Date? {
        guard isValid else { return nil }
        return NewYork.calendar.date(from: DateComponents(year: day.year, month: day.month, day: day.day,
                                                          hour: hour, minute: minute))
    }

    /// Its times in `(from, to]`.
    public func times(after from: Date, through to: Date, calendar: NYSECalendar) -> [Date] {
        guard to > from, isValid, enabled else { return [] }
        var day = Day(from), out: [Date] = []
        let last = Day(to)
        while day <= last {
            if let t = time(on: day), t > from, t <= to, occurs(on: day, calendar: calendar) { out.append(t) }
            day = day.adding(days: 1)
        }
        return out
    }

    /// The next time at or after `date`, within a fortnight.
    public func next(atOrAfter date: Date, calendar: NYSECalendar) -> Date? {
        guard isValid, enabled else { return nil }
        var day = Day(date)
        for _ in 0..<15 {
            if let t = time(on: day), t >= date, occurs(on: day, calendar: calendar) { return t }
            day = day.adding(days: 1)
        }
        return nil
    }

    // MARK: Saved alerts

    /// The most alerts kept; the Settings list stops adding at this many.
    public static let maxCount = 20

    /// A time of day, weekdays 1–7, and (for a one-date alert) a real date.
    public var isValid: Bool {
        (0...23).contains(hour) && (0...59).contains(minute) && weekdays.allSatisfy { (1...7).contains($0) }
            && (date.map { Day(iso: $0.description) == $0 } ?? true)
    }

    /// Saved alerts as the app may use them: invalid ones dropped, the first of any
    /// repeated id kept, and at most `maxCount`, the first ones.
    public static func sanitized(_ alerts: [CustomAlert]) -> [CustomAlert] {
        var seen = Set<UUID>(), out: [CustomAlert] = []
        for a in alerts where a.isValid && !seen.contains(a.id) {
            seen.insert(a.id)
            out.append(a)
            if out.count == maxCount { break }
        }
        return out
    }

    /// Reads saved alerts one record at a time, so a broken record loses only itself;
    /// then `sanitized`. Data that isn't a JSON list gives none.
    public static func load(_ data: Data?) -> [CustomAlert] {
        guard let data else { return [] }
        struct Lenient: Decodable {
            let alert: CustomAlert?
            init(from decoder: Decoder) throws { alert = try? CustomAlert(from: decoder) }
        }
        guard let list = try? JSONDecoder().decode([Lenient].self, from: data) else { return [] }
        return sanitized(list.compactMap(\.alert))
    }
}

extension Day: Codable {
    public init(from decoder: Decoder) throws {
        let s = try decoder.singleValueContainer().decode(String.self)
        guard let d = Day(iso: s) else {
            throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath, debugDescription: "Not a date: \(s)"))
        }
        self = d
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.singleValueContainer()
        try c.encode(description)
    }
}

// MARK: Options

/// The settings the firing and the session line depend on.
public struct LineOptions: Equatable, Sendable {
    /// 0 = off; otherwise minutes before the open, the close and the after-hours close.
    public var headsUpMinutes: Int
    /// The heads-up also comes before the overnight open at 21:00. Off by default.
    public var headsUpOvernight: Bool
    /// The candle timeframe, in minutes.
    public var candleMinutes: Int
    public var candleTick: Bool
    /// In regular hours, once the opening range is done, the line counts to the next candle close.
    public var candleCountdown: Bool
    /// The base line counts to the next boundary instead of naming the session.
    public var showCountdown: Bool
    public var alerts: [CustomAlert]
    /// The live candle is shown beside the clock. It counts down itself, so the line
    /// leaves out its own candle countdown; heads-ups, alerts and notices stay.
    public var liveCandle: Bool
    /// Where hourly candles start, for the candle, the tick and the countdown alike.
    public var hourly: HourlyAlignment
    /// When the live candle runs outside the stock sessions.
    public var candleHours: CandleHours
    /// The panel is too small for the time left beside the live candle, so the line
    /// carries it ("5m closes in 2:13") whenever the candle runs.
    public var candleOnLine: Bool
    /// 0 = off; otherwise the timeframe from the 09:30 open to its handover
    /// (`OpenTimeframe`), for the candle and the tick. (The line's countdowns use it too,
    /// but none is drawn before 10:00; see `OpenTimeframe`.)
    public var openMinutes: Int

    public init(headsUpMinutes: Int = 0, headsUpOvernight: Bool = false, candleMinutes: Int = 5, candleTick: Bool = false,
                candleCountdown: Bool = false, showCountdown: Bool = false, alerts: [CustomAlert] = [],
                liveCandle: Bool = false, hourly: HourlyAlignment = .clockHour, candleHours: CandleHours = .stocks,
                candleOnLine: Bool = false, openMinutes: Int = 0) {
        self.headsUpMinutes = headsUpMinutes; self.headsUpOvernight = headsUpOvernight
        self.candleMinutes = candleMinutes; self.candleTick = candleTick
        self.candleCountdown = candleCountdown; self.showCountdown = showCountdown; self.alerts = alerts
        self.liveCandle = liveCandle; self.hourly = hourly; self.candleHours = candleHours; self.candleOnLine = candleOnLine
        self.openMinutes = openMinutes
    }

    /// The bells a heads-up comes before, with these options.
    public var headsUpKinds: [EventKind] { HeadsUp.kinds + (headsUpOvernight ? [.overnightOpen] : []) }

    /// Every timeframe the candle can show with these options: the chosen one, and the
    /// open's when it's on. The view sizes the clock for the widest, so the digits
    /// don't move at 09:30 or at the handover.
    public var candleTimeframes: [Int] {
        let m = Candle.choices.contains(candleMinutes) ? candleMinutes : 5
        return OpenTimeframe.choices.contains(openMinutes) && openMinutes != m ? [m, openMinutes] : [m]
    }
}

public enum HeadsUp {
    /// The bells a heads-up comes before; the overnight open only when chosen
    /// (`LineOptions.headsUpKinds`).
    public static let kinds: [EventKind] = [.open, .close, .afterHoursClose]
    public static let choices = [0, 1, 5, 10]
}

public enum Candle {
    /// One choice for the live candle, the tick and the line's countdown.
    public static let choices = [1, 2, 3, 5, 10, 15, 30, 60]

    /// "5m", "1h".
    public static func label(_ minutes: Int) -> String { minutes % 60 == 0 ? "\(minutes / 60)h" : "\(minutes)m" }

    /// Where regular-hours candles count from: the 09:30 open, or 09:00 for hourly
    /// candles on the clock hour (`HourlyAlignment.clockHour`). The same grid as
    /// `CandleClock.candle` in regular hours.
    public static func anchor(_ s: SessionTimes, minutes: Int, hourly: HourlyAlignment = .clockHour) -> Date {
        minutes == 60 && hourly == .clockHour ? CandleClock.hourAnchor(s.open) : s.open
    }

    /// The next candle close strictly after `now` in regular hours; the last candle of
    /// the day ends at the close. With a timeframe for the open (`open`), its closes
    /// up to the handover.
    public static func nextClose(after now: Date, session s: SessionTimes, minutes: Int,
                                 hourly: HourlyAlignment = .clockHour, open: Int = 0) -> Date? {
        guard minutes > 0, now >= s.open, now < s.close else { return nil }
        if let o = OpenTimeframe.stretch(at: now, session: s, minutes: open) {
            let step = Double(o.minutes) * 60
            return min(o.start.addingTimeInterval((floor(now.timeIntervalSince(o.start) / step) + 1) * step), o.end)
        }
        let step = Double(minutes) * 60
        let a = anchor(s, minutes: minutes, hourly: hourly)
        let k = floor(now.timeIntervalSince(a) / step) + 1
        return min(a.addingTimeInterval(k * step), s.close)
    }
}

// MARK: The session line

/// Something unusual about the day, in three lengths for narrow panels (the designer's
/// N0 full, N1 short, N2 shortest): "Tomorrow Martin Luther King Jr. Day", "Tomorrow MLK
/// Day", "Tmrw MLK Day".
public struct Notice: Equatable, Sendable {
    public let full: String, short: String, shortest: String
    public init(_ full: String, _ short: String? = nil, _ shortest: String? = nil) {
        self.full = full
        self.short = short ?? full
        self.shortest = shortest ?? short ?? full
    }
    public var forms: [String] { [full, short, shortest] }
}

/// What the line under the clock says, in parts the view can drop or shorten as the
/// panel narrows (see `rungs`), and in full as `text`.
public struct SessionLine: Equatable, Sendable {
    public enum Kind: Equatable, Sendable {
        /// The lead is the session's name, in the session colour: "Pre-market".
        case status
        /// The lead is a countdown, in the secondary colour: "Open in 12:34", "5m closes in 2:13", "CPI in 4:12".
        case countdown
    }
    /// What is happening now: the phase word, or a countdown.
    public let lead: String
    public let kind: Kind
    /// What is unusual about the day, drawn after the lead in the secondary colour.
    public let notice: Notice?
    /// For one of your alerts: its label and the part that is never cut (" in 3:00", " now").
    public let alertLabel: String?
    public let alertSuffix: String?
    /// The lead is the live candle's time left ("5m closes in 0:08"), carried by the line
    /// on a panel too small for it beside the candle: it lights with the candle. Not an
    /// alert or a heads-up, which win the line as before.
    public let isCandleCountdown: Bool

    public init(lead: String, kind: Kind, notice: Notice? = nil, alertLabel: String? = nil, alertSuffix: String? = nil,
                isCandleCountdown: Bool = false) {
        self.lead = lead; self.kind = kind; self.notice = notice
        self.alertLabel = alertLabel; self.alertSuffix = alertSuffix
        self.isCandleCountdown = isCandleCountdown
    }

    /// The whole line with the full notice: "Closed · Tomorrow Thanksgiving Day". The record
    /// of the line for tests and accessibility, whatever a narrow panel shows.
    public var text: String { notice.map { "\(lead) · \($0.full)" } ?? lead }
    public var leadIsPhaseWord: Bool { kind == .status }

    /// One way to draw the row: the designer's ladder, tried in order until one fits.
    public struct Rung: Equatable, Sendable {
        public enum Chips: Equatable, Sendable { case full, label, dot, none }
        /// The designer's number, 1–11.
        public let number: Int
        public let showsLead: Bool
        /// Which form of the notice (0 full, 1 short, 2 shortest), or none.
        public let noticeForm: Int?
        public let chips: Chips
        /// The last resort: the lead cut at its tail (an alert's label only, keeping its suffix).
        public let cuts: Bool
    }

    /// The rungs for this line, in order, with those that would draw the same as an
    /// earlier one left out. `hasChips` is false when no market chip is shown.
    public func rungs(hasChips: Bool) -> [Rung] {
        typealias R = Rung
        let all: [R] = [
            R(number: 1, showsLead: true, noticeForm: 0, chips: .full, cuts: false),
            R(number: 2, showsLead: true, noticeForm: 1, chips: .full, cuts: false),
            R(number: 3, showsLead: true, noticeForm: 1, chips: .label, cuts: false),
            R(number: 4, showsLead: true, noticeForm: 1, chips: .dot, cuts: false),
            R(number: 5, showsLead: true, noticeForm: 2, chips: .dot, cuts: false),
            R(number: 6, showsLead: true, noticeForm: 1, chips: .none, cuts: false),
            R(number: 7, showsLead: true, noticeForm: 2, chips: .none, cuts: false),
            R(number: 8, showsLead: false, noticeForm: 1, chips: .none, cuts: false),
            R(number: 9, showsLead: false, noticeForm: 2, chips: .none, cuts: false),
            R(number: 10, showsLead: true, noticeForm: nil, chips: .none, cuts: false),
            R(number: 11, showsLead: true, noticeForm: nil, chips: .none, cuts: true),
        ]
        var seen: [String] = [], out: [R] = []
        for r in all {
            // Without a notice, the notice forms say nothing; without chips, the chip forms are all "none".
            let form = notice == nil ? nil : r.noticeForm
            let chips = hasChips ? r.chips : .none
            // Rungs 8–9 drop the lead: only a phase word, and only for a notice.
            if !r.showsLead, !(leadIsPhaseWord && notice != nil) { continue }
            let drawn = R(number: r.number, showsLead: r.showsLead, noticeForm: form, chips: chips, cuts: r.cuts)
            let key = "\(drawn.showsLead)|\(form.map { notice!.forms[$0] } ?? "-")|\(chips)|\(r.cuts)"
            if seen.contains(key) { continue }
            seen.append(key)
            out.append(drawn)
        }
        return out
    }

    /// What a rung draws, as text: the lead (or nothing) and the notice form. For tests.
    public func drawn(_ r: Rung) -> String {
        let n = r.noticeForm.flatMap { notice?.forms[$0] }
        switch (r.showsLead, n) {
        case (true, let n?): return "\(lead) · \(n)"
        case (true, nil): return lead
        case (false, let n?): return n
        case (false, nil): return ""
        }
    }
}

extension SessionPhase {
    /// The phase word on the session line.
    public var lineWord: String {
        switch self {
        case .overnight: return "Overnight"
        case .preMarket: return "Pre-market"
        case .regular: return "Open"
        case .afterHours: return "After-hours"
        case .closed: return "Closed"
        }
    }
}

/// Short holiday names for narrow panels. One name per holiday at every width:
/// "Washington's Birthday" is shown as "Presidents' Day" everywhere, and
/// "Independence Day" is kept (the market closes on the observed day, which isn't
/// always 4 July).
public enum HolidayNames {
    public static func display(_ rule: String) -> (full: String, short: String) {
        switch rule {
        case "New Year's Day": return (rule, "New Year's")
        case "Martin Luther King Jr. Day": return (rule, "MLK Day")
        case "Washington's Birthday": return ("Presidents' Day", "Presidents' Day")
        case "Thanksgiving Day": return (rule, "Thanksgiving")
        case "Christmas Day": return (rule, "Christmas")
        default: return (rule, rule)
        }
    }
}

extension ClockLogic {
    /// An alert shows on the line this long before its time…
    public static let alertLead: TimeInterval = 5 * 60
    /// …and as "<label> now" for this long after.
    public static let alertAfter: TimeInterval = 60

    /// The line when the opening-range bar isn't showing. First match wins:
    /// 1. one of your alerts, from five minutes before to a minute after;
    /// 2. a heads-up countdown to the open, the close or the after-hours close (and the
    ///    overnight open, when chosen);
    /// 3. the candle countdown: with the live candle on, only on a panel too small for
    ///    the time beside the candle, whenever it runs; with it off, in regular hours;
    /// 4. the session name (or the boundary countdown), with an early close or
    ///    tomorrow's holiday added; in the evening pause before an overnight session,
    ///    the countdown to it.
    public static func sessionLine(at now: Date, calendar: NYSECalendar, options: LineOptions,
                                   futures: FuturesCalendar = .standard) -> SessionLine {
        // 1. Alerts: the nearest one in the window.
        let upcoming = options.alerts.compactMap { a -> (CustomAlert, Date)? in
            guard let t = a.next(atOrAfter: now.addingTimeInterval(-alertAfter), calendar: calendar),
                  t.timeIntervalSince(now) <= alertLead else { return nil }
            return (a, t)
        }.min { abs($0.1.timeIntervalSince(now)) < abs($1.1.timeIntervalSince(now)) }
        if let (a, t) = upcoming {
            let left = t.timeIntervalSince(now)
            let suffix = left > 0 ? " in \(Countdown.format(left))" : " now"
            return SessionLine(lead: a.title + suffix, kind: .countdown, alertLabel: a.title, alertSuffix: suffix)
        }

        let day = Day(now)
        let session = calendar.session(on: day)
        let phase = calendar.phase(at: now)

        // 2. Heads-up.
        if options.headsUpMinutes > 0,
           let next = calendar.events(after: now, through: now.addingTimeInterval(Double(options.headsUpMinutes) * 60), stages: [])
            .first(where: { options.headsUpKinds.contains($0.kind) }) {
            return SessionLine(lead: Countdown.line(to: next, from: now), kind: .countdown)
        }

        let ahead = dayNotice(at: now, calendar: calendar)

        // 3. With the live candle on, its time left when the panel is too small to show it
        // beside the candle, in every hour the candle runs (futures hours included);
        // otherwise never. With it off, the regular-hours countdown once the opening
        // range is over.
        if options.liveCandle {
            let c = CandleClock.candle(at: now, calendar: calendar, minutes: options.candleMinutes,
                                       hourly: options.hourly, hours: options.candleHours, futures: futures,
                                       open: options.openMinutes)
            if options.candleOnLine, c.isRunning {
                // The candle's own format ("60:00", not "1:00:00"), as beside the candle.
                let lead = "\(Candle.label(c.minutes)) closes in \(CandleText.timeLeft(c.secondsLeft))"
                return SessionLine(lead: lead, kind: .countdown, notice: ahead, isCandleCountdown: true)
            }
        } else if options.candleCountdown, options.candleMinutes > 0, phase == .regular, let s = session,
           RangeProgress(open: s.open, now: now) == nil,
           let close = Candle.nextClose(after: now, session: s, minutes: options.candleMinutes, hourly: options.hourly,
                                        open: options.openMinutes) {
            // The open's timeframe is over by 09:50, before this countdown starts at 10:00;
            // asked anyway, so the label can't disagree with the close.
            let m = OpenTimeframe.stretch(at: now, session: s, minutes: options.openMinutes)?.minutes ?? options.candleMinutes
            let lead = "\(Candle.label(m)) closes in \(Countdown.format(close.timeIntervalSince(now)))"
            return SessionLine(lead: lead, kind: .countdown, notice: ahead)
        }

        // 4. The session.
        if options.showCountdown, let b = calendar.nextBoundary(after: now) {
            return SessionLine(lead: Countdown.line(to: b, from: now), kind: .countdown, notice: phase != .regular ? ahead : nil)
        }
        // The evening pause on a trading day, from the after-hours close to tonight's
        // overnight open, counts down to it: "Overnight in 42:10".
        if phase == .closed, let s = session, now >= s.afterHoursClose,
           let b = calendar.nextBoundary(after: now), b.kind == .overnightOpen, Day(b.time) == day {
            return SessionLine(lead: Countdown.line(to: b, from: now), kind: .countdown, notice: ahead)
        }
        return SessionLine(lead: phase.lineWord, kind: .status, notice: ahead ?? todayNotice(at: now, phase: phase, session: session, day: day, calendar: calendar))
    }

    /// Why a closed day is closed: "Weekend", the holiday's name, or "Market holiday" for a
    /// closure from the overrides file. Nil on a trading day, except "Weekend" once Friday's
    /// after-hours session has ended (no overnight session runs on a Friday night).
    static func todayNotice(at now: Date, phase: SessionPhase, session: SessionTimes?, day: Day, calendar: NYSECalendar) -> Notice? {
        guard phase == .closed else { return nil }
        if let s = session {
            return day.weekday == 6 && now >= s.afterHoursClose ? Notice("Weekend") : nil
        }
        if day.isWeekend { return Notice("Weekend") }
        guard let rule = calendar.holidayName(day) else { return Notice("Market holiday") }
        let n = HolidayNames.display(rule)
        return Notice(n.full, n.short)
    }

    /// The heads-ups and alerts that sound in `(from, to]`, for the updater's quiet-time
    /// check (session bells and range stages it finds itself).
    public static func otherBells(after from: Date, through to: Date, calendar: NYSECalendar, options: LineOptions) -> [Date] {
        var out: [Date] = []
        if options.headsUpMinutes > 0 {
            let lead = Double(options.headsUpMinutes) * 60
            out += calendar.events(after: from.addingTimeInterval(lead), through: to.addingTimeInterval(lead), stages: [])
                .filter { options.headsUpKinds.contains($0.kind) }
                .map { $0.time.addingTimeInterval(-lead) }
        }
        out += options.alerts.flatMap { $0.times(after: from, through: to, calendar: calendar) }
        return out.sorted()
    }

    /// An unusual day ahead, or nil:
    /// - "Early close 13:00" in pre-market and regular hours of an early-close day;
    /// - "Early close 13:00 today" after midnight before one (overnight session or not);
    /// - from 16:00 on an evening outside regular sessions (after the after-hours close,
    ///   in the overnight session, or on a weekend or holiday), tomorrow's: "Tomorrow early
    ///   close 13:00", "Tomorrow Thanksgiving Day".
    public static func dayNotice(at now: Date, calendar: NYSECalendar) -> Notice? {
        let day = Day(now)
        let session = calendar.session(on: day)
        let phase = calendar.phase(at: now)
        if let s = session, s.isEarlyClose {
            let close = closeText(s)
            switch phase {
            case .preMarket, .regular: return Notice("Early close \(close)")
            case .closed, .overnight:
                if now < s.preMarketOpen { return Notice("Early close \(close) today", "Early close \(close)") }
            default: break
            }
        }
        guard phase == .closed || phase == .overnight, NewYork.calendar.component(.hour, from: now) >= 16 else { return nil }
        let tomorrow = day.adding(days: 1)
        if let t = calendar.session(on: tomorrow), t.isEarlyClose {
            let close = closeText(t)
            return Notice("Tomorrow early close \(close)", nil, "Tmrw early close \(close)")
        }
        if !tomorrow.isWeekend, !calendar.isTradingDay(tomorrow) {
            guard let rule = calendar.holidayName(tomorrow) else {
                // Neither "Tomorrow closed" nor "Market closed tomorrow": after the phase word
                // both said "closed" twice ("Closed · Tomorrow closed"). "No trading" says what
                // is known, that tomorrow isn't a trading day.
                return Notice("No trading tomorrow", nil, "No trading tmrw")
            }
            let n = HolidayNames.display(rule)
            return Notice("Tomorrow \(n.full)", "Tomorrow \(n.short)", "Tmrw \(n.short)")
        }
        return nil
    }

    private static func closeText(_ s: SessionTimes) -> String {
        let c = NewYork.calendar.dateComponents([.hour, .minute], from: s.close)
        return String(format: "%02d:%02d", c.hour ?? 13, c.minute ?? 0)
    }
}
