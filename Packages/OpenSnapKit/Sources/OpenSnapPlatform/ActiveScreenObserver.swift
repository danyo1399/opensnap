import AppKit
import OpenSnapCore

/// Observes pointer movement, mouse clicks, application/space focus changes, and display
/// configuration changes to notify the caller when the active screen changes.
@MainActor
public final class ActiveScreenObserver {
    private var tracker: ActiveScreenTracker<CGDirectDisplayID>
    private let onScreenChanged: @MainActor (NSScreen?) -> Void
    private var eventMonitors: [Any] = []
    private var workspaceObservers: [NSObjectProtocol] = []
    private var screenObserver: NSObjectProtocol?

    public init(initialScreen: NSScreen?, onScreenChanged: @escaping @MainActor (NSScreen?) -> Void) {
        self.tracker = ActiveScreenTracker(
            pointerDisplayID: initialScreen?.displayID ?? NSScreen.underMouse?.displayID,
            focusedDisplayID: NSScreen.main?.displayID
        )
        self.onScreenChanged = onScreenChanged
        startObserving()
    }

    /// Stops all event monitors and notification observers.
    public func stop() {
        for monitor in eventMonitors {
            NSEvent.removeMonitor(monitor)
        }
        eventMonitors.removeAll()

        let workspaceCenter = NSWorkspace.shared.notificationCenter
        for observer in workspaceObservers {
            workspaceCenter.removeObserver(observer)
        }
        workspaceObservers.removeAll()

        if let screenObserver {
            NotificationCenter.default.removeObserver(screenObserver)
            self.screenObserver = nil
        }
    }

    private func startObserving() {
        let mask: NSEvent.EventTypeMask = [.mouseMoved, .leftMouseDown, .rightMouseDown, .leftMouseUp, .rightMouseUp]

        if let global = NSEvent.addGlobalMonitorForEvents(matching: mask, handler: { [weak self] event in
            MainActor.assumeIsolated {
                self?.handlePointerEvent(event)
            }
        }) {
            eventMonitors.append(global)
        }

        if let local = NSEvent.addLocalMonitorForEvents(matching: mask, handler: { [weak self] event in
            MainActor.assumeIsolated {
                self?.handlePointerEvent(event)
            }
            return event
        }) {
            eventMonitors.append(local)
        }

        let workspaceCenter = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.didActivateApplicationNotification, NSWorkspace.activeSpaceDidChangeNotification] {
            let observer = workspaceCenter.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated {
                    self?.handleFocusChange()
                }
            }
            workspaceObservers.append(observer)
        }

        screenObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.handleScreensChanged()
            }
        }
    }

    private func handlePointerEvent(_ event: NSEvent) {
        let isMove = event.type == .mouseMoved
        let isClickDown = event.type == .leftMouseDown || event.type == .rightMouseDown
        let isPointerDown = isMove && NSEvent.pressedMouseButtons != 0

        guard let newDisplayID = tracker.pointerDidUpdate(
            displayID: NSScreen.underMouse?.displayID,
            isPointerDown: isPointerDown,
            forceIfDifferent: isClickDown
        ) else {
            return
        }
        onScreenChanged(NSScreen.screen(withDisplayID: newDisplayID))
    }

    private func handleFocusChange() {
        guard let newDisplayID = tracker.focusDidUpdate(
            focusedDisplayID: NSScreen.main?.displayID,
            isPointerDown: NSEvent.pressedMouseButtons != 0
        ) else {
            return
        }
        onScreenChanged(NSScreen.screen(withDisplayID: newDisplayID))
    }

    private func handleScreensChanged() {
        let available = NSScreen.screens.compactMap(\.displayID)
        let targetID = tracker.screensDidChange(
            availableDisplayIDs: available,
            pointerDisplayID: NSScreen.underMouse?.displayID,
            focusedDisplayID: NSScreen.main?.displayID
        )
        let targetScreen = targetID.flatMap { NSScreen.screen(withDisplayID: $0) } ?? NSScreen.underMouse
        onScreenChanged(targetScreen)
    }
}
