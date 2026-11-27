import Foundation

/// Everything the user can configure. Stored as JSON by `PreferencesStore`.
///
/// When adding a property, give it a default value — stored preferences from older versions are
/// merged over the defaults, so new keys simply pick up their default.
public struct Preferences: Codable, Equatable, Sendable {
    /// `nil` means `OutputLocation.defaultDirectory` (the Desktop).
    public var saveDirectory: URL?
    public var imageFormat: ImageFormat = .png
    /// Quality for lossy formats, 0...1.
    public var imageQuality: Double = 0.9
    public var fileNameTemplate: FileNameTemplate = .default
    public var afterCapture = AfterCaptureActions()
    public var quickAccess = QuickAccessPreferences()
    public var recording = RecordingConfiguration()
    public var playsSounds: Bool = true
    public var historyLimit: Int = 100
    /// Countdown before a self-timer capture, in seconds. Read through `SelfTimer.delay(forStoredValue:)`.
    public var selfTimerSeconds: Int = SelfTimer.defaultDelay
    /// Saved presets, custom wallpapers and the last background used in the editor.
    public var background = BackgroundLibrary()
    /// Remembered per-tool styles and color inspector format in the annotation editor.
    public var annotation = AnnotationPreferences()

    public init() {}

    public var resolvedSaveDirectory: URL { saveDirectory ?? OutputLocation.defaultDirectory }
}

public struct AfterCaptureActions: Codable, Equatable, Sendable {
    public var showsQuickAccess: Bool = true
    public var copiesToClipboard: Bool = true
    public var savesToDisk: Bool = true
    public var opensAnnotator: Bool = false
    /// Also put the file's path on the clipboard when copying an image, so terminals and TUI apps
    /// (which can only paste text) receive the path. Unsaved captures get a temporary PNG.
    public var clipboardIncludesFilePath: Bool = true
    /// Open finished MP4 recordings in the video editor (trim, resize, re-encode) instead of
    /// showing Quick Access.
    public var opensVideoEditor: Bool = false

    public init() {}
}

public struct QuickAccessPreferences: Codable, Equatable, Sendable {
    /// Seconds before the floating thumbnail disappears; `0` keeps it until dismissed.
    public var autoCloseAfter: Double = 10

    public init() {}
}
