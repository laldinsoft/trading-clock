import Foundation
import TradingClockCore
import XCTest
@testable import TradingClock

/// Trading Clock's own rules (nothing installs during a simulation or the tour, or near a bell,
/// whoever asked), held clicks and Not Now, ported from Curtain's QA rounds 1 to 3.
@MainActor
final class HeldInstallTests: XCTestCase {
    /// One updater with stand-ins, and a record of what the clock was doing at each swap.
    @MainActor
    final class Rig: UpdateBackend {
        let b = FakeBackend(), c = FakeClock(), p = FakePrompts()
        var auto = false
        let suite = "trading-clock.tests.held." + UUID().uuidString
        var observed: [String] = []
        var clock = Date(timeIntervalSince1970: 1_800_000_000)
        lazy var u: Updater = restarted()

        /// A new updater on the same defaults, as after a restart.
        func restarted() -> Updater {
            let u = Updater(backend: self, prompts: p, current: AppVersion("0.3.0"), defaults: UserDefaults(suiteName: suite)!,
                            autoCheck: { true }, autoInstall: { [unowned self] in auto },
                            canAct: { [unowned self] in c.canAct }, isQuiet: { [unowned self] in c.isQuiet })
            u.now = { [unowned self] in clock }
            return u
        }

        func fetchRelease() async throws -> ReleaseInfo { try await b.fetchRelease() }
        func prepare(_ r: ReleaseInfo, current: AppVersion?) async throws -> UpdateInstaller.Staged { try await b.prepare(r, current: current) }
        func reverify(_ s: UpdateInstaller.Staged) async throws -> UpdateInstaller.Verified { try await b.reverify(s) }
        func swap(_ s: UpdateInstaller.Staged, verified: UpdateInstaller.Verified) throws {
            observed.append("swap simulating \(c.simulating) touring \(c.touring) bell \(c.bellNear)")
            try b.swap(s, verified: verified)
        }
        func relaunch() -> Bool { observed.append("relaunch"); return b.relaunch() }
        func checkReplaceable() throws {}
        func isInPlace(_ s: UpdateInstaller.Staged, verified: UpdateInstaller.Verified) -> Bool { b.isInPlace(s, verified: verified) }
        func discard(_ s: UpdateInstaller.Staged, committed: Bool) -> UpdateInstaller.Cleanup { b.discard(s, committed: committed) }
        func clean() { UserDefaults(suiteName: suite)!.removePersistentDomain(forName: suite) }

        /// Starts a check (manual unless automatic installs are on) and holds it at the fetch (0),
        /// the download (1) or the final verification (2).
        func suspend(_ stage: Int) async -> Task<Void, Never> {
            b.holdFetch = stage == 0
            b.holdPrepare = stage == 1
            b.holdReverify = stage == 2
            let t = Task { await u.check(userInitiated: !auto) }
            for _ in 0..<10_000 {
                if b.fetchHold != nil || b.prepareHold != nil || b.reverifyHold != nil { return t }
                await Task.yield()
            }
            XCTFail("hold timeout")
            return t
        }

        func resume(_ t: Task<Void, Never>) async {
            b.holdFetch = false; b.holdPrepare = false; b.holdReverify = false
            b.resumeFetch(); b.resumePrepare(); b.resumeReverify()
            await t.value
        }

        /// Turns one of the clock's three stops on or off: 0 a simulation, 1 the tour, 2 a bell near.
        func set(_ stop: Int, _ on: Bool) {
            switch stop {
            case 0: c.simulating = on
            case 1: c.touring = on
            default: c.bellNear = on
            }
        }
    }

    // MARK: Nothing installs during a simulation or the tour, or near a bell

    /// Every stop, at every stage of an automatic or a clicked install: nothing is swapped while
    /// it lasts, and the install goes in once it ends (a click even with automatic installs off).
    func testEveryStopHoldsEveryInstallUntilItEnds() async {
        var cases = 0
        for auto in [true, false] {
            for stage in 0...2 {
                for stop in 0...2 {
                    let r = Rig()
                    defer { r.clean() }
                    r.auto = auto
                    let t = await r.suspend(stage)
                    r.set(stop, true)
                    await r.resume(t)
                    let label = "auto \(auto) stage \(stage) stop \(stop)"
                    XCTAssertEqual(r.observed, [], label)
                    XCTAssertEqual(r.p.informed, auto ? [] : ["Trading Clock 0.4.0 will install shortly."],
                                   "\(label): a held click says so; an automatic install shows nothing")
                    for _ in 0..<5 { r.clock += 60; await r.u.tick() }
                    XCTAssertEqual(r.observed, [], "\(label): still on after five minutes")
                    r.set(stop, false)
                    r.clock += 60
                    await r.u.tick()
                    XCTAssertEqual(r.b.commits, 1, label)
                    XCTAssertEqual(r.observed.first, "swap simulating false touring false bell false", label)
                    XCTAssertEqual(r.b.relaunches, 1, label)
                    cases += 1
                }
            }
        }
        XCTAssertEqual(cases, 18)
    }

    /// The click itself, with a stop already on: held, never swapped, and in once it ends.
    func testAClickDuringAStopIsHeldNotRefused() async {
        for stop in 0...2 {
            let r = Rig()
            defer { r.clean() }
            r.set(stop, true)
            await r.u.check(userInitiated: true)
            XCTAssertEqual(r.p.offers, 1, "the offer still shows: it changes nothing on its own")
            XCTAssertEqual(r.b.commits, 0, "stop \(stop)")
            XCTAssertTrue(r.u.approved, "stop \(stop): the click stands")
            XCTAssertEqual(r.p.informed, ["Trading Clock 0.4.0 will install shortly."], "stop \(stop)")
            XCTAssertEqual(r.b.reverifies, 0, "stop \(stop): a refused moment costs no verification")
            XCTAssertTrue(r.u.statusText.contains("installs once no bell is near"), r.u.statusText)
            r.set(stop, false)
            await r.u.tick()
            XCTAssertEqual(r.b.commits, 1, "stop \(stop)")
        }
    }

    /// The brief: check again after the slow work, right before the swap. A stop that begins
    /// while a clicked install is verified holds it.
    func testAStopThatBeginsDuringAClicksVerificationHoldsIt() async {
        for stop in 0...2 {
            let r = Rig()
            defer { r.clean() }
            await r.u.check(userInitiated: false)  // finds 0.4.0; automatic installs are off
            r.b.holdReverify = true
            let click = Task { await r.u.installPending(shown: AppVersion("0.4.0")) }
            for _ in 0..<1000 where r.b.reverifyHold == nil { await Task.yield() }
            r.set(stop, true)
            r.b.holdReverify = false
            r.b.resumeReverify()
            await click.value
            XCTAssertEqual(r.observed, [], "stop \(stop)")
            XCTAssertNotNil(r.u.staged)
            r.set(stop, false)
            await r.u.tick()
            XCTAssertEqual(r.b.reverifies, 2, "stop \(stop): verified again")
            XCTAssertEqual(r.b.commits, 1, "stop \(stop)")
        }
    }

    // MARK: Not Now and held clicks

    func testNotNowWithdrawsAnEarlierClick() async {
        let r = Rig()
        defer { r.clean() }
        r.c.bellNear = true
        await r.u.check(userInitiated: true)       // Install, held by the bell
        XCTAssertTrue(r.u.approved)
        r.p.accepts = false
        await r.u.check(userInitiated: true)       // then Not Now
        XCTAssertEqual(r.p.offers, 2)
        XCTAssertFalse(r.u.approved, "Not Now withdrew the click")
        XCTAssertNotNil(r.u.staged, "the copy stays for a fresh click")
        r.c.bellNear = false
        r.clock += 3600; await r.u.tick()
        XCTAssertEqual(r.b.relaunches, 0)
        await r.u.installPending()
        XCTAssertEqual(r.b.relaunches, 1, "a fresh click still works")
    }

    func testNotNowHoldsBackAnAutomaticInstallForADay() async {
        let r = Rig()
        defer { r.clean() }
        r.auto = true
        r.c.regularHours = true
        await r.u.check(userInitiated: false)      // downloaded, waiting for the close
        r.p.accepts = false
        await r.u.check(userInitiated: true)       // Not Now
        r.c.regularHours = false
        r.clock += 60; await r.u.tick()
        XCTAssertEqual(r.b.commits, 0, "not reversed by the next tick")
        r.clock += 23 * 3600; await r.u.tick()
        XCTAssertEqual(r.b.commits, 0, "23 hours")
        r.clock += 3600; await r.u.tick()
        XCTAssertEqual(r.b.commits, 1, "a day later, automatic installs resume")
    }

    func testApprovalBelongsToTheVersionApproved() async {
        let r = Rig()
        defer { r.clean() }
        r.c.bellNear = true
        await r.u.check(userInitiated: true)
        XCTAssertEqual(r.u.approval, AppVersion("0.4.0"))
        r.b.publish("0.5.0")
        r.clock += 25 * 3600
        await r.u.tick()  // the due check replaces 0.4.0; automatic installs are off
        XCTAssertNil(r.u.staged)
        XCTAssertFalse(r.u.approved, "the click was for 0.4.0")
        r.c.bellNear = false
        await r.u.tick()
        XCTAssertEqual(r.b.commits, 0)
    }

    func testNotNowSurvivesARestart() async {
        let r = Rig()
        defer { r.clean() }
        r.auto = true; r.p.accepts = false
        await r.u.check(userInitiated: true)  // Not Now to 0.4.0
        XCTAssertTrue(r.u.isDeclined(AppVersion("0.4.0")!))
        r.u.discardStaged()
        let next = r.restarted()
        XCTAssertTrue(next.isDeclined(AppVersion("0.4.0")!), "kept in the defaults")
        r.clock += 30
        await next.check(userInitiated: false)  // the launch check downloads it
        r.clock += 30; await next.tick()
        XCTAssertEqual(r.b.commits, 0, "a day's deferral, across the restart")
        XCTAssertTrue(next.statusText.hasSuffix("is ready to install"), next.statusText)
    }

    func testNotNowHoldsForEachVersionDeclined() async {
        let r = Rig()
        defer { r.clean() }
        r.auto = true; r.p.accepts = false
        await r.u.check(userInitiated: true)                         // Not Now to 0.4.0
        r.b.publish("0.5.0"); await r.u.check(userInitiated: true)  // and to 0.5.0
        r.b.publish("0.4.0")
        await r.u.check(userInitiated: false)                        // 0.5.0 withdrawn: 0.4.0 is the latest again
        XCTAssertEqual(r.b.commits, 0, "both deferrals kept")
        XCTAssertTrue(r.u.isDeclined(AppVersion("0.4.0")!) && r.u.isDeclined(AppVersion("0.5.0")!))
        XCTAssertFalse(r.u.isDeclined(AppVersion("0.6.0")!), "a version never declined")
    }

    func testAClickOverridesNotNowForThatVersion() async {
        let r = Rig()
        defer { r.clean() }
        r.auto = true; r.p.accepts = false
        await r.u.check(userInitiated: true)
        XCTAssertTrue(r.u.isDeclined(AppVersion("0.4.0")!))
        r.p.accepts = true
        await r.u.check(userInitiated: true)  // Install this time
        XCTAssertEqual(r.b.commits, 1)
        XCTAssertFalse(r.u.isDeclined(AppVersion("0.4.0")!))
    }

    /// A copy staged, Not Now, then the feed changes. Just before a day nothing happens; at a
    /// day the check runs first, then whatever is current goes in.
    func testNotNowExpiresAtADayAndTheCheckComesFirst() async {
        for latest in ["0.3.0", "0.4.0", "0.5.0"] {
            let r = Rig()
            defer { r.clean() }
            r.auto = true; r.p.accepts = false
            r.c.regularHours = true
            await r.u.check(userInitiated: false)
            r.c.regularHours = false
            await r.u.check(userInitiated: true)  // Not Now
            r.b.publish(latest)
            r.clock += 86_399.99
            await r.u.tick()
            XCTAssertEqual(r.b.commits, 0, latest)
            r.clock += 0.01; await r.u.tick()
            XCTAssertEqual(r.u.installed, latest == "0.3.0" ? nil : AppVersion(latest), latest)
        }
    }

    // MARK: Curtain's QA round 3

    /// The daily check falls due while a waiting copy is being verified (at 86,399 s, then two
    /// seconds pass). The check runs first: the release was withdrawn, so nothing goes in.
    /// Both the automatic and the held path.
    func testACheckThatFallsDueDuringVerificationComesFirst() async {
        for held in [false, true] {
            let r = Rig()
            defer { r.clean() }
            r.auto = !held
            if held {
                r.c.bellNear = true
                await r.u.check(userInitiated: true)  // click Install, held by the bell
            } else {
                r.c.regularHours = true
                await r.u.check(userInitiated: false)
            }
            XCTAssertNotNil(r.u.staged)
            r.c.bellNear = false; r.c.regularHours = false
            r.clock += 86_399
            r.b.holdReverify = true
            let tick = Task { await r.u.tick() }
            for _ in 0..<1000 where r.b.reverifyHold == nil { await Task.yield() }
            r.b.publish("0.3.0")  // withdrawn meanwhile
            r.clock += 2
            await r.u.tick()      // busy: does nothing
            r.b.holdReverify = false
            r.b.resumeReverify()
            await tick.value
            let label = held ? "held" : "automatic"
            XCTAssertEqual(r.b.fetches, 2, "\(label): checked before the decision")
            XCTAssertEqual(r.b.commits, 0, "\(label): the withdrawn copy didn't go in")
            XCTAssertNil(r.u.staged, label)
        }
    }

    func testACheckThatFallsDueDuringVerificationThenInstallsTheSameVersion() async {
        let r = Rig()
        defer { r.clean() }
        r.auto = true
        r.c.regularHours = true
        await r.u.check(userInitiated: false)
        r.c.regularHours = false
        r.clock += 86_399
        r.b.holdReverify = true
        let tick = Task { await r.u.tick() }
        for _ in 0..<1000 where r.b.reverifyHold == nil { await Task.yield() }
        r.clock += 2
        r.b.holdReverify = false
        r.b.resumeReverify()
        await tick.value
        XCTAssertEqual(r.b.fetches, 2)
        XCTAssertEqual(r.b.commits, 1, "still the latest: installed after the check")
    }

    /// With automatic installs off: a click on a fresh offer, held because a bell came near
    /// during the final check; then a check fails. A held click waits for a check that succeeds.
    func testAHeldClickAfterAFailedCheckWaitsForASuccessfulCheck() async {
        struct Down: Error {}
        let r = Rig()
        defer { r.clean() }
        await r.u.check(userInitiated: false)  // finds 0.4.0, nothing downloaded
        XCTAssertNotNil(r.u.pending)
        r.b.holdReverify = true
        let click = Task { await r.u.installPending(shown: AppVersion("0.4.0")) }
        for _ in 0..<1000 where r.b.reverifyHold == nil { await Task.yield() }
        r.c.bellNear = true
        r.b.holdReverify = false
        r.b.resumeReverify()
        await click.value
        XCTAssertNotNil(r.u.staged)
        XCTAssertTrue(r.u.approved)
        r.b.fetchError = Down()
        r.clock += 24 * 3600
        await r.u.tick()                        // the daily check fails
        XCTAssertFalse(r.u.confirmed)
        r.c.bellNear = false
        r.clock += 60
        await r.u.tick()
        XCTAssertEqual(r.b.commits, 0, "held, and the last check failed")
        r.b.fetchError = nil
        r.clock += 3600
        await r.u.tick()                        // the hourly retry succeeds
        XCTAssertEqual(r.b.commits, 1)
    }

    /// The brief (round 3): Install on an offer whose last successful check is over ten minutes
    /// old checks again first. With the feed down, it says so and installs nothing; once the
    /// feed is back, the same click goes in.
    func testAClickOnAStaleOfferWhileTheFeedIsDownInstallsNothing() async {
        struct Down: Error {}
        let r = Rig()
        defer { r.clean() }
        await r.u.check(userInitiated: false)
        r.b.fetchError = Down()
        r.clock += 24 * 3600
        await r.u.tick()
        await r.u.installPending(shown: AppVersion("0.4.0"))
        XCTAssertEqual(r.b.commits, 0)
        XCTAssertEqual(r.b.prepares, 0)
        XCTAssertEqual(r.p.informed, ["Couldn't check for updates."])
        r.b.fetchError = nil
        await r.u.installPending(shown: AppVersion("0.4.0"))
        XCTAssertEqual(r.b.commits, 1, "checked again, the same version: it goes on")
    }

    // MARK: Other order-of-operations checks

    func testAHeldInstallThatFailsShowsNoWindow() async {
        for step in [1, 2] {
            let r = Rig()
            defer { r.clean() }
            r.auto = true
            r.c.regularHours = true
            if step == 1 { r.b.prepareError = UpdateInstaller.Failure.checksumMismatch }
            await r.u.check(userInitiated: false)
            if step == 2 {
                r.b.reverifyError = UpdateInstaller.Failure.untrustedApp("QA")
                r.c.regularHours = false
                await r.u.tick()
            }
            XCTAssertTrue(r.p.informed.isEmpty, "step \(step)")
            XCTAssertTrue(r.observed.isEmpty, "step \(step)")
            XCTAssertNil(r.u.staged, "step \(step)")
            if case .failed = r.u.state {} else { XCTFail("step \(step): \(r.u.state)") }
        }
    }

    func testQuitDuringTheFinalCheckExchangesNothing() async {
        let r = Rig()
        defer { r.clean() }
        let t = await r.suspend(2)
        r.u.discardStaged()
        await r.resume(t)
        XCTAssertNil(r.u.staged)
        XCTAssertEqual(r.b.discards, [false])
        XCTAssertTrue(r.observed.isEmpty)
    }

    // MARK: The live gate, near a real bell

    private func liveRig() -> (ClockModel, LineOptions, String) {
        let name = "trading-clock.tests.gate." + UUID().uuidString
        let settings = AppSettings(defaults: UserDefaults(suiteName: name)!, secret: MemorySecret())
        return (ClockModel(settings: settings), settings.lineOptions, name)
    }

    /// Wednesday 9 December 2026, New York time. 19:40 is after-hours, more than ten minutes
    /// from the 20:00 close and its heads-up; 19:51 is within ten minutes of the close; 13:00 is
    /// regular hours with no bell near.
    func testTheLiveGateAtRealTimes() {
        let (model, options, name) = liveRig()
        defer { UserDefaults(suiteName: name)!.removePersistentDomain(forName: name) }
        let wed = Day(2026, 12, 9)
        func gate(_ h: Int, _ m: Int, automatic: Bool) -> Bool {
            Updater.mayRelaunch(at: wed.at(hour: h, minute: m), model: model, options: options, automatic: automatic)
        }
        XCTAssertTrue(gate(19, 40, automatic: true))
        XCTAssertTrue(gate(19, 40, automatic: false))
        XCTAssertFalse(gate(19, 51, automatic: true), "the after-hours close at 20:00")
        XCTAssertFalse(gate(19, 51, automatic: false), "a click waits for the bell too")
        XCTAssertFalse(gate(9, 25, automatic: false), "the open at 09:30")
        XCTAssertFalse(gate(13, 0, automatic: true), "regular hours")
        XCTAssertTrue(gate(13, 0, automatic: false), "a click may go in during regular hours")
    }

    func testTheLiveGateRefusesDuringASimulation() {
        let (model, options, name) = liveRig()
        defer { UserDefaults(suiteName: name)!.removePersistentDomain(forName: name) }
        let quiet = Day(2026, 12, 9).at(hour: 19, minute: 40)
        model.simulate(.open, secondsBefore: 10)
        XCTAssertFalse(Updater.mayRelaunch(at: quiet, model: model, options: options, automatic: true))
        XCTAssertFalse(Updater.mayRelaunch(at: quiet, model: model, options: options, automatic: false))
        model.stopSimulating()
        XCTAssertTrue(Updater.mayRelaunch(at: quiet, model: model, options: options, automatic: false))
    }

    /// QA (Curtain round 2, for Trading Clock): retest a near bell after slow work. With the live
    /// gate on a moving clock, verification starts at 19:40 and ends at 19:51: no swap. At 20:11,
    /// clear of the close, it goes in.
    func testANearBellAfterTheSlowWorkHoldsTheSwap() async {
        let (model, options, name) = liveRig()
        defer { UserDefaults(suiteName: name)!.removePersistentDomain(forName: name) }
        let wed = Day(2026, 12, 9)
        var now = wed.at(hour: 19, minute: 40)
        let b = FakeBackend(), p = FakePrompts()
        let suite = "trading-clock.tests.nearbell." + UUID().uuidString
        defer { UserDefaults(suiteName: suite)!.removePersistentDomain(forName: suite) }
        let u = Updater(backend: b, prompts: p, current: AppVersion("0.3.0"), defaults: UserDefaults(suiteName: suite)!,
                        autoCheck: { true }, autoInstall: { true },
                        canAct: { Updater.mayRelaunch(at: now, model: model, options: options, automatic: false,
                                                      spare: UpdateTiming.restartSpare) },
                        isQuiet: { Updater.mayRelaunch(at: now, model: model, options: options, automatic: true,
                                                       spare: UpdateTiming.restartSpare) })
        u.now = { now }
        b.holdReverify = true
        let check = Task { await u.check(userInitiated: false) }
        for _ in 0..<1000 where b.reverifyHold == nil { await Task.yield() }
        XCTAssertNotNil(b.reverifyHold, "19:40 is quiet: the final check started")
        now = wed.at(hour: 19, minute: 51)
        b.holdReverify = false
        b.resumeReverify()
        await check.value
        XCTAssertEqual(b.commits, 0, "19:51: the close is nine minutes away")
        XCTAssertNotNil(u.staged)
        now = wed.at(hour: 20, minute: 5)
        await u.tick()
        XCTAssertEqual(b.commits, 0, "20:05: five minutes after the close")
        now = wed.at(hour: 20, minute: 11)
        await u.tick()
        XCTAssertEqual(b.commits, 1, "20:11: clear of it")
    }
}
