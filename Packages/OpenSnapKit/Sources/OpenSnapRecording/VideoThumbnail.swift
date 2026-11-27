import AVFoundation
import CoreGraphics

public enum VideoThumbnail {
    /// First frame of a video, for the Quick Access overlay and history.
    public static func image(for videoURL: URL, maxPixelSize: CGFloat = 800) async throws -> CGImage {
        let generator = AVAssetImageGenerator(asset: AVURLAsset(url: videoURL))
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = CGSize(width: maxPixelSize, height: maxPixelSize)
        return try await generator.image(at: .zero).image
    }
}
