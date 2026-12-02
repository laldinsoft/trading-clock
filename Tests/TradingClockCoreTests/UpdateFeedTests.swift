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
                      assets: [String] = ["TradingClock.dmg", "TradingClock.dmg.sha256"], scheme: String = "https") -> Data {
        let list = assets.map {
            #"{"name": "\#($0)", "browser_download_url": "\#(scheme)://github.com/laldinsoft/trading-clock/releases/download/\#(tag)/\#($0)", "size": 1}"#
        }.joined(separator: ",")
        return Data("""
        {"tag_name": "\(tag)", "name": "Trading Clock 0.4.0", "draft": \(draft), "prerelease": \(prerelease),
         "html_url": "https://github.com/laldinsoft/trading-clock/releases/tag/\(tag)", "assets": [\(list)], "body": "notes"}
        """.utf8)
    }

    func testReadsGitHubsLatestRelease() throws {
        let r = try UpdateFeed.parse(feed())
        XCTAssertEqual(r.version, v("0.4.0"))
        XCTAssertEqual(r.tag, "v0.4.0")
        XCTAssertEqual(r.diskImage.absoluteString, "https://github.com/laldinsoft/trading-clock/releases/download/v0.4.0/TradingClock.dmg")
        XCTAssertEqual(r.checksum.lastPathComponent, "TradingClock.dmg.sha256")
        XCTAssertEqual(r.page?.absoluteString, "https://github.com/laldinsoft/trading-clock/releases/tag/v0.4.0")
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
        XCTAssertNoThrow(try UpdateFeed.parse(feed(scheme: "file")), "a local test feed")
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

    func testInstallsOnlyOutsideRegularHoursAndAwayFromBells() {
        XCTAssertFalse(UpdateTiming.isQuiet(phase: .regular, secondsToNextBoundary: 3 * 3600))
        XCTAssertTrue(UpdateTiming.isQuiet(phase: .afterHours, secondsToNextBoundary: 3600))
        XCTAssertFalse(UpdateTiming.isQuiet(phase: .preMarket, secondsToNextBoundary: 9 * 60), "the open is 9 minutes away")
        XCTAssertTrue(UpdateTiming.isQuiet(phase: .closed, secondsToNextBoundary: 11 * 60))
        XCTAssertTrue(UpdateTiming.isQuiet(phase: .closed, secondsToNextBoundary: nil))
    }

    func testDailyCheck() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        XCTAssertTrue(UpdateTiming.checkIsDue(last: nil, now: now))
        XCTAssertFalse(UpdateTiming.checkIsDue(last: now.addingTimeInterval(-23 * 3600), now: now))
        XCTAssertTrue(UpdateTiming.checkIsDue(last: now.addingTimeInterval(-24 * 3600), now: now))
        XCTAssertTrue(UpdateTiming.checkIsDue(last: now.addingTimeInterval(3600), now: now), "clock set back")
    }
}
