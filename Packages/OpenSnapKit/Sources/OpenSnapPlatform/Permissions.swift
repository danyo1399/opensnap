import AppKit
import ApplicationServices
import AVFoundation
import CoreGraphics

/// TCC permissions OpenSnap depends on.
public enum Permissions {
    /// Screen Recording permission — required for every screenshot and recording.
    public static var hasScreenRecordingAccess: Bool {
        CGPreflightScreenCaptureAccess()
    }

    /// Shows the system prompt the first time; afterwards macOS only changes it via System Settings.
    /// macOS usually requires the app to be relaunched before a newly granted permission takes effect.
    @discardableResult
    public static func requestScreenRecordingAccess() -> Bool {
        CGRequestScreenCaptureAccess()
    }

    public static func openScreenRecordingSettings() {
        open("x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture")
    }

    public static var microphoneStatus: AVAuthorizationStatus {
        AVCaptureDevice.authorizationStatus(for: .audio)
    }

    public static func requestMicrophoneAccess() async -> Bool {
        switch microphoneStatus {
        case .authorized: return true
        case .notDetermined: return await AVCaptureDevice.requestAccess(for: .audio)
        default: return false
        }
    }

    public static func openMicrophoneSettings() {
        open("x-apple.systempreferences:com.apple.preference.security?Privacy_Microphone")
    }

    /// Accessibility permission — needed to post scroll events (auto-scroll in scrolling capture)
    /// and to see key presses while another app is active.
    public static var hasAccessibilityAccess: Bool {
        AXIsProcessTrusted()
    }

    /// Shows the system prompt that leads to System Settings. Returns whether access is granted
    /// already; a grant made from the prompt takes effect without relaunching.
    @discardableResult
    public static func requestAccessibilityAccess() -> Bool {
        let options = ["AXTrustedCheckOptionPrompt": true] as CFDictionary
        return AXIsProcessTrustedWithOptions(options)
    }

    public static func openAccessibilitySettings() {
        open("x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")
    }

    /// Input Monitoring permission — needed to show keystrokes in recordings.
    public static var hasInputMonitoringAccess: Bool {
        CGPreflightListenEventAccess()
    }

    /// Shows the system prompt the first time; afterwards macOS only changes it via System Settings.
    @discardableResult
    public static func requestInputMonitoringAccess() -> Bool {
        CGRequestListenEventAccess()
    }

    public static func openInputMonitoringSettings() {
        open("x-apple.systempreferences:com.apple.preference.security?Privacy_ListenEvent")
    }

    private static func open(_ string: String) {
        guard let url = URL(string: string) else { return }
        NSWorkspace.shared.open(url)
    }
}
