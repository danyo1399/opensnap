import AppKit
import CoreMedia
import CoreVideo
import OpenSnapCore
import OpenSnapPlatform
import ScreenCaptureKit

/// Scrolling capture: captures a fixed screen area while its content scrolls and stitches the
/// frames into one tall image (see `ScrollStitcher`).
///
/// 1. The area streams through ScreenCaptureKit at up to 30 fps. OpenSnap's own windows are
///    excluded, so the frame, controls and preview never end up in the image.
/// 2. The user scrolls inside the area, or clicks Auto-scroll, which posts scroll-wheel events
///    into it (needs Accessibility permission) and stops at the end of the content.
/// 3. A preview beside the area shows the image as it grows. Done (↩) returns it; Cancel (Esc)
///    returns `nil`. The keys only work while another app is active if Accessibility is allowed.
@MainActor
public final class ScrollingCapture {
    /// Images taller than this many bytes are cut off (the image is kept in memory uncompressed).
    private static let memoryBudget = 600_000_000
    private static let maximumHeight = 60_000
    private static let previewWidth: CGFloat = 150

    private let selection: ScreenSelection
    private let excludedBundleIdentifiers: Set<String>
    private var processor: ScrollFrameProcessor?
    private var hud: ScrollingCaptureHUD?
    private var continuation: CheckedContinuation<Bool, Never>?
    private var scale: CGFloat = 1

    private var autoScroll: AutoScroll?
    private var autoScrollTimer: Timer?
    private var previewTimer: Timer?
    private var keyMonitors: [Any] = []
    private var mouseMonitor: Any?
    /// Frames in a row that couldn't be lined up. A single one is often just an animation.
    private var lostFrames = 0

    /// - Parameter selection: The area to capture.
    public init(
        selection: ScreenSelection,
        excludedBundleIdentifiers: Set<String> = Set([Bundle.main.bundleIdentifier].compactMap { $0 })
    ) {
        self.selection = selection
        self.excludedBundleIdentifiers = excludedBundleIdentifiers
    }

    /// Runs the capture until the user finishes or cancels. Returns `nil` if cancelled.
    public func run() async throws -> CapturedImage? {
        let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
        guard let display = content.displays.first(where: { $0.displayID == selection.displayID }) else {
            throw CaptureError.displayNotFound
        }
        let excludedApps = content.applications.filter { excludedBundleIdentifiers.contains($0.bundleIdentifier) }
        let filter = SCContentFilter(display: display, excludingApplications: excludedApps, exceptingWindows: [])
        scale = CGFloat(filter.pointPixelScale)

        let region = selection.displayLocalRect
        let width = Int((region.width * scale).rounded())
        let height = Int((region.height * scale).rounded())
        guard width >= 1, height >= 1 else { throw CaptureError.emptySelection }

        let streamConfiguration = SCStreamConfiguration()
        streamConfiguration.sourceRect = region
        streamConfiguration.width = width
        streamConfiguration.height = height
        streamConfiguration.minimumFrameInterval = CMTime(value: 1, timescale: 30)
        streamConfiguration.showsCursor = false
        streamConfiguration.pixelFormat = kCVPixelFormatType_32BGRA
        streamConfiguration.colorSpaceName = CGColorSpace.sRGB
        streamConfiguration.captureResolution = .best
        streamConfiguration.queueDepth = 4

        var stitching = ScrollStitcher.Configuration()
        stitching.maximumHeight = max(height, min(Self.maximumHeight, Self.memoryBudget / (width * PixelImage.bytesPerPixel)))

        let hud = ScrollingCaptureHUD(selection: selection, previewWidth: Self.previewWidth, actions: ScrollingCaptureHUD.Actions(
            toggleAutoScroll: { [weak self] in self?.toggleAutoScroll() },
            done: { [weak self] in self?.finish(keepingImage: true) },
            cancel: { [weak self] in self?.finish(keepingImage: false) }
        ))
        let previewPixels = (
            width: Int((Self.previewWidth * scale).rounded()),
            height: Int((hud.maximumPreviewHeight * scale).rounded())
        )
        let processor = ScrollFrameProcessor(configuration: stitching, previewPixelSize: previewPixels)
        processor.onUpdate = { [weak self] update in
            Task { @MainActor in self?.handle(update) }
        }
        processor.onStreamStopped = { [weak self] _ in
            // The display went away or capture was revoked: keep what was captured.
            Task { @MainActor in self?.finish(keepingImage: true) }
        }

        let stream = SCStream(filter: filter, configuration: streamConfiguration, delegate: processor)
        try stream.addStreamOutput(processor, type: .screen, sampleHandlerQueue: processor.queue)
        try await stream.startCapture()
        self.processor = processor
        self.hud = hud

        hud.show()
        installMonitors()
        previewTimer = Timer.scheduledTimer(withTimeInterval: 0.25, repeats: true) { [weak processor] _ in
            processor?.flushPreview()
        }
        // Give keyboard focus back to the app being captured, so its own scroll keys work too.
        NSApp.deactivate()

        let keepsImage = await withCheckedContinuation { continuation in
            self.continuation = continuation
        }

        tearDown()
        try? await stream.stopCapture()
        guard keepsImage, let image = processor.finish(), let cgImage = image.makeCGImage() else { return nil }
        return CapturedImage(image: cgImage, scale: scale)
    }

    private func finish(keepingImage: Bool) {
        guard let continuation else { return }
        self.continuation = nil
        continuation.resume(returning: keepingImage)
    }

    private func tearDown() {
        stopAutoScroll()
        previewTimer?.invalidate()
        previewTimer = nil
        keyMonitors.forEach(NSEvent.removeMonitor)
        keyMonitors = []
        hud?.close()
        hud = nil
    }

    // MARK: Updates

    private func handle(_ update: ScrollFrameProcessor.Update) {
        guard continuation != nil, let hud else { return }
        if let preview = update.preview {
            hud.setPreview(preview, scale: scale)
        }
        hud.setHeight(pixels: update.height)

        lostFrames = update.result == .lost ? lostFrames + 1 : 0
        switch update.result {
        case .scrolled:
            hud.clearHint()
        case .lost where lostFrames == 3:
            hud.showWarning(autoScroll == nil ? "Scroll slower to keep up" : "Lost track of the content")
        case .lost:
            break
        case .limitReached:
            hud.showWarning("Maximum height reached")
        case .started, .unchanged, .sizeMismatch:
            break
        }

        if var auto = autoScroll {
            auto.record(update.result, at: Self.now)
            autoScroll = auto
        }
    }

    // MARK: Auto-scroll

    private func toggleAutoScroll() {
        if autoScroll == nil {
            startAutoScroll()
        } else {
            stopAutoScroll()
        }
    }

    private func startAutoScroll() {
        guard Permissions.hasAccessibilityAccess else {
            Permissions.requestAccessibilityAccess()
            hud?.showWarning("Allow OpenSnap in Accessibility settings to auto-scroll", duration: 4)
            return
        }
        // Scroll events go to whatever is under the pointer, so park it in the middle of the area.
        let center = CGPoint(x: selection.globalRect.midX, y: selection.globalRect.midY)
        let quartzCenter = CGPoint(x: center.x, y: NSScreen.primaryScreenHeight - center.y)
        CGWarpMouseCursorPosition(quartzCenter)
        CGAssociateMouseAndMouseCursorPosition(1)

        autoScroll = AutoScroll(startedAt: Self.now)
        hud?.setAutoScrolling(true)
        hud?.clearHint()

        let viewportHeight = Double(selection.globalRect.height)
        autoScrollTimer = Timer.scheduledTimer(withTimeInterval: AutoScroll.tickInterval, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.autoScrollTick(at: quartzCenter, viewportHeight: viewportHeight) }
        }

        // Moving the mouse away or clicking hands control back to the user.
        mouseMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.mouseMoved, .leftMouseDown, .rightMouseDown]) { [weak self] event in
            MainActor.assumeIsolated {
                let location = NSEvent.mouseLocation
                if event.type != .mouseMoved || hypot(location.x - center.x, location.y - center.y) > 30 {
                    self?.stopAutoScroll()
                }
            }
        }
    }

    private func stopAutoScroll() {
        autoScrollTimer?.invalidate()
        autoScrollTimer = nil
        if let mouseMonitor { NSEvent.removeMonitor(mouseMonitor) }
        mouseMonitor = nil
        autoScroll = nil
        hud?.setAutoScrolling(false)
    }

    private func autoScrollTick(at point: CGPoint, viewportHeight: Double) {
        guard let auto = autoScroll else { return }
        if auto.isFinished(at: Self.now) {
            stopAutoScroll()
            if auto.hasMovedDown {
                finish(keepingImage: true)
            } else {
                hud?.showWarning("This app doesn't respond to auto-scroll; scroll it yourself", duration: 4)
            }
            return
        }
        let delta = Int32(auto.wheelDelta(forViewportHeight: viewportHeight))
        guard let event = CGEvent(
            scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 1, wheel1: delta, wheel2: 0, wheel3: 0
        ) else { return }
        event.location = point
        event.post(tap: .cghidEventTap)
    }

    // MARK: Keyboard

    private func installMonitors() {
        // Global key events need Accessibility permission; without it only the buttons work.
        let handler: (NSEvent) -> Bool = { [weak self] event in
            MainActor.assumeIsolated {
                switch event.keyCode {
                case 53: // Escape
                    self?.finish(keepingImage: false)
                    return true
                case 36, 76: // Return, keypad Enter
                    self?.finish(keepingImage: true)
                    return true
                default:
                    return false
                }
            }
        }
        if let global = NSEvent.addGlobalMonitorForEvents(matching: .keyDown, handler: { _ = handler($0) }) {
            keyMonitors.append(global)
        }
        if let local = NSEvent.addLocalMonitorForEvents(matching: .keyDown, handler: { handler($0) ? nil : $0 }) {
            keyMonitors.append(local)
        }
    }

    private static var now: TimeInterval { ProcessInfo.processInfo.systemUptime }
}

// MARK: - Frame processing

/// Receives ScreenCaptureKit frames and feeds them to a `ScrollStitcher`. The stitcher is only
/// touched on `queue`, which is also the queue ScreenCaptureKit delivers frames on.
final class ScrollFrameProcessor: NSObject, SCStreamOutput, SCStreamDelegate, @unchecked Sendable {
    struct Update {
        let result: ScrollFrameResult
        /// Height of the stitched image, in pixels.
        let height: Int
        let preview: CGImage?
    }

    let queue = DispatchQueue(label: "OpenSnap.ScrollingCapture", qos: .userInteractive)
    /// Set before the stream starts. Called on `queue`.
    var onUpdate: (@Sendable (Update) -> Void)?
    var onStreamStopped: (@Sendable (Error) -> Void)?

    private var stitcher: ScrollStitcher
    private let previewPixelSize: (width: Int, height: Int)
    private var isAccepting = true
    private var previewIsStale = false
    private var lastPreview: TimeInterval = 0

    init(configuration: ScrollStitcher.Configuration, previewPixelSize: (width: Int, height: Int)) {
        stitcher = ScrollStitcher(configuration: configuration)
        self.previewPixelSize = previewPixelSize
    }

    /// Stops taking frames and returns the stitched image.
    func finish() -> PixelImage? {
        queue.sync { () -> PixelImage? in
            isAccepting = false
            return stitcher.image
        }
    }

    /// Sends a preview if the image grew since the last one (frames stop arriving when the
    /// content stops moving, so the last change would otherwise never be shown).
    func flushPreview() {
        queue.async { [self] in
            guard isAccepting, previewIsStale else { return }
            onUpdate?(Update(result: .unchanged, height: stitcher.height, preview: makePreview()))
        }
    }

    func stream(_ stream: SCStream, didOutputSampleBuffer sampleBuffer: CMSampleBuffer, of type: SCStreamOutputType) {
        guard type == .screen, isAccepting, sampleBuffer.isValid, Self.isComplete(sampleBuffer),
              let pixelBuffer = sampleBuffer.imageBuffer,
              let frame = Self.pixelImage(from: pixelBuffer)
        else { return }

        let result = stitcher.add(frame)
        switch result {
        case .started, .scrolled, .limitReached: previewIsStale = true
        case .unchanged, .lost, .sizeMismatch: break
        }
        let now = ProcessInfo.processInfo.systemUptime
        var preview: CGImage?
        if previewIsStale, result == .started || now - lastPreview >= 0.15 {
            preview = makePreview()
        }
        onUpdate?(Update(result: result, height: stitcher.height, preview: preview))
    }

    func stream(_ stream: SCStream, didStopWithError error: Error) {
        onStreamStopped?(error)
    }

    private func makePreview() -> CGImage? {
        previewIsStale = false
        lastPreview = ProcessInfo.processInfo.systemUptime
        return stitcher.image?
            .downsampled(toFitWidth: previewPixelSize.width, height: previewPixelSize.height)
            .makeCGImage()
    }

    /// ScreenCaptureKit also delivers idle and blank frames; only complete ones carry new pixels.
    private static func isComplete(_ sampleBuffer: CMSampleBuffer) -> Bool {
        guard
            let attachments = CMSampleBufferGetSampleAttachmentsArray(sampleBuffer, createIfNecessary: false)
                as? [[SCStreamFrameInfo: Any]],
            let rawStatus = attachments.first?[.status] as? Int,
            let status = SCFrameStatus(rawValue: rawStatus)
        else { return false }
        return status == .complete
    }

    /// Copies a BGRA pixel buffer into a tightly packed `PixelImage`.
    private static func pixelImage(from buffer: CVPixelBuffer) -> PixelImage? {
        guard CVPixelBufferGetPixelFormatType(buffer) == kCVPixelFormatType_32BGRA else { return nil }
        CVPixelBufferLockBaseAddress(buffer, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(buffer, .readOnly) }
        guard let base = CVPixelBufferGetBaseAddress(buffer) else { return nil }

        let width = CVPixelBufferGetWidth(buffer)
        let height = CVPixelBufferGetHeight(buffer)
        let sourceBytesPerRow = CVPixelBufferGetBytesPerRow(buffer)
        let bytesPerRow = width * PixelImage.bytesPerPixel
        let pixels = [UInt8](unsafeUninitializedCapacity: bytesPerRow * height) { destination, count in
            guard let destinationBase = destination.baseAddress else { return }
            for row in 0 ..< height {
                memcpy(destinationBase + row * bytesPerRow, base + row * sourceBytesPerRow, bytesPerRow)
            }
            count = bytesPerRow * height
        }
        guard pixels.count == bytesPerRow * height else { return nil }
        return PixelImage(width: width, height: height, pixels: pixels)
    }
}

extension PixelImage {
    /// A `CGImage` of these pixels, read as BGRA as ScreenCaptureKit delivers them. The alpha
    /// channel is ignored, so the image is opaque.
    func makeCGImage() -> CGImage? {
        guard width > 0, height > 0,
              let provider = CGDataProvider(data: Data(pixels) as CFData),
              let colorSpace = CGColorSpace(name: CGColorSpace.sRGB)
        else { return nil }
        return CGImage(
            width: width,
            height: height,
            bitsPerComponent: 8,
            bitsPerPixel: 32,
            bytesPerRow: bytesPerRow,
            space: colorSpace,
            bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue),
            provider: provider,
            decode: nil,
            shouldInterpolate: true,
            intent: .defaultIntent
        )
    }
}
