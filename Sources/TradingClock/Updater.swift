import AppKit
import Foundation
import Observation
import TradingClockCore

/// What the updater needs from the outside, so its order of operations can be tested
/// with stand-ins.
@MainActor
protocol UpdateBackend: AnyObject {
    func fetchRelease() async throws -> ReleaseInfo
    /// Download, verify and stage; the installed app is untouched.
    func prepare(_ release: ReleaseInfo, current: AppVersion?) async throws -> UpdateInstaller.Staged
    /// Check the staged app again. Slow (signature and Gatekeeper), so it runs before
    /// the final go-ahead.
    func reverify(_ staged: UpdateInstaller.Staged) async throws
    /// Only the exchange. Quick and synchronous: called straight after the final go-ahead.
    func swap(_ staged: UpdateInstaller.Staged) throws
    func discard(_ staged: UpdateInstaller.Staged, committed: Bool)
    func checkReplaceable() throws
    func relaunch()
    /// At launch: remove what a crashed earlier run left behind.
    func sweepLeftovers()
}

/// Asks before anything visible happens; replaced in tests.
@MainActor
protocol UpdatePrompts: AnyObject {
    func inform(_ title: String, _ text: String)
    /// True to install now.
    func offer(_ release: ReleaseInfo, current: AppVersion?) -> Bool
}

/// Checks GitHub Releases for a newer Trading Clock at launch and about once a day,
/// and with "Check for Updates…".
///
/// One operation at a time: a check or an install holds `busy`, and the other waits
/// its turn (it is refused, not queued). An automatic install prepares in the
/// background, then asks again, on the main actor and with nothing awaited in between,
/// whether it may swap and relaunch: automatic installs still on, no simulation or
/// tour, outside regular hours and not within ten minutes of any bell. If not, the
/// verified update stays staged and goes in at the next quiet moment. A manual install
/// goes ahead whenever the user says.
@Observable
@MainActor
final class Updater {
    enum State: Equatable {
        case idle, checking, upToDate, available(AppVersion), downloading(AppVersion), ready(AppVersion), failed(String)
    }

    private(set) var state: State = .idle
    private(set) var lastChecked: Date? { didSet { defaults.set(lastChecked, forKey: "lastUpdateCheck") } }
    /// A newer release found by the last check.
    private(set) var pending: ReleaseInfo?
    /// A newer release downloaded and verified, waiting for a quiet moment (or a click).
    private(set) var staged: UpdateInstaller.Staged?
    /// A check or an install is running.
    private(set) var busy = false

    let current: AppVersion?
    private let defaults: UserDefaults
    private let backend: UpdateBackend
    private let prompts: UpdatePrompts
    /// Whether automatic checks and installs are on.
    var autoCheck: () -> Bool
    var autoInstall: () -> Bool
    /// Outside regular hours, no simulation or tour, ten minutes clear of any bell.
    var isQuiet: () -> Bool
    private var timer: Timer?

    init(backend: UpdateBackend, prompts: UpdatePrompts, current: AppVersion?, defaults: UserDefaults = .standard,
         autoCheck: @escaping () -> Bool, autoInstall: @escaping () -> Bool, isQuiet: @escaping () -> Bool) {
        self.backend = backend
        self.prompts = prompts
        self.current = current
        self.defaults = defaults
        self.autoCheck = autoCheck
        self.autoInstall = autoInstall
        self.isQuiet = isQuiet
        lastChecked = defaults.object(forKey: "lastUpdateCheck") as? Date
    }

    /// The app's own updater: GitHub, the real installer, alerts, the clock's calendar.
    static func live(settings: AppSettings, model: ClockModel) -> Updater {
        let current = AppVersion(Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "")
        return Updater(
            backend: LiveUpdateBackend(current: current), prompts: AlertPrompts(), current: current,
            autoCheck: { settings.autoCheckUpdates },
            autoInstall: { settings.autoCheckUpdates && settings.autoInstallUpdates },
            isQuiet: {
                guard !model.isSimulating, !model.isTouring else { return false }
                // Heads-ups and the user's own alerts are bells too.
                let now = Date(), m = UpdateTiming.margin
                let others = ClockLogic.otherBells(after: now.addingTimeInterval(-m), through: now.addingTimeInterval(m),
                                                   calendar: model.calendar, options: settings.lineOptions)
                return UpdateTiming.isQuiet(at: now, calendar: model.calendar, otherBells: others)
            })
    }

    var statusText: String {
        let checked = lastChecked.map { " · checked \($0.formatted(date: .abbreviated, time: .shortened))" } ?? ""
        switch state {
        case .idle: return autoCheck() ? "Version \(current?.description ?? "?")\(checked)" : "Automatic checks are off\(checked)"
        case .checking: return "Checking…"
        case .upToDate: return "Up to date (\(current?.description ?? "?"))\(checked)"
        case .available(let v): return "Version \(v) is available\(checked)"
        case .downloading(let v): return "Downloading \(v)…"
        case .ready(let v):
            return autoInstall() ? "Version \(v) is ready and will install when the market is quiet" : "Version \(v) is ready to install"
        case .failed(let why): return "Failed: \(why)"
        }
    }

    // MARK: Schedule

    func start() {
        backend.sweepLeftovers()
        timer?.invalidate()
        // Every minute: install a staged update if the moment is quiet; otherwise, is a
        // daily check due?
        timer = Timer.scheduledTimer(withTimeInterval: 60, repeats: true) { [weak self] _ in
            Task { @MainActor in await self?.tick() }
        }
        // At launch, once the clock has settled.
        DispatchQueue.main.asyncAfter(deadline: .now() + 30) { [weak self] in
            guard let self, self.autoCheck() else { return }
            Task { await self.check(userInitiated: false) }
        }
    }

    func tick() async {
        guard !busy else { return }
        if staged != nil {
            await commitIfAllowed(userInitiated: false)
        } else if autoCheck(), UpdateTiming.checkIsDue(last: lastChecked, now: Date()) {
            await check(userInitiated: false)
        }
    }

    // MARK: Check

    /// "Check for Updates…" passes `userInitiated` and gets an answer either way.
    func check(userInitiated: Bool) async {
        if staged != nil {
            // Already downloaded and verified: offer it rather than fetch again.
            if userInitiated, !busy, let release = pending, prompts.offer(release, current: current) {
                await commitIfAllowed(userInitiated: true)
            }
            return
        }
        guard !busy else {
            if userInitiated { prompts.inform("Trading Clock is already checking or installing.", "Try again in a moment.") }
            return
        }
        busy = true
        state = .checking
        var offerNow: ReleaseInfo?
        do {
            let release = try await backend.fetchRelease()
            lastChecked = Date()
            if let current, release.version > current {
                pending = release
                state = .available(release.version)
                if userInitiated { offerNow = release }
            } else {
                pending = nil
                state = .upToDate
                if userInitiated { prompts.inform("Trading Clock is up to date.", "You have version \(current?.description ?? "?"), the latest.") }
            }
        } catch {
            if !userInitiated { lastChecked = Date() }  // don't retry a failing feed every minute
            state = .failed(error.localizedDescription)
            if userInitiated { prompts.inform("Couldn't check for updates.", error.localizedDescription) }
        }
        busy = false

        if let release = offerNow {
            if prompts.offer(release, current: current) { await install(release, userInitiated: true) }
        } else if pending != nil, !userInitiated, autoInstall() {
            // Download and verify now; the swap waits for a quiet moment.
            await install(pending!, userInitiated: false)
        }
    }

    // MARK: Install

    /// "Install … and Relaunch" from the menu.
    func installPending() async {
        if staged != nil { await commitIfAllowed(userInitiated: true); return }
        guard let pending else { return }
        await install(pending, userInitiated: true)
    }

    /// Downloads, verifies and stages `release`, then commits it if allowed.
    func install(_ release: ReleaseInfo, userInitiated: Bool) async {
        guard !busy, staged == nil else { return }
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

    /// Puts the staged update in, in this order:
    /// 1. (automatic only) a first look at the gate, so a busy minute costs nothing;
    /// 2. the slow re-verification of the staged app;
    /// 3. (automatic only) the final go-ahead on the main actor: automatic installs on,
    ///    no simulation or tour, quiet time. Nothing slow comes after it;
    /// 4. the exchange, then the relaunch.
    /// If the final go-ahead refuses, the verified update stays staged for the next quiet minute.
    func commitIfAllowed(userInitiated: Bool) async {
        guard let s = staged, !busy else { return }
        if !userInitiated, !(autoInstall() && isQuiet()) { state = .ready(s.version); return }
        busy = true
        do {
            try await backend.reverify(s)
        } catch {
            busy = false
            backend.discard(s, committed: false)
            staged = nil
            fail(error, userInitiated: userInitiated)
            return
        }
        guard staged == s else { busy = false; return }  // discarded meanwhile (quitting)
        if !userInitiated, !(autoInstall() && isQuiet()) {
            busy = false
            state = .ready(s.version)
            return
        }
        do {
            try backend.swap(s)
        } catch {
            busy = false
            backend.discard(s, committed: false)
            staged = nil
            fail(error, userInitiated: userInitiated)
            return
        }
        backend.discard(s, committed: true)
        staged = nil
        NSLog("Trading Clock: installed %@, relaunching", s.version.description)
        backend.relaunch()
    }

    private func fail(_ error: Error, userInitiated: Bool) {
        state = .failed(error.localizedDescription)
        NSLog("Trading Clock: update failed: %@", error.localizedDescription)
        // An automatic install that can't happen stops trying until the next check.
        pending = nil
        if userInitiated { prompts.inform("The update wasn't installed.", error.localizedDescription) }
    }

    /// Removes a staged update the app no longer needs (at quit).
    func discardStaged() {
        if let staged { backend.discard(staged, committed: false) }
        staged = nil
    }

    // MARK: Relaunch

    /// Opens the app at `url` once this process has exited, then quits.
    static func relaunch(_ url: URL) {
        do { try startRelauncher(waitingFor: ProcessInfo.processInfo.processIdentifier, open: url) } catch {
            NSLog("Trading Clock: relaunch failed: %@", error.localizedDescription)
            return
        }
        NSApp.terminate(nil)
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

    /// Where the staging folder of an update in progress is noted, for the next launch's sweep.
    nonisolated static let stagingKey = "updateStagingFolder"

    init(current: AppVersion?) {
        installer.userAgent = "TradingClock/\(current?.description ?? "unknown")"
        installer.recordStaging = { url in UserDefaults.standard.set(url?.path, forKey: LiveUpdateBackend.stagingKey) }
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
        let installer = self.installer, app = self.app
        return try await Task.detached { try await installer.prepare(release, over: app, current: current) }.value
    }

    func reverify(_ staged: UpdateInstaller.Staged) async throws {
        let installer = self.installer
        try await Task.detached { try installer.reverify(staged) }.value
    }

    func swap(_ staged: UpdateInstaller.Staged) throws { try installer.swap(staged) }

    func discard(_ staged: UpdateInstaller.Staged, committed: Bool) {
        UpdateInstaller.discard(staged, committed: committed)
        if !FileManager.default.fileExists(atPath: staged.folder.path) {
            UserDefaults.standard.removeObject(forKey: Self.stagingKey)
        }
    }

    func checkReplaceable() throws { try UpdateInstaller.checkReplaceable(app) }
    func relaunch() { Updater.relaunch(app) }

    func sweepLeftovers() {
        let removed = UpdateInstaller.sweepLeftovers(recordedStaging: UserDefaults.standard.string(forKey: Self.stagingKey),
                                                     installed: app)
        UserDefaults.standard.removeObject(forKey: Self.stagingKey)
        for u in removed { NSLog("Trading Clock: removed a leftover update folder %@", u.lastPathComponent) }
    }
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

    func offer(_ release: ReleaseInfo, current: AppVersion?) -> Bool {
        let a = NSAlert()
        a.messageText = "Trading Clock \(release.version) is available."
        a.informativeText = "You have \(current?.description ?? "an older version"). It installs over this copy and the clock reopens in a moment."
        a.addButton(withTitle: "Install and Relaunch")
        a.addButton(withTitle: "Not Now")
        a.addButton(withTitle: "Release Notes")
        NSApp.activate(ignoringOtherApps: true)
        switch a.runModal() {
        case .alertFirstButtonReturn: return true
        case .alertThirdButtonReturn:
            // Built from the repository and the validated tag; never a URL from the feed.
            NSWorkspace.shared.open(release.page)
            return false
        default: return false
        }
    }
}
