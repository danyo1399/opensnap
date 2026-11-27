import Foundation
#if canImport(CoreGraphics)
import CoreGraphics // CGRect/CGPoint conformances & helpers on Darwin (Foundation provides them on Linux)
#endif

/// Coordinate conversions between the three spaces a capture passes through:
///
/// - **AppKit global**: origin at the bottom-left of the primary display, y grows upwards
///   (`NSScreen.frame`, `NSEvent.mouseLocation`).
/// - **Quartz global**: origin at the top-left of the primary display, y grows downwards
///   (`CGWindowListCopyWindowInfo`, `SCWindow.frame`, `CGDisplayBounds`).
/// - **Display local**: origin at the top-left of one display, in points
///   (`SCStreamConfiguration.sourceRect`).
public enum ScreenGeometry {
    /// The normalized rectangle spanned by two drag points.
    public static func rect(from a: CGPoint, to b: CGPoint) -> CGRect {
        CGRect(x: min(a.x, b.x), y: min(a.y, b.y), width: abs(a.x - b.x), height: abs(a.y - b.y))
    }

    /// Flips a rect between AppKit global and Quartz global coordinates (the conversion is its own inverse).
    public static func flip(_ rect: CGRect, primaryScreenHeight: CGFloat) -> CGRect {
        CGRect(x: rect.minX, y: primaryScreenHeight - rect.maxY, width: rect.width, height: rect.height)
    }

    /// Converts a rect in AppKit global coordinates to a top-left-origin rect local to the
    /// screen whose AppKit frame is `screenFrame`. The result is clamped to that screen.
    public static func displayLocalRect(_ globalRect: CGRect, screenFrame: CGRect) -> CGRect {
        let clamped = globalRect.intersection(screenFrame)
        guard !clamped.isNull else { return .zero }
        return CGRect(
            x: clamped.minX - screenFrame.minX,
            y: screenFrame.maxY - clamped.maxY,
            width: clamped.width,
            height: clamped.height
        )
    }

    /// `size` scaled down (never up) to fit inside `bounds`, keeping its aspect ratio.
    public static func aspectFitSize(_ size: CGSize, within bounds: CGSize) -> CGSize {
        guard size.width > 0, size.height > 0 else { return .zero }
        let factor = min(1, bounds.width / size.width, bounds.height / size.height)
        return CGSize(width: size.width * factor, height: size.height * factor)
    }

    /// Frame for a pinned screenshot window (AppKit global coordinates).
    ///
    /// The image keeps its on-screen point size, shrunk if needed to `maxFraction` of the visible
    /// frame. It is centred on `anchor` (where the capture came from) when given, otherwise on the
    /// visible frame, and then moved fully inside the visible frame.
    public static func pinnedWindowFrame(
        imagePointSize: CGSize,
        anchor: CGRect?,
        visibleFrame: CGRect,
        maxFraction: CGFloat = 0.8
    ) -> CGRect {
        let size = aspectFitSize(
            imagePointSize,
            within: CGSize(width: visibleFrame.width * maxFraction, height: visibleFrame.height * maxFraction)
        )
        let center = anchor.map { CGPoint(x: $0.midX, y: $0.midY) } ?? CGPoint(x: visibleFrame.midX, y: visibleFrame.midY)
        let x = min(max(center.x - size.width / 2, visibleFrame.minX), visibleFrame.maxX - size.width)
        let y = min(max(center.y - size.height / 2, visibleFrame.minY), visibleFrame.maxY - size.height)
        return CGRect(origin: CGPoint(x: x, y: y), size: size)
    }

    /// Index of the display frame containing `point` in AppKit global coordinates.
    ///
    /// Checks half-open containment (`minX <= x < maxX`, `minY <= y < maxY`, matching
    /// `NSMouseInRect(..., false)`) first so adjacent displays do not collide on their shared
    /// seam, then falls back to closed containment for points on the outer `maxX`/`maxY` edge.
    public static func screenIndex(containing point: CGPoint, in frames: [CGRect]) -> Int? {
        if let halfOpen = frames.firstIndex(where: {
            point.x >= $0.minX && point.x < $0.maxX && point.y >= $0.minY && point.y < $0.maxY
        }) {
            return halfOpen
        }
        return frames.firstIndex(where: {
            point.x >= $0.minX && point.x <= $0.maxX && point.y >= $0.minY && point.y <= $0.maxY
        })
    }

    /// Bottom-left origin for the Quick Access overlay inside `visibleFrame` (AppKit global
    /// coordinates), inset by `margin` points.
    public static func quickAccessOrigin(in visibleFrame: CGRect, margin: CGFloat = 20) -> CGPoint {
        CGPoint(x: visibleFrame.minX + margin, y: visibleFrame.minY + margin)
    }

    /// The inverse of `displayLocalRect`: a top-left-origin rect on the screen whose AppKit frame is
    /// `screenFrame`, converted to AppKit global coordinates.
    public static func globalRect(fromDisplayLocal localRect: CGRect, screenFrame: CGRect) -> CGRect {
        CGRect(
            x: screenFrame.minX + localRect.minX,
            y: screenFrame.maxY - localRect.maxY,
            width: localRect.width,
            height: localRect.height
        )
    }

    /// Converts a point on the editor canvas, which shows `viewport` (an image-pixel rect) scaled
    /// by `pointsPerPixel`, to image pixels. Both spaces have a top-left origin.
    public static func imagePoint(fromCanvas point: CGPoint, viewport: CGRect, pointsPerPixel: CGFloat) -> CGPoint {
        imagePoint(fromCanvas: point, viewport: viewport, pointsPerPixel: CGSize(width: pointsPerPixel, height: pointsPerPixel))
    }

    /// `imagePoint(fromCanvas:viewport:pointsPerPixel:)` with a separate scale per axis, as
    /// `pixelAlignedCanvas` produces.
    public static func imagePoint(fromCanvas point: CGPoint, viewport: CGRect, pointsPerPixel: CGSize) -> CGPoint {
        let x = pointsPerPixel.width > 0 ? pointsPerPixel.width : 1
        let y = pointsPerPixel.height > 0 ? pointsPerPixel.height : 1
        return CGPoint(x: viewport.minX + point.x / x, y: viewport.minY + point.y / y)
    }

    // MARK: Pixel alignment

    /// `value` (points) rounded to a whole number of device pixels.
    public static func pixelAligned(_ value: CGFloat, backingScale: CGFloat) -> CGFloat {
        let scale = backingScale > 0 ? backingScale : 1
        return (value * scale).rounded() / scale
    }

    /// The on-screen size of the editor canvas, showing `contentPixels` (image pixels) at
    /// `pointsPerPixel`, rounded to whole device pixels, plus the per-axis points-per-pixel that
    /// maps the content exactly onto it.
    ///
    /// Without the rounding a 301-pixel-wide capture at 50% is 150.5 pt wide, and on a 1× display
    /// every image pixel straddles two screen pixels, which blurs the whole image.
    public static func pixelAlignedCanvas(
        contentPixels: CGSize,
        pointsPerPixel: CGFloat,
        backingScale: CGFloat
    ) -> (size: CGSize, pointsPerPixel: CGSize) {
        let device = backingScale > 0 ? backingScale : 1
        func axis(_ pixels: CGFloat) -> (points: CGFloat, scale: CGFloat) {
            guard pixels > 0, pointsPerPixel > 0 else { return (0, pointsPerPixel > 0 ? pointsPerPixel : 1) }
            let points = max(1 / device, pixelAligned(pixels * pointsPerPixel, backingScale: device))
            return (points, points / pixels)
        }
        let width = axis(contentPixels.width), height = axis(contentPixels.height)
        return (CGSize(width: width.points, height: height.points), CGSize(width: width.scale, height: height.scale))
    }

    /// Leading offset (points) that centres `content` in `container`, at least `margin`, on a
    /// whole device pixel so the canvas doesn't start halfway through one.
    public static func centeredOffset(_ content: CGFloat, in container: CGFloat, margin: CGFloat, backingScale: CGFloat) -> CGFloat {
        pixelAligned(max(margin, (container - content) / 2), backingScale: backingScale)
    }

    /// How the editor should draw the screenshot when one image pixel covers
    /// `devicePixelsPerImagePixel` screen pixels.
    public enum CanvasImageScaling: Equatable, Sendable {
        /// Image pixels land exactly on screen pixels (100%, 200%, ...): draw the original unsmoothed.
        case pixelExact
        /// Enlarged by a fractional amount: draw the original, smoothed.
        case enlarged
        /// Shown smaller than full size: draw a copy resampled to `pixelSize`, which then maps
        /// one-to-one onto the screen instead of being shrunk on the fly.
        case reduced(pixelSize: CGSize)
    }

    public static func canvasImageScaling(imagePixels: CGSize, devicePixelsPerImagePixel scale: CGSize) -> CanvasImageScaling {
        guard imagePixels.width > 0, imagePixels.height > 0, scale.width > 0, scale.height > 0 else { return .pixelExact }
        let width = (imagePixels.width * scale.width).rounded()
        let height = (imagePixels.height * scale.height).rounded()
        if width < imagePixels.width || height < imagePixels.height {
            return .reduced(pixelSize: CGSize(width: max(1, width), height: max(1, height)))
        }
        // Whole multiples, to the nearest screen pixel across the whole image.
        let exact = width == imagePixels.width * scale.width.rounded()
            && height == imagePixels.height * scale.height.rounded()
        return exact ? .pixelExact : .enlarged
    }

    /// Pixel dimensions for a size in points, rounded down to even numbers (required by video encoders).
    public static func evenPixelSize(_ size: CGSize, scale: CGFloat) -> (width: Int, height: Int) {
        func even(_ value: CGFloat) -> Int {
            let pixels = Int((value * scale).rounded(.down))
            return max(2, pixels - pixels % 2)
        }
        return (even(size.width), even(size.height))
    }

    /// The pixel rect to crop from a full-display image (e.g. the frozen screen) for a
    /// display-local selection in points (top-left origin). Edges are rounded to whole pixels and
    /// the result is clamped to the image; `nil` if nothing is left.
    public static func pixelCropRect(displayLocal rect: CGRect, scale: CGFloat, imagePixels: CGSize) -> CGRect? {
        let scale = scale > 0 ? scale : 1
        let minX = (rect.minX * scale).rounded()
        let minY = (rect.minY * scale).rounded()
        let maxX = (rect.maxX * scale).rounded()
        let maxY = (rect.maxY * scale).rounded()
        let pixels = CGRect(x: minX, y: minY, width: maxX - minX, height: maxY - minY)
            .intersection(CGRect(origin: .zero, size: imagePixels))
        guard !pixels.isNull, pixels.width >= 1, pixels.height >= 1 else { return nil }
        return pixels
    }
}
