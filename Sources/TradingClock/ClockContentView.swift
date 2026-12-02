import AppKit
import SwiftUI
import TradingClockCore

/// Hosts the SwiftUI clock and owns the mouse: a drag anywhere moves the panel, a drag
/// on a side or corner resizes it. NSHostingView keeps mouse events for SwiftUI, so a
/// borderless panel gets neither behaviour for free.
final class ClockContentView: NSHostingView<ClockView> {
    private var resizeEdges: ResizeEdges = []
    private var startFrame = NSRect.zero
    private var startMouse = NSPoint.zero
    private var trackingArea: NSTrackingArea?
    /// Whether the cursor on screen is one of ours, so leaving puts the arrow back
    /// without overriding a cursor the app underneath has chosen.
    private var showsResizeCursor = false

    override var mouseDownCanMoveWindow: Bool { false }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func mouseDown(with event: NSEvent) {
        guard let window else { return }
        resizeEdges = edges(at: event)
        if resizeEdges.isEmpty {
            window.performDrag(with: event)
            return
        }
        startFrame = window.frame
        startMouse = NSEvent.mouseLocation
        showCursor(for: resizeEdges)
    }

    override func mouseDragged(with event: NSEvent) {
        guard let window, !resizeEdges.isEmpty else { return }
        let mouse = NSEvent.mouseLocation
        let f = PanelGeometry.resized(startFrame, edges: resizeEdges, dx: mouse.x - startMouse.x, dy: mouse.y - startMouse.y,
                                      minSize: ClockPanel.minimumSize)
        window.setFrame(f, display: true)
        // The app underneath may reset the cursor while the drag runs; hold ours.
        showCursor(for: resizeEdges)
    }

    override func mouseUp(with event: NSEvent) {
        let wasResizing = !resizeEdges.isEmpty
        resizeEdges = []
        if wasResizing { showCursor(for: edges(at: event)) }
    }

    // MARK: Resize cursors

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let trackingArea { removeTrackingArea(trackingArea) }
        // .activeAlways: the clock is used while the chart is the frontmost app.
        let area = NSTrackingArea(rect: bounds,
                                  options: [.mouseMoved, .mouseEnteredAndExited, .cursorUpdate, .activeAlways],
                                  owner: self)
        addTrackingArea(area)
        trackingArea = area
    }

    // Entering straight onto an edge sends mouseEntered and no mouseMoved, so all three
    // set the cursor.
    override func mouseEntered(with event: NSEvent) { hover(event) }
    override func mouseMoved(with event: NSEvent) { hover(event) }
    override func cursorUpdate(with event: NSEvent) { hover(event) }

    override func mouseExited(with event: NSEvent) {
        guard resizeEdges.isEmpty, showsResizeCursor else { return }
        showsResizeCursor = false
        NSCursor.arrow.set()
    }

    private func hover(_ event: NSEvent) {
        guard resizeEdges.isEmpty else { return }
        showCursor(for: edges(at: event))
    }

    private func showCursor(for e: ResizeEdges) {
        if e.isEmpty {
            // Only undo our own cursor; SwiftUI's arrow is already there otherwise.
            guard showsResizeCursor else { return }
            showsResizeCursor = false
            NSCursor.arrow.set()
            return
        }
        BackgroundCursor.enable()
        showsResizeCursor = true
        cursor(for: e).set()
    }

    private func cursor(for e: ResizeEdges) -> NSCursor {
        if #available(macOS 15, *) {
            let position: NSCursor.FrameResizePosition
            switch e {
            case [.top, .left]: position = .topLeft
            case [.top, .right]: position = .topRight
            case [.bottom, .left]: position = .bottomLeft
            case [.bottom, .right]: position = .bottomRight
            case [.left]: position = .left
            case [.right]: position = .right
            case [.top]: position = .top
            default: position = .bottom
            }
            // At the minimum size a side can only grow, and the arrow says so.
            let size = window?.frame.size ?? bounds.size
            let atMinW = !e.isDisjoint(with: [.left, .right]) && size.width <= ClockPanel.minimumSize.width + 0.5
            let atMinH = !e.isDisjoint(with: [.top, .bottom]) && size.height <= ClockPanel.minimumSize.height + 0.5
            let horizontalOnly = e.isDisjoint(with: [.top, .bottom]), verticalOnly = e.isDisjoint(with: [.left, .right])
            let outwardOnly = (atMinW && (horizontalOnly || atMinH)) || (atMinH && (verticalOnly || atMinW))
            return .frameResize(position: position, directions: outwardOnly ? .outward : .all)
        }
        let horizontal = !e.isDisjoint(with: [.left, .right]), vertical = !e.isDisjoint(with: [.top, .bottom])
        switch (horizontal, vertical) {
        case (true, true): return .crosshair
        case (true, false): return .resizeLeftRight
        default: return .resizeUpDown
        }
    }

    /// Edges under the event's location. NSHostingView is flipped (y grows downward);
    /// PanelGeometry wants y growing upward.
    private func edges(at event: NSEvent) -> ResizeEdges {
        var p = convert(event.locationInWindow, from: nil)
        if isFlipped { p.y = bounds.height - p.y }
        return PanelGeometry.edges(at: p, in: bounds.size)
    }
}
