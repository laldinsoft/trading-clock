import Foundation
import TradingClockCore
import XCTest
@testable import TradingClock

/// QA's round 2 on PR #10 (24 Dec 2026, `qa/work/2026-12-24-trading-clock-updater/r2/`): an old
/// offer, a copy moved before the reopen, and notices that outlive what they said.
@MainActor
final class UpdaterRoundThreeTests: XCTestCase {
    private var b: FakeBackend!
    private var p: FakePrompts!
    private var clock = Date(timeIntervalSince1970: 1_800_000_000)
    private var gateOpen = true, reopenOpen = true
    private let suite = "trading-clock.tests.r3"

    override func setUp() async throws {
        UserDefaults(suiteName: suite)!.removePersistentDomain(forName: suite)
        b = FakeBackend()
        p = FakePrompts()
        clock = Date(timeIntervalSince1970: 1_800_000_000)
        gateOpen = true
        reopenOpen = true
    }

    override func tearDown() async throws { UserDefaults(suiteName: suite)!.removePersistentDomain(forName: suite) }

    private func makeUpdater(auto: Bool = false) -> Updater {
        let u = Updater(backend: b, prompts: p, current: AppVersion("0.3.0"), defaults: UserDefaults(suiteName: suite)!,
                        autoCheck: { true }, autoInstall: { auto },
                        canAct: { [unowned self] in gateOpen }, isQuiet: { [unowned self] in gateOpen },
                        mayReopen: { [unowned self] _ in reopenOpen })
        u.now = { [unowned self] in clock }
        return u
    }

    private func until(_ condition: () -> Bool) async {
        for _ in 0..<1000 where !condition() { await Task.yield() }
        XCTAssertTrue(condition(), "timed out")
    }

    // MARK: 1. An old offer

    /// Install on an offer opened more than ten minutes after the last successful check: it
    /// checks again first. Same version: it goes on. Newer: asked again. Withdrawn: said to be
    /// gone. Failed: said, and nothing installs. For an offer on a waiting copy, and on one not
    /// yet downloaded.
    func testInstallOnAStaleOfferChecksAgainFirst() async {
        for staged in [false, true] {
            for latest in ["same", "newer", "withdrawn", "failed"] {
                UserDefaults(suiteName: suite)!.removePersistentDomain(forName: suite)
                b = FakeBackend(); p = FakePrompts()
                let label = "staged \(staged) \(latest)"
                gateOpen = !staged  // a waiting copy: staged while the gate was shut
                let u = makeUpdater(auto: staged)
                await u.check(userInitiated: false)
                XCTAssertEqual(u.staged != nil, staged, label)
                gateOpen = true
                p.holdOffer = true
                let check = Task { await u.check(userInitiated: true) }
                await until { p.offerHold != nil }
                XCTAssertEqual(b.fetches, 2, label)
                clock += 11 * 60
                switch latest {
                case "newer": b.publish("0.5.0")
                case "withdrawn": b.publish("0.3.0")
                case "failed": b.fetchError = URLError(.timedOut)
                default: break
                }
                p.holdOffer = false
                p.answer(.install)
                await check.value
                XCTAssertEqual(b.fetches, 3, "\(label): checked again before acting")
                switch latest {
                case "same":
                    XCTAssertEqual(u.installed, AppVersion("0.4.0"), label)
                case "newer":
                    XCTAssertEqual(p.offers, 2, "\(label): asked again")
                    XCTAssertEqual(u.installed, AppVersion("0.5.0"), "\(label): accepted the second time")
                case "withdrawn":
                    XCTAssertEqual(b.commits, 0, label)
                    XCTAssertEqual(p.informed, ["Trading Clock 0.4.0 is no longer available."], label)
                    XCTAssertNil(u.staged, "\(label): the withdrawn copy is dropped")
                default:
                    XCTAssertEqual(b.commits, 0, label)
                    XCTAssertEqual(p.informed, ["Couldn't check for updates."], label)
                }
                b.fetchError = nil
            }
        }
    }

    /// Within ten minutes of a successful check, Install goes on without another.
    func testInstallOnAFreshOfferDoesntCheckAgain() async {
        p.holdOffer = true
        let u = makeUpdater()
        let check = Task { await u.check(userInitiated: true) }
        await until { p.offerHold != nil }
        clock += 9 * 60
        p.answer(.install)
        await check.value
        XCTAssertEqual(b.fetches, 1)
        XCTAssertEqual(b.commits, 1)
    }

    /// The menu item is an offer too: an old one checks again first.
    func testTheMenuItemOnAStaleOfferChecksAgainFirst() async {
        let u = makeUpdater()
        await u.check(userInitiated: false)
        clock += 30 * 60
        b.publish("0.3.0")
        await u.installPending(shown: AppVersion("0.4.0"))
        XCTAssertEqual(b.fetches, 2)
        XCTAssertEqual(b.prepares, 0)
        XCTAssertEqual(p.informed, ["Trading Clock 0.4.0 is no longer available."])
    }

    /// QA's probe: a copy staged near a bell, Check again, the offer left open, the release
    /// withdrawn, and a day passes. When the check falls due the offer closes unanswered, the
    /// check runs and drops the withdrawn copy. Nothing goes in.
    func testAnOfferLeftOpenClosesWhenACheckFallsDue() async {
        gateOpen = false
        let u = makeUpdater(auto: true)
        await u.check(userInitiated: false)
        XCTAssertNotNil(u.staged)
        gateOpen = true
        p.holdOffer = true
        let check = Task { await u.check(userInitiated: true) }
        await until { p.offerHold != nil }
        b.publish("0.3.0")
        for _ in 0..<1460 { clock += 60; await u.tick(); await Task.yield() }
        await check.value
        XCTAssertNil(p.offerHold, "the offer closed")
        XCTAssertGreaterThanOrEqual(b.fetches, 3, "checks went on")
        XCTAssertNil(u.staged, "the withdrawn copy was dropped")
        XCTAssertEqual(b.commits, 0)
        XCTAssertTrue(p.informed.isEmpty, "closed without a word")
    }

    // MARK: 2. Before quitting to reopen

    /// The copy at the app's path isn't the one put there (moved, or replaced by another folder):
    /// the clock keeps running and says so. Straight after the swap, and after a reopen that
    /// waited for a bell.
    func testACopyMovedOrReplacedBeforeTheReopenKeepsTheClockRunning() async {
        for waited in [false, true] {
            b = FakeBackend(); p = FakePrompts()
            UserDefaults(suiteName: suite)!.removePersistentDomain(forName: suite)
            reopenOpen = !waited
            let u = makeUpdater()
            if !waited { b.inPlace = false }
            await u.check(userInitiated: true)
            XCTAssertEqual(b.commits, 1)
            if waited {
                XCTAssertEqual(b.relaunches, 0, "waits for the bell")
                b.inPlace = false  // moved or replaced meanwhile
                reopenOpen = true
                clock += 60
                await u.tick()
            }
            XCTAssertEqual(b.relaunches, 0, "waited \(waited): no quit into another copy")
            XCTAssertEqual(p.informed.last, "Trading Clock 0.4.0 is installed.", "waited \(waited)")
            XCTAssertTrue(u.statusText.contains("quit and reopen Trading Clock"), u.statusText)
            await u.tick()
            XCTAssertEqual(b.relaunches, 0, "and it doesn't try again")
        }
    }

    // MARK: 3. Old notices go away

    /// "Will install shortly", then Not Now: the notice goes.
    func testTheHeldNoticeGoesAfterNotNow() async {
        gateOpen = false
        let u = makeUpdater()
        await u.check(userInitiated: true)
        XCTAssertEqual(p.showing?.title, "Trading Clock 0.4.0 will install shortly.")
        p.accepts = false
        await u.check(userInitiated: true)
        XCTAssertFalse(u.approved)
        XCTAssertNil(p.showing, "the promise is no longer true")
    }

    /// The held notice also goes when the waiting copy is replaced by a newer release.
    func testTheHeldNoticeGoesWhenTheCopyIsSuperseded() async {
        gateOpen = false
        let u = makeUpdater()
        await u.check(userInitiated: true)
        XCTAssertNotNil(p.showing)
        b.publish("0.5.0")
        await u.check(userInitiated: false)
        XCTAssertNil(p.showing)
    }

    /// "Already running" goes once the updater is free.
    func testTheBusyNoticeGoesWhenTheUpdaterIsFree() async {
        let u = makeUpdater()
        await u.check(userInitiated: false)
        b.holdFetch = true
        let refresh = Task { await u.check(userInitiated: false) }
        await until { b.fetchHold != nil }
        await u.installPending(shown: AppVersion("0.4.0"))
        XCTAssertEqual(p.showing?.title, "An update check or install is already running.")
        b.holdFetch = false
        b.resumeFetch()
        await refresh.value
        XCTAssertNil(p.showing)
    }

    /// A one-off message isn't retired by either.
    func testAnOrdinaryMessageStays() async {
        b.publish("0.3.0")
        let u = makeUpdater()
        await u.check(userInitiated: true)
        XCTAssertEqual(p.showing?.title, "Trading Clock is up to date.")
    }
}
