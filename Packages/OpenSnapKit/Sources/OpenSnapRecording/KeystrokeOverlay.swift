import AppKit
import Carbon.HIToolbox
import CoreGraphics
import OpenSnapCore
import SwiftUI

/// Listens to key presses system-wide with a listen-only event tap.
///
/// Needs the Input Monitoring permission (`CGPreflightListenEventAccess`). Keys typed while secure
/// event input is on are dropped: macOS turns it on for password fields (and Terminal's Secure
/// Keyboard Entry), and the event tap doesn't receive those keys in the first place.
@MainActor
public final class KeystrokeMonitor {
    public var onKeystroke: (@MainActor (Keystroke) -> Void)?

    private var tap: CFMachPort?
    private var runLoopSource: CFRunLoopSource?

    public init() {}

    /// Starts listening. Returns `false` if macOS refused the event tap (no Input Monitoring permission).
    @discardableResult
    public func start() -> Bool {
        guard tap == nil else { return true }
        let mask = CGEventMask(1 << CGEventType.keyDown.rawValue)
        let callback: CGEventTapCallBack = { _, type, event, userInfo in
            if let userInfo {
                let monitor = Unmanaged<KeystrokeMonitor>.fromOpaque(userInfo).takeUnretainedValue()
                // The tap's run loop source is on the main run loop.
                MainActor.assumeIsolated { monitor.handle(type: type, event: event) }
            }
            return Unmanaged.passUnretained(event)
        }
        guard let tap = CGEvent.tapCreate(
            tap: .cgSessionEventTap,
            place: .tailAppendEventTap,
            options: .listenOnly,
            eventsOfInterest: mask,
            callback: callback,
            userInfo: Unmanaged.passUnretained(self).toOpaque()
        ) else { return false }

        let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, tap, 0)
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        CGEvent.tapEnable(tap: tap, enable: true)
        self.tap = tap
        runLoopSource = source
        return true
    }

    public func stop() {
        if let tap {
            CGEvent.tapEnable(tap: tap, enable: false)
            CFMachPortInvalidate(tap)
        }
        if let runLoopSource {
            CFRunLoopRemoveSource(CFRunLoopGetMain(), runLoopSource, .commonModes)
        }
        tap = nil
        runLoopSource = nil
    }

    private func handle(type: CGEventType, event: CGEvent) {
        switch type {
        case .tapDisabledByTimeout, .tapDisabledByUserInput:
            if let tap { CGEvent.tapEnable(tap: tap, enable: true) }
        case .keyDown:
            // Belt and braces: never show what is typed into a password field.
            guard !IsSecureEventInputEnabled(), let keystroke = Self.keystroke(from: event) else { return }
            onKeystroke?(keystroke)
        default:
            break
        }
    }

    private static func keystroke(from event: CGEvent) -> Keystroke? {
        guard let nsEvent = NSEvent(cgEvent: event) else { return nil }
        let flags = nsEvent.modifierFlags
        var modifiers: KeyModifiers = []
        if flags.contains(.control) { modifiers.insert(.control) }
        if flags.contains(.option) { modifiers.insert(.option) }
        if flags.contains(.shift) { modifiers.insert(.shift) }
        if flags.contains(.command) { modifiers.insert(.command) }
        return Keystroke(
            keyCode: Int(nsEvent.keyCode),
            typedCharacters: nsEvent.characters,
            baseCharacters: nsEvent.characters(byApplyingModifiers: []),
            modifiers: modifiers
        )
    }
}

/// Shows the keys pressed during a recording near the bottom of the recorded area.
///
/// Unlike the rest of OpenSnap's chrome, this window has to end up in the video: pass `windowID`
/// to `ScreenRecorder.includedWindowIDs` so the content filter lets it through. The window ignores
/// the mouse, so the recorded area stays usable.
@MainActor
public final class KeystrokeOverlay {
    private let area: CGRect
    private let model: KeystrokeOverlayModel
    private let monitor = KeystrokeMonitor()
    private var window: NSWindow?

    /// - Parameter area: The recorded area (or the whole display) in AppKit global coordinates.
    public init(area: CGRect, filter: KeystrokeFilter) {
        self.area = area
        model = KeystrokeOverlayModel(filter: filter, areaHeight: area.height)
    }

    /// The overlay window's number, for `ScreenRecorder.includedWindowIDs`. `nil` until shown.
    public var windowID: CGWindowID? {
        window.map { CGWindowID($0.windowNumber) }
    }

    /// Opens the overlay and starts listening. Returns `false` (and shows nothing) if the key
    /// monitor couldn't start, i.e. Input Monitoring isn't allowed.
    public func show() -> Bool {
        monitor.onKeystroke = { [weak self] keystroke in self?.model.record(keystroke) }
        guard monitor.start() else { return false }

        let window = NSWindow(contentRect: area, styleMask: .borderless, backing: .buffered, defer: false)
        window.setFrame(area, display: false)
        window.level = .statusBar
        window.isOpaque = false
        window.backgroundColor = .clear
        window.hasShadow = false
        window.ignoresMouseEvents = true
        window.isReleasedWhenClosed = false
        window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        window.contentView = NSHostingView(rootView: KeystrokeOverlayView(model: model))
        window.orderFrontRegardless()
        self.window = window
        return true
    }

    public func close() {
        monitor.stop()
        monitor.onKeystroke = nil
        model.cancel()
        window?.orderOut(nil)
        window = nil
    }
}

@MainActor
final class KeystrokeOverlayModel: ObservableObject {
    @Published private(set) var text: String?
    let fontSize: CGFloat

    private var display: KeystrokeDisplay
    private var hideTask: Task<Void, Never>?

    init(filter: KeystrokeFilter, areaHeight: CGFloat) {
        display = KeystrokeDisplay(filter: filter)
        // Big enough to read in the video, small enough not to cover a short recording area.
        fontSize = min(max(areaHeight / 9, 13), 30)
    }

    func record(_ keystroke: Keystroke) {
        let now = ProcessInfo.processInfo.systemUptime
        guard display.record(keystroke, at: now) else { return }
        text = display.visibleText(at: now)
        scheduleHide()
    }

    func cancel() {
        hideTask?.cancel()
        hideTask = nil
    }

    private func scheduleHide() {
        hideTask?.cancel()
        hideTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(KeystrokeDisplay.visibleDuration + 0.05))
            guard !Task.isCancelled, let self else { return }
            let now = ProcessInfo.processInfo.systemUptime
            withAnimation(.easeOut(duration: 0.25)) { self.text = self.display.visibleText(at: now) }
        }
    }
}

private struct KeystrokeOverlayView: View {
    @ObservedObject var model: KeystrokeOverlayModel

    var body: some View {
        VStack {
            Spacer()
            if let text = model.text {
                Text(text)
                    .font(.system(size: model.fontSize, weight: .semibold, design: .rounded))
                    .foregroundStyle(.white)
                    .lineLimit(1)
                    .truncationMode(.head)
                    .padding(.horizontal, model.fontSize * 0.6)
                    .padding(.vertical, model.fontSize * 0.3)
                    .background(
                        RoundedRectangle(cornerRadius: model.fontSize * 0.4, style: .continuous)
                            .fill(Color.black.opacity(0.72))
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: model.fontSize * 0.4, style: .continuous)
                            .strokeBorder(Color.white.opacity(0.15))
                    )
                    .transition(.opacity)
            }
        }
        .padding(.horizontal, 16)
        .padding(.bottom, max(model.fontSize * 0.8, 10))
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
