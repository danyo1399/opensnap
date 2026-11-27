import AppKit
import OpenSnapCore
import SwiftUI

/// On-screen chrome while recording: a frame around the recorded area (everything else dimmed) and
/// a floating control bar with the timer / stop, pause / resume, restart and discard.
///
/// Both windows belong to OpenSnap, which `ScreenRecorder` excludes from the capture, so neither
/// shows up in the video. The frame window ignores the mouse, so the recorded area stays usable.
@MainActor
public final class RecordingHUD {
    public struct Actions {
        public var stop: @MainActor () -> Void
        public var togglePause: @MainActor () -> Void
        public var restart: @MainActor () -> Void
        public var discard: @MainActor () -> Void

        public init(
            stop: @escaping @MainActor () -> Void,
            togglePause: @escaping @MainActor () -> Void,
            restart: @escaping @MainActor () -> Void,
            discard: @escaping @MainActor () -> Void
        ) {
            self.stop = stop
            self.togglePause = togglePause
            self.restart = restart
            self.discard = discard
        }
    }

    private let area: CGRect?
    private let screenFrame: CGRect
    private let actions: Actions
    private let model = RecordingHUDModel()
    private var frameWindow: NSWindow?
    private var controlsPanel: NSPanel?

    /// - Parameters:
    ///   - area: The recorded area in AppKit global coordinates, or `nil` for the whole display.
    ///   - screenFrame: The AppKit frame of the recorded display.
    public init(area: CGRect?, screenFrame: CGRect, actions: Actions) {
        self.area = area
        self.screenFrame = screenFrame
        self.actions = actions
    }

    public func show() {
        model.reset()

        if let area {
            let window = Self.makeFrameWindow(screenFrame: screenFrame)
            window.contentView = RecordingFrameView(
                frame: CGRect(origin: .zero, size: screenFrame.size),
                area: ScreenGeometry.displayLocalRect(area, screenFrame: screenFrame)
            )
            window.orderFrontRegardless()
            frameWindow = window
        }

        let hosting = FirstMouseHostingView(rootView: RecordingControlsView(model: model, actions: actions))
        let size = hosting.fittingSize
        let screenBounds = CGRect(origin: .zero, size: screenFrame.size)
        let localArea = area.map { ScreenGeometry.displayLocalRect($0, screenFrame: screenFrame) } ?? screenBounds
        let local = SelectionEditing.panelFrame(size: size, for: localArea, within: screenBounds, placement: .outside)
        let panel = Self.makeControlsPanel(
            frame: ScreenGeometry.globalRect(fromDisplayLocal: local, screenFrame: screenFrame)
        )
        panel.contentView = hosting
        panel.orderFrontRegardless()
        controlsPanel = panel
    }

    public func close() {
        frameWindow?.orderOut(nil)
        frameWindow = nil
        controlsPanel?.orderOut(nil)
        controlsPanel = nil
    }

    public func setPaused(_ paused: Bool) {
        model.setPaused(paused)
    }

    /// Restarts the timer (after the recording was restarted).
    public func resetTimer() {
        model.reset()
    }

    // MARK: Windows

    private static func makeFrameWindow(screenFrame: CGRect) -> NSWindow {
        let window = NSWindow(contentRect: screenFrame, styleMask: .borderless, backing: .buffered, defer: false)
        window.setFrame(screenFrame, display: false)
        window.level = .statusBar
        window.isOpaque = false
        window.backgroundColor = .clear
        window.hasShadow = false
        window.ignoresMouseEvents = true
        window.isReleasedWhenClosed = false
        window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        return window
    }

    private static func makeControlsPanel(frame: CGRect) -> NSPanel {
        let panel = NSPanel(
            contentRect: frame,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.level = NSWindow.Level(rawValue: NSWindow.Level.statusBar.rawValue + 1)
        panel.isFloatingPanel = true
        panel.becomesKeyOnlyIfNeeded = true
        panel.hidesOnDeactivate = false
        panel.isMovableByWindowBackground = true
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false // the SwiftUI card draws its own
        panel.isReleasedWhenClosed = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        return panel
    }
}

// MARK: - Model

@MainActor
final class RecordingHUDModel: ObservableObject {
    @Published private(set) var isPaused = false
    private var startTime = Date().timeIntervalSinceReferenceDate
    private var timeline = PauseTimeline()

    func reset() {
        startTime = Date().timeIntervalSinceReferenceDate
        timeline = PauseTimeline()
        isPaused = false
    }

    func setPaused(_ paused: Bool) {
        let now = Date().timeIntervalSinceReferenceDate
        if paused { timeline.pause(at: now) } else { timeline.resume(at: now) }
        isPaused = timeline.isPaused
    }

    func elapsedText(at date: Date) -> String {
        PauseTimeline.formatted(timeline.elapsed(since: startTime, at: date.timeIntervalSinceReferenceDate))
    }
}

// MARK: - Frame

private final class RecordingFrameView: NSView {
    /// Recorded area, display-local, top-left origin.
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

        // Drawn just outside the area so it never overlaps recorded pixels.
        NSColor.white.withAlphaComponent(0.6).setStroke()
        let border = NSBezierPath(rect: area.insetBy(dx: -1, dy: -1))
        border.lineWidth = 1
        border.stroke()
    }
}

// MARK: - Controls

private final class FirstMouseHostingView<Content: View>: NSHostingView<Content> {
    // The panel never becomes key, so let the first click hit the buttons.
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

private struct RecordingControlsView: View {
    @ObservedObject var model: RecordingHUDModel
    let actions: RecordingHUD.Actions

    var body: some View {
        HStack(spacing: 0) {
            Button { actions.stop() } label: {
                HStack(spacing: 6) {
                    Image(systemName: "stop.circle")
                        .font(.system(size: 15))
                    TimelineView(.periodic(from: .now, by: 0.5)) { context in
                        Text(model.elapsedText(at: context.date))
                            .font(.system(size: 12, weight: .semibold).monospacedDigit())
                    }
                }
                .foregroundStyle(Color(red: 1, green: 0.27, blue: 0.27))
                .padding(.horizontal, 12)
                .frame(maxHeight: .infinity)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("Stop and save")

            divider
            controlButton(model.isPaused ? "play.circle" : "pause.circle", help: model.isPaused ? "Resume" : "Pause", action: actions.togglePause)
            divider
            controlButton("arrow.counterclockwise", help: "Restart", action: actions.restart)
            divider
            controlButton("trash", help: "Discard recording", action: actions.discard)
        }
        .frame(height: 40)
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

    private func controlButton(_ systemImage: String, help: String, action: @escaping @MainActor () -> Void) -> some View {
        Button { action() } label: {
            Image(systemName: systemImage)
                .font(.system(size: 14))
                .foregroundStyle(.white)
                .frame(width: 42)
                .frame(maxHeight: .infinity)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(help)
    }
}
