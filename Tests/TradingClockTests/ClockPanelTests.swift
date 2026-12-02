import AppKit
import TradingClockCore
import XCTest
@testable import TradingClock

/// The panel itself, never shown: it must reopen at the size and place it was left at.
/// AppKit's frame autosave restored only the position of this borderless panel.
@MainActor
final class ClockPanelTests: XCTestCase {
    private let suite = "com.laldinsoft.trading-clock.tests.panel"
    private var defaults: UserDefaults!

    override func setUp() async throws {
        _ = NSApplication.shared
        defaults = UserDefaults(suiteName: suite)
        defaults.removePersistentDomain(forName: suite)
    }

    override func tearDown() async throws {
        defaults.removePersistentDomain(forName: suite)
    }

    private func makePanel() -> ClockPanel {
        ClockPanel(model: ClockModel(settings: AppSettings.shared), settings: AppSettings.shared, menu: NSMenu(), defaults: defaults)
    }

    /// A frame well inside the main screen, whatever the machine.
    private var inside: CGRect {
        let v = NSScreen.screens.first?.frame ?? CGRect(x: 0, y: 0, width: 1024, height: 768)
        return CGRect(x: v.minX + 40, y: v.minY + 60, width: min(582, v.width - 80), height: 145)
    }

    func testReopensAtTheSavedSizeAndPlace() {
        defaults.set(PanelGeometry.encode(inside), forKey: ClockPanel.frameKey)
        XCTAssertEqual(makePanel().frame, inside)
    }

    func testCarriesOverTheFrameSavedBy030() {
        let r = inside
        defaults.set("\(Int(r.minX)) \(Int(r.minY)) \(Int(r.width)) \(Int(r.height)) 0 0 3008 1667 0 0 3008 1692 ",
                     forKey: ClockPanel.legacyFrameKey)
        XCTAssertEqual(makePanel().frame, CGRect(x: Int(r.minX), y: Int(r.minY), width: Int(r.width), height: Int(r.height)))
    }

    func testOwnKeyWinsOverTheOldOne() {
        defaults.set("1 2 300 100 0 0 10 10 0 0 10 10 ", forKey: ClockPanel.legacyFrameKey)
        defaults.set(PanelGeometry.encode(inside), forKey: ClockPanel.frameKey)
        XCTAssertEqual(makePanel().frame, inside)
    }

    func testFirstLaunchUsesTheDefaultSize() throws {
        guard !NSScreen.screens.isEmpty else { throw XCTSkip("no display") }
        XCTAssertEqual(makePanel().frame.size, ClockPanel.defaultSize)
    }

    func testPlacingItselfIsNotSaved() {
        _ = makePanel()
        XCTAssertNil(defaults.string(forKey: ClockPanel.frameKey))
    }
}
