import CoreGraphics
import XCTest
@testable import TradingClockCore

final class PanelGeometryTests: XCTestCase {
    // A 1512×982 laptop with a 1440×900 display to its right; menu bar 37/25, Dock 70 on the laptop.
    let laptop = PanelGeometry.Screen(frame: CGRect(x: 0, y: 0, width: 1512, height: 982),
                                      visible: CGRect(x: 0, y: 70, width: 1512, height: 875))
    let external = PanelGeometry.Screen(frame: CGRect(x: 1512, y: 0, width: 1440, height: 900),
                                        visible: CGRect(x: 1512, y: 0, width: 1440, height: 875))
    let def = CGSize(width: 420, height: 150), minSize = CGSize(width: 160, height: 44)

    private func place(_ saved: CGRect?, _ screens: [PanelGeometry.Screen]) -> CGRect {
        PanelGeometry.place(saved: saved, on: screens, defaultSize: def, minSize: minSize)
    }

    // MARK: Placement

    func testNothingSavedOpensTopRightOfMainScreen() {
        XCTAssertEqual(place(nil, [laptop, external]), CGRect(x: 1512 - 420 - 24, y: 945 - 150 - 24, width: 420, height: 150))
    }

    func testSavedFrameOnAScreenComesBackExactly() {
        let onExternal = CGRect(x: 2000, y: 500, width: 582, height: 145)
        XCTAssertEqual(place(onExternal, [laptop, external]), onExternal)
        let onLaptop = CGRect(x: 100, y: 300, width: 900, height: 300)
        XCTAssertEqual(place(onLaptop, [laptop, external]), onLaptop)
    }

    func testOverTheMenuBarOrDockIsKeptWhenOnTheScreen() {
        // The user may park it over the Dock or the menu bar; that is still on screen.
        let overDock = CGRect(x: 200, y: 10, width: 420, height: 60)
        XCTAssertEqual(place(overDock, [laptop]), overDock)
    }

    func testExternalDisplayUnpluggedMovesToTheLaptopKeepingSize() {
        let onExternal = CGRect(x: 2400, y: 600, width: 582, height: 145)
        let f = place(onExternal, [laptop])
        XCTAssertEqual(f.size, onExternal.size)
        XCTAssertTrue(laptop.visible.contains(f), "\(f)")
        // Nearest point of the laptop: its right edge, same top edge.
        XCTAssertEqual(f.maxX, laptop.visible.maxX)
        XCTAssertEqual(f.maxY, onExternal.maxY)
    }

    func testPartlyOffScreenIsPulledInsideTheScreenItOverlapsMost() {
        let hanging = CGRect(x: -100, y: 900, width: 400, height: 150)
        let f = place(hanging, [laptop, external])
        XCTAssertTrue(laptop.visible.contains(f), "\(f)")
        XCTAssertEqual(f.size, hanging.size)
        XCTAssertEqual(f.minX, 0)
        XCTAssertEqual(f.maxY, laptop.visible.maxY)
    }

    func testStraddlingTwoDisplaysGoesToTheOneWithMoreOfIt() {
        let straddle = CGRect(x: 1400, y: 400, width: 400, height: 150)  // 112 on the laptop, 288 on the external
        let f = place(straddle, [laptop, external])
        XCTAssertTrue(external.visible.contains(f), "\(f)")
        XCTAssertEqual(f.minX, external.visible.minX)
    }

    func testResolutionLoweredShrinksOnlyAsMuchAsNeeded() {
        let small = PanelGeometry.Screen(frame: CGRect(x: 0, y: 0, width: 800, height: 600),
                                         visible: CGRect(x: 0, y: 0, width: 800, height: 575))
        let wide = CGRect(x: 100, y: 200, width: 1200, height: 300)
        let f = place(wide, [small])
        XCTAssertEqual(f, CGRect(x: 0, y: 200, width: 800, height: 300))
    }

    func testFarAwayFrameGoesToTheNearestScreen() {
        let lost = CGRect(x: 9000, y: -4000, width: 420, height: 150)
        let f = place(lost, [laptop, external])
        XCTAssertTrue(external.visible.contains(f), "\(f)")
    }

    func testBelowMinimumIsGrown() {
        let tiny = CGRect(x: 5000, y: 300, width: 20, height: 10)
        XCTAssertEqual(place(tiny, [laptop]).size, minSize)
    }

    func testNoScreensKeepsTheSavedFrame() {
        let saved = CGRect(x: 10, y: 10, width: 300, height: 100)
        XCTAssertEqual(place(saved, []), saved)
    }

    // MARK: Saved string

    func testRoundTrip() {
        let r = CGRect(x: 1452.5, y: -20, width: 582, height: 145)
        XCTAssertEqual(PanelGeometry.decode(PanelGeometry.encode(r)), r)
    }

    func testReadsAppKitAutosaveString() {
        // What 0.3.0 saved: the frame, then the screen's visible frame and frame.
        XCTAssertEqual(PanelGeometry.decode("1452 1134 582 145 0 0 3008 1667 0 0 3008 1692 "),
                       CGRect(x: 1452, y: 1134, width: 582, height: 145))
    }

    func testRejectsJunk() {
        XCTAssertNil(PanelGeometry.decode(nil))
        XCTAssertNil(PanelGeometry.decode(""))
        XCTAssertNil(PanelGeometry.decode("1 2 3"))
        XCTAssertNil(PanelGeometry.decode("1 2 0 100"))
        XCTAssertNil(PanelGeometry.decode("a b c d"))
        XCTAssertNil(PanelGeometry.decode("1 2 nan 100"))
    }

    // MARK: Grab zones

    let size = CGSize(width: 420, height: 150)
    private func edges(_ x: CGFloat, _ y: CGFloat) -> ResizeEdges { PanelGeometry.edges(at: CGPoint(x: x, y: y), in: size) }

    func testSides() {
        XCTAssertEqual(edges(3, 75), .left)
        XCTAssertEqual(edges(417, 75), .right)
        XCTAssertEqual(edges(210, 147), .top)
        XCTAssertEqual(edges(210, 3), .bottom)
        XCTAssertEqual(edges(10, 75), .left, "the band is 10 pt")
        XCTAssertEqual(edges(11, 75), [])
        XCTAssertEqual(edges(210, 75), [])
    }

    func testCornersReachAlongEachSide() {
        XCTAssertEqual(edges(2, 148), [.top, .left])
        XCTAssertEqual(edges(418, 148), [.top, .right])
        XCTAssertEqual(edges(2, 2), [.bottom, .left])
        XCTAssertEqual(edges(418, 2), [.bottom, .right])
        // 20 pt along the top from the left corner is still the corner…
        XCTAssertEqual(edges(20, 147), [.top, .left])
        XCTAssertEqual(edges(3, 130), [.top, .left])
        // …and past the 24 pt reach it is the side again.
        XCTAssertEqual(edges(30, 147), .top)
        XCTAssertEqual(edges(3, 120), .left)
    }

    func testOutsideIsNothing() {
        XCTAssertEqual(edges(-1, 75), [])
        XCTAssertEqual(edges(421, 75), [])
    }

    func testSmallPanelKeepsAMiddleToDrag() {
        let small = CGSize(width: 160, height: 44)
        XCTAssertEqual(PanelGeometry.edges(at: CGPoint(x: 80, y: 22), in: small), [])
        XCTAssertEqual(PanelGeometry.edges(at: CGPoint(x: 80, y: 42), in: small), .top)
        XCTAssertEqual(PanelGeometry.edges(at: CGPoint(x: 80, y: 2), in: small), .bottom)
        XCTAssertEqual(PanelGeometry.edges(at: CGPoint(x: 2, y: 2), in: small), [.bottom, .left])
        // Never both opposite sides.
        for x in stride(from: 0, through: 160, by: 4) {
            for y in stride(from: 0, through: 44, by: 2) {
                let e = PanelGeometry.edges(at: CGPoint(x: x, y: y), in: small)
                XCTAssertFalse(e.isSuperset(of: [.left, .right]) || e.isSuperset(of: [.top, .bottom]), "\(x),\(y)")
            }
        }
    }

    // MARK: Resizing

    func testResizeKeepsTheOppositeSides() {
        let start = CGRect(x: 100, y: 100, width: 400, height: 150)
        XCTAssertEqual(PanelGeometry.resized(start, edges: .right, dx: 50, dy: 9, minSize: minSize),
                       CGRect(x: 100, y: 100, width: 450, height: 150))
        XCTAssertEqual(PanelGeometry.resized(start, edges: .left, dx: 50, dy: 0, minSize: minSize),
                       CGRect(x: 150, y: 100, width: 350, height: 150))
        XCTAssertEqual(PanelGeometry.resized(start, edges: [.top, .left], dx: -20, dy: 30, minSize: minSize),
                       CGRect(x: 80, y: 100, width: 420, height: 180))
        XCTAssertEqual(PanelGeometry.resized(start, edges: .bottom, dx: 0, dy: -40, minSize: minSize),
                       CGRect(x: 100, y: 60, width: 400, height: 190))
    }

    func testResizeStopsAtTheMinimumWithoutMovingTheOtherSide() {
        let start = CGRect(x: 100, y: 100, width: 400, height: 150)
        let f = PanelGeometry.resized(start, edges: [.bottom, .left], dx: 1000, dy: 1000, minSize: minSize)
        XCTAssertEqual(f, CGRect(x: 500 - 160, y: 250 - 44, width: 160, height: 44))
    }
}
