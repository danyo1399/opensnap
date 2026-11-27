import AppKit
import Foundation
import OpenSnapCore

public enum AnnotationTool: String, CaseIterable, Identifiable {
    case select
    case crop
    case rectangle
    case filledRectangle
    case ellipse
    case line
    case arrow
    case text
    case pixelate
    case blur
    case spotlight
    case counter
    case freehand
    case highlight
    case colorInspector

    public var id: String { rawValue }

    /// The tools in the drawing toolbar. Crop has its own button.
    public static var drawingTools: [AnnotationTool] { allCases.filter { $0 != .crop } }

    public var title: String {
        switch self {
        case .select: "Select"
        case .crop: "Crop"
        case .rectangle: "Rectangle"
        case .filledRectangle: "Filled Rectangle"
        case .ellipse: "Ellipse"
        case .line: "Line"
        case .arrow: "Arrow"
        case .text: "Text"
        case .pixelate: "Pixelate"
        case .blur: "Blur"
        case .spotlight: "Spotlight"
        case .counter: "Counter"
        case .freehand: "Pen"
        case .highlight: "Highlighter"
        case .colorInspector: "Color Inspector"
        }
    }

    /// SF Symbol name.
    public var systemImage: String {
        switch self {
        case .select: "cursorarrow"
        case .crop: "crop"
        case .rectangle: "rectangle"
        case .filledRectangle: "rectangle.fill"
        case .ellipse: "circle"
        case .line: "line.diagonal"
        case .arrow: "arrow.up.right"
        case .text: "textformat"
        case .pixelate: "checkerboard.rectangle"
        case .blur: "drop"
        case .spotlight: "flashlight.on.fill"
        case .counter: "1.circle"
        case .freehand: "pencil"
        case .highlight: "highlighter"
        case .colorInspector: "eyedropper"
        }
    }

    /// Single-key shortcut that selects this tool when not typing in a text field.
    public var shortcutKey: Character {
        switch self {
        case .select: "v"
        case .crop: "c"
        case .rectangle: "r"
        case .filledRectangle: "f"
        case .ellipse: "o"
        case .line: "l"
        case .arrow: "a"
        case .text: "t"
        case .pixelate: "x"
        case .blur: "b"
        case .spotlight: "s"
        case .counter: "n"
        case .freehand: "p"
        case .highlight: "h"
        case .colorInspector: "e"
        }
    }

    /// Whether this tool saves and restores its own style settings across tool switches and sessions.
    public var remembersStyle: Bool {
        switch self {
        case .select, .crop, .colorInspector, .pixelate, .blur, .spotlight:
            false
        case .rectangle, .filledRectangle, .ellipse, .line, .arrow, .text, .counter, .freehand, .highlight:
            true
        }
    }

    /// Maps an existing annotation's shape back to the tool whose style preference it represents.
    public static func styleTool(for shape: AnnotationShape) -> AnnotationTool? {
        switch shape {
        case .arrow: .arrow
        case .line: .line
        case .rectangle: .rectangle
        case .ellipse: .ellipse
        case .highlight: .highlight
        case .text: .text
        case .counter: .counter
        case .freehand: .freehand
        case .pixelate, .blur, .spotlight, .image: nil
        }
    }

    /// Uppercase key label for tooltips (e.g. `"A"`).
    public var shortcutDisplay: String {
        String(shortcutKey).uppercased()
    }

    /// Tooltip text including the tool's title and shortcut (e.g. `"Arrow (A)"`).
    public var helpText: String {
        "\(title) (\(shortcutDisplay))"
    }

    /// Returns the tool mapped to `key` (case-insensitive), if any.
    public static func tool(forShortcutKey key: String) -> AnnotationTool? {
        guard key.count == 1 else { return nil }
        let lowered = key.lowercased()
        return allCases.first { String($0.shortcutKey) == lowered }
    }
}

/// Unmodified single-key shortcuts for every tool in the annotation editor toolbar.
public enum AnnotationEditorShortcut: Equatable {
    case tool(AnnotationTool)
    case addImage
    case toggleBackground

    /// All defined single-key shortcuts in the editor.
    public static var allCases: [AnnotationEditorShortcut] {
        AnnotationTool.allCases.map(Self.tool) + [.addImage, .toggleBackground]
    }

    public var key: Character {
        switch self {
        case let .tool(tool): tool.shortcutKey
        case .addImage: "i"
        case .toggleBackground: "g"
        }
    }

    /// Uppercase key label for tooltips.
    public var displayKey: String {
        String(key).uppercased()
    }

    /// Resolves a key press into a tool shortcut when no modifier keys (⌘, ⌥, ⌃, ⇧) are held.
    public static func match(characters: String?, modifiers: NSEvent.ModifierFlags) -> AnnotationEditorShortcut? {
        guard modifiers.intersection([.command, .option, .control, .shift]).isEmpty,
              let characters, characters.count == 1
        else { return nil }
        let lowered = characters.lowercased()
        if let tool = AnnotationTool.tool(forShortcutKey: lowered) {
            return .tool(tool)
        }
        switch lowered {
        case String(Self.addImage.key): return .addImage
        case String(Self.toggleBackground.key): return .toggleBackground
        default: return nil
        }
    }
}
