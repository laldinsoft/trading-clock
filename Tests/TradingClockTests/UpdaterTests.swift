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
    var prepareError: Error?
    /// Thrown by every fetch while set: the feed is down.
    var fetchError: Error?
    /// Called at the swap, to record what the clock was doing then.
    var onSwap: (() -> Void)?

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
        if let fetchError { throw fetchError }
        return release
    }

    func prepare(_ release: ReleaseInfo, current: AppVersion?) async throws -> UpdateInstaller.Staged {
        prepares += 1
        if holdPrepare { await withCheckedContinuation { prepareHold = $0 } }
        if let prepareError { throw prepareError }
        let u = URL(fileURLWithPath: "/nonexistent/staging/Trading Clock.app")
        let target = UpdateInstaller.Target(url: URL(fileURLWithPath: "/nonexistent/Trading Clock.app"), device: 1, inode: 1,
                                            version: current ?? AppVersion("0.0.1")!)
        return UpdateInstaller.Staged(version: release.version, app: u, folder: u.deletingLastPathComponent(),
                                      target: target, current: current)
    }

    static let verified = UpdateInstaller.Verified(device: 1, inode: 2)

    func reverify(_ staged: UpdateInstaller.Staged) async throws -> UpdateInstaller.Verified {
        reverifies += 1
        if holdReverify { await withCheckedContinuation { reverifyHold = $0 } }
        if let reverifyError { throw reverifyError }
        return Self.verified
    }

    func swap(_ staged: UpdateInstaller.Staged, verified: UpdateInstaller.Verified) throws {
        XCTAssertEqual(verified, Self.verified, "the swap gets what the check returned")
        commits += 1
        onSwap?()
        if let commitError { throw commitError }
    }

    /// What the next committed discard reports (the Trash refusing, for one test).
    var cleanup: UpdateInstaller.Cleanup = .trashed(nil)
    func discard(_ staged: UpdateInstaller.Staged, committed: Bool) -> UpdateInstaller.Cleanup {
        discards.append(committed)
        return committed ? cleanup : .removed
    }
    func checkReplaceable() throws {}
    /// False stands for a copy moved or replaced after the swap.
    var inPlace = true
    func isInPlace(_ staged: UpdateInstaller.Staged, verified: UpdateInstaller.Verified) -> Bool { inPlace }
    /// False stands for a relaunch helper that couldn't start.
    var relaunchWorks = true
    func relaunch() -> Bool { relaunches += 1; return relaunchWorks }
    /// What the feed says from now on.
    func publish(_ version: String) { release = FakeBackend(version: version).release }

    func resumeFetch() { let c = fetchHold; fetchHold = nil; c?.resume() }
    func resumePrepare() { let c = prepareHold; prepareHold = nil; c?.resume() }
    func resumeReverify() { let c = reverifyHold; reverifyHold = nil; c?.resume() }
}

@MainActor
final class FakePrompts: UpdatePrompts {
    var accepts = true
    var informed: [String] = []
    var offers = 0
    /// Runs while the offer is "on screen", before it answers.
    var whileOffered: (() -> Void)?
    /// Keep an offer on screen until `answer`.
    var holdOffer = false
    private(set) var offerHold: CheckedContinuation<OfferAnswer, Never>?
    /// The message on screen now, if any, and what it is about (a newer one replaces it).
    private(set) var showing: (title: String, notice: UpdateNotice)?
    func inform(_ title: String, _ text: String, notice: UpdateNotice) {
        informed.append(title)
        showing = (title, notice)
    }
    func retire(_ notice: UpdateNotice) { if showing?.notice == notice { showing = nil } }
    func dismissOffer() { answer(.dismissed) }
    func offer(_ release: ReleaseInfo, current: AppVersion?) async -> OfferAnswer {
        offers += 1
        whileOffered?()
        if holdOffer { return await withCheckedContinuation { offerHold = $0 } }
        return accepts ? .install : .later
    }
    func answer(_ a: OfferAnswer) { let c = offerHold; offerHold = nil; c?.resume(returning: a) }
}

/// The clock as the updater sees it: a simulation, the tour, a bell within ten minutes, regular hours.
@MainActor
final class FakeClock {
    var simulating = false, touring = false, bellNear = false, regularHours = false
    var canAct: Bool { !simulating && !touring && !bellNear }
    var isQuiet: Bool { canAct && !regularHours }
}

@MainActor
final class UpdaterTests: XCTestCase {
    private let suite = "com.laldinsoft.trading-clock.tests.updater"
    private var backend: FakeBackend!
    private var prompts: FakePrompts!
    private var clock: FakeClock!
    private var autoInstall = true

    override func setUp() async throws {
        UserDefaults(suiteName: suite)!.removePersistentDomain(forName: suite)
        backend = FakeBackend()
        prompts = FakePrompts()
        clock = FakeClock()
        autoInstall = true
    }

    override func tearDown() async throws { UserDefaults(suiteName: suite)!.removePersistentDomain(forName: suite) }

    private func makeUpdater() -> Updater {
        Updater(backend: backend, prompts: prompts, current: AppVersion("0.3.0"), defaults: UserDefaults(suiteName: suite)!,
                autoCheck: { true }, autoInstall: { [unowned self] in self.autoInstall },
                canAct: { [unowned self] in self.clock.canAct }, isQuiet: { [unowned self] in self.clock.isQuiet })
    }

    /// Lets suspended tasks run until `condition` holds.
    private func until(_ condition: () -> Bool, file: StaticString = #filePath, line: UInt = #line) async {
        for _ in 0..<1000 where !condition() { await Task.yield() }
        XCTAssertTrue(condition(), "timed out", file: file, line: line)
    }

    // MARK: One operation at a time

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
        XCTAssertEqual(prompts.informed, ["An update check or install is already running."])
        backend.resumePrepare()
        await install.value
    }

    func testAnOpenOfferHoldsTheUpdater() async {
        autoInstall = false
        let u = makeUpdater()
        var busyWhileOffered = false
        prompts.whileOffered = { busyWhileOffered = u.busy }
        prompts.accepts = false
        await u.check(userInitiated: true)
        XCTAssertTrue(busyWhileOffered)
        XCTAssertFalse(u.busy)
    }

    // MARK: The last gate, after the slow work

    func testADownloadThatEndsInBusyTimeWaitsStaged() async {
        let u = makeUpdater()
        backend.holdPrepare = true
        let check = Task { await u.check(userInitiated: false) }
        await until { backend.prepareHold != nil }
        clock.bellNear = true  // e.g. 03:49 became 03:51 while downloading, with the 04:00 bell ahead
        backend.resumePrepare()
        await check.value
        XCTAssertNotNil(u.staged)
        XCTAssertEqual(backend.commits, 0)
        XCTAssertEqual(backend.relaunches, 0)
        XCTAssertEqual(u.state, .ready(AppVersion("0.4.0")!))

        await u.tick()
        XCTAssertEqual(backend.commits, 0, "still not quiet")
        clock.bellNear = false
        await u.tick()
        XCTAssertEqual(backend.commits, 1)
        XCTAssertEqual(backend.relaunches, 1)
        XCTAssertEqual(backend.discards, [true])
        XCTAssertNil(u.staged)
    }

    /// QA round 2 (U1): the quiet window closes *while the staged app is re-verified*.
    /// The final go-ahead comes after that, so nothing is swapped.
    func testQuietTimeEndingDuringCommitTimeVerificationKeepsItStaged() async {
        for end in ["bell", "simulation", "tour", "regular hours"] {
            backend = FakeBackend()
            clock = FakeClock()
            clock.regularHours = true
            let u = makeUpdater()
            await u.check(userInitiated: false)
            XCTAssertNotNil(u.staged)
            XCTAssertEqual(backend.reverifies, 0, "a busy minute costs no verification")

            clock.regularHours = false
            backend.holdReverify = true
            let tick = Task { await u.tick() }
            await until { backend.reverifyHold != nil }
            switch end {  // while spctl ran
            case "bell": clock.bellNear = true
            case "simulation": clock.simulating = true
            case "tour": clock.touring = true
            default: clock.regularHours = true
            }
            backend.resumeReverify()
            await tick.value
            XCTAssertEqual(backend.reverifies, 1, end)
            XCTAssertEqual(backend.commits, 0, "\(end): no swap after the window closed")
            XCTAssertEqual(backend.relaunches, 0, end)
            XCTAssertNotNil(u.staged, "\(end): still staged")
            XCTAssertEqual(u.state, .ready(AppVersion("0.4.0")!), end)
            XCTAssertFalse(u.busy, end)

            backend.holdReverify = false
            clock = FakeClock()
            await u.tick()
            XCTAssertEqual(backend.reverifies, 2, "\(end): verified again before the later swap")
            XCTAssertEqual(backend.commits, 1, end)
            XCTAssertEqual(backend.relaunches, 1, end)
        }
    }

    func testSwitchingOffDuringCommitTimeVerificationKeepsItStaged() async {
        let u = makeUpdater()
        clock.regularHours = true
        await u.check(userInitiated: false)
        clock.regularHours = false
        backend.holdReverify = true
        let tick = Task { await u.tick() }
        await until { backend.reverifyHold != nil }
        autoInstall = false
        backend.resumeReverify()
        await tick.value
        XCTAssertEqual(backend.commits, 0)
        XCTAssertNotNil(u.staged)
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
        XCTAssertEqual(prompts.offers, 0, "automatic installs don't ask")
    }

    /// A click during regular hours goes in: only the automatic install waits for them.
    func testAManualInstallGoesInDuringRegularHours() async {
        clock.regularHours = true
        autoInstall = false
        let u = makeUpdater()
        await u.check(userInitiated: true)
        XCTAssertEqual(prompts.offers, 1)
        XCTAssertEqual(backend.commits, 1)
        XCTAssertEqual(backend.relaunches, 1)
    }

    func testNotNowLeavesItInTheMenu() async {
        autoInstall = false
        prompts.accepts = false
        let u = makeUpdater()
        await u.check(userInitiated: true)
        XCTAssertEqual(backend.prepares, 0)
        XCTAssertEqual(u.pending?.version, AppVersion("0.4.0"))
        XCTAssertTrue(u.statusText.hasPrefix("Version 0.4.0 is available"), u.statusText)
    }

    func testUpToDateSaysSo() async {
        backend = FakeBackend(version: "0.3.0")
        let u = makeUpdater()
        await u.check(userInitiated: true)
        XCTAssertEqual(prompts.informed, ["Trading Clock is up to date."])
        XCTAssertEqual(backend.prepares, 0)
    }

    func testAFailedReverificationDropsTheStagedUpdate() async {
        backend.reverifyError = UpdateInstaller.Failure.untrustedApp("changed")
        let u = makeUpdater()
        await u.check(userInitiated: false)
        XCTAssertEqual(backend.commits, 0)
        XCTAssertEqual(backend.discards, [false])
        XCTAssertNil(u.staged)
        XCTAssertEqual(prompts.informed, [], "an automatic install that fails shows no window")
        if case .failed = u.state {} else { XCTFail("\(u.state)") }
    }

    func testAFailedCommitKeepsThisCopyAndDropsStaging() async {
        backend.commitError = UpdateInstaller.Failure.swapUnsupported("/Applications")
        autoInstall = false
        let u = makeUpdater()
        await u.check(userInitiated: true)
        XCTAssertEqual(backend.relaunches, 0)
        XCTAssertEqual(backend.discards, [false])
        XCTAssertNil(u.staged)
        XCTAssertEqual(prompts.informed, ["The update wasn't installed."])
        if case .failed = u.state {} else { XCTFail("\(u.state)") }
    }

    func testAFailingFeedIsNotRetriedEveryMinute() async {
        struct Down: Error {}
        backend.fetchError = Down()
        let u = makeUpdater()
        await u.tick()
        await u.tick()
        await u.tick()
        XCTAssertEqual(backend.fetches, 1)
    }

    // MARK: Curtain's QA, the generic findings

    /// A declined 0.4.0 stays in memory; the next automatic check fails. Nothing is installed.
    func testAFailedCheckNeverInstallsAnEarlierOffer() async {
        struct Down: Error {}
        prompts.accepts = false
        let u = makeUpdater()
        await u.check(userInitiated: true)
        XCTAssertNotNil(u.pending)
        backend.fetchError = Down()
        await u.check(userInitiated: false)
        XCTAssertEqual(backend.prepares, 0)
        XCTAssertEqual(backend.commits, 0)
        XCTAssertEqual(backend.relaunches, 0)
        if case .failed = u.state {} else { XCTFail("\(u.state)") }
    }

    /// A copy waiting (automatic installs switched off during the final check) doesn't stop
    /// checks. An asked-for check finds 0.5.0, drops the waiting 0.4.0 and offers 0.5.0.
    func testAWaitingCopyIsReplacedByANewerRelease() async {
        let u = makeUpdater()
        backend.holdReverify = true
        let check = Task { await u.check(userInitiated: false) }
        await until { backend.reverifyHold != nil }
        autoInstall = false
        backend.holdReverify = false
        backend.resumeReverify()
        await check.value
        XCTAssertEqual(backend.commits, 0)
        XCTAssertEqual(u.staged?.version, AppVersion("0.4.0"))

        backend.publish("0.5.0")
        prompts.accepts = false
        await u.check(userInitiated: true)
        XCTAssertEqual(backend.fetches, 2, "the feed was read again")
        XCTAssertEqual(backend.discards, [false], "the superseded copy was dropped")
        XCTAssertNil(u.staged)
        XCTAssertEqual(u.pending?.version, AppVersion("0.5.0"))
        XCTAssertEqual(prompts.offers, 1, "0.5.0 was offered")

        prompts.accepts = true
        await u.installPending()
        XCTAssertEqual(backend.prepares, 2)
        XCTAssertEqual(backend.commits, 1)
    }

    /// A copy held by regular hours for more than a day: the daily check still runs, and
    /// with automatic installs on, the newer release replaces the waiting one.
    func testADueCheckRunsWhileACopyWaits() async {
        var now = Date(timeIntervalSince1970: 1_800_000_000)
        let u = makeUpdater()
        u.now = { now }
        clock.regularHours = true
        await u.check(userInitiated: false)
        XCTAssertEqual(u.staged?.version, AppVersion("0.4.0"))
        backend.publish("0.5.0")
        now += 3600
        await u.tick()
        XCTAssertEqual(backend.fetches, 1, "not due yet")
        now += 24 * 3600
        await u.tick()
        XCTAssertEqual(backend.fetches, 2, "due: read again although a copy waits")
        XCTAssertEqual(backend.discards, [false], "0.4.0 dropped")
        XCTAssertEqual(u.staged?.version, AppVersion("0.5.0"), "0.5.0 downloaded in its place")
        XCTAssertEqual(backend.commits, 0, "still regular hours")
        clock.regularHours = false
        await u.tick()
        XCTAssertEqual(backend.commits, 1)
        XCTAssertEqual(u.installed, AppVersion("0.5.0"))
    }

    func testAWithdrawnReleaseDropsTheWaitingCopy() async {
        let u = makeUpdater()
        clock.regularHours = true
        await u.check(userInitiated: false)
        XCTAssertNotNil(u.staged)
        backend.publish("0.3.0")  // 0.4.0 was pulled; the latest is what is running
        await u.check(userInitiated: true)
        XCTAssertNil(u.staged)
        XCTAssertNil(u.pending)
        XCTAssertEqual(backend.discards, [false])
        XCTAssertEqual(u.state, .upToDate)
        clock.regularHours = false
        await u.tick()
        XCTAssertEqual(backend.commits, 0)
    }

    /// The copy is swapped but the helper that reopens it couldn't start. The updater says
    /// so, isn't left busy, and never exchanges again.
    func testARelaunchThatCannotStartSaysSoAndExchangesNothingMore() async {
        backend.relaunchWorks = false
        autoInstall = false
        let u = makeUpdater()
        await u.check(userInitiated: true)
        XCTAssertEqual(backend.commits, 1)
        XCTAssertEqual(backend.relaunches, 1)
        XCTAssertFalse(u.busy)
        XCTAssertNil(u.pending)
        XCTAssertNil(u.staged)
        XCTAssertEqual(u.state, .installed(AppVersion("0.4.0")!))
        XCTAssertEqual(prompts.informed, ["Trading Clock 0.4.0 is installed."])
        XCTAssertTrue(u.statusText.contains("quit and reopen Trading Clock"), u.statusText)

        backend.publish("0.5.0")
        await u.check(userInitiated: true)
        await u.installPending()
        await u.tick()
        XCTAssertEqual(backend.fetches, 1, "no more checks: this process is the old copy")
        XCTAssertEqual(backend.commits, 1, "no second exchange")
        XCTAssertEqual(prompts.informed, Array(repeating: "Trading Clock 0.4.0 is installed.", count: 3))
    }

    /// When the Trash refuses the old copy, the status line says where it is, and keeps saying
    /// so after a restart, until nothing is at that path.
    func testAnOldCopyTheTrashRefusedIsShownUntilItIsGone() async throws {
        let left = FileManager.default.temporaryDirectory.appendingPathComponent("trading-clock-left-\(UUID().uuidString)")
        try Data([1]).write(to: left)
        defer { try? FileManager.default.removeItem(at: left) }
        backend.cleanup = .left(left, "no Trash")
        autoInstall = false
        let u = makeUpdater()
        await u.check(userInitiated: true)
        XCTAssertEqual(backend.commits, 1)
        XCTAssertTrue(u.statusText.contains(left.path), u.statusText)
        let next = makeUpdater()  // the restarted copy, same defaults
        XCTAssertTrue(next.statusText.contains(left.path))
        try FileManager.default.removeItem(at: left)
        XCTAssertFalse(next.statusText.contains(left.path))
        XCTAssertNil(makeUpdater().leftover, "forgotten once it is gone")
    }

    /// A copy waits; a day later the check and the install are due at the same tick. The check
    /// runs first, so a withdrawn or superseded copy never goes in.
    func testADueCheckRunsBeforeAWaitingCopyMayGoIn() async {
        for latest in ["0.3.0", "0.4.0", "0.5.0"] {
            backend = FakeBackend()
            clock = FakeClock()
            UserDefaults(suiteName: suite)!.removePersistentDomain(forName: suite)
            var now = Date(timeIntervalSince1970: 1_800_000_000)
            let u = makeUpdater()
            u.now = { now }
            clock.regularHours = true
            await u.check(userInitiated: false)
            XCTAssertEqual(u.staged?.version, AppVersion("0.4.0"))
            backend.publish(latest)
            clock.regularHours = false
            now += 24 * 3600
            await u.tick()
            XCTAssertEqual(backend.fetches, 2, latest)
            XCTAssertEqual(u.installed, latest == "0.3.0" ? nil : AppVersion(latest), latest)
        }
    }

    /// A check fails while a copy waits: it isn't installed by itself, the check is retried
    /// hourly, and once one succeeds it goes in.
    func testAfterAFailedCheckAWaitingCopyWaitsForASuccessfulOne() async {
        struct Down: Error {}
        var now = Date(timeIntervalSince1970: 1_800_000_000)
        let u = makeUpdater()
        u.now = { now }
        clock.regularHours = true
        await u.check(userInitiated: false)
        XCTAssertTrue(u.confirmed)
        backend.fetchError = Down()
        now += 24 * 3600
        await u.tick()  // due, fails, during regular hours
        XCTAssertFalse(u.confirmed)
        clock.regularHours = false
        now += 60
        await u.tick()
        XCTAssertEqual(backend.commits, 0, "not on stale information")
        XCTAssertTrue(u.statusText.contains("waits for the next successful check"), u.statusText)
        XCTAssertEqual(backend.fetches, 2, "no retry within the hour")
        now += 3600
        await u.tick()
        XCTAssertEqual(backend.fetches, 3, "retried after an hour, not a day")
        XCTAssertEqual(backend.commits, 0)
        backend.fetchError = nil
        now += 3600
        await u.tick()
        XCTAssertEqual(backend.fetches, 4)
        XCTAssertEqual(backend.commits, 1, "confirmed, then installed")
    }

    func testAFreshClickInstallsAnUnconfirmedCopy() async {
        struct Down: Error {}
        let u = makeUpdater()
        clock.regularHours = true
        await u.check(userInitiated: false)
        backend.fetchError = Down()
        await u.check(userInitiated: true)  // fails: not confirmed any more
        XCTAssertFalse(u.confirmed)
        await u.installPending(shown: AppVersion("0.4.0"))
        XCTAssertEqual(backend.commits, 1, "the user's own click")
    }

    /// The menu was drawn for 0.4.0; a background check then found 0.5.0. Choosing the item
    /// offers 0.5.0 in a window instead of installing a version the user didn't see.
    func testTheMenuItemInstallsOnlyTheVersionItShows() async {
        for stagedFirst in [false, true] {
            backend = FakeBackend()
            prompts = FakePrompts()
            clock = FakeClock()
            UserDefaults(suiteName: suite)!.removePersistentDomain(forName: suite)
            autoInstall = stagedFirst
            if stagedFirst { clock.regularHours = true }
            let u = makeUpdater()
            await u.check(userInitiated: false)
            XCTAssertEqual((u.staged?.version ?? u.pending?.version), AppVersion("0.4.0"))
            let shown = AppVersion("0.4.0")
            backend.publish("0.5.0")
            await u.check(userInitiated: false)
            XCTAssertEqual((u.staged?.version ?? u.pending?.version), AppVersion("0.5.0"), "stagedFirst \(stagedFirst)")
            prompts.accepts = false
            await u.installPending(shown: shown)
            XCTAssertEqual(prompts.offers, 1, "asked about 0.5.0")
            XCTAssertEqual(backend.commits, 0, "declined: nothing installed")
            prompts.accepts = true
            await u.installPending(shown: shown)
            XCTAssertEqual(u.installed, AppVersion("0.5.0"), "accepted in the window: 0.5.0")
        }
    }

    func testTheMenuItemForTheVersionOnOfferInstallsWithoutAnotherWindow() async {
        autoInstall = false
        let u = makeUpdater()
        await u.check(userInitiated: false)
        await u.installPending(shown: AppVersion("0.4"))  // 0.4 and 0.4.0 are the same version
        XCTAssertEqual(prompts.offers, 0)
        XCTAssertEqual(backend.commits, 1)
    }

    /// No launch-time sweep (QA round 3, U2, P1): given a path recorded under the old key and a
    /// folder with the download prefix, the real updater's `start()`, `tick()` and
    /// `discardStaged()` delete neither.
    func testStartDeletesNothing() async throws {
        let fm = FileManager.default
        let recorded = fm.temporaryDirectory.appendingPathComponent("QA-recorded-\(UUID().uuidString)", isDirectory: true)
        let prefixed = fm.temporaryDirectory.appendingPathComponent("\(UpdateInstaller.workPrefix)QA-\(UUID().uuidString)", isDirectory: true)
        for d in [recorded, prefixed] {
            try fm.createDirectory(at: d, withIntermediateDirectories: true)
            try Data("keep".utf8).write(to: d.appendingPathComponent("marker"))
        }
        let defaults = UserDefaults(suiteName: suite)!
        defaults.set(recorded.path, forKey: "updateStagingFolder")
        defer { try? fm.removeItem(at: recorded); try? fm.removeItem(at: prefixed) }
        let u = Updater(backend: LiveUpdateBackend(current: AppVersion("0.3.0")), prompts: prompts, current: AppVersion("0.3.0"),
                        defaults: defaults, autoCheck: { false }, autoInstall: { false }, canAct: { false }, isQuiet: { false })
        u.start()
        await u.tick()
        u.discardStaged()
        XCTAssertTrue(fm.fileExists(atPath: recorded.appendingPathComponent("marker").path))
        XCTAssertTrue(fm.fileExists(atPath: prefixed.appendingPathComponent("marker").path))
    }
}
