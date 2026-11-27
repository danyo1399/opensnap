import AppKit
import CoreGraphics
import OpenSnapCore

/// A window the user can pick in window-capture mode.
public struct WindowCandidate: Equatable {
    public let windowID: CGWindowID
    /// Frame in AppKit global coordinates (bottom-left origin).
    public let frame: CGRect
    public let title: String?
    public let ownerName: String?
}

public enum WindowList {
    /// Normal (layer 0) on-screen windows, front to back, excluding the given process (OpenSnap).
    ///
    /// Uses `CGWindowListCopyWindowInfo` because, unlike `SCShareableContent`, it guarantees z-order,
    /// which is what hover-to-highlight needs. The IDs are the same ones ScreenCaptureKit uses.
    public static func onScreenWindows(excludingProcessID excludedPID: pid_t = getpid()) -> [WindowCandidate] {
        let options: CGWindowListOption = [.optionOnScreenOnly, .excludeDesktopElements]
        guard let info = CGWindowListCopyWindowInfo(options, kCGNullWindowID) as? [[String: Any]] else { return [] }
        let primaryHeight = NSScreen.screens.first?.frame.height ?? 0

        return info.compactMap { entry in
            guard
                (entry[kCGWindowLayer as String] as? Int) == 0,
                let id = entry[kCGWindowNumber as String] as? CGWindowID,
                let pid = entry[kCGWindowOwnerPID as String] as? pid_t, pid != excludedPID,
                let boundsDict = entry[kCGWindowBounds as String] as? NSDictionary,
                let quartzBounds = CGRect(dictionaryRepresentation: boundsDict as CFDictionary),
                quartzBounds.width > 40, quartzBounds.height > 40
            else { return nil }

            let alpha = entry[kCGWindowAlpha as String] as? Double ?? 1
            guard alpha > 0.01 else { return nil }

            return WindowCandidate(
                windowID: id,
                frame: ScreenGeometry.flip(quartzBounds, primaryScreenHeight: primaryHeight),
                title: entry[kCGWindowName as String] as? String,
                ownerName: entry[kCGWindowOwnerName as String] as? String
            )
        }
    }
}
