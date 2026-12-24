import Foundation
import XCTest
@testable import TradingClockCore

final class UpdateFeedTests: XCTestCase {
    private func v(_ s: String) -> AppVersion { AppVersion(s)! }

    // MARK: Versions

    func testParsesPlainAndTaggedVersions() {
        XCTAssertEqual(v("0.3.0").parts, [0, 3, 0])
        XCTAssertEqual(v("v0.4.1").parts, [0, 4, 1])
        XCTAssertEqual(v("1.2").parts, [1, 2, 0])
        XCTAssertEqual(v(" 2 ").parts, [2, 0, 0])
        XCTAssertEqual(v("v0.4.0").description, "0.4.0")
    }

    func testRejectsAnythingButNumbers() {
        for bad in ["", "v", "1.0.0-beta", "1..0", "1.0.", "a.b.c", "1.2.3.4.5", "١.٢.٣", "+1.0"] {
            XCTAssertNil(AppVersion(bad), bad)
        }
    }

    func testOrdersNumericallyNotAlphabetically() {
        XCTAssertLessThan(v("0.3.0"), v("0.4.0"))
        XCTAssertLessThan(v("0.9.0"), v("0.10.0"))
        XCTAssertLessThan(v("0.3.9"), v("1.0"))
        XCTAssertLessThan(v("1.0"), v("1.0.1"))
        XCTAssertEqual(v("1.0"), v("1.0.0"))
        XCTAssertFalse(v("0.4.0") > v("0.4.0"))
        XCTAssertFalse(v("0.3.0") > v("0.4.0"))
    }

    // MARK: Feed

    private func feed(tag: String = "v0.4.0", draft: Bool = false, prerelease: Bool = false,
                      assets: [String] = ["TradingClock.dmg", "TradingClock.dmg.sha256"], scheme: String = "https",
                      htmlURL: String? = nil, size: Int = 1) -> Data {
        let list = assets.map {
            #"{"name": "\#($0)", "browser_download_url": "\#(scheme)://github.com/laldinsoft/trading-clock/releases/download/\#(tag)/\#($0)", "size": \#(size)}"#
        }.joined(separator: ",")
        let html = htmlURL ?? "https://github.com/laldinsoft/trading-clock/releases/tag/\(tag)"
        return Data("""
        {"tag_name": "\(tag)", "name": "Trading Clock 0.4.0", "draft": \(draft), "prerelease": \(prerelease),
         "html_url": "\(html)", "assets": [\(list)], "body": "notes"}
        """.utf8)
    }

    func testReadsGitHubsLatestRelease() throws {
        let r = try UpdateFeed.parse(feed())
        XCTAssertEqual(r.version, v("0.4.0"))
        XCTAssertEqual(r.tag, "v0.4.0")
        XCTAssertEqual(r.diskImage.absoluteString, "https://github.com/laldinsoft/trading-clock/releases/download/v0.4.0/TradingClock.dmg")
        XCTAssertEqual(r.checksum.lastPathComponent, "TradingClock.dmg.sha256")
        XCTAssertEqual(r.diskImageSize, 1)
        XCTAssertEqual(r.page.absoluteString, "https://github.com/laldinsoft/trading-clock/releases/tag/v0.4.0")
    }

    /// QA: the feed's html_url went straight to NSWorkspace.open. Now the page is built
    /// from the repository and the tag, and html_url is ignored.
    func testReleasePageNeverComesFromTheFeed() throws {
        for hostile in ["file:///System/Applications/Calculator.app", "x-custom-scheme://run", "//evil.example/x",
                        "https://evil.example/laldinsoft/trading-clock/releases/tag/v0.4.0", "javascript:alert(1)"] {
            let r = try UpdateFeed.parse(feed(htmlURL: hostile))
            XCTAssertEqual(r.page.absoluteString, "https://github.com/laldinsoft/trading-clock/releases/tag/v0.4.0", hostile)
        }
    }

    func testReleasePageNeedsAPlainTag() {
        XCTAssertEqual(UpdateFeed.releasePage(tag: "v1.2.3")?.absoluteString, "https://github.com/laldinsoft/trading-clock/releases/tag/v1.2.3")
        for bad in ["1.2.3", "v1.2.3/../../x", "v1.2.3?x=1", "v1.2.3#x", "v1.2.3%2F", "v", "vv1.2", "v1.2.3-beta"] {
            XCTAssertNil(UpdateFeed.releasePage(tag: bad), bad)
        }
        // A tag without the "v" isn't a release this repo makes: refused as a whole.
        XCTAssertThrowsError(try UpdateFeed.parse(feed(tag: "0.4.0")))
    }

    func testFileAssetsOnlyWhenAllowed() {
        XCTAssertThrowsError(try UpdateFeed.parse(feed(scheme: "file")), "release builds: https only")
        XCTAssertNoThrow(try UpdateFeed.parse(feed(scheme: "file"), allowFileAssets: true), "a local test feed")
    }

    func testOversizedReleasesAreRefusedEarly() {
        XCTAssertThrowsError(try UpdateFeed.parse(feed(size: UpdateLimits.diskImageBytes + 1))) {
            XCTAssertEqual($0 as? UpdateFeed.ParseError, .tooLarge("TradingClock.dmg"))
        }
        XCTAssertNoThrow(try UpdateFeed.parse(feed(size: UpdateLimits.checksumBytes)))
        var big = feed()
        big.append(Data(repeating: 0x20, count: UpdateLimits.feedBytes))
        XCTAssertThrowsError(try UpdateFeed.parse(big))
    }

    func testRefusesDraftsPrereleasesAndJunk() {
        XCTAssertThrowsError(try UpdateFeed.parse(feed(draft: true)))
        XCTAssertThrowsError(try UpdateFeed.parse(feed(prerelease: true)))
        XCTAssertThrowsError(try UpdateFeed.parse(Data("{}".utf8)))
        XCTAssertThrowsError(try UpdateFeed.parse(Data("<html>rate limited</html>".utf8)))
        XCTAssertThrowsError(try UpdateFeed.parse(feed(tag: "nightly"))) { error in
            XCTAssertEqual(error as? UpdateFeed.ParseError, .badVersion("nightly"))
        }
    }

    func testNeedsBothAssetsOverHTTPS() {
        XCTAssertThrowsError(try UpdateFeed.parse(feed(assets: ["TradingClock.dmg"]))) { error in
            XCTAssertEqual(error as? UpdateFeed.ParseError, .missingAsset("TradingClock.dmg.sha256"))
        }
        XCTAssertThrowsError(try UpdateFeed.parse(feed(scheme: "http")))
        XCTAssertThrowsError(try UpdateFeed.parse(feed(scheme: "ftp")))
    }

    func testReadsShasumLines() {
        let hex = "b55e67781db50052d250d33ecedd51ace8d951ae9f1307457e93ef9deedb5cb5"
        XCTAssertEqual(UpdateFeed.parseChecksum("\(hex)  TradingClock.dmg\n"), hex)
        XCTAssertEqual(UpdateFeed.parseChecksum(hex.uppercased()), hex)
        XCTAssertNil(UpdateFeed.parseChecksum(""))
        XCTAssertNil(UpdateFeed.parseChecksum("abc  TradingClock.dmg"))
        XCTAssertNil(UpdateFeed.parseChecksum(String(repeating: "g", count: 64)))
    }

    // MARK: Timing

    func testInstallsOnlyOutsideRegularHoursAndTenMinutesFromAnyBell() {
        let cal = NYSECalendar(), wed = Day(2026, 12, 2)
        func quiet(_ h: Int, _ m: Int, _ s: Int = 0) -> Bool { UpdateTiming.isQuiet(at: wed.at(hour: h, minute: m, second: s), calendar: cal) }
        XCTAssertFalse(quiet(12, 0), "regular hours")
        XCTAssertFalse(quiet(9, 21), "the open is 9 minutes away")
        XCTAssertTrue(quiet(9, 19, 59), "10 min 1 s before the open")
        // QA: one second after the close used to count as quiet. Now ten minutes after a bell too.
        XCTAssertFalse(quiet(16, 0, 1))
        XCTAssertFalse(quiet(16, 9, 59))
        XCTAssertTrue(quiet(16, 10, 1))
        XCTAssertFalse(quiet(20, 5), "after the day close")
        XCTAssertFalse(quiet(4, 5), "after pre-market opens")
        XCTAssertTrue(quiet(2, 0))
        XCTAssertTrue(quiet(17, 30))
        // A weekend has no bells at all.
        XCTAssertTrue(UpdateTiming.isQuiet(at: Day(2026, 12, 5).at(hour: 9, minute: 30), calendar: cal))
    }

    func testOtherBellsCountToo() {
        let cal = NYSECalendar(), t = Day(2026, 12, 2).at(hour: 18, minute: 0)
        XCTAssertTrue(UpdateTiming.isQuiet(at: t, calendar: cal))
        XCTAssertFalse(UpdateTiming.isQuiet(at: t, calendar: cal, otherBells: [t.addingTimeInterval(9 * 60)]))
        XCTAssertFalse(UpdateTiming.isQuiet(at: t, calendar: cal, otherBells: [t.addingTimeInterval(-9 * 60)]))
        XCTAssertTrue(UpdateTiming.isQuiet(at: t, calendar: cal, otherBells: [t.addingTimeInterval(11 * 60)]))
    }

    /// A click needs only to be clear of bells: regular hours are fine, a bell either side isn't.
    func testClearOfBellsIgnoresRegularHours() {
        let cal = NYSECalendar(), wed = Day(2026, 12, 2)
        func clear(_ h: Int, _ m: Int, _ s: Int = 0) -> Bool {
            UpdateTiming.isClearOfBells(at: wed.at(hour: h, minute: m, second: s), calendar: cal)
        }
        XCTAssertTrue(clear(12, 0), "regular hours, no bell near")
        XCTAssertFalse(UpdateTiming.isQuiet(at: wed.at(hour: 12, minute: 0), calendar: cal))
        XCTAssertFalse(clear(9, 21), "the open is 9 minutes away")
        XCTAssertTrue(clear(9, 19, 59))
        XCTAssertFalse(clear(16, 9, 59), "just after the close")
        XCTAssertTrue(clear(16, 10, 1))
        let t = wed.at(hour: 12, minute: 0)
        XCTAssertFalse(UpdateTiming.isClearOfBells(at: t, calendar: cal, otherBells: [t.addingTimeInterval(9 * 60)]), "an alert of the user's")
    }

    func testDailyCheck() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        XCTAssertTrue(UpdateTiming.checkIsDue(last: nil, now: now))
        XCTAssertFalse(UpdateTiming.checkIsDue(last: now.addingTimeInterval(-23 * 3600), now: now))
        XCTAssertTrue(UpdateTiming.checkIsDue(last: now.addingTimeInterval(-24 * 3600), now: now))
        XCTAssertTrue(UpdateTiming.checkIsDue(last: now.addingTimeInterval(3600), now: now), "clock set back")
    }
}
