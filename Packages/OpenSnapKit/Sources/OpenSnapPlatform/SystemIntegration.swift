import AppKit
import OpenSnapCore
import ServiceManagement

public enum LaunchAtLogin {
    public static var isEnabled: Bool {
        SMAppService.mainApp.status == .enabled
    }

    public static func setEnabled(_ enabled: Bool) throws {
        if enabled {
            try SMAppService.mainApp.register()
        } else {
            try SMAppService.mainApp.unregister()
        }
    }
}

@MainActor
public enum SystemSound {
    private static let screenCaptureSoundURL = URL(
        fileURLWithPath: "/System/Library/Components/CoreAudio.component/Contents/SharedSupport/SystemSounds/system/Screen Capture.aif"
    )

    // NSSound stops if deallocated mid-playback, so keep a reference.
    private static var current: NSSound?

    /// The same shutter sound macOS uses for its own screenshots.
    public static func playCapture() {
        let sound = NSSound(contentsOf: screenCaptureSoundURL, byReference: true) ?? NSSound(named: "Tink")
        current = sound
        sound?.play()
    }
}

public enum Finder {
    public static func reveal(_ urls: [URL]) {
        NSWorkspace.shared.activateFileViewerSelecting(urls)
    }
}

public extension NSScreen {
    /// The CoreGraphics display ID backing this screen.
    var displayID: CGDirectDisplayID? {
        (deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value
    }

    /// The screen backing `displayID`, if currently connected.
    static func screen(withDisplayID displayID: CGDirectDisplayID) -> NSScreen? {
        screens.first { $0.displayID == displayID }
    }

    /// The screen containing the mouse pointer, falling back to the main screen.
    static var underMouse: NSScreen? {
        let allScreens = screens
        if let index = ScreenGeometry.screenIndex(containing: NSEvent.mouseLocation, in: allScreens.map(\.frame)) {
            return allScreens[index]
        }
        return main ?? allScreens.first
    }

    /// Height of the primary display (the one with the menu bar at the AppKit origin),
    /// needed to convert between AppKit and Quartz global coordinates.
    static var primaryScreenHeight: CGFloat {
        screens.first?.frame.height ?? 0
    }
}

/// OpenSnap is a menu bar app (`LSUIElement`), so normally it has no Dock icon and is left out of
/// the ⌘-Tab switcher. While a document-like window (the annotation or video editor) is open it
/// becomes a regular app, so the user can switch back to the window after working elsewhere.
@MainActor
public enum DockIcon {
    /// Shows the Dock icon (and ⌘-Tab entry) when `visible`, otherwise hides it again.
    public static func setVisible(_ visible: Bool) {
        let policy: NSApplication.ActivationPolicy = visible ? .regular : .accessory
        guard NSApp.activationPolicy() != policy else { return }
        NSApp.setActivationPolicy(policy)
        if visible {
            // A newly regular app only gets its menu bar once it is activated.
            NSApp.activate(ignoringOtherApps: true)
        }
    }
}
