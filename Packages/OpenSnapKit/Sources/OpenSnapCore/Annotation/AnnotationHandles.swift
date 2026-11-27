import Foundation
#if canImport(CoreGraphics)
import CoreGraphics // CGRect/CGPoint conformances & helpers on Darwin (Foundation provides them on Linux)
#endif

/// A grab point on a selected annotation.
public enum AnnotationHandle: Equatable, Sendable {
    /// A corner or edge of a box-shaped annotation (never `.interior`).
    case box(CropHandle)
    /// The start or end point of a line or arrow.
    case start
    case end
}

public extension Annotation {
    /// The box that resize handles sit on: the shape's own geometry, without stroke padding.
    /// `nil` for shapes that are not resized by box handles.
    var handleFrame: CGRect? {
        switch shape {
        case let .rectangle(r), let .ellipse(r), let .highlight(r), let .pixelate(r), let .blur(r), let .spotlight(r), let .image(_, r):
            return r
        case let .freehand(points):
            guard let first = points.first else { return nil }
            return points.dropFirst().reduce(CGRect(origin: first, size: .zero)) { $0.union(CGRect(origin: $1, size: .zero)) }
        case .arrow, .line, .text, .counter:
            return nil
        }
    }

    /// Every handle with its position, in drawing order. Text and counters have none: they are
    /// sized with the style's font size.
    var handles: [(handle: AnnotationHandle, position: CGPoint)] {
        switch shape {
        case let .arrow(from, to), let .line(from, to):
            return [(.start, from), (.end, to)]
        default:
            guard let frame = handleFrame else { return [] }
            return CropHandle.allCases.compactMap { box in
                box.position(in: frame).map { (AnnotationHandle.box(box), $0) }
            }
        }
    }

    /// The handle within `tolerance` of `point`, preferring the closest.
    func handle(at point: CGPoint, tolerance: Double) -> AnnotationHandle? {
        handles
            .map { (handle: $0.handle, distance: hypot(Double($0.position.x - point.x), Double($0.position.y - point.y))) }
            .filter { $0.distance <= tolerance }
            .min { $0.distance < $1.distance }?
            .handle
    }

    /// The annotation after dragging `handle` by `delta`. Box handles may be dragged past the
    /// opposite edge; the shape then flips instead of collapsing.
    func resized(_ handle: AnnotationHandle, by delta: CGSize) -> Annotation {
        var copy = self
        switch (handle, shape) {
        case let (.start, .arrow(from, to)): copy.shape = .arrow(from: from.offset(by: delta), to: to)
        case let (.end, .arrow(from, to)): copy.shape = .arrow(from: from, to: to.offset(by: delta))
        case let (.start, .line(from, to)): copy.shape = .line(from: from.offset(by: delta), to: to)
        case let (.end, .line(from, to)): copy.shape = .line(from: from, to: to.offset(by: delta))
        case let (.box(box), _):
            guard let frame = handleFrame else { return self }
            let target = Self.resize(frame, box, by: delta)
            switch shape {
            case .rectangle: copy.shape = .rectangle(target)
            case .ellipse: copy.shape = .ellipse(target)
            case .highlight: copy.shape = .highlight(target)
            case .pixelate: copy.shape = .pixelate(target)
            case .blur: copy.shape = .blur(target)
            case .spotlight: copy.shape = .spotlight(target)
            case let .image(id, _):
                // Corners keep the picture's proportions; edges stretch it.
                let isCorner = [.topLeft, .topRight, .bottomLeft, .bottomRight].contains(box)
                copy.shape = .image(id, isCorner ? Self.keepingAspect(target, of: frame, anchor: box) : target)
            case let .freehand(points): copy.shape = .freehand(points.map { Self.map($0, from: frame, to: target) })
            default: return self
            }
        default:
            return self
        }
        return copy
    }

    /// `target` shrunk to `original`'s aspect ratio, staying pinned at the corner opposite `handle`.
    private static func keepingAspect(_ target: CGRect, of original: CGRect, anchor handle: CropHandle) -> CGRect {
        guard original.width > 0, original.height > 0 else { return target }
        // Follow whichever side the drag changed more.
        let fx = target.width / original.width, fy = target.height / original.height
        let factor = abs(fx - 1) >= abs(fy - 1) ? fx : fy
        let size = CGSize(width: original.width * factor, height: original.height * factor)
        let x = handle.movesLeftEdge ? original.maxX - size.width : original.minX
        let y = handle.movesTopEdge ? original.maxY - size.height : original.minY
        return CGRect(origin: CGPoint(x: x, y: y), size: size)
    }

    private static func resize(_ rect: CGRect, _ handle: CropHandle, by delta: CGSize) -> CGRect {
        var minX = rect.minX, maxX = rect.maxX, minY = rect.minY, maxY = rect.maxY
        if handle.movesLeftEdge { minX += delta.width }
        if handle.movesRightEdge { maxX += delta.width }
        if handle.movesTopEdge { minY += delta.height }
        if handle.movesBottomEdge { maxY += delta.height }
        return ScreenGeometry.rect(from: CGPoint(x: minX, y: minY), to: CGPoint(x: maxX, y: maxY))
    }

    /// Maps a point from one frame to another, keeping its relative position. A flat frame (all
    /// points on one line) keeps that coordinate and only moves with the frame.
    private static func map(_ point: CGPoint, from old: CGRect, to new: CGRect) -> CGPoint {
        func axis(_ value: CGFloat, _ oldMin: CGFloat, _ oldSize: CGFloat, _ newMin: CGFloat, _ newSize: CGFloat) -> CGFloat {
            oldSize == 0 ? value - oldMin + newMin : newMin + (value - oldMin) / oldSize * newSize
        }
        return CGPoint(
            x: axis(point.x, old.minX, old.width, new.minX, new.width),
            y: axis(point.y, old.minY, old.height, new.minY, new.height)
        )
    }
}

extension CGPoint {
    func offset(by delta: CGSize) -> CGPoint { CGPoint(x: x + delta.width, y: y + delta.height) }
}
