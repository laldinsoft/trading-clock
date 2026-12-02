import Foundation
import TradingClockCore
import XCTest
@testable import TradingClock

/// The updater's order of operations, with the network, files and relaunch replaced by
/// stand-ins that can be held mid-way.
@MainActor
final class FakeBackend: UpdateBackend {
    var release: ReleaseInfo
    var holdFetch = false, holdPrepare = false, holdReverify = false
    private(set) var fetchHold: CheckedContinuation<Void, Never>?
    private(set) var prepareHold: CheckedContinuation<Void, Never>?
    private(set) var reverifyHold: CheckedContinuation<Void, Never>?
    /// `commits` counts swaps: the moment the installed app changes.
    var fetches = 0, prepares = 0, reverifies = 0, commits = 0, relaunches = 0
    var discards: [Bool] = []
    var commitError: Error?
    var reverifyError: Error?

    init(version: String = "0.4.0") {
        let json = """
        {"tag_name": "v\(version)", "assets": [
          {"name": "TradingClock.dmg", "browser_download_url": "https://github.com/laldinsoft/trading-clock/releases/download/v\(version)/TradingClock.dmg"},
          {"name": "TradingClock.dmg.sha256", "browser_download_url": "https://github.com/laldinsoft/trading-clock/releases/download/v\(version)/TradingClock.dmg.sha256"}]}
        """
        release = try! UpdateFeed.parse(Data(json.utf8))
    }

    func fetchRelease() async throws -> ReleaseInfo {
        fetches += 1
        if holdFetch { await withCheckedContinuation { fetchHold = $0 } }
        return release
    }

    func prepare(_ release: ReleaseInfo, current: AppVersion?) async throws -> UpdateInstaller.Staged {
        prepares += 1
        if holdPrepare { await withCheckedContinuation { prepareHold = $0 } }
        let u = URL(fileURLWithPath: "/nonexistent/staging/Trading Clock.app")
        return UpdateInstaller.Staged(version: release.version, app: u, folder: u.deletingLastPathComponent(),
                                      installed: URL(fileURLWithPath: "/nonexistent/Trading Clock.app"), current: current)
    }

    func reverify(_ staged: UpdateInstaller.Staged) async throws {
        reverifies += 1
        if holdReverify { await withCheckedContinuation { reverifyHold = $0 } }
        if let reverifyError { throw reverifyError }
    }

    func swap(_ staged: UpdateInstaller.Staged) throws {
        commits += 1
        if let commitError { throw commitError }
    }

    func discard(_ staged: UpdateInstaller.Staged, committed: Bool) { discards.append(committed) }
    func checkReplaceable() throws {}
    func relaunch() { relaunches += 1 }

    func resumeFetch() { let c = fetchHold; fetchHold = nil; c?.resume() }
    func resumePrepare() { let c = prepareHold; prepareHold = nil; c?.resume() }
    func resumeReverify() { let c = reverifyHold; reverifyHold = nil; c?.resume() }
}

@MainActor
final class FakePrompts: UpdatePrompts {
    var accepts = true
    var informed: [String] = []
    var offers = 0
    func inform(_ title: String, _ text: String) { informed.append(title) }
    func offer(_ release: ReleaseInfo, current: AppVersion?) -> Bool { offers += 1; return accepts }
}

@MainActor
final class UpdaterTests: XCTestCase {
    private let suite = "com.laldinsoft.trading-clock.tests.updater"
    private var backend: FakeBackend!
    private var prompts: FakePrompts!
    private var autoInstall = true
    private var quiet = true

    override func setUp() async throws {
        UserDefaults(suiteName: suite)!.removePersistentDomain(forName: suite)
        backend = FakeBackend()
        prompts = FakePrompts()
        autoInstall = true
        quiet = true
    }

    override func tearDown() async throws { UserDefaults(suiteName: suite)!.removePersistentDomain(forName: suite) }

    private func makeUpdater() -> Updater {
        Updater(backend: backend, prompts: prompts, current: AppVersion("0.3.0"), defaults: UserDefaults(suiteName: suite)!,
                autoCheck: { true }, autoInstall: { [unowned self] in self.autoInstall }, isQuiet: { [unowned self] in self.quiet })
    }

    /// Lets suspended tasks run until `condition` holds.
    private func until(_ condition: () -> Bool, file: StaticString = #filePath, line: UInt = #line) async {
        for _ in 0..<1000 where !condition() { await Task.yield() }
        XCTAssertTrue(condition(), "timed out", file: file, line: line)
    }

    // MARK: One operation at a time (QA finding 3)

    func testInstallIsRefusedWhileACheckIsRunning() async {
        autoInstall = false
        let u = makeUpdater()
        await u.check(userInitiated: false)
        XCTAssertNotNil(u.pending)

        // A second check, held at the feed, while the menu's install is clicked.
        backend.holdFetch = true
        let check = Task { await u.check(userInitiated: false) }
        await until { backend.fetchHold != nil }
        XCTAssertTrue(u.busy)
        await u.installPending()
        await u.installPending()
        XCTAssertEqual(backend.prepares, 0, "no install starts while the check owns the updater")
        backend.resumeFetch()
        await check.value
        XCTAssertEqual(backend.prepares, 0)
        XCTAssertEqual(backend.relaunches, 0)
        XCTAssertEqual(u.state, .available(AppVersion("0.4.0")!))
        XCTAssertFalse(u.busy)
    }

    func testAStaleCheckCannotOverwriteAnInstall() async {
        autoInstall = false
        let u = makeUpdater()
        await u.check(userInitiated: false)
        backend.holdPrepare = true
        let install = Task { await u.installPending() }
        await until { backend.prepareHold != nil }
        XCTAssertEqual(u.state, .downloading(AppVersion("0.4.0")!))
        await u.check(userInitiated: false)
        await u.installPending()
        XCTAssertEqual(backend.fetches, 1, "the check was refused, not run")
        XCTAssertEqual(backend.prepares, 1, "one install")
        XCTAssertEqual(u.state, .downloading(AppVersion("0.4.0")!))
        backend.resumePrepare()
        await install.value
        XCTAssertEqual(backend.commits, 1)
        XCTAssertEqual(backend.relaunches, 1, "exactly one relaunch")
    }

    func testAManualCheckDuringAnInstallSaysSo() async {
        autoInstall = false
        let u = makeUpdater()
        await u.check(userInitiated: false)
        backend.holdPrepare = true
        let install = Task { await u.installPending() }
        await until { backend.prepareHold != nil }
        await u.check(userInitiated: true)
        XCTAssertEqual(prompts.informed, ["Trading Clock is already checking or installing."])
        backend.resumePrepare()
        await install.value
    }

    // MARK: The last gate (QA finding 1)

    func testADownloadThatEndsInBusyTimeWaitsStaged() async {
        let u = makeUpdater()
        backend.holdPrepare = true
        let check = Task { await u.check(userInitiated: false) }
        await until { backend.prepareHold != nil }
        quiet = false  // e.g. 09:19 became 09:21 while downloading
        backend.resumePrepare()
        await check.value
        XCTAssertNotNil(u.staged)
        XCTAssertEqual(backend.commits, 0)
        XCTAssertEqual(backend.relaunches, 0)
        XCTAssertEqual(u.state, .ready(AppVersion("0.4.0")!))

        await u.tick()
        XCTAssertEqual(backend.commits, 0, "still not quiet")
        quiet = true
        await u.tick()
        XCTAssertEqual(backend.commits, 1)
        XCTAssertEqual(backend.relaunches, 1)
        XCTAssertEqual(backend.discards, [true])
        XCTAssertNil(u.staged)
    }

    /// QA round 2 (U1): the quiet window closes *while the staged app is re-verified*.
    /// The final go-ahead comes after that, so nothing is swapped.
    func testQuietTimeEndingDuringCommitTimeVerificationKeepsItStaged() async {
        let u = makeUpdater()
        quiet = false
        await u.check(userInitiated: false)
        XCTAssertNotNil(u.staged)
        XCTAssertEqual(backend.reverifies, 0, "a busy minute costs no verification")

        quiet = true
        backend.holdReverify = true
        let tick = Task { await u.tick() }
        await until { backend.reverifyHold != nil }
        quiet = false  // 09:19:59 became 09:20:00 while spctl ran
        backend.resumeReverify()
        await tick.value
        XCTAssertEqual(backend.reverifies, 1)
        XCTAssertEqual(backend.commits, 0, "no swap after the window closed")
        XCTAssertEqual(backend.relaunches, 0)
        XCTAssertNotNil(u.staged, "still staged")
        XCTAssertEqual(u.state, .ready(AppVersion("0.4.0")!))
        XCTAssertFalse(u.busy)

        backend.holdReverify = false
        quiet = true
        await u.tick()
        XCTAssertEqual(backend.reverifies, 2, "verified again before the later swap")
        XCTAssertEqual(backend.commits, 1)
        XCTAssertEqual(backend.relaunches, 1)
    }

    func testSwitchingOffDuringCommitTimeVerificationKeepsItStaged() async {
        let u = makeUpdater()
        quiet = false
        await u.check(userInitiated: false)
        quiet = true
        backend.holdReverify = true
        let tick = Task { await u.tick() }
        await until { backend.reverifyHold != nil }
        autoInstall = false
        backend.resumeReverify()
        await tick.value
        XCTAssertEqual(backend.commits, 0)
        XCTAssertNotNil(u.staged)
    }

    func testAFailedReverificationDropsTheStagedUpdate() async {
        backend.reverifyError = UpdateInstaller.Failure.untrustedApp("changed")
        let u = makeUpdater()
        await u.check(userInitiated: false)
        XCTAssertEqual(backend.commits, 0)
        XCTAssertEqual(backend.discards, [false])
        XCTAssertNil(u.staged)
        if case .failed = u.state {} else { XCTFail("\(u.state)") }
    }

    /// QA round 3 (U2, P1): the launch-time sweep is gone. Given a path recorded under
    /// the old key and a folder with the old download prefix, the real updater's
    /// `start()` deletes neither.
    func testStartDeletesNothing() throws {
        let fm = FileManager.default
        let recorded = fm.temporaryDirectory.appendingPathComponent("QA-recorded-\(UUID().uuidString)", isDirectory: true)
        let prefixed = fm.temporaryDirectory.appendingPathComponent("TradingClockUpdate-QA-\(UUID().uuidString)", isDirectory: true)
        for d in [recorded, prefixed] {
            try fm.createDirectory(at: d, withIntermediateDirectories: true)
            try Data("keep".utf8).write(to: d.appendingPathComponent("marker"))
        }
        UserDefaults.standard.set(recorded.path, forKey: "updateStagingFolder")
        defer {
            UserDefaults.standard.removeObject(forKey: "updateStagingFolder")
            try? fm.removeItem(at: recorded); try? fm.removeItem(at: prefixed)
        }
        let model = ClockModel(settings: AppSettings.shared)
        let u = Updater.live(settings: AppSettings.shared, model: model)
        u.start()
        XCTAssertTrue(fm.fileExists(atPath: recorded.appendingPathComponent("marker").path))
        XCTAssertTrue(fm.fileExists(atPath: prefixed.appendingPathComponent("marker").path))
    }

    func testSwitchingAutomaticInstallsOffMidDownloadKeepsItStaged() async {
        let u = makeUpdater()
        backend.holdPrepare = true
        let check = Task { await u.check(userInitiated: false) }
        await until { backend.prepareHold != nil }
        autoInstall = false
        backend.resumePrepare()
        await check.value
        await u.tick()
        XCTAssertEqual(backend.relaunches, 0)
        XCTAssertNotNil(u.staged)
        // The menu's "Install … and Relaunch" is the user's own go-ahead.
        await u.installPending()
        XCTAssertEqual(backend.commits, 1)
        XCTAssertEqual(backend.relaunches, 1)
    }

    func testAQuietAutomaticInstallGoesStraightIn() async {
        let u = makeUpdater()
        await u.check(userInitiated: false)
        XCTAssertEqual(backend.prepares, 1)
        XCTAssertEqual(backend.commits, 1)
        XCTAssertEqual(backend.relaunches, 1)
    }

    func testAManualInstallOverridesQuietTime() async {
        quiet = false
        autoInstall = false
        let u = makeUpdater()
        await u.check(userInitiated: true)
        XCTAssertEqual(prompts.offers, 1)
        XCTAssertEqual(backend.commits, 1)
        XCTAssertEqual(backend.relaunches, 1)
    }

    func testAFailedCommitKeepsThisCopyAndDropsStaging() async {
        backend.commitError = UpdateInstaller.Failure.swapUnsupported("/Applications")
        quiet = false
        autoInstall = false
        let u = makeUpdater()
        await u.check(userInitiated: true)
        XCTAssertEqual(backend.relaunches, 0)
        XCTAssertEqual(backend.discards, [false])
        XCTAssertNil(u.staged)
        XCTAssertEqual(prompts.informed, ["The update wasn't installed."])
        if case .failed = u.state {} else { XCTFail("\(u.state)") }
    }

    func testTheLiveGateRefusesDuringASimulation() {
        let model = ClockModel(settings: AppSettings.shared)
        let u = Updater.live(settings: AppSettings.shared, model: model)
        model.simulate(.open, secondsBefore: 10)
        XCTAssertFalse(u.isQuiet())
        model.stopSimulating()
    }
}
