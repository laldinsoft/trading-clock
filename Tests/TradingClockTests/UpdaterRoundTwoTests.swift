import AppKit
import Foundation
import TradingClockCore
import XCTest
@testable import TradingClock

/// QA's round on PR #10 (24 Dec 2026), from `qa/work/2026-12-24-trading-clock-updater/Timing.swift`
/// and `Modal.swift`: no restart inside the bell window, windows that never stop the clock, no
/// silent clicks, Release Notes, a clock set back, and the failed check's message.
@MainActor
final class UpdaterRoundTwoTests: XCTestCase {
    /// The live gate on a moving clock, as `Updater.live` builds it, with a backend that can
    /// let time pass during the clean-up after the swap.
    @MainActor
    final class Rig: UpdateBackend {
        let b = FakeBackend(), p = FakePrompts()
        let suite = "trading-clock.tests.r2." + UUID().uuidString
        lazy var d = UserDefaults(suiteName: suite)!
        lazy var settings: AppSettings = {
            let s = AppSettings(defaults: d, secret: MemorySecret())
            s.muted = true
            s.headsUpMinutes = 0
            return s
        }()
        lazy var model: ClockModel = {
            let m = ClockModel(settings: settings)
            m.calendar = NYSECalendar()
            return m
        }()
        var auto = false
        /// Wednesday 9 December 2026, 20:00 New York: the after-hours close.
        let bell = Day(2026, 12, 9).at(hour: 20, minute: 0)
        lazy var now = bell.addingTimeInterval(-1200)
        /// Seconds that pass during the clean-up after the swap (a sleep, a clock jump).
        var delay: TimeInterval = 0
        var swapsAt: [TimeInterval] = [], reopensAt: [TimeInterval] = []

        func gate(_ automatic: Bool, spare: TimeInterval) -> Bool {
            Updater.mayRelaunch(at: now, model: model, options: settings.lineOptions, automatic: automatic, spare: spare)
        }
        lazy var u: Updater = {
            let spare = UpdateTiming.restartSpare
            let u = Updater(backend: self, prompts: p, current: AppVersion("0.3.0"), defaults: d,
                            autoCheck: { true }, autoInstall: { [unowned self] in auto },
                            canAct: { [unowned self] in gate(false, spare: spare) },
                            isQuiet: { [unowned self] in gate(true, spare: spare) },
                            mayReopen: { [unowned self] automatic in gate(automatic, spare: 0) })
            u.now = { [unowned self] in now }
            return u
        }()
        /// Seconds from now to the bell.
        var left: TimeInterval { bell.timeIntervalSince(now) }

        func fetchRelease() async throws -> ReleaseInfo { try await b.fetchRelease() }
        func prepare(_ r: ReleaseInfo, current: AppVersion?) async throws -> UpdateInstaller.Staged { try await b.prepare(r, current: current) }
        func reverify(_ s: UpdateInstaller.Staged) async throws -> UpdateInstaller.Verified { try await b.reverify(s) }
        func swap(_ s: UpdateInstaller.Staged, verified: UpdateInstaller.Verified) throws {
            swapsAt.append(left)
            try b.swap(s, verified: verified)
        }
        func discard(_ s: UpdateInstaller.Staged, committed: Bool) -> UpdateInstaller.Cleanup {
            if committed { now += delay }
            return b.discard(s, committed: committed)
        }
        func checkReplaceable() throws {}
        func isInPlace(_ s: UpdateInstaller.Staged, verified: UpdateInstaller.Verified) -> Bool { b.isInPlace(s, verified: verified) }
        func relaunch() -> Bool { reopensAt.append(left); return b.relaunch() }
        func clean() { d.removePersistentDomain(forName: suite) }
    }

    // MARK: 1. No restart inside the ten minutes before a bell

    /// The swap asks for a minute on top of the ten: QA's 19:49:59.9 no longer passes.
    func testTheSwapAsksForASpareMinute() {
        let r = Rig()
        defer { r.clean() }
        r.now = r.bell.addingTimeInterval(-600.1)
        XCTAssertTrue(r.gate(false, spare: 0), "outside the ten minutes")
        XCTAssertFalse(r.gate(false, spare: UpdateTiming.restartSpare), "but not a minute clear of them")
        r.now = r.bell.addingTimeInterval(-660.1)
        XCTAssertTrue(r.gate(false, spare: UpdateTiming.restartSpare))
        XCTAssertTrue(r.gate(true, spare: UpdateTiming.restartSpare), "after-hours is outside regular hours")
    }

    /// QA's boundary probe, on all three paths: the swap starts 660.1 s before the bell. An
    /// ordinary clean-up (0.2 s) reopens at once, outside the margin. A sleep or a clock jump
    /// during the clean-up (600.1 s) leaves the new copy in place and the reopen waits until the
    /// bell is ten minutes past. One exchange, and no reopen inside the margin.
    func testNoReopenInsideTheBellWindowOnAnyPath() async {
        for how in ["automatic", "clicked", "held"] {
            for delay in [0.2, 600.1] {
                let r = Rig()
                defer { r.clean() }
                let label = "\(how) \(delay)"
                r.auto = how == "automatic"
                r.delay = delay
                r.now = r.bell.addingTimeInterval(-660.1)
                if how == "held" {
                    r.model.simulate(.open, staysSimulated: true)
                    await r.u.check(userInitiated: true)
                    XCTAssertTrue(r.u.approved, label)
                    XCTAssertEqual(r.b.commits, 0, label)
                    r.model.stopSimulating()
                    await r.u.tick()
                } else {
                    await r.u.check(userInitiated: how == "clicked")
                }
                XCTAssertEqual(r.b.commits, 1, label)
                XCTAssertEqual(r.swapsAt.count, 1, label)
                XCTAssertGreaterThan(r.swapsAt[0], 660, label)
                if delay < 1 {
                    XCTAssertEqual(r.reopensAt.count, 1, "\(label): reopened straight after an ordinary swap")
                    XCTAssertGreaterThan(r.reopensAt[0], 600, label)
                    continue
                }
                XCTAssertEqual(r.reopensAt, [], "\(label): no reopen 60 s before the bell")
                XCTAssertEqual(r.u.installed, AppVersion("0.4.0"), "\(label): the exchange stays final")
                XCTAssertTrue(r.u.statusText.contains("the clock reopens once no bell is near"), r.u.statusText)
                for _ in 0..<10 { r.now += 60; await r.u.tick() }  // 20:00 to 20:09, one tick a minute
                XCTAssertEqual(r.reopensAt, [], "\(label): still inside the ten minutes after the bell")
                r.now += 60
                await r.u.tick()
                XCTAssertEqual(r.reopensAt.count, 1, label)
                XCTAssertLessThanOrEqual(r.reopensAt[0], -600, "\(label): reopened ten minutes after the bell")
                XCTAssertEqual(r.b.commits, 1, "\(label): one exchange")
            }
        }
    }

    /// What QA's probe did on #10 head: the final check at 600.1 s before the bell. Now
    /// nothing is swapped then, by any path; a click is held and says so.
    func testAtQAsMomentNothingIsSwapped() async {
        for auto in [true, false] {
            let r = Rig()
            defer { r.clean() }
            r.auto = auto
            r.now = r.bell.addingTimeInterval(-600.1)
            await r.u.check(userInitiated: !auto)
            XCTAssertEqual(r.b.commits, 0, "auto \(auto)")
            XCTAssertNotNil(r.u.staged)
            XCTAssertEqual(r.p.informed, auto ? [] : ["Trading Clock 0.4.0 will install shortly."])
        }
    }

    /// The reopen that waits says so when the user asks.
    func testAWaitingReopenSaysSo() async {
        let r = Rig()
        defer { r.clean() }
        r.delay = 600.1
        r.now = r.bell.addingTimeInterval(-660.1)
        await r.u.check(userInitiated: true)
        XCTAssertEqual(r.reopensAt, [])
        await r.u.check(userInitiated: true)
        await r.u.installPending()
        XCTAssertEqual(r.p.informed, ["Trading Clock 0.4.0 is installed.", "Trading Clock 0.4.0 is installed."])
        XCTAssertEqual(r.b.fetches, 1, "no more checks")
    }

    // MARK: 2. Update windows never stop the clock

    /// QA's modal probe, with the real windows (built, never shown) and the main run loop. A
    /// click one second before the 20:00 close is held, and its window stays up; an offer is
    /// open beside it. Meanwhile a main-queue timer, the clock's own kind, ticks the real
    /// `ClockModel` across the bell: seconds advance, and the close fires once, on time.
    func testTheClockKeepsTickingWithUpdateWindowsOpen() async throws {
        _ = NSApplication.shared
        let r = Rig()
        defer { r.clean() }
        let prompts = AlertPrompts()
        var presented: [NSWindow] = []
        prompts.present = { presented.append($0) }
        prompts.openPage = { _ in XCTFail("no page in this test") }
        let model = r.model, bell = r.bell
        let u = Updater(backend: r.b, prompts: prompts, current: AppVersion("0.3.0"), defaults: r.d,
                        autoCheck: { false }, autoInstall: { false },
                        canAct: { Updater.mayRelaunch(at: bell.addingTimeInterval(-1), model: model, options: model.settings.lineOptions,
                                                      automatic: false, spare: UpdateTiming.restartSpare) },
                        isQuiet: { false })
        await u.check(userInitiated: false)
        await u.installPending(shown: AppVersion("0.4.0"))  // held: the close is a second away
        XCTAssertEqual(presented.count, 1, "the held-click window is up")
        XCTAssertEqual(r.b.commits, 0)
        let offer = Task { await prompts.offer(r.b.release, current: AppVersion("0.3.0")) }
        for _ in 0..<1000 where presented.count < 2 { await Task.yield() }
        XCTAssertEqual(prompts.windows.count, 2, "both windows up")

        model.systemWillSleep(); model.systemDidWake()
        model.tick(real: bell.addingTimeInterval(-1.5))
        let start = Date()
        var ticks: [String] = [], firedAt: [TimeInterval] = []
        var wasFired = model.justFired != nil
        let timer = DispatchSource.makeTimerSource(queue: .main)
        timer.schedule(deadline: .now() + 0.25, repeating: 0.25, leeway: .milliseconds(5))
        timer.setEventHandler {
            MainActor.assumeIsolated {
                let simulated = bell.addingTimeInterval(-1.5 + Date().timeIntervalSince(start))
                model.tick(real: simulated)
                ticks.append(model.timeText)
                let fired = model.justFired == .afterHoursClose
                if fired, !wasFired { firedAt.append(simulated.timeIntervalSince(bell)) }
                wasFired = fired
            }
        }
        timer.resume()
        try await Task.sleep(nanoseconds: 2_000_000_000)
        timer.cancel()

        XCTAssertEqual(prompts.windows.count, 2, "the windows stayed up throughout")
        XCTAssertGreaterThanOrEqual(ticks.count, 6, "the clock ticked with the windows open")
        XCTAssertGreaterThanOrEqual(Set(ticks).count, 2, "seconds advanced: \(ticks)")
        XCTAssertEqual(firedAt.count, 1, "the close fired once")
        XCTAssertLessThan(firedAt.first ?? 99, 0.5, "and on time")

        // Answering the offer still works afterwards.
        let install = try XCTUnwrap(button("Install and Relaunch", in: presented[1]))
        install.performClick(nil)
        let answer = await offer.value
        XCTAssertEqual(answer, .install)
    }

    private func button(_ title: String, in window: NSWindow) -> NSButton? {
        func find(_ view: NSView) -> NSButton? {
            if let b = view as? NSButton, b.title == title { return b }
            for sub in view.subviews { if let b = find(sub) { return b } }
            return nil
        }
        return window.contentView.flatMap(find)
    }

    // MARK: 3. A click is never lost silently

    /// QA's probe: a refresh starts between drawing the menu and the click. The click says so,
    /// for a pending and a staged version.
    func testAClickDuringARefreshSaysSo() async {
        for staged in [false, true] {
            let r = Rig()
            defer { r.clean() }
            r.now = r.bell.addingTimeInterval(-3600)
            r.auto = staged
            if staged { r.now = Day(2026, 12, 9).at(hour: 13, minute: 0) }  // regular hours: staged, not installed
            await r.u.check(userInitiated: false)
            XCTAssertEqual(r.u.staged != nil, staged)
            r.auto = false
            let shown = r.u.pending!.version
            r.b.holdFetch = true
            let refresh = Task { await r.u.check(userInitiated: false) }
            for _ in 0..<1000 where r.b.fetchHold == nil { await Task.yield() }
            await r.u.installPending(shown: shown)
            XCTAssertEqual(r.p.informed, ["An update check or install is already running."], "staged \(staged)")
            r.b.holdFetch = false
            r.b.resumeFetch()
            await refresh.value
        }
    }

    func testAClickWhileAnOfferIsUpSaysSo() async {
        let r = Rig()
        defer { r.clean() }
        r.p.holdOffer = true
        let check = Task { await r.u.check(userInitiated: true) }
        for _ in 0..<1000 where r.p.offerHold == nil { await Task.yield() }
        await r.u.installPending(shown: AppVersion("0.4.0"))
        XCTAssertEqual(r.p.informed, ["An update check or install is already running."])
        r.p.answer(.later)
        await check.value
        XCTAssertEqual(r.b.commits, 0)
    }

    /// The menu showed 0.4.0; a refresh then found the release withdrawn. The click says so.
    func testAClickOnAWithdrawnVersionSaysSo() async {
        let r = Rig()
        defer { r.clean() }
        await r.u.check(userInitiated: false)
        r.b.publish("0.3.0")
        await r.u.check(userInitiated: false)
        XCTAssertNil(r.u.pending)
        await r.u.installPending(shown: AppVersion("0.4.0"))
        XCTAssertEqual(r.p.informed, ["Trading Clock 0.4.0 is no longer available."])
        XCTAssertEqual(r.b.prepares, 0)
    }

    /// QA: with automatic checks off, a click held by a bell, then a failed manual check. The
    /// copy waits for another click (no automatic retry); the README says so.
    func testWithChecksOffAFailedCheckWaitsForAnotherClick() async {
        let r = Rig()
        defer { r.clean() }
        let u = Updater(backend: r.b, prompts: r.p, current: AppVersion("0.3.0"), defaults: r.d,
                        autoCheck: { false }, autoInstall: { false },
                        canAct: { [unowned r] in r.gate(false, spare: UpdateTiming.restartSpare) }, isQuiet: { false })
        u.now = { [unowned r] in r.now }
        r.now = r.bell.addingTimeInterval(-10)
        await u.check(userInitiated: true)  // Install, held by the bell
        r.b.fetchError = URLError(.timedOut)
        await u.check(userInitiated: true)  // fails
        r.b.fetchError = nil
        r.now = r.bell.addingTimeInterval(601 + 60)
        for _ in 0..<1441 { await u.tick(); r.now += 60 }
        XCTAssertEqual(r.b.fetches, 2, "no automatic checks")
        XCTAssertEqual(r.b.commits, 0, "waits for another click")
        await u.installPending(shown: AppVersion("0.4.0"))
        XCTAssertEqual(r.b.commits, 1)
    }

    // MARK: 4. Release Notes is not Not Now

    func testReleaseNotesLeavesTheOfferOpenAndHoldsNothingBack() async throws {
        _ = NSApplication.shared
        let prompts = AlertPrompts()
        var presented: [NSWindow] = [], opened: [URL] = []
        prompts.present = { presented.append($0) }
        prompts.openPage = { opened.append($0) }
        let release = FakeBackend().release
        let answer = Task { await prompts.offer(release, current: AppVersion("0.3.0")) }
        for _ in 0..<1000 where presented.isEmpty { await Task.yield() }
        let notes = try XCTUnwrap(button("Release Notes", in: presented[0]))
        notes.performClick(nil)
        notes.performClick(nil)
        XCTAssertEqual(opened, [release.page, release.page], "the page, built from the tag")
        XCTAssertEqual(prompts.windows.count, 1, "the offer stays up")
        try XCTUnwrap(button("Install and Relaunch", in: presented[0])).performClick(nil)
        let got = await answer.value
        XCTAssertEqual(got, .install)
        XCTAssertTrue(prompts.windows.isEmpty)
    }

    func testNotNowAnswersLaterAndEscIsNotNow() async throws {
        _ = NSApplication.shared
        let prompts = AlertPrompts()
        var presented: [NSWindow] = []
        prompts.present = { presented.append($0) }
        let answer = Task { await prompts.offer(FakeBackend().release, current: AppVersion("0.3.0")) }
        for _ in 0..<1000 where presented.isEmpty { await Task.yield() }
        let notNow = try XCTUnwrap(button("Not Now", in: presented[0]))
        XCTAssertEqual(notNow.keyEquivalent, "\u{1b}")
        notNow.performClick(nil)
        let got = await answer.value
        XCTAssertEqual(got, .later)
    }

    /// Round 3: a notice goes when retired; another kind stays. An open offer closes unanswered.
    func testRetiringANoticeAndDismissingAnOffer() async {
        _ = NSApplication.shared
        let prompts = AlertPrompts()
        prompts.present = { _ in }
        prompts.inform("Trading Clock 0.4.0 will install shortly.", "x", notice: .held)
        prompts.retire(.busy)
        XCTAssertEqual(prompts.windows.count, 1, "another kind stays")
        prompts.retire(.held)
        XCTAssertTrue(prompts.windows.isEmpty)
        let answer = Task { await prompts.offer(FakeBackend().release, current: AppVersion("0.3.0")) }
        for _ in 0..<1000 where prompts.windows.isEmpty { await Task.yield() }
        prompts.inform("Up to date.", "y")
        prompts.retire(.message)
        XCTAssertEqual(prompts.windows.count, 1, "retiring messages leaves the offer")
        prompts.dismissOffer()
        let got = await answer.value
        XCTAssertEqual(got, .dismissed)
        XCTAssertTrue(prompts.windows.isEmpty)
    }

    func testANewerMessageReplacesAnOlderOne() {
        _ = NSApplication.shared
        let prompts = AlertPrompts()
        prompts.present = { _ in }
        prompts.inform("One", "x")
        prompts.inform("Two", "y")
        XCTAssertEqual(prompts.windows.count, 1)
    }

    // MARK: 5. A clock set back doesn't lengthen Not Now

    func testAClockSetBackEndsNotNowRatherThanLengthensIt() async {
        let r = Rig()
        defer { r.clean() }
        r.auto = true
        r.p.accepts = false
        await r.u.check(userInitiated: true)  // Not Now
        let v = AppVersion("0.4.0")!
        r.now += 23 * 3600
        XCTAssertTrue(r.u.isDeclined(v), "23 hours")
        r.now += 3600
        XCTAssertFalse(r.u.isDeclined(v), "a day")
        r.now -= 24 * 3600 + 30 * 86_400  // set back a month
        XCTAssertFalse(r.u.isDeclined(v), "a decline in the future has ended")
        XCTAssertFalse(r.u.isDeclined(v), "and stays ended")
    }

    // MARK: 7. A failed check says it was the check

    func testAFailedCheckIsNotADownloadFailure() async throws {
        let missing = FileManager.default.temporaryDirectory.appendingPathComponent("no-feed-\(UUID().uuidString).json")
        do {
            _ = try await UpdateInstaller().fetchRelease(from: missing)
            XCTFail("read a missing feed")
        } catch let f as UpdateInstaller.Failure {
            guard case .checkFailed = f else { return XCTFail("\(f)") }
            XCTAssertTrue(f.localizedDescription.hasPrefix("Couldn't read the latest release"), f.localizedDescription)
            XCTAssertFalse(f.localizedDescription.contains("download"), f.localizedDescription)
        }
    }
}
