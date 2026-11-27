import KeyboardShortcuts

extension KeyboardShortcuts.Name {
    // Defaults use ⌥⇧⌘ to avoid clashing with macOS's own ⇧⌘3/4/5. To take over the system
    // shortcuts, disable them in System Settings › Keyboard › Keyboard
    // Shortcuts › Screenshots, then rebind these in OpenSnap's settings.
    static let captureArea = Self("captureArea", default: .init(.four, modifiers: [.command, .option, .shift]))
    static let capturePreviousArea = Self("capturePreviousArea")
    static let captureWindow = Self("captureWindow", default: .init(.five, modifiers: [.command, .option, .shift]))
    static let captureFullscreen = Self("captureFullscreen", default: .init(.three, modifiers: [.command, .option, .shift]))
    // No defaults for these, so they can't clash with other apps; users record their own.
    static let selfTimer = Self("selfTimer")
    static let scrollingCapture = Self("scrollingCapture")
    static let captureAreaToClipboard = Self("captureAreaToClipboard")
    static let captureAreaToFile = Self("captureAreaToFile")
    static let captureAreaAndAnnotate = Self("captureAreaAndAnnotate")
    static let captureAreaAndPin = Self("captureAreaAndPin")
    static let captureText = Self("captureText", default: .init(.two, modifiers: [.command, .option, .shift]))
    static let toggleRecording = Self("toggleRecording", default: .init(.six, modifiers: [.command, .option, .shift]))
}

struct ShortcutDefinition: Identifiable {
    let name: KeyboardShortcuts.Name
    let title: String
    var id: String { name.rawValue }
}

@MainActor
enum GlobalShortcuts {
    /// Shown, in this order, in Settings › Shortcuts.
    static let all: [ShortcutDefinition] = [
        ShortcutDefinition(name: .captureArea, title: "Capture area"),
        ShortcutDefinition(name: .capturePreviousArea, title: "Capture previous area"),
        ShortcutDefinition(name: .captureFullscreen, title: "Capture fullscreen"),
        ShortcutDefinition(name: .captureWindow, title: "Capture window"),
        ShortcutDefinition(name: .scrollingCapture, title: "Scrolling capture"),
        ShortcutDefinition(name: .selfTimer, title: "Self-timer"),
        ShortcutDefinition(name: .captureAreaToClipboard, title: "Capture area & copy to clipboard"),
        ShortcutDefinition(name: .captureAreaToFile, title: "Capture area & save"),
        ShortcutDefinition(name: .captureAreaAndAnnotate, title: "Capture area & annotate"),
        ShortcutDefinition(name: .captureAreaAndPin, title: "Capture area & pin to the screen"),
        ShortcutDefinition(name: .captureText, title: "Capture text (OCR)"),
        ShortcutDefinition(name: .toggleRecording, title: "Start / stop recording"),
    ]

    static func register(with coordinator: AppCoordinator) {
        func on(_ name: KeyboardShortcuts.Name, _ action: @escaping @MainActor (AppCoordinator) -> Void) {
            KeyboardShortcuts.onKeyUp(for: name) { [weak coordinator] in
                Task { @MainActor in
                    guard let coordinator else { return }
                    action(coordinator)
                }
            }
        }

        on(.captureArea) { $0.capture(.area) }
        on(.capturePreviousArea) { $0.capture(.previousArea) }
        on(.captureWindow) { $0.capture(.window) }
        on(.captureFullscreen) { $0.capture(.fullscreen) }
        on(.scrollingCapture) { $0.capture(.scrolling) }
        on(.selfTimer) { $0.captureWithSelfTimer() }
        on(.captureAreaToClipboard) { $0.capture(.area, destination: .clipboard) }
        on(.captureAreaToFile) { $0.capture(.area, destination: .file) }
        on(.captureAreaAndAnnotate) { $0.capture(.area, destination: .annotator) }
        on(.captureAreaAndPin) { $0.capture(.area, destination: .pin) }
        on(.captureText) { $0.captureText() }
        on(.toggleRecording) { $0.toggleRecording() }
    }
}
