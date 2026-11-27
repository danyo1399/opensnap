import AVFoundation
import Foundation
import ImageIO
import OpenSnapCore
import UniformTypeIdentifiers

public enum GIFExportError: Error, LocalizedError {
    case cannotCreateDestination
    case finalizeFailed

    public var errorDescription: String? {
        switch self {
        case .cannotCreateDestination: "Could not create the GIF file."
        case .finalizeFailed: "Could not finish writing the GIF."
        }
    }
}

/// Converts a recorded video into an animated GIF.
///
/// This is the simple ImageIO approach. A dedicated encoder with palette optimisation (e.g. gifski)
/// would produce much smaller files — see docs/ROADMAP.md.
public enum GIFExporter {
    public static func export(
        videoURL: URL,
        to outputURL: URL,
        framesPerSecond: Int = 15,
        maxPixelWidth: Int? = 1280
    ) async throws {
        let asset = AVURLAsset(url: videoURL)
        let duration = try await asset.load(.duration).seconds
        let fps = max(framesPerSecond, 1)
        let frameCount = VideoEncoding.gifFrameCount(duration: duration, framesPerSecond: fps)

        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        generator.requestedTimeToleranceBefore = .zero
        generator.requestedTimeToleranceAfter = CMTime(value: 1, timescale: CMTimeScale(fps * 2))
        if let maxPixelWidth {
            generator.maximumSize = CGSize(width: maxPixelWidth, height: 0)
        }

        try? FileManager.default.removeItem(at: outputURL)
        guard let destination = CGImageDestinationCreateWithURL(
            outputURL as CFURL, UTType.gif.identifier as CFString, frameCount, nil
        ) else {
            throw GIFExportError.cannotCreateDestination
        }

        let fileProperties = [
            kCGImagePropertyGIFDictionary as String: [kCGImagePropertyGIFLoopCount as String: 0],
        ] as CFDictionary
        let frameProperties = [
            kCGImagePropertyGIFDictionary as String: [kCGImagePropertyGIFDelayTime as String: 1.0 / Double(fps)],
        ] as CFDictionary
        CGImageDestinationSetProperties(destination, fileProperties)

        for index in 0..<frameCount {
            try Task.checkCancellation()
            let time = CMTime(seconds: Double(index) / Double(fps), preferredTimescale: 600)
            let frame = try await generator.image(at: time).image
            CGImageDestinationAddImage(destination, frame, frameProperties)
        }

        guard CGImageDestinationFinalize(destination) else { throw GIFExportError.finalizeFailed }
    }
}
