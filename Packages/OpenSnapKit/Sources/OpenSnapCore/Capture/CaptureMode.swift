import Foundation

/// How the user wants to pick what gets captured.
public enum CaptureMode: String, Codable, CaseIterable, Sendable {
    /// Drag out a rectangle on any display.
    case area
    /// Reuse the last area selection without showing the overlay.
    case previousArea
    /// Click a window to capture it.
    case window
    /// The whole display under the mouse cursor.
    case fullscreen
    /// Drag out a rectangle, then scroll its content; the frames are stitched into one tall image.
    case scrolling

    public var title: String {
        switch self {
        case .area: "Capture Area"
        case .previousArea: "Capture Previous Area"
        case .window: "Capture Window"
        case .fullscreen: "Capture Fullscreen"
        case .scrolling: "Scrolling Capture"
        }
    }
}

/// What kind of file a capture produced.
public enum CaptureKind: String, Codable, CaseIterable, Sendable {
    case screenshot
    case video
    case gif

    public var displayName: String {
        switch self {
        case .screenshot: "Screenshot"
        case .video: "Recording"
        case .gif: "GIF"
        }
    }
}
