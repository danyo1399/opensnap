import AppKit
import OpenSnapCore
import SwiftUI

/// On-screen chrome during a scrolling capture: a frame around the area (everything else
/// dimmed), a control bar (auto-scroll, status, cancel, done) and a live preview of the stitched
/// image beside the area.
///
/// All of it belongs to OpenSnap, which the capture excludes. The frame and the preview ignore
/// the mouse, so the area underneath stays scrollable.
@MainActor
final class ScrollingCaptureHUD {
    struct Actions {
        var toggleAutoScroll: @MainActor () -> Void
        var done: @MainActor () -> Void
        var cancel: @MainActor () -> Void
    }

    private let selection: ScreenSelection
    private let previewWidth: CGFloat
    private let actions: Actions
    private let model = ScrollingCaptureHUDModel()
    private var frameWindow: NSWindow?
    private var controlsPanel: NSPanel?
    private var previewPanel: NSPanel?
    private var previewView: NSView?
    private var warningReset: DispatchWorkItem?

    init(selection: ScreenSelection, previewWidth: CGFloat, actions: Actions) {
        self.selection = selection
        self.previewWidth = previewWidth
        self.actions = actions
    }

    private var screenBounds: CGRect { CGRect(origin: .zero, size: selection.screenFrame.size) }
    private var localArea: CGRect { selection.displayLocalRect }

    /// Tallest the preview gets, in points: the area's height, within the screen.
    var maximumPreviewHeight: CGFloat {
        max(80, min(localArea.height, screenBounds.height - 16))
    }

    func show() {
        let window = Self.makeWindow(frame: selection.screenFrame, level: .statusBar)
        window.contentView = ScrollingFrameView(frame: screenBounds, area: localArea)
        window.orderFrontRegardless()
        frameWindow = window

        let hosting = FirstClickHostingView(rootView: ScrollingControlsView(model: model, actions: actions))
        let size = hosting.fittingSize
        let local = SelectionEditing.panelFrame(size: size, for: localArea, within: screenBounds, placement: .outside)
        let controls = Self.makePanel(frame: ScreenGeometry.globalRect(fromDisplayLocal: local, screenFrame: selection.screenFrame))
        controls.contentView = hosting
        controls.orderFrontRegardless()
        controlsPanel = controls
    }

    func close() {
        warningReset?.cancel()
        for window in [frameWindow, controlsPanel, previewPanel] { window?.orderOut(nil) }
        frameWindow = nil
        controlsPanel = nil
        previewPanel = nil
        previewView = nil
    }

    // MARK: State

    func setHeight(pixels: Int) {
        if model.heightInPixels != pixels { model.heightInPixels = pixels }
    }

    func setAutoScrolling(_ autoScrolling: Bool) {
        if model.isAutoScrolling != autoScrolling { model.isAutoScrolling = autoScrolling }
    }

    func clearHint() {
        if model.hint != nil { model.hint = nil }
    }

    func showWarning(_ text: String, duration: TimeInterval = 2) {
        model.warning = text
        warningReset?.cancel()
        let reset = DispatchWorkItem { [weak self] in
            MainActor.assumeIsolated { self?.model.warning = nil }
        }
        warningReset = reset
        DispatchQueue.main.asyncAfter(deadline: .now() + duration, execute: reset)
    }

    /// Shows the stitched image so far, scaled to fit beside the area.
    func setPreview(_ image: CGImage, scale: CGFloat) {
        let pointSize = CGSize(width: CGFloat(image.width) / scale, height: CGFloat(image.height) / scale)
        let fitted = ScreenGeometry.aspectFitSize(pointSize, within: CGSize(width: previewWidth, height: maximumPreviewHeight))
        let local = SelectionEditing.sidePanelFrame(size: fitted, beside: localArea, within: screenBounds)
        let frame = ScreenGeometry.globalRect(fromDisplayLocal: local, screenFrame: selection.screenFrame)

        if previewPanel == nil {
            let panel = Self.makePanel(frame: frame)
            panel.ignoresMouseEvents = true
            let view = NSView(frame: CGRect(origin: .zero, size: frame.size))
            view.wantsLayer = true
            view.autoresizingMask = [.width, .height]
            view.layer?.contentsGravity = .resize
            view.layer?.magnificationFilter = .linear
            view.layer?.cornerRadius = 4
            view.layer?.masksToBounds = true
            view.layer?.borderWidth = 1
            view.layer?.borderColor = NSColor.white.withAlphaComponent(0.5).cgColor
            view.layer?.backgroundColor = NSColor.black.cgColor
            panel.contentView = view
            panel.orderFrontRegardless()
            previewPanel = panel
            previewView = view
        }
        previewPanel?.setFrame(frame, display: true)
        previewView?.layer?.contents = image
    }

    // MARK: Windows

    private static func makeWindow(frame: CGRect, level: NSWindow.Level) -> NSWindow {
        let window = NSWindow(contentRect: frame, styleMask: .borderless, backing: .buffered, defer: false)
        window.setFrame(frame, display: false)
        window.level = level
        window.isOpaque = false
        window.backgroundColor = .clear
        window.hasShadow = false
        window.ignoresMouseEvents = true
        window.isReleasedWhenClosed = false
        window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        return window
    }

    private static func makePanel(frame: CGRect) -> NSPanel {
        let panel = NSPanel(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.level = NSWindow.Level(rawValue: NSWindow.Level.statusBar.rawValue + 1)
        panel.isFloatingPanel = true
        panel.becomesKeyOnlyIfNeeded = true
        panel.hidesOnDeactivate = false
        panel.isMovableByWindowBackground = true
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.isReleasedWhenClosed = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        return panel
    }
}

// MARK: - Model

@MainActor
final class ScrollingCaptureHUDModel: ObservableObject {
    @Published var heightInPixels = 0
    @Published var isAutoScrolling = false
    @Published var hint: String? = "Scroll inside the area, or auto-scroll"
    @Published var warning: String?

    var status: String {
        if let warning { return warning }
        if let hint { return hint }
        return "\(heightInPixels.formatted()) px tall"
    }
}

// MARK: - Frame

private final class ScrollingFrameView: NSView {
    /// The captured area, display-local, top-left origin.
    private let area: CGRect

    init(frame: CGRect, area: CGRect) {
        self.area = area
        super.init(frame: frame)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    override var isFlipped: Bool { true }

    override func draw(_ dirtyRect: NSRect) {
        NSColor.black.withAlphaComponent(0.35).setFill()
        bounds.fill()
        NSColor.clear.setFill()
        area.fill(using: .copy)

        // Just outside the area, so it never covers captured pixels.
        NSColor.white.withAlphaComponent(0.6).setStroke()
        let border = NSBezierPath(rect: area.insetBy(dx: -1, dy: -1))
        border.lineWidth = 1
        border.stroke()
    }
}

// MARK: - Controls

private final class FirstClickHostingView<Content: View>: NSHostingView<Content> {
    // The panel never becomes key, so let the first click hit the buttons.
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

private struct ScrollingControlsView: View {
    @ObservedObject var model: ScrollingCaptureHUDModel
    let actions: ScrollingCaptureHUD.Actions

    var body: some View {
        HStack(spacing: 0) {
            Button { actions.toggleAutoScroll() } label: {
                Label(model.isAutoScrolling ? "Stop" : "Auto-scroll",
                      systemImage: model.isAutoScrolling ? "stop.circle" : "arrow.down.circle")
                    .font(.system(size: 12, weight: .medium))
                    .padding(.horizontal, 12)
                    .frame(maxHeight: .infinity)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(model.isAutoScrolling ? "Stop scrolling" : "Scroll the area automatically to the end")

            divider
            Text(model.status)
                .font(.system(size: 12).monospacedDigit())
                .foregroundStyle(model.warning == nil ? Color.white.opacity(0.8) : Color.yellow)
                .lineLimit(1)
                .truncationMode(.tail)
                .frame(width: 250)
                .padding(.horizontal, 8)
            divider

            Button { actions.cancel() } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 13))
                    .frame(width: 40)
                    .frame(maxHeight: .infinity)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("Cancel (Esc)")

            divider
            Button { actions.done() } label: {
                Text("Done")
                    .font(.system(size: 12, weight: .semibold))
                    .padding(.horizontal, 14)
                    .frame(maxHeight: .infinity)
                    .background(Color.accentColor)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("Finish the capture (↩)")
        }
        .foregroundStyle(.white)
        .frame(height: 36)
        .background(RoundedRectangle(cornerRadius: 10).fill(Color(white: 0.13).opacity(0.96)))
        .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(Color.white.opacity(0.1)))
        .clipShape(RoundedRectangle(cornerRadius: 10))
        .padding(10) // room for the shadow inside the panel
        .shadow(color: .black.opacity(0.35), radius: 8, y: 3)
        .fixedSize()
        .environment(\.colorScheme, .dark)
    }

    private var divider: some View {
        Rectangle().fill(Color.white.opacity(0.1)).frame(width: 1)
    }
}
