import Foundation

/// Where a screenshot goes once it has been taken.
///
/// `.afterCaptureSettings` follows the user's "After capture" preferences. The other cases back the
/// dedicated shortcuts ("Capture Area & Copy to Clipboard", "Capture Area & Save", …): each does
/// exactly one thing and ignores those preferences.
public enum CaptureDestination: String, Codable, CaseIterable, Sendable {
    case afterCaptureSettings
    case clipboard
    case file
    case annotator
    case pin

    /// The steps to run after a capture.
    public func steps(using preferences: AfterCaptureActions) -> PostCaptureSteps {
        switch self {
        case .afterCaptureSettings:
            PostCaptureSteps(
                savesToDisk: preferences.savesToDisk,
                copiesToClipboard: preferences.copiesToClipboard,
                opensAnnotator: preferences.opensAnnotator,
                // The editor replaces the overlay; showing both would be redundant.
                showsQuickAccess: preferences.showsQuickAccess && !preferences.opensAnnotator
            )
        case .clipboard:
            PostCaptureSteps(copiesToClipboard: true)
        case .file:
            PostCaptureSteps(savesToDisk: true)
        case .annotator:
            // The editor has its own Copy and Save buttons.
            PostCaptureSteps(opensAnnotator: true)
        case .pin:
            // The pinned window has its own Copy and Save actions.
            PostCaptureSteps(pinsToScreen: true)
        }
    }
}

/// What to do with a screenshot once it has been taken. See `CaptureDestination.steps(using:)`.
public struct PostCaptureSteps: Equatable, Sendable {
    public var savesToDisk: Bool
    public var copiesToClipboard: Bool
    public var opensAnnotator: Bool
    public var showsQuickAccess: Bool
    public var pinsToScreen: Bool

    public init(
        savesToDisk: Bool = false,
        copiesToClipboard: Bool = false,
        opensAnnotator: Bool = false,
        showsQuickAccess: Bool = false,
        pinsToScreen: Bool = false
    ) {
        self.savesToDisk = savesToDisk
        self.copiesToClipboard = copiesToClipboard
        self.opensAnnotator = opensAnnotator
        self.showsQuickAccess = showsQuickAccess
        self.pinsToScreen = pinsToScreen
    }
}

/// Self-timer: select an area, then capture it after a countdown.
public enum SelfTimer {
    /// Delays offered in Settings, in seconds.
    public static let supportedDelays = [3, 5, 10]
    public static let defaultDelay = 5

    /// A usable delay for a stored value; out-of-range values (e.g. hand-edited prefs) fall back to the default.
    public static func delay(forStoredValue seconds: Int) -> Int {
        (1...60).contains(seconds) ? seconds : defaultDelay
    }
}
