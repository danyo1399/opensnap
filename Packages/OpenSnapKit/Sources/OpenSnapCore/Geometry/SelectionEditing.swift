import Foundation
#if canImport(CoreGraphics)
import CoreGraphics
#endif

/// One of the eight grab points on an editable selection.
public enum SelectionHandle: CaseIterable, Sendable {
    case topLeft, top, topRight, right, bottomRight, bottom, bottomLeft, left

    var movesMinX: Bool { self == .topLeft || self == .left || self == .bottomLeft }
    var movesMaxX: Bool { self == .topRight || self == .right || self == .bottomRight }
    var movesMinY: Bool { self == .topLeft || self == .top || self == .topRight }
    var movesMaxY: Bool { self == .bottomLeft || self == .bottom || self == .bottomRight }

    public var isCorner: Bool { (movesMinX || movesMaxX) && (movesMinY || movesMaxY) }
}

public struct AspectRatioPreset: Equatable, Sendable {
    public let title: String
    /// Width divided by height.
    public let ratio: CGFloat

    public init(title: String, ratio: CGFloat) {
        self.title = title
        self.ratio = ratio
    }
}

/// Where a floating control panel goes relative to a selection.
public enum PanelPlacement: Sendable {
    /// Centred inside the selection when it fits, otherwise below / above it.
    case insideIfRoom
    /// Below the selection, otherwise above it, otherwise inside along its bottom edge.
    case outside
}

/// Geometry for an adjustable selection rectangle (move, resize from handles, typed sizes,
/// aspect ratios, panel placement).
///
/// Everything here uses display-local points with a **top-left origin** (y grows downwards), the
/// same space as `ScreenGeometry.displayLocalRect` and a flipped `NSView` covering the display.
public enum SelectionEditing {
    public static let minimumSize = CGSize(width: 16, height: 16)

    /// Common recording sizes, in points.
    public static let sizePresets: [CGSize] = [
        CGSize(width: 640, height: 480),
        CGSize(width: 800, height: 600),
        CGSize(width: 1024, height: 768),
        CGSize(width: 1280, height: 720),
        CGSize(width: 1920, height: 1080),
    ]

    /// Common aspect ratios.
    public static let aspectRatioPresets: [AspectRatioPreset] = [
        AspectRatioPreset(title: "16:9", ratio: 16.0 / 9.0),
        AspectRatioPreset(title: "4:3", ratio: 4.0 / 3.0),
        AspectRatioPreset(title: "1:1", ratio: 1),
        AspectRatioPreset(title: "9:16", ratio: 9.0 / 16.0),
    ]

    // MARK: Handles

    /// The centre point of a handle.
    public static func point(of handle: SelectionHandle, in rect: CGRect) -> CGPoint {
        let x = handle.movesMinX ? rect.minX : handle.movesMaxX ? rect.maxX : rect.midX
        let y = handle.movesMinY ? rect.minY : handle.movesMaxY ? rect.maxY : rect.midY
        return CGPoint(x: x, y: y)
    }

    /// The handle under `point`, if any. Corners win over edges; along an edge, anywhere within
    /// `tolerance` of the edge counts, so the whole border is grabbable.
    public static func handle(at point: CGPoint, in rect: CGRect, tolerance: CGFloat = 8) -> SelectionHandle? {
        guard rect.insetBy(dx: -tolerance, dy: -tolerance).contains(point) else { return nil }
        let nearMinX = abs(point.x - rect.minX) <= tolerance
        let nearMaxX = abs(point.x - rect.maxX) <= tolerance
        let nearMinY = abs(point.y - rect.minY) <= tolerance
        let nearMaxY = abs(point.y - rect.maxY) <= tolerance
        switch (nearMinX, nearMaxX, nearMinY, nearMaxY) {
        case (true, _, true, _): return .topLeft
        case (_, true, true, _): return .topRight
        case (true, _, _, true): return .bottomLeft
        case (_, true, _, true): return .bottomRight
        case (true, _, _, _): return .left
        case (_, true, _, _): return .right
        case (_, _, true, _): return .top
        case (_, _, _, true): return .bottom
        default: return nil
        }
    }

    // MARK: Editing

    /// Drags `handle` to `point`, keeping the opposite edge(s) fixed. The result stays inside
    /// `bounds`, is at least `minimumSize`, and keeps `aspectRatio` (width / height) when given.
    public static func resize(
        _ rect: CGRect,
        handle: SelectionHandle,
        to point: CGPoint,
        within bounds: CGRect,
        aspectRatio: CGFloat? = nil
    ) -> CGRect {
        let p = clamp(point, to: bounds)
        var minX = rect.minX, maxX = rect.maxX, minY = rect.minY, maxY = rect.maxY
        if handle.movesMinX { minX = min(p.x, maxX - minimumSize.width) }
        if handle.movesMaxX { maxX = max(p.x, minX + minimumSize.width) }
        if handle.movesMinY { minY = min(p.y, maxY - minimumSize.height) }
        if handle.movesMaxY { maxY = max(p.y, minY + minimumSize.height) }
        var result = CGRect(x: minX, y: minY, width: maxX - minX, height: maxY - minY)

        if let ratio = aspectRatio, ratio > 0 {
            result = constrain(result, to: ratio, handle: handle, within: bounds)
        }
        return result.intersection(bounds)
    }

    /// Moves `rect` by (`dx`, `dy`), sliding along the edges of `bounds` instead of leaving it.
    public static func move(_ rect: CGRect, dx: CGFloat, dy: CGFloat, within bounds: CGRect) -> CGRect {
        var result = rect.offsetBy(dx: dx, dy: dy)
        result.origin.x = min(max(result.minX, bounds.minX), bounds.maxX - result.width)
        result.origin.y = min(max(result.minY, bounds.minY), bounds.maxY - result.height)
        return result
    }

    /// Resizes `rect` to `size` around its centre, then shifts it back inside `bounds`.
    public static func resized(_ rect: CGRect, to size: CGSize, within bounds: CGRect) -> CGRect {
        let width = min(max(size.width, minimumSize.width), bounds.width)
        let height = min(max(size.height, minimumSize.height), bounds.height)
        let centred = CGRect(x: rect.midX - width / 2, y: rect.midY - height / 2, width: width, height: height)
        return move(centred, dx: 0, dy: 0, within: bounds)
    }

    /// Keeps the width (shrinking if needed to fit `bounds`) and sets the height to match `ratio`.
    public static func applyingAspectRatio(_ ratio: CGFloat, to rect: CGRect, within bounds: CGRect) -> CGRect {
        guard ratio > 0 else { return rect }
        var width = rect.width
        var height = width / ratio
        if height > bounds.height {
            height = bounds.height
            width = height * ratio
        }
        if width > bounds.width {
            width = bounds.width
            height = width / ratio
        }
        return resized(rect, to: CGSize(width: width, height: height), within: bounds)
    }

    /// Rounds the origin and size to whole points so typed and displayed sizes match.
    public static func rounded(_ rect: CGRect) -> CGRect {
        CGRect(x: rect.minX.rounded(), y: rect.minY.rounded(), width: rect.width.rounded(), height: rect.height.rounded())
    }

    // MARK: Panel placement

    /// The frame for a panel of `panelSize` shown beside `selection`: to its right if it fits,
    /// else to its left, else just inside its right edge. Top-aligned with the selection and kept
    /// `margin` inside `bounds`. All rects are display-local with a top-left origin.
    public static func sidePanelFrame(
        size panelSize: CGSize,
        beside selection: CGRect,
        within bounds: CGRect,
        gap: CGFloat = 12,
        margin: CGFloat = 8
    ) -> CGRect {
        let right = selection.maxX + gap
        let left = selection.minX - gap - panelSize.width
        let x: CGFloat
        if right + panelSize.width <= bounds.maxX - margin {
            x = right
        } else if left >= bounds.minX + margin {
            x = left
        } else {
            x = min(selection.maxX, bounds.maxX - margin) - gap - panelSize.width
        }
        let y = min(max(selection.minY, bounds.minY + margin), bounds.maxY - margin - panelSize.height)
        return CGRect(x: max(x, bounds.minX + margin), y: max(y, bounds.minY + margin), width: panelSize.width, height: panelSize.height)
    }

    /// The frame for a panel of `panelSize` attached to `selection`, kept `margin` inside `bounds`.
    public static func panelFrame(
        size panelSize: CGSize,
        for selection: CGRect,
        within bounds: CGRect,
        placement: PanelPlacement,
        gap: CGFloat = 12,
        margin: CGFloat = 8
    ) -> CGRect {
        let x = min(
            max(selection.midX - panelSize.width / 2, bounds.minX + margin),
            bounds.maxX - margin - panelSize.width
        )
        let fitsInside = selection.width >= panelSize.width + 2 * gap && selection.height >= panelSize.height + 2 * gap
        let below = selection.maxY + gap
        let fitsBelow = below + panelSize.height <= bounds.maxY - margin
        let above = selection.minY - gap - panelSize.height
        let fitsAbove = above >= bounds.minY + margin

        let y: CGFloat
        switch placement {
        case .insideIfRoom where fitsInside:
            y = selection.midY - panelSize.height / 2
        case .insideIfRoom, .outside:
            if fitsBelow {
                y = below
            } else if fitsAbove {
                y = above
            } else if placement == .outside {
                y = min(selection.maxY, bounds.maxY) - gap - panelSize.height
            } else {
                y = selection.midY - panelSize.height / 2
            }
        }
        let clampedY = min(max(y, bounds.minY + margin), bounds.maxY - margin - panelSize.height)
        return CGRect(origin: CGPoint(x: x, y: clampedY), size: panelSize)
    }

    // MARK: Private

    private static func clamp(_ point: CGPoint, to bounds: CGRect) -> CGPoint {
        CGPoint(x: min(max(point.x, bounds.minX), bounds.maxX), y: min(max(point.y, bounds.minY), bounds.maxY))
    }

    /// Adjusts a freshly resized rect to `ratio`, anchored on the edges the handle doesn't move.
    private static func constrain(_ rect: CGRect, to ratio: CGFloat, handle: SelectionHandle, within bounds: CGRect) -> CGRect {
        var width = rect.width
        var height = rect.height

        if handle.isCorner {
            if width / height > ratio { width = height * ratio } else { height = width / ratio }
            // Room from the fixed corner towards the dragged one.
            let anchorX = handle.movesMinX ? rect.maxX : rect.minX
            let anchorY = handle.movesMinY ? rect.maxY : rect.minY
            let roomX = handle.movesMinX ? anchorX - bounds.minX : bounds.maxX - anchorX
            let roomY = handle.movesMinY ? anchorY - bounds.minY : bounds.maxY - anchorY
            width = min(width, roomX, roomY * ratio)
            height = width / ratio
            let x = handle.movesMinX ? anchorX - width : anchorX
            let y = handle.movesMinY ? anchorY - height : anchorY
            return CGRect(x: x, y: y, width: width, height: height)
        }

        if handle == .left || handle == .right {
            // Width is driven by the drag; height follows, centred on the old middle.
            let roomY = 2 * min(rect.midY - bounds.minY, bounds.maxY - rect.midY)
            width = min(width, roomY * ratio)
            height = width / ratio
            let x = handle == .left ? rect.maxX - width : rect.minX
            return CGRect(x: x, y: rect.midY - height / 2, width: width, height: height)
        }

        let roomX = 2 * min(rect.midX - bounds.minX, bounds.maxX - rect.midX)
        height = min(height, roomX / ratio)
        width = height * ratio
        let y = handle == .top ? rect.maxY - height : rect.minY
        return CGRect(x: rect.midX - width / 2, y: y, width: width, height: height)
    }
}
