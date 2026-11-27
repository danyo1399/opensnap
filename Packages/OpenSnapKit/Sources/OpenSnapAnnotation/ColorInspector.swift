import AppKit
import CoreGraphics
import OpenSnapCore
import SwiftUI

/// Pixel color sample and surrounding grid captured by the Color Inspector tool.
public struct InspectedPixel: Equatable, Sendable {
    public var pixelPoint: CGPoint
    public var color: RGBAColor
    public var gridSize: Int
    public var samples: [RGBAColor]

    public init(pixelPoint: CGPoint, color: RGBAColor, gridSize: Int = 11, samples: [RGBAColor]) {
        self.pixelPoint = pixelPoint
        self.color = color
        self.gridSize = gridSize
        self.samples = samples
    }
}

/// Samples sRGB pixel colors from a flattened composition image (top-left origin).
public struct PixelSampler: Sendable {
    public let width: Int
    public let height: Int
    private let data: [UInt8]

    public init?(image: CGImage) {
        let w = image.width
        let h = image.height
        guard w > 0, h > 0, let colorSpace = CGColorSpace(name: CGColorSpace.sRGB) else { return nil }
        var buffer = [UInt8](repeating: 0, count: w * h * 4)
        let drawn = buffer.withUnsafeMutableBytes { raw -> Bool in
            guard let context = CGContext(
                data: raw.baseAddress,
                width: w,
                height: h,
                bitsPerComponent: 8,
                bytesPerRow: w * 4,
                space: colorSpace,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            ) else { return false }
            context.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
            return true
        }
        guard drawn else { return nil }
        width = w
        height = h
        data = buffer
    }

    public func color(atX x: Int, y: Int) -> RGBAColor? {
        guard x >= 0, x < width, y >= 0, y < height else { return nil }
        let i = (y * width + x) * 4
        let a = Double(data[i + 3]) / 255
        guard a > 0 else { return RGBAColor(red: 0, green: 0, blue: 0, alpha: 0) }
        // Un-premultiply so RGB components represent true sRGB color values.
        let r = min(max((Double(data[i]) / 255) / a, 0), 1)
        let g = min(max((Double(data[i + 1]) / 255) / a, 0), 1)
        let b = min(max((Double(data[i + 2]) / 255) / a, 0), 1)
        return RGBAColor(red: r, green: g, blue: b, alpha: a)
    }

    public func inspect(at point: CGPoint, gridSize: Int = 11) -> InspectedPixel? {
        let px = Int(floor(point.x))
        let py = Int(floor(point.y))
        guard let centerColor = color(atX: px, y: py) else { return nil }
        let size = max(1, gridSize | 1)
        let half = size / 2
        var samples: [RGBAColor] = []
        samples.reserveCapacity(size * size)
        let transparent = RGBAColor(red: 0, green: 0, blue: 0, alpha: 0)
        for dy in -half...half {
            for dx in -half...half {
                samples.append(color(atX: px + dx, y: py + dy) ?? transparent)
            }
        }
        return InspectedPixel(
            pixelPoint: CGPoint(x: px, y: py),
            color: centerColor,
            gridSize: size,
            samples: samples
        )
    }
}

/// Floating magnifier loupe and color value readout shown while hovering with the Color Inspector.
struct ColorInspectorLoupe: View {
    let pixel: InspectedPixel
    let format: ColorFormat
    let cursorPoint: CGPoint
    let canvasSize: CGSize
    let copiedMessage: String?

    private static let cellSize: CGFloat = 10
    private static let readoutWidth: CGFloat = 148
    private static let readoutHeight: CGFloat = 46

    var body: some View {
        let gridSide = CGFloat(pixel.gridSize) * Self.cellSize
        let loupeWidth = max(gridSide, Self.readoutWidth)
        let loupeHeight = gridSide + 6 + Self.readoutHeight
        let origin = Self.loupeOrigin(
            for: cursorPoint,
            loupeSize: CGSize(width: loupeWidth, height: loupeHeight),
            canvasSize: canvasSize
        )

        VStack(spacing: 6) {
            loupeGrid(side: gridSide)
            readoutPill(width: loupeWidth)
        }
        .offset(x: origin.x, y: origin.y)
        .allowsHitTesting(false)
    }

    private func loupeGrid(side: CGFloat) -> some View {
        Canvas { context, _ in
            let n = pixel.gridSize
            let cell = Self.cellSize
            for row in 0..<n {
                for col in 0..<n {
                    let color = pixel.samples[row * n + col]
                    let rect = CGRect(x: CGFloat(col) * cell, y: CGFloat(row) * cell, width: cell, height: cell)
                    if color.alpha <= 0 {
                        context.fill(Path(rect), with: .color(Color(white: (row + col).isMultiple(of: 2) ? 0.25 : 0.35)))
                    } else {
                        context.fill(Path(rect), with: .color(Color(nsColor: color.nsColor)))
                    }
                }
            }

            // Subtle pixel grid lines.
            var gridPath = Path()
            for i in 1..<n {
                let offset = CGFloat(i) * cell
                gridPath.move(to: CGPoint(x: offset, y: 0))
                gridPath.addLine(to: CGPoint(x: offset, y: side))
                gridPath.move(to: CGPoint(x: 0, y: offset))
                gridPath.addLine(to: CGPoint(x: side, y: offset))
            }
            context.stroke(gridPath, with: .color(.white.opacity(0.18)), lineWidth: 0.5)

            // Center pixel reticle (contrasting outer black + inner white ring).
            let center = n / 2
            let centerRect = CGRect(x: CGFloat(center) * cell, y: CGFloat(center) * cell, width: cell, height: cell)
            context.stroke(Path(centerRect.insetBy(dx: -0.5, dy: -0.5)), with: .color(.black.opacity(0.85)), lineWidth: 1.5)
            context.stroke(Path(centerRect.insetBy(dx: 0.5, dy: 0.5)), with: .color(.white), lineWidth: 1.2)
        }
        .frame(width: side, height: side)
        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(.white.opacity(0.45), lineWidth: 1))
        .shadow(color: .black.opacity(0.35), radius: 6, y: 2)
    }

    private func readoutPill(width: CGFloat) -> some View {
        let primary = pixel.color.formatted(as: format)
        let secondary = format == .hex ? pixel.color.rgbString : pixel.color.hexString

        return HStack(spacing: 7) {
            Circle()
                .fill(Color(nsColor: pixel.color.nsColor))
                .overlay(Circle().strokeBorder(.white.opacity(0.4), lineWidth: 1))
                .frame(width: 14, height: 14)
            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 4) {
                    Text(primary)
                        .font(.system(size: 11, weight: .semibold, design: .monospaced))
                        .foregroundStyle(.white)
                    if copiedMessage != nil {
                        Image(systemName: "checkmark.circle.fill")
                            .font(.system(size: 10))
                            .foregroundStyle(.green)
                    }
                }
                Text(copiedMessage != nil ? "Copied" : secondary)
                    .font(.system(size: 9.5, design: .monospaced))
                    .foregroundStyle(copiedMessage != nil ? Color.green : Color.white.opacity(0.72))
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 5)
        .frame(minWidth: width)
        .background(.black.opacity(0.82), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(.white.opacity(0.2), lineWidth: 0.5))
        .shadow(color: .black.opacity(0.3), radius: 5, y: 2)
    }

    /// Places the loupe diagonally beside the cursor, flipping inside the canvas near right/bottom edges.
    static func loupeOrigin(for cursor: CGPoint, loupeSize: CGSize, canvasSize: CGSize) -> CGPoint {
        let gap: CGFloat = 20
        var x = cursor.x + gap
        if x + loupeSize.width > canvasSize.width, cursor.x - gap - loupeSize.width >= 0 {
            x = cursor.x - gap - loupeSize.width
        }
        var y = cursor.y + gap
        if y + loupeSize.height > canvasSize.height, cursor.y - gap - loupeSize.height >= 0 {
            y = cursor.y - gap - loupeSize.height
        }
        return CGPoint(x: x, y: y)
    }
}
