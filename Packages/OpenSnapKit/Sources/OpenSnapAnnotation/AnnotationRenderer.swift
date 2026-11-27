import AppKit
import CoreGraphics
import CoreImage
import CoreImage.CIFilterBuiltins
import OpenSnapCore

/// Draws annotations with Core Graphics. Used both for the live editor canvas and for the final
/// flattened image, so what you see is exactly what gets exported.
///
/// All drawing assumes a context whose coordinate space is image pixels with a **top-left** origin.
public enum AnnotationRenderer {
    private static let ciContext = CIContext(options: [.cacheIntermediates: false])

    /// Burns `annotations` into a copy of `baseImage`, cropped to `crop` (image pixels, top-left
    /// origin) when given.
    public static func flatten(baseImage: CGImage, annotations: [Annotation], crop: CGRect? = nil) -> CGImage? {
        let bounds = CGRect(x: 0, y: 0, width: baseImage.width, height: baseImage.height)
        let region = crop.flatMap { CropGeometry.normalized($0, within: bounds) } ?? bounds
        return flatten(Composition(baseImage: baseImage, annotations: annotations, region: region))
    }

    /// - Parameter images: Decoded pictures for `.image` annotations, by ID.
    public static func draw(_ annotations: [Annotation], baseImage: CGImage?, images: [UUID: CGImage] = [:], in context: CGContext) {
        // All spotlights share one dimming layer, drawn under the other annotations so arrows and
        // text pointing into a spotlight stay bright.
        let spotlights = annotations.compactMap { annotation -> CGRect? in
            if case let .spotlight(rect) = annotation.shape { return rect }
            return nil
        }
        if !spotlights.isEmpty, let baseImage {
            drawSpotlights(spotlights, bounds: CGRect(x: 0, y: 0, width: baseImage.width, height: baseImage.height), in: context)
        }
        for annotation in annotations {
            if case .spotlight = annotation.shape { continue }
            draw(annotation, baseImage: baseImage, images: images, in: context)
        }
    }

    /// Dims `bounds` except inside `rects`.
    static func drawSpotlights(_ rects: [CGRect], bounds: CGRect, in context: CGContext) {
        context.saveGState()
        defer { context.restoreGState() }
        context.beginTransparencyLayer(auxiliaryInfo: nil)
        context.setFillColor(CGColor(gray: 0, alpha: 0.55))
        context.fill(bounds)
        context.setBlendMode(.clear)
        for rect in rects {
            let radius = min(12, rect.width / 2, rect.height / 2)
            context.addPath(CGPath(roundedRect: rect, cornerWidth: radius, cornerHeight: radius, transform: nil))
            context.fillPath()
        }
        context.endTransparencyLayer()
    }

    /// Draws a CGImage upright into a top-left-origin (flipped) context.
    public static func drawImage(_ image: CGImage, in rect: CGRect, context: CGContext) {
        context.saveGState()
        context.translateBy(x: rect.minX, y: rect.maxY)
        context.scaleBy(x: 1, y: -1)
        context.draw(image, in: CGRect(origin: .zero, size: rect.size))
        context.restoreGState()
    }

    // MARK: - Shapes

    public static func draw(_ annotation: Annotation, baseImage: CGImage?, images: [UUID: CGImage] = [:], in context: CGContext) {
        let style = annotation.style
        let color = style.color.cgColor

        context.saveGState()
        defer { context.restoreGState() }
        context.setStrokeColor(color)
        context.setFillColor(color)
        context.setLineWidth(style.lineWidth)
        context.setLineCap(.round)
        context.setLineJoin(.round)

        switch annotation.shape {
        case let .line(from, to):
            context.move(to: from)
            context.addLine(to: to)
            context.strokePath()

        case let .arrow(from, to):
            drawArrow(from: from, to: to, style: style, in: context)

        case let .spotlight(rect):
            let bounds = CGRect(x: 0, y: 0, width: baseImage?.width ?? 0, height: baseImage?.height ?? 0)
            drawSpotlights([rect], bounds: bounds, in: context)

        case let .rectangle(rect):
            if style.isFilled { context.fill(rect) } else { context.stroke(rect) }

        case let .ellipse(rect):
            if style.isFilled { context.fillEllipse(in: rect) } else { context.strokeEllipse(in: rect) }

        case let .highlight(rect):
            context.setBlendMode(.multiply)
            context.setFillColor(style.color.withAlpha(0.45).cgColor)
            context.fill(rect)

        case let .pixelate(rect):
            drawFiltered(rect, baseImage: baseImage, in: context) { input, rect in
                let filter = CIFilter.pixellate()
                filter.inputImage = input
                filter.center = CGPoint(x: rect.minX, y: rect.minY)
                filter.scale = Float(max(8, min(rect.width, rect.height) / 10))
                return filter.outputImage
            }

        case let .blur(rect):
            drawFiltered(rect, baseImage: baseImage, in: context) { input, _ in
                let filter = CIFilter.gaussianBlur()
                filter.inputImage = input.clampedToExtent()
                filter.radius = 14
                return filter.outputImage
            }

        case let .text(string, origin):
            drawText(string, at: origin, style: style, in: context)

        case let .counter(number, center):
            drawCounter(number, at: center, style: style, in: context)

        case let .image(id, rect):
            guard let image = images[id] else { return }
            context.interpolationQuality = .high
            drawImage(image, in: rect, context: context)

        case let .freehand(points):
            guard points.count > 1 else { return }
            context.addLines(between: points)
            context.strokePath()
        }
    }

    private static func drawArrow(from: CGPoint, to: CGPoint, style: AnnotationStyle, in context: CGContext) {
        let head = ArrowGeometry.head(from: from, to: to, lineWidth: style.lineWidth)

        func fillOutline(doubleHeaded: Bool) {
            let points = ArrowGeometry.outline(from: from, to: to, lineWidth: style.lineWidth, doubleHeaded: doubleHeaded)
            guard !points.isEmpty else { return }
            context.addLines(between: points)
            context.closePath()
            context.fillPath()
        }

        switch style.arrowStyle {
        case .filled:
            fillOutline(doubleHeaded: false)

        case .open:
            context.move(to: from)
            context.addLine(to: head.tip)
            context.strokePath()
            context.move(to: head.left)
            context.addLine(to: head.tip)
            context.addLine(to: head.right)
            context.strokePath()

        case .double:
            fillOutline(doubleHeaded: true)

        case .tapered:
            // A wedge from a point at `from` to the head's base, then the head.
            let dx = head.base.x - from.x, dy = head.base.y - from.y
            let length = max((dx * dx + dy * dy).squareRoot(), 0.001)
            let halfWidth = style.lineWidth * 0.75
            let normal = CGPoint(x: -dy / length * halfWidth, y: dx / length * halfWidth)
            context.move(to: from)
            context.addLine(to: CGPoint(x: head.base.x + normal.x, y: head.base.y + normal.y))
            context.addLine(to: head.left)
            context.addLine(to: head.tip)
            context.addLine(to: head.right)
            context.addLine(to: CGPoint(x: head.base.x - normal.x, y: head.base.y - normal.y))
            context.closePath()
            context.setLineWidth(1)
            context.drawPath(using: .fillStroke)
        }
    }

    private static func drawFiltered(
        _ rect: CGRect,
        baseImage: CGImage?,
        in context: CGContext,
        filter: (CIImage, CGRect) -> CIImage?
    ) {
        let bounds = CGRect(x: 0, y: 0, width: baseImage?.width ?? 0, height: baseImage?.height ?? 0)
        let region = rect.integral.intersection(bounds)
        guard
            let baseImage, !region.isEmpty,
            let cropped = baseImage.cropping(to: region) // CGImage cropping uses top-left pixel coordinates
        else { return }

        let input = CIImage(cgImage: cropped)
        guard
            let output = filter(input, input.extent)?.cropped(to: input.extent),
            let rendered = ciContext.createCGImage(output, from: input.extent)
        else { return }
        drawImage(rendered, in: region, context: context)
    }

    private static func drawText(_ string: String, at origin: CGPoint, style: AnnotationStyle, in context: CGContext) {
        let attributes = textAttributes(style: style, color: style.color.nsColor)
        withAppKitContext(context) {
            (string as NSString).draw(at: origin, withAttributes: attributes)
        }
    }

    /// Exact bounding size in image pixels of a `.text` annotation as drawn by `drawText`.
    public static func measuredTextSize(_ string: String, style: AnnotationStyle) -> CGSize {
        let font = NSFont.systemFont(ofSize: style.fontSize, weight: .bold)
        let lineHeight = ceil(font.ascender - font.descender + font.leading)
        guard !string.isEmpty else { return CGSize(width: style.fontSize, height: lineHeight) }
        let size = (string as NSString).size(withAttributes: [.font: font])
        return CGSize(width: max(ceil(size.width), style.fontSize * 0.5), height: max(ceil(size.height), lineHeight))
    }

    private static func drawCounter(_ number: Int, at center: CGPoint, style: AnnotationStyle, in context: CGContext) {
        let radius = Annotation.counterRadius(fontSize: style.fontSize)
        let circle = CGRect(x: center.x - radius, y: center.y - radius, width: radius * 2, height: radius * 2)
        context.fillEllipse(in: circle)

        let label = "\(number)" as NSString
        let textColor: NSColor = style.color.perceivedBrightness > 0.7 ? .black : .white
        let attributes = textAttributes(style: style, color: textColor)
        let size = label.size(withAttributes: attributes)
        withAppKitContext(context) {
            label.draw(at: CGPoint(x: center.x - size.width / 2, y: center.y - size.height / 2), withAttributes: attributes)
        }
    }

    private static func textAttributes(style: AnnotationStyle, color: NSColor) -> [NSAttributedString.Key: Any] {
        let shadow = NSShadow()
        shadow.shadowColor = NSColor.black.withAlphaComponent(0.35)
        shadow.shadowBlurRadius = 2
        shadow.shadowOffset = .zero
        return [
            .font: NSFont.systemFont(ofSize: style.fontSize, weight: .bold),
            .foregroundColor: color,
            .shadow: shadow,
        ]
    }

    private static func withAppKitContext(_ context: CGContext, _ body: () -> Void) {
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: true)
        body()
        NSGraphicsContext.restoreGraphicsState()
    }
}

// MARK: - Color bridging

public extension RGBAColor {
    var cgColor: CGColor { CGColor(srgbRed: red, green: green, blue: blue, alpha: alpha) }
    var nsColor: NSColor { NSColor(srgbRed: red, green: green, blue: blue, alpha: alpha) }

    /// Rough luminance, used to choose readable text on colored badges.
    var perceivedBrightness: Double { 0.299 * red + 0.587 * green + 0.114 * blue }
}
