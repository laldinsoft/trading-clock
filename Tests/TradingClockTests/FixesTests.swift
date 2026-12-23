import Foundation
import TradingClockCore
import XCTest
@testable import TradingClock

final class PolygonKeyTests: XCTestCase {
    private let suite = "com.laldinsoft.trading-clock.tests.polygon"
    private var defaults: UserDefaults!

    override func setUp() {
        defaults = UserDefaults(suiteName: suite)
        defaults.removePersistentDomain(forName: suite)
    }

    override func tearDown() { defaults.removePersistentDomain(forName: suite) }

    func testMovesThePlainTextKeyIntoTheStore() {
        defaults.set(" abc123 ", forKey: PolygonKey.legacyDefaultsKey)
        let store = MemorySecret()
        XCTAssertEqual(PolygonKey.migrate(defaults: defaults, store: store), "abc123")
        XCTAssertEqual(store.value, "abc123")
        XCTAssertNil(defaults.string(forKey: PolygonKey.legacyDefaultsKey), "removed from the preferences")
    }

    func testKeepsThePreferenceWhenTheStoreFails() {
        defaults.set("abc123", forKey: PolygonKey.legacyDefaultsKey)
        let store = MemorySecret()
        store.fails = true
        XCTAssertEqual(PolygonKey.migrate(defaults: defaults, store: store), "abc123", "still usable this launch")
        XCTAssertEqual(defaults.string(forKey: PolygonKey.legacyDefaultsKey), "abc123", "not lost; tried again next launch")
    }

    func testStoreWinsWhenBothHaveOne() {
        defaults.set("old", forKey: PolygonKey.legacyDefaultsKey)
        let store = MemorySecret("new")
        XCTAssertEqual(PolygonKey.migrate(defaults: defaults, store: store), "new")
        XCTAssertEqual(defaults.string(forKey: PolygonKey.legacyDefaultsKey), "old", "left for the user to see; not overwriting a newer key")
    }

    func testNothingToMove() {
        XCTAssertEqual(PolygonKey.migrate(defaults: defaults, store: MemorySecret()), "")
    }

    /// The login keychain, under a test service name. Skipped on CI, whose keychain is
    /// not the user's.
    func testKeychainRoundTrip() throws {
        if ProcessInfo.processInfo.environment["CI"] != nil { throw XCTSkip("CI") }
        let k = KeychainSecret(service: "com.laldinsoft.trading-clock.tests", account: "round-trip-\(UUID().uuidString)")
        defer { try? k.write("") }
        XCTAssertNil(k.read())
        XCTAssertNoThrow(try k.write("first"))
        XCTAssertEqual(k.read(), "first")
        XCTAssertNoThrow(try k.write("second"))
        XCTAssertEqual(k.read(), "second")
        XCTAssertNoThrow(try k.write(""))
        XCTAssertNil(k.read())
        XCTAssertNoThrow(try k.write(""), "clearing an absent key is fine")
    }
}

@MainActor
final class SimulationTests: XCTestCase {
    func testAOneOffSimulationEndsByItself() {
        let model = ClockModel(settings: AppSettings.shared)
        model.simulate(.open, secondsBefore: 10)
        XCTAssertTrue(model.isSimulating)
        let end = try! XCTUnwrap(model.simulationEndsAt)
        XCTAssertEqual(end.timeIntervalSinceNow, 10 + ClockLogic.simulationLinger, accuracy: 1)
        XCTAssertNotNil(model.simulationSecondsLeft)
        model.stopSimulating()
        XCTAssertFalse(model.isSimulating)
        XCTAssertNil(model.simulationEndsAt)
    }

    func testSimulatingTheOvernightOpen() {
        let model = ClockModel(settings: AppSettings.shared)
        model.simulate(.overnightOpen, secondsBefore: 10, staysSimulated: true)
        XCTAssertTrue(model.isSimulating)
        XCTAssertEqual(model.phase, .closed)
        XCTAssertEqual(model.nextBoundary?.kind, .overnightOpen)
        XCTAssertEqual(NewYork.calendar.dateComponents([.hour, .minute], from: model.nextBoundary!.time), DateComponents(hour: 21, minute: 0))
        // Sunday's pause is the weekend; a weeknight's counts down. Only the lead: the
        // notice depends on the real date (an early close tomorrow adds one).
        let sunday = Day(model.now).weekday == 1
        XCTAssertEqual(model.line.lead, sunday ? "Closed" : "Overnight in 0:10")
        model.offset += 15
        XCTAssertEqual(model.phase, .overnight)
        model.stopSimulating()
    }

    func testALaunchArgumentSimulationStays() {
        let model = ClockModel(settings: AppSettings.shared)
        model.simulate(.close, secondsBefore: 100, staysSimulated: true)
        XCTAssertTrue(model.isSimulating)
        XCTAssertNil(model.simulationEndsAt)
        model.stopSimulating()
    }
}
