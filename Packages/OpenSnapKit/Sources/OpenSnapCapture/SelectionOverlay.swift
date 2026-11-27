import AppKit
import OpenSnapCore
import OpenSnapPlatform

/// The result of an area selection.
public struct ScreenSelection: Equatable {
    public let displayID: CGDirectDisplayID
    /// The selection in AppKit global coordinates.
    public let globalRect: CGRect
    /// The screen's AppKit frame at selection time.
    public let screenFrame: CGRect

    /// The selection relative to its display (top-left origin), as ScreenCaptureKit expects.
    public var displayLocalRect: CGRect {
        ScreenGeometry.displayLocalRect(globalRect, screenFrame: screenFrame)
    }
}

/// Full-screen overlay used to pick an area or a window.
///
/// Shows one borderless window per display. Escape cancels; area mode returns when the mouse is
/// released after a drag; window mode highlights the window under the cursor and returns on click.
///
/// Given `FrozenScreens`, each display shows its frozen image underneath the overlay, so menus and
/// popovers that other apps close when OpenSnap activates stay visible while selecting.
///
/// TODO (see docs/ROADMAP.md): magnifier loupe, crosshair guides,
/// arrow-key nudging, space-to-move, aspect-ratio lock.
@MainActor
public final class SelectionOverlay {
    private var windows: [OverlayWindow] = []
    private var areaContinuation: CheckedContinuation<ScreenSelection?, Never>?
    private var windowContinuation: CheckedContinuation<WindowCandidate?, Never>?

    public init() {}

    /// Lets the user drag out a rectangle, over `frozen` when given. Returns `nil` if cancelled.
    public func selectArea(over frozen: FrozenScreens? = nil) async -> ScreenSelection? {
        await withCheckedContinuation { continuation in
            areaContinuation = continuation
            present(mode: .area, frozen: frozen)
        }
    }

    /// Lets the user click one of `candidates` (front to back). Returns `nil` if cancelled.
    public func selectWindow(from candidates: [WindowCandidate]) async -> WindowCandidate? {
        await withCheckedContinuation { continuation in
            windowContinuation = continuation
            present(mode: .window(candidates), frozen: nil)
        }
    }

    private func present(mode: OverlayView.Mode, frozen: FrozenScreens?) {
        CursorControl.setAllowsBackgroundCursorChanges(true)
        NSApp.activate(ignoringOtherApps: true)
        var views: [OverlayWindow: OverlayView] = [:]
        windows = NSScreen.screens.map { screen in
            let window = OverlayWindow(screen: screen)
            let bounds = CGRect(origin: .zero, size: screen.frame.size)
            let view = OverlayView(frame: bounds, screen: screen, mode: mode)
            view.autoresizingMask = [.width, .height]
            view.onAreaSelected = { [weak self] selection in self?.finish(area: selection) }
            view.onWindowSelected = { [weak self] candidate in self?.finish(window: candidate) }
            view.onCancel = { [weak self] in self?.cancel() }

            // The frozen image sits in a layer behind the overlay, which dims it and leaves the
            // selection clear.
            let background = NSView(frame: bounds)
            background.wantsLayer = true
            if let displayID = screen.displayID, let image = frozen?.image(for: displayID) {
                background.layer?.contents = image.image
                background.layer?.contentsGravity = .resize
                background.layer?.backgroundColor = NSColor.black.cgColor
            }
            background.addSubview(view)
            window.contentView = background
            window.orderFrontRegardless()
            views[window] = view
            return window
        }
        // Key focus goes to the screen under the mouse so Escape works immediately.
        let target = windows.first { NSMouseInRect(NSEvent.mouseLocation, $0.frame, false) } ?? windows.first
        target?.makeKey()
        if let target, let view = views[target] { target.makeFirstResponder(view) }
        NSCursor.crosshair.push()
        NSCursor.crosshair.set()
        // Ordering the windows in can reset the cursor, so set it again once they are on screen.
        DispatchQueue.main.async { [weak self] in
            if self?.windows.isEmpty == false { NSCursor.crosshair.set() }
        }
    }

    private func finish(area: ScreenSelection?) {
        tearDown()
        areaContinuation?.resume(returning: area)
        areaContinuation = nil
    }

    private func finish(window: WindowCandidate?) {
        tearDown()
        windowContinuation?.resume(returning: window)
        windowContinuation = nil
    }

    private func cancel() {
        finish(area: nil)
        finish(window: nil)
    }

    private func tearDown() {
        guard !windows.isEmpty else { return }
        NSCursor.pop()
        NSCursor.arrow.set()
        CursorControl.setAllowsBackgroundCursorChanges(false)
        windows.forEach { $0.orderOut(nil) }
        windows.removeAll()
    }
}

// MARK: - Window

private final class OverlayWindow: NSWindow {
    init(screen: NSScreen) {
        super.init(contentRect: screen.frame, styleMask: .borderless, backing: .buffered, defer: false)
        setFrame(screen.frame, display: false)
        level = .screenSaver
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        ignoresMouseEvents = false
        acceptsMouseMovedEvents = true
        isReleasedWhenClosed = false
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
    }

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }
}

// MARK: - View

private final class OverlayView: NSView {
    enum Mode {
        case area
        case window([WindowCandidate])
    }

    var onAreaSelected: ((ScreenSelection) -> Void)?
    var onWindowSelected: ((WindowCandidate) -> Void)?
    var onCancel: (() -> Void)?

    private let screen: NSScreen
    private let mode: Mode
    private var dragStart: CGPoint?
    private var dragCurrent: CGPoint?
    private var hoveredWindow: WindowCandidate?

    init(frame: CGRect, screen: NSScreen, mode: Mode) {
        self.screen = screen
        self.mode = mode
        super.init(frame: frame)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(
            rect: bounds,
            options: [.mouseMoved, .activeAlways, .inVisibleRect, .cursorUpdate],
            owner: self
        ))
    }

    // The crosshair is set on every mouse event too: cursor rects and cursor-update events only
    // apply while the app is active, which it may not be yet when the overlay opens from a hotkey.
    override func resetCursorRects() {
        addCursorRect(bounds, cursor: .crosshair)
    }

    override func cursorUpdate(with event: NSEvent) {
        NSCursor.crosshair.set()
    }

    private var selectionRect: CGRect? {
        guard let dragStart, let dragCurrent else { return nil }
        return ScreenGeometry.rect(from: dragStart, to: dragCurrent)
    }

    // MARK: Events

    override func keyDown(with event: NSEvent) {
        if event.keyCode == 53 { // Escape
            onCancel?()
        } else {
            super.keyDown(with: event)
        }
    }

    override func mouseMoved(with event: NSEvent) {
        NSCursor.crosshair.set()
        guard case let .window(candidates) = mode else { return }
        let global = NSEvent.mouseLocation
        let hit = candidates.first { $0.frame.contains(global) }
        if hit != hoveredWindow {
            hoveredWindow = hit
            needsDisplay = true
        }
    }

    override func mouseDown(with event: NSEvent) {
        NSCursor.crosshair.set()
        switch mode {
        case .area:
            dragStart = convert(event.locationInWindow, from: nil)
            dragCurrent = dragStart
            needsDisplay = true
        case .window:
            if let hoveredWindow { onWindowSelected?(hoveredWindow) }
        }
    }

    override func mouseDragged(with event: NSEvent) {
        guard case .area = mode, dragStart != nil else { return }
        NSCursor.crosshair.set()
        let point = convert(event.locationInWindow, from: nil)
        dragCurrent = CGPoint(x: min(max(point.x, 0), bounds.maxX), y: min(max(point.y, 0), bounds.maxY))
        needsDisplay = true
    }

    override func mouseUp(with event: NSEvent) {
        guard case .area = mode, let rect = selectionRect else { return }
        dragStart = nil
        dragCurrent = nil
        guard rect.width >= 4, rect.height >= 4, let displayID = screen.displayID else {
            needsDisplay = true
            return
        }
        let global = rect.offsetBy(dx: screen.frame.minX, dy: screen.frame.minY)
        onAreaSelected?(ScreenSelection(displayID: displayID, globalRect: global, screenFrame: screen.frame))
    }

    // MARK: Drawing

    override func draw(_ dirtyRect: NSRect) {
        NSColor.black.withAlphaComponent(0.3).setFill()
        bounds.fill()

        let highlight: CGRect?
        switch mode {
        case .area:
            highlight = selectionRect
        case .window:
            highlight = hoveredWindow.map { $0.frame.offsetBy(dx: -screen.frame.minX, dy: -screen.frame.minY) }
        }
        guard let highlight, !highlight.isEmpty else { return }

        // Punch a clear hole for the selection.
        NSColor.clear.setFill()
        highlight.fill(using: .copy)

        if case .window = mode {
            NSColor.controlAccentColor.withAlphaComponent(0.25).setFill()
            highlight.fill()
        }

        NSColor.white.setStroke()
        let border = NSBezierPath(rect: highlight.insetBy(dx: 0.5, dy: 0.5))
        border.lineWidth = 1
        border.stroke()

        if case .area = mode { drawSizeLabel(for: highlight) }
    }

    private func drawSizeLabel(for rect: CGRect) {
        let scale = screen.backingScaleFactor
        let text = "\(Int(rect.width * scale)) × \(Int(rect.height * scale))" as NSString
        let attributes: [NSAttributedString.Key: Any] = [
            .font: NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .medium),
            .foregroundColor: NSColor.white,
        ]
        let size = text.size(withAttributes: attributes)
        var origin = CGPoint(x: rect.maxX - size.width - 12, y: rect.minY - size.height - 10)
        if origin.y < 4 { origin.y = rect.minY + 6 }
        origin.x = max(origin.x, 4)

        let background = CGRect(origin: origin, size: size).insetBy(dx: -6, dy: -3)
        NSColor.black.withAlphaComponent(0.7).setFill()
        NSBezierPath(roundedRect: background, xRadius: 4, yRadius: 4).fill()
        text.draw(at: origin, withAttributes: attributes)
    }
}
