import Foundation

public struct RecordingConfiguration: Codable, Equatable, Sendable {
    public var framesPerSecond: Int = 30
    public var showsCursor: Bool = true
    /// Draw a ring around the cursor on mouse clicks. (Not implemented yet — see docs/ROADMAP.md.)
    public var highlightsClicks: Bool = false
    public var capturesSystemAudio: Bool = false
    /// Requires macOS 15 (ScreenCaptureKit microphone capture).
    public var capturesMicrophone: Bool = false
    /// Show the keys pressed while recording in an overlay that is recorded with the screen.
    /// Keys typed into password fields (secure input) are never shown.
    public var showsKeystrokes: Bool = false
    public var keystrokeFilter: KeystrokeFilter = .allKeys
    public var format: VideoFormat = .mp4
    public var gifFramesPerSecond: Int = 15
    /// GIFs get large quickly; frames are downscaled to at most this many pixels wide.
    public var gifMaxPixelWidth: Int = 1280

    public init() {}

    public static let supportedFrameRates = [5, 10, 15, 24, 30, 60]
    public static let supportedGIFFrameRates = [5, 10, 15, 20, 25]
}

/// Encoder decisions that depend only on the output size, kept here so they can be unit tested.
public enum VideoEncoding {
    public enum Codec: String, Sendable {
        case h264
        case hevc
    }

    /// H.264 tops out at 4096×2304 on Apple's hardware encoders; Retina 5K/6K captures need HEVC.
    public static func codec(width: Int, height: Int) -> Codec {
        (width > 4096 || height > 2304) ? .hevc : .h264
    }

    /// Generous bitrate so small UI text stays crisp. Roughly 0.15 bits per pixel per frame.
    public static func averageBitRate(width: Int, height: Int, framesPerSecond: Int) -> Int {
        let bitsPerPixel = 0.15
        let rate = Double(width * height * max(framesPerSecond, 1)) * bitsPerPixel
        return Int(min(max(rate, 2_000_000), 80_000_000))
    }

    /// Number of frames to sample when converting a video of `duration` seconds to a GIF.
    public static func gifFrameCount(duration: Double, framesPerSecond: Int) -> Int {
        guard duration.isFinite, duration > 0 else { return 1 }
        return max(1, Int((duration * Double(framesPerSecond)).rounded(.down)))
    }
}
