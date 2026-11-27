import AppKit
import Darwin

/// Lets the capture overlays change the cursor even when OpenSnap is not the active app.
///
/// OpenSnap is a menu-bar app, so a global hotkey shows its overlays while another app is still
/// frontmost (activation on macOS 14+ is cooperative and may not happen at once). The window
/// server ignores `NSCursor.set()` from background apps, which left the arrow cursor showing while
/// selecting an area. The `SetsCursorInBackground` connection property, which screenshot tools
/// commonly use, lifts that restriction. It is private, so it is looked up at run time and silently
/// skipped if it is ever missing.
@MainActor
public enum CursorControl {
    private typealias DefaultConnection = @convention(c) () -> Int32
    private typealias SetConnectionProperty = @convention(c) (Int32, Int32, CFString, CFBoolean) -> Int32

    private static let functions: (DefaultConnection, SetConnectionProperty)? = {
        let handle = UnsafeMutableRawPointer(bitPattern: -2) // RTLD_DEFAULT
        guard let connection = dlsym(handle, "_CGSDefaultConnection"),
              let setProperty = dlsym(handle, "CGSSetConnectionProperty")
        else { return nil }
        return (
            unsafeBitCast(connection, to: DefaultConnection.self),
            unsafeBitCast(setProperty, to: SetConnectionProperty.self)
        )
    }()

    /// Allows (or stops allowing) this app to set the cursor while it is in the background.
    public static func setAllowsBackgroundCursorChanges(_ allowed: Bool) {
        guard let (defaultConnection, setProperty) = functions else { return }
        let connection = defaultConnection()
        let value: CFBoolean = allowed ? kCFBooleanTrue : kCFBooleanFalse
        _ = setProperty(connection, connection, "SetsCursorInBackground" as CFString, value)
    }
}
