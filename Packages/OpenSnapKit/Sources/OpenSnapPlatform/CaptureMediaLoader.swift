import AVFoundation
import CoreGraphics
import Foundation
import ImageIO
import OpenSnapCore

/// A capture's preview image and backing scale factor loaded from disk.
public struct LoadedCapturePreview: Sendable {
    public let image: CGImage
    public let scale: CGFloat

    public init(image: CGImage, scale: CGFloat = 1) {
        self.image = image
        self.scale = scale
    }
}

public enum CaptureMediaError: Error, LocalizedError, Equatable, Sendable {
    case fileMissing(URL)
    case unreadableFile(URL)

    public var errorDescription: String? {
        switch self {
        case .fileMissing(let url):
            "\"\(url.lastPathComponent)\" could not be found. It may have been moved or deleted."
        case .unreadableFile(let url):
            "\"\(url.lastPathComponent)\" could not be opened. The file may be corrupted or unreadable."
        }
    }
}

/// Loads saved captures (screenshots, videos, and GIFs) for Quick Access, the editor, and menu thumbnails.
public enum CaptureMediaLoader {
    /// Synchronously decodes a saved image file, preserving Retina DPI metadata as `scale`.
    public static func loadImage(at fileURL: URL) throws -> LoadedCapturePreview {
        try validateReadableFile(at: fileURL)
        return try decodeImage(at: fileURL, preserveScale: true)
    }

    /// Asynchronously loads the Quick Access preview for a saved capture.
    ///
    /// Screenshots load at full resolution with their Retina DPI scale; GIFs load their first frame;
    /// videos load a poster frame via `AVAssetImageGenerator`.
    public static func loadPreview(
        for fileURL: URL,
        kind: CaptureKind,
        videoMaxPixelSize: CGFloat = 800
    ) async throws -> LoadedCapturePreview {
        try Task.checkCancellation()
        switch kind {
        case .screenshot:
            return try await Task.detached(priority: .userInitiated) {
                try Task.checkCancellation()
                try validateReadableFile(at: fileURL)
                return try decodeImage(at: fileURL, preserveScale: true)
            }.value

        case .gif:
            return try await Task.detached(priority: .userInitiated) {
                try Task.checkCancellation()
                try validateReadableFile(at: fileURL)
                return try decodeImage(at: fileURL, preserveScale: false)
            }.value

        case .video:
            try await Task.detached(priority: .userInitiated) {
                try Task.checkCancellation()
                try validateReadableFile(at: fileURL)
            }.value
            try Task.checkCancellation()
            do {
                let image = try await videoPosterFrame(for: fileURL, maxPixelSize: videoMaxPixelSize)
                return LoadedCapturePreview(image: image, scale: 1)
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                throw CaptureMediaError.unreadableFile(fileURL)
            }
        }
    }

    /// Asynchronously generates a compact aspect-filled thumbnail suitable for menu items.
    public static func loadThumbnail(
        for fileURL: URL,
        kind: CaptureKind,
        pixelSize: CGSize = CGSize(width: 48, height: 36)
    ) async -> CGImage? {
        guard pixelSize.width > 0, pixelSize.height > 0 else { return nil }
        let sourceMaxPixelSize = max(max(pixelSize.width, pixelSize.height) * 4, 128)

        switch kind {
        case .screenshot, .gif:
            return await Task.detached(priority: .utility) {
                guard (try? validateReadableFile(at: fileURL)) != nil else { return nil }
                guard let source = decodeDownsampledImage(at: fileURL, maxPixelSize: sourceMaxPixelSize) else {
                    return nil
                }
                return renderThumbnail(from: source, pixelSize: pixelSize)
            }.value

        case .video:
            let readable = await Task.detached(priority: .utility) {
                (try? validateReadableFile(at: fileURL)) != nil
            }.value
            guard readable else { return nil }
            guard let frame = try? await videoPosterFrame(for: fileURL, maxPixelSize: sourceMaxPixelSize) else {
                return nil
            }
            return await Task.detached(priority: .utility) {
                renderThumbnail(from: frame, pixelSize: pixelSize)
            }.value
        }
    }

    // MARK: - Internals

    private static func validateReadableFile(at fileURL: URL) throws {
        let path = fileURL.path(percentEncoded: false)
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: path, isDirectory: &isDirectory) else {
            throw CaptureMediaError.fileMissing(fileURL)
        }
        guard !isDirectory.boolValue, FileManager.default.isReadableFile(atPath: path) else {
            throw CaptureMediaError.unreadableFile(fileURL)
        }
    }

    private static func decodeImage(at fileURL: URL, preserveScale: Bool) throws -> LoadedCapturePreview {
        let decodeOptions: [CFString: Any] = [
            kCGImageSourceShouldCacheImmediately: true,
        ]
        guard
            let source = CGImageSourceCreateWithURL(fileURL as CFURL, nil),
            let image = CGImageSourceCreateImageAtIndex(source, 0, decodeOptions as CFDictionary)
        else {
            throw CaptureMediaError.unreadableFile(fileURL)
        }
        guard preserveScale else {
            return LoadedCapturePreview(image: image, scale: 1)
        }
        let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any]
        let dpi = properties?[kCGImagePropertyDPIWidth] as? Double ?? 72
        let scale: CGFloat = (dpi.isFinite && dpi > 0) ? max(1, CGFloat(dpi / 72)) : 1
        return LoadedCapturePreview(image: image, scale: scale)
    }

    private static func decodeDownsampledImage(at fileURL: URL, maxPixelSize: CGFloat) -> CGImage? {
        guard let source = CGImageSourceCreateWithURL(fileURL as CFURL, nil) else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: Int(maxPixelSize.rounded(.up)),
        ]
        return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
    }

    private static func videoPosterFrame(for videoURL: URL, maxPixelSize: CGFloat) async throws -> CGImage {
        let generator = AVAssetImageGenerator(asset: AVURLAsset(url: videoURL))
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = CGSize(width: maxPixelSize, height: maxPixelSize)
        return try await generator.image(at: .zero).image
    }

    /// Aspect-fills `source` into `pixelSize` with rounded corners and a subtle border so light and
    /// dark captures remain visible against any menu appearance.
    static func renderThumbnail(from source: CGImage, pixelSize: CGSize) -> CGImage? {
        let width = max(1, Int(pixelSize.width.rounded()))
        let height = max(1, Int(pixelSize.height.rounded()))
        guard let context = CGContext(
            data: nil,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else {
            return nil
        }

        let bounds = CGRect(x: 0, y: 0, width: width, height: height)
        let cornerRadius = min(CGFloat(min(width, height)) * 0.18, 6)
        let clipPath = CGPath(roundedRect: bounds, cornerWidth: cornerRadius, cornerHeight: cornerRadius, transform: nil)

        context.saveGState()
        context.addPath(clipPath)
        context.clip()
        context.interpolationQuality = .high

        let scale = max(bounds.width / CGFloat(source.width), bounds.height / CGFloat(source.height))
        let drawWidth = CGFloat(source.width) * scale
        let drawHeight = CGFloat(source.height) * scale
        let drawRect = CGRect(
            x: (bounds.width - drawWidth) / 2,
            y: (bounds.height - drawHeight) / 2,
            width: drawWidth,
            height: drawHeight
        )
        context.draw(source, in: drawRect)
        context.restoreGState()

        let borderRect = bounds.insetBy(dx: 0.5, dy: 0.5)
        let borderRadius = max(0, cornerRadius - 0.5)
        let borderPath = CGPath(
            roundedRect: borderRect,
            cornerWidth: borderRadius,
            cornerHeight: borderRadius,
            transform: nil
        )
        context.setStrokeColor(red: 0.5, green: 0.5, blue: 0.5, alpha: 0.35)
        context.setLineWidth(1)
        context.addPath(borderPath)
        context.strokePath()

        return context.makeImage()
    }
}
