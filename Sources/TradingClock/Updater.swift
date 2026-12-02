import AppKit
import Foundation
import Observation
import TradingClockCore

/// Checks GitHub Releases for a newer Trading Clock at launch and about once a day,
/// and with "Check for Updates…". With automatic installs on, a newer release is
/// installed over the running copy and the clock relaunches, but only outside regular
/// hours and never within ten minutes of a bell. Every install is verified first
/// (see `UpdateInstaller`).
@Observable
@MainActor
final class Updater {
    enum State: Equatable {
        case idle, checking, upToDate, available(AppVersion), installing(AppVersion), failed(String)
    }

    private(set) var state: State = .idle
    private(set) var lastChecked: Date? { didSet { defaults.set(lastChecked, forKey: "lastUpdateCheck") } }
    /// A newer release waiting to be installed.
    private(set) var pending: ReleaseInfo?

    let current = AppVersion(Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "")
    private let settings: AppSettings
    private let model: ClockModel
    private let defaults: UserDefaults
    private let feed: URL
    private var timer: Timer?
    private var installer: UpdateInstaller

    init(settings: AppSettings, model: ClockModel, defaults: UserDefaults = .standard) {
        self.settings = settings
        self.model = model
        self.defaults = defaults
        feed = Self.feedURL()
        installer = UpdateInstaller()
        lastChecked = defaults.object(forKey: "lastUpdateCheck") as? Date
        installer.userAgent = "TradingClock/\(current?.description ?? "unknown")"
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

    var statusText: String {
        let checked = lastChecked.map { " · checked \($0.formatted(date: .abbreviated, time: .shortened))" } ?? ""
        switch state {
        case .idle: return settings.autoCheckUpdates ? "Version \(current?.description ?? "?")\(checked)" : "Automatic checks are off\(checked)"
        case .checking: return "Checking…"
        case .upToDate: return "Up to date (\(current?.description ?? "?"))\(checked)"
        case .available(let v):
            return settings.autoInstallUpdates && settings.autoCheckUpdates
                ? "Version \(v) will install when the market is quiet\(checked)" : "Version \(v) is available\(checked)"
        case .installing(let v): return "Installing \(v)…"
        case .failed(let why): return "Failed: \(why)"
        }
    }

    // MARK: Schedule

    func start() {
        timer?.invalidate()
        // Every few minutes: is a daily check due, and is a waiting update clear to go in?
        timer = Timer.scheduledTimer(withTimeInterval: 5 * 60, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.tick() }
        }
        // At launch, once the clock has settled.
        DispatchQueue.main.asyncAfter(deadline: .now() + 30) { [weak self] in
            guard let self, self.settings.autoCheckUpdates else { return }
            Task { await self.check(userInitiated: false) }
        }
    }

    private func tick() {
        guard settings.autoCheckUpdates else { return }
        if UpdateTiming.checkIsDue(last: lastChecked, now: Date()) {
            Task { await check(userInitiated: false) }
        } else {
            installIfQuiet()
        }
    }

    private var isQuiet: Bool {
        guard !model.isSimulating, !model.isTouring else { return false }
        let real = Date()
        let next = model.calendar.nextBoundary(after: real).map { $0.time.timeIntervalSince(real) }
        return UpdateTiming.isQuiet(phase: model.calendar.phase(at: real), secondsToNextBoundary: next)
    }

    private func installIfQuiet() {
        guard let pending, settings.autoCheckUpdates, settings.autoInstallUpdates, isQuiet else { return }
        Task { await install(pending, userInitiated: false) }
    }

    // MARK: Check and install

    /// "Check for Updates…" passes `userInitiated`, and gets an answer either way.
    func check(userInitiated: Bool) async {
        if case .checking = state { return }
        if case .installing = state { return }
        state = .checking
        do {
            let release = try await installer.fetchRelease(from: feed)
            lastChecked = Date()
            guard let current, release.version > current else {
                pending = nil
                state = .upToDate
                if userInitiated { alert("Trading Clock is up to date.", "You have version \(self.current?.description ?? "?"), the latest.") }
                return
            }
            pending = release
            state = .available(release.version)
            if userInitiated {
                offer(release)
            } else {
                installIfQuiet()
            }
        } catch {
            if !userInitiated { lastChecked = Date() }  // don't retry a failing feed every few minutes
            state = .failed(error.localizedDescription)
            if userInitiated { alert("Couldn't check for updates.", error.localizedDescription) }
        }
    }

    /// Installs the waiting update now, from the menu.
    func installPending() {
        guard let pending else { return }
        Task { await install(pending, userInitiated: true) }
    }

    private func offer(_ release: ReleaseInfo) {
        let a = NSAlert()
        a.messageText = "Trading Clock \(release.version) is available."
        a.informativeText = "You have \(current?.description ?? "an older version"). It installs over this copy and the clock reopens in a moment."
        a.addButton(withTitle: "Install and Relaunch")
        a.addButton(withTitle: "Not Now")
        if release.page != nil { a.addButton(withTitle: "Release Notes") }
        NSApp.activate(ignoringOtherApps: true)
        switch a.runModal() {
        case .alertFirstButtonReturn: Task { await install(release, userInitiated: true) }
        case .alertThirdButtonReturn: if let page = release.page { NSWorkspace.shared.open(page) }
        default: break
        }
    }

    private func install(_ release: ReleaseInfo, userInitiated: Bool) async {
        if case .installing = state { return }
        let app = Bundle.main.bundleURL
        do {
            try UpdateInstaller.checkReplaceable(app)
        } catch {
            fail(error, userInitiated: userInitiated)
            return
        }
        state = .installing(release.version)
        let installer = self.installer, current = self.current
        do {
            _ = try await Task.detached { try await installer.install(release, over: app, current: current) }.value
        } catch {
            fail(error, userInitiated: userInitiated)
            return
        }
        NSLog("Trading Clock: installed %@, relaunching", release.version.description)
        Self.relaunch(app)
    }

    private func fail(_ error: Error, userInitiated: Bool) {
        state = .failed(error.localizedDescription)
        NSLog("Trading Clock: update failed: %@", error.localizedDescription)
        // An automatic install that can't happen stops trying until the next check.
        pending = nil
        if userInitiated { alert("The update wasn't installed.", error.localizedDescription) }
    }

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

    private func alert(_ title: String, _ text: String) {
        let a = NSAlert()
        a.messageText = title
        a.informativeText = text
        NSApp.activate(ignoringOtherApps: true)
        a.runModal()
    }
}
