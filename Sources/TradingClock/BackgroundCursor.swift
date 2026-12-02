import Foundation

/// macOS ignores `NSCursor.set()` from an app that isn't frontmost, and the clock is
/// used while the chart is frontmost, so its resize cursors never showed. The window
/// server lets a connection opt in with the "SetsCursorInBackground" property. It is
/// not public API, so the symbols are looked up at run time: if a later macOS drops
/// them, the cursors quietly go back to showing only while the app is active.
@MainActor
enum BackgroundCursor {
    private typealias DefaultConnection = @convention(c) () -> Int32
    private typealias SetProperty = @convention(c) (Int32, Int32, CFString, CFTypeRef) -> Int32

    private static var done = false

    /// Safe to call often; does its work once.
    static func enable() {
        guard !done else { return }
        done = true
        let all = UnsafeMutableRawPointer(bitPattern: -2)  // RTLD_DEFAULT
        guard let connection = dlsym(all, "_CGSDefaultConnection"),
              let setProperty = dlsym(all, "CGSSetConnectionProperty") else { return }
        let cid = unsafeBitCast(connection, to: DefaultConnection.self)()
        _ = unsafeBitCast(setProperty, to: SetProperty.self)(cid, cid, "SetsCursorInBackground" as CFString, kCFBooleanTrue)
    }
}
