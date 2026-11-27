import Foundation

/// The part of a video to keep, in seconds from the start.
public struct TrimRange: Equatable, Sendable {
    public let duration: Double
    public private(set) var start: Double
    public private(set) var end: Double

    /// The shortest clip the handles allow (or the whole video, if it is shorter).
    public static let minimumLength = 0.2

    public init(duration: Double) {
        let duration = duration.isFinite ? max(0, duration) : 0
        self.duration = duration
        start = 0
        end = duration
    }

    public var length: Double { end - start }

    /// True when nothing is cut off.
    public var isFullLength: Bool {
        start <= 0.001 && end >= duration - 0.001
    }

    private var minimumLength: Double { min(Self.minimumLength, duration) }

    public mutating func setStart(_ time: Double) {
        start = Self.clamp(time, 0, end - minimumLength)
    }

    public mutating func setEnd(_ time: Double) {
        end = Self.clamp(time, start + minimumLength, duration)
    }

    /// `time` moved inside the kept range.
    public func clamped(_ time: Double) -> Double {
        Self.clamp(time, start, end)
    }

    /// The time at `x` along a timeline `width` wide that shows the whole video.
    public func time(atX x: Double, width: Double) -> Double {
        guard width > 0 else { return 0 }
        return Self.clamp(x / width, 0, 1) * duration
    }

    /// Where `time` sits along a timeline `width` wide.
    public func x(for time: Double, width: Double) -> Double {
        guard duration > 0 else { return 0 }
        return Self.clamp(time / duration, 0, 1) * width
    }

    /// "m:ss.t", e.g. "0:03.2" or "12:05.0".
    public static func formatted(_ seconds: Double) -> String {
        let tenths = Int((max(0, seconds) * 10).rounded())
        let minutes = tenths / 600
        let secs = (tenths % 600) / 10
        return String(format: "%d:%02d.%d", minutes, secs, tenths % 10)
    }

    private static func clamp(_ value: Double, _ lower: Double, _ upper: Double) -> Double {
        min(max(value, lower), max(lower, upper))
    }
}

/// The quality steps of the video editor's "Video quality" slider.
public enum VideoExportQuality: Int, CaseIterable, Codable, Sendable {
    case lowest
    case low
    case medium
    case high
    case highest

    public var title: String {
        switch self {
        case .lowest: "Lowest"
        case .low: "Low"
        case .medium: "Medium"
        case .high: "High"
        case .highest: "Highest"
        }
    }

    /// Bits per pixel per frame. Recordings are written at 0.15 (`VideoEncoding.averageBitRate`), so
    /// "Highest" keeps about the original quality.
    public var bitsPerPixel: Double {
        switch self {
        case .lowest: 0.025
        case .low: 0.045
        case .medium: 0.07
        case .high: 0.1
        case .highest: 0.15
        }
    }
}

/// What to do with the soundtrack when converting.
public enum AudioAdjustment: String, CaseIterable, Codable, Sendable {
    case unchanged
    case mono
    case mute
    case volume

    public var title: String {
        switch self {
        case .unchanged: "Don't change"
        case .mono: "Convert to mono"
        case .mute: "Mute"
        case .volume: "Change volume"
        }
    }
}

/// Settings for "Trim & Convert" in the video editor.
public struct VideoExportSettings: Equatable, Sendable {
    public var quality: VideoExportQuality = .medium
    public var width: Int
    public var height: Int
    public var audio: AudioAdjustment = .unchanged
    /// Volume multiplier used with `.volume`, 0...2 (0 % to 200 %).
    public var volume: Double = 1

    public static let volumeRange: ClosedRange<Double> = 0...2
    public static let audioSampleRate = 48_000

    public init(width: Int, height: Int) {
        self.width = width
        self.height = height
    }

    public var includesAudio: Bool { audio != .mute }
    public var audioChannelCount: Int { audio == .mono ? 1 : 2 }
    public var audioBitRate: Int { audio == .mono ? 64_000 : 128_000 }

    /// Multiplier applied to every audio sample.
    public var audioGain: Double {
        audio == .volume ? min(max(volume, Self.volumeRange.lowerBound), Self.volumeRange.upperBound) : 1
    }

    public func videoBitRate(framesPerSecond: Double) -> Int {
        let fps = framesPerSecond.isFinite && framesPerSecond > 0 ? framesPerSecond : 30
        let rate = Double(width * height) * fps * quality.bitsPerPixel
        return Int(min(max(rate, 150_000), 80_000_000))
    }

    /// Rough output size in bytes for a clip `duration` seconds long.
    public func estimatedFileSize(duration: Double, framesPerSecond: Double, hasAudio: Bool) -> Int {
        guard duration.isFinite, duration > 0 else { return 0 }
        var bitsPerSecond = videoBitRate(framesPerSecond: framesPerSecond)
        if hasAudio, includesAudio { bitsPerSecond += audioBitRate }
        return Int(Double(bitsPerSecond) * duration / 8)
    }
}

/// Output sizes for the video editor. Encoders want even dimensions, and the editor never upscales.
public enum VideoDimensions {
    /// Scale factors offered in the editor's Dimensions menu.
    public static let scalePresets: [Double] = [1, 0.75, 0.5, 0.25]

    public static func scaled(width: Int, height: Int, by factor: Double) -> (width: Int, height: Int) {
        (even(Double(width) * factor, max: width), even(Double(height) * factor, max: height))
    }

    /// The height that keeps the original aspect ratio at `newWidth`.
    public static func height(forWidth newWidth: Int, originalWidth: Int, originalHeight: Int) -> (width: Int, height: Int) {
        guard originalWidth > 0 else { return (newWidth, originalHeight) }
        let width = even(Double(newWidth), max: originalWidth)
        let height = even(Double(width) * Double(originalHeight) / Double(originalWidth), max: originalHeight)
        return (width, height)
    }

    /// The width that keeps the original aspect ratio at `newHeight`.
    public static func width(forHeight newHeight: Int, originalWidth: Int, originalHeight: Int) -> (width: Int, height: Int) {
        guard originalHeight > 0 else { return (originalWidth, newHeight) }
        let height = even(Double(newHeight), max: originalHeight)
        let width = even(Double(height) * Double(originalWidth) / Double(originalHeight), max: originalWidth)
        return (width, height)
    }

    /// Rounds to the nearest even number in 2...`max` (or exactly `max` if that is odd and reached).
    static func even(_ value: Double, max upper: Int) -> Int {
        guard value.isFinite else { return Swift.max(2, upper) }
        let rounded = Int((value / 2).rounded()) * 2
        if rounded >= upper { return Swift.max(2, upper) }
        return Swift.max(2, rounded)
    }
}

/// Scales audio samples for "Change volume".
public enum AudioGain {
    /// Multiplies 32-bit float samples by `gain`, clipping to -1...1.
    public static func apply(_ gain: Float, to samples: inout [Float]) {
        guard gain != 1 else { return }
        for index in samples.indices {
            samples[index] = min(max(samples[index] * gain, -1), 1)
        }
    }
}
