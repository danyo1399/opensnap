import Foundation
#if canImport(CoreGraphics)
import CoreGraphics // CGRect/CGPoint conformances & helpers on Darwin (Foundation provides them on Linux)
#endif

public enum ArrowGeometry {
    public struct Head: Equatable {
        public var tip: CGPoint
        public var left: CGPoint
        public var right: CGPoint
        /// Where the shaft should end so its round cap doesn't poke through the head.
        public var base: CGPoint
    }

    /// Head length relative to the stroke width, and its floor so thin arrows still read as arrows.
    static let headLengthFactor = 6.0
    static let minimumHeadLength = 20.0
    /// Head half-width as a fraction of its length (about 29° each side of the shaft).
    static let headWidthRatio = 0.55
    /// Where the shaft meets the head, as a fraction of the head length from the tip. Less than 1,
    /// so the barbs sweep back past the shaft.
    static let neckRatio = 0.72

    static func headSize(lineWidth: Double, arrowLength: Double, maximumShare: Double) -> Double {
        min(max(lineWidth * headLengthFactor, minimumHeadLength), max(arrowLength * maximumShare, 1))
    }

    /// Arrow head triangle for an arrow from `start` to `end`, scaled with the stroke width.
    public static func head(from start: CGPoint, to end: CGPoint, lineWidth: Double) -> Head {
        let dx = Double(end.x - start.x)
        let dy = Double(end.y - start.y)
        let length = (dx * dx + dy * dy).squareRoot()
        let headLength = headSize(lineWidth: lineWidth, arrowLength: length, maximumShare: 0.6)
        let spread = atan(headWidthRatio)
        let angle = atan2(dy, dx)

        func point(_ theta: Double, _ distance: Double) -> CGPoint {
            CGPoint(x: Double(end.x) - distance * cos(theta), y: Double(end.y) - distance * sin(theta))
        }

        return Head(
            tip: end,
            left: point(angle - spread, headLength),
            right: point(angle + spread, headLength),
            base: point(angle, headLength * cos(spread) * 0.9)
        )
    }

    /// Closed outline of a solid arrow, to be filled: a shaft that widens from a thin rounded tail to
    /// a large head with swept-back barbs. With `doubleHeaded`, the shaft keeps one width and both ends
    /// get a head.
    public static func outline(from start: CGPoint, to end: CGPoint, lineWidth: Double, doubleHeaded: Bool = false) -> [CGPoint] {
        let dx = Double(end.x - start.x)
        let dy = Double(end.y - start.y)
        let length = (dx * dx + dy * dy).squareRoot()
        guard length > 0.001 else { return [] }

        // Unit vector along the arrow and its left-hand normal.
        let ux = dx / length, uy = dy / length
        let nx = -uy, ny = ux
        func at(_ distance: Double, _ offset: Double) -> CGPoint {
            CGPoint(x: Double(start.x) + ux * distance + nx * offset, y: Double(start.y) + uy * distance + ny * offset)
        }

        let headLength = headSize(lineWidth: lineWidth, arrowLength: length, maximumShare: doubleHeaded ? 0.45 : 0.6)
        let headHalfWidth = headLength * headWidthRatio
        let neckLength = headLength * neckRatio
        let neckHalfWidth = min(lineWidth * 0.6, headHalfWidth * 0.6)

        // Tip end, going round from the left side of the shaft.
        var points = [
            at(length - neckLength, neckHalfWidth),
            at(length - headLength, headHalfWidth),
            at(length, 0),
            at(length - headLength, -headHalfWidth),
            at(length - neckLength, -neckHalfWidth),
        ]

        if doubleHeaded {
            points += [
                at(neckLength, -neckHalfWidth),
                at(headLength, -headHalfWidth),
                at(0, 0),
                at(headLength, headHalfWidth),
                at(neckLength, neckHalfWidth),
            ]
        } else {
            // Round tail: a half circle from the right side, round the back, to the left side.
            let tailRadius = min(lineWidth * 0.25, neckHalfWidth)
            let segments = 12
            for i in 0...segments {
                let theta = Double.pi * Double(i) / Double(segments)
                let along = -sin(theta) * tailRadius
                let across = -cos(theta) * tailRadius
                points.append(at(along, across))
            }
        }
        return points
    }
}
