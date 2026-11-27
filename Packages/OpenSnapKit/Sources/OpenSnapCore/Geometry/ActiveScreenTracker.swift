import Foundation

/// Tracks which display is currently active across pointer and focus changes on multi-monitor
/// setups.
///
/// Pointer movement into another display moves `activeDisplayID` unless a mouse button is held
/// down (to avoid yanking an overlay mid-drag). Focus changes (such as ⌘-Tab or Space switches)
/// move `activeDisplayID` only when the focused display itself changes from a known previous value,
/// preventing false jumps when "Displays have separate Spaces" is off.
public struct ActiveScreenTracker<DisplayID: Hashable & Sendable>: Equatable, Sendable {
    public private(set) var activeDisplayID: DisplayID?
    private var lastPointerDisplayID: DisplayID?
    private var lastFocusedDisplayID: DisplayID?

    public init(pointerDisplayID: DisplayID?, focusedDisplayID: DisplayID?) {
        self.lastPointerDisplayID = pointerDisplayID
        self.lastFocusedDisplayID = focusedDisplayID
        self.activeDisplayID = pointerDisplayID ?? focusedDisplayID
    }

    /// Updates pointer state and returns the new active display ID if the active display changed.
    @discardableResult
    public mutating func pointerDidUpdate(
        displayID: DisplayID?,
        isPointerDown: Bool,
        forceIfDifferent: Bool = false
    ) -> DisplayID? {
        guard !isPointerDown, let displayID else { return nil }
        let previousPointerDisplayID = lastPointerDisplayID
        lastPointerDisplayID = displayID

        guard (displayID != previousPointerDisplayID || forceIfDifferent), displayID != activeDisplayID else {
            return nil
        }
        activeDisplayID = displayID
        return displayID
    }

    /// Updates focus state and returns the new active display ID if the active display changed.
    @discardableResult
    public mutating func focusDidUpdate(
        focusedDisplayID: DisplayID?,
        isPointerDown: Bool
    ) -> DisplayID? {
        guard !isPointerDown, let focusedDisplayID else { return nil }
        let previous = lastFocusedDisplayID
        lastFocusedDisplayID = focusedDisplayID

        guard let previous, focusedDisplayID != previous, focusedDisplayID != activeDisplayID else {
            return nil
        }
        activeDisplayID = focusedDisplayID
        return focusedDisplayID
    }

    /// Reconciles display state after screen configuration or geometry changes, returning the
    /// resolved display ID so callers can reposition on updated visible frames.
    @discardableResult
    public mutating func screensDidChange(
        availableDisplayIDs: [DisplayID],
        pointerDisplayID: DisplayID?,
        focusedDisplayID: DisplayID?
    ) -> DisplayID? {
        lastPointerDisplayID = pointerDisplayID
        lastFocusedDisplayID = focusedDisplayID

        if let current = activeDisplayID, availableDisplayIDs.contains(current) {
            return current
        }
        let fallback = pointerDisplayID ?? focusedDisplayID ?? availableDisplayIDs.first
        activeDisplayID = fallback
        return fallback
    }
}
