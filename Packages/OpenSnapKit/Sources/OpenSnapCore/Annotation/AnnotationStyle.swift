import Foundation

/// sRGB color with components in 0...1. Kept framework-free so the model builds anywhere.
public struct RGBAColor: Codable, Hashable, Sendable {
    public var red: Double
    public var green: Double
    public var blue: Double
    public var alpha: Double

    public init(red: Double, green: Double, blue: Double, alpha: Double = 1) {
        self.red = red
        self.green = green
        self.blue = blue
        self.alpha = alpha
    }

    public func withAlpha(_ alpha: Double) -> RGBAColor {
        RGBAColor(red: red, green: green, blue: blue, alpha: alpha)
    }

    public static let red = RGBAColor(red: 0.96, green: 0.26, blue: 0.21)
    public static let orange = RGBAColor(red: 1.0, green: 0.58, blue: 0.0)
    public static let yellow = RGBAColor(red: 1.0, green: 0.84, blue: 0.0)
    public static let green = RGBAColor(red: 0.20, green: 0.78, blue: 0.35)
    public static let blue = RGBAColor(red: 0.0, green: 0.48, blue: 1.0)
    public static let purple = RGBAColor(red: 0.69, green: 0.32, blue: 0.87)
    public static let black = RGBAColor(red: 0, green: 0, blue: 0)
    public static let white = RGBAColor(red: 1, green: 1, blue: 1)

    public static let palette: [RGBAColor] = [.red, .orange, .yellow, .green, .blue, .purple, .black, .white]

    public var rgbComponents: (red: Int, green: Int, blue: Int) {
        func channel(_ value: Double) -> Int {
            Int((min(max(value, 0), 1) * 255).rounded())
        }
        return (channel(red), channel(green), channel(blue))
    }

    public var hexString: String {
        let c = rgbComponents
        return String(format: "#%02X%02X%02X", c.red, c.green, c.blue)
    }

    public var rgbString: String {
        let c = rgbComponents
        return "rgb(\(c.red), \(c.green), \(c.blue))"
    }

    public var hslComponents: (hue: Int, saturation: Int, lightness: Int) {
        let r = min(max(red, 0), 1)
        let g = min(max(green, 0), 1)
        let b = min(max(blue, 0), 1)
        let maxC = max(r, g, b)
        let minC = min(r, g, b)
        let delta = maxC - minC
        let l = (maxC + minC) / 2

        let s: Double
        if delta == 0 {
            s = 0
        } else {
            s = delta / (1 - abs(2 * l - 1))
        }

        var h: Double = 0
        if delta > 0 {
            if maxC == r {
                h = 60 * (((g - b) / delta).truncatingRemainder(dividingBy: 6))
            } else if maxC == g {
                h = 60 * (((b - r) / delta) + 2)
            } else {
                h = 60 * (((r - g) / delta) + 4)
            }
            if h < 0 { h += 360 }
        }

        var hue = Int(h.rounded())
        if hue == 360 { hue = 0 }
        let sat = Int((min(max(s, 0), 1) * 100).rounded())
        let light = Int((min(max(l, 0), 1) * 100).rounded())
        return (hue, sat, light)
    }

    public var hslString: String {
        let c = hslComponents
        return "hsl(\(c.hue), \(c.saturation)%, \(c.lightness)%)"
    }

    public func formatted(as format: ColorFormat) -> String {
        switch format {
        case .hex: hexString
        case .rgb: rgbString
        case .hsl: hslString
        }
    }
}

/// Display / copy format for the pixel Color Inspector.
public enum ColorFormat: String, Codable, CaseIterable, Sendable {
    case hex
    case rgb
    case hsl

    public var title: String {
        switch self {
        case .hex: "HEX"
        case .rgb: "RGB"
        case .hsl: "HSL"
        }
    }
}

/// How an arrow's head is drawn.
public enum ArrowStyle: String, Codable, CaseIterable, Sendable {
    /// A shaft that widens from a thin round tail into a large solid head.
    case filled
    /// Open "V" head.
    case open
    /// Solid heads at both ends.
    case double
    /// A line that widens from a point at the start to a solid head.
    case tapered

    public var title: String {
        switch self {
        case .filled: "Filled"
        case .open: "Open"
        case .double: "Double-headed"
        case .tapered: "Tapered"
        }
    }
}

public struct AnnotationStyle: Codable, Equatable, Sendable {
    public var color: RGBAColor = .red
    /// Stroke width in image pixels.
    public var lineWidth: Double = 6
    public var isFilled: Bool = false
    /// Font size in image pixels, also used to size counter badges.
    public var fontSize: Double = 32
    public var arrowStyle: ArrowStyle = .filled

    public init() {}

    public init(color: RGBAColor, lineWidth: Double = 6, isFilled: Bool = false, fontSize: Double = 32, arrowStyle: ArrowStyle = .filled) {
        self.color = color
        self.lineWidth = lineWidth
        self.isFilled = isFilled
        self.fontSize = fontSize
        self.arrowStyle = arrowStyle
    }

    private enum CodingKeys: String, CodingKey {
        case color, lineWidth, isFilled, fontSize, arrowStyle
    }

    /// Missing keys fall back to the defaults, so documents from older versions still open.
    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let defaults = AnnotationStyle()
        color = try container.decodeIfPresent(RGBAColor.self, forKey: .color) ?? defaults.color
        lineWidth = try container.decodeIfPresent(Double.self, forKey: .lineWidth) ?? defaults.lineWidth
        isFilled = try container.decodeIfPresent(Bool.self, forKey: .isFilled) ?? defaults.isFilled
        fontSize = try container.decodeIfPresent(Double.self, forKey: .fontSize) ?? defaults.fontSize
        arrowStyle = try container.decodeIfPresent(ArrowStyle.self, forKey: .arrowStyle) ?? defaults.arrowStyle
    }
}
