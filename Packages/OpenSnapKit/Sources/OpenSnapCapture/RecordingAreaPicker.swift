import AppKit
import OpenSnapCore
import OpenSnapPlatform
import SwiftUI

/// What the user chose in the recording area picker.
public struct RecordingAreaChoice {
    public let selection: ScreenSelection
    /// The recording settings as left in the picker, with `format` set by the button pressed.
    public let configuration: RecordingConfiguration
}

/// Recording area picker.
///
/// 1. Hover highlights a window; drag draws an area, a click picks the highlighted window (or the
///    whole display); Shift while drawing makes a square.
/// 2. The selection stays on screen and can be moved, resized from its eight handles (Shift keeps
///    the aspect ratio), nudged with the arrow keys (Shift ×10, ⌘ resizes), or redrawn by dragging
///    outside it.
/// 3. A control panel offers the size in points, size / aspect-ratio presets, audio and cursor
///    toggles, and Record Video (↩) / Record GIF (⌥↩). Escape cancels.
@MainActor
public final class RecordingAreaPicker {
    private let model: RecordingAreaModel
    private var windows: [RecordingOverlayWindow] = []
    private var views: [RecordingOverlayView] = []
    private var panel: NSHostingView<RecordingControlPanel>?
    private var keyMonitor: Any?
    private var continuation: CheckedContinuation<RecordingAreaChoice?, Never>?

    public init(configuration: RecordingConfiguration) {
        model = RecordingAreaModel(configuration: configuration)
    }

    /// Shows the picker. Returns `nil` if cancelled.
    public func pick() async -> RecordingAreaChoice? {
        await withCheckedContinuation { continuation in
            self.continuation = continuation
            present()
        }
    }

    // MARK: Presentation

    private func present() {
        CursorControl.setAllowsBackgroundCursorChanges(true)
        NSApp.activate(ignoringOtherApps: true)
        let candidates = WindowList.onScreenWindows()
        model.onChange = { [weak self] in self?.refresh() }

        for screen in NSScreen.screens {
            let window = RecordingOverlayWindow(screen: screen)
            let view = RecordingOverlayView(
                frame: CGRect(origin: .zero, size: screen.frame.size),
                screen: screen,
                model: model,
                windows: candidates
            )
            window.contentView = view
            window.orderFrontRegardless()
            windows.append(window)
            views.append(view)
        }

        let panel = NSHostingView(rootView: RecordingControlPanel(
            model: model,
            onRecord: { [weak self] format in self?.finish(format: format) }
        ))
        panel.isHidden = true
        self.panel = panel

        let target = windows.first { NSMouseInRect(NSEvent.mouseLocation, $0.frame, false) } ?? windows.first
        target?.makeKey()
        if let view = target?.contentView { target?.makeFirstResponder(view) }

        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self else { return event }
            return handleKey(event) ? nil : event
        }
        NSCursor.crosshair.set()
        DispatchQueue.main.async { [weak self] in
            if self?.windows.isEmpty == false { NSCursor.crosshair.set() }
        }
    }

    /// Re-renders every display and moves the panel to the display holding the selection.
    private func refresh() {
        views.forEach { $0.needsDisplay = true }
        guard let panel else { return }

        guard let screen = model.screen, !model.isDragging,
              let view = views.first(where: { $0.screen == screen })
        else {
            panel.isHidden = true
            return
        }
        if panel.superview !== view {
            panel.removeFromSuperview()
            view.addSubview(panel)
        }
        let size = panel.fittingSize
        panel.frame = SelectionEditing.panelFrame(
            size: size, for: model.rect, within: view.bounds, placement: .insideIfRoom
        )
        panel.isHidden = false
    }

    // MARK: Keyboard

    /// Returns `true` if the event was handled.
    private func handleKey(_ event: NSEvent) -> Bool {
        let window = NSApp.keyWindow
        let isEditingText = window?.firstResponder is NSText
        let modifiers = event.modifierFlags.intersection(.deviceIndependentFlagsMask)

        switch event.keyCode {
        case 53: // Escape
            if isEditingText {
                endEditing()
            } else {
                finish(format: nil)
            }
            return true

        case 36, 76: // Return, keypad Enter
            if isEditingText {
                endEditing() // commits the typed size
            } else if model.screen != nil {
                finish(format: modifiers.contains(.option) ? .gif : .mp4)
            }
            return true

        case 123, 124, 125, 126: // ← → ↓ ↑
            guard !isEditingText, model.screen != nil else { return false }
            let step: CGFloat = modifiers.contains(.shift) ? 10 : 1
            let dx: CGFloat = event.keyCode == 123 ? -step : event.keyCode == 124 ? step : 0
            let dy: CGFloat = event.keyCode == 126 ? -step : event.keyCode == 125 ? step : 0
            if modifiers.contains(.command) {
                model.resize(by: CGSize(width: dx, height: dy))
            } else {
                model.nudge(dx: dx, dy: dy)
            }
            return true

        default:
            return false
        }
    }

    private func endEditing() {
        guard let window = NSApp.keyWindow else { return }
        window.makeFirstResponder(window.contentView)
    }

    // MARK: Finish

    private func finish(format: VideoFormat?) {
        let choice: RecordingAreaChoice? = format.flatMap { format in
            guard let screen = model.screen, let displayID = screen.displayID, !model.rect.isEmpty else { return nil }
            var configuration = model.configuration
            configuration.format = format
            let global = ScreenGeometry.globalRect(fromDisplayLocal: model.rect, screenFrame: screen.frame)
            return RecordingAreaChoice(
                selection: ScreenSelection(displayID: displayID, globalRect: global, screenFrame: screen.frame),
                configuration: configuration
            )
        }
        tearDown()
        continuation?.resume(returning: choice)
        continuation = nil
    }

    private func tearDown() {
        if let keyMonitor { NSEvent.removeMonitor(keyMonitor) }
        keyMonitor = nil
        model.onChange = nil
        panel?.removeFromSuperview()
        panel = nil
        windows.forEach { $0.orderOut(nil) }
        windows.removeAll()
        views.removeAll()
        NSCursor.arrow.set()
        CursorControl.setAllowsBackgroundCursorChanges(false)
    }
}

// MARK: - Model

/// Shared state for the overlay views and the control panel.
@MainActor
final class RecordingAreaModel: ObservableObject {
    /// The display holding the selection; `nil` until the user picks something.
    @Published private(set) var screen: NSScreen?
    /// The selection in display-local points, top-left origin.
    @Published private(set) var rect: CGRect = .zero
    @Published var configuration: RecordingConfiguration
    /// Width / height kept while resizing, set by picking an aspect-ratio preset.
    @Published var lockedAspectRatio: CGFloat?
    /// True while the mouse is drawing, moving or resizing; the panel hides meanwhile.
    @Published var isDragging = false { didSet { onChange?() } }

    var onChange: (() -> Void)?

    init(configuration: RecordingConfiguration) {
        self.configuration = configuration
    }

    var bounds: CGRect {
        screen.map { CGRect(origin: .zero, size: $0.frame.size) } ?? .zero
    }

    func select(_ rect: CGRect, on screen: NSScreen) {
        if self.screen != screen { lockedAspectRatio = nil }
        self.screen = screen
        self.rect = SelectionEditing.rounded(rect)
        onChange?()
    }

    func update(_ rect: CGRect) {
        guard let screen else { return }
        select(rect, on: screen)
    }

    func nudge(dx: CGFloat, dy: CGFloat) {
        update(SelectionEditing.move(rect, dx: dx, dy: dy, within: bounds))
    }

    func resize(by delta: CGSize) {
        let point = CGPoint(x: rect.maxX + delta.width, y: rect.maxY + delta.height)
        update(SelectionEditing.resize(rect, handle: .bottomRight, to: point, within: bounds, aspectRatio: lockedAspectRatio))
    }

    func setSize(width: CGFloat? = nil, height: CGFloat? = nil) {
        var size = CGSize(width: width ?? rect.width, height: height ?? rect.height)
        if let ratio = lockedAspectRatio {
            if width != nil { size.height = size.width / ratio } else if height != nil { size.width = size.height * ratio }
        }
        update(SelectionEditing.resized(rect, to: size, within: bounds))
    }

    func applyAspectRatio(_ ratio: CGFloat) {
        lockedAspectRatio = ratio
        update(SelectionEditing.applyingAspectRatio(ratio, to: rect, within: bounds))
    }

    func selectWholeScreen() {
        guard let screen = screen ?? NSScreen.underMouse else { return }
        lockedAspectRatio = nil
        select(CGRect(origin: .zero, size: screen.frame.size), on: screen)
    }
}

// MARK: - Window

private final class RecordingOverlayWindow: NSWindow {
    init(screen: NSScreen) {
        super.init(contentRect: screen.frame, styleMask: .borderless, backing: .buffered, defer: false)
        setFrame(screen.frame, display: false)
        // Just below pop-up menus, so the panel's menus and tooltips still show above the overlay.
        level = NSWindow.Level(rawValue: NSWindow.Level.popUpMenu.rawValue - 1)
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        acceptsMouseMovedEvents = true
        isReleasedWhenClosed = false
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
    }

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }
}

// MARK: - Overlay view

private final class RecordingOverlayView: NSView {
    let screen: NSScreen
    private let model: RecordingAreaModel
    /// On-screen windows in AppKit global coordinates, front to back.
    private let candidates: [WindowCandidate]

    private enum Drag {
        case drawing(start: CGPoint, previous: (NSScreen, CGRect)?)
        case moving(startRect: CGRect, startPoint: CGPoint)
        case resizing(SelectionHandle)
    }

    private var drag: Drag?
    private var hoveredWindowRect: CGRect?

    init(frame: CGRect, screen: NSScreen, model: RecordingAreaModel, windows: [WindowCandidate]) {
        self.screen = screen
        self.model = model
        candidates = windows
        super.init(frame: frame)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    override var isFlipped: Bool { true } // display-local coordinates, top-left origin
    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    private var hasSelection: Bool { model.screen == screen }
    private var screenBounds: CGRect { CGRect(origin: .zero, size: screen.frame.size) }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(
            rect: bounds,
            options: [.mouseMoved, .mouseEnteredAndExited, .activeAlways, .inVisibleRect, .cursorUpdate],
            owner: self
        ))
    }

    // MARK: Mouse

    override func cursorUpdate(with event: NSEvent) {
        updateCursor(at: convert(event.locationInWindow, from: nil))
    }

    override func mouseMoved(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        updateCursor(at: point)
        guard model.screen == nil else { return }
        let global = ScreenGeometry.globalRect(
            fromDisplayLocal: CGRect(origin: point, size: .zero), screenFrame: screen.frame
        ).origin
        let hit = candidates.first { $0.frame.contains(global) }
            .map { ScreenGeometry.displayLocalRect($0.frame, screenFrame: screen.frame) }
        if hit != hoveredWindowRect {
            hoveredWindowRect = hit
            needsDisplay = true
        }
    }

    override func mouseEntered(with event: NSEvent) {
        needsDisplay = true // the hint follows the mouse between displays
    }

    override func mouseExited(with event: NSEvent) {
        hoveredWindowRect = nil
        needsDisplay = true
    }

    override func mouseDown(with event: NSEvent) {
        window?.makeKey()
        window?.makeFirstResponder(self) // ends any size-field editing
        let point = convert(event.locationInWindow, from: nil)

        if hasSelection, let handle = SelectionEditing.handle(at: point, in: model.rect) {
            drag = .resizing(handle)
        } else if hasSelection, model.rect.contains(point) {
            drag = .moving(startRect: model.rect, startPoint: point)
            NSCursor.closedHand.set()
        } else {
            drag = .drawing(start: point, previous: model.screen.map { ($0, model.rect) })
        }
        model.isDragging = true
    }

    override func mouseDragged(with event: NSEvent) {
        let raw = convert(event.locationInWindow, from: nil)
        let point = CGPoint(x: min(max(raw.x, 0), bounds.maxX), y: min(max(raw.y, 0), bounds.maxY))
        let shift = event.modifierFlags.contains(.shift)

        switch drag {
        case let .drawing(start, _):
            var end = point
            if shift {
                let side = max(abs(end.x - start.x), abs(end.y - start.y))
                end = CGPoint(x: start.x + (end.x < start.x ? -side : side), y: start.y + (end.y < start.y ? -side : side))
            }
            let rect = ScreenGeometry.rect(from: start, to: end).intersection(screenBounds)
            guard rect.width >= 2 || rect.height >= 2 else { return }
            hoveredWindowRect = nil
            model.lockedAspectRatio = nil
            model.select(rect, on: screen)

        case let .moving(startRect, startPoint):
            model.update(SelectionEditing.move(
                startRect, dx: point.x - startPoint.x, dy: point.y - startPoint.y, within: screenBounds
            ))

        case let .resizing(handle):
            let current = model.rect
            let ratio = model.lockedAspectRatio ?? (shift && current.height > 0 ? current.width / current.height : nil)
            model.update(SelectionEditing.resize(current, handle: handle, to: point, within: screenBounds, aspectRatio: ratio))

        case nil:
            break
        }
    }

    override func mouseUp(with event: NSEvent) {
        defer {
            drag = nil
            model.isDragging = false
            updateCursor(at: convert(event.locationInWindow, from: nil))
        }
        guard case let .drawing(_, previous) = drag else { return }

        let drawn = hasSelection ? model.rect : .zero
        if drawn.width >= 4, drawn.height >= 4 { return }

        // A click rather than a drag.
        if let previous {
            model.select(previous.1, on: previous.0) // keep the existing selection
        } else if let hoveredWindowRect, !hoveredWindowRect.isEmpty {
            model.select(hoveredWindowRect, on: screen)
            self.hoveredWindowRect = nil
        } else {
            model.select(screenBounds, on: screen)
        }
    }

    private func updateCursor(at point: CGPoint) {
        guard hasSelection else {
            NSCursor.crosshair.set()
            return
        }
        if let panel = subviews.first, !panel.isHidden, panel.frame.contains(point) {
            NSCursor.arrow.set()
        } else if let handle = SelectionEditing.handle(at: point, in: model.rect) {
            Self.cursor(for: handle).set()
        } else if model.rect.contains(point) {
            NSCursor.openHand.set()
        } else {
            NSCursor.crosshair.set()
        }
    }

    private static func cursor(for handle: SelectionHandle) -> NSCursor {
        if #available(macOS 15.0, *) {
            let position: NSCursor.FrameResizePosition = switch handle {
            case .topLeft: .topLeft
            case .top: .top
            case .topRight: .topRight
            case .right: .right
            case .bottomRight: .bottomRight
            case .bottom: .bottom
            case .bottomLeft: .bottomLeft
            case .left: .left
            }
            return NSCursor.frameResize(position: position, directions: .all)
        }
        switch handle {
        case .left, .right: return .resizeLeftRight
        case .top, .bottom: return .resizeUpDown
        default: return .crosshair
        }
    }

    // MARK: Drawing

    override func draw(_ dirtyRect: NSRect) {
        NSColor.black.withAlphaComponent(0.4).setFill()
        bounds.fill()

        if hasSelection {
            drawSelection(model.rect)
        } else if model.screen == nil {
            if let hoveredWindowRect {
                NSColor.clear.setFill()
                hoveredWindowRect.fill(using: .copy)
                NSColor.controlAccentColor.withAlphaComponent(0.2).setFill()
                hoveredWindowRect.fill()
                NSColor.controlAccentColor.setStroke()
                let border = NSBezierPath(rect: hoveredWindowRect.insetBy(dx: 1, dy: 1))
                border.lineWidth = 2
                border.stroke()
            }
            if NSMouseInRect(NSEvent.mouseLocation, screen.frame, false) { drawHint() }
        }
    }

    private func drawSelection(_ rect: CGRect) {
        NSColor.clear.setFill()
        rect.fill(using: .copy)

        NSColor.white.withAlphaComponent(0.9).setStroke()
        let border = NSBezierPath(rect: rect.insetBy(dx: -0.5, dy: -0.5))
        border.lineWidth = 1
        border.stroke()

        if model.isDragging { drawSizeLabel(for: rect) } // the panel is hidden mid-drag
        drawHandles(for: rect)
    }

    /// Corner brackets and edge ticks.
    private func drawHandles(for rect: CGRect) {
        let outer = rect.insetBy(dx: -1.5, dy: -1.5)
        let arm = min(16, outer.width / 3, outer.height / 3)
        let path = NSBezierPath()
        path.lineWidth = 3
        path.lineCapStyle = .square

        for handle in SelectionHandle.allCases {
            let p = SelectionEditing.point(of: handle, in: outer)
            let sx: CGFloat = handle.isCorner ? (p.x == outer.minX ? 1 : -1) : 0
            let sy: CGFloat = handle.isCorner ? (p.y == outer.minY ? 1 : -1) : 0
            if handle.isCorner {
                path.move(to: CGPoint(x: p.x + sx * arm, y: p.y))
                path.line(to: p)
                path.line(to: CGPoint(x: p.x, y: p.y + sy * arm))
            } else if handle == .top || handle == .bottom {
                guard outer.width > arm * 4 else { continue }
                path.move(to: CGPoint(x: p.x - arm / 2, y: p.y))
                path.line(to: CGPoint(x: p.x + arm / 2, y: p.y))
            } else {
                guard outer.height > arm * 4 else { continue }
                path.move(to: CGPoint(x: p.x, y: p.y - arm / 2))
                path.line(to: CGPoint(x: p.x, y: p.y + arm / 2))
            }
        }
        NSColor.white.setStroke()
        path.stroke()
    }

    private func drawSizeLabel(for rect: CGRect) {
        let text = "\(Int(rect.width)) × \(Int(rect.height))" as NSString
        drawBadge(text, centeredAt: CGPoint(x: rect.midX, y: rect.maxY + 18 > bounds.maxY - 4 ? rect.maxY - 18 : rect.maxY + 18))
    }

    private func drawHint() {
        let text = "Drag to select an area  ·  Click to record a window or the whole screen  ·  Esc to cancel" as NSString
        drawBadge(text, centeredAt: CGPoint(x: bounds.midX, y: bounds.maxY - 80))
    }

    private func drawBadge(_ text: NSString, centeredAt center: CGPoint) {
        let attributes: [NSAttributedString.Key: Any] = [
            .font: NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .medium),
            .foregroundColor: NSColor.white,
        ]
        let size = text.size(withAttributes: attributes)
        var origin = CGPoint(x: center.x - size.width / 2, y: center.y - size.height / 2)
        origin.x = min(max(origin.x, 8), bounds.maxX - size.width - 8)
        let background = CGRect(origin: origin, size: size).insetBy(dx: -8, dy: -4)
        NSColor.black.withAlphaComponent(0.75).setFill()
        NSBezierPath(roundedRect: background, xRadius: 6, yRadius: 6).fill()
        text.draw(at: origin, withAttributes: attributes)
    }
}

// MARK: - Control panel

struct RecordingControlPanel: View {
    @ObservedObject var model: RecordingAreaModel
    let onRecord: (VideoFormat) -> Void

    var body: some View {
        VStack(spacing: 10) {
            PanelCard {
                VStack(spacing: 0) {
                    HStack(spacing: 0) {
                        settingsMenu
                            .frame(width: 44, height: 36)
                        PanelDivider(vertical: true)
                        HStack(spacing: 6) {
                            DimensionField(value: Int(model.rect.width)) { model.setSize(width: CGFloat($0)) }
                            Text("×").font(.system(size: 11, weight: .semibold)).foregroundStyle(.secondary)
                            DimensionField(value: Int(model.rect.height)) { model.setSize(height: CGFloat($0)) }
                            presetsMenu
                        }
                        .frame(maxWidth: .infinity)
                        PanelDivider(vertical: true)
                        PanelIconButton(
                            systemImage: model.lockedAspectRatio == nil ? "lock.open" : "lock",
                            isOn: model.lockedAspectRatio != nil,
                            help: model.lockedAspectRatio == nil ? "Lock aspect ratio" : "Unlock aspect ratio"
                        ) {
                            if model.lockedAspectRatio == nil, model.rect.height > 0 {
                                model.lockedAspectRatio = model.rect.width / model.rect.height
                            } else {
                                model.lockedAspectRatio = nil
                            }
                        }
                        .frame(width: 44, height: 36)
                    }
                    PanelDivider(vertical: false)
                    HStack(spacing: 0) {
                        PanelToggle(
                            systemImage: "mic",
                            isOn: $model.configuration.capturesMicrophone,
                            help: Self.supportsMicrophone ? "Record microphone" : "Microphone recording requires macOS 15"
                        )
                        .disabled(!Self.supportsMicrophone)
                        PanelDivider(vertical: true)
                        PanelToggle(systemImage: "speaker.wave.2", isOn: $model.configuration.capturesSystemAudio, help: "Record system audio")
                        PanelDivider(vertical: true)
                        PanelToggle(systemImage: "cursorarrow", isOn: $model.configuration.showsCursor, help: "Show cursor")
                        PanelDivider(vertical: true)
                        PanelToggle(systemImage: "keyboard", isOn: $model.configuration.showsKeystrokes, help: "Show keystrokes")
                    }
                    .frame(height: 40)
                }
            }

            PanelCard {
                VStack(spacing: 0) {
                    RecordButton(title: "Record GIF", systemImage: "photo.stack", shortcut: "⌥↩") { onRecord(.gif) }
                    PanelDivider(vertical: false)
                    RecordButton(title: "Record Video", systemImage: "video.fill", shortcut: "↩") { onRecord(.mp4) }
                }
            }
        }
        .frame(width: 260)
        .environment(\.colorScheme, .dark)
    }

    private var settingsMenu: some View {
        Menu {
            Picker("Frame Rate", selection: $model.configuration.framesPerSecond) {
                ForEach(RecordingConfiguration.supportedFrameRates, id: \.self) { Text("\($0) fps").tag($0) }
            }
            Picker("Keystrokes", selection: $model.configuration.keystrokeFilter) {
                ForEach(KeystrokeFilter.allCases, id: \.self) { Text($0.title).tag($0) }
            }
            Picker("GIF Frame Rate", selection: $model.configuration.gifFramesPerSecond) {
                ForEach(RecordingConfiguration.supportedGIFFrameRates, id: \.self) { Text("\($0) fps").tag($0) }
            }
            Picker("GIF Max Width", selection: $model.configuration.gifMaxPixelWidth) {
                ForEach([640, 960, 1280, 1920], id: \.self) { Text("\($0) px").tag($0) }
            }
        } label: {
            Image(systemName: "slider.horizontal.3")
        }
        .menuStyle(.button)
        .buttonStyle(.borderless)
        .menuIndicator(.hidden)
        .fixedSize()
        .help("Recording settings")
    }

    private var presetsMenu: some View {
        Menu {
            Section("Size") {
                ForEach(SelectionEditing.sizePresets, id: \.width) { size in
                    Button("\(Int(size.width)) × \(Int(size.height))") {
                        model.lockedAspectRatio = nil
                        model.setSize(width: size.width, height: size.height)
                    }
                }
            }
            Section("Aspect Ratio") {
                ForEach(SelectionEditing.aspectRatioPresets, id: \.title) { preset in
                    Button(preset.title) { model.applyAspectRatio(preset.ratio) }
                }
            }
            Divider()
            Button("Full Screen") { model.selectWholeScreen() }
        } label: {
            Image(systemName: "arrow.up.left.and.arrow.down.right")
        }
        .menuStyle(.button)
        .buttonStyle(.borderless)
        .menuIndicator(.hidden)
        .fixedSize()
        .help("Size presets")
    }

    private static var supportsMicrophone: Bool {
        if #available(macOS 15.0, *) { return true }
        return false
    }
}

private struct PanelCard<Content: View>: View {
    @ViewBuilder var content: Content

    var body: some View {
        content
            .background(RoundedRectangle(cornerRadius: 10).fill(Color(white: 0.13).opacity(0.96)))
            .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(Color.white.opacity(0.1)))
            .clipShape(RoundedRectangle(cornerRadius: 10))
            .shadow(color: .black.opacity(0.35), radius: 8, y: 3)
    }
}

private struct PanelDivider: View {
    let vertical: Bool

    var body: some View {
        Rectangle()
            .fill(Color.white.opacity(0.1))
            .frame(width: vertical ? 1 : nil, height: vertical ? nil : 1)
    }
}

private struct PanelIconButton: View {
    let systemImage: String
    var isOn = false
    let help: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .font(.system(size: 13))
                .foregroundStyle(isOn ? Color.accentColor : Color.white.opacity(0.85))
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(help)
    }
}

/// An icon that toggles a setting, with a check mark underneath while on.
private struct PanelToggle: View {
    let systemImage: String
    @Binding var isOn: Bool
    let help: String
    @Environment(\.isEnabled) private var isEnabled

    var body: some View {
        Button { isOn.toggle() } label: {
            VStack(spacing: 2) {
                Image(systemName: systemImage)
                    .font(.system(size: 14))
                Image(systemName: "checkmark")
                    .font(.system(size: 7, weight: .bold))
                    .opacity(isOn ? 1 : 0)
            }
            .foregroundStyle(Color.white.opacity(isEnabled ? (isOn ? 1 : 0.55) : 0.25))
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(help)
    }
}

private struct RecordButton: View {
    let title: String
    let systemImage: String
    let shortcut: String
    let action: () -> Void
    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Image(systemName: systemImage)
                    .font(.system(size: 13))
                    .frame(width: 18)
                Text(title)
                    .font(.system(size: 13, weight: .semibold))
                Spacer()
                Text(shortcut)
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
            }
            .foregroundStyle(.white)
            .padding(.horizontal, 14)
            .frame(height: 40)
            .background(isHovered ? Color.white.opacity(0.08) : Color.clear)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
    }
}

/// Editable width or height in points. Commits on Return or when focus leaves.
private struct DimensionField: View {
    let value: Int
    let onCommit: (Int) -> Void
    @State private var text = ""
    @FocusState private var isFocused: Bool

    var body: some View {
        TextField("", text: $text)
            .textFieldStyle(.plain)
            .multilineTextAlignment(.center)
            .font(.system(size: 12, weight: .medium).monospacedDigit())
            .foregroundStyle(.white)
            .frame(width: 46)
            .padding(.vertical, 3)
            .background(RoundedRectangle(cornerRadius: 5).fill(Color.white.opacity(0.08)))
            .focused($isFocused)
            .onAppear { text = "\(value)" }
            .onChange(of: value) {
                if !isFocused { text = "\(value)" }
            }
            .onChange(of: isFocused) {
                if !isFocused { commit() }
            }
            .onSubmit(commit)
            .help("Size in points")
    }

    private func commit() {
        if let number = Int(text.trimmingCharacters(in: .whitespaces)), number > 0, number != value {
            onCommit(number)
        } else {
            text = "\(value)"
        }
    }
}
