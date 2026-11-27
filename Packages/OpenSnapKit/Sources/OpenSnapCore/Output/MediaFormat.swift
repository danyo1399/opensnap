import Foundation

public enum ImageFormat: String, Codable, CaseIterable, Sendable {
    case png
    case jpeg
    case heic

    public var fileExtension: String {
        switch self {
        case .png: "png"
        case .jpeg: "jpg"
        case .heic: "heic"
        }
    }

    /// Uniform Type Identifier understood by ImageIO.
    public var typeIdentifier: String {
        switch self {
        case .png: "public.png"
        case .jpeg: "public.jpeg"
        case .heic: "public.heic"
        }
    }

    public var isLossy: Bool { self != .png }

    /// The format a file extension names (case-insensitive; "jpeg" and "jpg" both mean JPEG).
    public init?(fileExtension: String) {
        switch fileExtension.lowercased() {
        case "png": self = .png
        case "jpg", "jpeg": self = .jpeg
        case "heic", "heif": self = .heic
        default: return nil
        }
    }
}

public enum VideoFormat: String, Codable, CaseIterable, Sendable {
    case mp4
    case gif

    public var fileExtension: String { rawValue }

    public var captureKind: CaptureKind {
        switch self {
        case .mp4: .video
        case .gif: .gif
        }
    }
}
