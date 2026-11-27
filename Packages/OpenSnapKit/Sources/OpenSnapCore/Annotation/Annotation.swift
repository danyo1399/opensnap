import Foundation
#if canImport(CoreGraphics)
import CoreGraphics // CGRect/CGPoint conformances & helpers on Darwin (Foundation provides them on Linux)
#endif

/// The geometry of one annotation. All coordinates are in image pixels with a top-left origin.
public enum AnnotationShape: Codable, Equatable {
    case arrow(from: CGPoint, to: CGPoint)
    case line(from: CGPoint, to: CGPoint)
    case rectangle(CGRect)
    case ellipse(CGRect)
    /// Translucent marker over a region.
    case highlight(CGRect)
    /// Mosaic over a region of the underlying image, for hiding sensitive content.
    case pixelate(CGRect)
    case blur(CGRect)
    /// Dims everything except this region.
    case spotlight(CGRect)
    case text(String, at: CGPoint)
    /// Numbered step badge ("1", "2", ...).
    case counter(Int, at: CGPoint)
    case freehand([CGPoint])
    /// An added picture (stored in `AnnotationDocument.images` under this ID), drawn into `rect`.
    case image(UUID, CGRect)
}

public struct Annotation: Codable, Equatable, Identifiable {
    public var id: UUID
    public var shape: AnnotationShape
    public var style: AnnotationStyle

    public init(id: UUID = UUID(), shape: AnnotationShape, style: AnnotationStyle) {
        self.id = id
        self.shape = shape
        self.style = style
    }

    /// Approximate bounds used for hit testing and selection outlines.
    public var bounds: CGRect {
        let pad = style.lineWidth / 2
        switch shape {
        case let .arrow(from, to), let .line(from, to):
            return ScreenGeometry.rect(from: from, to: to).insetBy(dx: -pad, dy: -pad)
        case let .rectangle(rect), let .ellipse(rect):
            return rect.insetBy(dx: -pad, dy: -pad)
        case let .highlight(rect), let .pixelate(rect), let .blur(rect), let .spotlight(rect), let .image(_, rect):
            return rect
        case let .text(string, origin):
            return CGRect(origin: origin, size: Self.estimatedTextSize(string, fontSize: style.fontSize))
        case let .counter(_, center):
            let radius = Self.counterRadius(fontSize: style.fontSize)
            return CGRect(x: center.x - radius, y: center.y - radius, width: radius * 2, height: radius * 2)
        case let .freehand(points):
            guard let first = points.first else { return .null }
            return points.dropFirst()
                .reduce(CGRect(origin: first, size: .zero)) { $0.union(CGRect(origin: $1, size: .zero)) }
                .insetBy(dx: -pad, dy: -pad)
        }
    }

    public func translated(by offset: CGSize) -> Annotation {
        func move(_ p: CGPoint) -> CGPoint { CGPoint(x: p.x + offset.width, y: p.y + offset.height) }
        func move(_ r: CGRect) -> CGRect { r.offsetBy(dx: offset.width, dy: offset.height) }

        var copy = self
        switch shape {
        case let .arrow(from, to): copy.shape = .arrow(from: move(from), to: move(to))
        case let .line(from, to): copy.shape = .line(from: move(from), to: move(to))
        case let .rectangle(r): copy.shape = .rectangle(move(r))
        case let .ellipse(r): copy.shape = .ellipse(move(r))
        case let .highlight(r): copy.shape = .highlight(move(r))
        case let .pixelate(r): copy.shape = .pixelate(move(r))
        case let .blur(r): copy.shape = .blur(move(r))
        case let .spotlight(r): copy.shape = .spotlight(move(r))
        case let .image(id, r): copy.shape = .image(id, move(r))
        case let .text(s, p): copy.shape = .text(s, at: move(p))
        case let .counter(n, p): copy.shape = .counter(n, at: move(p))
        case let .freehand(points): copy.shape = .freehand(points.map(move))
        }
        return copy
    }

    /// Whether the shape is big enough to keep after a drag (filters out accidental clicks).
    public var isSignificant: Bool {
        switch shape {
        case .text, .counter: return true
        case let .freehand(points): return points.count > 1
        default:
            let b = bounds.insetBy(dx: style.lineWidth / 2, dy: style.lineWidth / 2)
            return max(b.width, b.height) >= 3
        }
    }

    public static func counterRadius(fontSize: Double) -> Double { fontSize * 0.75 }

    /// Rough text metrics so hit testing works without a text layout engine.
    /// The renderer measures properly; this only needs to be in the right ballpark.
    public static func estimatedTextSize(_ string: String, fontSize: Double) -> CGSize {
        let lines = string.split(separator: "\n", omittingEmptySubsequences: false)
        let longest = lines.map(\.count).max() ?? 0
        return CGSize(width: Double(longest) * fontSize * 0.6, height: Double(max(lines.count, 1)) * fontSize * 1.25)
    }
}
