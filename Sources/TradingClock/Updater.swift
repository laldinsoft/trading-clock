import AppKit
import Foundation
import Observation
import TradingClockCore

// Ported from Curtain's updater after its QA (Curtain 0.4.0), with Trading Clock's gate in
// place of the curtain's.

/// What the updater needs from the outside, so its order of operations can be tested
/// with stand-ins.
@MainActor
protocol UpdateBackend: AnyObject {
    func fetchRelease() async throws -> ReleaseInfo
    /// Download, verify and stage; the installed app is untouched.
    func prepare(_ release: ReleaseInfo, current: AppVersion?) async throws -> UpdateInstaller.Staged
    /// Check the staged app again. Slow (signature and Gatekeeper), so it runs before
    /// the final go-ahead. Returns the staged folder as verified.
    func reverify(_ staged: UpdateInstaller.Staged) async throws -> UpdateInstaller.Verified
    /// Only the exchange. Quick and synchronous: called straight after the final go-ahead.
    /// Refuses a staged folder other than the one `reverify` checked.
    func swap(_ staged: UpdateInstaller.Staged, verified: UpdateInstaller.Verified) throws
    /// After an exchange, moves what came out to the Trash; otherwise removes the staging.
    @discardableResult
    func discard(_ staged: UpdateInstaller.Staged, committed: Bool) -> UpdateInstaller.Cleanup
    func checkReplaceable() throws
    /// Starts the new copy and quits. False if it couldn't, leaving this process running.
    func relaunch() -> Bool
}

/// How an offer window was answered.
enum OfferAnswer: Equatable, Sendable {
    /// Install and Relaunch.
    case install
    /// Not Now, or Release Notes: the user's own choice not to install now.
    case later
}

/// Asks before anything visible happens; replaced in tests.
@MainActor
protocol UpdatePrompts: AnyObject {
    func inform(_ title: String, _ text: String)
    func offer(_ release: ReleaseInfo, current: AppVersion?) -> OfferAnswer
}

/// Checks GitHub Releases for a newer Trading Clock at launch and about once a day,
/// and with "Check for Updates…".
///
/// One operation at a time: a check, an offer or an install holds `busy`, and the other
/// waits its turn (it is refused, not queued).
///
/// Nothing installs or relaunches during a simulation or the tour, or within ten minutes of
/// any bell (`canAct`), whoever asked:
/// - an install the user clicks goes in as soon as it is downloaded and verified, if `canAct`;
///   otherwise the click is held for that version and goes in once `canAct` again;
/// - an automatic install also waits until outside regular hours (`isQuiet`), and for the last
///   check to have succeeded;
/// - Not Now withdraws a held click, and for a day (also after a restart) holds back an
///   automatic install of that version.
/// Each install prepares in the background, then asks again, on the main actor and with
/// nothing awaited in between, whether it may swap and relaunch. If not, the verified update
/// stays staged and goes in at the next minute that allows it.
@Observable
@MainActor
final class Updater {
    enum State: Equatable {
        case idle, checking, upToDate, available(AppVersion), downloading(AppVersion), ready(AppVersion), failed(String)
        /// Swapped in; this process is still the old copy until it restarts.
        case installed(AppVersion)
    }

    private(set) var state: State = .idle
    private(set) var lastChecked: Date? { didSet { defaults.set(lastChecked, forKey: "lastUpdateCheck") } }
    /// A newer release found by the last check.
    private(set) var pending: ReleaseInfo?
    /// A newer release downloaded and verified, waiting for its moment (or a click).
    private(set) var staged: UpdateInstaller.Staged?
    /// The last check succeeded (a waiting copy is then always that check's release). False
    /// after a failed check, whatever is downloaded later: a waiting copy then goes in only on
    /// a fresh click, until a check succeeds.
    private(set) var confirmed = false
    /// The version the user clicked Install for. If it couldn't go in at once (a bell near, a
    /// simulation or the tour), it goes in once it may, even with automatic installs off.
    private(set) var approval: AppVersion?
    var approved: Bool { approval != nil }
    /// Not Now, per version: when each was declined (UserDefaults `declinedUpdates`, so it
    /// outlasts a restart). For a day the version isn't installed by itself; a click on
    /// Install for that version ends it.
    static let declineHold: TimeInterval = 24 * 3600
    private var declines: [String: Date] {
        get { defaults.dictionary(forKey: "declinedUpdates") as? [String: Date] ?? [:] }
        set { defaults.set(newValue.filter { isWithinHold($0.value) }, forKey: "declinedUpdates") }
    }
    private func isWithinHold(_ at: Date) -> Bool { now().timeIntervalSince(at) < Self.declineHold }
    /// Whether the user said Not Now to `version` within the last day.
    func isDeclined(_ version: AppVersion) -> Bool { declines[version.description].map(isWithinHold) ?? false }
    /// A version that `allowed` would let go in by itself, apart from the gate.
    private func installsByItself(_ v: AppVersion) -> Bool {
        approval == v || (autoInstall() && !isDeclined(v))
    }
    /// A check, an offer or an install is running.
    private(set) var busy = false
    /// The version swapped in on disk. Once set, nothing else is checked or exchanged:
    /// the app is relaunching, or must be reopened by hand.
    private(set) var installed: AppVersion?
    /// Where the copy an update replaced was left, when the Trash refused it. Kept across the
    /// restart, and shown until nothing is at that path any more.
    private(set) var leftover: String? { didSet { defaults.set(leftover, forKey: "updateLeftover") } }

    let current: AppVersion?
    private let defaults: UserDefaults
    private let backend: UpdateBackend
    private let prompts: UpdatePrompts
    /// Whether automatic checks and installs are on.
    var autoCheck: () -> Bool
    var autoInstall: () -> Bool
    /// No simulation or tour, ten minutes clear of any bell: any install, the user's too.
    var canAct: () -> Bool
    /// `canAct`, and outside regular hours: an automatic install.
    var isQuiet: () -> Bool
    /// The wall clock, for the daily check and Not Now; tests move it.
    var now: () -> Date = Date.init
    @ObservationIgnored private var timer: Timer?

    init(backend: UpdateBackend, prompts: UpdatePrompts, current: AppVersion?, defaults: UserDefaults = .standard,
         autoCheck: @escaping () -> Bool, autoInstall: @escaping () -> Bool,
         canAct: @escaping () -> Bool, isQuiet: @escaping () -> Bool) {
        self.backend = backend
        self.prompts = prompts
        self.current = current
        self.defaults = defaults
        self.autoCheck = autoCheck
        self.autoInstall = autoInstall
        self.canAct = canAct
        self.isQuiet = isQuiet
        lastChecked = defaults.object(forKey: "lastUpdateCheck") as? Date
        leftover = defaults.string(forKey: "updateLeftover").flatMap { Self.mayExist($0) ? $0 : nil }
    }

    /// The app's own updater: GitHub, the real installer, alerts, the clock's calendar.
    static func live(settings: AppSettings, model: ClockModel) -> Updater {
        let current = AppVersion(Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "")
        return Updater(
            backend: LiveUpdateBackend(current: current), prompts: AlertPrompts(), current: current,
            autoCheck: { settings.autoCheckUpdates },
            autoInstall: { settings.autoCheckUpdates && settings.autoInstallUpdates },
            canAct: { mayRelaunch(at: Date(), model: model, options: settings.lineOptions, automatic: false) },
            isQuiet: { mayRelaunch(at: Date(), model: model, options: settings.lineOptions, automatic: true) })
    }

    /// The clock's gate at `now`: no simulation or tour, and no bell within ten minutes either
    /// side (heads-ups and the user's own alerts are bells too); for an automatic install, also
    /// outside regular hours.
    static func mayRelaunch(at now: Date, model: ClockModel, options: LineOptions, automatic: Bool) -> Bool {
        guard !model.isSimulating, !model.isTouring else { return false }
        let m = UpdateTiming.margin
        let others = ClockLogic.otherBells(after: now.addingTimeInterval(-m), through: now.addingTimeInterval(m),
                                           calendar: model.calendar, options: options)
        return automatic
            ? UpdateTiming.isQuiet(at: now, calendar: model.calendar, otherBells: others)
            : UpdateTiming.isClearOfBells(at: now, calendar: model.calendar, otherBells: others)
    }

    var statusText: String {
        guard let leftover, Self.mayExist(leftover) else { return stateText }
        return "\(stateText) · the previous version didn't go to the Trash and may still be at \(leftover)"
    }

    /// False only when nothing is certainly at `path`; a lookup that fails otherwise counts as there.
    nonisolated static func mayExist(_ path: String) -> Bool {
        var st = stat()
        return lstat(path, &st) == 0 || errno != ENOENT
    }

    private var stateText: String {
        let checked = lastChecked.map { " · checked \($0.formatted(date: .abbreviated, time: .shortened))" } ?? ""
        switch state {
        case .idle: return autoCheck() ? "Version \(current?.description ?? "?")\(checked)" : "Automatic checks are off\(checked)"
        case .checking: return "Checking…"
        case .upToDate: return "Up to date (\(current?.description ?? "?"))\(checked)"
        case .available(let v): return "Version \(v) is available\(checked)"
        case .downloading(let v): return "Downloading \(v)…"
        case .ready(let v):
            if !confirmed { return "Version \(v) is ready · waits for the next successful check, or install it now" }
            if approval == v { return "Version \(v) is ready and installs once no bell is near and no simulation or tour is running" }
            guard installsByItself(v) else { return "Version \(v) is ready to install" }
            return "Version \(v) is ready and installs outside regular hours, clear of any bell"
        case .failed(let why): return "Failed: \(why)"
        case .installed(let v): return "Version \(v) is installed · quit and reopen Trading Clock to use it"
        }
    }

    // MARK: Schedule

    func start() {
        // No cleanup of earlier runs here: see UpdateInstaller.workPrefix.
        timer?.invalidate()
        // Every minute: a due check, then a staged update if the moment allows.
        timer = Timer.scheduledTimer(withTimeInterval: 60, repeats: true) { [weak self] _ in
            Task { @MainActor in await self?.tick() }
        }
        // At launch, once the clock has settled.
        DispatchQueue.main.asyncAfter(deadline: .now() + 30) { [weak self] in
            guard let self, self.autoCheck() else { return }
            Task { await self.check(userInitiated: false) }
        }
    }

    /// A due check runs first, so a copy that has waited past a check can't go in on stale
    /// information; then a waiting copy goes in if it may. After a failed check the waiting
    /// copy isn't confirmed, so it waits, and the check is retried hourly instead of daily.
    func tick() async {
        guard !busy, installed == nil else { return }
        if checkIsDue { await check(userInitiated: false) }
        guard !busy, installed == nil else { return }
        if staged != nil { await commitIfAllowed(userInitiated: false) }
    }

    static let unconfirmedRetry: TimeInterval = 3600

    /// An automatic check is due: daily, or hourly while a waiting copy is unconfirmed.
    private var checkIsDue: Bool {
        let interval: TimeInterval = staged != nil && !confirmed ? Self.unconfirmedRetry : 24 * 3600
        return autoCheck() && UpdateTiming.checkIsDue(last: lastChecked, now: now(), interval: interval)
    }

    // MARK: Windows

    /// Offers `release`; nil if another operation holds the updater. Holds `busy` while the
    /// window is up. Not Now withdraws any earlier click and holds the version back for a day.
    private func offer(_ release: ReleaseInfo) -> OfferAnswer? {
        guard !busy else { return nil }
        busy = true
        let answer = prompts.offer(release, current: current)
        busy = false
        if answer == .later {
            approval = nil
            declines[release.version.description] = now()
        }
        return answer
    }

    // MARK: Check

    /// "Check for Updates…" passes `userInitiated` and gets an answer either way.
    ///
    /// The feed is read even when a copy is already waiting: if the latest release is that
    /// copy, it is offered again; if it is newer (superseded) or no longer the latest
    /// (withdrawn), the waiting copy is discarded and the latest release takes its place.
    func check(userInitiated: Bool) async {
        if let installed {
            if userInitiated { informRestart(installed) }
            return
        }
        guard !busy else {
            if userInitiated { prompts.inform("An update check or install is already running.", "Try again in a moment.") }
            return
        }
        busy = true
        state = .checking
        let release: ReleaseInfo
        do {
            release = try await backend.fetchRelease()
            lastChecked = now()
            // The last check succeeded; a waiting copy that isn't this release is dropped below.
            confirmed = true
        } catch {
            if !userInitiated { lastChecked = now() }  // don't retry a failing feed every minute
            busy = false
            // A waiting copy isn't installed by itself again until a check succeeds.
            confirmed = false
            state = .failed(error.localizedDescription)
            if userInitiated { prompts.inform("Couldn't check for updates.", error.localizedDescription) }
            // Nothing from an earlier check is installed on the strength of a failed one.
            return
        }
        busy = false

        if let s = staged {
            if s.version == release.version {
                pending = release
                state = .ready(s.version)
                if userInitiated, offer(release) == .install { await commitIfAllowed(userInitiated: true) }
                return
            }
            // Superseded or withdrawn: the waiting copy is ours to remove, and any go-ahead was for it.
            dropStaged()
        }

        if let current, release.version > current {
            pending = release
            state = .available(release.version)
            if userInitiated {
                if offer(release) == .install { await install(release, userInitiated: true) }
            } else if autoInstall() {
                // Download and verify now; the swap waits for a quiet moment.
                await install(release, userInitiated: false)
            }
        } else {
            pending = nil
            state = .upToDate
            if userInitiated { prompts.inform("Trading Clock is up to date.", "You have \(current?.description ?? "this version"), and there is no newer release.") }
        }
    }

    /// Removes the waiting copy (only our own staging; see `UpdateInstaller.discard`).
    private func dropStaged() {
        if let staged { backend.discard(staged, committed: false) }
        staged = nil
        approval = nil
    }

    // MARK: Install

    /// "Install X and Relaunch" from the menu, where `shown` is the X on the item. If the
    /// offer has changed since the menu was drawn, the current one is offered in a window
    /// instead, so a click never installs a version the user didn't see.
    func installPending(shown: AppVersion? = nil) async {
        if let installed { informRestart(installed); return }
        let offered = staged?.version ?? pending?.version
        if let shown, shown != offered {
            guard let release = pending, release.version == offered, offer(release) == .install else { return }
        }
        if staged != nil { await commitIfAllowed(userInitiated: true); return }
        guard let pending else { return }
        await install(pending, userInitiated: true)
    }

    /// Downloads, verifies and stages `release`, then commits it if allowed.
    func install(_ release: ReleaseInfo, userInitiated: Bool) async {
        guard !busy, staged == nil, installed == nil else { return }
        busy = true
        do {
            try backend.checkReplaceable()
            state = .downloading(release.version)
            let s = try await backend.prepare(release, current: current)
            staged = s
            state = .ready(s.version)
        } catch {
            busy = false
            fail(error, userInitiated: userInitiated)
            return
        }
        busy = false
        await commitIfAllowed(userInitiated: userInitiated)
    }

    /// Whether the staged `s` may go in now. Never during a simulation or the tour, or near a
    /// bell (`canAct`). Then:
    /// - the user's click, in this same call, for this version;
    /// - otherwise only on a confirmed copy (the last check succeeded): a held click for this
    ///   version, or an automatic install outside regular hours (not for a version declined
    ///   within the last day).
    private func allowed(_ s: UpdateInstaller.Staged, click: Bool) -> Bool {
        guard canAct() else { return false }
        if click, approval == s.version { return true }
        guard confirmed else { return false }
        if approval == s.version { return true }
        return autoInstall() && !isDeclined(s.version) && isQuiet()
    }

    /// Puts the staged update in, in this order:
    /// 1. a first look at the gate, so a busy minute costs nothing;
    /// 2. the slow re-verification of the staged app;
    /// 3. the final go-ahead on the main actor: no simulation or tour, no bell near, and for an
    ///    automatic install, outside regular hours. Nothing slow comes after it;
    /// 4. the exchange, then the relaunch.
    /// If the final go-ahead refuses, the verified update stays staged for the next minute that
    /// allows it. A click that is refused counts as the user's go-ahead for later, for this version.
    func commitIfAllowed(userInitiated: Bool) async {
        guard let s = staged, !busy, installed == nil else { return }
        if userInitiated {
            approval = s.version
            declines[s.version.description] = nil
        }
        guard allowed(s, click: userInitiated) else { hold(s, userInitiated: userInitiated); return }
        busy = true
        let verified: UpdateInstaller.Verified
        do {
            verified = try await backend.reverify(s)
        } catch {
            busy = false
            backend.discard(s, committed: false)
            staged = nil
            fail(error, userInitiated: userInitiated)
            return
        }
        guard staged == s else { busy = false; return }  // discarded meanwhile (quitting, superseded)
        if !userInitiated, checkIsDue {
            // The check fell due while this copy was being verified: check first, install after.
            busy = false
            state = .ready(s.version)
            await check(userInitiated: false)
            await commitIfAllowed(userInitiated: false)
            return
        }
        // The gate again, after the slow work: a bell may have come near, or a simulation started.
        guard allowed(s, click: userInitiated) else {
            busy = false
            hold(s, userInitiated: userInitiated)
            return
        }
        do {
            try backend.swap(s, verified: verified)
        } catch {
            busy = false
            backend.discard(s, committed: false)
            staged = nil
            fail(error, userInitiated: userInitiated)
            return
        }
        // The copy on disk is now the new version: nothing more is exchanged from here on.
        // What came out goes to the Trash; if it couldn't, say where it is (here and after the restart).
        if case .left(let url, _) = backend.discard(s, committed: true) { leftover = url.path }
        staged = nil
        pending = nil
        approval = nil
        installed = s.version
        state = .installed(s.version)
        busy = false
        NSLog("Trading Clock: installed %@, relaunching", s.version.description)
        if !backend.relaunch() {
            // The new copy is in place but this process is still the old one.
            informRestart(s.version)
        }
    }

    /// The staged copy waits. A click held back says so: the menu has no status line.
    private func hold(_ s: UpdateInstaller.Staged, userInitiated: Bool) {
        state = .ready(s.version)
        if userInitiated {
            prompts.inform("Trading Clock \(s.version) will install shortly.",
                           "A bell is less than ten minutes away, or a simulation or the tour is running. The update goes in once they are over, and the clock reopens by itself.")
        }
    }

    private func informRestart(_ version: AppVersion) {
        prompts.inform("Trading Clock \(version) is installed.",
                       "It couldn't reopen by itself. Choose Quit Trading Clock from its menu, then open Trading Clock again to use the new version.")
    }

    private func fail(_ error: Error, userInitiated: Bool) {
        state = .failed(error.localizedDescription)
        NSLog("Trading Clock: update failed: %@", error.localizedDescription)
        // An install that can't happen stops trying until the next check.
        pending = nil
        approval = nil
        if userInitiated { prompts.inform("The update wasn't installed.", error.localizedDescription) }
    }

    /// Removes a staged update the app no longer needs (at quit).
    func discardStaged() {
        if let staged { backend.discard(staged, committed: false) }
        staged = nil
    }

    // MARK: Relaunch

    /// Opens the app at `url` once this process has exited, then quits. False if the helper
    /// that reopens the app couldn't start; the app then keeps running.
    static func relaunch(_ url: URL) -> Bool {
        do { try startRelauncher(waitingFor: ProcessInfo.processInfo.processIdentifier, open: url) } catch {
            NSLog("Trading Clock: relaunch failed: %@", error.localizedDescription)
            return false
        }
        NSApp.terminate(nil)
        return true
    }

    /// Starts a shell that waits for `pid` to exit, then runs `opener` on `url`. It
    /// outlives this process. The path is passed as an argument, never spliced into the script.
    @discardableResult
    nonisolated static func startRelauncher(waitingFor pid: Int32, open url: URL, opener: String = "/usr/bin/open") throws -> Process {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/bin/sh")
        p.arguments = ["-c", "while /bin/kill -0 \(pid) 2>/dev/null; do /bin/sleep 0.2; done; exec \"$1\" \"$0\"", url.path, opener]
        try p.run()
        return p
    }
}

// MARK: The real thing

@MainActor
final class LiveUpdateBackend: UpdateBackend {
    private var installer = UpdateInstaller()
    private let feed: URL
    private let app = Bundle.main.bundleURL
    /// The copy this process was started from, as it was at launch. Only this is ever replaced.
    private let target = UpdateInstaller.Target.running()

    init(current: AppVersion?) {
        installer.userAgent = "TradingClock/\(current?.description ?? "unknown")"
        feed = Self.feedURL()
    }

    /// `--update-feed <url>` points a debug build at a local feed (a file URL to JSON in
    /// the shape of GitHub's `releases/latest`). Release builds always use GitHub.
    private static func feedURL() -> URL {
        #if DEBUG
        let args = CommandLine.arguments
        if let i = args.firstIndex(of: "--update-feed"), i + 1 < args.count {
            let s = args[i + 1]
            return URL(string: s).flatMap { $0.scheme == nil ? nil : $0 } ?? URL(fileURLWithPath: s)
        }
        #endif
        return UpdateFeed.latestURL
    }

    func fetchRelease() async throws -> ReleaseInfo {
        let installer = self.installer, feed = self.feed
        return try await Task.detached { try await installer.fetchRelease(from: feed) }.value
    }

    func prepare(_ release: ReleaseInfo, current: AppVersion?) async throws -> UpdateInstaller.Staged {
        guard let target else { throw UpdateInstaller.Failure.notTheRunningCopy }
        let installer = self.installer
        return try await Task.detached { try await installer.prepare(release, over: target, current: current) }.value
    }

    func reverify(_ staged: UpdateInstaller.Staged) async throws -> UpdateInstaller.Verified {
        let installer = self.installer
        return try await Task.detached { try installer.reverify(staged) }.value
    }

    func swap(_ staged: UpdateInstaller.Staged, verified: UpdateInstaller.Verified) throws {
        try installer.swap(staged, verified: verified)
    }

    func discard(_ staged: UpdateInstaller.Staged, committed: Bool) -> UpdateInstaller.Cleanup {
        installer.discard(staged, committed: committed)
    }

    func checkReplaceable() throws { try UpdateInstaller.checkTarget(target) }
    func relaunch() -> Bool { Updater.relaunch(app) }
}

@MainActor
final class AlertPrompts: UpdatePrompts {
    func inform(_ title: String, _ text: String) {
        let a = NSAlert()
        a.messageText = title
        a.informativeText = text
        NSApp.activate(ignoringOtherApps: true)
        a.runModal()
    }

    /// Install and Relaunch answers `.install`; Not Now and Release Notes answer `.later`.
    func offer(_ release: ReleaseInfo, current: AppVersion?) -> OfferAnswer {
        let a = NSAlert()
        a.messageText = "Trading Clock \(release.version) is available."
        a.informativeText = "You have \(current?.description ?? "an older version"). Installing replaces this copy and reopens the clock."
        a.addButton(withTitle: "Install and Relaunch")
        a.addButton(withTitle: "Not Now")
        a.addButton(withTitle: "Release Notes")
        NSApp.activate(ignoringOtherApps: true)
        switch a.runModal() {
        case .alertFirstButtonReturn: return .install
        case .alertThirdButtonReturn:
            // Built from the repository and the validated tag; never a URL from the feed.
            NSWorkspace.shared.open(release.page)
            return .later
        default: return .later
        }
    }
}
