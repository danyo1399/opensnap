import Foundation

/// Per-tool style settings stored in point units (scale-independent), so they apply cleanly across
/// 1x and Retina captures.
public struct ToolStylePreset: Codable, Equatable, Sendable {
    public var color: RGBAColor = .red
    /// Stroke width in points.
    public var lineWidth: Double = 3
    public var isFilled: Bool = false
    /// Font size in points.
    public var fontSize: Double = 18
    public var arrowStyle: ArrowStyle = .filled

    public init(
        color: RGBAColor = .red,
        lineWidth: Double = 3,
        isFilled: Bool = false,
        fontSize: Double = 18,
        arrowStyle: ArrowStyle = .filled
    ) {
        self.color = color
        self.lineWidth = lineWidth
        self.isFilled = isFilled
        self.fontSize = fontSize
        self.arrowStyle = arrowStyle
    }

    private enum CodingKeys: String, CodingKey {
        case color, lineWidth, isFilled, fontSize, arrowStyle
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let defaults = ToolStylePreset()
        color = try container.decodeIfPresent(RGBAColor.self, forKey: .color) ?? defaults.color
        lineWidth = try container.decodeIfPresent(Double.self, forKey: .lineWidth) ?? defaults.lineWidth
        isFilled = try container.decodeIfPresent(Bool.self, forKey: .isFilled) ?? defaults.isFilled
        fontSize = try container.decodeIfPresent(Double.self, forKey: .fontSize) ?? defaults.fontSize
        arrowStyle = try container.decodeIfPresent(ArrowStyle.self, forKey: .arrowStyle) ?? defaults.arrowStyle
    }

    /// Converts these point-based settings into image-pixel `AnnotationStyle` for a capture at `scale`.
    public func annotationStyle(scale: Double) -> AnnotationStyle {
        let factor = max(scale, 1)
        return AnnotationStyle(
            color: color,
            lineWidth: lineWidth * factor,
            isFilled: isFilled,
            fontSize: fontSize * factor,
            arrowStyle: arrowStyle
        )
    }

    /// Converts an image-pixel `AnnotationStyle` from a capture at `scale` into point-based settings.
    public static func from(_ style: AnnotationStyle, scale: Double) -> ToolStylePreset {
        let factor = max(scale, 1)
        return ToolStylePreset(
            color: style.color,
            lineWidth: style.lineWidth / factor,
            isFilled: style.isFilled,
            fontSize: style.fontSize / factor,
            arrowStyle: style.arrowStyle
        )
    }
}

/// Persisted entry for a single tool's style. Stored as an array in `AnnotationPreferences` so
/// `PreferencesStore.deepMerge` never drops dynamic dictionary keys absent from defaults.
public struct ToolStyleEntry: Codable, Equatable, Sendable {
    public var tool: String
    public var style: ToolStylePreset

    public init(tool: String, style: ToolStylePreset) {
        self.tool = tool
        self.style = style
    }
}

/// Persistent annotation editor preferences (remembered per-tool styles and color inspector format).
public struct AnnotationPreferences: Codable, Equatable, Sendable {
    public var toolStyles: [ToolStyleEntry] = []
    public var colorInspectorFormat: ColorFormat = .hex

    public init(toolStyles: [ToolStyleEntry] = [], colorInspectorFormat: ColorFormat = .hex) {
        self.toolStyles = toolStyles
        self.colorInspectorFormat = colorInspectorFormat
    }

    private enum CodingKeys: String, CodingKey {
        case toolStyles, colorInspectorFormat
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let defaults = AnnotationPreferences()
        toolStyles = try container.decodeIfPresent([ToolStyleEntry].self, forKey: .toolStyles) ?? defaults.toolStyles
        colorInspectorFormat = try container.decodeIfPresent(ColorFormat.self, forKey: .colorInspectorFormat) ?? defaults.colorInspectorFormat
    }

    public func style(for toolKey: String) -> ToolStylePreset {
        toolStyles.first(where: { $0.tool == toolKey })?.style ?? Self.defaultStyle(for: toolKey)
    }

    public mutating func setStyle(_ style: ToolStylePreset, for toolKey: String) {
        if let index = toolStyles.firstIndex(where: { $0.tool == toolKey }) {
            toolStyles[index].style = style
        } else {
            toolStyles.append(ToolStyleEntry(tool: toolKey, style: style))
        }
    }

    public static func defaultStyle(for toolKey: String) -> ToolStylePreset {
        switch toolKey {
        case "highlight":
            ToolStylePreset(color: .yellow)
        default:
            ToolStylePreset()
        }
    }
}
