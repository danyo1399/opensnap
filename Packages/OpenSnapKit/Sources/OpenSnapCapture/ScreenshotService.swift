import CoreGraphics
import Foundation
import OpenSnapCore
import ScreenCaptureKit

public enum CaptureError: Error, LocalizedError {
    case permissionDenied
    case displayNotFound
    case windowNotFound
    case emptySelection

    public var errorDescription: String? {
        switch self {
        case .permissionDenied: "OpenSnap needs Screen Recording permission. Enable it in System Settings › Privacy & Security."
        case .displayNotFound: "The selected display is no longer available."
        case .windowNotFound: "The selected window is no longer available."
        case .emptySelection: "Nothing was selected."
        }
    }
}

/// A captured bitmap plus the backing scale it was captured at (2 on Retina displays).
public struct CapturedImage {
    public let image: CGImage
    public let scale: CGFloat

    public init(image: CGImage, scale: CGFloat) {
        self.image = image
        self.scale = scale
    }

    /// Size in points, i.e. how big it looked on screen.
    public var pointSize: CGSize {
        CGSize(width: CGFloat(image.width) / scale, height: CGFloat(image.height) / scale)
    }
}

/// Still-image capture via ScreenCaptureKit (`SCScreenshotManager`, macOS 14+).
public final class ScreenshotService {
    /// Apps whose windows never appear in captures — by default OpenSnap itself, so the selection
    /// overlay, Quick Access panel and editor windows don't end up in screenshots.
    public var excludedBundleIdentifiers: Set<String>

    public init(excludedBundleIdentifiers: Set<String> = Set([Bundle.main.bundleIdentifier].compactMap { $0 })) {
        self.excludedBundleIdentifiers = excludedBundleIdentifiers
    }

    /// Captures a display, or the part of it given by `sourceRect` (display-local points, top-left origin).
    public func captureDisplay(
        _ displayID: CGDirectDisplayID,
        sourceRect: CGRect? = nil,
        showsCursor: Bool = false
    ) async throws -> CapturedImage {
        let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
        guard let display = content.displays.first(where: { $0.displayID == displayID }) else {
            throw CaptureError.displayNotFound
        }
        return try await capture(display, in: content, sourceRect: sourceRect, showsCursor: showsCursor)
    }

    /// Captures every display as it looks right now, before anything else happens (in particular
    /// before OpenSnap activates and other apps close their menus and popovers). Displays that
    /// fail to capture are left out.
    public func freezeScreens() async throws -> FrozenScreens {
        let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
        var images: [CGDirectDisplayID: CapturedImage] = [:]
        for display in content.displays {
            images[display.displayID] = try? await capture(display, in: content, sourceRect: nil, showsCursor: false)
        }
        return FrozenScreens(images: images)
    }

    private func capture(
        _ display: SCDisplay,
        in content: SCShareableContent,
        sourceRect: CGRect?,
        showsCursor: Bool
    ) async throws -> CapturedImage {
        let excludedApps = content.applications.filter { excludedBundleIdentifiers.contains($0.bundleIdentifier) }
        let filter = SCContentFilter(display: display, excludingApplications: excludedApps, exceptingWindows: [])
        let scale = CGFloat(filter.pointPixelScale)

        let region = sourceRect ?? CGRect(origin: .zero, size: filter.contentRect.size)
        guard region.width >= 1, region.height >= 1 else { throw CaptureError.emptySelection }

        let configuration = SCStreamConfiguration()
        if let sourceRect { configuration.sourceRect = sourceRect }
        configuration.width = Int((region.width * scale).rounded())
        configuration.height = Int((region.height * scale).rounded())
        configuration.showsCursor = showsCursor
        configuration.captureResolution = .best
        configuration.colorSpaceName = CGColorSpace.sRGB

        let image = try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: configuration)
        return CapturedImage(image: image, scale: scale)
    }

    /// Captures a single window, including parts hidden behind other windows.
    public func captureWindow(_ windowID: CGWindowID) async throws -> CapturedImage {
        let content = try await SCShareableContent.excludingDesktopWindows(true, onScreenWindowsOnly: true)
        guard let window = content.windows.first(where: { $0.windowID == windowID }) else {
            throw CaptureError.windowNotFound
        }
        let filter = SCContentFilter(desktopIndependentWindow: window)
        let scale = CGFloat(filter.pointPixelScale)

        let configuration = SCStreamConfiguration()
        configuration.width = Int((filter.contentRect.width * scale).rounded())
        configuration.height = Int((filter.contentRect.height * scale).rounded())
        configuration.showsCursor = false
        configuration.captureResolution = .best
        configuration.colorSpaceName = CGColorSpace.sRGB
        configuration.ignoreShadowsSingleWindow = false

        let image = try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: configuration)
        return CapturedImage(image: image, scale: scale)
    }
}

/// Full-display images taken before the selection overlay appears. The overlay shows them as its
/// background, and the selected area is cropped from them, so the screenshot shows the screen as it
/// was when the shortcut was pressed.
public struct FrozenScreens {
    public let images: [CGDirectDisplayID: CapturedImage]

    public init(images: [CGDirectDisplayID: CapturedImage]) {
        self.images = images
    }

    public func image(for displayID: CGDirectDisplayID) -> CapturedImage? {
        images[displayID]
    }

    /// The selected area cropped from its display's frozen image, or `nil` if that display
    /// wasn't captured.
    public func crop(_ selection: ScreenSelection) -> CapturedImage? {
        guard let frozen = images[selection.displayID] else { return nil }
        let pixels = ScreenGeometry.pixelCropRect(
            displayLocal: selection.displayLocalRect,
            scale: frozen.scale,
            imagePixels: CGSize(width: frozen.image.width, height: frozen.image.height)
        )
        guard let pixels, let cropped = frozen.image.cropping(to: pixels) else { return nil }
        return CapturedImage(image: cropped, scale: frozen.scale)
    }
}
