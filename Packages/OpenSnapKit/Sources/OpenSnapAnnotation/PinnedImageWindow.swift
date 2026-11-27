import AppKit
import OpenSnapPlatform
import SwiftUI

/// An image pinned to the screen: a borderless window that floats above other apps on every
/// Space. Drag it to move, resize from its edges, right-click for Copy, opacity and Close.
@MainActor
public final class PinnedImageWindow: NSObject, NSWindowDelegate {
    /// Open pins, kept alive until closed.
    private static var open: [PinnedImageWindow] = []

    private let panel: PinPanel

    /// Pins `image` near the centre of the screen under the mouse, at its point size (capped to
    /// half the screen).
    @discardableResult
    public static func pin(_ image: CGImage, scale: CGFloat) -> PinnedImageWindow {
        let pin = PinnedImageWindow(image: image, scale: scale)
        open.append(pin)
        pin.panel.makeKeyAndOrderFront(nil)
        return pin
    }

    private init(image: CGImage, scale: CGFloat) {
        let pointSize = NSSize(width: CGFloat(image.width) / max(scale, 1), height: CGFloat(image.height) / max(scale, 1))
        let screen = NSScreen.screens.first { $0.frame.contains(NSEvent.mouseLocation) } ?? NSScreen.main
        let visible = screen?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        let fit = min(1, visible.width * 0.5 / pointSize.width, visible.height * 0.5 / pointSize.height)
        let size = NSSize(width: max(pointSize.width * fit, 60), height: max(pointSize.height * fit, 40))
        let frame = NSRect(x: visible.midX - size.width / 2, y: visible.midY - size.height / 2, width: size.width, height: size.height)

        panel = PinPanel(contentRect: frame, styleMask: [.borderless, .resizable], backing: .buffered, defer: false)
        super.init()

        panel.level = .floating
        panel.isFloatingPanel = true
        panel.hidesOnDeactivate = false
        panel.isMovableByWindowBackground = true
        panel.hasShadow = true
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.isReleasedWhenClosed = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.contentAspectRatio = size
        panel.minSize = NSSize(width: 60, height: 40)
        panel.delegate = self

        let view = PinnedImageView(
            image: image,
            scale: scale,
            onCopy: { Pasteboard.copy(image: image, scale: scale) },
            onOpacity: { [weak self] value in self?.panel.alphaValue = value },
            onClose: { [weak self] in self?.panel.close() }
        )
        panel.contentView = NSHostingView(rootView: view)
    }

    public func windowWillClose(_ notification: Notification) {
        Self.open.removeAll { $0 === self }
    }
}

/// Borderless panels can't become key by default; this one can, so Esc and the context menu work.
private final class PinPanel: NSPanel {
    override var canBecomeKey: Bool { true }
}

private struct PinnedImageView: View {
    let image: CGImage
    let scale: CGFloat
    let onCopy: () -> Void
    let onOpacity: (CGFloat) -> Void
    let onClose: () -> Void

    @State private var isHovering = false

    var body: some View {
        Image(decorative: image, scale: scale)
            .resizable()
            .aspectRatio(contentMode: .fit)
            .overlay(RoundedRectangle(cornerRadius: 2).strokeBorder(.white.opacity(isHovering ? 0.5 : 0.15), lineWidth: 1))
            .overlay(alignment: .topLeading) {
                if isHovering {
                    Button(action: onClose) {
                        Image(systemName: "xmark.circle.fill")
                            .font(.title2)
                            .symbolRenderingMode(.palette)
                            .foregroundStyle(.white, .black.opacity(0.6))
                    }
                    .buttonStyle(.plain)
                    .padding(6)
                    .help("Close (Esc)")
                }
            }
            .onHover { isHovering = $0 }
            .contextMenu {
                Button("Copy", action: onCopy)
                Menu("Opacity") {
                    ForEach([1.0, 0.75, 0.5, 0.25], id: \.self) { value in
                        Button("\(Int(value * 100))%") { onOpacity(value) }
                    }
                }
                Divider()
                Button("Close", action: onClose)
            }
            .onExitCommand(perform: onClose)
    }
}
