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
    /// 0 = off; otherwise a soft tick at every N-minute candle close during regular hours.
    var candleTickMinutes: Int { didSet { d.set(candleTickMinutes, forKey: "candleTickMinutes") } }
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
                polygonKeyError = "Couldn't save the key: \(error.localizedDescription)"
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
    private var silentEvents: Set<String> { didSet { d.set(Array(silentEvents), forKey: "silentEvents") } }
    private var spokenEvents: Set<String> { didSet { d.set(Array(spokenEvents), forKey: "spokenEvents") } }

    /// `AppSettings.shared` in the app; tests pass their own defaults suite and key store.
    init(defaults: UserDefaults = .standard, secret: SecretStore = KeychainSecret.polygonKey) {
        d = defaults
        self.secret = secret
        d.register(defaults: ["volume": 0.5, "opacity": 0.85, "showLocalTime": true, "showSeconds": true, "showInfoLine": true,
                              "autoCheckUpdates": true, "autoInstallUpdates": true,
                              "spokenEvents": EventKind.allCases.filter(\.speaksByDefault).map(\.key)])
        volume = d.double(forKey: "volume")
        muted = d.bool(forKey: "muted")
        opacity = d.double(forKey: "opacity")
        clickThrough = d.bool(forKey: "clickThrough")
        showLocalTime = d.bool(forKey: "showLocalTime")
        showSeconds = d.bool(forKey: "showSeconds")
        showInfoLine = d.bool(forKey: "showInfoLine")
        showCountdown = d.bool(forKey: "showCountdown")
        candleTickMinutes = d.integer(forKey: "candleTickMinutes")
        polygonAPIKey = PolygonKey.migrate(defaults: d, store: secret)
        checkWorldHolidays = d.bool(forKey: "checkWorldHolidays")
        autoCheckUpdates = d.bool(forKey: "autoCheckUpdates")
        autoInstallUpdates = d.bool(forKey: "autoInstallUpdates")
        hiddenMarkets = Set(d.stringArray(forKey: "hiddenMarkets") ?? [])
        silentEvents = Set(d.stringArray(forKey: "silentEvents") ?? [])
        spokenEvents = Set(d.stringArray(forKey: "spokenEvents") ?? [])
    }

    func shows(_ market: WorldMarket) -> Bool { !hiddenMarkets.contains(market.id) }
    func setShows(_ market: WorldMarket, _ on: Bool) { if on { hiddenMarkets.remove(market.id) } else { hiddenMarkets.insert(market.id) } }
    func chimes(_ kind: EventKind) -> Bool { !silentEvents.contains(kind.key) }
    func setChimes(_ kind: EventKind, _ on: Bool) { if on { silentEvents.remove(kind.key) } else { silentEvents.insert(kind.key) } }
    func speaks(_ kind: EventKind) -> Bool { spokenEvents.contains(kind.key) }
    func setSpeaks(_ kind: EventKind, _ on: Bool) { if on { spokenEvents.insert(kind.key) } else { spokenEvents.remove(kind.key) } }
}
