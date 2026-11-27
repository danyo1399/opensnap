import AppKit
import OpenSnapCore
import OpenSnapPlatform

struct PinnedImageActions {
    var copy: @MainActor (CGImage, CGFloat) -> Void
    /// Saves to the output folder and reveals the file.
    var save: @MainActor (CGImage, CGFloat) -> Void
    var annotate: @MainActor (CGImage, CGFloat) -> Void
}

/// Screenshots pinned as always-on-top floating windows ("Capture Area & Pin to the Screen").
///
/// Each pin can be dragged anywhere, resized from its edges or with a trackpad pinch, and made
/// translucent. Right-click for Copy / Save / Annotate / Opacity / Close; Escape or ⌘W closes the
/// focused pin and ⌘C copies it. OpenSnap's own windows are excluded from captures, so pins never
/// end up in later screenshots.
@MainActor
final class PinnedImageController {
    private var panels: [PinnedImagePanel] = []

    /// Called whenever a pin is added or closed.
    var onCountChanged: (@MainActor (Int) -> Void)?

    var count: Int { panels.count }

    /// - Parameter anchor: where the image was captured from (AppKit global coordinates), so an
    ///   area pin appears exactly over the area it shows.
    func pin(image: CGImage, scale: CGFloat, anchor: CGRect?, actions: PinnedImageActions) {
        let pointSize = CGSize(width: CGFloat(image.width) / scale, height: CGFloat(image.height) / scale)
        let screen = anchor.flatMap { rect in NSScreen.screens.first { $0.frame.intersects(rect) } } ?? NSScreen.underMouse
        let visible = screen?.visibleFrame ?? CGRect(x: 0, y: 0, width: 1440, height: 900)
        let frame = ScreenGeometry.pinnedWindowFrame(imagePointSize: pointSize, anchor: anchor, visibleFrame: visible)

        let panel = PinnedImagePanel(image: image, scale: scale, frame: frame)
        panel.onCopy = { actions.copy(image, scale) }
        panel.onSave = { actions.save(image, scale) }
        panel.onAnnotate = { actions.annotate(image, scale) }
        panel.onClose = { [weak self, weak panel] in
            guard let self, let panel else { return }
            panels.removeAll { $0 === panel }
            onCountChanged?(panels.count)
        }
        panels.append(panel)
        panel.makeKeyAndOrderFront(nil)
        onCountChanged?(panels.count)
    }

    func closeAll() {
        panels.forEach { $0.close() }
    }
}

// MARK: - Panel

private final class PinnedImagePanel: NSPanel, NSWindowDelegate {
    var onCopy: (@MainActor () -> Void)?
    var onSave: (@MainActor () -> Void)?
    var onAnnotate: (@MainActor () -> Void)?
    var onClose: (@MainActor () -> Void)?

    private static let minimumSide: CGFloat = 40
    private let imageView: PinnedImageView

    init(image: CGImage, scale: CGFloat, frame: CGRect) {
        imageView = PinnedImageView(image: image)
        super.init(contentRect: frame, styleMask: [.borderless, .resizable, .nonactivatingPanel], backing: .buffered, defer: false)
        level = .floating
        isFloatingPanel = true
        hidesOnDeactivate = false
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        isReleasedWhenClosed = false
        isMovableByWindowBackground = true
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        contentAspectRatio = frame.size
        let aspect = frame.width / max(frame.height, 1)
        minSize = aspect >= 1
            ? NSSize(width: Self.minimumSide * aspect, height: Self.minimumSide)
            : NSSize(width: Self.minimumSide, height: Self.minimumSide / aspect)
        delegate = self

        imageView.frame = CGRect(origin: .zero, size: frame.size)
        imageView.autoresizingMask = [.width, .height]
        imageView.menuProvider = { [weak self] in self?.makeMenu() }
        imageView.onCloseButton = { [weak self] in self?.close() }
        contentView = imageView
    }

    override var canBecomeKey: Bool { true }

    override func keyDown(with event: NSEvent) {
        if event.keyCode == 53 { // Escape
            close()
        } else {
            super.keyDown(with: event)
        }
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        guard flags == .command else { return super.performKeyEquivalent(with: event) }
        switch event.charactersIgnoringModifiers {
        case "c": onCopy?(); return true
        case "s": onSave?(); return true
        case "w": close(); return true
        default: return super.performKeyEquivalent(with: event)
        }
    }

    /// Trackpad pinch resizes around the centre, keeping the aspect ratio.
    override func magnify(with event: NSEvent) {
        let factor = 1 + event.magnification
        var newSize = NSSize(width: frame.width * factor, height: frame.height * factor)
        if newSize.width < minSize.width || newSize.height < minSize.height { newSize = minSize }
        let newFrame = NSRect(x: frame.midX - newSize.width / 2, y: frame.midY - newSize.height / 2, width: newSize.width, height: newSize.height)
        setFrame(newFrame, display: true)
    }

    func windowWillClose(_ notification: Notification) {
        onClose?()
    }

    private func makeMenu() -> NSMenu {
        let menu = NSMenu()
        menu.addItem(ClosureMenuItem("Copy", key: "c") { [weak self] in self?.onCopy?() })
        menu.addItem(ClosureMenuItem("Save", key: "s") { [weak self] in self?.onSave?() })
        menu.addItem(ClosureMenuItem("Annotate") { [weak self] in self?.onAnnotate?() })
        menu.addItem(.separator())

        let opacity = NSMenuItem(title: "Opacity", action: nil, keyEquivalent: "")
        let opacityMenu = NSMenu()
        for percent in [100, 75, 50, 25] {
            let item = ClosureMenuItem("\(percent)%") { [weak self] in self?.alphaValue = CGFloat(percent) / 100 }
            item.state = Int((alphaValue * 100).rounded()) == percent ? .on : .off
            opacityMenu.addItem(item)
        }
        opacity.submenu = opacityMenu
        menu.addItem(opacity)

        menu.addItem(.separator())
        menu.addItem(ClosureMenuItem("Close", key: "w") { [weak self] in self?.close() })
        return menu
    }
}

// MARK: - View

private final class PinnedImageView: NSView {
    var menuProvider: (@MainActor () -> NSMenu?)?
    var onCloseButton: (@MainActor () -> Void)?

    private let closeButton: NSButton

    init(image: CGImage) {
        closeButton = NSButton()
        super.init(frame: .zero)
        wantsLayer = true
        layer?.contents = image
        layer?.contentsGravity = .resize
        layer?.borderColor = NSColor.white.withAlphaComponent(0.5).cgColor
        layer?.borderWidth = 0

        closeButton.image = NSImage(systemSymbolName: "xmark.circle.fill", accessibilityDescription: "Close")
        closeButton.isBordered = false
        closeButton.contentTintColor = .white
        closeButton.symbolConfiguration = .init(pointSize: 16, weight: .semibold)
        closeButton.target = self
        closeButton.action = #selector(closeClicked)
        closeButton.isHidden = true
        closeButton.wantsLayer = true
        closeButton.layer?.shadowOpacity = 0.6
        closeButton.layer?.shadowRadius = 2
        closeButton.layer?.shadowOffset = .zero
        addSubview(closeButton)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    override var isFlipped: Bool { true }
    override var mouseDownCanMoveWindow: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func layout() {
        super.layout()
        closeButton.frame = CGRect(x: 6, y: 6, width: 22, height: 22)
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self))
    }

    override func mouseEntered(with event: NSEvent) { setHovering(true) }
    override func mouseExited(with event: NSEvent) { setHovering(false) }

    override func mouseDown(with event: NSEvent) {
        window?.makeKey()
        window?.performDrag(with: event)
    }

    override func menu(for event: NSEvent) -> NSMenu? {
        menuProvider?()
    }

    private func setHovering(_ hovering: Bool) {
        closeButton.isHidden = !hovering
        layer?.borderWidth = hovering ? 1 : 0
    }

    @objc private func closeClicked() {
        onCloseButton?()
    }
}

/// An `NSMenuItem` that runs a closure; it retains its own target.
private final class ClosureMenuItem: NSMenuItem {
    private let handler: @MainActor () -> Void

    init(_ title: String, key: String = "", handler: @escaping @MainActor () -> Void) {
        self.handler = handler
        super.init(title: title, action: #selector(run), keyEquivalent: key)
        target = self
    }

    @available(*, unavailable)
    required init(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    // AppKit always sends menu actions on the main thread.
    @objc private func run() { MainActor.assumeIsolated { handler() } }
}
