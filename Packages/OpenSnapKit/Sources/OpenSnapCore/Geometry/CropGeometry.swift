import Foundation
#if canImport(CoreGraphics)
import CoreGraphics // CGRect/CGPoint conformances & helpers on Darwin (Foundation provides them on Linux)
#endif

/// The part of a crop rectangle a drag grabbed: a corner or edge to resize, or the inside to move it.
public enum CropHandle: CaseIterable, Equatable, Sendable {
    case topLeft, top, topRight, right, bottomRight, bottom, bottomLeft, left
    case interior

    public var movesLeftEdge: Bool { [.topLeft, .left, .bottomLeft].contains(self) }
    public var movesRightEdge: Bool { [.topRight, .right, .bottomRight].contains(self) }
    public var movesTopEdge: Bool { [.topLeft, .top, .topRight].contains(self) }
    public var movesBottomEdge: Bool { [.bottomLeft, .bottom, .bottomRight].contains(self) }

    /// Where the handle sits on `rect`, for drawing. `nil` for `.interior`.
    public func position(in rect: CGRect) -> CGPoint? {
        switch self {
        case .topLeft: CGPoint(x: rect.minX, y: rect.minY)
        case .top: CGPoint(x: rect.midX, y: rect.minY)
        case .topRight: CGPoint(x: rect.maxX, y: rect.minY)
        case .right: CGPoint(x: rect.maxX, y: rect.midY)
        case .bottomRight: CGPoint(x: rect.maxX, y: rect.maxY)
        case .bottom: CGPoint(x: rect.midX, y: rect.maxY)
        case .bottomLeft: CGPoint(x: rect.minX, y: rect.maxY)
        case .left: CGPoint(x: rect.minX, y: rect.midY)
        case .interior: nil
        }
    }
}

/// Hit testing and resizing for the editor's crop rectangle. Coordinates are image pixels with a
/// top-left origin, so `minY` is the top edge.
public enum CropGeometry {
    /// The smallest crop, in pixels, a drag can produce.
    public static let minimumSize: CGFloat = 4

    /// The handle under `point`, or `nil` if the point is outside `rect` (beyond `tolerance`).
    /// Edges win over the interior so a crop that fills the image can still be resized.
    public static func handle(at point: CGPoint, in rect: CGRect, tolerance: CGFloat) -> CropHandle? {
        let grown = rect.insetBy(dx: -tolerance, dy: -tolerance)
        guard grown.contains(point) else { return nil }

        let toLeft = abs(point.x - rect.minX), toRight = abs(point.x - rect.maxX)
        let toTop = abs(point.y - rect.minY), toBottom = abs(point.y - rect.maxY)
        // On a crop narrower than two tolerances both edges are "near"; take the closer one.
        let left = toLeft <= tolerance && toLeft <= toRight
        let right = toRight <= tolerance && !left
        let top = toTop <= tolerance && toTop <= toBottom
        let bottom = toBottom <= tolerance && !top

        switch (left, right, top, bottom) {
        case (true, _, true, _): return .topLeft
        case (_, true, true, _): return .topRight
        case (true, _, _, true): return .bottomLeft
        case (_, true, _, true): return .bottomRight
        case (true, _, _, _): return .left
        case (_, true, _, _): return .right
        case (_, _, true, _): return .top
        case (_, _, _, true): return .bottom
        default: return rect.contains(point) ? .interior : nil
        }
    }

    /// `rect` after dragging `handle` by `delta`, kept inside `bounds` and at least `minimumSize`
    /// on each side. Edges stop at the opposite edge instead of flipping over it. Moving the
    /// interior keeps the size and slides along the bounds.
    public static func adjust(
        _ rect: CGRect,
        handle: CropHandle,
        by delta: CGSize,
        within bounds: CGRect,
        minimumSize: CGFloat = minimumSize
    ) -> CGRect {
        if handle == .interior {
            let x = min(max(rect.minX + delta.width, bounds.minX), bounds.maxX - rect.width)
            let y = min(max(rect.minY + delta.height, bounds.minY), bounds.maxY - rect.height)
            return CGRect(x: x, y: y, width: rect.width, height: rect.height)
        }

        var minX = rect.minX, maxX = rect.maxX, minY = rect.minY, maxY = rect.maxY
        if handle.movesLeftEdge { minX = min(max(minX + delta.width, bounds.minX), maxX - minimumSize) }
        if handle.movesRightEdge { maxX = max(min(maxX + delta.width, bounds.maxX), minX + minimumSize) }
        if handle.movesTopEdge { minY = min(max(minY + delta.height, bounds.minY), maxY - minimumSize) }
        if handle.movesBottomEdge { maxY = max(min(maxY + delta.height, bounds.maxY), minY + minimumSize) }
        return CGRect(x: minX, y: minY, width: maxX - minX, height: maxY - minY)
    }

    /// `rect` clipped to `bounds` and snapped to whole pixels, or `nil` if nothing is left.
    public static func normalized(_ rect: CGRect, within bounds: CGRect) -> CGRect? {
        let clipped = rect.standardized.intersection(bounds)
        guard !clipped.isNull else { return nil }
        let minX = clipped.minX.rounded(), maxX = clipped.maxX.rounded()
        let minY = clipped.minY.rounded(), maxY = clipped.maxY.rounded()
        guard maxX - minX >= 1, maxY - minY >= 1 else { return nil }
        return CGRect(x: minX, y: minY, width: maxX - minX, height: maxY - minY)
    }
}
