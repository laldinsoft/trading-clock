import AppKit
import Foundation
import Observation
import TradingClockCore

/// Ticks once a second on the wall-clock boundary, publishes what the view needs,
/// and fires events that fell inside the last tick.
@Observable
@MainActor
final class ClockModel {
    private(set) var now = Date()
    private(set) var phase: SessionPhase = .closed
    private(set) var timeText = "00:00:00"
    private(set) var localTimeText = "00:00"
    /// The line under the clock when the opening-range bar isn't showing: the session
    /// ("Pre-market · Early close 13:00"), or a countdown ("Open in 4:59", "5m closes in
    /// 2:13", "CPI in 3:00"). Decided by `ClockLogic.sessionLine`.
    private(set) var line = SessionLine(lead: "", kind: .status)
    private(set) var nextBoundary: MarketEvent?
    /// The live candle at `now`, worked out afresh on every tick (never counted from a
    /// start); nil while it is switched off.
    private(set) var candle: LiveCandle?
    /// The line for a panel too small for the time beside the candle: it carries the
    /// candle's time left whenever the candle runs. Nil while the candle is off.
    private(set) var candleLine: SessionLine?
    /// Counts natural new candles (consecutive ticks across the shown candle's close); not
    /// after a changed setting, wake, a simulation jump, a clock correction or resting.
    /// The turns into and out of the open's timeframe count: the candle shown before them
    /// closed. (It drove 0.7.0's glow; the just-closed look replaced that.)
    private(set) var candleTurns = 0
    /// Changes whenever the candle doesn't simply run on from the last tick; the view
    /// doesn't animate the fill across a change.
    private(set) var candleEpoch = 0
    /// When the candle shown before this one closed, if this run of ticks saw it close
    /// (a natural turn) within its hold (`CandleText.justClosedLength`); else nil.
    private(set) var candleClosedAt: Date?
    /// The timeframe of the candle that closed at `candleClosedAt`: its hold is 3 s after
    /// a 1-minute candle, 5 s after any other.
    @ObservationIgnored private var candleClosedMinutes = 5
    /// The state the candle timer's look draws from: resting, running, the last seconds
    /// (`closing`) or the seconds after a close (`justClosed`), from `now` each tick.
    private(set) var candleMoment: CandleMoment = .resting
    /// The wall-clock time of the last tick (real, not simulated): the blink counts from it.
    private(set) var candleTickedAt = Date.distantPast
    /// Set on the tick where a hold ends and the candle runs on (real time), for the 0.6 s
    /// ease back; nil on every other tick.
    private(set) var candleEaseFrom: Date?
    /// The candle at the last tick, and whether that tick ran straight on into this one.
    @ObservationIgnored private var lastCandle: LiveCandle?
    @ObservationIgnored private var candleContinuous = false
    /// The candle settings at the last tick: a change breaks the run of ticks.
    @ObservationIgnored private var lastCandleSettings: CandleSettings?
    /// The last close counted as a turn in this run of ticks, so a small step back of the
    /// clock and over the same close again doesn't count it twice (QA r2 G2).
    @ObservationIgnored private var lastCountedClose: Date?
    /// The wall and monotonic clocks at the last tick, to tell a natural tick from a
    /// clock correction.
    @ObservationIgnored private var lastTickWall: Date?
    @ObservationIgnored private var lastTickUptime: TimeInterval?
    /// CME equity index futures hours with the known holidays and the overrides file's.
    private(set) var futures = FuturesCalendar.standard
    private(set) var range: RangeProgress?
    /// The event that just fired; cleared a few seconds later so the view can flash it.
    private(set) var justFired: EventKind?
    private(set) var holidayName: String?
    /// London and Tokyo, as chips beside the session line.
    private(set) var worldChips: [WorldChip] = []

    /// Simulation: added to the real time so transitions can be previewed.
    var offset: TimeInterval = 0 {
        didSet {
            if offset == 0 { simulationEndsAt = nil }
            cursor.reset(); lastChipMinute = nil; candleContinuous = false; tick()
        }
    }
    var isSimulating: Bool { offset != 0 }
    /// Real time at which a one-off simulation goes back to real time by itself.
    private(set) var simulationEndsAt: Date?
    /// Whole seconds until the simulation ends by itself, for the badge.
    private(set) var simulationSecondsLeft: Int?
    /// Snapshots for documentation are simulated but should not carry the badge.
    var hidesSimulationBadge = false

    var calendar = NYSECalendar()
    /// What the overrides file loaded, or why it didn't, for Settings.
    private(set) var overridesStatus = ""
    /// Keeps macOS from napping the app, so the one-second tick (and the bells) stay on time
    /// while the clock is hidden or covered.
    private var activity: NSObjectProtocol?
    private var lastChipMinute: Int?
    let sync = CalendarSync()
    let worldSync = WorldHolidaySync()
    /// London and Tokyo with their manual and online overrides applied.
    private(set) var worldMarkets = WorldMarket.all
    let settings: AppSettings
    let sounds: SoundPlayer
    private var timer: DispatchSourceTimer?
    /// The last tick, for ringing each bell once; reset across sleep and simulation jumps.
    private(set) var cursor = FiringCursor()
    private var sleepObservers: [NSObjectProtocol] = []

    private let nyFormatter: DateFormatter = {
        let f = DateFormatter()
        f.calendar = NewYork.calendar; f.timeZone = NewYork.timeZone
        f.locale = Locale(identifier: "en_US_POSIX"); f.dateFormat = "HH:mm:ss"
        return f
    }()
    private let nyShortFormatter: DateFormatter = {
        let f = DateFormatter()
        f.calendar = NewYork.calendar; f.timeZone = NewYork.timeZone
        f.locale = Locale(identifier: "en_US_POSIX"); f.dateFormat = "HH:mm"
        return f
    }()
    private let localFormatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX"); f.dateFormat = "HH:mm"
        return f
    }()

    init(settings: AppSettings) {
        self.settings = settings
        self.sounds = SoundPlayer(settings: settings)
        sync.onChange = { [weak self] in self?.reloadCalendar() }
        worldSync.onChange = { [weak self] in self?.reloadCalendar() }
        reloadCalendar()
        tick()
    }

    /// Manual overrides file plus whatever the online checks last returned.
    func reloadCalendar() {
        let file = CalendarOverridesFile.load()
        overridesStatus = file.status
        calendar = NYSECalendar(overrides: file.contents.nyse.merged(with: sync.remote))
        futures = FuturesCalendar(overrides: file.contents.futures)
        let manual = file.contents.world
        worldMarkets = WorldMarket.Exchange.allCases.map { e in
            WorldMarket(e, overrides: (manual[e] ?? .init()).layered(over: worldSync.remote[e] ?? .init()))
        }
        lastChipMinute = nil
        tick()
    }

    /// Recomputes the chips now, after a market is switched on or off in Settings.
    func refreshChips() { lastChipMinute = nil; tick() }

    /// The Mac is about to sleep: nothing rings until it has woken and ticked once.
    func systemWillSleep() { cursor.suspend() }
    /// The Mac woke: bells that fell while it slept stay silent (as in 0.3.0).
    func systemDidWake() { cursor.resume(); candleContinuous = false }

    func start() {
        activity = ProcessInfo.processInfo.beginActivity(options: [.userInitiatedAllowingIdleSystemSleep],
                                                         reason: "Rings the market bells on time")
        let ws = NSWorkspace.shared.notificationCenter
        sleepObservers = [
            ws.addObserver(forName: NSWorkspace.willSleepNotification, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.systemWillSleep() }
            },
            ws.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.systemDidWake() }
            },
        ]
        let t = DispatchSource.makeTimerSource(queue: .main)
        // Fire just after each whole second so the displayed second is always fresh.
        let next = ceil(Date().timeIntervalSince1970) + 0.02
        t.schedule(wallDeadline: DispatchWallTime(timespec: wallTimespec(next)), repeating: 1.0, leeway: .milliseconds(5))
        t.setEventHandler { [weak self] in self?.tick() }
        t.resume()
        timer = t
        sync.start()
        worldSync.start()
    }

    func stop() {
        timer?.cancel(); timer = nil
        if let activity { ProcessInfo.processInfo.endActivity(activity) }
        activity = nil
    }

    /// Jump the simulated clock to `seconds` before `kind` on the next day it happens.
    /// Unless `staysSimulated`, it returns to real time by itself shortly after the event,
    /// so one menu click can't leave the clock wrong and the real bells silent.
    func simulate(_ kind: EventKind, secondsBefore seconds: TimeInterval = 10, staysSimulated: Bool = false) {
        let real = Date()
        var day = Day(real)
        for _ in 0..<30 {
            if let e = calendar.events(on: day).first(where: { $0.kind == kind && $0.time > real }) {
                offset = e.time.addingTimeInterval(-seconds).timeIntervalSince(real)
                simulationEndsAt = staysSimulated ? nil : real.addingTimeInterval(seconds + ClockLogic.simulationLinger)
                tick()
                return
            }
            day = day.adding(days: 1)
        }
    }

    func stopSimulating() { tourTask?.cancel(); tourTask = nil; offset = 0 }

    private var tourTask: Task<Void, Never>?
    var isTouring: Bool { tourTask != nil }

    /// Walks the day in about two minutes: each event ten seconds out, then a pause
    /// to see the state it leaves behind, then real time again. It ends with the evening
    /// pause and the overnight open.
    func tour() {
        tourTask?.cancel()
        let steps: [(EventKind, TimeInterval)] = [
            (.preMarketOpen, 8), (.open, 10), (.rangeStage(minutes: 5), 8), (.rangeStage(minutes: 10), 8),
            (.rangeStage(minutes: 15), 8), (.rangeStage(minutes: 30), 8), (.close, 8), (.afterHoursClose, 8),
            (.overnightOpen, 8),
        ]
        tourTask = Task { [weak self] in
            for (kind, lead) in steps {
                guard let self, !Task.isCancelled else { return }
                self.simulate(kind, secondsBefore: lead, staysSimulated: true)
                try? await Task.sleep(for: .seconds(lead + 7))
            }
            guard let self, !Task.isCancelled else { return }
            self.tourTask = nil
            self.offset = 0
        }
    }

    /// One tick of the clock. `real` and `uptime` are the wall clock and the monotonic
    /// clock; tests pass their own to run consecutive ticks or a clock correction.
    func tick(real: Date = Date(), uptime: TimeInterval = ProcessInfo.processInfo.systemUptime) {
        // A tick follows on naturally when the wall clock moved as far as the monotonic
        // clock did, and soon: not after the Mac's clock was set or corrected (QA G1).
        if let lw = lastTickWall, let lu = lastTickUptime {
            let wall = real.timeIntervalSince(lw), mono = uptime - lu
            if abs(wall - mono) > 0.5 || mono > 5 || mono < 0 { candleContinuous = false }
        }
        lastTickWall = real; lastTickUptime = uptime
        if let end = simulationEndsAt {
            if real >= end, tourTask == nil { stopSimulating(); return }
            simulationSecondsLeft = max(0, Int(end.timeIntervalSince(real).rounded(.up)))
        } else {
            simulationSecondsLeft = nil
        }
        let now = real.addingTimeInterval(offset)
        self.now = now

        timeText = settings.showSeconds ? nyFormatter.string(from: now) : nyShortFormatter.string(from: now)
        localFormatter.timeZone = .current
        localTimeText = localFormatter.string(from: now)

        let day = Day(now)
        let session = calendar.session(on: day)
        phase = calendar.phase(at: now)
        holidayName = session == nil && !day.isWeekend ? calendar.holidayName(day) : nil
        range = session.flatMap { RangeProgress(open: $0.open, now: now) }
        nextBoundary = calendar.nextBoundary(after: now)
        let options = settings.lineOptions
        line = ClockLogic.sessionLine(at: now, calendar: calendar, options: options, futures: futures)
        updateCandle(now: now, real: real, options: options)
        // The chips change on whole minutes (their times and minute countdowns), so they
        // are rebuilt once a minute, and at once when the calendar or the settings change.
        let minute = Int(floor(now.timeIntervalSince1970 / 60))
        if minute != lastChipMinute {
            lastChipMinute = minute
            worldChips = worldMarkets.filter(settings.shows).map { WorldChip(market: $0, now: now) }
        }

        // Nothing rings for time asleep or skipped by a simulation jump (the cursor is
        // reset then); a late tick while running still rings what it covered.
        let calendar = self.calendar
        let fired = cursor.advance(to: now) { ClockLogic.firings(after: $0, through: $1, calendar: calendar, options: options) }
        for firing in fired {
            switch firing {
            case .event(let kind): fire(kind)
            case .candleTick: sounds.candleTick()
            case .headsUp(let kind):
                NSLog("Trading Clock: heads-up for %@", kind.title)
                sounds.headsUp()
            case .alert(let a):
                NSLog("Trading Clock: alert %@", a.title)
                sounds.alert(a)
            }
        }
    }

    /// The candle, the small-panel line, and whether this tick turned a candle over.
    private func updateCandle(now: Date, real: Date, options: LineOptions) {
        guard options.liveCandle else {
            candle = nil; candleLine = nil; lastCandle = nil; candleContinuous = false
            candleClosedAt = nil; candleMoment = .resting; lastCandleSettings = nil; candleEaseFrom = nil
            return
        }
        let c = CandleClock.candle(at: now, calendar: calendar, minutes: options.candleMinutes, hourly: options.hourly,
                                   hours: options.candleHours, futures: futures, open: options.openMinutes)
        var small = options
        small.candleOnLine = true
        candleLine = ClockLogic.sessionLine(at: now, calendar: calendar, options: small, futures: futures)
        let settingsNow = CandleSettings(options)
        let continuous = candleContinuous && lastCandleSettings == settingsNow
        let natural = continuous && lastCandle?.isRunning == true && c.isRunning
        // A natural turn: the candle shown at the last tick closed since. Its close, not the
        // new candle's start: at the handover from the open's timeframe the new candle
        // started earlier (09:45 at 09:46), and an hourly candle that gave way at 09:30
        // hadn't closed then.
        if natural, let prev = lastCandle, let end = prev.end, end <= now, end != lastCountedClose {
            candleTurns += 1
            candleClosedAt = end
            candleClosedMinutes = prev.minutes
            lastCountedClose = end
        } else if !natural {
            // After a jump, wake or correction the same close may come round again (a second
            // simulation of the open): it counts then.
            candleClosedAt = nil
            lastCountedClose = nil
        }
        if let t = candleClosedAt, now.timeIntervalSince(t) >= CandleText.justClosedLength(after: candleClosedMinutes) {
            candleClosedAt = nil
        }
        let previousMoment = candleMoment
        candleMoment = CandleText.moment(c, now: now, closedAt: candleClosedAt, closedMinutes: candleClosedMinutes)
        // Anything but the same candle running on (a new candle, a timeframe change, a
        // jump, wake, a clock correction, resting) starts a new epoch: the view never
        // animates the fill across one (QA's motion note: 5 → 10 min keeps the start).
        let runsOn = natural && lastCandle?.start == c.start && lastCandle?.end == c.end
        if !runsOn { candleEpoch &+= 1 }
        // The hold ended with the same candle running on: ease back from this tick. Any
        // other way out of it (a jump, a changed setting, rest) changes at once.
        candleEaseFrom = runsOn && previousMoment == .justClosed && candleMoment == .running ? real : nil
        candleTickedAt = real
        candle = c
        lastCandle = c
        lastCandleSettings = settingsNow
        candleContinuous = true
    }

    /// The settings that decide which candle shows.
    private struct CandleSettings: Equatable {
        let minutes: Int, open: Int, hourly: HourlyAlignment, hours: CandleHours
        init(_ o: LineOptions) { minutes = o.candleMinutes; open = o.openMinutes; hourly = o.hourly; hours = o.candleHours }
    }

    private func fire(_ kind: EventKind) {
        NSLog("Trading Clock: %@ at %@", kind.title, nyFormatter.string(from: now))
        sounds.announce(kind)
        justFired = kind
        DispatchQueue.main.asyncAfter(deadline: .now() + 4) { [weak self] in
            if self?.justFired == kind { self?.justFired = nil }
        }
    }
}

/// One market chip: "● LDN closes 11:30 · 3h 15m".
struct WorldChip: Equatable, Identifiable {
    let id: String
    let state: WorldMarket.Status.State
    let label: String
    let countdown: String?

    init(market: WorldMarket, now: Date) {
        id = market.id
        (state, label, countdown) = market.chipParts(at: now)
    }
}

private func wallTimespec(_ interval: TimeInterval) -> timespec {
    var ts = timespec()
    ts.tv_sec = Int(interval)
    ts.tv_nsec = Int((interval - floor(interval)) * 1_000_000_000)
    return ts
}

/// `~/Library/Application Support/TradingClock/calendar-overrides.json`
enum CalendarOverridesFile {
    static var url: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("TradingClock/calendar-overrides.json")
    }

    /// The file's NYSE lists and the optional `"london"` and `"tokyo"` objects (where
    /// `earlyClose` means 12:30 in London, morning only in Tokyo), and a line saying what
    /// loaded or why nothing did. An unreadable file loads nothing, as before, but says so.
    static func load() -> (contents: OverridesFile, status: String) {
        guard FileManager.default.fileExists(atPath: url.path) else { return (OverridesFile(), "No overrides file") }
        do {
            let file = try OverridesFile.parse(try Data(contentsOf: url))
            return (file, file.summary)
        } catch {
            return (OverridesFile(), "Not loaded: \(error.localizedDescription)")
        }
    }
}
