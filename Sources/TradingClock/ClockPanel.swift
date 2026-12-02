import AppKit
import SwiftUI
import TradingClockCore

/// A borderless panel that floats above every window and every Space, including
/// full-screen apps, and never takes focus away from the chart. Moving and resizing
/// are handled by `ClockContentView`.
///
/// The panel keeps its own frame in the defaults (`clockFrame`) rather than using
/// AppKit's frame autosave: AppKit restores only the position of a window that isn't
/// `.resizable`, so the size went back to the default at every launch.
final class ClockPanel: NSPanel {
    static let defaultSize = CGSize(width: 420, height: 150)
    static let minimumSize = CGSize(width: 160, height: 44)
    static let frameKey = "clockFrame"
    /// Written by AppKit's frame autosave in 0.3.0 and earlier. Never written now: it is
    /// read as a fallback whenever `clockFrame` is missing or unreadable, which in practice
    /// means until the user first moves or resizes the clock. That carries 0.3.0's last
    /// position and size over without copying anything at launch.
    static let legacyFrameKey = "NSWindow Frame ClockPanel"

    private let defaults: UserDefaults
    /// True while the panel moves itself (at launch, or when displays change), so only
    /// the user's own moves and resizes are saved.
    private var isPlacing = false

    init(model: ClockModel, settings: AppSettings, menu: NSMenu, defaults: UserDefaults = .standard) {
        self.defaults = defaults
        super.init(contentRect: NSRect(origin: .zero, size: Self.defaultSize),
                   styleMask: [.borderless, .nonactivatingPanel, .fullSizeContentView],
                   backing: .buffered, defer: false)
        level = .floating
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        isMovableByWindowBackground = true
        hidesOnDeactivate = false
        isReleasedWhenClosed = false
        minSize = Self.minimumSize
        animationBehavior = .none
        titleVisibility = .hidden

        let host = ClockContentView(rootView: ClockView(model: model, settings: settings))
        // The clock fills whatever frame it is given; never let SwiftUI size the window.
        host.sizingOptions = []
        host.menu = menu
        contentView = host

        placeOnScreen()
        let center = NotificationCenter.default
        center.addObserver(self, selector: #selector(frameChanged), name: NSWindow.didMoveNotification, object: self)
        center.addObserver(self, selector: #selector(frameChanged), name: NSWindow.didResizeNotification, object: self)
        center.addObserver(self, selector: #selector(screensChanged),
                           name: NSApplication.didChangeScreenParametersNotification, object: nil)
    }

    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }

    /// The frame the user last left the panel at.
    var savedFrame: CGRect? {
        PanelGeometry.decode(defaults.string(forKey: Self.frameKey))
            ?? PanelGeometry.decode(defaults.string(forKey: Self.legacyFrameKey))
    }

    /// Puts the panel at its saved frame, or as close to it as the current displays allow.
    /// The saved frame itself is left alone, so the panel goes back when a display returns.
    func placeOnScreen() {
        let screens = NSScreen.screens.map { PanelGeometry.Screen(frame: $0.frame, visible: $0.visibleFrame) }
        let target = PanelGeometry.place(saved: savedFrame, on: screens,
                                         defaultSize: Self.defaultSize, minSize: Self.minimumSize)
        guard target != frame else { return }
        isPlacing = true
        setFrame(target, display: true)
        isPlacing = false
    }

    /// Saves moves and resizes the user makes, which all happen with a mouse button
    /// down. A move AppKit makes when a display goes away is not saved, so the panel
    /// returns to that display when it is back.
    @objc private func frameChanged() {
        guard !isPlacing, NSEvent.pressedMouseButtons != 0 else { return }
        defaults.set(PanelGeometry.encode(frame), forKey: Self.frameKey)
    }

    @objc private func screensChanged() { placeOnScreen() }
}
