import AppKit

/// Outlines the selected area and counts down before a self-timer capture.
///
/// The outline ignores the mouse, so the user can open menus or hover over things inside the area
/// during the countdown. Escape (while OpenSnap is frontmost) or pressing the Self-Timer shortcut
/// again cancels. OpenSnap's windows are excluded from captures, so the outline never appears in
/// the screenshot.
@MainActor
final class SelfTimerCountdown {
    private var panel: CountdownPanel?
    private var task: Task<Bool, Never>?

    /// Counts down `seconds` around `rect` (AppKit global coordinates).
    /// Returns `true` when the countdown finished, `false` if it was cancelled.
    func run(seconds: Int, around rect: CGRect) async -> Bool {
        let panel = CountdownPanel(selection: rect)
        panel.onCancel = { [weak self] in self?.cancel() }
        panel.orderFrontRegardless()
        panel.makeKey()
        self.panel = panel

        let task = Task { @MainActor [weak panel] () -> Bool in
            for remaining in stride(from: seconds, through: 1, by: -1) {
                panel?.show(remaining)
                do {
                    try await Task.sleep(for: .seconds(1))
                } catch {
                    return false
                }
            }
            return true
        }
        self.task = task
        let finished = await task.value

        panel.orderOut(nil)
        self.panel = nil
        self.task = nil
        return finished
    }

    func cancel() {
        task?.cancel()
    }
}

private final class CountdownPanel: NSPanel {
    var onCancel: (@MainActor () -> Void)?

    private static let badgeSide: CGFloat = 96
    private let label = NSTextField(labelWithString: "")

    init(selection: CGRect) {
        let badgeSide = Self.badgeSide
        // Big enough for the badge even when the selection is tiny.
        let frame = selection.insetBy(
            dx: min(-2, (selection.width - badgeSide) / 2),
            dy: min(-2, (selection.height - badgeSide) / 2)
        )
        super.init(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        level = .statusBar
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        ignoresMouseEvents = true
        isReleasedWhenClosed = false
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]

        let content = NSView(frame: CGRect(origin: .zero, size: frame.size))
        content.wantsLayer = true

        let outline = CAShapeLayer()
        let outlineRect = CGRect(x: selection.minX - frame.minX, y: selection.minY - frame.minY, width: selection.width, height: selection.height)
            .insetBy(dx: -1, dy: -1)
        outline.path = CGPath(rect: outlineRect, transform: nil)
        outline.fillColor = nil
        outline.strokeColor = NSColor.white.cgColor
        outline.lineWidth = 1.5
        outline.lineDashPattern = [6, 4]
        outline.shadowColor = NSColor.black.cgColor
        outline.shadowOpacity = 0.8
        outline.shadowRadius = 1
        outline.shadowOffset = .zero
        content.layer?.addSublayer(outline)

        let badge = NSView(frame: CGRect(
            x: (frame.width - badgeSide) / 2,
            y: (frame.height - badgeSide) / 2,
            width: badgeSide,
            height: badgeSide
        ))
        badge.wantsLayer = true
        badge.layer?.backgroundColor = NSColor.black.withAlphaComponent(0.65).cgColor
        badge.layer?.cornerRadius = badgeSide / 2
        content.addSubview(badge)

        label.font = .monospacedDigitSystemFont(ofSize: 48, weight: .semibold)
        label.textColor = .white
        label.alignment = .center
        label.frame = badge.bounds.insetBy(dx: 0, dy: (badgeSide - 58) / 2)
        badge.addSubview(label)

        contentView = content
    }

    override var canBecomeKey: Bool { true }

    func show(_ remaining: Int) {
        label.stringValue = "\(remaining)"
    }

    override func keyDown(with event: NSEvent) {
        if event.keyCode == 53 { // Escape
            onCancel?()
        } else {
            super.keyDown(with: event)
        }
    }
}
