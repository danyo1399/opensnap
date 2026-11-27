import CoreGraphics
import Foundation
import ImageIO
import OpenSnapCore

public enum ImageWriterError: Error, LocalizedError {
    case cannotCreateDestination
    case encodingFailed

    public var errorDescription: String? {
        switch self {
        case .cannotCreateDestination: "Could not create the image file."
        case .encodingFailed: "Could not encode the image."
        }
    }
}

public enum ImageWriter {
    /// Encodes `image`. `scale` is the backing scale factor it was captured at; it is written as DPI
    /// metadata (144 dpi for Retina) so apps display the file at its on-screen point size.
    public static func data(
        for image: CGImage,
        format: ImageFormat,
        scale: CGFloat = 1,
        quality: Double = 0.9
    ) throws -> Data {
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(
            data as CFMutableData, format.typeIdentifier as CFString, 1, nil
        ) else {
            throw ImageWriterError.cannotCreateDestination
        }

        let dpi = 72.0 * Double(max(scale, 1))
        var properties: [CFString: Any] = [
            kCGImagePropertyDPIWidth: dpi,
            kCGImagePropertyDPIHeight: dpi,
        ]
        if format.isLossy {
            properties[kCGImageDestinationLossyCompressionQuality] = quality
        }

        CGImageDestinationAddImage(destination, image, properties as CFDictionary)
        guard CGImageDestinationFinalize(destination) else { throw ImageWriterError.encodingFailed }
        return data as Data
    }

    public static func write(
        _ image: CGImage,
        to url: URL,
        format: ImageFormat,
        scale: CGFloat = 1,
        quality: Double = 0.9
    ) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data(for: image, format: format, scale: scale, quality: quality).write(to: url, options: .atomic)
    }
}
