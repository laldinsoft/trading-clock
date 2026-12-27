import Foundation
import Observation
import TradingClockCore

/// User preferences, persisted in UserDefaults as they change.
@Observable
@MainActor
final class AppSettings {
    static let shared = AppSettings()
    private let d: UserDefaults

    var volume: Double { didSet { d.set(volume, forKey: "volume") } }
    var muted: Bool { didSet { d.set(muted, forKey: "muted") } }
    var opacity: Double { didSet { d.set(opacity, forKey: "opacity") } }
    var clickThrough: Bool { didSet { d.set(clickThrough, forKey: "clickThrough") } }
    var showLocalTime: Bool { didSet { d.set(showLocalTime, forKey: "showLocalTime") } }
    var showSeconds: Bool { didSet { d.set(showSeconds, forKey: "showSeconds") } }
    var showInfoLine: Bool { didSet { d.set(showInfoLine, forKey: "showInfoLine") } }
    /// Countdown to the next boundary instead of the session name.
    var showCountdown: Bool { didSet { d.set(showCountdown, forKey: "showCountdown") } }
    /// The candle timeframe in minutes (`Candle.choices`: 1, 2, 3, 5, 10, 15, 30 or 60),
    /// shared by the live candle, the tick and the countdown.
    var candleMinutes: Int { didSet { d.set(candleMinutes, forKey: "candleMinutes") } }
    /// 0 = off (the default); otherwise the timeframe from the 09:30 open until its candle
    /// running at 09:45 closes (`OpenTimeframe.choices`: 1, 2, 3, 5, 10 or 15).
    var openCandleMinutes: Int { didSet { d.set(openCandleMinutes, forKey: "openCandleMinutes") } }
    /// A soft tick at each candle close during regular hours.
    var candleTick: Bool { didSet { d.set(candleTick, forKey: "candleTick") } }
    /// In regular hours, after the opening range, the line counts to the next candle close.
    var candleCountdown: Bool { didSet { d.set(candleCountdown, forKey: "candleCountdown") } }
    /// The live candle beside the clock. Off unless turned on.
    var liveCandle: Bool { didSet { d.set(liveCandle, forKey: "liveCandle") } }
    /// When the live candle runs outside the US stock sessions: not at all, while CME
    /// equity index futures trade (the default), or always.
    var candleHours: CandleHours { didSet { d.set(candleHours.rawValue, forKey: "candleHours") } }
    /// Where hourly candles start, for the candle, the tick and the countdown: on the
    /// clock hour unless changed.
    var hourlyAlignment: HourlyAlignment { didSet { d.set(hourlyAlignment.rawValue, forKey: "hourlyAlignment") } }
    /// 0 = off; otherwise minutes of warning before the open, the close and the after-hours close.
    var headsUpMinutes: Int { didSet { d.set(headsUpMinutes, forKey: "headsUpMinutes") } }
    /// The heads-up also comes before the overnight open at 21:00. Off unless turned on.
    var headsUpOvernight: Bool { didSet { d.set(headsUpOvernight, forKey: "headsUpOvernight") } }
    /// The user's own alerts, as JSON.
    var customAlerts: [CustomAlert] {
        didSet { if let data = try? JSONEncoder().encode(customAlerts) { d.set(data, forKey: "customAlerts") } }
    }
    static let maxAlerts = CustomAlert.maxCount
    /// Polygon.io key for the optional online holiday check; empty means off. Kept in
    /// the Keychain, not the preferences.
    ///
    /// A change is kept only once the Keychain has it. If saving (or clearing) fails, the
    /// field goes back to the last saved key and `polygonKeyError` says why; there is no
    /// plain-text fallback. A saved change also retires 0.3.0's plain-text copy, so a
    /// key the user cleared or replaced can't come back from it at the next launch.
    var polygonAPIKey: String {
        didSet {
            guard !revertingKey, polygonAPIKey != oldValue else { return }
            do {
                try secret.write(polygonAPIKey)
                polygonKeyError = nil
                d.removeObject(forKey: PolygonKey.legacyDefaultsKey)
            } catch {
                polygonKeyError = "The key wasn't changed. Keychain error: \(error.localizedDescription)"
                // @Observable makes this a computed property, so setting it here runs
                // this observer again; the flag stops that.
                revertingKey = true
                polygonAPIKey = oldValue
                revertingKey = false
            }
        }
    }
    @ObservationIgnored private var revertingKey = false
    /// Why the last change to the key wasn't saved, for Settings; nil when it was.
    private(set) var polygonKeyError: String?
    private let secret: SecretStore
    /// Daily check of the GOV.UK and Japanese Cabinet Office holiday lists.
    var checkWorldHolidays: Bool { didSet { d.set(checkWorldHolidays, forKey: "checkWorldHolidays") } }
    /// Look for a newer release at launch and about once a day.
    var autoCheckUpdates: Bool { didSet { d.set(autoCheckUpdates, forKey: "autoCheckUpdates") } }
    /// Install what the check finds (outside regular hours) and relaunch, without asking.
    var autoInstallUpdates: Bool { didSet { d.set(autoInstallUpdates, forKey: "autoInstallUpdates") } }
    /// World markets whose chip is switched off, by id ("LDN", "TYO").
    private var hiddenMarkets: Set<String> { didSet { d.set(Array(hiddenMarkets), forKey: "hiddenMarkets") } }
    /// Bells that chime unless switched off, by key.
    private var silentEvents: Set<String> { didSet { d.set(Array(silentEvents), forKey: "silentEvents") } }
    /// Bells that stay quiet unless switched on (`EventKind.chimesByDefault` false: the
    /// overnight open), by key. A separate list, so the default holds for anyone who has
    /// already saved `silentEvents`.
    private var chimedEvents: Set<String> { didSet { d.set(Array(chimedEvents), forKey: "chimedEvents") } }
    private var spokenEvents: Set<String> { didSet { d.set(Array(spokenEvents), forKey: "spokenEvents") } }

    /// `AppSettings.shared` in the app; tests pass their own defaults suite and key store.
    init(defaults: UserDefaults = .standard, secret: SecretStore = KeychainSecret.polygonKey) {
        d = defaults
        self.secret = secret
        d.register(defaults: ["volume": 0.5, "opacity": 0.85, "showLocalTime": true, "showSeconds": true, "showInfoLine": true,
                              "autoCheckUpdates": true, "autoInstallUpdates": true,
                              // Omer, 2 Dec: heads-up on at 5 minutes, candle countdown on. Registered
                              // defaults only apply where nothing is stored, so saved choices stay.
                              "headsUpMinutes": 5, "candleCountdown": true,
                              "spokenEvents": EventKind.allCases.filter(\.speaksByDefault).map(\.key)])
        volume = d.double(forKey: "volume")
        muted = d.bool(forKey: "muted")
        opacity = d.double(forKey: "opacity")
        clickThrough = d.bool(forKey: "clickThrough")
        showLocalTime = d.bool(forKey: "showLocalTime")
        showSeconds = d.bool(forKey: "showSeconds")
        showInfoLine = d.bool(forKey: "showInfoLine")
        showCountdown = d.bool(forKey: "showCountdown")
        (candleMinutes, candleTick) = Self.migrateCandle(d)
        let open = d.integer(forKey: "openCandleMinutes")
        openCandleMinutes = OpenTimeframe.choices.contains(open) ? open : 0
        candleCountdown = d.bool(forKey: "candleCountdown")
        liveCandle = d.bool(forKey: "liveCandle")
        candleHours = d.string(forKey: "candleHours").flatMap(CandleHours.init(rawValue:)) ?? .stocksAndFutures
        hourlyAlignment = d.string(forKey: "hourlyAlignment").flatMap(HourlyAlignment.init(rawValue:)) ?? .clockHour
        headsUpMinutes = HeadsUp.choices.contains(d.integer(forKey: "headsUpMinutes")) ? d.integer(forKey: "headsUpMinutes") : 0
        headsUpOvernight = d.bool(forKey: "headsUpOvernight")
        // Checked before anything uses them: bad records dropped, ids unique, at most 20.
        customAlerts = CustomAlert.load(d.data(forKey: "customAlerts"))
        polygonAPIKey = PolygonKey.migrate(defaults: d, store: secret)
        checkWorldHolidays = d.bool(forKey: "checkWorldHolidays")
        autoCheckUpdates = d.bool(forKey: "autoCheckUpdates")
        autoInstallUpdates = d.bool(forKey: "autoInstallUpdates")
        hiddenMarkets = Set(d.stringArray(forKey: "hiddenMarkets") ?? [])
        silentEvents = Set(d.stringArray(forKey: "silentEvents") ?? [])
        chimedEvents = Set(d.stringArray(forKey: "chimedEvents") ?? [])
        spokenEvents = Set(d.stringArray(forKey: "spokenEvents") ?? [])
    }

    /// 0.3.0 kept one number, `candleTickMinutes` (0 = off, 5 or 15). It becomes a
    /// timeframe and an on/off tick; the old key is left for an older copy to read.
    static func migrateCandle(_ d: UserDefaults) -> (minutes: Int, tick: Bool) {
        if d.object(forKey: "candleMinutes") != nil {
            let m = d.integer(forKey: "candleMinutes")
            return (Candle.choices.contains(m) ? m : 5, d.bool(forKey: "candleTick"))
        }
        let old = d.integer(forKey: "candleTickMinutes")
        let result = (Candle.choices.contains(old) ? old : 5, old > 0)
        d.set(result.0, forKey: "candleMinutes")
        d.set(result.1, forKey: "candleTick")
        return result
    }

    /// What the clock's firing and line logic needs from here.
    var lineOptions: LineOptions {
        LineOptions(headsUpMinutes: headsUpMinutes, headsUpOvernight: headsUpOvernight, candleMinutes: candleMinutes,
                    candleTick: candleTick, candleCountdown: candleCountdown, showCountdown: showCountdown, alerts: customAlerts,
                    liveCandle: liveCandle, hourly: hourlyAlignment, candleHours: candleHours, openMinutes: openCandleMinutes)
    }

    /// Every timeframe the candle can show (`LineOptions.candleTimeframes`), for sizing.
    var candleTimeframes: [Int] { LineOptions(candleMinutes: candleMinutes, openMinutes: openCandleMinutes).candleTimeframes }

    func shows(_ market: WorldMarket) -> Bool { !hiddenMarkets.contains(market.id) }
    func setShows(_ market: WorldMarket, _ on: Bool) { if on { hiddenMarkets.remove(market.id) } else { hiddenMarkets.insert(market.id) } }
    func chimes(_ kind: EventKind) -> Bool {
        kind.chimesByDefault ? !silentEvents.contains(kind.key) : chimedEvents.contains(kind.key)
    }
    func setChimes(_ kind: EventKind, _ on: Bool) {
        if kind.chimesByDefault {
            if on { silentEvents.remove(kind.key) } else { silentEvents.insert(kind.key) }
        } else {
            if on { chimedEvents.insert(kind.key) } else { chimedEvents.remove(kind.key) }
        }
    }
    func speaks(_ kind: EventKind) -> Bool { spokenEvents.contains(kind.key) }
    func setSpeaks(_ kind: EventKind, _ on: Bool) { if on { spokenEvents.insert(kind.key) } else { spokenEvents.remove(kind.key) } }
}
