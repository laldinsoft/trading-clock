import CoreGraphics

/// Sides of the clock panel a drag resizes.
public struct ResizeEdges: OptionSet, Hashable, Sendable {
    public let rawValue: Int
    public init(rawValue: Int) { self.rawValue = rawValue }
    public static let left = ResizeEdges(rawValue: 1), right = ResizeEdges(rawValue: 2)
    public static let top = ResizeEdges(rawValue: 4), bottom = ResizeEdges(rawValue: 8)
}

/// The panel's window maths, kept free of AppKit so it can be tested: where a point
/// grabs an edge, how a drag resizes, and where a saved frame goes when the screens
/// have changed. Rects are in AppKit screen coordinates (y grows upward).
public enum PanelGeometry {
    /// Width of the grab band along each side, in points.
    public static let edgeBand: CGFloat = 10
    /// How far a corner's grab zone reaches along each side, so corners are easy to hit.
    public static let cornerReach: CGFloat = 24

    /// The edges grabbed at `p`, a point in a `size` box whose origin is bottom-left.
    /// The bands shrink in a small panel so the middle always stays free for moving.
    public static func edges(at p: CGPoint, in size: CGSize,
                             band: CGFloat = edgeBand, corner: CGFloat = cornerReach) -> ResizeEdges {
        guard p.x >= 0, p.y >= 0, p.x <= size.width, p.y <= size.height else { return [] }
        let bx = min(band, size.width / 4), by = min(band, size.height / 4)
        let cx = max(bx, min(corner, size.width / 3)), cy = max(by, min(corner, size.height / 3))
        let nearLeft = p.x <= bx, nearRight = p.x >= size.width - bx
        let nearBottom = p.y <= by, nearTop = p.y >= size.height - by
        // Within a corner's reach along one side, a hit on the other side takes the corner.
        let inLeftReach = p.x <= cx, inRightReach = p.x >= size.width - cx
        let inBottomReach = p.y <= cy, inTopReach = p.y >= size.height - cy

        var e: ResizeEdges = []
        if nearLeft || (inLeftReach && (nearTop || nearBottom)) { e.insert(.left) }
        if nearRight || (inRightReach && (nearTop || nearBottom)) { e.insert(.right) }
        if nearBottom || (inBottomReach && (nearLeft || nearRight)) { e.insert(.bottom) }
        if nearTop || (inTopReach && (nearLeft || nearRight)) { e.insert(.top) }
        // A tiny panel can be near both opposite sides; keep the nearer one.
        if e.isSuperset(of: [.left, .right]) { e.remove(p.x < size.width / 2 ? .right : .left) }
        if e.isSuperset(of: [.top, .bottom]) { e.remove(p.y < size.height / 2 ? .top : .bottom) }
        return e
    }

    /// The frame after dragging `edges` of `start` by (dx, dy), never below `minSize`.
    /// The opposite sides stay where they were.
    public static func resized(_ start: CGRect, edges: ResizeEdges, dx: CGFloat, dy: CGFloat, minSize: CGSize) -> CGRect {
        var f = start
        if edges.contains(.right) { f.size.width = max(minSize.width, start.width + dx) }
        if edges.contains(.left) {
            let w = max(minSize.width, start.width - dx)
            f.origin.x = start.maxX - w; f.size.width = w
        }
        if edges.contains(.top) { f.size.height = max(minSize.height, start.height + dy) }
        if edges.contains(.bottom) {
            let h = max(minSize.height, start.height - dy)
            f.origin.y = start.maxY - h; f.size.height = h
        }
        return f
    }

    /// A screen as the placement sees it: its whole frame and the part clear of the
    /// menu bar and Dock.
    public struct Screen: Equatable, Sendable {
        public let frame: CGRect, visible: CGRect
        public init(frame: CGRect, visible: CGRect) { self.frame = frame; self.visible = visible }
    }

    /// Where the panel opens. A saved frame that lies wholly on one screen comes back
    /// exactly. Otherwise (display unplugged, resolution lowered) it keeps its size where
    /// it can and moves wholly inside the visible area of the screen it overlapped most,
    /// or of the nearest screen if it overlaps none. With nothing saved, it opens at
    /// `defaultSize` in the top-right corner of `screens[0]`, the main screen.
    public static func place(saved: CGRect?, on screens: [Screen], defaultSize: CGSize,
                             minSize: CGSize, margin: CGFloat = 24) -> CGRect {
        guard let main = screens.first else {
            return saved ?? CGRect(origin: .zero, size: defaultSize)
        }
        guard let saved, saved.width > 0, saved.height > 0, saved.origin.x.isFinite, saved.origin.y.isFinite else {
            let v = main.visible
            let size = CGSize(width: min(defaultSize.width, v.width), height: min(defaultSize.height, v.height))
            return CGRect(x: v.maxX - size.width - min(margin, v.width - size.width),
                          y: v.maxY - size.height - min(margin, v.height - size.height),
                          width: size.width, height: size.height)
        }
        if screens.contains(where: { $0.frame.contains(saved) }) { return saved }

        let target = screens.max { overlap(saved, $0.frame) < overlap(saved, $1.frame) }
            .flatMap { overlap(saved, $0.frame) > 0 ? $0 : nil }
            ?? screens.min { distance(saved, $0.frame) < distance(saved, $1.frame) }!
        return clamp(saved, into: target.visible, minSize: minSize)
    }

    /// `rect` moved (and shrunk only if it must be) to lie wholly inside `bounds`.
    public static func clamp(_ rect: CGRect, into bounds: CGRect, minSize: CGSize) -> CGRect {
        let w = min(max(rect.width, minSize.width), bounds.width)
        let h = min(max(rect.height, minSize.height), bounds.height)
        // Keep the top edge where it was, as AppKit does, then pull inside.
        var x = rect.minX, y = rect.maxY - h
        x = min(max(x, bounds.minX), bounds.maxX - w)
        y = min(max(y, bounds.minY), bounds.maxY - h)
        return CGRect(x: x, y: y, width: w, height: h)
    }

    private static func overlap(_ a: CGRect, _ b: CGRect) -> CGFloat {
        let i = a.intersection(b)
        return i.isNull ? 0 : i.width * i.height
    }

    private static func distance(_ r: CGRect, _ screen: CGRect) -> CGFloat {
        let c = CGPoint(x: r.midX, y: r.midY)
        let dx = max(screen.minX - c.x, 0, c.x - screen.maxX)
        let dy = max(screen.minY - c.y, 0, c.y - screen.maxY)
        return (dx * dx + dy * dy).squareRoot()
    }

    // MARK: Saved frame

    /// "x y w h", the way the frame is kept in the defaults.
    public static func encode(_ r: CGRect) -> String {
        [r.minX, r.minY, r.width, r.height].map { String(Double($0)) }.joined(separator: " ")
    }

    /// Reads "x y w h", and also AppKit's own "NSWindow Frame" string (the frame, then
    /// the screen's), which 0.3.0 and earlier saved; only its first four numbers count.
    public static func decode(_ s: String?) -> CGRect? {
        guard let s else { return nil }
        let n = s.split(separator: " ").prefix(4).compactMap { Double($0) }
        guard n.count == 4, n.allSatisfy(\.isFinite), n[2] > 0, n[3] > 0 else { return nil }
        return CGRect(x: n[0], y: n[1], width: n[2], height: n[3])
    }
}
