import Foundation
#if canImport(CoreGraphics)
import CoreGraphics // CGRect/CGPoint conformances & helpers on Darwin (Foundation provides them on Linux)
#endif

/// A linear gradient: colour stops spread evenly, at `angle` degrees (0 = left to right, 90 = top to bottom).
public struct GradientFill: Codable, Hashable, Sendable {
    public var colors: [RGBAColor]
    public var angle: Double

    public init(_ colors: [RGBAColor], angle: Double = 135) {
        self.colors = colors
        self.angle = angle
    }

    /// Start and end points of the gradient line across `rect`, in a top-left-origin space.
    public func endpoints(in rect: CGRect) -> (start: CGPoint, end: CGPoint) {
        let radians = angle * .pi / 180
        let dx = cos(radians), dy = sin(radians)
        // Half the extent of `rect` projected onto the gradient direction, so the line spans the rect.
        let half = (abs(dx) * Double(rect.width) + abs(dy) * Double(rect.height)) / 2
        let center = CGPoint(x: rect.midX, y: rect.midY)
        return (
            CGPoint(x: Double(center.x) - dx * half, y: Double(center.y) - dy * half),
            CGPoint(x: Double(center.x) + dx * half, y: Double(center.y) + dy * half)
        )
    }

    private static func hex(_ value: UInt32) -> RGBAColor {
        RGBAColor(
            red: Double((value >> 16) & 0xFF) / 255,
            green: Double((value >> 8) & 0xFF) / 255,
            blue: Double(value & 0xFF) / 255
        )
    }

    private static func make(_ values: [UInt32], angle: Double = 135) -> GradientFill {
        GradientFill(values.map(hex), angle: angle)
    }

    /// Built-in gradients offered by the background panel.
    public static let presets: [GradientFill] = [
        make([0x4F46E5, 0xC026D3, 0xF472B6]),
        make([0x0EA5E9, 0x6366F1]),
        make([0x1E3A8A, 0x7C3AED, 0xDB2777], angle: 160),
        make([0x34D399, 0x0EA5E9]),
        make([0xF97316, 0xF43F5E]),
        make([0xFDE68A, 0xFCA5A5, 0xC4B5FD]),
        make([0x0F172A, 0x334155], angle: 90),
        make([0x22D3EE, 0xA78BFA, 0xF0ABFC], angle: 45),
        make([0x065F46, 0x10B981, 0xA7F3D0], angle: 90),
        make([0xF59E0B, 0xEF4444, 0x7C2D12], angle: 120),
        make([0xE0E7FF, 0xFCE7F3]),
        make([0x111827, 0x4C1D95, 0x9D174D], angle: 150),
        make([0x38BDF8, 0xFDE047], angle: 60),
        make([0x9333EA, 0x3B82F6, 0x06B6D4], angle: 100),
        make([0xFB7185, 0xFDBA74, 0xFEF08A], angle: 30),
        make([0x14B8A6, 0x1E40AF], angle: 200),
    ]
}

/// What fills the area around the screenshot.
public enum BackgroundFill: Codable, Hashable, Sendable {
    case gradient(GradientFill)
    case color(RGBAColor)
    /// An image file, scaled to fill.
    case image(URL)
    /// An image file, scaled to fill and blurred.
    case blurredImage(URL)
    /// The screenshot itself, scaled to fill and blurred.
    case blurredScreenshot
}

/// Where the screenshot sits when the background is larger than the padding needs.
public struct BackgroundAlignment: Codable, Hashable, Sendable {
    /// 0 = left/top, 0.5 = centre, 1 = right/bottom.
    public var x: Double
    public var y: Double

    public init(x: Double, y: Double) {
        self.x = x
        self.y = y
    }

    public static let center = BackgroundAlignment(x: 0.5, y: 0.5)
    /// The nine positions of the alignment grid, row by row.
    public static let grid: [BackgroundAlignment] = [0, 0.5, 1].flatMap { y in [0, 0.5, 1].map { x in BackgroundAlignment(x: x, y: y) } }
}

/// Output aspect ratio. `auto` follows the screenshot plus padding.
public enum BackgroundRatio: String, Codable, CaseIterable, Sendable {
    case auto
    case square
    case fourThree
    case threeTwo
    case sixteenNine
    case sixteenTen
    case nineSixteen
    case fourFive

    public var title: String {
        switch self {
        case .auto: "Auto"
        case .square: "1:1"
        case .fourThree: "4:3"
        case .threeTwo: "3:2"
        case .sixteenNine: "16:9"
        case .sixteenTen: "16:10"
        case .nineSixteen: "9:16"
        case .fourFive: "4:5"
        }
    }

    /// Width divided by height, or `nil` for `auto`.
    public var value: Double? {
        switch self {
        case .auto: nil
        case .square: 1
        case .fourThree: 4.0 / 3
        case .threeTwo: 3.0 / 2
        case .sixteenNine: 16.0 / 9
        case .sixteenTen: 16.0 / 10
        case .nineSixteen: 9.0 / 16
        case .fourFive: 4.0 / 5
        }
    }
}

/// A "beautified" frame around the screenshot. Lengths are in points; multiply by the capture's
/// scale for pixels, so a setting looks the same on Retina and non-Retina captures.
public struct BackgroundSettings: Codable, Hashable, Sendable {
    public var fill: BackgroundFill = .gradient(GradientFill.presets[0])
    /// Space between the screenshot and the edge of the background.
    public var padding: Double = 64
    /// Extra margin inside the screenshot's frame, filled with the screenshot's edge colour.
    public var inset: Double = 0
    /// With an inset, trims the screenshot's own uneven margins first so the content sits centred.
    public var autoBalance: Bool = false
    /// Shadow strength, 0...1.
    public var shadow: Double = 0.5
    public var cornerRadius: Double = 12
    public var alignment: BackgroundAlignment = .center
    public var ratio: BackgroundRatio = .auto

    public init() {}

    private enum CodingKeys: String, CodingKey {
        case fill, padding, inset, autoBalance, shadow, cornerRadius, alignment, ratio
    }

    /// Missing keys fall back to the defaults, so presets saved by older versions still load.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = BackgroundSettings()
        fill = try c.decodeIfPresent(BackgroundFill.self, forKey: .fill) ?? d.fill
        padding = try c.decodeIfPresent(Double.self, forKey: .padding) ?? d.padding
        inset = try c.decodeIfPresent(Double.self, forKey: .inset) ?? d.inset
        autoBalance = try c.decodeIfPresent(Bool.self, forKey: .autoBalance) ?? d.autoBalance
        shadow = try c.decodeIfPresent(Double.self, forKey: .shadow) ?? d.shadow
        cornerRadius = try c.decodeIfPresent(Double.self, forKey: .cornerRadius) ?? d.cornerRadius
        alignment = try c.decodeIfPresent(BackgroundAlignment.self, forKey: .alignment) ?? d.alignment
        ratio = try c.decodeIfPresent(BackgroundRatio.self, forKey: .ratio) ?? d.ratio
    }
}

/// A named set of background settings the user saved.
public struct BackgroundPreset: Codable, Hashable, Identifiable, Sendable {
    public var id: UUID
    public var name: String
    public var settings: BackgroundSettings

    public init(id: UUID = UUID(), name: String, settings: BackgroundSettings) {
        self.id = id
        self.name = name
        self.settings = settings
    }
}

/// Where everything goes in the output image when a background is on. All values are in output
/// pixels with a top-left origin.
public struct BackgroundLayout: Equatable, Sendable {
    /// Size of the whole output image.
    public var canvasSize: CGSize
    /// The screenshot's frame, including the inset (rounded corners and shadow apply to this).
    public var frame: CGRect
    /// Where the source region of the screenshot is drawn, inside `frame`.
    public var imageRect: CGRect

    /// - Parameters:
    ///   - imageSize: Size in pixels of the region of the screenshot to show.
    ///   - scale: Pixels per point of the capture.
    public init(imageSize: CGSize, settings: BackgroundSettings, scale: Double) {
        let scale = max(scale, 1)
        let inset = max(settings.inset, 0) * scale
        let padding = max(settings.padding, 0) * scale

        let frameSize = CGSize(width: Double(imageSize.width) + inset * 2, height: Double(imageSize.height) + inset * 2)
        var canvas = CGSize(width: Double(frameSize.width) + padding * 2, height: Double(frameSize.height) + padding * 2)
        if let ratio = settings.ratio.value {
            // Grow one side so the canvas has the ratio; never shrink below the padding.
            if Double(canvas.width) / Double(canvas.height) < ratio {
                canvas.width = CGFloat(Double(canvas.height) * ratio)
            } else {
                canvas.height = CGFloat(Double(canvas.width) / ratio)
            }
        }
        canvas = CGSize(width: Double(canvas.width).rounded(), height: Double(canvas.height).rounded())

        // Alignment moves the frame within the free space; at an edge it sits flush with it.
        let freeX = Double(canvas.width - frameSize.width)
        let freeY = Double(canvas.height - frameSize.height)
        let origin = CGPoint(
            x: (freeX * min(max(settings.alignment.x, 0), 1)).rounded(),
            y: (freeY * min(max(settings.alignment.y, 0), 1)).rounded()
        )
        canvasSize = canvas
        frame = CGRect(origin: origin, size: frameSize)
        imageRect = CGRect(x: Double(origin.x) + inset, y: Double(origin.y) + inset, width: Double(imageSize.width), height: Double(imageSize.height))
    }

    /// The region inside `rect` to show when auto-balancing: the content plus equal margins taken
    /// from the screenshot's smallest margin, so lopsided whitespace is trimmed evenly.
    public static func balancedRegion(content: CGRect, within rect: CGRect) -> CGRect {
        guard !content.isNull, !content.isEmpty, rect.contains(content) else { return rect }
        let margin = min(content.minX - rect.minX, rect.maxX - content.maxX, content.minY - rect.minY, rect.maxY - content.maxY)
        return content.insetBy(dx: -margin, dy: -margin)
    }
}

/// The user's saved background choices, kept in `Preferences`.
public struct BackgroundLibrary: Codable, Equatable, Sendable {
    public var presets: [BackgroundPreset] = []
    /// Image files added with "+" under Wallpapers.
    public var wallpapers: [URL] = []
    /// Applied when the background panel is first opened for a screenshot.
    public var lastUsed = BackgroundSettings()

    public init() {}

    private enum CodingKeys: String, CodingKey {
        case presets, wallpapers, lastUsed
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        presets = try c.decodeIfPresent([BackgroundPreset].self, forKey: .presets) ?? []
        wallpapers = try c.decodeIfPresent([URL].self, forKey: .wallpapers) ?? []
        lastUsed = try c.decodeIfPresent(BackgroundSettings.self, forKey: .lastUsed) ?? BackgroundSettings()
    }
}
