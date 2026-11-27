import AppKit
import OpenSnapCore
import OpenSnapPlatform
import SwiftUI

/// A capture shown in the Quick Access overlay.
struct QuickAccessItem {
    let kind: CaptureKind
    /// Full image for screenshots; a poster frame for videos and GIFs.
    let thumbnail: CGImage?
    let scale: CGFloat
    let fileURL: URL?
}

struct QuickAccessActions {
    var annotate: @MainActor (QuickAccessItem) -> Void
    var copy: @MainActor (QuickAccessItem) -> Void
    /// Saves if needed, then reveals in Finder.
    var save: @MainActor (QuickAccessItem) -> Void
    /// Pins a screenshot as a floating window.
    var pin: @MainActor (QuickAccessItem) -> Void
    /// Opens a video recording in the video editor.
    var editVideo: @MainActor (QuickAccessItem) -> Void
}

/// The floating thumbnail shown in the corner of the screen after each capture.
///
/// TODO (see docs/ROADMAP.md): stack multiple captures, swipe to dismiss.
@MainActor
final class QuickAccessController {
    private var panel: NSPanel?
    private var autoCloseTask: Task<Void, Never>?
    private var screenObserver: ActiveScreenObserver?

    func show(_ item: QuickAccessItem, autoCloseAfter seconds: Double, actions: QuickAccessActions) {
        close()

        let size = NSSize(width: 280, height: 190)
        let panel = NSPanel(
            contentRect: NSRect(origin: .zero, size: size),
            styleMask: [.nonactivatingPanel, .borderless],
            backing: .buffered,
            defer: false
        )
        panel.level = .floating
        panel.isFloatingPanel = true
        panel.hidesOnDeactivate = false
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.isMovableByWindowBackground = true
        panel.isReleasedWhenClosed = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]

        let view = QuickAccessView(
            item: item,
            onAnnotate: { [weak self] in self?.close(); actions.annotate(item) },
            onCopy: { [weak self] in actions.copy(item); self?.close() },
            onSave: { [weak self] in actions.save(item); self?.close() },
            onPin: { [weak self] in self?.close(); actions.pin(item) },
            onEditVideo: { [weak self] in self?.close(); actions.editVideo(item) },
            onClose: { [weak self] in self?.close() },
            onHoverChanged: { [weak self] hovering in
                if hovering { self?.autoCloseTask?.cancel() } else { self?.scheduleAutoClose(seconds) }
            }
        )
        panel.contentView = NSHostingView(rootView: view)

        let initialScreen = NSScreen.underMouse
        position(panel, on: initialScreen)
        panel.orderFrontRegardless()
        self.panel = panel
        screenObserver = ActiveScreenObserver(initialScreen: initialScreen) { [weak self, weak panel] screen in
            guard let self, let panel, self.panel === panel else { return }
            self.position(panel, on: screen)
            panel.orderFrontRegardless()
        }
        scheduleAutoClose(seconds)
    }

    func close() {
        screenObserver?.stop()
        screenObserver = nil
        autoCloseTask?.cancel()
        autoCloseTask = nil
        panel?.orderOut(nil)
        panel = nil
    }

    private func position(_ panel: NSPanel, on screen: NSScreen?) {
        let visible = screen?.visibleFrame ?? .zero
        let origin = ScreenGeometry.quickAccessOrigin(in: visible)
        panel.setFrame(NSRect(origin: origin, size: panel.frame.size), display: true)
    }

    private func scheduleAutoClose(_ seconds: Double) {
        autoCloseTask?.cancel()
        guard seconds > 0 else { return }
        autoCloseTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(seconds))
            guard !Task.isCancelled else { return }
            self?.close()
        }
    }
}

private struct QuickAccessView: View {
    let item: QuickAccessItem
    let onAnnotate: @MainActor () -> Void
    let onCopy: @MainActor () -> Void
    let onSave: @MainActor () -> Void
    let onPin: @MainActor () -> Void
    let onEditVideo: @MainActor () -> Void
    let onClose: @MainActor () -> Void
    let onHoverChanged: @MainActor (Bool) -> Void

    var body: some View {
        ZStack {
            thumbnail
            cornerControls
        }
        .frame(width: 280, height: 190)
        .clipShape(.rect(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(.white.opacity(0.25), lineWidth: 1))
        .onHover(perform: onHoverChanged)
        .onDrag {
            // Drag the file straight into Slack, Mail, a browser upload field, ...
            guard let url = item.fileURL, let provider = NSItemProvider(contentsOf: url) else { return NSItemProvider() }
            return provider
        }
    }

    @ViewBuilder
    private var thumbnail: some View {
        if let image = item.thumbnail {
            Image(decorative: image, scale: item.scale)
                .resizable()
                .aspectRatio(contentMode: .fill)
                .frame(width: 280, height: 190)
                .background(.black)
        } else {
            Rectangle().fill(.black.opacity(0.8))
                .overlay(Image(systemName: "film").font(.largeTitle).foregroundStyle(.white))
        }
    }

    /// Compact icon buttons tucked into the corners so the preview image stays unobstructed.
    private var cornerControls: some View {
        VStack {
            HStack(alignment: .top) {
                QuickAccessIconButton(systemImage: "xmark", help: "Close", iconSize: 11, weight: .bold, action: onClose)
                Spacer()
                if item.kind == .screenshot {
                    QuickAccessIconButton(systemImage: "pin", help: "Pin to Screen", action: onPin)
                } else {
                    Text(item.kind.displayName)
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(Color.black.opacity(0.62), in: .capsule)
                        .overlay(Capsule().strokeBorder(.white.opacity(0.2), lineWidth: 0.75))
                        .shadow(color: .black.opacity(0.3), radius: 3, y: 1)
                }
            }
            Spacer()
            HStack(spacing: 6) {
                Spacer()
                if item.kind == .screenshot {
                    QuickAccessIconButton(systemImage: "pencil", help: "Annotate", action: onAnnotate)
                }
                if item.kind == .video, item.fileURL != nil {
                    QuickAccessIconButton(systemImage: "scissors", help: "Edit Video", action: onEditVideo)
                }
                QuickAccessIconButton(systemImage: "doc.on.doc", help: "Copy", action: onCopy)
                QuickAccessIconButton(
                    systemImage: item.fileURL == nil ? "square.and.arrow.down" : "folder",
                    help: item.fileURL == nil ? "Save" : "Show in Finder",
                    action: onSave
                )
            }
        }
        .padding(8)
    }
}

private struct QuickAccessIconButton: View {
    let systemImage: String
    let help: String
    var iconSize: CGFloat = 12
    var weight: Font.Weight = .semibold
    let action: @MainActor () -> Void

    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .font(.system(size: iconSize, weight: weight))
                .foregroundStyle(.white)
                .frame(width: 26, height: 26)
                .background(Color.black.opacity(isHovered ? 0.85 : 0.62), in: .circle)
                .overlay(Circle().strokeBorder(.white.opacity(isHovered ? 0.45 : 0.2), lineWidth: 0.75))
                .shadow(color: .black.opacity(0.3), radius: 3, y: 1)
                .scaleEffect(isHovered ? 1.06 : 1.0)
                .contentShape(.circle)
        }
        .buttonStyle(.plain)
        .help(help)
        .accessibilityLabel(help)
        .onHover { hovering in
            withAnimation(.easeInOut(duration: 0.1)) { isHovered = hovering }
        }
    }
}
